options gen2
options indenting = 4
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward
options disable_auto_inline

module dasllama_cuda_classes shared public

require dasllama/dasllama_lint public
require cuda/cuda_kernel public
require cuda/cuda_intrinsics
require spirv/spirv_markers
require dasllama/dasllama_cuda_common public
require dasllama/dasllama_cuda_dispatch
require dasllama/dasllama_env   // the wide flash tile's knob
require dasllama/dasllama_kqformat
require dasllama/dasllama_gemm_schema   // the q8 block geometry the knee race's synthetic planes take
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gpu_tier
require dasllama/dasllama_gpu_knee   // the short window's knee race over this file's s column and reduce: the rung loop, the pricing, the knob
require dasllama/dasllama_kv_dtype
require dasllama/dasllama_gpu_kernels_common public
require dasllama/dasllama_gpu_kernels_discrete public
require daslib/templates
require daslib/typemacro_boost
require math
require daslib/math_bits
require strings   // the skip list's tokens
require daslib/strings_boost

// The CUDA KERNEL home: every kernel is a [cuda_kernel]/[cuda_dispatch] class stamping a shared
// template - the discrete layer's GEMV family first - under the same dispatch stems the Vulkan
// home uses, so the format ladders read alike in both homes. The shared bodies' warp folds resolve
// to the discrete file's gk_subgroup_* shims.

let CUD_ALT_HC_INJ_V4 = 1l     //! `cuda_alt` bit 0: a hyper-connection site's scatter logits on the four-wide router stamp
let CUD_ALT_Q8_GEMV_ROW = 2l   //! `cuda_alt` bit 1: a one-row Q8_0 GEMV over long rows a workgroup a row
let CUD_ALT_Q8_GU_WIDE = 4l    //! `cuda_alt` bit 2: the one-row fused Q8_0 gate-up GEMV a subgroup an output row
let CUD_ALT_HC_NORM_INJ = 8l   //! `cuda_alt` bit 3: a mixer site's grouped rms and scatter logits in one dispatch
let CUD_ALT_COMBINE_WIDE = 16l   //! `cuda_alt` bit 4: the routed combine at 1024 lanes, four slots in flight
let CUD_ALT_DN_STEP_HOLD = 32l   //! `cuda_alt` bit 5: the recurrent step holding its state rows in registers
let CUD_ALT_QSA_SCORE_WIDE = 64l //! `cuda_alt` bit 6: the token step's indexer scores off a block's key in registers
let CUD_ALT_PF_HC_NORM_INJ = 128l   //! `cuda_alt` bit 7: the prompt window's mixer sites on the fused norm and scatter logits
let CUD_ALT_PF_HC_FUSED = 256l   //! `cuda_alt` bit 8: the prompt window's mixer read on `CuHcScatNormQ`, its tail off the half floats
let CUD_ALT_PF_MOE_FEED = 512l   //! `cuda_alt` bit 9: the prompt window's FP4 expert feed quantized a position, gathered as it stands (`CuMoeGatherFp4`)
let CUD_ALT_PF_HC_UP16 = 1024l   //! `cuda_alt` bit 10: a fused mixer site's up GEMM stores half floats (`CuQ8MmqY16`), the tail reads them (`CuHcMixG16`)
let CUD_ALT_PF_DN_PRE = 2048l   //! `cuda_alt` bit 11: the chunked scan reads each chunk's gates, inverse and query-key triangle off `CuDnChunkIntra`'s records
let CUD_ALT_HC_MIX_ONE = 4096l   //! `cuda_alt` bit 12: a token step's mixer site over Q8_0 planes in one launch (`CuHcMixOneQ8`)
let CUD_ALT_SHARED_SIDE = 8192l  //! `cuda_alt` bit 13: a routed layer's shared expert on a side stream beside the picks (`crd_hc_routed`)
let CUD_ALT_QSA_DENSE_ROWS = 16384l   //! `cuda_alt` bit 14: a token step whose rows sit within the indexer's dense rows stores its keys and attends on the plain stamp (`crd_launch`)
let CUD_ALT_HEAD_SIDE = 32768l   //! `cuda_alt` bit 15: the recurrent head's beta and alpha on a side stream beside its merged projection (`crd_dn_head`)
let CUD_ALT_QSA_SIDE = 65536l    //! `cuda_alt` bit 16: an indexer layer's key chain on a side stream beside its q, k and v (`crd_attn_layer`)
let CUD_ALT_TOK_ROUTER = 262144l   //! `cuda_alt` bit 18: a step of nine rows or more runs its routed layers' router and its indexer projection on `TokRouterCuT`, one launch, 512 or 256 threads a weight row (`tok_router_takes`)
let CUD_ALT_EGU_ROWS = 524288l   //! `cuda_alt` bit 19: a step of several rows runs a superblock format's picked gate, up and activation in the one fused launch (`crd_moe_slot_rows`)
let CUD_ALT_QSA_SCORE_HEADS = 1048576l   //! `cuda_alt` bit 20: the token step's indexer scores a query head a lane, four lanes a block (`QsaScoreHeadsCuT`)
let CUD_ALT_QSA_SELECT_PAIRS = 2097152l   //! `cuda_alt` bit 21: the indexer's selection finds its bar two bits a pass (`cud_qsa_select_enc`)
let CUD_ALT_QSA_SELECT_HIST = 4194304l   //! `cuda_alt` bit 22: the indexer's selection finds its bar's bin off a histogram and the bar by rank in the bin (`cud_qsa_select_enc`)
let CUD_ALT_ATTN_STEP_SPLIT = 8388608l   //! `cuda_alt` bit 23: a step of several rows splits its indexer attention's keys so the step's workgroups all sit on the card at once (`crd_attn_step_nsplit`)
let CUD_ALT_QSA_POOL_F8 = 16777216l   //! `cuda_alt` bit 24: the indexer's pooled keys are FP8 E4M3 (a plain cast), bytes for the token step's scores beside halves of the same values (`crd_qsa_pool_enc`)
let CUD_ALT_QSA_SCORE_MMA = 33554432l   //! `cuda_alt` bit 25: the token step scores its FP8 pooled keys on the f16 product (`QsaScoreMmaCuT`), in place of a scalar sum a query head
let CUD_ALT_QSA_SELECT_WIDE = 67108864l   //! `cuda_alt` bit 26: the token step's selection runs 1,024 threads a row and writes the pick lists (`QsaSelectWideCuT`), in place of a 256-thread stamp and a list launch
let CUD_ALT_HC_COMB_SLOTS = 134217728l   //! `cuda_alt` bit 27: a device routed layer's scatter sums its slots itself (`HcCombSlotsCuT`), in place of the routed combine's launch then the scatter's
let CUD_ALT_QSA_PREP = 268435456l   //! `cuda_alt` bit 28: the token step's indexer store, pool and query prep are one launch (`QsaPrepCuT`), in place of three
let CUD_ALT_TOK_ROUTER_MMA = 536870912l   //! `cuda_alt` bit 29: a routed layer's token router runs on the f16 product (`TokRouterMmaCuT`), in place of `TokRouterCuT`'s scalar sums
let CUD_ALT_QSA_SCORE_ROWS = 8589934592l   //! `cuda_alt` bit 33: a prompt window scores its rows on `QsaScoreRowsCuT`, the keys read once a chunk of rows, in place of the matrix tile's products and their head sums
let CUD_ALT_QSA_SELECT_PARTS = 4294967296l   //! `cuda_alt` bit 32: a token row that sees more than 8,192 score blocks selects over a workgroup every 8,192 blocks, a chain of five launches (`QsaSelectPartsCuT`), in place of one workgroup a row
let CUD_ALT_ROWS_MMA_NARROW = 2147483648l   //! `cuda_alt` bit 31: a Q8_0 site of 256 to 1023 wide takes the rows tensor leaf (`crd_rows_mma_takes`), in place of the N-column GEMV's tiles
let CUD_ALT_ROWS_MMA32 = 1073741824l   //! `cuda_alt` bit 30: a site of more than sixteen token rows takes the rows tensor leaf thirty-two columns a weight pass (`cud_rows_mma_tiles_enc`), in place of a pass every sixteen
let CUD_ALT_DN_STEP_WIDE = 131072l   //! `cuda_alt` bit 17: the recurrent step reading a half state eight elements a load (`crd_enc_dn_step`)

//! whether the alternate shape `bit` of `cuda_alt` is asked
def cud_alt(bit : int64) : bool => (g_env_vulkan.cuda_alt & bit) != 0l

let Q8_GEMV_ROW_MIN_N = 4096u   //! the shortest row the workgroup-a-row stamp takes: under it a subgroup's passes are few
let Q8_GEMV_ROW_MAX_ROWS = 512u   //! ... and the most rows: past it the rows' workgroups outnumber the card's lanes and a bandwidth-bound site slows

//! the Q8_0 decode GEMV a workgroup a row: two lanes a 32-block across the whole workgroup, a row of `TG / 2` blocks one load
//! wave where `Q8GemvT`'s subgroup walks it sixteen blocks a pass - the few rows as wide as a hyper-connection site's streams
[ |> template_struct_instance]
class template Q8GemvRowCuT : GkWgReduce {
    @ssbo @binding = 0 @role = "weight" wq4 : array<uint4>      //! weight quant words, vec4 view (16B loads)
    @ssbo @binding = 1 @role = "weight" wsh : array<float16>    //! per-block f16 weight scales
    @ssbo @binding = 2 regions : array<uint>   //! (rel_wblock, xblock) pairs per region
    @ssbo @binding = 3 xq4 : array<uint4>      //! activation quant words: a lane's half-block, one 16-byte load
    @ssbo @binding = 4 axs : array<float>      //! per-block activation scales
    @ssbo @binding = 5 y : array<float>
    @push_constant pa : GemvArgs
    @template_constant TG : uint = 512u   //!< the workgroup's lanes

    [spirv_inline]
    def gemv_row_body {
        let rg = gl_WorkGroupID.x
        let r = rg % pa.nreg
        let row = rg / pa.nreg
        let nb = pa.n / 32u
        let wb0 = regions[r * 2u] + row * nb
        let xb0 = regions[r * 2u + 1u]
        let lane = gl_LocalInvocationID.x
        let bpp = TG / 2u
        var acc = 0.0
        var bi0 = 0u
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
        var total = 0.0
        wg_sum_into(acc, 0u, total)
        if (lane == 0u) {
            y[pa.ybase + r * pa.d + row] = total
        }
    }
}

[cuda_dispatch(name = "q8_gemv_row_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8GemvRow : Q8GemvRowCuT {
    [cuda_kernel(local_size_x = 512, name = "q8_gemv_row_cls_cuda")]
    def run {
        gemv_row_body()
    }
}

//! the workhorse decode GEMV (`Q8GemvT`): two lanes a 32-block, a warp a row
[cuda_dispatch(name = "q8_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8Gemv : Q8GemvT {
    [cuda_kernel(local_size_x = 64, name = "q8_gemv_cls_cuda")]
    def run {
        gemv_body()
    }
}

[cuda_dispatch(name = "q8_gemv_n2_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8GemvN2 : Q8GemvNT {
    override NC = 2

    [cuda_kernel(local_size_x = 64, name = "q8_gemv_n2_cls_cuda")]
    def run {
        gemv_n_body()
    }
}

[cuda_dispatch(name = "q8_gemv_n4_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8GemvN4 : Q8GemvNT {
    override NC = 4

    [cuda_kernel(local_size_x = 64, name = "q8_gemv_n4_cls_cuda")]
    def run {
        gemv_n_body()
    }
}

[cuda_dispatch(name = "q8_gemv_n8_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8GemvN8 : Q8GemvNT {
    override NC = 8
    override R2 = true

    [cuda_kernel(local_size_x = 64, name = "q8_gemv_n8_cls_cuda")]
    def run {
        gemv_n_body()
    }
}

//! the q8 decode GEMV carrying the residual step as its last workgroup's epilogue (`GkResidualRow`)
[cuda_dispatch(name = "q8_gemv_ar_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8GemvAr : Q8GemvArT {
    [cuda_kernel(local_size_x = 256, name = "q8_gemv_ar_cls_cuda")]
    def run {
        gemv_ar_body()
    }
}

[cuda_dispatch(name = "q8_gemv_gu_n1_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8GemvGuN1 : Q8GemvGuNT {
    override NC = 1

    [cuda_kernel(local_size_x = 256, name = "q8_gemv_gu_n1_cls_cuda")]
    def run {
        gu_n_body()
    }
}

//! the one-column fused gate-up at 1024 lanes: a workgroup's 32 output rows a subgroup each, a row's passes the stamp's only waves
[cuda_dispatch(name = "q8_gemv_gu_n1w_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8GemvGuN1W : Q8GemvGuNT {
    override NC = 1

    [cuda_kernel(local_size_x = 1024, name = "q8_gemv_gu_n1w_cls_cuda")]
    def run {
        gu_n_body()
    }
}

[cuda_dispatch(name = "q8_gemv_gu_n2_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8GemvGuN2 : Q8GemvGuNT {
    override NC = 2

    [cuda_kernel(local_size_x = 256, name = "q8_gemv_gu_n2_cls_cuda")]
    def run {
        gu_n_body()
    }
}

[cuda_dispatch(name = "q8_gemv_gu_n4_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8GemvGuN4 : Q8GemvGuNT {
    override NC = 4

    [cuda_kernel(local_size_x = 256, name = "q8_gemv_gu_n4_cls_cuda")]
    def run {
        gu_n_body()
    }
}

[cuda_dispatch(name = "q8_gemv_gu_n8_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8GemvGuN8 : Q8GemvGuNT {
    override NC = 8

    [cuda_kernel(local_size_x = 256, name = "q8_gemv_gu_n8_cls_cuda")]
    def run {
        gu_n_body()
    }
}

//! the residual step over the shared `ArBase` (`GkAddRmsRows`): the normed row as floats
[cuda_dispatch(name = "cls_ar", kernel = "run", grid = "nrows", params = "nrows : int64")]
class CuClsArAddRms : ArBase {
    override OUT_F32 = true
    override LANES = 1024u

    [cuda_kernel(local_size_x = 1024, name = "cls_ar_cuda")]
    def run {
        ar_body()
    }
}

//! the residual step on `GkAddRmsRows`, the window's rows: the normed rows as f16
[cuda_dispatch(name = "cls_ar_f16_b", kernel = "run", grid = "nrows", params = "nrows : int64")]
class CuClsArAddRmsF16B : ArBase {
    override OUT_F16 = true

    [cuda_kernel(local_size_x = 256, name = "cls_ar_f16_b_cuda")]
    def run {
        ar_body()
    }
}

//! the residual step on `GkAddRmsRows` with the Q8_0 requant in one dispatch, a workgroup a row
[cuda_dispatch(name = "cls_ar_rq_b", grid = "nrows", params = "nrows : int64")]
class CuClsArAddRmsRqB : ArRqBase {
    override LANES = 1024u

    [cuda_kernel(local_size_x = 1024, name = "cls_ar_rq_b_cuda")]
    def run {
        rq_b_body()
    }
}

//! the same step writing each block's scale x quant sum beside the scales: the K-quant MMQ chain's x feed - `ArRqBase`
[cuda_dispatch(name = "cls_ar_rq_sum_b", grid = "nrows", params = "nrows : int64")]
class CuClsArAddRmsRqSumB : ArRqBase {
    override OUT_SUM = true
    override LANES = 1024u

    [cuda_kernel(local_size_x = 1024, name = "cls_ar_rq_sum_b_cuda")]
    def run {
        rq_b_body()
    }
}

//! the residual step on `GkAddRmsRows` with the Q8_K requant of its one row
[cuda_dispatch(name = "cls_ar_rqk", grid = "wgs", params = "wgs : int64")]
class CuArAddRmsRqK : ArRqT {
    override KBLK = true
    override LANES = 1024u

    [cuda_kernel(local_size_x = 1024, name = "cls_ar_rqk_cuda")]
    def run {
        ar_rq_body()
    }
}

//! the requant on `GkQ8BlockStore`: a float plane into Q8_0 blocks
[cuda_dispatch(name = "cls_dn_rq", kernel = "run", family = "rq_cls", grid = "wgs", params = "wgs : int64")]
class CuDnRequant : RqPlainT {
    [cuda_kernel(local_size_x = 256, name = "cls_dn_rq_cuda")]
    def run {
        rq_body()
    }
}

//! the Q8_0 requant writing each block's scale x quant sum beside the scales: the K-quant MMQ chain's attention feed - `RqPlainT`
[cuda_dispatch(name = "cls_dn_rq_sum", kernel = "run", family = "rq_cls", grid = "wgs", params = "wgs : int64")]
class CuDnRequantSum : RqPlainT {
    override OUT_SUM = true

    [cuda_kernel(local_size_x = 256, name = "cls_dn_rq_sum_cuda")]
    def run {
        rq_body()
    }
}

//! the requant on `GkQ8BlockStore`: a float plane into Q8_K superblocks
[cuda_dispatch(name = "cls_q8k_rq", kernel = "run", family = "rq_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8kRequant : RqPlainT {
    override KBLK = true

    [cuda_kernel(local_size_x = 256, name = "cls_q8k_rq_cuda")]
    def run {
        rq_body()
    }
}

//! the act + requant of a gate / up pair on `GkQ8BlockStore`, into Q8_0 blocks
[cuda_dispatch(name = "q8_actrq_cls", kernel = "run", family = "actrq_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8ActRq : ActRqT {
    [cuda_kernel(local_size_x = 256, name = "q8_actrq_cls_cuda")]
    def run {
        rq_body()
    }
}

//! the act + requant writing each block's scale x quant sum beside the scales: the K-quant MMQ chain's hidden feed - `ActRqT`
[cuda_dispatch(name = "q8_actrq_sum_cls", kernel = "run", family = "actrq_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8ActRqSum : ActRqT {
    override OUT_SUM = true

    [cuda_kernel(local_size_x = 256, name = "q8_actrq_sum_cls_cuda")]
    def run {
        rq_body()
    }
}

//! the act + requant of a gate / up pair on `GkQ8BlockStore`, into Q8_K superblocks
[cuda_dispatch(name = "q8k_actrq_cls", kernel = "run", family = "actrq_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8kActRq : ActRqT {
    override KBLK = true

    [cuda_kernel(local_size_x = 256, name = "q8k_actrq_cls_cuda")]
    def run {
        rq_body()
    }
}

//! the act and requant in the class its consumer reads - Q8_K under `kq`, else Q8_0 - over `elems` elements
def cud_actrq_enc(var s : void?; bufs : uint64 const[4]; kq : bool; var pca : ActArgs; elems : int64) {
    if (kq) {
        enc_q8k_actrq_cls(s, bufs, pca, rq_wgs(true, elems))
    } else {
        enc_q8_actrq_cls(s, bufs, pca, rq_wgs(false, elems))
    }
}

//! the biased twins (`ActRqBT`): the picks' gate and up bias rows join before the activation (gpt-oss's stacks), into Q8_0 blocks
//! and into Q8_K superblocks
[cuda_dispatch(name = "q8_actrq_b_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuQ8ActRqB : ActRqBT {
    [cuda_kernel(local_size_x = 256, name = "q8_actrq_b_cls_cuda")]
    def run {
        rq_body()
    }
}

//! the biased act + requant into Q8_K superblocks (`ActRqBT`)
[cuda_dispatch(name = "q8k_actrq_b_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuQ8kActRqB : ActRqBT {
    override KBLK = true

    [cuda_kernel(local_size_x = 256, name = "q8k_actrq_b_cls_cuda")]
    def run {
        rq_body()
    }
}

//! the act straight to the f16 hidden plane (`ActF16T`)
[cuda_dispatch(name = "actf16_cls", grid = "wgs", params = "wgs : int64")]
class CuActF16 : ActF16T {
    [cuda_kernel(local_size_x = 256, name = "actf16_cls_cuda")]
    def run {
        actf16_body()
    }
}

//! the token-table gather (`EmbGatherT`): the q8 table
[cuda_dispatch(name = "emb_gather_cls", grid = "wgs", params = "wgs : int64")]
class CuEmbGather : EmbGatherT {
    [cuda_kernel(local_size_x = 256, name = "emb_gather_cls_cuda")]
    def run {
        emb_body()
    }
}

//! the per-layer-embedding branch's act as floats, the f32 projection's x, on the template every home stamps (`GkPleAct`): out
//! of place, an element a thread
[cuda_dispatch(name = "ple_act_f32_cls", grid = "wgs", params = "wgs : int64")]
class CuPleActF32 : GkPleAct {
    override OUT = true

    [cuda_kernel(local_size_x = 256, name = "ple_act_f32_cls_cuda")]
    def run {
        act_elem(gl_GlobalInvocationID.x)
    }
}

//! the classifier tail's epilogue on the template both homes stamp (`GkClsEpilogue`), an invocation a logit
[cuda_dispatch(name = "cls_epi", grid = "wgs", params = "wgs : int64")]
class CuClsEpilogue : GkClsEpilogue {
    [cuda_kernel(local_size_x = 256, name = "cls_epi_cuda")]
    def run {
        epi_body()
    }
}

//! the classifier tail's pick in two passes (`ClsArgmaxPartT`, `ClsArgmaxFinT`)
[cuda_dispatch(name = "cls_argmax_part", grid = "wgs", params = "wgs : int64")]
class CuClsArgmaxPart : ClsArgmaxPartT {
    [cuda_kernel(local_size_x = 256, name = "cls_argmax_part_cuda")]
    def run {
        part_body()
    }
}

[cuda_dispatch(name = "cls_argmax_fin", grid = "rows", params = "rows : int64")]
class CuClsArgmaxFin : ClsArgmaxFinT {
    [cuda_kernel(local_size_x = 256, name = "cls_argmax_fin_cuda")]
    def run {
        fin_body()
    }
}

//! the classifier tail's selection on the template every home stamps (`GkClsSelect`), a block of 1024 threads a row
[cuda_dispatch(name = "cls_select", grid = "rows", params = "rows : int64")]
class CuClsSelect : GkClsSelect {
    [cuda_kernel(local_size_x = 1024, name = "cls_select_cuda")]
    def run {
        select_row()
    }
}

//! the decode attention (`DaAttnT`) over the K/V mirror's codecs and slab widths
[cuda_dispatch(name = "da_attn_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttn : DaAttnT {
    typedef KT = float
    override WIDE = true

    [cuda_kernel(local_size_x = 256, name = "da_attn_cls_cuda")]
    def run {
        da_attn_body()
    }
}

[cuda_dispatch(name = "da_attn_f16_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnF16 : DaAttnT {
    typedef KT = float16
    override WIDE = true
    override KV16 = true

    [cuda_kernel(local_size_x = 256, name = "da_attn_f16_cls_cuda")]
    def run {
        da_attn_body()
    }
}

//! the QSA indexer's kernels (`ARCHITECTURE_GPU_VULKAN_HC_QSA.md#hc-qsa`), the templates both discrete homes stamp: the projections,
//! the raw keys' store, a finished block's pooled key, the queries, the scores, the picks and a decode row's pick list
[cuda_dispatch(name = "qsa_proj_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaProj : QsaProjT {
    [cuda_kernel(local_size_x = 256, name = "qsa_proj_cls_cuda")]
    def run {
        qsa_proj_body()
    }
}

[cuda_dispatch(name = "qsa_store_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaStore : QsaStoreT {
    override WIDE = true

    [cuda_kernel(local_size_x = 256, name = "qsa_store_cls_cuda")]
    def run {
        qsa_store_body()
    }
}

[cuda_dispatch(name = "qsa_pool_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaPool : QsaPoolT {
    override WIDE = true

    [cuda_kernel(local_size_x = 128, name = "qsa_pool_cls_cuda")]
    def run {
        qsa_pool_body()
    }
}

//! `QsaPoolT` with the pooled keys as FP8 E4M3 bytes beside their halves (`F8`)
[cuda_dispatch(name = "qsa_pool_f8_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaPoolF8 : QsaPoolT {
    override F8 = true
    override WIDE = true

    def override pool_code(v : float) : uint => cvt_ue4m3(abs(v)) | ((float_bits_to_uint(v) >> 31u) << 7u)

    [cuda_kernel(local_size_x = 128, name = "qsa_pool_f8_cls_cuda")]
    def run {
        qsa_pool_body()
    }
}

[cuda_dispatch(name = "qsa_query_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaQuery : QsaQueryT {
    [cuda_kernel(local_size_x = 128, name = "qsa_query_cls_cuda")]
    def run {
        qsa_query_body()
    }
}

let QSA_SCORE_KW = 16   //! the 16-byte words of a pooled key `QsaScoreWideCuT` holds: a key of 128 halves

//! whether an indexer's rows sit on the words `QsaScoreWideCuT` reads: a key of `QSA_SCORE_KW` words, the query rows on float4 words
def qsa_score_wide_fits(hs, prow : int64) : bool => hs == int64(QSA_SCORE_KW) * 8l && prow % 4l == 0l

//! `QsaScoreT`'s scores of a token step with a block's pooled key in registers: its sixteen words load in one wave, then every
//! query head dots them - the shared body walks a key an element a step, once a head. An invocation a block of a row's capacity
[ |> template_struct_instance]
class template QsaScoreWideCuT {
    @ssbo @binding = 0 @role = "read" y4 : array<float4>      //! the projected rows as float4 words: the roped query heads
    @ssbo @binding = 1 @role = "read" tok : array<uint>       //! the token block as words
    @ssbo @binding = 2 @role = "read" pool4 : array<uint4>    //! the pooled-key rows, eight halves a word
    @ssbo @binding = 3 @role = "write" score : array<float>   //! the scores [rows x cap]
    @kargs pa : GkQsaArgs

    def qsa_score_wide_body {
        let e = gl_GlobalInvocationID.x
        let row = e / pa.cap
        if (row < pa.rows) {
            let b = e - row * pa.cap
            let pos = pa.wtok != 0u ? tok[row * QSA_TOK_WORDS] : pa.pos0 + row
            var s = -1.0
            if (b < (pos + 1u) / pa.ratio) {
                s = 0.0
                let qb = ((pa.row0 + row) * pa.prow + pa.hs) / 4u
                let kb = (uint64(pa.pbase) + uint64(qsa_row_region_wide(tok, pa, row)) * uint64(pa.pstride) + uint64(b * pa.hs)) / 8ul
                var kw : uint4[16]
                for [unroll] (j in range(QSA_SCORE_KW)) {
                    kw[j] = pool4[kb + uint64(j)]
                }
                var hh = 0u
                while (hh < pa.nh) {
                    let hb = qb + hh * (pa.hs / 4u)
                    var acc = 0.0
                    for [unroll] (j in range(QSA_SCORE_KW)) {
                        let k0 = float4(unpackHalf2x16(kw[j].x).x, unpackHalf2x16(kw[j].x).y, unpackHalf2x16(kw[j].y).x, unpackHalf2x16(kw[j].y).y)
                        let k1 = float4(unpackHalf2x16(kw[j].z).x, unpackHalf2x16(kw[j].z).y, unpackHalf2x16(kw[j].w).x, unpackHalf2x16(kw[j].w).y)
                        acc += dot4_seq(y4[hb + uint(j) * 2u], k0) + dot4_seq(y4[hb + uint(j) * 2u + 1u], k1)
                    }
                    s += max(acc, 0.0)
                    hh++
                }
                s = s * pa.wscale
            }
            score[e] = s
        }
    }
}

let QSA_SCORE_HEAD_LANES = 4u   //! the neighbour lanes `QsaScoreHeadsCuT` gives a block: a query head each

//! whether an indexer's rows also sit on `QsaScoreHeadsCuT`'s lanes: `QsaScoreWideCuT`'s words, no more heads than a block's lanes
def qsa_score_heads_fits(hs, prow : int64) : bool => qsa_score_wide_fits(hs, prow) && prow / hs - 1l <= int64(QSA_SCORE_HEAD_LANES)

//! `QsaScoreWideCuT`'s scores with a block's query heads on four neighbour lanes: a lane loads the block's key and dots one
//! head, the block's first lane sums the heads in head order - the same score to the bit, a thread's chain a quarter as long,
//! so a step's seen blocks keep four times the warps busy. An invocation a head of a block of a row's capacity
[ |> template_struct_instance]
class template QsaScoreHeadsCuT {
    @ssbo @binding = 0 @role = "read" y4 : array<float4>      //! the projected rows as float4 words: the roped query heads
    @ssbo @binding = 1 @role = "read" tok : array<uint>       //! the token block as words
    @ssbo @binding = 2 @role = "read" pool4 : array<uint4>    //! the pooled-key rows, eight halves a word
    @ssbo @binding = 3 @role = "write" score : array<float>   //! the scores [rows x cap]
    @kargs pa : GkQsaArgs
    @template_constant F8 : bool = false   //!< the pooled keys are FP8 E4M3 bytes, sixteen a word: a key is eight words where the halves take sixteen

    //! four FP8 bytes of a word as floats: a convert a pair of bytes
    def f8x4(u : uint) : float4 {
        let lo = unpackHalf2x16(cvt_e4m3x2_f16x2(u & 0xFFFFu))
        let hi = unpackHalf2x16(cvt_e4m3x2_f16x2(u >> 16u))
        return float4(lo.x, lo.y, hi.x, hi.y)
    }

    def qsa_score_heads_body {
        let row_wgs = gl_NumWorkGroups.x / pa.rows
        let row = gl_WorkGroupID.x / row_wgs
        let wb = (gl_WorkGroupID.x - row * row_wgs) * (gl_WorkGroupSize.x / QSA_SCORE_HEAD_LANES)
        let b = wb + gl_LocalInvocationID.x / QSA_SCORE_HEAD_LANES
        let hh = gl_LocalInvocationID.x % QSA_SCORE_HEAD_LANES
        let slot = row * pa.cap + b
        let inrow = row < pa.rows
        let pos = inrow ? (pa.wtok != 0u ? tok[row * QSA_TOK_WORDS] : pa.pos0 + row) : 0u
        let nseen = inrow ? (pos + 1u) / pa.ratio : 0u
        if (wb >= nseen) {
            return
        }
        let seen = b < nseen
        var acc = 0.0
        if (seen && hh < pa.nh) {
            let hb = ((pa.row0 + row) * pa.prow + pa.hs) / 4u + hh * (pa.hs / 4u)
            let ke = uint64(pa.pbase) + uint64(qsa_row_region_wide(tok, pa, row)) * uint64(pa.pstride) + uint64(b * pa.hs)
            static_if (F8) {   // a word's sixteen elements in the halves stamp's order: eight elements a sum
                for [unroll] (j in range(QSA_SCORE_KW / 2)) {
                    let kw = pool4[ke / 16ul + uint64(j)]
                    acc += dot4_seq(y4[hb + uint(j) * 4u], f8x4(kw.x)) + dot4_seq(y4[hb + uint(j) * 4u + 1u], f8x4(kw.y))
                    acc += dot4_seq(y4[hb + uint(j) * 4u + 2u], f8x4(kw.z)) + dot4_seq(y4[hb + uint(j) * 4u + 3u], f8x4(kw.w))
                }
            } else {
                for [unroll] (j in range(QSA_SCORE_KW)) {
                    let kw = pool4[ke / 8ul + uint64(j)]
                    let k0 = float4(unpackHalf2x16(kw.x).x, unpackHalf2x16(kw.x).y, unpackHalf2x16(kw.y).x, unpackHalf2x16(kw.y).y)
                    let k1 = float4(unpackHalf2x16(kw.z).x, unpackHalf2x16(kw.z).y, unpackHalf2x16(kw.w).x, unpackHalf2x16(kw.w).y)
                    acc += dot4_seq(y4[hb + uint(j) * 2u], k0) + dot4_seq(y4[hb + uint(j) * 2u + 1u], k1)
                }
            }
            acc = max(acc, 0.0)
        }
        let lane = gl_SubgroupInvocationID   // every lane shuffles alike; a block's first lane reads its three neighbours
        let a1 = subgroupShuffle(acc, (lane + 1u) & 31u)
        let a2 = subgroupShuffle(acc, (lane + 2u) & 31u)
        let a3 = subgroupShuffle(acc, (lane + 3u) & 31u)
        if (seen && hh == 0u) {
            score[slot] = (((acc + a1) + a2) + a3) * pa.wscale
        }
    }
}

[cuda_dispatch(name = "qsa_score_heads_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaScoreHeads : QsaScoreHeadsCuT {
    [cuda_kernel(local_size_x = 256, name = "qsa_score_heads_cls_cuda")]
    def run {
        qsa_score_heads_body()
    }
}

//! ... over FP8 pooled keys (`F8`)
[cuda_dispatch(name = "qsa_score_heads_f8_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaScoreHeadsF8 : QsaScoreHeadsCuT {
    override F8 = true

    [cuda_kernel(local_size_x = 256, name = "qsa_score_heads_f8_cls_cuda")]
    def run {
        qsa_score_heads_body()
    }
}

//! the token step's indexer prep as one launch over rows of distinct regions: a row's key workgroup stores its raw key and,
//! where the row completes a block, pools the block into the FP8 key planes; a workgroup a query head norms and rotates the
//! head in place - `QsaStoreT`, `QsaPoolT` under `F8` and `QsaQueryT` to the bit. The pool takes the row's own key as it
//! stores it, a half, and the block's earlier members off the plane: rows of one region would race a row's store against
//! another's pool, so the stamp serves a step whose rows are each a stream's
[ |> template_struct_instance]
class template QsaPrepCuT : GkWgReduce {
    @ssbo @binding = 0 @role = "readwrite" y : array<float>      //! the projected rows: a row's key, then its query heads
    @ssbo @binding = 1 @role = "read" tok : array<uint>          //! the token block as words
    @ssbo @binding = 2 @role = "readwrite" raw : array<float16>  //! the raw-key rows
    @ssbo @binding = 3 @role = "weight" gain : array<float>      //! the gains of every indexer layer
    @ssbo @binding = 4 @role = "weight" freq : array<float>      //! the rope's frequency a pair
    @ssbo @binding = 5 @role = "write" pool : array<float16>     //! the pooled-key rows, the bytes' values
    @ssbo @binding = 6 @role = "write" pool8 : array<uint8>      //! ... as FP8 E4M3 bytes
    @kargs pa : GkQsaArgs
    @workgroup kv : float[128]   //! the normed key or head, for the rotation to pair its dims

    //! `v` normed and rotated at position `rpos`: thread `tid`'s element of the key or head `kv` holds
    def prep_rope(v : float; tid, rpos : uint) : float {
        var o = v
        if (tid < 2u * pa.half) {
            let lo = tid < pa.half
            let j = lo ? tid : tid - pa.half
            let ang = float(rpos) * freq[j]
            let cs = cos(ang) * pa.mscale
            let sn = sin(ang) * pa.mscale
            let v0 = kv[j]
            let v1 = kv[j + pa.half]
            o = lo ? v0 * cs - v1 * sn : v0 * sn + v1 * cs
        }
        return o
    }

    def qsa_prep_body {
        let row_wgs = pa.nh + 1u
        let row = gl_WorkGroupID.x / row_wgs
        let role = gl_WorkGroupID.x - row * row_wgs
        let tid = gl_LocalInvocationID.x
        let pos = pa.wtok != 0u ? tok[row * QSA_TOK_WORDS] : pa.pos0 + row
        let reg = qsa_row_region_wide(tok, pa, row)
        if (role == 0u) {
            let own = float16(y[row * pa.prow + tid])
            let rb = uint64(pa.rbase) + uint64(reg) * uint64(pa.rstride)
            raw[rb + uint64(pos * pa.hs + tid)] = own
            let done = (pos + 1u) % pa.ratio == 0u
            let b = pos / pa.ratio
            let p0 = b * pa.ratio
            var m = 0.0
            var c = 0u
            while (done && c + 1u < pa.ratio) {
                m += float(raw[rb + uint64((p0 + c) * pa.hs + tid)])
                c++
            }
            if (done) {
                m += float(own)
            }
            m = m * (1.0 / float(pa.ratio))
            var inv = 0.0
            wg_rms_inv_into(m * m, pa.hs, pa.eps, 0u, inv)
            let v = m * inv * gain[pa.nbase + tid]
            kv[tid] = v
            barrier()
            if (done) {
                let o = prep_rope(v, tid, p0)
                let at = uint64(pa.pbase) + uint64(reg) * uint64(pa.pstride) + uint64(b * pa.hs + tid)
                let code = cvt_ue4m3(abs(o)) | ((float_bits_to_uint(o) >> 31u) << 7u)
                pool8[at] = uint8(code)
                pool[at] = float16(f8_e4m3_f32(code))
            }
        } else {
            let qb = row * pa.prow + pa.hs + (role - 1u) * pa.hs
            let q0 = y[qb + tid]
            var inv = 0.0
            wg_rms_inv_into(q0 * q0, pa.hs, pa.eps, 0u, inv)
            let v = q0 * inv * gain[pa.nbase + pa.hs + tid]
            kv[tid] = v
            barrier()
            y[qb + tid] = prep_rope(v, tid, pos)
        }
    }
}

//! `QsaPrepCuT`: the token step's indexer store, FP8 pool and query prep in one launch
[cuda_dispatch(name = "qsa_prep_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaPrep : QsaPrepCuT {
    [cuda_kernel(local_size_x = 128, name = "qsa_prep_cls_cuda")]
    def run {
        qsa_prep_body()
    }
}

let QSA_SCORE_MMA_KEYS = 128u   //! the blocks a workgroup of `QsaScoreMmaCuT` scores: sixteen a warp

//! what the FP8 score products share: a lane's pair of a key word's bytes
[ |> template_struct_instance]
class template QsaKeyPairT {
    //! the pair of bytes lane `t` takes of a key word's eight-byte half `(lo, hi)`: bytes 2t and 2t + 1
    def key_pair(lo, hi, t : uint) : uint => ((t < 2u ? lo : hi) >> ((t & 1u) * 16u)) & 0xFFFFu
}

//! the token step's indexer scores over FP8 pooled keys on the f16 product: a warp takes sixteen of a row's blocks against the
//! row's query heads - eight at most - a k step of sixteen key elements a product. A lane's fragment words are pairs of a key's bytes through
//! one convert each (`cvt_e4m3x2_f16x2`) - no key element is widened to a float - and pairs of the head's elements rounded to
//! halves; the lanes that hold a block's head sums add their rectified pairs. A row's launch is `gl_NumWorkGroups / rows`
//! workgroups, the blocks its context reaches; a workgroup past what its row sees writes nothing. The sums' order is the
//! product's: a score is the scalar stamps' to a rounding, not bit for bit
[ |> template_struct_instance]
class template QsaScoreMmaCuT : QsaKeyPairT {
    @ssbo @binding = 0 @role = "read" y2 : array<float2>      //! the projected rows as float pairs: the roped query heads
    @ssbo @binding = 1 @role = "read" tok : array<uint>       //! the token block as words
    @ssbo @binding = 2 @role = "read" pool4 : array<uint4>    //! the pooled-key rows, sixteen FP8 bytes a word
    @ssbo @binding = 3 @role = "write" score : array<float>   //! the scores [rows x cap]
    @kargs pa : GkQsaArgs

    def qsa_score_mma_body {
        let row_wgs = gl_NumWorkGroups.x / pa.rows
        let row = gl_WorkGroupID.x / row_wgs
        let wb = (gl_WorkGroupID.x - row * row_wgs) * QSA_SCORE_MMA_KEYS
        let inrow = row < pa.rows
        let pos = inrow ? (pa.wtok != 0u ? tok[row * QSA_TOK_WORDS] : pa.pos0 + row) : 0u
        let nseen = inrow ? (pos + 1u) / pa.ratio : 0u
        if (wb >= nseen) {
            return
        }
        let lane = gl_SubgroupInvocationID
        let g = lane >> 2u
        let t = lane & 3u
        let b0 = wb + (gl_LocalInvocationID.x / 32u) * 16u + g
        let b1 = b0 + 8u
        let kreg = uint64(pa.pbase) + uint64(qsa_row_region_wide(tok, pa, row)) * uint64(pa.pstride)
        let k0 = (kreg + uint64(min(b0, nseen - 1u) * pa.hs)) / 16ul   // a block past what the row sees reads its last seen block's key: its score is not stored
        let k1 = (kreg + uint64(min(b1, nseen - 1u) * pa.hs)) / 16ul
        let qb = (((pa.row0 + row) * pa.prow + pa.hs) + g * pa.hs) / 2u + t
        var f : coopmatAcc_f32_16x16
        for [unroll] (ks in range(8)) {
            let w0 = pool4[k0 + uint64(ks)]
            let w1 = pool4[k1 + uint64(ks)]
            var a : coopmatA_f16_16x16
            mma_frag_set(a, 0, cvt_e4m3x2_f16x2(key_pair(w0.x, w0.y, t)))
            mma_frag_set(a, 1, cvt_e4m3x2_f16x2(key_pair(w1.x, w1.y, t)))
            mma_frag_set(a, 2, cvt_e4m3x2_f16x2(key_pair(w0.z, w0.w, t)))
            mma_frag_set(a, 3, cvt_e4m3x2_f16x2(key_pair(w1.z, w1.w, t)))
            var qlo = 0u
            var qhi = 0u
            if (g < pa.nh) {
                qlo = packHalf2x16(y2[qb + uint(ks) * 8u])
                qhi = packHalf2x16(y2[qb + uint(ks) * 8u + 4u])
            }
            var b : coopmatB_f16_16x16
            mma_frag_set(b, 0, qlo)
            mma_frag_set(b, 1, qhi)
            mma_frag_set(b, 2, 0u)
            mma_frag_set(b, 3, 0u)
            f = coopmatMulAdd(a, b, f)
        }
        let s0 = max(mma_acc_get(f, 0), 0.0) + max(mma_acc_get(f, 1), 0.0)   // block b0's heads 2t and 2t + 1, rectified
        let s1 = max(mma_acc_get(f, 2), 0.0) + max(mma_acc_get(f, 3), 0.0)   // block b1's
        let p0 = s0 + subgroupShuffleXor(s0, 1u)   // a block's four lanes hold its eight head columns: pairs, then the pairs' pair
        let p1 = s1 + subgroupShuffleXor(s1, 1u)
        let n0 = p0 + subgroupShuffleXor(p0, 2u)
        let n1 = p1 + subgroupShuffleXor(p1, 2u)
        if (t == 0u) {
            if (b0 < nseen) {
                score[row * pa.cap + b0] = n0 * pa.wscale
            }
            if (b1 < nseen) {
                score[row * pa.cap + b1] = n1 * pa.wscale
            }
        }
    }
}

[cuda_dispatch(name = "qsa_score_mma_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaScoreMma : QsaScoreMmaCuT {
    [cuda_kernel(local_size_x = 256, name = "qsa_score_mma_cls_cuda")]
    def run {
        qsa_score_mma_body()
    }
}

let QSA_SCORE_ROWS_KEYS = 64u   //! the blocks a workgroup of `QsaScoreRowsCuT` scores: sixteen a warp, four warps - seven workgroups an SM where 256 threads fit three
let QSA_FRAG_BYTES = 4096l       //! a fragment of rows in `QsaQueryFragCuT`'s plane: eight k steps of thirty-two lanes, a uint4 each

//! a window's query heads in the order the score product reads them: the B-fragment words of a fragment of rows (`16 / nh`
//! rows, their `nh` heads the sixteen columns), a k step and a lane as one uint4 - the two column halves' (k low, k high)
//! pairs - so a warp's load of a k step is thirty-two words in a row, where the heads as rows spread it over sixteen
//! vectors four times. Row `r` here is the query stamp's row `r` (halves, a word a pair: [row][head][hs]); a row past
//! `pa.rows` lays zeros. A uint4 an invocation: the grid is the fragments of rows, 256 threads each
[ |> template_struct_instance]
class template QsaQueryFragCuT {
    @ssbo @binding = 0 @role = "read" q2 : array<uint>      //! the rows' query heads as halves, a word a pair
    @ssbo @binding = 1 @role = "write" qf : array<uint4>    //! the fragments' words: [fragment][k step][lane]
    @kargs pa : GkQsaArgs

    def qsa_query_frag_body {
        let e = gl_GlobalInvocationID.x
        let lane = e & 31u
        let ks = (e >> 5u) & 7u
        let g = lane >> 2u
        let t = lane & 3u
        let frag_half_rows = 8u / pa.nh
        let ra = (e >> 8u) * 2u * frag_half_rows + g / pa.nh
        let rb = ra + frag_half_rows
        let at = ((g % pa.nh) * pa.hs) / 2u + t + ks * 8u
        var w = uint4(0u, 0u, 0u, 0u)
        if (ra < pa.rows) {
            w.x = q2[(ra * pa.nh * pa.hs) / 2u + at]
            w.y = q2[(ra * pa.nh * pa.hs) / 2u + at + 4u]
        }
        if (rb < pa.rows) {
            w.z = q2[(rb * pa.nh * pa.hs) / 2u + at]
            w.w = q2[(rb * pa.nh * pa.hs) / 2u + at + 4u]
        }
        qf[e] = w
    }
}

[cuda_dispatch(name = "qsa_query_frag_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaQueryFrag : QsaQueryFragCuT {
    [cuda_kernel(local_size_x = 256, name = "qsa_query_frag_cls_cuda")]
    def run {
        qsa_query_frag_body()
    }
}

//! a chunk of a prompt window's rows scored over FP8 pooled keys on the f16 product, the keys read once for every row: a warp
//! holds sixteen blocks' keys as fragment words in its registers and takes the chunk's rows a fragment's sixteen columns at a
//! time - `16 / nh` rows by their `nh` query heads - the lanes that hold a row's head sums adding their rectified pairs. A
//! block a row sees scores as `QsaScoreMmaCuT` scores it, bit for bit (the product's sums in the same order); a block it does
//! not see scores -1, under every seen one, over the whole capacity. Row `r` of the chunk sits at position `pos0 + r`; the
//! query heads are `QsaQueryFragCuT`'s words, bound at the chunk's first fragment of rows - a lane's four words of a k step
//! are one load, the warp's thirty-two in a row; read as halves a (row, head) vector they are four loads a lane over
//! sixteen vectors. The keys are the region's, bound at its first byte. The
//! heads are two, four or eight. The grid is `qsa_score_rows_wgs`: the workgroups that cover the keys, once a slice of the
//! chunk's rows - a short context's few key workgroups leave the card idle while each walks a thousand rows
[ |> template_struct_instance]
class template QsaScoreRowsCuT : QsaKeyPairT {
    @ssbo @binding = 0 @role = "read" qf : array<uint4>       //! the chunk's query heads in fragment order: [fragment][k step][lane]
    @ssbo @binding = 1 @role = "read" pool4 : array<uint4>    //! the region's pooled-key rows, sixteen FP8 bytes a word
    @ssbo @binding = 2 @role = "write" score : array<float>   //! the scores [rows x cap]
    @kargs pa : GkQsaArgs

    //! row `row`'s score of block `b`: `sum` scaled where the row sees the block
    def store_score(row, b : uint; sum : float) {
        if (row < pa.rows) {
            score[row * pa.cap + b] = b < (pa.pos0 + row + 1u) / pa.ratio ? sum * pa.wscale : -1.0
        }
    }

    //! the rows a slice of the chunk takes where the grid cuts it into `slices`: whole fragments of rows
    def slice_rows_of(slices : uint) : uint {
        let frag = 16u / pa.nh
        return (((pa.rows + frag - 1u) / frag + slices - 1u) / slices) * frag
    }

    [arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#cuda-token-step-shapes")]
    def qsa_score_rows_body {
        let key_wgs = pa.cap / QSA_SCORE_ROWS_KEYS   // the workgroups that cover the keys once; the grid is that many a slice of the chunk's rows
        let wb = (gl_WorkGroupID.x % key_wgs) * QSA_SCORE_ROWS_KEYS
        let lane = gl_SubgroupInvocationID
        let g = lane >> 2u
        let t = lane & 3u
        let b0 = wb + (gl_LocalInvocationID.x / 32u) * 16u + g
        let b1 = b0 + 8u
        let last_row_blocks = (pa.pos0 + pa.rows) / pa.ratio
        let live = wb < last_row_blocks
        var kw : uint[32]
        for [unroll] (z in range(32)) {
            kw[z] = 0u
        }
        if (live) {   // a block past them reads the last seen block's key: no row's score of it is its sum
            let k0 = (uint64(pa.pbase) + uint64(min(b0, last_row_blocks - 1u)) * uint64(pa.hs)) / 16ul
            let k1 = (uint64(pa.pbase) + uint64(min(b1, last_row_blocks - 1u)) * uint64(pa.hs)) / 16ul
            for [unroll] (ks in range(8)) {
                let w0 = pool4[k0 + uint64(ks)]
                let w1 = pool4[k1 + uint64(ks)]
                kw[ks * 4] = cvt_e4m3x2_f16x2(key_pair(w0.x, w0.y, t))
                kw[ks * 4 + 1] = cvt_e4m3x2_f16x2(key_pair(w1.x, w1.y, t))
                kw[ks * 4 + 2] = cvt_e4m3x2_f16x2(key_pair(w0.z, w0.w, t))
                kw[ks * 4 + 3] = cvt_e4m3x2_f16x2(key_pair(w1.z, w1.w, t))
            }
        }
        let frag_half_rows = 8u / pa.nh
        let row_head_lanes = pa.nh / 2u
        let slice_rows = slice_rows_of(gl_NumWorkGroups.x / key_wgs)
        var row0 = (gl_WorkGroupID.x / key_wgs) * slice_rows
        let row_end = min(row0 + slice_rows, pa.rows)
        while (row0 < row_end) {
            var f : coopmatAcc_f32_16x16
            for [unroll] (k in range(8)) {
                mma_acc_set(f, k, 0.0)
            }
            if (live) {
                let fw = (row0 / (2u * frag_half_rows)) * 256u + lane
                for [unroll] (ks in range(8)) {
                    var a : coopmatA_f16_16x16
                    mma_frag_set(a, 0, kw[ks * 4])
                    mma_frag_set(a, 1, kw[ks * 4 + 1])
                    mma_frag_set(a, 2, kw[ks * 4 + 2])
                    mma_frag_set(a, 3, kw[ks * 4 + 3])
                    let qw = qf[fw + uint(ks) * 32u]
                    var b : coopmatB_f16_16x16
                    mma_frag_set(b, 0, qw.x)
                    mma_frag_set(b, 1, qw.y)
                    mma_frag_set(b, 2, qw.z)
                    mma_frag_set(b, 3, qw.w)
                    f = coopmatMulAdd(a, b, f)
                }
            }
            var b0_lo_row = max(mma_acc_get(f, 0), 0.0) + max(mma_acc_get(f, 1), 0.0)
            var b1_lo_row = max(mma_acc_get(f, 2), 0.0) + max(mma_acc_get(f, 3), 0.0)
            var b0_hi_row = max(mma_acc_get(f, 4), 0.0) + max(mma_acc_get(f, 5), 0.0)
            var b1_hi_row = max(mma_acc_get(f, 6), 0.0) + max(mma_acc_get(f, 7), 0.0)
            if (pa.nh >= 4u) {   // a row's heads on two lanes, then on four: pairs, then the pairs' pair
                b0_lo_row += subgroupShuffleXor(b0_lo_row, 1u)
                b1_lo_row += subgroupShuffleXor(b1_lo_row, 1u)
                b0_hi_row += subgroupShuffleXor(b0_hi_row, 1u)
                b1_hi_row += subgroupShuffleXor(b1_hi_row, 1u)
            }
            if (pa.nh == 8u) {
                b0_lo_row += subgroupShuffleXor(b0_lo_row, 2u)
                b1_lo_row += subgroupShuffleXor(b1_lo_row, 2u)
                b0_hi_row += subgroupShuffleXor(b0_hi_row, 2u)
                b1_hi_row += subgroupShuffleXor(b1_hi_row, 2u)
            }
            if (t % row_head_lanes == 0u) {
                let ra = row0 + (2u * t) / pa.nh
                store_score(ra, b0, b0_lo_row)
                store_score(ra, b1, b1_lo_row)
                store_score(ra + frag_half_rows, b0, b0_hi_row)
                store_score(ra + frag_half_rows, b1, b1_hi_row)
            }
            row0 += 2u * frag_half_rows
        }
    }
}

let QSA_SCORE_ROWS_FILL = 4096l   //! the workgroups a score launch fills the card with: where the keys take fewer, the chunk's rows split into slices

//! `QsaScoreRowsCuT`'s grid for `rows` rows over a plane of `cap` blocks: the keys' workgroups times the slices of rows -
//! whole fragments of rows each, as many slices as bring the grid to `QSA_SCORE_ROWS_FILL`
def qsa_score_rows_wgs(cap, rows, nh : int64) : int64 {
    let key_wgs = cap / int64(QSA_SCORE_ROWS_KEYS)
    let frags = (rows * nh + 15l) / 16l
    return key_wgs * clamp(QSA_SCORE_ROWS_FILL / key_wgs, 1l, max(frags, 1l))   // rounded down: keys that nearly fill the card take one slice, their bytes read once
}

//! true where `QsaScoreRowsCuT` scores a window: keys of 128 and two, four or eight query heads
def qsa_score_rows_fits(hs, nh : int64) : bool => hs == 128l && (nh == 2l || nh == 4l || nh == 8l)

[cuda_dispatch(name = "qsa_score_rows_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaScoreRows : QsaScoreRowsCuT {
    [cuda_kernel(local_size_x = 128, name = "qsa_score_rows_cls_cuda")]
    def run {
        qsa_score_rows_body()
    }
}

[cuda_dispatch(name = "qsa_score_wide_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaScoreWide : QsaScoreWideCuT {
    [cuda_kernel(local_size_x = 256, name = "qsa_score_wide_cls_cuda")]
    def run {
        qsa_score_wide_body()
    }
}

[cuda_dispatch(name = "qsa_score_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaScore : QsaScoreT {
    override WIDE = true

    [cuda_kernel(local_size_x = 256, name = "qsa_score_cls_cuda")]
    def run {
        qsa_score_body()
    }
}

//! the window's scores off the f16 matrix tile: the query stamp that also lands the heads as halves (`Q16`), the tile's feed ...
[cuda_dispatch(name = "qsa_query_f16_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaQueryF16 : QsaQueryT {
    override Q16 = true

    [cuda_kernel(local_size_x = 128, name = "qsa_query_f16_cls_cuda")]
    def run {
        qsa_query_body()
    }
}

//! ... and the score stamp over the tile's products (`DOTS`)
[cuda_dispatch(name = "qsa_score_dots_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaScoreDots : QsaScoreT {
    override DOTS = true

    [cuda_kernel(local_size_x = 256, name = "qsa_score_dots_cls_cuda")]
    def run {
        qsa_score_body()
    }
}

[cuda_dispatch(name = "qsa_select_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaSelect : QsaSelectT {
    [cuda_kernel(local_size_x = 256, name = "qsa_select_cls_cuda")]
    def run {
        qsa_select_body()
    }
}

//! `QsaSelectT` with its bar found two bits a pass (`PAIRS`)
[cuda_dispatch(name = "qsa_select_pairs_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaSelectPairs : QsaSelectT {
    override PAIRS = true

    [cuda_kernel(local_size_x = 256, name = "qsa_select_pairs_cls_cuda")]
    def run {
        qsa_select_body()
    }
}

//! `QsaSelectT` with its bar's bin off a histogram, the bar by rank in the bin (`HIST`)
[cuda_dispatch(name = "qsa_select_hist_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaSelectHist : QsaSelectT {
    override PAIRS = true
    override HIST = true

    [cuda_kernel(local_size_x = 256, name = "qsa_select_hist_cls_cuda")]
    def run {
        qsa_select_body()
    }
}

let QSA_SELW_WG = 1024u   //! `QsaSelectWideCuT`'s threads a row: two histogram bins a thread
let QSA_SELW_REG = 8u    //! the scores a thread of it holds in registers: a mask byte's blocks

let SELX_BIN = 0        //! `QsaSelWgT.selx`: the bar's bin,
let SELX_AHEAD = 1      //! ... the scores above that bin,
let SELX_COUNT = 2      //! ... the bin's count,
let SELX_GATHERED = 3   //! ... the bin's scores gathered so far,
let SELX_BAR = 4        //! ... the bar,
let SELX_ABOVE = 5      //! ... and the bin's scores above the bar

//! what the 1,024-thread selections share: the workgroup's shared words and its reductions over them
[ |> template_struct_instance]
class template QsaSelWgT {
    @workgroup selc : uint[64]     //! the bar bin's scores
    @workgroup selx : uint[8]      //! the row's words every thread reads, the `SELX_*` places
    @workgroup selr : uint[64]     //! a reduction's subgroup partials, two slots: a reduction never writes the slot the last one read

    def selw_bin(bits, top : uint) : uint => min((top - bits) >> QSA_SEL_BIN_SHIFT, QSA_SEL_BINS - 1u)

    //! the set bits of a mask byte
    def selw_ones(b : uint) : uint {
        let pairs = b - ((b >> 1u) & 0x55u)
        let quads = (pairs & 0x33u) + ((pairs >> 2u) & 0x33u)
        return (quads + (quads >> 4u)) & 0x0Fu
    }

    //! the workgroup's largest `v`: a subgroup's by shuffles, the subgroups' behind one barrier - each subgroup reduces the partials itself
    def selw_max_into(v, slot : uint; var top : uint&) {
        var m = v
        for [unroll] (k in range(5)) {
            m = max(m, subgroupShuffleXor(m, 1u << uint(k)))
        }
        if (gl_SubgroupInvocationID == 0u) {
            selr[slot * 32u + gl_SubgroupID] = m
        }
        barrier()
        var g = selr[slot * 32u + gl_SubgroupInvocationID]
        for [unroll] (k in range(5)) {
            g = max(g, subgroupShuffleXor(g, 1u << uint(k)))
        }
        top = g
    }

    //! the workgroup's sum of `v`, the same way
    def selw_sum_into(v, slot : uint; var tot : uint&) {
        var m = v
        for [unroll] (k in range(5)) {
            m += subgroupShuffleXor(m, 1u << uint(k))
        }
        if (gl_SubgroupInvocationID == 0u) {
            selr[slot * 32u + gl_SubgroupID] = m
        }
        barrier()
        var g = selr[slot * 32u + gl_SubgroupInvocationID]
        for [unroll] (k in range(5)) {
            g += subgroupShuffleXor(g, 1u << uint(k))
        }
        tot = g
    }

    //! the sum of `v` over the threads ahead of this one: a subgroup's prefix by shuffles, then the subgroups' totals' prefix
    def selw_prefix_into(v, slot : uint; var cum : uint&) {
        let lane = gl_SubgroupInvocationID
        var pre = v
        for [unroll] (k in range(5)) {
            let o = subgroupShuffle(pre, (lane - (1u << uint(k))) & 31u)
            if (lane >= (1u << uint(k))) {
                pre += o
            }
        }
        if (lane == 31u) {
            selr[slot * 32u + gl_SubgroupID] = pre
        }
        barrier()
        var wp = selr[slot * 32u + lane]
        for [unroll] (k in range(5)) {
            let o = subgroupShuffle(wp, (lane - (1u << uint(k))) & 31u)
            if (lane >= (1u << uint(k))) {
                wp += o
            }
        }
        let prior = subgroupShuffle(wp, (gl_SubgroupID - 1u) & 31u)
        cum = (gl_SubgroupID == 0u ? 0u : prior) + pre - v
    }
}

//! the token step's selection on a workgroup of `QSA_SELW_WG` threads a row, `QsaSelectT`'s masks bit for bit: a thread owns
//! a mask byte's blocks (a byte a thread up to 8,192 seen blocks, more past them, read off the plane a pass), so a row's
//! scores sit over four times the subgroups of the 256-thread stamps - a row's selection runs on one SM, and what it waits
//! on there is subgroups ready to issue. The bar's bin comes off the histogram of the scores' bit patterns
//! (`QSA_SEL_BINS`, `QSA_SEL_BIN_SHIFT`), the bar by rank among that bin's scores; a bin of more than `QSA_SEL_CAND`
//! (a row of ties) takes a bit a pass. The ties at the bar are kept in block order: a prefix over the threads. The row's
//! pick list is written here too, `QsaListT`'s word for word - a thread's kept blocks land past the count the threads ahead
//! of it kept - so the token step launches no list kernel between its selection and its attention
[ |> template_struct_instance]
class template QsaSelectWideCuT : QsaSelWgT {
    @ssbo @binding = 0 @role = "read" score : array<float>   //! the scores [rows x cap]
    @ssbo @binding = 1 @role = "read" tok : array<uint>      //! the token block as words
    @ssbo @binding = 2 @role = "readwrite" mask8 : array<uint8>  //! the masks as bytes: `cap / 8` a row, a block a bit; a thread reads back the bytes it wrote, for its list
    @ssbo @binding = 3 @role = "write" lst : array<uint>     //! the rows' pick lists, `QsaListT`'s: `lw` words a row
    @kargs pa : GkQsaArgs
    @workgroup selh : uint[2048]   //! the histogram
    def qsa_select_wide_body {   // nolint:STYLE037,STYLE038 - the histogram, the rank, the ties' prefix and the mask over one register set
        let row = gl_WorkGroupID.x
        let tid = gl_LocalInvocationID.x
        let pos = pa.wtok != 0u ? tok[row * QSA_TOK_WORDS] : pa.pos0 + row
        let seen = (pos + 1u) / pa.ratio
        let whole = seen <= pa.keep
        let own_bytes = max((seen + 8u * QSA_SELW_WG - 1u) / (8u * QSA_SELW_WG), 1u)
        let b0 = tid * own_bytes * 8u
        let sb = row * pa.cap + b0
        let mine = b0 < seen ? min(own_bytes * 8u, seen - b0) : 0u
        var sc : uint[8]
        for [unroll] (z in range(8)) {
            sc[z] = 0u
            if (!whole && uint(z) < mine) {
                sc[z] = float_bits_to_uint(score[sb + uint(z)])
            }
        }
        var bar = 0u
        var need = 0u
        var before = 0u
        if (!whole) {   // a row that keeps every seen block searches no bar: every thread of the workgroup takes this branch alike
            var mxb = 0u
            for [unroll] (z in range(8)) {
                mxb = max(mxb, sc[z])   // an empty slot holds 0, under every score
            }
            var i0 = QSA_SELW_REG
            while (i0 < mine) {
                mxb = max(mxb, float_bits_to_uint(score[sb + i0]))
                i0++
            }
            selh[tid] = 0u
            selh[tid + QSA_SELW_WG] = 0u
            if (tid == 0u) {
                selx[SELX_GATHERED] = 0u
            }
            var top = 0u
            selw_max_into(mxb, 0u, top)
            for [unroll] (z in range(8)) {
                if (uint(z) < mine) {
                    let _h = atomicAdd(selh[selw_bin(sc[z], top)], 1u)
                }
            }
            var i1 = QSA_SELW_REG
            while (i1 < mine) {
                let _h = atomicAdd(selh[selw_bin(float_bits_to_uint(score[sb + i1]), top)], 1u)
                i1++
            }
            barrier()
            let own0 = selh[tid * 2u]   // thread t owns two bins, thread 0 the two of the largest scores
            let own1 = selh[tid * 2u + 1u]
            var ahead = 0u
            selw_prefix_into(own0 + own1, 1u, ahead)
            if (ahead < pa.keep && ahead + own0 >= pa.keep) {
                selx[SELX_BIN] = tid * 2u
                selx[SELX_AHEAD] = ahead
                selx[SELX_COUNT] = own0
            } elif (ahead + own0 < pa.keep && ahead + own0 + own1 >= pa.keep) {
                selx[SELX_BIN] = tid * 2u + 1u
                selx[SELX_AHEAD] = ahead + own0
                selx[SELX_COUNT] = own1
            }
            barrier()
            let xbin = selx[SELX_BIN]
            let xcount = selx[SELX_COUNT]
            if (xcount <= QSA_SEL_CAND) {   // every thread reads the one count: the branch is the workgroup's
                for [unroll] (z in range(8)) {
                    if (uint(z) < mine && selw_bin(sc[z], top) == xbin) {
                        selc[atomicAdd(selx[SELX_GATHERED], 1u)] = sc[z]
                    }
                }
                var i3 = QSA_SELW_REG
                while (i3 < mine) {
                    let k = float_bits_to_uint(score[sb + i3])
                    if (selw_bin(k, top) == xbin) {
                        selc[atomicAdd(selx[SELX_GATHERED], 1u)] = k
                    }
                    i3++
                }
                barrier()
                let bar_rank = pa.keep - selx[SELX_AHEAD]
                if (tid < xcount) {
                    let v = selc[tid]
                    var gt = 0u
                    var ge = 0u
                    for [unroll] (q in range(64)) {
                        if (uint(q) < xcount) {
                            gt += selc[q] > v ? 1u : 0u
                            ge += selc[q] >= v ? 1u : 0u
                        }
                    }
                    if (gt < bar_rank && bar_rank <= ge) {
                        selx[SELX_BAR] = v
                        selx[SELX_ABOVE] = gt
                    }
                }
                barrier()
                bar = selx[SELX_BAR]
                need = pa.keep - (selx[SELX_AHEAD] + selx[SELX_ABOVE])
            } else {
                var bit = 32u
                while (bit > 0u) {
                    bit--
                    let cand = bar | (1u << bit)
                    var c = 0u
                    for [unroll] (z in range(8)) {
                        c += uint(z) < mine && sc[z] >= cand ? 1u : 0u
                    }
                    var i4 = QSA_SELW_REG
                    while (i4 < mine) {
                        c += float_bits_to_uint(score[sb + i4]) >= cand ? 1u : 0u
                        i4++
                    }
                    var tot = 0u
                    selw_sum_into(c, bit & 1u, tot)
                    if (tot >= pa.keep) {
                        bar = cand
                    }
                }
                var above = 0u
                for [unroll] (z in range(8)) {
                    above += uint(z) < mine && sc[z] > bar ? 1u : 0u
                }
                var i5 = QSA_SELW_REG
                while (i5 < mine) {
                    above += float_bits_to_uint(score[sb + i5]) > bar ? 1u : 0u
                    i5++
                }
                var atot = 0u
                selw_sum_into(above, 1u, atot)
                need = pa.keep - min(atot, pa.keep)
            }
            var ties = 0u
            for [unroll] (z in range(8)) {
                ties += uint(z) < mine && sc[z] == bar ? 1u : 0u
            }
            var i6 = QSA_SELW_REG
            while (i6 < mine) {
                ties += float_bits_to_uint(score[sb + i6]) == bar ? 1u : 0u
                i6++
            }
            selw_prefix_into(ties, 0u, before)
        }
        let mb = (pa.row0 + row) * (pa.cap / 8u)
        var first = 0u
        for [unroll] (z in range(8)) {
            if (uint(z) < mine) {
                var on = whole || sc[z] > bar
                if (!whole && sc[z] == bar) {
                    on = before < need
                    before++
                }
                if (on) {
                    first = first | (1u << uint(z))
                }
            }
        }
        mask8[mb + tid * own_bytes] = uint8(first)
        var wi = 1u
        while (wi < own_bytes) {
            var byte = 0u
            var k2 = 0u
            while (k2 < 8u) {
                let bi = wi * 8u + k2
                if (bi < mine) {
                    let k = float_bits_to_uint(score[sb + bi])
                    var on = whole || k > bar
                    if (!whole && k == bar) {
                        on = before < need
                        before++
                    }
                    if (on) {
                        byte = byte | (1u << k2)
                    }
                }
                k2++
            }
            mask8[mb + tid * own_bytes + wi] = uint8(byte)
            wi++
        }
        var rest = own_bytes * QSA_SELW_WG + tid
        while (rest < pa.cap / 8u) {
            mask8[mb + rest] = 0u8
            rest += QSA_SELW_WG
        }
        var kept = selw_ones(first)
        var wc = 1u
        while (wc < own_bytes) {
            kept += selw_ones(uint(mask8[mb + tid * own_bytes + wc]))
            wc++
        }
        var at = 0u
        selw_prefix_into(kept, 1u, at)
        let lb = (pa.row0 + row) * pa.lw
        var wl = 0u
        while (wl < own_bytes) {
            let bits = wl == 0u ? first : uint(mask8[mb + tid * own_bytes + wl])
            for [unroll] (z in range(8)) {
                if (((bits >> uint(z)) & 1u) != 0u) {
                    if (at < pa.keep) {
                        lst[lb + 1u + at] = b0 + wl * 8u + uint(z)
                    }
                    at++
                }
            }
            wl++
        }
        if (tid == 0u) {
            let total = min(seen, pa.keep)
            let tail = (pos + 1u) % pa.ratio != 0u
            if (tail) {
                lst[lb + 1u + total] = seen   // the block the row has not finished: its cells always attend
            }
            lst[lb] = total + (tail ? 1u : 0u)
        }
    }
}

[cuda_dispatch(name = "qsa_select_wide_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaSelectWide : QsaSelectWideCuT {
    [cuda_kernel(local_size_x = 1024, name = "qsa_select_wide_cls_cuda")]
    def run {
        qsa_select_wide_body()
    }
}

let QSA_SELP_PARTS = 64u                                   //! the parts a row's scratch holds: a part `8 * QSA_SELW_WG` blocks
let QSA_SELP_HIST = QSA_SELP_PARTS                         //! a row's scratch words: the parts' largest scores, then the histogram,
let QSA_SELP_CANDN = QSA_SELP_HIST + QSA_SEL_BINS          //! ... the bar bin's scores gathered so far,
let QSA_SELP_CAND = QSA_SELP_CANDN + 1u                    //! ... those scores,
let QSA_SELP_CANDP = QSA_SELP_CAND + QSA_SEL_CAND          //! ... the part each of them sits in,
let QSA_SELP_CANDB = QSA_SELP_CANDP + QSA_SEL_CAND         //! ... and the block each of them is,
let QSA_SELP_INFO = QSA_SELP_CANDB + QSA_SEL_CAND          //! ... the row's words the stages hand on, eight of them:
let QSA_SELP_AHEAD = QSA_SELP_INFO + 1u                    //! ... the scores above the bar's bin,
let QSA_SELP_BIN_COUNT = QSA_SELP_INFO + 2u                //! ... that bin's count,
let QSA_SELP_BAR = QSA_SELP_INFO + 3u                      //! ... the bar,
let QSA_SELP_NEED = QSA_SELP_INFO + 4u                     //! ... and the ties the row keeps;
let QSA_SELP_TIES = QSA_SELP_INFO + 8u                     //! ... a part's scores at the bar,
let QSA_SELP_ABOVE = QSA_SELP_TIES + QSA_SELP_PARTS        //! ... and above it
let QSA_SELP_WORDS = QSA_SELP_ABOVE + QSA_SELP_PARTS

let QSA_STAGE_PART_MAX = 1   //! `QsaSelectPartsCuT.STAGE`: a part's largest score, the histogram cleared
let QSA_STAGE_BINS = 2       //! ... the row's scores onto the histogram's bins
let QSA_STAGE_BAR_BIN = 3    //! ... the bar's bin, its scores gathered, the mask bytes over it
let QSA_STAGE_BAR = 4        //! ... one workgroup a row: the bar by rank, the kept blocks of its bin
let QSA_STAGE_LISTS = 5      //! ... a token step's pick lists

//! The token step's selection over a row that sees more blocks than `QsaSelectWideCuT`'s threads hold in registers: a
//! workgroup a PART of `8 * QSA_SELW_WG` blocks, a thread its part's eight scores in registers, the parts of a row on as
//! many SMs - where the one workgroup a row re-reads a thread's blocks off the plane every pass, on one SM. Four launches
//! for the masks and a fifth for the pick lists,
//! `STAGE` each, what the parts of a row share in the row's scratch words (`scr`, `QSA_SELP_WORDS` a row): (1) a part's
//! largest score, the histogram cleared; (2) the row's scores onto the histogram's bins under the row's largest;
//! (3) the bar's bin, found by every part alike, the part's scores of that bin with the part and the block each is, its
//! count of the scores over that bin, and the part's mask bytes with the blocks over the bin set; (4) ONE workgroup a
//! row: the bar by rank among the bin's scores, each part's scores at the bar and above it, and the bin's kept blocks set
//! in the mask - or, where the bin holds more than `QSA_SEL_CAND` (a row of ties), a bit a pass over the whole row as
//! `QsaSelectWideCuT` searches it, then one more pass for the parts' counts and the mask; (5) a token step's rows alone:
//! the part's mask bytes again and its pick-list entries, the list's places counted over the parts ahead of it. A
//! window's list kernel reads the masks the fourth launch left. The masks and the lists are
//! `QsaSelectWideCuT`'s bit for bit. The grid is the rows by the parts the launch gives a row, the fourth launch's the rows
[ |> template_struct_instance]
class template QsaSelectPartsCuT : QsaSelWgT {
    @template_constant STAGE : int = 1   //!< the launch a stamp is, a `QSA_STAGE_*`: the stamping macro takes the number
    @ssbo @binding = 0 @readonly score : array<float>   //! the scores [rows x cap]
    @ssbo @binding = 1 @readonly tok : array<uint>      //! the token block as words
    @ssbo @binding = 2 mask8 : array<uint8>             //! the masks as bytes: `cap / 8` a row, a block a bit
    @ssbo @binding = 3 lst : array<uint>                //! the rows' pick lists, `QsaListT`'s: `lw` words a row
    @ssbo @binding = 4 scr : array<uint>                //! the rows' scratch words
    @ssbo @binding = 5 @readonly score4 : array<uint4>  //! the scores again, four a word: a thread's eight are two loads, the warp's in a row
    @ssbo @binding = 6 maskw : array<uint>              //! the masks again as words, `cap / 32` a row: the fourth launch sets the bar bin's kept blocks a bit at a time
    @workgroup selh : uint[2048]                        //! a part's histogram: the row's words take a part's counts a bin, not a score at a time
    @kargs pa : GkQsaArgs

    //! the row's largest score off the parts' largest, the workgroup's every thread
    def selp_top(sr, parts : uint; var top : uint&) {
        let tid = gl_LocalInvocationID.x
        var pm = 0u
        if (tid < parts) {
            pm = scr[sr + tid]
        }
        selw_max_into(pm, 0u, top)
    }

    def qsa_select_parts_body {   // nolint:STYLE037,STYLE038 - five stages over one prologue and one register set, a stamp a stage
        let parts = gl_NumWorkGroups.x / pa.rows
        let row = gl_WorkGroupID.x / parts
        let part = gl_WorkGroupID.x % parts
        let tid = gl_LocalInvocationID.x
        let pos = pa.wtok != 0u ? tok[row * QSA_TOK_WORDS] : pa.pos0 + row
        let seen = (pos + 1u) / pa.ratio
        let whole = seen <= pa.keep
        let sr = row * QSA_SELP_WORDS
        static_if (STAGE == QSA_STAGE_BAR) {
            let xcount = scr[sr + QSA_SELP_BIN_COUNT]
            let ahead = scr[sr + QSA_SELP_AHEAD]
            var bar = 0u
            var need = 0u
            if (!whole) {   // the row's one workgroup: every thread takes a branch alike
                if (xcount <= QSA_SEL_CAND) {
                    if (tid < QSA_SEL_CAND) {
                        selc[tid] = tid < xcount ? scr[sr + QSA_SELP_CAND + tid] : 0u
                    }
                    barrier()
                    let bar_rank = pa.keep - ahead
                    if (tid < xcount) {
                        let v = selc[tid]
                        var gt = 0u
                        var ge = 0u
                        for [unroll] (q in range(64)) {
                            if (uint(q) < xcount) {
                                gt += selc[q] > v ? 1u : 0u
                                ge += selc[q] >= v ? 1u : 0u
                            }
                        }
                        if (gt < bar_rank && bar_rank <= ge) {
                            selx[SELX_BAR] = v
                            selx[SELX_ABOVE] = gt
                        }
                    }
                    barrier()
                    bar = selx[SELX_BAR]
                    need = pa.keep - (ahead + selx[SELX_ABOVE])
                    if (tid < QSA_SELP_PARTS) {   // a part's scores at the bar and above it: the ones its third launch counted over the bar's bin, and its share of that bin
                        var above = scr[sr + QSA_SELP_ABOVE + tid]
                        var ties = 0u
                        for [unroll] (q in range(64)) {
                            if (uint(q) < xcount && scr[sr + QSA_SELP_CANDP + uint(q)] == tid) {
                                above += selc[q] > bar ? 1u : 0u
                                ties += selc[q] == bar ? 1u : 0u
                            }
                        }
                        scr[sr + QSA_SELP_TIES + tid] = ties
                        scr[sr + QSA_SELP_ABOVE + tid] = above
                    }
                    if (tid < xcount) {   // the bar bin's score this thread ranked: kept above the bar, and at it while the ties ahead of its block leave room
                        let v = selc[tid]
                        let blk = scr[sr + QSA_SELP_CANDB + tid]
                        var kept = v > bar
                        if (v == bar) {
                            var ties_ahead = 0u
                            for [unroll] (q in range(64)) {
                                if (uint(q) < xcount && selc[q] == bar && scr[sr + QSA_SELP_CANDB + uint(q)] < blk) {
                                    ties_ahead++
                                }
                            }
                            kept = ties_ahead < need
                        }
                        if (kept) {
                            let _m = atomicOr(maskw[(pa.row0 + row) * (pa.cap / 32u) + blk / 32u], 1u << (blk & 31u))
                        }
                    }
                } else {   // a row of ties: a bit a pass over the whole row, a thread its share of the plane
                    let own = max((seen + QSA_SELW_WG - 1u) / QSA_SELW_WG, 1u)
                    let f0 = tid * own
                    let fb = row * pa.cap + f0
                    let fmine = f0 < seen ? min(own, seen - f0) : 0u
                    var bit = 32u
                    while (bit > 0u) {
                        bit--
                        let cand = bar | (1u << bit)
                        var c = 0u
                        var i4 = 0u
                        while (i4 < fmine) {
                            c += float_bits_to_uint(score[fb + i4]) >= cand ? 1u : 0u
                            i4++
                        }
                        var tot = 0u
                        selw_sum_into(c, bit & 1u, tot)
                        if (tot >= pa.keep) {
                            bar = cand
                        }
                    }
                    var above = 0u
                    var mine_ties = 0u
                    var i5 = 0u
                    while (i5 < fmine) {
                        let v5 = float_bits_to_uint(score[fb + i5])
                        above += v5 > bar ? 1u : 0u
                        mine_ties += v5 == bar ? 1u : 0u
                        i5++
                    }
                    var atot = 0u
                    selw_sum_into(above, 1u, atot)
                    need = pa.keep - min(atot, pa.keep)
                    var tie_at = 0u   // the ties of the threads ahead of this one: the row's ties are kept in block order
                    selw_prefix_into(mine_ties, 0u, tie_at)
                    if (tid < QSA_SELP_PARTS) {   // the parts' scores at the bar and above it, counted here: a thread's share of the row crosses parts
                        scr[sr + QSA_SELP_TIES + tid] = 0u
                        scr[sr + QSA_SELP_ABOVE + tid] = 0u
                    }
                    barrier()
                    var i6 = 0u
                    while (i6 < fmine) {
                        let v = float_bits_to_uint(score[fb + i6])
                        let its = (f0 + i6) / (8u * QSA_SELW_WG)
                        var kept = v > bar
                        if (v > bar) {
                            let _a = atomicAdd(scr[sr + QSA_SELP_ABOVE + its], 1u)
                        } elif (v == bar) {
                            let _t = atomicAdd(scr[sr + QSA_SELP_TIES + its], 1u)
                            kept = tie_at < need
                            tie_at++
                        }
                        if (kept) {   // the third launch set the blocks over the bar's bin; the bin's own are set here
                            let _m = atomicOr(maskw[(pa.row0 + row) * (pa.cap / 32u) + (f0 + i6) / 32u], 1u << ((f0 + i6) & 31u))
                        }
                        i6++
                    }
                }
                if (tid == 0u) {
                    scr[sr + QSA_SELP_BAR] = bar
                    scr[sr + QSA_SELP_NEED] = need
                }
            }
        } else {
            let b0 = (part * QSA_SELW_WG + tid) * 8u
            let sb = row * pa.cap + b0
            let mine = b0 < seen ? min(8u, seen - b0) : 0u
            var lo = uint4(0u, 0u, 0u, 0u)
            var hi = uint4(0u, 0u, 0u, 0u)
            if (!whole && mine > 0u) {
                lo = score4[sb / 4u]
                hi = score4[sb / 4u + 1u]
            }
            var sc : uint[8]
            sc[0] = lo.x
            sc[1] = lo.y
            sc[2] = lo.z
            sc[3] = lo.w
            sc[4] = hi.x
            sc[5] = hi.y
            sc[6] = hi.z
            sc[7] = hi.w
            for [unroll] (z in range(8)) {
                if (uint(z) >= mine) {
                    sc[z] = 0u
                }
            }
            static_if (STAGE == QSA_STAGE_PART_MAX) {
                var mxb = 0u
                for [unroll] (z in range(8)) {
                    mxb = max(mxb, sc[z])   // an empty slot holds 0, under every score
                }
                var ptop = 0u
                selw_max_into(mxb, 0u, ptop)
                if (tid == 0u) {
                    scr[sr + part] = ptop
                }
                if (part == 0u) {
                    scr[sr + QSA_SELP_HIST + tid * 2u] = 0u
                    scr[sr + QSA_SELP_HIST + tid * 2u + 1u] = 0u
                    if (tid == 0u) {
                        scr[sr + QSA_SELP_CANDN] = 0u
                    }
                }
            }
            static_if (STAGE == QSA_STAGE_BINS) {
                var top = 0u
                selp_top(sr, parts, top)
                selh[tid * 2u] = 0u
                selh[tid * 2u + 1u] = 0u
                barrier()
                var under = 0u   // the scores under every bin but the last: most of a row, counted off the histogram's words
                for [unroll] (z in range(8)) {
                    if (!whole && uint(z) < mine) {
                        let bin = selw_bin(sc[z], top)
                        if (bin == QSA_SEL_BINS - 1u) {
                            under++
                        } else {
                            let _h = atomicAdd(selh[bin], 1u)
                        }
                    }
                }
                var unders = 0u
                selw_sum_into(under, 1u, unders)
                let h0 = selh[tid * 2u]
                let h1 = selh[tid * 2u + 1u] + (tid == QSA_SELW_WG - 1u ? unders : 0u)
                if (h0 != 0u) {
                    let _a = atomicAdd(scr[sr + QSA_SELP_HIST + tid * 2u], h0)
                }
                if (h1 != 0u) {
                    let _b = atomicAdd(scr[sr + QSA_SELP_HIST + tid * 2u + 1u], h1)
                }
            }
            static_if (STAGE == QSA_STAGE_BAR_BIN) {
                var top = 0u
                selp_top(sr, parts, top)
                let own0 = scr[sr + QSA_SELP_HIST + tid * 2u]   // thread t reads two bins, thread 0 the two of the largest scores
                let own1 = scr[sr + QSA_SELP_HIST + tid * 2u + 1u]
                var ahead = 0u
                selw_prefix_into(own0 + own1, 1u, ahead)
                if (!whole) {
                    if (ahead < pa.keep && ahead + own0 >= pa.keep) {
                        selx[SELX_BIN] = tid * 2u
                        selx[SELX_AHEAD] = ahead
                        selx[SELX_COUNT] = own0
                    } elif (ahead + own0 < pa.keep && ahead + own0 + own1 >= pa.keep) {
                        selx[SELX_BIN] = tid * 2u + 1u
                        selx[SELX_AHEAD] = ahead + own0
                        selx[SELX_COUNT] = own1
                    }
                }
                barrier()
                var first = whole ? (1u << mine) - 1u : 0u   // the thread's mask byte: every seen block of a row that keeps them all, else the blocks over the bar's bin - the bin's own wait for the fourth launch
                if (!whole) {
                    let xbin = selx[SELX_BIN]
                    let xcount = selx[SELX_COUNT]
                    if (part == 0u && tid == 0u) {
                        scr[sr + QSA_SELP_AHEAD] = selx[SELX_AHEAD]
                        scr[sr + QSA_SELP_BIN_COUNT] = xcount
                    }
                    var over_bar_bin = 0u
                    for [unroll] (z in range(8)) {
                        if (uint(z) < mine) {
                            let bin = selw_bin(sc[z], top)
                            if (bin < xbin) {
                                over_bar_bin++
                                first = first | (1u << uint(z))
                            }
                            if (bin == xbin && xcount <= QSA_SEL_CAND) {
                                let slot = atomicAdd(scr[sr + QSA_SELP_CANDN], 1u)
                                if (slot < QSA_SEL_CAND) {   // a launch with no first launch ahead of it (a timing lab's) finds the count unreset
                                    scr[sr + QSA_SELP_CAND + slot] = sc[z]
                                    scr[sr + QSA_SELP_CANDP + slot] = part
                                    scr[sr + QSA_SELP_CANDB + slot] = b0 + uint(z)
                                }
                            }
                        }
                    }
                    if (xcount <= QSA_SEL_CAND) {
                        var over_bar_bin_total = 0u
                        selw_sum_into(over_bar_bin, 0u, over_bar_bin_total)
                        if (tid == 0u) {
                            scr[sr + QSA_SELP_ABOVE + part] = over_bar_bin_total
                        }
                    }
                }
                mask8[(pa.row0 + row) * (pa.cap / 8u) + part * QSA_SELW_WG + tid] = uint8(first)
            }
            static_if (STAGE == QSA_STAGE_LISTS) {
                let bar = scr[sr + QSA_SELP_BAR]
                let need = scr[sr + QSA_SELP_NEED]
                var ties_ahead = 0u
                var kept_ahead = min(part * QSA_SELW_WG * 8u, seen)
                if (!whole) {
                    kept_ahead = 0u
                    var q = 0u
                    while (q < part) {
                        let tq = scr[sr + QSA_SELP_TIES + q]
                        kept_ahead += scr[sr + QSA_SELP_ABOVE + q] + min(tq, need - min(ties_ahead, need))
                        ties_ahead += tq
                        q++
                    }
                }
                var ties = 0u
                for [unroll] (z in range(8)) {
                    ties += !whole && uint(z) < mine && sc[z] == bar ? 1u : 0u
                }
                var before = 0u
                if (!whole && scr[sr + QSA_SELP_TIES + part] != 0u) {   // a part with no score at the bar orders no ties: its every thread reads the one count
                    selw_prefix_into(ties, 0u, before)
                }
                before += ties_ahead
                var first = 0u
                for [unroll] (z in range(8)) {
                    if (uint(z) < mine) {
                        var on = whole || sc[z] > bar
                        if (!whole && sc[z] == bar) {
                            on = before < need
                            before++
                        }
                        if (on) {
                            first = first | (1u << uint(z))
                        }
                    }
                }
                let mb = (pa.row0 + row) * (pa.cap / 8u)
                mask8[mb + part * QSA_SELW_WG + tid] = uint8(first)
                {
                    var at = 0u
                    selw_prefix_into(selw_ones(first), 1u, at)
                    at += kept_ahead
                    let lb = (pa.row0 + row) * pa.lw
                    for [unroll] (z in range(8)) {
                        if (((first >> uint(z)) & 1u) != 0u) {
                            if (at < pa.keep) {
                                lst[lb + 1u + at] = b0 + uint(z)
                            }
                            at++
                        }
                    }
                    if (part == 0u && tid == 0u) {
                        let total = min(seen, pa.keep)
                        let tail = (pos + 1u) % pa.ratio != 0u
                        if (tail) {
                            lst[lb + 1u + total] = seen   // the block the row has not finished: its cells always attend
                        }
                        lst[lb] = total + (tail ? 1u : 0u)
                    }
                }
            }
        }
    }
}

[cuda_dispatch(name = "qsa_selp1_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaSelParts1 : QsaSelectPartsCuT {
    override STAGE = 1

    [cuda_kernel(local_size_x = 1024, name = "qsa_selp1_cls_cuda")]
    def run {
        qsa_select_parts_body()
    }
}

[cuda_dispatch(name = "qsa_selp2_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaSelParts2 : QsaSelectPartsCuT {
    override STAGE = 2

    [cuda_kernel(local_size_x = 1024, name = "qsa_selp2_cls_cuda")]
    def run {
        qsa_select_parts_body()
    }
}

[cuda_dispatch(name = "qsa_selp3_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaSelParts3 : QsaSelectPartsCuT {
    override STAGE = 3

    [cuda_kernel(local_size_x = 1024, name = "qsa_selp3_cls_cuda")]
    def run {
        qsa_select_parts_body()
    }
}

[cuda_dispatch(name = "qsa_selp4_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaSelParts4 : QsaSelectPartsCuT {
    override STAGE = 4

    [cuda_kernel(local_size_x = 1024, name = "qsa_selp4_cls_cuda")]
    def run {
        qsa_select_parts_body()
    }
}

[cuda_dispatch(name = "qsa_selp5_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaSelParts5 : QsaSelectPartsCuT {
    override STAGE = 5

    [cuda_kernel(local_size_x = 1024, name = "qsa_selp5_cls_cuda")]
    def run {
        qsa_select_parts_body()
    }
}

//! the parts a row of `blocks` seen blocks at the most takes over a plane of `cap` blocks, a part `8 * QSA_SELW_WG` blocks
def qsa_select_parts_of(blocks, cap : int64) : int64 {
    let per = int64(8u * QSA_SELW_WG)
    return min((blocks + per - 1l) / per, cap / per)
}

//! true where `QsaSelectPartsCuT` serves the rows: the plane is whole parts, the rows take two parts or more and no more
//! than a row's scratch holds, and the stamps load
def qsa_select_parts_fits(cap, parts : int64) : bool {
    return false if (!cud_alt(CUD_ALT_QSA_SELECT_PARTS) || !qsa_select_wide_fits(cap) || parts < 2l || parts > int64(QSA_SELP_PARTS))
    return ensure_qsa_selp1_cls() && ensure_qsa_selp2_cls() && ensure_qsa_selp3_cls() && ensure_qsa_selp4_cls() && ensure_qsa_selp5_cls()
}

//! the token rows' masks and pick lists [score, tok, mask, list, scratch] over `parts` parts a row: four launches for the masks, and a fifth where the rows' pick lists are asked (`list`)
def cud_qsa_select_parts_enc(var s : void?; bufs : uint64 const[5]; var pc : GkQsaArgs; rows, parts : int64; list : bool = true) {
    let bound = qsa_select_parts_bufs(bufs)
    enc_qsa_selp1_cls(s, bound, pc, rows * parts)
    enc_qsa_selp2_cls(s, bound, pc, rows * parts)
    enc_qsa_selp3_cls(s, bound, pc, rows * parts)
    enc_qsa_selp4_cls(s, bound, pc, rows)
    if (list) {
        enc_qsa_selp5_cls(s, bound, pc, rows * parts)
    }
}

//! the stamps' bindings off [score, tok, mask, list, scratch]: the scores bound a second time, four a word, and the masks as words
def qsa_select_parts_bufs(bufs : uint64 const[5]) : uint64[7] => fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], bufs[0], bufs[2])

//! true where `QsaSelectWideCuT` serves a score plane of `cap` blocks a row: its threads' mask bytes tile the row
def qsa_select_wide_fits(cap : int64) : bool => cap % int64(8u * QSA_SELW_WG) == 0l

//! the token rows' masks and pick lists [score, tok, mask, list] in one launch where the 1,024-thread stamp serves the plane; false, nothing launched, where it does not
def cud_qsa_select_list_enc(var s : void?; bufs : uint64 const[4]; var pc : GkQsaArgs; wgs : int64) : bool {
    return false if (!(cud_alt(CUD_ALT_QSA_SELECT_WIDE) && qsa_select_wide_fits(int64(pc.cap)) && ensure_qsa_select_wide_cls()))
    enc_qsa_select_wide_cls(s, bufs, pc, wgs)
    return true
}

//! the rows' masks off their scores on the stamp the lab bits name
def cud_qsa_select_enc(var s : void?; bufs : uint64 const[3]; var pc : GkQsaArgs; wgs : int64) {
    if (cud_alt(CUD_ALT_QSA_SELECT_PAIRS) && cud_alt(CUD_ALT_QSA_SELECT_HIST)) {
        enc_qsa_select_hist_cls(s, bufs, pc, wgs)
    } elif (cud_alt(CUD_ALT_QSA_SELECT_PAIRS)) {
        enc_qsa_select_pairs_cls(s, bufs, pc, wgs)
    } else {
        enc_qsa_select_cls(s, bufs, pc, wgs)
    }
}

//! the window rows' pick lists off their masks, the rows' positions off the push: the gather stamps' feed
[cuda_dispatch(name = "qsa_list_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaList : QsaListT {
    [cuda_kernel(local_size_x = 256, name = "qsa_list_cls_cuda")]
    def run {
        qsa_list_body()
    }
}

[cuda_dispatch(name = "qsa_list_tok_cls", grid = "wgs", params = "wgs : int64")]
class CuQsaListTok : QsaListT {
    override WTOK = true

    [cuda_kernel(local_size_x = 256, name = "qsa_list_tok_cls_cuda")]
    def run {
        qsa_list_body()
    }
}

//! the f16 row stamp of an indexer layer (`QSA`): its buffers are the f16 stamp's and the rows' pick lists
[cuda_dispatch(name = "da_attn_f16_qsa_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnF16Qsa : DaAttnT {
    typedef KT = float16
    override WIDE = true
    override KV16 = true
    override QSA = true

    [cuda_kernel(local_size_x = 256, name = "da_attn_f16_qsa_cls_cuda")]
    def run {
        da_attn_body()
    }
}

//! ... and the f32, q8_0 and tq4 mirrors' row stamps of an indexer layer
[cuda_dispatch(name = "da_attn_qsa_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnQsa : DaAttnT {
    typedef KT = float
    override WIDE = true
    override QSA = true

    [cuda_kernel(local_size_x = 256, name = "da_attn_qsa_cls_cuda")]
    def run {
        da_attn_body()
    }
}

[cuda_dispatch(name = "da_attn_q8_qsa_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnQ8Qsa : DaAttnT {
    typedef KT = uint
    override WIDE = true
    override KVQ8 = true
    override KVBLK = true
    override QSA = true

    [cuda_kernel(local_size_x = 256, name = "da_attn_q8_qsa_cls_cuda")]
    def run {
        da_attn_body()
    }
}

[cuda_dispatch(name = "da_attn_tq4_qsa_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnTq4Qsa : DaAttnT {
    typedef KT = uint
    override WIDE = true
    override KVTQ4 = true
    override KVBLK = true
    override QSA = true

    [cuda_kernel(local_size_x = 256, name = "da_attn_tq4_qsa_cls_cuda")]
    def run {
        da_attn_body()
    }
}

[cuda_dispatch(name = "da_attn_g2_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnG2 : DaAttnT {
    typedef KT = float
    override WIDE = true
    override G = 2

    [cuda_kernel(local_size_x = 256, name = "da_attn_g2_cls_cuda")]
    def run {
        da_attn_body()
    }
}

[cuda_dispatch(name = "da_attn_f16_g2_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnF16G2 : DaAttnT {
    typedef KT = float16
    override WIDE = true
    override KV16 = true
    override G = 2

    [cuda_kernel(local_size_x = 256, name = "da_attn_f16_g2_cls_cuda")]
    def run {
        da_attn_body()
    }
}

[cuda_dispatch(name = "da_attn_q8_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnQ8 : DaAttnT {
    typedef KT = uint
    override WIDE = true
    override KVQ8 = true
    override KVBLK = true

    [cuda_kernel(local_size_x = 256, name = "da_attn_q8_cls_cuda")]
    def run {
        da_attn_body()
    }
}

[cuda_dispatch(name = "da_attn_q8_g2_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnQ8G2 : DaAttnT {
    typedef KT = uint
    override WIDE = true
    override KVQ8 = true
    override KVBLK = true
    override G = 2

    [cuda_kernel(local_size_x = 256, name = "da_attn_q8_g2_cls_cuda")]
    def run {
        da_attn_body()
    }
}

[cuda_dispatch(name = "da_attn_tq4_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnTq4 : DaAttnT {
    typedef KT = uint
    override WIDE = true
    override KVTQ4 = true
    override KVBLK = true

    [cuda_kernel(local_size_x = 256, name = "da_attn_tq4_cls_cuda")]
    def run {
        da_attn_body()
    }
}

[cuda_dispatch(name = "da_attn_tq4_g2_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnTq4G2 : DaAttnT {
    typedef KT = uint
    override WIDE = true
    override KVTQ4 = true
    override KVBLK = true
    override G = 2

    [cuda_kernel(local_size_x = 256, name = "da_attn_tq4_g2_cls_cuda")]
    def run {
        da_attn_body()
    }
}

//! the sink stamps (gpt-oss, `DaAttnT` under `SINK`): the head's sink logit joins the softmax's max and denominator, one a mirror codec
[cuda_dispatch(name = "da_attn_sink_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnSink : DaAttnT {
    typedef KT = float
    override WIDE = true
    override SINK = true

    [cuda_kernel(local_size_x = 256, name = "da_attn_sink_cls_cuda")]
    def run {
        da_attn_body()
    }
}

//! the f16-mirror sink stamp (`DaAttnT`)
[cuda_dispatch(name = "da_attn_f16_sink_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnF16Sink : DaAttnT {
    typedef KT = float16
    override WIDE = true
    override KV16 = true
    override SINK = true

    [cuda_kernel(local_size_x = 256, name = "da_attn_f16_sink_cls_cuda")]
    def run {
        da_attn_body()
    }
}

//! the q8-mirror sink stamp (`DaAttnT`)
[cuda_dispatch(name = "da_attn_q8_sink_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnQ8Sink : DaAttnT {
    typedef KT = uint
    override WIDE = true
    override KVQ8 = true
    override KVBLK = true
    override SINK = true

    [cuda_kernel(local_size_x = 256, name = "da_attn_q8_sink_cls_cuda")]
    def run {
        da_attn_body()
    }
}

//! the tq4-mirror sink stamp (`DaAttnT`)
[cuda_dispatch(name = "da_attn_tq4_sink_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnTq4Sink : DaAttnT {
    typedef KT = uint
    override WIDE = true
    override KVTQ4 = true
    override KVBLK = true
    override SINK = true

    [cuda_kernel(local_size_x = 256, name = "da_attn_tq4_sink_cls_cuda")]
    def run {
        da_attn_body()
    }
}

//! the nvfp4-mirror stamps (`DaAttnT` under `KVNV4`): a mirror byte decoded by the card's e2m1 convert
[ |> template_struct_instance]
class template CuDaAttnNv4T : DaAttnT {
    typedef KT = uint
    override KVNV4 = true
    override WIDE = true

    def override nv4_pair(by : uint) : float2 => unpackHalf2x16(cvt_e2m1x2_f16x2(by))
}

//! the row walk over an nvfp4 mirror, the float query
[cuda_dispatch(name = "da_attn_nv4_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnNv4 : CuDaAttnNv4T {
    [cuda_kernel(local_size_x = 256, name = "da_attn_nv4_cls_cuda")]
    def run {
        da_attn_body()
    }
}

//! the two-head slab's row walk over an nvfp4 mirror, the float query
[cuda_dispatch(name = "da_attn_nv4_g2_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnNv4G2 : CuDaAttnNv4T {
    override G = 2

    [cuda_kernel(local_size_x = 256, name = "da_attn_nv4_g2_cls_cuda")]
    def run {
        da_attn_body()
    }
}

//! the sink row over an nvfp4 mirror, the float query
[cuda_dispatch(name = "da_attn_nv4_sink_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnNv4Sink : CuDaAttnNv4T {
    override SINK = true

    [cuda_kernel(local_size_x = 256, name = "da_attn_nv4_sink_cls_cuda")]
    def run {
        da_attn_body()
    }
}

//! the pick-list row over an nvfp4 mirror, the float query
[cuda_dispatch(name = "da_attn_nv4_qsa_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnNv4Qsa : CuDaAttnNv4T {
    override QSA = true

    [cuda_kernel(local_size_x = 256, name = "da_attn_nv4_qsa_cls_cuda")]
    def run {
        da_attn_body()
    }
}

//! the nvfp4-mirror stamps scoring through the block-scaled e2m1 product (`DaAttnT` under `KVNV4M`), for a model trained under
//! the cache at a head of whole 64-element chunks: the four-head slab's row walk and its pick-list row
[ |> template_struct_instance]
class template CuDaAttnNv4MT : CuDaAttnNv4T {
    override KVNV4M = true

    [arch(at="../ARCHITECTURE_GPU_SHARED_KV_NVFP4.md#kv-nvfp4-kernels")]
    def override nv4m_scores(row, c0, clen, kvh : uint) {
        let lane = gl_SubgroupInvocationID
        let g = lane >> 2u
        let t4 = lane & 3u
        let units = pa.kvd / KQ_B32_ELEMS_U
        let chunks = pa.hs / 64u
        for [unroll] (tile in range(2)) {
            let k0 = gl_SubgroupID * 32u + uint(tile * 16) + g
            let k1 = k0 + 8u
            let r0 = pa.kbase + kv_ring_row(cell_key(row, c0 + min(k0, clen - 1u)), pa.ring) * units   // a key's unit inside the row's region
            let r1 = pa.kbase + kv_ring_row(cell_key(row, c0 + min(k1, clen - 1u)), pa.ring) * units
            let rs = (lane & 1u) != 0u ? r1 : r0   // the product reads row g's scale word off the lanes at lane % 4 == 0, row g + 8's at lane % 4 == 1
            var f : coopmatAcc_f32_16x16
            var c = 0u
            while (c < chunks) {
                var kq : uint[16]   // four chunks' quant words and scale words, loaded ahead of the products that read them
                var ks : uint[4]
                for [unroll] (cc in range(4)) {
                    let ci = min(c + uint(cc), chunks - 1u)
                    kq[cc * 4] = nv4_k_quants(row, r0, kvh, ci * 8u + t4)
                    kq[cc * 4 + 1] = nv4_k_quants(row, r1, kvh, ci * 8u + t4)
                    kq[cc * 4 + 2] = nv4_k_quants(row, r0, kvh, ci * 8u + 4u + t4)
                    kq[cc * 4 + 3] = nv4_k_quants(row, r1, kvh, ci * 8u + 4u + t4)
                    ks[cc] = nv4_k_scales(row, rs, kvh, ci)
                }
                for [unroll] (cc in range(4)) {
                    let ci = c + uint(cc)
                    if (ci < chunks) {
                        var a : coopmatA_e2m1_16x64
                        mma_frag_set(a, 0, kq[cc * 4])
                        mma_frag_set(a, 1, kq[cc * 4 + 1])
                        mma_frag_set(a, 2, kq[cc * 4 + 2])
                        mma_frag_set(a, 3, kq[cc * 4 + 3])
                        var qlo = 0u
                        var qhi = 0u
                        var qs = 0u
                        if (g < uint(G)) {
                            qlo = qq4[g * 64u + ci * 8u + t4]
                            qhi = qq4[g * 64u + ci * 8u + 4u + t4]
                            qs = qsw[g * 8u + ci]
                        }
                        var b : coopmatB_e2m1_64x16
                        mma_frag_set(b, 0, qlo)
                        mma_frag_set(b, 1, qhi)
                        mma_frag_set(b, 2, 0u)
                        mma_frag_set(b, 3, 0u)
                        mma_block_scaled(f, a, b, ks[cc], qs, 0u)
                    }
                }
                c += 4u
            }
            for [unroll] (e in range(4)) {
                let col = mma_acc_col(lane, e)
                let kk = (e & 2) != 0 ? k1 : k0
                if (col < uint(G) && kk < clen) {
                    sc[col * 256u + kk] = attn_softcap(mma_acc_get(f, e) * pa.scale, pa.cap)
                }
            }
        }
    }
}

//! the four-head slab's row walk through the e2m1 product
[cuda_dispatch(name = "da_attn_nv4m_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnNv4M : CuDaAttnNv4MT {
    [cuda_kernel(local_size_x = 256, name = "da_attn_nv4m_cls_cuda")]
    def run {
        da_attn_body()
    }
}

//! the pick-list row through the e2m1 product
[cuda_dispatch(name = "da_attn_nv4m_qsa_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnNv4MQsa : CuDaAttnNv4MT {
    override QSA = true

    [cuda_kernel(local_size_x = 256, name = "da_attn_nv4m_qsa_cls_cuda")]
    def run {
        da_attn_body()
    }
}

//! the token step's stamp: each staged row at its token block's region and position
[cuda_dispatch(name = "kv_q8_store_cls", grid = "wgs", params = "wgs : int64")]
class CuKvQ8Store : KvQ8StoreT {
    override WIDE = true

    [cuda_kernel(local_size_x = 256, name = "kv_q8_store_cls_cuda")]
    def run {
        store_body()
    }
}

//! the window chain's stamp: the staged rows at consecutive positions from `pos0`
[cuda_dispatch(name = "kv_q8_store_b_cls", grid = "wgs", params = "wgs : int64")]
class CuKvQ8StoreB : KvQ8StoreT {
    override TOKROW = false

    [cuda_kernel(local_size_x = 256, name = "kv_q8_store_b_cls_cuda")]
    def run {
        store_body()
    }
}

//! the KV store stamps' grid over `nelem` staged elements: a thread an element
def public kv_store_wgs(nelem : int64) : int64 => (nelem + 255l) / 256l

[cuda_dispatch(name = "kv_q8_shadow_cls", grid = "wgs", params = "wgs : int64")]
class CuKvQ8Shadow : KvShadowT {
    [cuda_kernel(local_size_x = 256, name = "kv_q8_shadow_cls_cuda")]
    def run {
        shadow_body()
    }
}

[cuda_dispatch(name = "kv_tq4_shadow_cls", grid = "wgs", params = "wgs : int64")]
class CuKvTq4Shadow : KvShadowT {
    override TQ4 = true

    [cuda_kernel(local_size_x = 256, name = "kv_tq4_shadow_cls_cuda")]
    def run {
        shadow_body()
    }
}

//! the nvfp4 store's stamps (`KvNv4StoreT`): the token step's rows by their token blocks, the window chain's by position
[cuda_dispatch(name = "kv_nv4_store_cls", grid = "wgs", params = "wgs : int64")]
class CuKvNv4Store : KvNv4StoreT {
    override WIDE = true

    [cuda_kernel(local_size_x = 256, precise = true, name = "kv_nv4_store_cls_cuda")]
    def run {
        store_body()
    }
}

[cuda_dispatch(name = "kv_nv4_store_b_cls", grid = "wgs", params = "wgs : int64")]
class CuKvNv4StoreB : KvNv4StoreT {
    override TOKROW = false

    [cuda_kernel(local_size_x = 256, precise = true, name = "kv_nv4_store_b_cls_cuda")]
    def run {
        store_body()
    }
}

//! the nvfp4 mirror's f16 shadow pass
[cuda_dispatch(name = "kv_nv4_shadow_cls", grid = "wgs", params = "wgs : int64")]
class CuKvNv4Shadow : KvShadowT {
    override NV4 = true

    [cuda_kernel(local_size_x = 256, name = "kv_nv4_shadow_cls_cuda")]
    def run {
        shadow_body()
    }
}

//! the token step's tq4 stamp on `GkBlkSignedMax`: the q heads rotated in place, the K and V heads rotated and quantized at
//! the token's row; precise, so the butterflies and the quant sums round as the CPU's and the stored bytes are the cache's
[cuda_dispatch(name = "kv_tq4_store_cls", grid = "wgs", params = "wgs : int64")]
class CuKvTq4Store : KvTq4StoreT {
    override WIDE = true

    [cuda_kernel(local_size_x = 256, precise = true, name = "kv_tq4_store_cls_cuda")]
    def run {
        store_body()
    }
}

//! the window chain's tq4 stamp on `GkBlkSignedMax`: the rows at consecutive positions from `pos0`
[cuda_dispatch(name = "kv_tq4_store_b_cls", grid = "wgs", params = "wgs : int64")]
class CuKvTq4StoreB : KvTq4StoreT {
    override TOKROW = false

    [cuda_kernel(local_size_x = 256, precise = true, name = "kv_tq4_store_b_cls_cuda")]
    def run {
        store_body()
    }
}

//! tq4's un-rotation of the attention rows on `GkBlkSignedMax`
[cuda_dispatch(name = "kv_tq4_unrot_cls", grid = "wgs", params = "wgs : int64")]
class CuKvTq4Unrot : KvTq4UnrotT {
    [cuda_kernel(local_size_x = 256, precise = true, name = "kv_tq4_unrot_cls_cuda")]
    def run {
        unrot_body()
    }
}

//! the token command's rope and K/V store on this home (`RopeKvStoreT` under `WIDE`): the pair's base is the row's inside its
//! region, and the two stores add the region's 64-bit offset off the row's token block
[ |> template_struct_instance]
class template CuRopeKvStoreT : RopeKvStoreT {
    override WIDE = true

    def row_region : uint64 {
        let row = gl_GlobalInvocationID.x / max(1u, pa.npairs)
        return tok_mir_wide(tok[row].mirbase, tok[row].mirhi)
    }

    def override st_k(i : uint; v : float) {
        static_if (CLAMP16) {
            kd[row_region() + uint64(i)] = half_sat(v)
        } else {
            kd[row_region() + uint64(i)] = v
        }
    }

    def override st_v(i : uint; v : float) {
        static_if (CLAMP16) {
            vd[row_region() + uint64(i)] = half_sat(v)
        } else {
            vd[row_region() + uint64(i)] = v
        }
    }
}

//! the fused rope and K/V store of the token command (`RopeKvStoreT` over the shared `GkRopeKvStore`)
[cuda_dispatch(name = "rope_kv_cls", grid = "wgs", params = "wgs : int64")]
class CuRopeKvStore : CuRopeKvStoreT {
    typedef KT = float
    override CLAMP16 = false

    [cuda_kernel(local_size_x = 256, name = "rope_kv_cls_cuda")]
    def run {
        rope_kv_body()
    }
}

//! the f16-mirror stamp of the token command's rope and K/V store on `GkRopeKvStore`, the stores clamped
[cuda_dispatch(name = "rope_kv_f16_cls", grid = "wgs", params = "wgs : int64")]
class CuRopeKvStoreF16 : CuRopeKvStoreT {
    typedef KT = float16

    [cuda_kernel(local_size_x = 256, name = "rope_kv_f16_cls_cuda")]
    def run {
        rope_kv_body()
    }
}

//! the q/k-normed rope and K/V store on this home (`QknRopeKvT` under `WIDE`): a token row's base is its own inside its
//! region, and the two stores add the region's 64-bit offset off the row's token block; a window's rows carry none - its
//! dispatch binds the planes at the region
[ |> template_struct_instance]
class template CuQknRopeKvT : QknRopeKvT {
    override WIDE = true

    def row_region : uint64 {
        let rowi = pa.rowwg == 0u ? 0u : gl_WorkGroupID.x / max(pa.rowwg, 1u)
        return pa.win == 0u ? tok_mir_wide(tok[rowi].mirbase, tok[rowi].mirhi) : 0ul
    }

    def override st_k(i : uint; v : float) {
        static_if (CLAMP16) {
            kmir[row_region() + uint64(i)] = half_sat(v)
        } else {
            kmir[row_region() + uint64(i)] = v
        }
    }

    def override st_v(i : uint; v : float) {
        static_if (CLAMP16) {
            vmir[row_region() + uint64(i)] = half_sat(v)
        } else {
            vmir[row_region() + uint64(i)] = v
        }
    }
}

//! the fused per-head q/k norm, rope and K/V store of the token command and, under `win`, of the window (`QknRopeKvT` over
//! the shared `GkQknRopeKv`): a q/k-normed model's one rope pass on this home, the token rows' and the window's forms alike
[cuda_dispatch(name = "qkn_rope_cls", grid = "wgs", params = "wgs : int64")]
class CuQknRopeKv : CuQknRopeKvT {
    typedef KT = float
    override CLAMP16 = false

    [cuda_kernel(local_size_x = 256, name = "qkn_rope_cls_cuda")]
    def run {
        qkn_rope_body()
    }
}

//! the f16-mirror stamp of the fused q/k norm, rope and K/V store, the stores clamped - `QknRopeKvT`
[cuda_dispatch(name = "qkn_rope_f16_cls", grid = "wgs", params = "wgs : int64")]
class CuQknRopeKvF16 : CuQknRopeKvT {
    typedef KT = float16

    [cuda_kernel(local_size_x = 256, name = "qkn_rope_f16_cls_cuda")]
    def run {
        qkn_rope_body()
    }
}

//! the window's rope and K/V store (`RopeKvStoreBT`)
[cuda_dispatch(name = "rope_kv_b_cls", grid = "wgs", params = "wgs : int64")]
class CuRopeKvStoreB : RopeKvStoreBT {
    typedef KT = float
    override CLAMP16 = false

    [cuda_kernel(local_size_x = 256, name = "rope_kv_b_cls_cuda")]
    def run {
        rope_kv_b_body()
    }
}

[cuda_dispatch(name = "rope_kv_b_f16_cls", grid = "wgs", params = "wgs : int64")]
class CuRopeKvStoreBF16 : RopeKvStoreBT {
    typedef KT = float16

    [cuda_kernel(local_size_x = 256, name = "rope_kv_b_f16_cls_cuda")]
    def run {
        rope_kv_b_body()
    }
}

//! the GEMV grid over `rows` rows: `lanes_per_row` 0 is a whole warp a row (the Vulkan home's `gemv_wgs` over this warp)
def cud_gemv_wgs(rows : int64; lanes_per_row : uint) : int64 => gemv_wgs_of(rows, lanes_per_row, g_cud.subgroup_size, g_cud.rows_per_wg)

[cuda_dispatch(name = "kq_gemv_k4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK4 : K4GemvT {
    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_q40_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvQ40 : Q40GemvT {
    [cuda_kernel(local_size_x = 64, name = "kq_gemv_q40_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! the IQ4_NL codebook decode of a word of four nibble lanes through `__byte_perm`: the shared `iq4_word` picks a codebook word
//! by a dynamic vector index, which NVCC lowers to a local-memory array - eight such reads a word, and the iq4xs GEMV ran at
//! a third of Vulkan's rate on the wide planes. Here each nibble's three low bits select a byte of the codebook's lower or
//! upper half in one permute each, and the fourth bit picks between the halves
//! four bytes picked by `sel` out of the pair (a0, a1) where `m`'s byte is clear and out of (b0, b1) where it is set: one codebook half or table a byte
[spirv_inline]
def prmt_pick(sel, a0, a1, b0, b1, m : uint) : uint => (byte_perm(a0, a1, sel) & ~m) | (byte_perm(b0, b1, sel) & m)

[spirv_inline]
def cud_iq4_word(n : uint) : uint {
    let sel = (n & 7u) | ((n >> 4u) & 0x70u) | ((n >> 8u) & 0x700u) | ((n >> 12u) & 0x7000u)
    return prmt_pick(sel, IQ4NL_WORD0, IQ4NL_WORD1, IQ4NL_WORD2, IQ4NL_WORD3, ((n >> 3u) & 0x01010101u) * 0xFFu)
}

//! the codebook GEMV templates on the permute decode: home-only templates under the shared leaf shape, the shared
//! templates' `iq4_word_of` hook overridden (`ARCHITECTURE_GPU_SHARED_KERNELS.md#gpu-shared-kernels`)
[ |> template_struct_instance]
class template Iq4xsGemvCudT : Iq4xsGemvT {
    def override iq4_word_of(n : uint) : uint => cud_iq4_word(n)
}

[ |> template_struct_instance]
class template Iq4nlGemvCudT : Iq4nlGemvT {
    def override iq4_word_of(n : uint) : uint => cud_iq4_word(n)
}

[ |> template_struct_instance]
class template Iq4nl32GemvCudT : Blk32GemvRunT {
    typedef FMT = KqTag_iq4nl32

    def override iq4_word_of(n : uint) : uint => cud_iq4_word(n)
}

[cuda_dispatch(name = "kq_gemv_iq4xs_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq4xs : Iq4xsGemvCudT {
    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq4xs_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq3s4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq3s4 : Iq4xsGemvT {
    override IQODD = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq3s4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq3s_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq3s : Iq3sGemvT {
    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq3s_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq3xxs_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq3xxs : Iq3xxsGemvT {
    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq3xxs_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq4nl_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq4nl : Iq4nlGemvCudT {
    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq4nl_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! eight nibble codes to signed int8 e2m1 lanes through `byte_perm`; the selectors mask each sign bit, since a selector nibble's high bit is prmt's sign-replicate mode
def nv4_prmt_split(w : uint; var lo, hi : uint&) {
    let s = w & 0x77777777u
    let p0 = byte_perm(MX4_BYTES_LO, MX4_BYTES_HI, s)
    let p1 = byte_perm(MX4_BYTES_LO, MX4_BYTES_HI, s >> 16u)
    let n0 = byte_perm(MX4_NEG_BYTES_LO, MX4_NEG_BYTES_HI, s)
    let n1 = byte_perm(MX4_NEG_BYTES_LO, MX4_NEG_BYTES_HI, s >> 16u)
    lo = prmt_pick(0x6420u, p0, p1, n0, n1, ((w >> 3u) & 0x01010101u) * 0xFFu)
    hi = prmt_pick(0x7531u, p0, p1, n0, n1, ((w >> 7u) & 0x01010101u) * 0xFFu)
}

//! the nv4 decode GEMV leaf on the CUDA home: the nibble decode through `byte_perm`, the block scales the shared leaf's
[ |> template_struct_instance]
class template Nv4GemvPrmtT : Nv4GemvT {
    def override e2m1_split(w : uint; var lo, hi : uint&) {
        nv4_prmt_split(w, lo, hi)
    }
}

//! the nv4 decode GEMV: `Nv4GemvT` through the home's permute leaf
[cuda_dispatch(name = "kq_gemv_nv4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvNv4 : Nv4GemvPrmtT {
    [cuda_kernel(local_size_x = 64, name = "kq_gemv_nv4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_k3_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK3 : K3GemvT {
    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k3_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_k2_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK2 : K2GemvT {
    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k2_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s TQ2_0 leaf (`TQ2`): the one-column form
[cuda_dispatch(name = "kq_gemv_tq2_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvTq2 : K2GemvT {
    override TQ2 = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_tq2_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s TQ1_0 leaf (`TQ1` over `TQ2`'s scale row and fold): the one-column form
[cuda_dispatch(name = "kq_gemv_tq1_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvTq1 : K2GemvT {
    override TQ2 = true
    override TQ1 = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_tq1_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_k5_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK5 : K5GemvT {
    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k5_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_k6_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK6 : K6GemvT {
    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k6_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! the routed experts' gate + up dots, the act and its requant in one dispatch on the one-row step (`KqGemvLeafT.gu_shell`): a
//! stamp a superblock format, one family - a workgroup an activated Q8_0 block of the hidden rows
[cuda_dispatch(name = "kq_gemv_k4_gu_cls", kernel = "run", family = "kq_gemv_gu_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK4Gu : K4GemvT {
    override GU = true

    [cuda_kernel(local_size_x = 256, name = "kq_gemv_k4_gu_cls_cuda"), arch(at="../ARCHITECTURE_GPU_SHARED_GEMM.md#moe-gate-up-fused")]
    def run {
        gu_shell()
    }
}

[cuda_dispatch(name = "kq_gemv_k5_gu_cls", kernel = "run", family = "kq_gemv_gu_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK5Gu : K5GemvT {
    override GU = true

    [cuda_kernel(local_size_x = 256, name = "kq_gemv_k5_gu_cls_cuda")]
    def run {
        gu_shell()
    }
}

[cuda_dispatch(name = "kq_gemv_k6_gu_cls", kernel = "run", family = "kq_gemv_gu_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK6Gu : K6GemvT {
    override GU = true

    [cuda_kernel(local_size_x = 256, name = "kq_gemv_k6_gu_cls_cuda")]
    def run {
        gu_shell()
    }
}

[cuda_dispatch(name = "kq_gemv_iq4xs_gu_cls", kernel = "run", family = "kq_gemv_gu_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq4xsGu : Iq4xsGemvCudT {
    override GU = true

    [cuda_kernel(local_size_x = 256, name = "kq_gemv_iq4xs_gu_cls_cuda")]
    def run {
        gu_shell()
    }
}

[cuda_dispatch(name = "kq_gemv_nv4_gu_cls", kernel = "run", family = "kq_gemv_gu_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvNv4Gu : Nv4GemvPrmtT {
    override GU = true

    [cuda_kernel(local_size_x = 256, name = "kq_gemv_nv4_gu_cls_cuda")]
    def run {
        gu_shell()
    }
}

//! the routed down stack's GEMV over the fused gate-up's hidden rows: the superblock leaf reading a Q8_0 feed, a scale a
//! 32-block (`KqGemvShellT`'s `XB32`), a stamp a superblock format on the plain leaf's family
[cuda_dispatch(name = "kq_gemv_k4_xb_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK4Xb : K4GemvT {
    override XB32 = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k4_xb_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_k5_xb_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK5Xb : K5GemvT {
    override XB32 = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k5_xb_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_k6_xb_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK6Xb : K6GemvT {
    override XB32 = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k6_xb_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq4xs_xb_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq4xsXb : Iq4xsGemvCudT {
    override XB32 = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq4xs_xb_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_nv4_xb_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvNv4Xb : Nv4GemvPrmtT {
    override XB32 = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_nv4_xb_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq2s_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq2s : Iq2sGemvT {
    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq2s_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq2xs_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq2xs : Iq2xsGemvT {
    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq2xs_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq2xxs_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq2xxs : Iq2xxsGemvT {
    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq2xxs_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Iq1GemvT`'s IQ1_S leaf: the one-column form
[cuda_dispatch(name = "kq_gemv_iq1s_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq1s : Iq1GemvT {
    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq1s_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Iq1GemvT`'s IQ1_M leaf (`IQ1M`): the one-column form
[cuda_dispatch(name = "kq_gemv_iq1m_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq1m : Iq1GemvT {
    override IQ1M = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq1m_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_k4_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK4N : K4GemvT {
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k4_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `K4GemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_k4_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK4N4 : K4GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k4_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_q40_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvQ40N : Q40GemvT {
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_q40_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Q40GemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_q40_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvQ40N4 : Q40GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_q40_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq4xs_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq4xsN : Iq4xsGemvCudT {
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq4xs_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Iq4xsGemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_iq4xs_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq4xsN4 : Iq4xsGemvCudT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq4xs_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq3s4_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq3s4N : Iq4xsGemvT {
    override IQODD = true
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq3s4_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Iq4xsGemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_iq3s4_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq3s4N4 : Iq4xsGemvT {
    override IQODD = true
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq3s4_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq3s_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq3sN : Iq3sGemvT {
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq3s_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Iq3sGemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_iq3s_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq3sN4 : Iq3sGemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq3s_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq3xxs_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq3xxsN : Iq3xxsGemvT {
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq3xxs_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Iq3xxsGemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_iq3xxs_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq3xxsN4 : Iq3xxsGemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq3xxs_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq4nl_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq4nlN : Iq4nlGemvCudT {
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq4nl_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Iq4nlGemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_iq4nl_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq4nlN4 : Iq4nlGemvCudT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq4nl_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! its N-column stamp: `Nv4GemvT` through the home's permute leaf
[cuda_dispatch(name = "kq_gemv_nv4_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvNv4N : Nv4GemvPrmtT {
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_nv4_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Nv4GemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_nv4_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvNv4N4 : Nv4GemvPrmtT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_nv4_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_k3_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK3N : K3GemvT {
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k3_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `K3GemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_k3_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK3N4 : K3GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k3_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_k2_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK2N : K2GemvT {
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k2_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_k2_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK2N4 : K2GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k2_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s TQ2_0 N leaf
[cuda_dispatch(name = "kq_gemv_tq2_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvTq2N : K2GemvT {
    override TQ2 = true
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_tq2_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s TQ2_0 N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_tq2_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvTq2N4 : K2GemvT {
    override TQ2 = true
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_tq2_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s TQ1_0 N leaf
[cuda_dispatch(name = "kq_gemv_tq1_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvTq1N : K2GemvT {
    override TQ2 = true
    override TQ1 = true
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_tq1_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s TQ1_0 N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_tq1_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvTq1N4 : K2GemvT {
    override TQ2 = true
    override TQ1 = true
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_tq1_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_k5_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK5N : K5GemvT {
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k5_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `K5GemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_k5_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK5N4 : K5GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k5_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_k6_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK6N : K6GemvT {
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k6_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `K6GemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_k6_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK6N4 : K6GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k6_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq2s_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq2sN : Iq2sGemvT {
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq2s_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Iq2sGemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_iq2s_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq2sN4 : Iq2sGemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq2s_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq2xs_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq2xsN : Iq2xsGemvT {
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq2xs_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Iq2xsGemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_iq2xs_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq2xsN4 : Iq2xsGemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq2xs_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq2xxs_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq2xxsN : Iq2xxsGemvT {
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq2xxs_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Iq2xxsGemvT`'s N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_iq2xxs_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq2xxsN4 : Iq2xxsGemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq2xxs_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Iq1GemvT`'s IQ1_S N leaf
[cuda_dispatch(name = "kq_gemv_iq1s_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq1sN : Iq1GemvT {
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq1s_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Iq1GemvT`'s IQ1_S N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_iq1s_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq1sN4 : Iq1GemvT {
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq1s_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Iq1GemvT`'s IQ1_M N leaf
[cuda_dispatch(name = "kq_gemv_iq1m_n_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq1mN : Iq1GemvT {
    override IQ1M = true
    override NCOL = true
    override RR = 2

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq1m_n_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Iq1GemvT`'s IQ1_M N leaf at four activation columns a dispatch (`NCMAX`)
[cuda_dispatch(name = "kq_gemv_iq1m_n4_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq1mN4 : Iq1GemvT {
    override IQ1M = true
    override NCOL = true
    override RR = 2
    override NCMAX = 4

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq1m_n4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "q51_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuQ51Gemv : Blk32GemvRunT {
    typedef FMT = KqTag_q51

    [cuda_kernel(local_size_x = 64, name = "q51_gemv_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "q51_gemv_n_cls", grid = "wgs", params = "wgs : int64")]
class CuQ51GemvN : Blk32GemvRunT {
    typedef FMT = KqTag_q51
    override NCOL = true

    [cuda_kernel(local_size_x = 64, name = "q51_gemv_n_cls_cuda")]
    def run {
        b32_body()
    }
}

//! the native-MXFP4 expert rail's decode GEMVs (`Blk32GemvRunT` on the mx4 tag): gpt-oss's routed stacks over Q8_0 activations, a
//! lane a block - the one per-32 form with no dense plane, so the ladders take it by name ahead of the per-32 arm
[cuda_dispatch(name = "mx4_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuMx4Gemv : Blk32GemvRunT {
    typedef FMT = KqTag_mx4

    [cuda_kernel(local_size_x = 64, name = "mx4_gemv_cls_cuda")]
    def run {
        b32_body()
    }
}

//! the MXFP4 decode GEMV's N-column stamp (`Blk32GemvRunT`)
[cuda_dispatch(name = "mx4_gemv_n_cls", grid = "wgs", params = "wgs : int64")]
class CuMx4GemvN : Blk32GemvRunT {
    typedef FMT = KqTag_mx4
    override NCOL = true

    [cuda_kernel(local_size_x = 64, name = "mx4_gemv_n_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "iq4nl32_gemv_n_cls", grid = "wgs", params = "wgs : int64")]
class CuIq4nl32GemvN : Iq4nl32GemvCudT {
    override NCOL = true

    [cuda_kernel(local_size_x = 64, name = "iq4nl32_gemv_n_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "q4032_gemv_n_cls", grid = "wgs", params = "wgs : int64")]
class CuQ4032GemvN : Blk32GemvRunT {
    typedef FMT = KqTag_q4032
    override NCOL = true

    [cuda_kernel(local_size_x = 64, name = "q4032_gemv_n_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "q5032_gemv_n_cls", grid = "wgs", params = "wgs : int64")]
class CuQ5032GemvN : Blk32GemvRunT {
    typedef FMT = KqTag_q5032
    override NCOL = true

    [cuda_kernel(local_size_x = 64, name = "q5032_gemv_n_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "q20_gemv_n_cls", grid = "wgs", params = "wgs : int64")]
class CuQ20GemvN : Blk32GemvRunT {
    typedef FMT = KqTag_q20
    override NCOL = true

    [cuda_kernel(local_size_x = 64, name = "q20_gemv_n_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "q10_gemv_n_cls", grid = "wgs", params = "wgs : int64")]
class CuQ10GemvN : Blk32GemvRunT {
    typedef FMT = KqTag_q10
    override NCOL = true

    [cuda_kernel(local_size_x = 64, name = "q10_gemv_n_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "iq4nl32_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuIq4nl32Gemv : Iq4nl32GemvCudT {
    [cuda_kernel(local_size_x = 64, name = "iq4nl32_gemv_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "q4032_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuQ4032Gemv : Blk32GemvRunT {
    typedef FMT = KqTag_q4032

    [cuda_kernel(local_size_x = 64, name = "q4032_gemv_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "q5032_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuQ5032Gemv : Blk32GemvRunT {
    typedef FMT = KqTag_q5032

    [cuda_kernel(local_size_x = 64, name = "q5032_gemv_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "q20_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuQ20Gemv : Blk32GemvRunT {
    typedef FMT = KqTag_q20

    [cuda_kernel(local_size_x = 64, name = "q20_gemv_cls_cuda")]
    def run {
        b32_body()
    }
}

//! the one-row GEMV stamps that leave a region marked `GEMV_REGION_SKIP` alone (`RSKIP`): the cache's hit chain keeps one
//! region count a layer and marks the picks the cache does not hold
[cuda_dispatch(name = "kq_gemv_iq2s_skip_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq2sSkip : Iq2sGemvT {
    override RSKIP = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq2s_skip_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq3xxs_skip_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq3xxsSkip : Iq3xxsGemvT {
    override RSKIP = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq3xxs_skip_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq3s4_skip_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq3s4Skip : Iq4xsGemvT {
    override RSKIP = true
    override IQODD = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq3s4_skip_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq4xs_skip_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq4xsSkip : Iq4xsGemvCudT {
    override RSKIP = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq4xs_skip_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_iq4nl_skip_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvIq4nlSkip : Iq4nlGemvCudT {
    override RSKIP = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_iq4nl_skip_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_k2_skip_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK2Skip : K2GemvT {
    override RSKIP = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k2_skip_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_k3_skip_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK3Skip : K3GemvT {
    override RSKIP = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k3_skip_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_k4_skip_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK4Skip : K4GemvT {
    override RSKIP = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k4_skip_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_k5_skip_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK5Skip : K5GemvT {
    override RSKIP = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k5_skip_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_gemv_k6_skip_cls", kernel = "run", family = "kq_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuKqGemvK6Skip : K6GemvT {
    override RSKIP = true

    [cuda_kernel(local_size_x = 64, name = "kq_gemv_k6_skip_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "iq4nl32_gemv_skip_cls", grid = "wgs", params = "wgs : int64")]
class CuIq4nl32GemvSkip : Iq4nl32GemvCudT {
    override RSKIP = true

    [cuda_kernel(local_size_x = 64, name = "iq4nl32_gemv_skip_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "q20_gemv_skip_cls", grid = "wgs", params = "wgs : int64")]
class CuQ20GemvSkip : Blk32GemvRunT {
    override RSKIP = true
    typedef FMT = KqTag_q20

    [cuda_kernel(local_size_x = 64, name = "q20_gemv_skip_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "q10_gemv_cls", grid = "wgs", params = "wgs : int64")]
class CuQ10Gemv : Blk32GemvRunT {
    typedef FMT = KqTag_q10

    [cuda_kernel(local_size_x = 64, name = "q10_gemv_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "kq_emb_k4_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbK4 : K4GemvT {
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_k4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_emb_q40_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbQ40 : Q40GemvT {
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_q40_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_emb_iq4xs_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbIq4xs : Iq4xsGemvCudT {
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_iq4xs_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_emb_iq3s4_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbIq3s4 : Iq4xsGemvT {
    override IQODD = true
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_iq3s4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_emb_iq3s_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbIq3s : Iq3sGemvT {
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_iq3s_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_emb_iq3xxs_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbIq3xxs : Iq3xxsGemvT {
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_iq3xxs_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_emb_iq4nl_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbIq4nl : Iq4nlGemvCudT {
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_iq4nl_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! the nv4 token-table gather: `Nv4GemvT`'s decode over the table rows
[cuda_dispatch(name = "kq_emb_nv4_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbNv4 : Nv4GemvT {
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_nv4_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_emb_k3_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbK3 : K3GemvT {
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_k3_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_emb_k2_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbK2 : K2GemvT {
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_k2_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s TQ2_0 token-table gather (`TQ2`)
[cuda_dispatch(name = "kq_emb_tq2_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbTq2 : K2GemvT {
    override TQ2 = true
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_tq2_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `K2GemvT`'s TQ1_0 token-table gather (`TQ1` over `TQ2`)
[cuda_dispatch(name = "kq_emb_tq1_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbTq1 : K2GemvT {
    override TQ2 = true
    override TQ1 = true
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_tq1_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_emb_k5_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbK5 : K5GemvT {
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_k5_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_emb_k6_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbK6 : K6GemvT {
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_k6_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_emb_iq2s_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbIq2s : Iq2sGemvT {
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_iq2s_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_emb_iq2xs_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbIq2xs : Iq2xsGemvT {
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_iq2xs_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "kq_emb_iq2xxs_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbIq2xxs : Iq2xxsGemvT {
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_iq2xxs_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Iq1GemvT`'s IQ1_S token-table gather
[cuda_dispatch(name = "kq_emb_iq1s_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbIq1s : Iq1GemvT {
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_iq1s_cls_cuda")]
    def run {
        leaf_body()
    }
}

//! `Iq1GemvT`'s IQ1_M token-table gather (`IQ1M`)
[cuda_dispatch(name = "kq_emb_iq1m_cls", kernel = "run", family = "kq_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuKqEmbIq1m : Iq1GemvT {
    override IQ1M = true
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "kq_emb_iq1m_cls_cuda")]
    def run {
        leaf_body()
    }
}

[cuda_dispatch(name = "q51_emb_cls", kernel = "run", family = "b32_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuQ51Emb : Blk32GemvRunT {
    typedef FMT = KqTag_q51
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "q51_emb_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "iq4nl32_emb_cls", kernel = "run", family = "b32_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuIq4nl32Emb : Iq4nl32GemvCudT {
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "iq4nl32_emb_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "q4032_emb_cls", kernel = "run", family = "b32_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuQ4032Emb : Blk32GemvRunT {
    typedef FMT = KqTag_q4032
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "q4032_emb_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "q5032_emb_cls", kernel = "run", family = "b32_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuQ5032Emb : Blk32GemvRunT {
    typedef FMT = KqTag_q5032
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "q5032_emb_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "q20_emb_cls", kernel = "run", family = "b32_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuQ20Emb : Blk32GemvRunT {
    typedef FMT = KqTag_q20
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "q20_emb_cls_cuda")]
    def run {
        b32_body()
    }
}

[cuda_dispatch(name = "q10_emb_cls", kernel = "run", family = "b32_emb_cls", grid = "wgs", params = "wgs : int64")]
class CuQ10Emb : Blk32GemvRunT {
    typedef FMT = KqTag_q10
    override EMB = true

    [cuda_kernel(local_size_x = 64, name = "q10_emb_cls_cuda")]
    def run {
        b32_body()
    }
}

//! the format the CUDA home's ladders stamp no leaf for: mx4, an expert-only form with no dense plane on the slice; the table gather's
//! q8 arm is `EmbGather`, outside the ladder
let private CUD_FMT_SKIP = "mx4"
let private CUD_EMB_SKIP = "q8 mx4"
//! the ladders' arms by plane shape: a superblock leaf binds the grid codebooks as a seventh plane, a per-32 leaf six (`!b32`: every format but the dense per-32 ones)
let private CUD_SKIP_KQ = "q8 q51 mx4 iq4nl32 q4032 q5032 q20 q10"
let private CUD_SKIP_B32 = "!b32"

var private g_cud_kq_grid = 0ul
var private g_cud_kq_grid_epoch = -1

//! the grid codebooks on the device, the kq leaves' seventh binding: uploaded once a device epoch, freed by the shutdown
def cud_kq_grid() : uint64 {
    if (g_cud_kq_grid == 0ul || g_cud_kq_grid_epoch != cud_epoch()) {
        var words <- kq_grid_words()
        g_cud_kq_grid = buf_upload(words, g_cud.stream)
        g_cud_kq_grid_epoch = cud_epoch()
        cud_proc_buf(g_cud_kq_grid)
    }
    return g_cud_kq_grid
}

//! the decode GEMV leaf of format `fmt` loads
def cud_gemv_ensure(fmt : int) : bool {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    return ensure_mx4_gemv_cls() if (fmt == int(KqFmt.mx4))
    var r = false
    kq_tile_stamp(fmt, CUD_FMT_SKIP, "gemv") <| $() {
        r = tile_ensure_cls()
    }
    return r
}

//! the int8 MMQ leaf of `fmt` compiled; a format with no int8 leaf panics by name
def cud_mmq_ensure(fmt : int) : bool {
    if (fmt == int(KqFmt.k4)) {
        return ensure_k4_mmq()
    } elif (fmt == int(KqFmt.iq4xs)) {
        return ensure_iq4xs_mmq()
    } elif (fmt == int(KqFmt.q40)) {
        return ensure_q40_mmq()
    } elif (fmt == int(KqFmt.iq4nl)) {
        return ensure_iq4nl_mmq()
    } elif (fmt == int(KqFmt.q51)) {
        return ensure_q51_mmq()
    } elif (fmt == int(KqFmt.q4032)) {
        return ensure_q4032_mmq()
    } elif (fmt == int(KqFmt.q5032)) {
        return ensure_q5032_mmq()
    } elif (fmt == int(KqFmt.iq4nl32)) {
        return ensure_iq4nl32_mmq()
    } elif (fmt == int(KqFmt.q8)) {
        return ensure_q8_mmq()
    }
    panic("cud_mmq_ensure: format slot {fmt} has no int8 MMQ leaf")
}

//! whether `fmt` has an expert leaf on the MMQ template (`MmqT` under `MOE`), compiled
def cud_mmq_moe_ensure(fmt : int) : bool {
    return ensure_iq4xs_mmq_moe() if (fmt == int(KqFmt.iq4xs))
    return ensure_iq3s4_mmq_moe() if (fmt == int(KqFmt.iq3s4))
    return ensure_iq3xxs_mmq_moe() if (fmt == int(KqFmt.iq3xxs))
    return ensure_iq2s_mmq_moe() if (fmt == int(KqFmt.iq2s))
    return ensure_iq4nl32_mmq_moe() if (fmt == int(KqFmt.iq4nl32))
    return ensure_q20_mmq_moe() if (fmt == int(KqFmt.q20))
    return false
}

//! whether the expert leaf of `fmt` reads its token rows through the row map (a gate / up leaf: `ROWMAP`), or in bucket order
def cud_mmq_moe_mapped(fmt : int) : bool
    => fmt == int(KqFmt.iq4xs) || fmt == int(KqFmt.iq3s4) || fmt == int(KqFmt.iq3xxs) || fmt == int(KqFmt.iq2s)

//! the expert leaf of `fmt` over the expert schedule: the planes, the Q8_0 rows and their scales, the output rows, the schedule,
//! and the row map a mapped leaf reads (unread by the others)
def cud_mmq_moe_enc(fmt : int; var s : void?; bufs : uint64 const[7]; var pc : MmqArgs; wgs : int64) {
    if (fmt == int(KqFmt.iq4xs)) {
        enc_iq4xs_mmq_moe(s, bufs, pc, wgs)
    } elif (fmt == int(KqFmt.iq3s4)) {
        enc_iq3s4_mmq_moe(s, bufs, pc, wgs)
    } elif (fmt == int(KqFmt.iq3xxs)) {
        enc_iq3xxs_mmq_moe(s, bufs, pc, wgs)
    } elif (fmt == int(KqFmt.iq2s)) {
        enc_iq2s_mmq_moe(s, bufs, pc, wgs)
    } elif (fmt == int(KqFmt.iq4nl32)) {
        enc_iq4nl32_mmq_moe(s, fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], bufs[5]), pc, wgs)
    } elif (fmt == int(KqFmt.q20)) {
        enc_q20_mmq_moe(s, fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], bufs[5]), pc, wgs)
    } else {
        panic("dasLLAMA cuda: no MMQ expert leaf stamps format slot {fmt}")
    }
}

//! one dispatch of the int8 MMQ leaf of `fmt`; `bufs` is [wq, ws, xq, xs, y, xsum] - a leaf without a min term binds the first five
def cud_mmq_enc(fmt : int; var s : void?; bufs : uint64 const[6]; var pc : MmqArgs; wgs : int64) {
    var b5 = fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4])
    if (fmt == int(KqFmt.k4)) {
        enc_k4_mmq(s, bufs, pc, wgs)
    } elif (fmt == int(KqFmt.q51)) {
        enc_q51_mmq(s, bufs, pc, wgs)
    } elif (fmt == int(KqFmt.iq4xs)) {
        enc_iq4xs_mmq(s, b5, pc, wgs)
    } elif (fmt == int(KqFmt.q40)) {
        enc_q40_mmq(s, b5, pc, wgs)
    } elif (fmt == int(KqFmt.iq4nl)) {
        enc_iq4nl_mmq(s, b5, pc, wgs)
    } elif (fmt == int(KqFmt.q4032)) {
        enc_q4032_mmq(s, b5, pc, wgs)
    } elif (fmt == int(KqFmt.q5032)) {
        enc_q5032_mmq(s, b5, pc, wgs)
    } elif (fmt == int(KqFmt.iq4nl32)) {
        enc_iq4nl32_mmq(s, b5, pc, wgs)
    } elif (fmt == int(KqFmt.q8)) {
        enc_q8_mmq(s, b5, pc, wgs)
    } else {
        panic("cud_mmq_enc: format slot {fmt} has no int8 MMQ leaf")
    }
}

//! `bufs` is the family's [wq, ws, regions, xq, xs, y]; a kq leaf gets the grid codebooks appended as its seventh
def cud_gemv_cls_enc(fmt : int; var s : void?; bufs : uint64 const[6]; var pc : GemvArgs; wgs : int64) {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a format
    if (fmt == int(KqFmt.q8)) {
        if (cud_alt(CUD_ALT_Q8_GEMV_ROW) && pc.n >= Q8_GEMV_ROW_MIN_N && pc.nreg * pc.d <= Q8_GEMV_ROW_MAX_ROWS) {
            enc_q8_gemv_row_cls(s, bufs, pc, int64(pc.nreg) * int64(pc.d))
        } else {
            enc_q8_gemv_cls(s, bufs, pc, wgs)
        }
    } elif (fmt == int(KqFmt.mx4)) {
        enc_mx4_gemv_cls(s, bufs, pc, wgs)
    } elif (kq_sb(fmt)) {
        var kb = fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], bufs[5], cud_kq_grid())
        kq_tile_stamp(fmt, CUD_SKIP_KQ, "gemv") <| $() {
            tile_enc_cls(s, kb, pc, wgs)
        }
    } else {
        kq_tile_stamp(fmt, CUD_SKIP_B32, "gemv") <| $() {
            tile_enc_cls(s, bufs, pc, wgs)
        }
    }
}

let CUD_GU_SHELLS = "gu_cls"   //! the fused routed gate-up shell, the one tail of its ladders
//! the (format, shell) pairs no fused gate-up stamp serves: the superblock ladder (the per-32 members dropped), then the per-32 one
let private CUD_GU_SKIP_KQ = "q8 q51 mx4 iq4nl32 q4032 q5032 q20 q10 q40/gu_cls k3/gu_cls iq3s/gu_cls iq3xxs/gu_cls iq4nl/gu_cls k2/gu_cls iq2s/gu_cls iq2xs/gu_cls iq2xxs/gu_cls iq3s4/gu_cls iq1s/gu_cls iq1m/gu_cls tq2/gu_cls tq1/gu_cls"
let private CUD_GU_SKIP_B32 = "!b32 q8/gu_cls q51/gu_cls iq4nl32/gu_cls q4032/gu_cls q5032/gu_cls q20/gu_cls q10/gu_cls"

//! whether format `fmt` stamps the fused routed gate-up shell on this home
def cud_gemv_gu_fmt(fmt : int) : bool {
    let shell = 0
    return kq_sb(fmt) ? kq_tile_stamped(fmt, CUD_GU_SKIP_KQ, shell, CUD_GU_SHELLS) : kq_tile_stamped(fmt, CUD_GU_SKIP_B32, shell, CUD_GU_SHELLS)
}

//! the fused routed gate-up stamp of format `fmt` loads
def cud_gemv_gu_ensure(fmt : int) : bool {   // nolint:STYLE037 - the stamp's ladders, one arm per KqFmt member
    let shell = 0
    var r = false
    if (kq_sb(fmt)) {
        kq_tile_stamp(fmt, CUD_GU_SKIP_KQ, "gemv", shell, CUD_GU_SHELLS) <| $() {
            r = tile_ensure()
        }
    } else {
        kq_tile_stamp(fmt, CUD_GU_SKIP_B32, "gemv", shell, CUD_GU_SHELLS) <| $() {
            r = tile_ensure()
        }
    }
    return r
}

//! one fused routed gate-up dispatch of format `fmt`: `bufs` is the per-32 family's [wq, ws, gate regions, xq, xs, y, up regions,
//! gate bias, up bias, slot experts, outq, outs]; a superblock stamp carries no bias rows and takes the grid codebooks at its seventh
def cud_gemv_gu_enc(fmt : int; var s : void?; bufs : uint64 const[12]; var pc : GemvArgs; wgs : int64) {   // nolint:STYLE037 - the stamp's ladders, one arm per KqFmt member
    let shell = 0
    if (kq_sb(fmt)) {
        var kb = fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], bufs[5], cud_kq_grid(), bufs[6], bufs[10], bufs[11])
        kq_tile_stamp(fmt, CUD_GU_SKIP_KQ, "gemv", shell, CUD_GU_SHELLS) <| $() {
            tile_enc(s, kb, pc, wgs)
        }
    } else {
        kq_tile_stamp(fmt, CUD_GU_SKIP_B32, "gemv", shell, CUD_GU_SHELLS) <| $() {
            tile_enc(s, bufs, pc, wgs)
        }
    }
}

let CUD_RSKIP_SHELLS = "skip_cls"   //! the one-row GEMV that leaves marked regions alone, the one tail of its ladders
//! the (format, shell) pairs no such stamp serves: the superblock ladder (the per-32 members dropped), then the per-32 one
let private CUD_RSKIP_KQ = "q8 q51 mx4 iq4nl32 q4032 q5032 q20 q10 q40/skip_cls iq3s/skip_cls iq2xs/skip_cls iq2xxs/skip_cls nv4/skip_cls iq1s/skip_cls iq1m/skip_cls tq2/skip_cls tq1/skip_cls"
let private CUD_RSKIP_B32 = "!b32 q51/skip_cls q4032/skip_cls q5032/skip_cls q10/skip_cls"

//! whether format `fmt` stamps the region-skipping one-row GEMV on this home
def cud_gemv_rskip_fmt(fmt : int) : bool {
    let shell = 0
    return kq_sb(fmt) ? kq_tile_stamped(fmt, CUD_RSKIP_KQ, shell, CUD_RSKIP_SHELLS) : kq_tile_stamped(fmt, CUD_RSKIP_B32, shell, CUD_RSKIP_SHELLS)
}

//! the region-skipping one-row GEMV of format `fmt` loads
def cud_gemv_rskip_ensure(fmt : int) : bool {   // nolint:STYLE037 - the stamp's ladders, one arm per KqFmt member
    let shell = 0
    var r = false
    if (kq_sb(fmt)) {
        kq_tile_stamp(fmt, CUD_RSKIP_KQ, "gemv", shell, CUD_RSKIP_SHELLS) <| $() {
            r = tile_ensure()
        }
    } else {
        kq_tile_stamp(fmt, CUD_RSKIP_B32, "gemv", shell, CUD_RSKIP_SHELLS) <| $() {
            r = tile_ensure()
        }
    }
    return r
}

//! one region-skipping GEMV of format `fmt` over `rows` rows: `bufs` is the family's [wq, ws, regions, xq, xs, y], a region
//! whose record names `GEMV_REGION_SKIP` left alone
def cud_gemv_rskip_enc(fmt : int; var s : void?; bufs : uint64 const[6]; var pc : GemvArgs; rows : int64) {   // nolint:STYLE037 - the stamp's ladders, one arm per KqFmt member
    let shell = 0
    pc.lanes_per_row = gemv_lanes_per_row(fmt, int64(pc.n))
    let wgs = cud_gemv_wgs(rows, pc.lanes_per_row)
    if (kq_sb(fmt)) {
        var kb = fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], bufs[5], cud_kq_grid())
        kq_tile_stamp(fmt, CUD_RSKIP_KQ, "gemv", shell, CUD_RSKIP_SHELLS) <| $() {
            tile_enc(s, kb, pc, wgs)
        }
    } else {
        kq_tile_stamp(fmt, CUD_RSKIP_B32, "gemv", shell, CUD_RSKIP_SHELLS) <| $() {
            tile_enc(s, bufs, pc, wgs)
        }
    }
}

let CUD_XB_SHELLS = "xb_cls"   //! the superblock GEMV over a Q8_0 feed, the one tail of its ladders
//! the (format, shell) pairs no such stamp serves, the per-32 members dropped: their own GEMV reads the Q8_0 feed
let private CUD_XB_SKIP = "q8 q51 mx4 iq4nl32 q4032 q5032 q20 q10 q40/xb_cls k3/xb_cls iq3s/xb_cls iq3xxs/xb_cls iq4nl/xb_cls k2/xb_cls iq2s/xb_cls iq2xs/xb_cls iq2xxs/xb_cls iq3s4/xb_cls iq1s/xb_cls iq1m/xb_cls tq2/xb_cls tq1/xb_cls"

//! whether superblock format `fmt` stamps the GEMV over a Q8_0 feed on this home
def cud_gemv_xb_fmt(fmt : int) : bool {
    let shell = 0
    return kq_sb(fmt) && kq_tile_stamped(fmt, CUD_XB_SKIP, shell, CUD_XB_SHELLS)
}

//! the GEMV over a Q8_0 feed of superblock format `fmt` loads
def cud_gemv_xb_ensure(fmt : int) : bool {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    let shell = 0
    var r = false
    kq_tile_stamp(fmt, CUD_XB_SKIP, "gemv", shell, CUD_XB_SHELLS) <| $() {
        r = tile_ensure()
    }
    return r
}

//! one GEMV of superblock format `fmt` over `rows` rows against a Q8_0 feed: `bufs` is the family's [wq, ws, regions, xq, xs, y]
def cud_gemv_xb_enc(fmt : int; var s : void?; bufs : uint64 const[6]; var pc : GemvArgs; rows : int64) {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    let shell = 0
    pc.lanes_per_row = gemv_lanes_per_row(fmt, int64(pc.n))
    let wgs = cud_gemv_wgs(rows, pc.lanes_per_row)
    var kb = fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], bufs[5], cud_kq_grid())
    kq_tile_stamp(fmt, CUD_XB_SKIP, "gemv", shell, CUD_XB_SHELLS) <| $() {
        tile_enc(s, kb, pc, wgs)
    }
}

//! the token-table gather of format `fmt` loads: q8's `EmbGather`, a superblock format's `KqEmb<Fmt>` leaf, a per-32 format's `<Fmt>Emb`
def cud_emb_ensure(fmt : int) : bool {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    return ensure_emb_gather_cls() if (fmt == int(KqFmt.q8))
    var r = false
    kq_tile_stamp(fmt, CUD_EMB_SKIP, "emb") <| $() {
        r = tile_ensure_cls()
    }
    return r
}

//! row r of `y` is the table row `ids[r]`, or the host's staged row in `xh` where the id is `EMB_ID_HOST`
def cud_emb_enc(fmt : int; var s : void?; wq, ws, ids, xh, y : uint64; npos, dim, wblk0 : int64; escale : float) {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a format
    if (fmt == int(KqFmt.q8)) {
        var pce = EmbArgs(npos = uint(npos), dim = uint(dim), wblk0 = uint(wblk0), embed_scale = escale)
        enc_emb_gather_cls(s, fixed_array(wq, ws, ids, y, xh), pce, (npos * dim / 4l + 255l) / 256l)
        return
    }
    var pc = GemvArgs(n = uint(dim), nreg = uint(npos), wblk0 = uint(wblk0), escale = escale)
    let wgs = (npos * (dim / KQ_B32_ELEMS) + int64(CUD_WG_X) - 1l) / int64(CUD_WG_X)
    if (kq_sb(fmt)) {
        var kb = fixed_array(wq, ws, ids, ids, xh, y, cud_kq_grid())
        kq_tile_stamp(fmt, CUD_SKIP_KQ, "emb") <| $() {
            tile_enc_cls(s, kb, pc, wgs)
        }
    } else {
        var bb = fixed_array(wq, ws, ids, ids, xh, y)
        kq_tile_stamp(fmt, CUD_SKIP_B32, "emb") <| $() {
            tile_enc_cls(s, bb, pc, wgs)
        }
    }
}

//! the eight-column Q8_0 leaf's grid: a subgroup a pair of a region's rows (the stamp's `R2`), an odd region's last pair one row
def cud_q8_gemv_n8_wgs(pc : GemvArgs) : int64 => cud_gemv_wgs(int64(pc.nreg) * ((int64(pc.d) + 1l) / 2l), 0u)

//! the N-column leaf of format `fmt` over `pc.ncols` activation rows (1 to GEMV_COL_TILE): q8's stamp by the count, a kq leaf
//! with the grid codebooks as its seventh plane, a per-32 leaf over the family's six
def private cud_gemv_cls_enc_n(fmt : int; var s : void?; bufs : uint64 const[6]; var pc : GemvArgs; wgs : int64) {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a format
    if (fmt == int(KqFmt.q8)) {
        if (pc.ncols <= 2u) {
            enc_q8_gemv_n2_cls(s, bufs, pc, wgs)
        } elif (pc.ncols <= 4u) {
            enc_q8_gemv_n4_cls(s, bufs, pc, wgs)
        } else {
            enc_q8_gemv_n8_cls(s, bufs, pc, cud_q8_gemv_n8_wgs(pc))
        }
    } elif (fmt == int(KqFmt.mx4)) {
        enc_mx4_gemv_n_cls(s, bufs, pc, wgs)
    } elif (kq_sb(fmt)) {
        var kb = fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], bufs[5], cud_kq_grid())
        let gwgs = cud_gemv_wgs(int64(pc.nreg) * ((int64(pc.d) + int64(KQ_N_RR) - 1l) / int64(KQ_N_RR)), pc.lanes_per_row)   // a region's rows in groups of KQ_N_RR
        if (pc.ncols <= 4u) {   // the four-column stamps hold half the accumulators: more of their groups run at once
            kq_tile_stamp(fmt, CUD_SKIP_KQ, "gemv") <| $() {
                tile_enc_n4_cls(s, kb, pc, gwgs)
            }
        } else {
            kq_tile_stamp(fmt, CUD_SKIP_KQ, "gemv") <| $() {
                tile_enc_n_cls(s, kb, pc, gwgs)
            }
        }
    } else {
        kq_tile_stamp(fmt, CUD_SKIP_B32, "gemv") <| $() {
            tile_enc_n_cls(s, bufs, pc, wgs)
        }
    }
}

//! `pc.ncols` past one tiles the N-column leaf by GEMV_COL_TILE, the y rows `pc.ystride` apart (`ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-col-tiles`)
def cud_gemv_enc(fmt : int; var s : void?; bufs : uint64 const[6]; var pc : GemvArgs; rows : int64) {
    pc.lanes_per_row = gemv_lanes_per_row(fmt, int64(pc.n))
    let wgs = cud_gemv_wgs(rows, pc.lanes_per_row)
    if (pc.ncols <= 1u) {
        cud_gemv_cls_enc(fmt, s, bufs, pc, wgs)
        return
    }
    each_col_tile(pc, pc.ncols, GEMV_COL_TILE) $ {
        cud_gemv_cls_enc_n(fmt, s, bufs, pc, wgs)
    }
}

//! the fused gate-up stamp over `pc.ncols` rows in tiles of GU_N_COLS: the narrowest stamp that holds a tile's columns
def cud_gu_n_enc(var s : void?; bufs : uint64 const[8]; var pc : GuNArgs; wgs : int64) {
    each_col_tile(pc, pc.ncols, GU_N_COLS) $ {
        if (pc.ncols <= 1u && cud_alt(CUD_ALT_Q8_GU_WIDE)) {
            enc_q8_gemv_gu_n1w_cls(s, bufs, pc, wgs)
        } elif (pc.ncols <= 1u) {
            enc_q8_gemv_gu_n1_cls(s, bufs, pc, wgs)
        } elif (pc.ncols <= 2u) {
            enc_q8_gemv_gu_n2_cls(s, bufs, pc, wgs)
        } elif (pc.ncols <= 4u) {
            enc_q8_gemv_gu_n4_cls(s, bufs, pc, wgs)
        } else {
            enc_q8_gemv_gu_n8_cls(s, bufs, pc, wgs)
        }
    }
}

//! the four-wide stamp's columns: rows, the row base and a column's stride on whole float4 words
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-col-tiles")]
def cud_router_v4_enc_cols(var s : void?; bufs : uint64 const[4]; var pc : GkRouterArgs; ne : int64) {
    each_col_tile(pc, max(pc.ncols, 1u), GEMV_COL_TILE) $ {
        enc_router_gemv_v4_cls(s, bufs, pc, ne)
    }
}

//! the router GEMV over `pc.ncols` columns (0 or 1 = one row) in tiles of GEMV_COL_TILE: `f16` the f16 rows' stamp (`hw` its
//! halfword walk), else the f32 rows'
[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-col-tiles")]
def cud_router_enc_cols(f16 : bool; var s : void?; bufs : uint64 const[4]; var pc : GkRouterArgs; ne : int64; hw : bool = false) {
    each_col_tile(pc, max(pc.ncols, 1u), GEMV_COL_TILE) $ {
        if (f16 && hw) {
            enc_router_gemv_f16_hw_cls(s, bufs, pc, ne)
        } elif (f16) {
            enc_router_gemv_f16_cls(s, bufs, pc, ne)
        } else {
            enc_router_gemv_cls(s, bufs, pc, ne)
        }
    }
}

//! the Q8_0 cm2 l tile (`Q8Cm2T` over the shared 128 x 256 workgroup fragments): the window's GEMM over the f16 activation panel
[cuda_dispatch(name = "q8_batch_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8Cm2L : Q8Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "q8_batch_cm2l_cls_cuda")]   //! two blocks an SM at 128 registers; the down shape gives a little back
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "q8_batch_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8Cm2M : Q8Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "q8_batch_cm2m_cls_cuda")]   //! two blocks an SM at 128 registers under the pipelined decode
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "q8_batch_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8Cm2S : Q8Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "q8_batch_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_k4_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuK4Cm2L : K4Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    //! two blocks an SM: unbounded, the l tile takes 174 registers and one block, and the gate/up shape runs a quarter slower
    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_k4_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_k4_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuK4Cm2M : K4Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_k4_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_k4_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuK4Cm2S : K4Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_k4_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_q40_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuQ40Cm2L : Q40Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_q40_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_q40_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuQ40Cm2M : Q40Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_q40_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_q40_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuQ40Cm2S : Q40Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_q40_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_k5_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuK5Cm2L : K5Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_k5_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_k5_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuK5Cm2M : K5Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_k5_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_k5_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuK5Cm2S : K5Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_k5_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_k6_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuK6Cm2L : K6Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    //! two blocks an SM, as the k4 l leaf
    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_k6_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_k6_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuK6Cm2M : K6Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_k6_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_k6_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuK6Cm2S : K6Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_k6_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq4xs_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuIq4xsCm2L : Iq4xsCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_iq4xs_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq4xs_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuIq4xsCm2M : Iq4xsCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq4xs_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq4xs_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuIq4xsCm2S : Iq4xsCm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq4xs_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_k3_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuK3Cm2L : K3Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_k3_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_k3_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuK3Cm2M : K3Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_k3_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_k3_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuK3Cm2S : K3Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_k3_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq3s_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuIq3sCm2L : Iq3sCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_iq3s_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq3s_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuIq3sCm2M : Iq3sCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq3s_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq3s_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuIq3sCm2S : Iq3sCm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq3s_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq3xxs_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuIq3xxsCm2L : Iq3xxsCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_iq3xxs_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq3xxs_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuIq3xxsCm2M : Iq3xxsCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq3xxs_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq3xxs_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuIq3xxsCm2S : Iq3xxsCm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq3xxs_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq4nl_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuIq4nlCm2L : Iq4nlCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_iq4nl_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq4nl_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuIq4nlCm2M : Iq4nlCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq4nl_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq4nl_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuIq4nlCm2S : Iq4nlCm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq4nl_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! the nv4 cm2 l tile: `Nv4Cm2T`
[cuda_dispatch(name = "kq_batch_nv4_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuNv4Cm2L : Nv4Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_nv4_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! the nv4 cm2 m tile: `Nv4Cm2T`
[cuda_dispatch(name = "kq_batch_nv4_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuNv4Cm2M : Nv4Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_nv4_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! the nv4 cm2 s tile: `Nv4Cm2T`
[cuda_dispatch(name = "kq_batch_nv4_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuNv4Cm2S : Nv4Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_nv4_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_k2_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuK2Cm2L : K2Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_k2_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_k2_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuK2Cm2M : K2Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_k2_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_k2_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuK2Cm2S : K2Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_k2_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! `K2Cm2T`'s TQ2_0 stamps (`TQ2`): k2's l, m and s columns over the two-byte d row
[cuda_dispatch(name = "kq_batch_tq2_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuTq2Cm2L : K2Cm2T {
    override TQ2 = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_tq2_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! `K2Cm2T`'s TQ2_0 m column
[cuda_dispatch(name = "kq_batch_tq2_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuTq2Cm2M : K2Cm2T {
    override TQ2 = true
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_tq2_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! `K2Cm2T`'s TQ2_0 s column
[cuda_dispatch(name = "kq_batch_tq2_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuTq2Cm2S : K2Cm2T {
    override TQ2 = true
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_tq2_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! `Tq1Cm2T`'s stamps: tq2's l, m and s columns over the 52-byte block
[cuda_dispatch(name = "kq_batch_tq1_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuTq1Cm2L : Tq1Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_tq1_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! `Tq1Cm2T`'s m column
[cuda_dispatch(name = "kq_batch_tq1_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuTq1Cm2M : Tq1Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_tq1_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! `Tq1Cm2T`'s s column
[cuda_dispatch(name = "kq_batch_tq1_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuTq1Cm2S : Tq1Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_tq1_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq2s_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuIq2sCm2L : Iq2sCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_iq2s_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq2s_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuIq2sCm2M : Iq2sCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq2s_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq2s_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuIq2sCm2S : Iq2sCm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq2s_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq2xs_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuIq2xsCm2L : Iq2xsCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_iq2xs_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq2xs_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuIq2xsCm2M : Iq2xsCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq2xs_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq2xs_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuIq2xsCm2S : Iq2xsCm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq2xs_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq2xxs_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuIq2xxsCm2L : Iq2xxsCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_iq2xxs_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq2xxs_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuIq2xxsCm2M : Iq2xxsCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq2xxs_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq2xxs_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuIq2xxsCm2S : Iq2xxsCm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq2xxs_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! `Iq1sCm2T`'s l column
[cuda_dispatch(name = "kq_batch_iq1s_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuIq1sCm2L : Iq1sCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_iq1s_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! `Iq1sCm2T`'s m column
[cuda_dispatch(name = "kq_batch_iq1s_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuIq1sCm2M : Iq1sCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq1s_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! `Iq1sCm2T`'s s column
[cuda_dispatch(name = "kq_batch_iq1s_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuIq1sCm2S : Iq1sCm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq1s_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! `Iq1mCm2T`'s l column
[cuda_dispatch(name = "kq_batch_iq1m_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuIq1mCm2L : Iq1mCm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_iq1m_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! `Iq1mCm2T`'s m column
[cuda_dispatch(name = "kq_batch_iq1m_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuIq1mCm2M : Iq1mCm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq1m_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! `Iq1mCm2T`'s s column
[cuda_dispatch(name = "kq_batch_iq1m_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuIq1mCm2S : Iq1mCm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq1m_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq3s4_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuIq3s4Cm2L : Iq3s4Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "kq_batch_iq3s4_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq3s4_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuIq3s4Cm2M : Iq3s4Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq3s4_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "kq_batch_iq3s4_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuIq3s4Cm2S : Iq3s4Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq3s4_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "q51_batch_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuQ51Cm2L : Q51Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "q51_batch_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "q51_batch_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuQ51Cm2M : Q51Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "q51_batch_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "iq4nl32_batch_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuIq4nl32Cm2L : Iq4nl32Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "iq4nl32_batch_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "iq4nl32_batch_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuIq4nl32Cm2M : Iq4nl32Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "iq4nl32_batch_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "q4032_batch_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuQ4032Cm2L : Q4032Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "q4032_batch_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "q4032_batch_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuQ4032Cm2M : Q4032Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "q4032_batch_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "q5032_batch_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuQ5032Cm2L : Q5032Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "q5032_batch_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "q5032_batch_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuQ5032Cm2M : Q5032Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "q5032_batch_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "q20_batch_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuQ20Cm2L : Q20Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "q20_batch_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "q10_batch_cm2l_cls", grid = "wgs", params = "wgs : int64")]
class CuQ10Cm2L : Q10Cm2T {
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x256
    typedef ACC = coopmatWgAcc_f16_128x256
    typedef ACCW = coopmatWgAcc_f32_128x256

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "q10_batch_cm2l_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "q20_batch_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuQ20Cm2M : Q20Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "q20_batch_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "q10_batch_cm2m_cls", grid = "wgs", params = "wgs : int64")]
class CuQ10Cm2M : Q10Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "q10_batch_cm2m_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "q51_batch_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuQ51Cm2S : Q51Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "q51_batch_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! the mx4 rail's s column (`Mx4Cm2T`): the expert schedule's 32-row pieces (gpt-oss's routed stacks; a dense mx4 plane never exists)
[cuda_dispatch(name = "mx4_batch_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuMx4Cm2S : Mx4Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "mx4_batch_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! ... and its e column (`Mx4Cm2T`): the schedule's 128-row pieces
[cuda_dispatch(name = "mx4_batch_cm2e_cls", grid = "wgs", params = "wgs : int64")]
class CuMx4Cm2E : Mx4Cm2T {
    override BN = 128u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "mx4_batch_cm2e_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "iq4nl32_batch_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuIq4nl32Cm2S : Iq4nl32Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "iq4nl32_batch_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "q4032_batch_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuQ4032Cm2S : Q4032Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "q4032_batch_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "q5032_batch_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuQ5032Cm2S : Q5032Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "q5032_batch_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "q20_batch_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuQ20Cm2S : Q20Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "q20_batch_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

[cuda_dispatch(name = "q10_batch_cm2s_cls", grid = "wgs", params = "wgs : int64")]
class CuQ10Cm2S : Q10Cm2T {
    override BN = 32u
    override STILE = true
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f16_128x32
    typedef ACCW = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "q10_batch_cm2s_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! the columns no tile serves: mx4 is an expert-only form, so it has the expert schedule's s and e columns and no dense l or m tile
let private CUD_CM2_SKIP = "mx4/cm2l_cls mx4/cm2m_cls"

//! the format slots the skip list leaves the s column alone to: both their l and m stamps are skipped (`<fmt>/cm2l_cls <fmt>/cm2m_cls`)
def private cm2_s_only_slots(skip : string) : table<int> {
    var seen : table<int; int>
    for (tok in split(skip, " ")) {
        let cut = find(tok, "/")
        continue if (cut < 0)
        var f = KqFmt.q8
        continue if (!kq_fmt_of_name(slice(tok, 0, cut), f))
        let stamp = slice(tok, cut + 1)
        seen[int(f)] |= stamp == "cm2l_cls" ? 1 : (stamp == "cm2m_cls" ? 2 : 0)
    }
    var out : table<int>
    for (slot, mask in keys(seen), values(seen)) {
        if (mask == 3) {
            out |> insert(slot)
        }
    }
    return <- out
}

let private CUD_CM2_S_ONLY <- cm2_s_only_slots(CUD_CM2_SKIP)

//! whether format slot `fmt`'s cm2 tiles stop at the s column (`CUD_CM2_SKIP` names no l or m stamp for it): a window dispatches no column that was never stamped
def cud_cm2_s_only(fmt : int) : bool => key_exists(CUD_CM2_S_ONLY, fmt)

let CUD_CM2_TILES = "cm2l_cls cm2m_cls cm2s_cls cm2e_cls"   //! e is the expert schedule's m pieces at the format's own k step (the m stamp on the formats whose step is 64)
let CUD_CM2_TC_L = 0
let CUD_CM2_TC_M = 1
let CUD_CM2_TC_S = 2
let CUD_CM2_TC_E = 3   //! `tc` of the e column

//! the cm2 tile of format `fmt` at column `tc` loads
def cud_cm2_ensure(fmt, tc : int) : bool {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a format's column
    var r = false
    kq_tile_stamp(fmt, CUD_CM2_SKIP, "batch", tc, CUD_CM2_TILES) <| $() {
        r = tile_ensure()
    }
    return r
}

//! `bufs` is [wq, ws, schedule, xf, y]
def cud_cm2_enc(fmt, tc : int; var s : void?; bufs : uint64 const[5]; var pc : BatchArgs; wgs : int64) {   // nolint:STYLE037 — kq_tile_stamp's generated arms, one a format's column
    kq_tile_stamp(fmt, CUD_CM2_SKIP, "batch", tc, CUD_CM2_TILES) <| $() {
        tile_enc(s, bufs, pc, wgs)
    }
}

//! the iq3_s e column (`Iq3sCm2T`)
[cuda_dispatch(name = "kq_batch_iq3s_cm2e_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuIq3sCm2E : Iq3sCm2T {
    override BN = 128u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq3s_cm2e_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! the iq3_xxs e column (`Iq3xxsCm2T`)
[cuda_dispatch(name = "kq_batch_iq3xxs_cm2e_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuIq3xxsCm2E : Iq3xxsCm2T {
    override BN = 128u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq3xxs_cm2e_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! the iq2_s e column (`Iq2sCm2T`)
[cuda_dispatch(name = "kq_batch_iq2s_cm2e_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuIq2sCm2E : Iq2sCm2T {
    override BN = 128u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq2s_cm2e_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! the iq2_xs e column (`Iq2xsCm2T`)
[cuda_dispatch(name = "kq_batch_iq2xs_cm2e_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuIq2xsCm2E : Iq2xsCm2T {
    override BN = 128u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq2xs_cm2e_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! the iq2_xxs e column (`Iq2xxsCm2T`)
[cuda_dispatch(name = "kq_batch_iq2xxs_cm2e_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuIq2xxsCm2E : Iq2xxsCm2T {
    override BN = 128u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq2xxs_cm2e_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! `Iq1sCm2T`'s e column, 32 deep
[cuda_dispatch(name = "kq_batch_iq1s_cm2e_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuIq1sCm2E : Iq1sCm2T {
    override BN = 128u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq1s_cm2e_cls_cuda")]
    def run {
        cm2_body()
    }
}

//! `Iq1mCm2T`'s e column, 32 deep
[cuda_dispatch(name = "kq_batch_iq1m_cm2e_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuIq1mCm2E : Iq1mCm2T {
    override BN = 128u
    override STILE = true
    override BK = 32u
    override UNR = 8u
    typedef AT = coopmatWgA_f16_128x32
    typedef BT = coopmatWgB_f16_32x128
    typedef ACC = coopmatWgAcc_f16_128x128
    typedef ACCW = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "kq_batch_iq1m_cm2e_cls_cuda")]
    def run {
        cm2_body()
    }
}

struct MmqArgs {
    n : uint      //! reduction width, a multiple of 256 (eight blocks a scale load)
    d : uint      //! the weight rows (the output width), a multiple of 128
    rows : uint   //! the tokens, a multiple of 128
    wblk : uint   //! the plane's first Q8_0 block, a multiple of 8 (eight a quad); unread on a `MOE` stamp (the record's)
    map_off : uint   //! a `MOE` stamp: the dispatch's per-workgroup map word offset in the schedule plane
    ksplit : uint    //! a `KSPLIT` stamp: the reduction width a piece walks, a multiple of 256 - the grid is the tiles once a piece, piece p's rows at p x rows x d of the output plane; unread else
}

//! the MMQ grid: a block a 128 x 128 tile of (weight rows x tokens)
def public mmq_wgs(d, rows : int64) : int64 => (d / 128l) * (rows / 128l)

//! the Q8_0 x int8-activation GEMM in the MMQ shape, the CUDA home's own template over the `cuda_intrinsics` tier
//! (ARCHITECTURE_GPU_SHARED_KERNELS.md, the pairs that stay per home): a block of sixteen warps owns a
//! 128 x 128 tile of (weight rows x tokens) and walks k 128 wide - four Q8_0 blocks a step - with the raw quant blocks of
//! both operands staged by cp.async in a two-deep ring at 144-byte rows (eight uint4 and a pad, so ldmatrix's eight rows
//! hit eight bank groups), the next step's copies in flight under this step's products, the fragments through ldmatrix, the int8
//! mma, and the s32 product of each block scaled by its weight and activation scales into the f32 accumulators; the
//! scales ride registers a 16-byte quad at a time (eight weight halves, four activation floats) and land in shared
//! memory in the lane layouts the fixup reads; a warp owns 32 rows x 32 tokens (two row fragments by two column
//! fragments), sixteen warps the tile; a format joins by staging its blocks decoded to int8 in the weight tile's slot
[ |> template_struct_instance]
class template MmqT {
    //! every leaf names a format tag `FMT`: a per-32 leaf's (`B32`) picks its block words, scale word and decode through the `blk32_*` family, the others' is unread
    @template_constant K4 : bool = false      //!< the weight side: Q4_K superblocks decoded to int8 through registers, a scale and a min a 32-block
    @template_constant LUT : bool = false     //!< ... a codebook superblock format (IQ4_XS, IQ4_NL): the nibbles through the codebook to signed int8, a scale a 32-block, no min
    @template_constant IQODD : bool = false   //!< ... iq3s4: the nibbles to the odd codebook 2q - 15 by arithmetic, over IQ4_XS's tiling
    @template_constant GRID : bool = false    //!< a grid codebook leaf (`GRID3X`, `GRID2S`): the weight plane as words, the codebook's `GRID_WORDS` words in workgroup memory
    @template_constant GRID_WORDS : uint = 256u
    @template_constant GRID3X : bool = false  //!< ... IQ3_XXS: a superblock 24 words (sixteen of grid index bytes, eight aux words), the halved codebook
    @template_constant GRID2S : bool = false  //!< ... IQ2_S: a superblock 18 words (eight of index bytes, eight sign words, two of qh bytes), an index two codebook words
    @template_constant S16 : bool = false     //!< the five-word scale row carries a strip byte a 16 (IQ2_S): a 32-block's two halves fold under their own scales, two products a block
    @template_constant SCGRID : bool = false  //!< the two-word scale row's sub-scale is the iq3 row's 1 + 2s (iq3s4, IQ3_XXS); off, IQ4_XS's signed six bits
    @template_constant QSC : bool = false     //!< the superblock scale row is Q4_0's (five words of d pairs: Q4_0, IQ4_NL); off, IQ4_XS's two words or Q4_K's five
    @template_constant KQ : bool = false      //!< a superblock leaf (K4, LUT or the Q4_0 superblock leaf): the scale rows as words, the weight stage through registers
    @template_constant B32 : bool = false     //!< a per-32 leaf (`FMT`: Q5_1, Q4_0, Q5_0, IQ4_NL): a block's words through registers, a scale word a block; off every stage axis, raw Q8_0 blocks by cp.async
    @template_constant WORDS : bool = false   //!< the scale plane as words (`wsu`: every leaf but Q8_0's halves)
    @template_constant MIN : bool = false     //!< the leaf's blocks carry a min (Q4_K's dmin x mn, Q5_1's m): the activation sums feed the rank-sixteen correction
    @template_constant ROWMAP : bool = false  //!< a `MOE` stamp whose token rows stand where the window left them: bucket row `b`'s quants and scales are row `bkt[b]`'s, so no gather copies them into bucket order
    @template_constant Y16 : bool = false     //!< the output rows land as half floats (`y16`, saturated): a consumer that reads them through a sigmoid needs no more
    @template_constant KSPLIT : bool = false  //!< the reduction split among the grid's pieces (`MmqArgs.ksplit`): a piece walks its own k chunk of every tile into its own partial plane, a reduce sums the planes - a small grid's tiles fill the card where one walk of the whole width leaves it idle. The Q8_0 leaf's alone
    @template_constant MOE : bool = false     //!< the expert schedule's form: the workgroup's record names the plane's block base, the bucket's row base and count and the tile among the bucket's `ceil(cnt / 128)` row tiles; the store is guarded at the bucket's end
    @ssbo @binding = 0 @readonly @role = "weight" wq4 : array<uint4>    //! Q8_0 blocks as two uint4: (row, kb) at (row * nb + kb) * 2; Q4_K and IQ4_XS superblocks as eight, block g's 16 nibble bytes at (row * nsb + sb) * 8 + g
    @ssbo @binding = 0 @readonly @role = "weight" @template_gate = B32 wq : array<uint>        //! the same plane as words: a per-32 block's four nibble words and, on Q5_1 and Q5_0, its qh word
    @ssbo @binding = 0 @readonly @role = "weight" @template_gate = GRID wqg : array<uint>    //! the same plane as words: a grid leaf's superblock
    @ssbo @binding = 1 @readonly @template_gate = "!WORDS" ws4 : array<uint4>    //! weight scales as halves, (row, kb) at row * nb + kb
    @ssbo @binding = 1 @readonly @role = "weight" @template_gate = WORDS wsu : array<uint>        //! the scale rows: Q4_K's five words a superblock - d | dmin, eight sc bytes, eight mn bytes; IQ4_XS's two - d with the scales' high bits, the scales' low nibbles; a per-32 format's word a block or a pair
    @ssbo @binding = 2 @readonly xq4 : array<uint4>    //! the activation quants, the same shape over tokens
    @ssbo @binding = 3 @readonly xs4 : array<uint4>    //! activation scales as floats, (token, kb) at token * nb + kb
    @ssbo @binding = 4 @template_gate = "!Y16" y : array<float>                //! [token][d]
    @ssbo @binding = 4 @template_gate = Y16 y16 : array<float16>   //! [token][d] as half floats
    @ssbo @binding = 5 @readonly @template_gate = MIN xsum4 : array<uint4>   //! the activation blocks' scale x quant sum, the shape of xs4
    @ssbo @binding = 5 @readonly @template_gate = MOE sched : array<uint>   //! the expert schedule: 4-word records [wblk0, row0, cnt, wg0], the per-workgroup map at `pa.map_off`
    @ssbo @binding = 6 @readonly @template_gate = ROWMAP bkt : array<uint>   //! bucket row -> its token row, a tile's read slack past the last bucket's rows
    @kargs pa : MmqArgs
    @workgroup sa : uint4[2304]     //! two stages x 128 rows x nine uint4 (four blocks and a pad)
    @workgroup sb : uint4[2304]
    @workgroup sws : float2[512]    //! row-scale pairs: slot (r >> 4) * 8 + (r & 7) holds rows g, g + 8
    @workgroup sxs : float4[256]    //! token-scale quads: slot (c >> 4) * 4 + ((c & 7) >> 1)
    @workgroup @template_gate = GRID gridw : uint[int(GRID_WORDS)]   //! a grid leaf's codebook, a word four int8 magnitudes
    @workgroup @template_gate = S16 sws2 : float2[512]   //! the rows' scales of each 32-block's high 16, in `sws`'s slots (`sws` holds the low 16's)
    @workgroup @template_gate = MIN rm16 : uint4[512]    //! the rows' min terms as halves (-dmin x mn, or m): [group][row][16 blocks], two groups of four steps in turn
    @workgroup @template_gate = MIN cx16 : uint4[512]    //! the tokens' scale x sum as halves: [group][token][16 blocks]

    //! a quad of IQ4_XS nibble lanes through the codebook to signed int8 lanes, the home's permute decode a word
    def iq4_quad(n : uint4) : uint4 => uint4(cud_iq4_word(n.x), cud_iq4_word(n.y), cud_iq4_word(n.z), cud_iq4_word(n.w))

    //! a superblock leaf's 32-block half `sh` (0: elements 0..15, 4: 16..31) as the int8 codes its format means off the block's nibble quad
    def sb_codes(w : uint4; sh : uint) : uint4 {
        static_if (K4) {
            return blk32_nib_quad(w, sh)
        } elif (GRID3X) {   // `w` is (index word 0, index word 1, aux): a half's four grid words under its two 7-bit sign fields
            return grid_signed(iq3xxs_idx4(sh == 0u ? w.x : w.y), iq3xxs_sgn4(w.z, sh >> 1u))
        } elif (GRID2S) {   // `w` is (index word, sign word, qh byte): a half's two indices, two grid words each, under its two sign bytes
            return grid_signed(iq2s_idx4(w.x, w.z, sh >> 1u), sign_word_sgn4(w.y, sh >> 1u))
        } elif (IQODD) {
            return iq3s4_quad(w, sh)
        } elif (LUT) {
            return iq4_quad(blk32_nib_quad(w, sh))
        } else {
            return blk32_q40_quad(w, sh)
        }
    }

    //! the four codebook words at `i`, each signed by its nibble of `sg`
    def grid_signed(i, sg : uint4) : uint4 {
        static_if (GRID) {
            return uint4(iq3s_signed(gridw[i.x], sg.x), iq3s_signed(gridw[i.y], sg.y),
                         iq3s_signed(gridw[i.z], sg.z), iq3s_signed(gridw[i.w], sg.w))
        } else {
            return uint4(0u)
        }
    }

    //! a superblock leaf's raw words of the 32-block a lane stages at step `kb` (`ksrc` its quad of superblock 0): the nibble
    //! quad, or a grid leaf's words of the block as `sb_codes` reads them
    def kq_raw(ksrc, kb : uint) : uint4 {
        static_if (GRID3X) {
            let wsb = (ksrc >> 3u) + (kb >> 1u)
            let blk = (kb & 1u) * 4u + (ksrc & 7u)
            return uint4(wqg[wsb * 24u + blk * 2u], wqg[wsb * 24u + blk * 2u + 1u], wqg[wsb * 24u + 16u + blk], 0u)
        } static_elif (GRID2S) {
            let wsb = (ksrc >> 3u) + (kb >> 1u)
            let blk = (kb & 1u) * 4u + (ksrc & 7u)
            let qh = (wqg[wsb * 18u + 16u + (blk >> 2u)] >> ((blk & 3u) * 8u)) & 255u
            return uint4(wqg[wsb * 18u + blk], wqg[wsb * 18u + 8u + blk], qh, 0u)
        } else {
            return wq4[ksrc + (kb >> 1u) * 8u + (kb & 1u) * 4u]
        }
    }

    //! a two-word scale row's sub-scale of block `blk`
    [unused_argument(w0)]
    def sb_sub_sc(w0, w1, blk : uint) : int {
        static_if (SCGRID) {
            return grid_sc(w1, blk)
        } else {
            return iq4xs_sc(w0, w1, blk)
        }
    }

    //! a per-32 block's half `sh` as signed int8 lanes: the format's decode, IQ4_NL's through the home's permute
    def b32_codes(w4 : uint4; qh, sh : uint) : uint4 {
        static_if (typeinfo typename(type<FMT>) == typeinfo typename(type<KqTag_iq4nl32>)) {
            return iq4_quad(blk32_nib_quad(w4, sh))
        } static_elif (typeinfo typename(type<FMT>) == typeinfo typename(type<KqTag_q20>)) {
            return blk32_q20_quad(sh == 0u ? w4.x : w4.y)   // a half is one code word
        } else {
            return blk32_quad(type<FMT>, w4, qh, sh)
        }
    }

    //! block `wb`'s four nibble words and its qh word (the first nibble word again where the format has none)
    def b32_words(wb : uint; var w4 : uint4&; var qh : uint&) {
        static_if (B32) {
            let b = wb * blk32_qwords(type<FMT>)
            static_if (typeinfo typename(type<FMT>) == typeinfo typename(type<KqTag_q20>)) {
                w4 = uint4(wq[b], wq[b + 1u], 0u, 0u)   // Q2_0's block is two code words
                qh = 0u
            } else {
                w4 = uint4(wq[b], wq[b + 1u], wq[b + 2u], wq[b + 3u])
                qh = wq[b + blk32_qh_off(type<FMT>)]
            }
        } else {
            w4 = uint4(0u)
            qh = 0u
        }
    }

    //! block `wb`'s (scale, min) pair off the scale plane
    def b32_scale(wb : uint) : float2 {
        static_if (B32) {
            return blk32_scale(type<FMT>, wsu[blk32_sword(type<FMT>, wb)], wb)
        } else {
            return float2(0.0)
        }
    }

    [spirv_inline]
    def mmq_body {
        static_if (MOE) {   // the workgroup's record off the map; a workgroup past the schedule's end (the sentinel) does nothing, as one block
            static_if (MIN) {
                concept_assert(false, "MmqT: the expert schedule's form carries no min term - its schedule sits in the sums' binding")
            }
            let rid = sched[pa.map_off + gl_WorkGroupID.x]
            if (rid != SCHED_NONE) {
                mmq_tile(rid)
            }
        } else {
            mmq_tile(0u)
        }
    }

    //! the tile's plane block base, its first weight row, its first token row and the token row past its last stored one: the
    //! grid's (`rid` unread), or on a `MOE` stamp record `rid`'s bucket and the tile among its row tiles by the plane's column tiles
    def tile_of(rid : uint) : uint4 {
        static_if (MOE) {
            let rb = rid * 4u
            let ttiles = (sched[rb + 2u] + 127u) / 128u
            let lt = gl_WorkGroupID.x - sched[rb + 3u]
            return uint4(sched[rb], (lt / ttiles) * 128u, sched[rb + 1u] + (lt % ttiles) * 128u, sched[rb + 1u] + sched[rb + 2u])
        } else {
            let ttiles = pa.rows / 128u
            var tix = gl_WorkGroupID.x
            static_if (KSPLIT) {
                tix = gl_WorkGroupID.x % ((pa.d / 128u) * ttiles)
            }
            return uint4(pa.wblk, (tix / ttiles) * 128u, (tix % ttiles) * 128u, 0xFFFFFFFFu)
        }
    }

    [spirv_inline, arch(at="../ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md#cuda-asymmetries")]
    def mmq_tile(rid : uint) {   // nolint:STYLE037,STYLE038 - the pipeline and its unrolled products, register- and barrier-coupled; the Q4_K arm's stage and scale rows ride the same barriers
        let nb = pa.n / 32u
        var piece_kb0 = 0u
        var piece_width = pa.n
        var piece_yoff = 0u
        static_if (KSPLIT) {
            let piece = gl_WorkGroupID.x / ((pa.d / 128u) * (pa.rows / 128u))
            piece_kb0 = piece * (pa.ksplit / KQ_B32_ELEMS_U)
            piece_width = min(pa.ksplit, pa.n - piece * pa.ksplit)
            piece_yoff = piece * pa.rows * pa.d
        }
        let nb4 = piece_width / 128u
        let nsb = pa.n / 256u
        let tile = tile_of(rid)
        let wblk = tile.x + piece_kb0
        let m0 = tile.y
        let t0 = tile.z
        let tid = gl_LocalInvocationID.x
        let warp = tid >> 5u
        let lane = tid & 31u
        let wm = warp >> 2u
        let wn = warp & 3u
        let g = lane >> 2u
        let t = lane & 3u
        let mt = lane >> 3u
        let mr = lane & 7u
        // the staging walk: a warp's eight-lane groups each walk one row's whole 128-byte step, so a warp instruction gathers
        // four contiguous rows (four wavefronts, the floor) and each group's eight 16-byte stores land on eight consecutive
        // bank groups; the second copy is the row 64 down
        let srow = (warp << 2u) + (lane >> 3u)
        let sj = lane & 7u
        // thread w of 128 writes word w of its stage's scale slots (consecutive words, no bank conflict); w names the row or
        // column it carries
        let wi = tid & 127u
        let wr = ((wi >> 4u) << 4u) + ((wi & 1u) << 3u) + ((wi >> 1u) & 7u)   // the row of slot wi >> 1, component wi & 1
        let wslot = wi >> 1u
        let wcomp = wi & 1u
        let xc = ((wi >> 4u) << 4u) + (((wi & 3u) >> 1u) << 3u) + (((wi >> 2u) & 3u) << 1u) + (wi & 1u)   // the column of slot wi >> 2, component wi & 3
        let xslot = wi >> 2u
        let xcomp = wi & 3u
        let wstage = tid < 128u
        let xstage = tid >= 128u && tid < 256u
        let nb8 = nb / 8u
        var f00, f01, f10, f11 : coopmatAcc_f32_16x16
        // the scales ride registers a 16-byte quad at a time: a row's eight weight halves serve two steps, the next pair's
        // quad loaded into the registers the second step's read frees; a token's four activation floats serve one step,
        // the next step's quad loaded once this step's is stored
        let wsrc = ((m0 + srow) * nb + wblk) * 2u + sj
        var xrow_a = t0 + srow         // the token rows the lane stages: its own, and the row 64 down
        var xrow_b = t0 + srow + 64u
        var xrow_s = t0 + xc           // ... and the one whose scales it carries
        static_if (ROWMAP) {
            xrow_a = bkt[xrow_a]
            xrow_b = bkt[xrow_b]
            xrow_s = bkt[xrow_s]
        }
        let xsrc = (xrow_a * nb + piece_kb0) * 2u + sj
        let xsrc2 = (xrow_b * nb + piece_kb0) * 2u + sj
        let wb8 = wblk / 8u
        let src2 = nb * 128u   // the row 64 down, in uint4
        let sdst = srow * 9u + sj
        // the KQ and B32 leaves' weight stage goes through registers: a lane one 32-block of a row (16 nibble bytes in, two int8 quads out),
        // eight rows a warp, the whole tile in one copy; the next step's quad is loaded under this step's products
        let krow = (warp << 3u) + (lane >> 2u)
        let kblk = lane & 3u
        let ksrc = (wblk + (m0 + krow) * nsb) * 8u + kblk   // the lane's quad of superblock 0: step kb adds (kb >> 1) * 8 + (kb & 1) * 4
        let kdst = krow * 9u + kblk * 2u
        var wnext : uint4
        var qhn = 0u
        let b32b0 = wblk + (m0 + krow) * nb + kblk   // a per-32 leaf: the lane's block of step 0; step kb adds kb * 4
        static_if (GRID3X) {
            if (tid < 256u) {
                gridw[tid] = iq3xxs_grid_word(int(tid))
            }
            barrier()
        }
        static_if (GRID2S) {
            for [unroll] (gk in range(4)) {
                gridw[tid + uint(gk) * 512u] = iq2s_grid_word(int(tid + uint(gk) * 512u))
            }
            barrier()
        }
        static_if (KQ) {
            wnext = kq_raw(ksrc, 0u)
            sa[kdst] = sb_codes(wnext, 0u)
            sa[kdst + 1u] = sb_codes(wnext, 4u)
            if (nb4 > 1u) {
                wnext = kq_raw(ksrc, 1u)
            }
        } else {
            static_if (B32) {
                b32_words(b32b0, wnext, qhn)
                sa[kdst] = b32_codes(wnext, qhn, 0u)
                sa[kdst + 1u] = b32_codes(wnext, qhn, 4u)
                if (nb4 > 1u) {
                    b32_words(b32b0 + 4u, wnext, qhn)
                }
            } else {
                cp_async_16(unsafe(addr(sa[sdst])), unsafe(addr(wq4[wsrc])))
                cp_async_16(unsafe(addr(sa[sdst + 576u])), unsafe(addr(wq4[wsrc + src2])))
            }
        }
        cp_async_16(unsafe(addr(sb[sdst])), unsafe(addr(xq4[xsrc])))
        cp_async_16(unsafe(addr(sb[sdst + 576u])), unsafe(addr(xq4[xsrc2])))
        cp_async_commit()
        var wcur = uint4(0u)
        var xcur = uint4(0u)
        var xscur = uint4(0u)
        let sb_sc_words = (K4 || QSC || S16) ? 5u : 2u
        var sb_sc_cur, sb_sc_next : uint[5]
        let ksrow = (wblk + (m0 + wr) * nsb) * sb_sc_words
        var b32_sc_min : float2[4]
        let b32_row_blk0 = wblk + (m0 + wr) * nb
        if (wstage) {
            static_if (KQ) {
                for [unroll] (j in range(5)) {
                    if (uint(j) < sb_sc_words) {
                        sb_sc_cur[j] = wsu[ksrow + uint(j)]
                    }
                }
                static_if (K4) {
                    let dm = unpackHalf2x16(sb_sc_cur[0])
                    var mn4 : float[4]
                    for [unroll] (b in range(4)) {
                        let sm = k4_scale_min(dm, sb_sc_cur[1], sb_sc_cur[3], uint(b))
                        sws[uint(b) * 64u + wslot][int(wcomp)] = sm.x
                        mn4[b] = -sm.y
                    }
                    rm16[wr * 2u][0] = packHalf2x16(float2(mn4[0], mn4[1]))   // step 0: group 0, piece 0, the first half of the piece
                    rm16[wr * 2u][1] = packHalf2x16(float2(mn4[2], mn4[3]))
                } static_elif (QSC) {
                    for [unroll] (b in range(4)) {
                        sws[uint(b) * 64u + wslot][int(wcomp)] = q40_d_of(sb_sc_cur[b >> 1], uint(b))
                    }
                } static_elif (S16) {
                    let dx = unpackHalf2x16(sb_sc_cur[0]).x
                    for [unroll] (b in range(4)) {
                        let strip = sb_sc_cur[1 + (b >> 1)] >> uint((b & 1) * 16)
                        sws[uint(b) * 64u + wslot][int(wcomp)] = dx * float(strip & 255u)
                        sws2[uint(b) * 64u + wslot][int(wcomp)] = dx * float((strip >> 8u) & 255u)
                    }
                } else {
                    let dx = unpackHalf2x16(sb_sc_cur[0]).x
                    for [unroll] (b in range(4)) {
                        sws[uint(b) * 64u + wslot][int(wcomp)] = dx * float(sb_sub_sc(sb_sc_cur[0], sb_sc_cur[1], uint(b)))
                    }
                }
                if (nsb > 1u) {
                    for [unroll] (j in range(5)) {
                        if (uint(j) < sb_sc_words) {
                            sb_sc_next[j] = wsu[ksrow + sb_sc_words + uint(j)]
                        }
                    }
                }
            } else {
                static_if (B32) {
                    for [unroll] (b in range(4)) {
                        b32_sc_min[b] = b32_scale(b32_row_blk0 + uint(b))
                        sws[uint(b) * 64u + wslot][int(wcomp)] = b32_sc_min[b].x
                    }
                    static_if (MIN) {
                        rm16[wr * 2u][0] = packHalf2x16(float2(b32_sc_min[0].y, b32_sc_min[1].y))
                        rm16[wr * 2u][1] = packHalf2x16(float2(b32_sc_min[2].y, b32_sc_min[3].y))
                    }
                    if (nb4 > 1u) {
                        for [unroll] (b in range(4)) {
                            b32_sc_min[b] = b32_scale(b32_row_blk0 + 4u + uint(b))
                        }
                    }
                } else {
                    wcur = ws4[wb8 + (m0 + wr) * nb8]
                    let h0 = unpackHalf2x16(wcur.x)
                    let h1 = unpackHalf2x16(wcur.y)
                    sws[wslot][int(wcomp)] = h0.x
                    sws[64u + wslot][int(wcomp)] = h0.y
                    sws[128u + wslot][int(wcomp)] = h1.x
                    sws[192u + wslot][int(wcomp)] = h1.y
                }
            }
        } elif (xstage) {
            xcur = xs4[(xrow_s * nb + piece_kb0) / 4u]
            sxs[xslot][int(xcomp)] = uint_bits_to_float(xcur.x)
            sxs[32u + xslot][int(xcomp)] = uint_bits_to_float(xcur.y)
            sxs[64u + xslot][int(xcomp)] = uint_bits_to_float(xcur.z)
            sxs[96u + xslot][int(xcomp)] = uint_bits_to_float(xcur.w)
            static_if (MIN) {
                xscur = xsum4[(xrow_s * nb + piece_kb0) / 4u]
                cx16[xc * 2u][0] = packHalf2x16(float2(uint_bits_to_float(xscur.x), uint_bits_to_float(xscur.y)))
                cx16[xc * 2u][1] = packHalf2x16(float2(uint_bits_to_float(xscur.z), uint_bits_to_float(xscur.w)))
            }
            if (nb4 > 1u) {
                xcur = xs4[(xrow_s * nb + piece_kb0) / 4u + 1u]
                static_if (MIN) {
                    xscur = xsum4[(xrow_s * nb + piece_kb0) / 4u + 1u]
                }
            }
        }
        // a bucket's last tile is part full: a warp's token columns past the bucket's end, sixteen at a time, run no product
        let live0 = t0 + wn * 32u < tile.w
        let live1 = t0 + wn * 32u + 16u < tile.w
        var kb2 = 0u
        while (kb2 < nb4) {
            for [unroll] (q in range(2)) {
                let kb = kb2 + uint(q)
                if (kb < nb4) {   // a width of an odd count of k128s: the last pair is one step
                    cp_async_wait(0)   // this step's stage landed
                    barrier()          // ... and every warp is done with the other stage, which the next copies overwrite
                    let st = kb & 1u
                    let nk = kb + 1u
                    if (nk < nb4) {
                        let st2 = nk & 1u
                        let nsrc = nk * 8u
                        static_if (KQ) {
                            sa[st2 * 1152u + kdst] = sb_codes(wnext, 0u)
                            sa[st2 * 1152u + kdst + 1u] = sb_codes(wnext, 4u)
                            if (nk + 1u < nb4) {
                                wnext = kq_raw(ksrc, nk + 1u)
                            }
                        } else {
                            static_if (B32) {
                                sa[st2 * 1152u + kdst] = b32_codes(wnext, qhn, 0u)
                                sa[st2 * 1152u + kdst + 1u] = b32_codes(wnext, qhn, 4u)
                                if (nk + 1u < nb4) {
                                    b32_words(b32b0 + (nk + 1u) * 4u, wnext, qhn)
                                }
                            } else {
                                cp_async_16(unsafe(addr(sa[st2 * 1152u + sdst])), unsafe(addr(wq4[wsrc + nsrc])))
                                cp_async_16(unsafe(addr(sa[st2 * 1152u + sdst + 576u])), unsafe(addr(wq4[wsrc + nsrc + src2])))
                            }
                        }
                        cp_async_16(unsafe(addr(sb[st2 * 1152u + sdst])), unsafe(addr(xq4[xsrc + nsrc])))
                        cp_async_16(unsafe(addr(sb[st2 * 1152u + sdst + 576u])), unsafe(addr(xq4[xsrc2 + nsrc])))
                        if (wstage) {
                            static_if (KQ) {
                                if (q == 1) {   // step nk opens a superblock: the prefetched row takes over, the row after it is fetched a superblock ahead
                                    for [unroll] (j in range(5)) {
                                        sb_sc_cur[j] = sb_sc_next[j]
                                    }
                                    if ((nk >> 1u) + 1u < nsb) {
                                        for [unroll] (j in range(5)) {
                                            if (uint(j) < sb_sc_words) {
                                                sb_sc_next[j] = wsu[ksrow + ((nk >> 1u) + 1u) * sb_sc_words + uint(j)]
                                            }
                                        }
                                    }
                                }
                                static_if (K4) {
                                    let dm = unpackHalf2x16(sb_sc_cur[0])
                                    let sc4 = q == 1 ? sb_sc_cur[1] : sb_sc_cur[2]   // step nk's four blocks: the superblock's first four (nk even) or last four
                                    let mnw = q == 1 ? sb_sc_cur[3] : sb_sc_cur[4]
                                    var mn4 : float[4]
                                    for [unroll] (b in range(4)) {
                                        let sm = k4_scale_min(dm, sc4, mnw, uint(b))
                                        sws[st2 * 256u + uint(b) * 64u + wslot][int(wcomp)] = sm.x
                                        mn4[b] = -sm.y
                                    }
                                    let me = (((nk >> 2u) & 1u) * 128u + wr) * 2u + ((nk >> 1u) & 1u)   // step nk's group, its row, the piece holding its four blocks
                                    let mc = int((nk & 1u) * 2u)
                                    rm16[me][mc] = packHalf2x16(float2(mn4[0], mn4[1]))
                                    rm16[me][mc + 1] = packHalf2x16(float2(mn4[2], mn4[3]))
                                } static_elif (QSC) {
                                    let b0 = (nk & 1u) * 4u   // step nk's four blocks of the superblock: their d pairs in words 2 .. 3 (nk odd) or 0 .. 1
                                    for [unroll] (b in range(4)) {
                                        sws[st2 * 256u + uint(b) * 64u + wslot][int(wcomp)] = q40_d_of(sb_sc_cur[int((b0 + uint(b)) >> 1u)], b0 + uint(b))
                                    }
                                } static_elif (S16) {
                                    let dx = unpackHalf2x16(sb_sc_cur[0]).x
                                    let b0 = (nk & 1u) * 4u
                                    for [unroll] (b in range(4)) {
                                        let blk = b0 + uint(b)
                                        let strip = sb_sc_cur[int(1u + (blk >> 1u))] >> ((blk & 1u) * 16u)
                                        sws[st2 * 256u + uint(b) * 64u + wslot][int(wcomp)] = dx * float(strip & 255u)
                                        sws2[st2 * 256u + uint(b) * 64u + wslot][int(wcomp)] = dx * float((strip >> 8u) & 255u)
                                    }
                                } else {
                                    let dx = unpackHalf2x16(sb_sc_cur[0]).x
                                    let b0 = (nk & 1u) * 4u
                                    for [unroll] (b in range(4)) {
                                        sws[st2 * 256u + uint(b) * 64u + wslot][int(wcomp)] = dx * float(sb_sub_sc(sb_sc_cur[0], sb_sc_cur[1], b0 + uint(b)))
                                    }
                                }
                            } else {
                                static_if (B32) {
                                    for [unroll] (b in range(4)) {
                                        sws[st2 * 256u + uint(b) * 64u + wslot][int(wcomp)] = b32_sc_min[b].x
                                    }
                                    static_if (MIN) {
                                        let me = (((nk >> 2u) & 1u) * 128u + wr) * 2u + ((nk >> 1u) & 1u)
                                        let mc = int((nk & 1u) * 2u)
                                        rm16[me][mc] = packHalf2x16(float2(b32_sc_min[0].y, b32_sc_min[1].y))
                                        rm16[me][mc + 1] = packHalf2x16(float2(b32_sc_min[2].y, b32_sc_min[3].y))
                                    }
                                    if (nk + 1u < nb4) {
                                        for [unroll] (b in range(4)) {
                                            b32_sc_min[b] = b32_scale(b32_row_blk0 + (nk + 1u) * 4u + uint(b))
                                        }
                                    }
                                } else {
                                    let h0 = unpackHalf2x16(q == 0 ? wcur.z : wcur.x)   // step nk's four halves: words 2 (nk & 1) .. of its pair's eight
                                    let h1 = unpackHalf2x16(q == 0 ? wcur.w : wcur.y)
                                    sws[st2 * 256u + wslot][int(wcomp)] = h0.x
                                    sws[st2 * 256u + 64u + wslot][int(wcomp)] = h0.y
                                    sws[st2 * 256u + 128u + wslot][int(wcomp)] = h1.x
                                    sws[st2 * 256u + 192u + wslot][int(wcomp)] = h1.y
                                    if (q == 0 && kb2 + 2u < nb4) {   // the quad's last word read: the next pair's quad takes its registers a step ahead
                                        wcur = ws4[wb8 + (m0 + wr) * nb8 + (kb2 >> 1u) + 1u]
                                    }
                                }
                            }
                        } elif (xstage) {
                            sxs[st2 * 128u + xslot][int(xcomp)] = uint_bits_to_float(xcur.x)
                            sxs[st2 * 128u + 32u + xslot][int(xcomp)] = uint_bits_to_float(xcur.y)
                            sxs[st2 * 128u + 64u + xslot][int(xcomp)] = uint_bits_to_float(xcur.z)
                            sxs[st2 * 128u + 96u + xslot][int(xcomp)] = uint_bits_to_float(xcur.w)
                            static_if (MIN) {
                                let xe = (((nk >> 2u) & 1u) * 128u + xc) * 2u + ((nk >> 1u) & 1u)
                                let xcc = int((nk & 1u) * 2u)
                                cx16[xe][xcc] = packHalf2x16(float2(uint_bits_to_float(xscur.x), uint_bits_to_float(xscur.y)))
                                cx16[xe][xcc + 1] = packHalf2x16(float2(uint_bits_to_float(xscur.z), uint_bits_to_float(xscur.w)))
                            }
                            if (nk + 1u < nb4) {
                                xcur = xs4[(xrow_s * nb + piece_kb0) / 4u + nk + 1u]
                                static_if (MIN) {
                                    xscur = xsum4[(xrow_s * nb + piece_kb0) / 4u + nk + 1u]
                                }
                            }
                        }
                    }
                    cp_async_commit()
                    for [unroll] (s in range(4)) {
                        let su = uint(s)
                        let abase = st * 1152u + (wm * 32u + mr + 8u * (mt & 1u)) * 9u + su * 2u + (mt >> 1u)   // the lane's A row: matrices (rows lo, k lo), (rows hi, k lo), (rows lo, k hi), (rows hi, k hi)
                        let bbase = st * 1152u + (wn * 32u + mr + 8u * (mt >> 1u)) * 9u + su * 2u + (mt & 1u)   // the lane's B row: (n lo, k lo), (n lo, k hi), (n hi, k lo), (n hi, k hi)
                        if (live0) {
                            var a0, a1 : coopmatA_s8_16x32
                            ldmatrix(a0, unsafe(addr(sa[abase])))
                            ldmatrix(a1, unsafe(addr(sa[abase + 144u])))
                            var b0, b1 : coopmatB_s8_32x16
                            ldmatrix(b0, unsafe(addr(sb[bbase])))
                            let sw = st * 256u + su * 64u + wm * 16u + g
                            let sx = st * 128u + su * 32u + wn * 8u + t
                            let rs0 = sws[sw]
                            let rs1 = sws[sw + 8u]
                            let cs0 = sxs[sx]
                            let cs1 = sxs[sx + 4u]
                            var s00, s01, s10, s11 : coopmatAcc_s32_16x16
                            static_if (S16) {   // a k16 product a half, each under its own row scales
                                let rh0 = sws2[sw]
                                let rh1 = sws2[sw + 8u]
                                var h00, h01, h10, h11 : coopmatAcc_s32_16x16
                                ldmatrix(b1, unsafe(addr(sb[bbase + 144u])))   // sixteen products a block: one run, no branch a half
                                mma_k16_acc(s00, a0, b0, 0)
                                mma_scale_acc(f00, s00, rs0, cs0)
                                mma_k16_acc(h00, a0, b0, 1)
                                mma_scale_acc(f00, h00, rh0, cs0)
                                mma_k16_acc(s01, a0, b1, 0)
                                mma_scale_acc(f01, s01, rs0, cs1)
                                mma_k16_acc(h01, a0, b1, 1)
                                mma_scale_acc(f01, h01, rh0, cs1)
                                mma_k16_acc(s10, a1, b0, 0)
                                mma_scale_acc(f10, s10, rs1, cs0)
                                mma_k16_acc(h10, a1, b0, 1)
                                mma_scale_acc(f10, h10, rh1, cs0)
                                mma_k16_acc(s11, a1, b1, 0)
                                mma_scale_acc(f11, s11, rs1, cs1)
                                mma_k16_acc(h11, a1, b1, 1)
                                mma_scale_acc(f11, h11, rh1, cs1)
                            } else {
                                s00 = coopmatMulAdd(a0, b0, s00)
                                mma_scale_acc(f00, s00, rs0, cs0)
                                s10 = coopmatMulAdd(a1, b0, s10)
                                mma_scale_acc(f10, s10, rs1, cs0)
                                if (live1) {
                                    ldmatrix(b1, unsafe(addr(sb[bbase + 144u])))
                                    s01 = coopmatMulAdd(a0, b1, s01)
                                    mma_scale_acc(f01, s01, rs0, cs1)
                                    s11 = coopmatMulAdd(a1, b1, s11)
                                    mma_scale_acc(f11, s11, rs1, cs1)
                                }
                            }
                        }
                    }
                    static_if (MIN) {
                        if ((kb & 3u) == 3u) {
                            let mg = (kb >> 2u) & 1u
                            let ra = (mg * 128u + wm * 32u + mr + 8u * (mt & 1u)) * 2u + (mt >> 1u)   // the lane's A row: (rows lo, blocks lo) .. (rows hi, blocks hi)
                            let cb = (mg * 128u + wn * 32u + mr + 8u * (mt >> 1u)) * 2u + (mt & 1u)   // the lane's B row off the [token][blocks] tile
                            var am0, am1 : coopmatA_f16_16x16
                            ldmatrix(am0, unsafe(addr(rm16[ra])))
                            ldmatrix(am1, unsafe(addr(rm16[ra + 32u])))
                            var bm0, bm1 : coopmatB_f16_16x16
                            ldmatrix(bm0, unsafe(addr(cx16[cb])))
                            ldmatrix(bm1, unsafe(addr(cx16[cb + 32u])))
                            f00 = coopmatMulAdd(am0, bm0, f00)
                            f01 = coopmatMulAdd(am0, bm1, f01)
                            f10 = coopmatMulAdd(am1, bm0, f10)
                            f11 = coopmatMulAdd(am1, bm1, f11)
                        }
                    }
                }
            }
            kb2 += 2u
        }
        let d = int(pa.d)
        let ybase = int(piece_yoff + (t0 + wn * 32u) * pa.d + m0 + wm * 32u)   // column-major over [token][d]: a token's row is the fragment's column
        let tend = tile.w
        var whole = true
        static_if (MOE) {
            whole = t0 + 128u <= tend
        }
        static_if (Y16) {
            static_if (MOE) {
                concept_assert(false, "MmqT: the half-float store serves the grid's whole tiles, no expert schedule's guarded one")
            }
            let ucol = m0 + wm * 32u
            let trow0 = t0 + wn * 32u
            for [unroll] (e in range(8)) {
                let r = ucol + mma_acc_row(lane, e)
                let c = trow0 + mma_acc_col(lane, e)
                y16[c * pa.d + r] = half_sat(mma_acc_get(f00, e))
                y16[c * pa.d + r + 16u] = half_sat(mma_acc_get(f10, e))
                y16[(c + 16u) * pa.d + r] = half_sat(mma_acc_get(f01, e))
                y16[(c + 16u) * pa.d + r + 16u] = half_sat(mma_acc_get(f11, e))
            }
        } else {
            if (whole) {
                coopmatStore(f00, y, ybase, d, 1)
                coopmatStore(f01, y, ybase + 16 * d, d, 1)
                coopmatStore(f10, y, ybase + 16, d, 1)
                coopmatStore(f11, y, ybase + 16 * d + 16, d, 1)
            }
            static_if (MOE) {
                if (!whole) {   // the bucket's last tile: its rows past the bucket are the next bucket's, so each lane stores its own elements under the guard
                    let ucol = m0 + wm * 32u
                    let trow0 = t0 + wn * 32u
                    for [unroll] (e in range(8)) {
                        let r = ucol + mma_acc_row(lane, e)
                        let c = trow0 + mma_acc_col(lane, e)
                        if (c < tend) {
                            y[c * pa.d + r] = mma_acc_get(f00, e)
                            y[c * pa.d + r + 16u] = mma_acc_get(f10, e)
                        }
                        if (c + 16u < tend) {
                            y[(c + 16u) * pa.d + r] = mma_acc_get(f01, e)
                            y[(c + 16u) * pa.d + r + 16u] = mma_acc_get(f11, e)
                        }
                    }
                }
            }
        }
    }
}

//! the Q8_0 leaf of the MMQ template: the window chain's GEMM under DASLLAMA_CUDA_MMQ
[cuda_dispatch(name = "q8_mmq", grid = "wgs", params = "wgs : int64")]
class CuQ8Mmq : MmqT {
    typedef FMT = KqTag_q4032

    [cuda_kernel(local_size_x = 512, name = "q8_mmq_cuda")]
    def run {
        mmq_body()
    }
}

//! ... and its split of the reduction (`KSPLIT`): a window GEMM whose tile grid leaves the card idle
[cuda_dispatch(name = "q8_mmq_sk", grid = "wgs", params = "wgs : int64")]
class CuQ8MmqSk : MmqT {
    typedef FMT = KqTag_q4032
    override KSPLIT = true

    [cuda_kernel(local_size_x = 512, name = "q8_mmq_sk_cuda")]
    def run {
        mmq_body()
    }
}

//! ... and its half-float store (`Y16`): a hyper-connection mixer's up GEMM, whose rows the tail reads through a sigmoid
[cuda_dispatch(name = "q8_mmq_y16", grid = "wgs", params = "wgs : int64"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain")]
class CuQ8MmqY16 : MmqT {
    typedef FMT = KqTag_q4032
    override Y16 = true

    [cuda_kernel(local_size_x = 512, name = "q8_mmq_y16_cuda")]
    def run {
        mmq_body()
    }
}

struct MmqFp4Args {
    n : uint      //! reduction width: a multiple of 256 on an nv4 stamp (a superblock the scale row), of 64 on an mx4 one (the last step's tail runs whole k64s)
    d : uint      //! the weight rows (the output width), a multiple of 128; a `MOE` stamp takes any width (its last tile stores under a guard)
    rows : uint   //! the tokens, a multiple of 128 (unread on a `MOE` stamp: the record's rows)
    wblk : uint   //! the plane's first superblock (an `MX` stamp: its first 32-block); unread on a `MOE` stamp (the record's)
    map_off : uint   //! a `MOE` stamp: the dispatch's per-workgroup map word offset in the schedule plane
}

//! a k4-tiled 32-block re-paired into the FP4 feed's (k, k + 8) byte order: the scaled mma needs only both operands under one permutation a strip
def k4_fp4_pairs(w : uint4) : uint4 {
    let m = KQC_NIBBLE_MASK
    return uint4((w.x & m) | ((w.z & m) << 4u), (w.y & m) | ((w.w & m) << 4u),
        ((w.x >> 4u) & m) | (w.z & 0xF0F0F0F0u), ((w.y >> 4u) & m) | (w.w & 0xF0F0F0F0u))
}

def quad_word(q : uint4; i : uint) : uint => i == 0u ? q.x : (i == 1u ? q.y : (i == 2u ? q.z : q.w))

//! the f16 pairs `a` and `b` multiplied half by half, in the register
def f16x2_mul(a, b : uint) : uint => cuda_asm_value("mul.rn.f16x2 %0, %1, %2;", a, b)

//! NVFP4 and MXFP4 on the FP4 tensor rung (sm_120a block-scaled mma): the 128 x 128 MMQ tile over raw e2m1 nibbles on both sides through a two-deep ring; an nv4 stamp stages its device unit whole by cp.async, a superblock a step, the scale quad the ring row's last
[ |> template_struct_instance]
class template MmqFp4T {
    @template_constant MX : bool = false      //!< the MXFP4 form: the plane by 32-block (no superblock lattice), its UE8M0 byte a block read as the k64's pair, the feed's codes a UE8M0 a k32 block, the product through `mma_block_scaled_mx`; no per-tensor factor
    @template_constant MOE : bool = false     //!< the expert schedule's form (`MmqT`'s): the workgroup's record names the plane's block base, the bucket's row base and count and the tile among the bucket's `ceil(cnt / TN)` row tiles; a tile's columns past `d` and its token rows past the bucket's count stay unstored
    @template_constant TN : uint = 128u       //!< the token tile: 128 on the dense stamps and the schedule's m column (sixteen warps, four a side), 32 on its s column (four warps down the weight rows, one across) - the block is `4 x TN` threads
    @template_constant KSTEP : uint = 128u    //!< the reduction one pipeline step stages, a multiple of 128: a row's `KSTEP / 32` quads and a pad quad a stage (the odd stride keeps ldmatrix off the banks), `KSTEP / 64` scale words; a width off the step's lattice (any multiple of 64) runs its last step's missing k64s under zero scales on both sides (the weight stage zero codes, the feed stage the next row's codes the zero scale annuls)
    @ssbo @binding = 0 @readonly @role = "weight" wq4 : array<uint4>    //! the nv4 device units: nine quads a superblock - 32-block g's nibbles at sb * 9 + g, the four k64 scale words at sb * 9 + 8; an `MX` stamp's mx4 plane: 32-block b at b
    @ssbo @binding = 1 @readonly @role = "weight" wsu : array<uint>     //! the nv4 scale plane: a word a superblock, the plane's per-tensor factor as f32 bits; an `MX` stamp's mx4 scale plane: a UE8M0 byte a block, four a word
    @ssbo @binding = 2 @readonly xq4 : array<uint4>    //! the FP4 feed: a token's k / 2 nibble bytes, (k, k + 8) pairs inside each 16
    @ssbo @binding = 3 @readonly xsw : array<uint>     //! ... its k / 64 scale words, four UE4M3 codes each (an `MX` stamp: two UE8M0 codes in the low bytes)
    @ssbo @binding = 4 @readonly xrs : array<float>    //! ... its row scale
    @ssbo @binding = 5 y : array<float>                //! [token][d]
    @ssbo @binding = 6 @readonly @template_gate = MOE sched : array<uint>   //! the expert schedule: 4-word records [wblk0, row0, cnt, wg0], the per-workgroup map at `pa.map_off`
    @kargs pa : MmqFp4Args
    @workgroup sa : uint4[int(2u * 128u * (KSTEP / 32u + 1u))]   //! two stages x 128 rows x (a step's 32-blocks and a pad)
    @workgroup sb : uint4[int(2u * TN * (KSTEP / 32u + 1u))]     //! two stages x TN rows x the same
    @workgroup @template_gate = MX swa : uint[int(2u * 128u * (KSTEP / 64u))]   //! two stages x 128 rows x the step's k64 scale words
    @workgroup swb : uint[int(2u * TN * (KSTEP / 64u))]          //! ... the tokens'

    //! the tile's plane block base: record `rid`'s on a `MOE` stamp, the args' else
    def tile_wblk(rid : uint) : uint {
        static_if (MOE) {
            return sched[rid * 4u]
        } else {
            return pa.wblk
        }
    }

    //! the tile's first weight row and first token row: on a `MOE` stamp record `rid`'s bucket row base and the tile among the
    //! bucket's `ceil(cnt / TN)` row tiles by the plane's `ceil(d / 128)` column tiles, else the grid's tile over `rows`
    def tile_base(rid : uint) : uint2 {
        static_if (MOE) {
            let rb = rid * 4u
            let ttiles = (sched[rb + 2u] + TN - 1u) / TN
            let lt = gl_WorkGroupID.x - sched[rb + 3u]
            return uint2((lt / ttiles) * 128u, sched[rb + 1u] + (lt % ttiles) * TN)
        } else {
            let ttiles = pa.rows / TN
            let tix = gl_WorkGroupID.x
            return uint2((tix / ttiles) * 128u, (tix % ttiles) * TN)
        }
    }

    //! the token row past the tile's last stored one: the bucket's end on a `MOE` stamp (a packed schedule puts the next bucket's rows
    //! right after it, and the plane's slack rows after the last), every row else
    def tile_rows_end(rid : uint) : uint {
        static_if (MOE) {
            return sched[rid * 4u + 1u] + sched[rid * 4u + 2u]
        } else {
            return 0xFFFFFFFFu
        }
    }

    //! k128 step `kb`'s k64 half `h` lies past the row's `nb` blocks: the last step's tail on a width off the step's lattice
    def is_past_row_blocks(kb, h, nb : uint) : bool => kb * 4u + h * 2u >= nb

    def wq_block_index(ksrc, kb : uint) : uint {
        static_if (MX) {
            return ksrc + kb * 4u
        } else {
            return ksrc + (kb >> 1u) * NV4_UNIT_QUADS + (kb & 1u) * 4u
        }
    }

    //! the lane's staged quad of step `kb`: the block's nibbles re-paired, zero past the row's blocks and past the plane's rows
    def w_stage(ksrc, kb, kblk, nb : uint; row_ok : bool) : uint4 => (!row_ok || is_past_row_blocks(kb, kblk >> 1u, nb)) ? uint4(0u) : k4_fp4_pairs(wq4[wq_block_index(ksrc, kb)])

    //! the row scale word of step `kb`'s k64 half `h`: its two UE8M0 bytes, one word (a row's first block is even); zero past the row's blocks and the plane's rows
    def mx_w_scale_word(wblk, row, kb, h, nb : uint; row_ok : bool) : uint {
        if (!row_ok || is_past_row_blocks(kb, h, nb)) {
            return 0u
        }
        let bi = wblk + row * nb + kb * 4u + h * 2u
        return (wsu[bi >> 2u] >> ((bi & 3u) * 8u)) & 0xFFFFu
    }

    //! the token row's scale word of step `kb`'s k64 half `h`, zero past the row's blocks
    def x_scale_word(xsrow, kb, h, nb : uint) : uint => is_past_row_blocks(kb, h, nb) ? 0u : xsw[xsrow + kb * 2u + h]

    [spirv_inline]
    def mmq_body {
        static_if (MOE) {   // the workgroup's record off the map; a workgroup past the schedule's end (the sentinel) does nothing, as one block
            let rid = sched[pa.map_off + gl_WorkGroupID.x]
            if (rid != SCHED_NONE) {
                mmq_tile(rid)
            }
        } else {
            mmq_tile(0u)
        }
    }

    //! the tile: the grid's (`rid` unread), or on a `MOE` stamp record `rid`'s
    [spirv_inline, arch(at="../ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md#cuda-asymmetries")]
    def mmq_tile(rid : uint) {   // nolint:STYLE037,STYLE038 - the pipeline and its unrolled products, register- and barrier-coupled
        let WN = TN / 32u            // warps across the token tile
        let WARPS = 4u * WN          // ... by four down the weight rows
        let THREADS = WARPS * 32u
        let KROWS = THREADS / 4u     // weight rows one stage pass covers: a lane a block, four blocks a k128
        let WI = 128u / KROWS        // stage passes a k128 over the 128 weight rows
        static_if (!MX && KSTEP != uint(KQ_SB_ELEMS)) {
            concept_assert(false, "MmqFp4T: an nv4 stamp steps a superblock (KSTEP 256) - its scale quad is the step's last")
        }
        let KQ = KSTEP / 128u        // k128s a step
        let RS = KSTEP / 32u + 1u    // a row's stride in quads a stage: the step's blocks and the pad
        let SW = KSTEP / 64u         // a row's scale words a stage
        let XS0 = THREADS > 128u ? 128u : 0u   // the token scale lanes: past the 128 weight scale lanes, or the same lanes on a small block
        let SAS = 128u * RS          // a stage of the weight quads
        let SBS = TN * RS            // ... of the token quads
        let SWAS = 128u * SW         // ... of the weight scale words
        let SWBS = TN * SW           // ... of the token scale words
        let nb = pa.n / 32u
        let nsb = pa.n / 256u
        let nbs = (nb + 4u * KQ - 1u) / (4u * KQ)   // the steps, the last one partial on a width off the step's lattice
        let wblk = tile_wblk(rid)
        let tbase = tile_base(rid)
        let m0 = tbase.x
        let t0 = tbase.y
        let tend = tile_rows_end(rid)
        let tid = gl_LocalInvocationID.x
        let warp = tid >> 5u
        let lane = tid & 31u
        let wm = warp / WN
        let wn = warp % WN
        let g = lane >> 2u
        let t = lane & 3u
        let mt = lane >> 3u
        let mr = lane & 7u
        // the weight stage through registers - a lane one 32-block of a row re-paired, `WI` passes a k128, `KQ` k128s a step; the activations by cp.async on the same lane map
        let krow = tid >> 2u
        let kblk = tid & 3u
        let kdst = krow * RS + kblk
        let xsrc = (t0 + krow) * nb + kblk
        var ksrc : uint[int(WI)]      // the lane's blocks of k128 0: `wq_block_index` steps them
        var krow_ok : bool[int(WI)]   // a `MOE` stamp's last column tile reaches past the plane's rows: those stage zero
        for [unroll] (i in range(int(WI))) {
            let row = m0 + krow + uint(i) * KROWS
            static_if (MX) {
                ksrc[i] = wblk + row * nb + kblk
            } else {
                ksrc[i] = (wblk + min(row, pa.d - 1u) * nsb) * NV4_UNIT_QUADS + kblk   // a row past the plane's (a `MOE` stamp's last column tile) stages its last row's unit: the copy stays inside the plane, the store's guard drops the column
            }
            krow_ok[i] = row < pa.d
        }
        let wi = tid & 127u
        let wstage = tid < 128u
        let xi = tid - XS0
        let xstage = tid >= XS0 && tid < XS0 + TN
        let wrow_ok = m0 + wi < pa.d
        let xsrow = (t0 + xi) * (pa.n / 64u)
        var f00, f01, f10, f11 : coopmatAcc_f32_16x16
        var wnext : uint4[int(WI * KQ)]
        static_if (!MX) {
            for [unroll] (i in range(int(WI))) {
                for [unroll] (q in range(int(KQ))) {
                    cp_async_16(unsafe(addr(sa[kdst + uint(i) * KROWS * RS + uint(q) * 4u])), unsafe(addr(wq4[wq_block_index(ksrc[i], uint(q))])))
                }
                if (kblk == 0u) {
                    cp_async_16(unsafe(addr(sa[kdst + uint(i) * KROWS * RS + RS - 1u])), unsafe(addr(wq4[ksrc[i] + NV4_SCALE_QUAD])))
                }
            }
        } else {
            for [unroll] (i in range(int(WI))) {
                for [unroll] (q in range(int(KQ))) {
                    sa[kdst + uint(i) * KROWS * RS + uint(q) * 4u] = w_stage(ksrc[i], uint(q), kblk, nb, krow_ok[i])
                    if (nbs > 1u) {
                        wnext[i * int(KQ) + q] = w_stage(ksrc[i], KQ + uint(q), kblk, nb, krow_ok[i])
                    }
                }
            }
        }
        for [unroll] (q in range(int(KQ))) {
            cp_async_16(unsafe(addr(sb[kdst + uint(q) * 4u])), unsafe(addr(xq4[xsrc + uint(q) * 4u])))
        }
        cp_async_commit()
        var wsnext, xsnext : uint[int(2u * KQ)]   // the next step's scale words, read a step ahead as `wnext` is: a word read and stored in one step holds its warp, and the block's barrier, for the read
        for [unroll] (hh in range(int(2u * KQ))) {
            let h = uint(hh)
            static_if (MX) {
                if (wstage) {
                    swa[wi * SW + h] = mx_w_scale_word(wblk, m0 + wi, h >> 1u, h & 1u, nb, wrow_ok)
                    if (nbs > 1u) {
                        wsnext[hh] = mx_w_scale_word(wblk, m0 + wi, KQ + (h >> 1u), h & 1u, nb, wrow_ok)
                    }
                }
            }
            if (xstage) {
                swb[xi * SW + h] = x_scale_word(xsrow, h >> 1u, h & 1u, nb)
                if (nbs > 1u) {
                    xsnext[hh] = x_scale_word(xsrow, KQ + (h >> 1u), h & 1u, nb)
                }
            }
        }
        var kb = 0u
        while (kb < nbs) {
            cp_async_wait(0)   // this step's stage landed
            barrier()          // ... and every warp is done with the other stage, which the next copies overwrite
            let st = kb & 1u
            let nk = kb + 1u
            if (nk < nbs) {
                let st2 = nk & 1u
                let k0 = nk * KQ   // the next step's first k128
                static_if (!MX) {
                    for [unroll] (i in range(int(WI))) {
                        for [unroll] (q in range(int(KQ))) {
                            cp_async_16(unsafe(addr(sa[st2 * SAS + kdst + uint(i) * KROWS * RS + uint(q) * 4u])), unsafe(addr(wq4[wq_block_index(ksrc[i], k0 + uint(q))])))
                        }
                        if (kblk == 0u) {
                            cp_async_16(unsafe(addr(sa[st2 * SAS + kdst + uint(i) * KROWS * RS + RS - 1u])), unsafe(addr(wq4[ksrc[i] + nk * NV4_UNIT_QUADS + NV4_SCALE_QUAD])))
                        }
                    }
                } else {
                    for [unroll] (i in range(int(WI))) {
                        for [unroll] (q in range(int(KQ))) {
                            sa[st2 * SAS + kdst + uint(i) * KROWS * RS + uint(q) * 4u] = wnext[i * int(KQ) + q]
                            if (nk + 1u < nbs) {
                                wnext[i * int(KQ) + q] = w_stage(ksrc[i], k0 + KQ + uint(q), kblk, nb, krow_ok[i])
                            }
                        }
                    }
                }
                for [unroll] (q in range(int(KQ))) {
                    cp_async_16(unsafe(addr(sb[st2 * SBS + kdst + uint(q) * 4u])), unsafe(addr(xq4[xsrc + (k0 + uint(q)) * 4u])))
                }
                for [unroll] (hh in range(int(2u * KQ))) {
                    let h = uint(hh)
                    static_if (MX) {
                        if (wstage) {
                            swa[st2 * SWAS + wi * SW + h] = wsnext[hh]
                            if (nk + 1u < nbs) {
                                wsnext[hh] = mx_w_scale_word(wblk, m0 + wi, k0 + KQ + (h >> 1u), h & 1u, nb, wrow_ok)
                            }
                        }
                    }
                    if (xstage) {
                        swb[st2 * SWBS + xi * SW + h] = xsnext[hh]
                        if (nk + 1u < nbs) {
                            xsnext[hh] = x_scale_word(xsrow, k0 + KQ + (h >> 1u), h & 1u, nb)
                        }
                    }
                }
            }
            cp_async_commit()
            var a_scale_quad0 = uint4(0u)   // nv4 alone: the ring rows' last quads
            var a_scale_quad1 = uint4(0u)
            static_if (!MX) {
                let sq = st * SAS + (wm * 32u + g + 8u * (lane & 1u)) * RS + RS - 1u
                a_scale_quad0 = sa[sq]
                a_scale_quad1 = sa[sq + 16u * RS]
            }
            for [unroll] (k64h in range(int(2u * KQ))) {
                let k64hu = uint(k64h)
                let abase = st * SAS + (wm * 32u + mr + 8u * (mt & 1u)) * RS + k64hu * 2u + (mt >> 1u)   // the lane's A row: (rows lo, k lo), (rows hi, k lo), (rows lo, k hi), (rows hi, k hi)
                let bbase = st * SBS + (wn * 32u + mr + 8u * (mt >> 1u)) * RS + k64hu * 2u + (mt & 1u)   // the lane's B row: (n lo, k lo), (n lo, k hi), (n hi, k lo), (n hi, k hi)
                var a0, a1 : coopmatA_e2m1_16x64
                ldmatrix(a0, unsafe(addr(sa[abase])))
                ldmatrix(a1, unsafe(addr(sa[abase + 16u * RS])))
                var b0, b1 : coopmatB_e2m1_64x16
                ldmatrix(b0, unsafe(addr(sb[bbase])))
                ldmatrix(b1, unsafe(addr(sb[bbase + 16u * RS])))
                let sw = st * SWAS + (wm * 32u + g + 8u * (lane & 1u)) * SW + k64hu   // the lane's A rows' words: row g from lane % 4 == 0, row g + 8 from lane % 4 == 1
                let sx = st * SWBS + (wn * 32u + g) * SW + k64hu                   // column g of each n-half, from lane % 4 == 0
                var sa0 = 0u
                var sa1 = 0u
                static_if (!MX) {
                    sa0 = quad_word(a_scale_quad0, k64hu)
                    sa1 = quad_word(a_scale_quad1, k64hu)
                } else {
                    sa0 = swa[sw]
                    sa1 = swa[sw + 16u * SW]
                }
                let sb00 = swb[sx]
                let sb01 = swb[sx + 8u * SW]
                let sb10 = swb[sx + 16u * SW]
                let sb11 = swb[sx + 24u * SW]
                static_if (MX) {
                    mma_block_scaled_mx(f00, a0, b0, sa0, sb00, sb01)
                    mma_block_scaled_mx(f01, a0, b1, sa0, sb10, sb11)
                    mma_block_scaled_mx(f10, a1, b0, sa1, sb00, sb01)
                    mma_block_scaled_mx(f11, a1, b1, sa1, sb10, sb11)
                } else {
                    mma_block_scaled(f00, a0, b0, sa0, sb00, sb01)
                    mma_block_scaled(f01, a0, b1, sa0, sb10, sb11)
                    mma_block_scaled(f10, a1, b0, sa1, sb00, sb01)
                    mma_block_scaled(f11, a1, b1, sa1, sb10, sb11)
                }
            }
            kb++
        }
        // the store is column-major over [token][d]: a token's row is the fragment's column
        var site_scale : float
        static_if (MX) {
            site_scale = 1.0
        } else {
            site_scale = uint_bits_to_float(wsu[wblk + m0 * nsb])
        }
        let c0 = t0 + wn * 32u + 2u * t
        let cs0 = float4(xrs[c0], xrs[c0 + 1u], xrs[c0 + 8u], xrs[c0 + 9u]) * site_scale
        let cs1 = float4(xrs[c0 + 16u], xrs[c0 + 17u], xrs[c0 + 24u], xrs[c0 + 25u]) * site_scale
        mma_scale_cols(f00, cs0)
        mma_scale_cols(f10, cs0)
        mma_scale_cols(f01, cs1)
        mma_scale_cols(f11, cs1)
        static_if (MOE) {   // a lane's accumulator elements straight to y, each under the column and row guards: no stage, no barrier
            for [unroll] (e in range(8)) {
                let wrow = m0 + wm * 32u + mma_acc_row(lane, e)   // the element's weight row and token row in the warp's first quarter
                let trow = t0 + wn * 32u + mma_acc_col(lane, e)
                if (wrow < pa.d && trow < tend) {
                    y[trow * pa.d + wrow] = mma_acc_get(f00, e)
                }
                if (wrow < pa.d && trow + 16u < tend) {
                    y[(trow + 16u) * pa.d + wrow] = mma_acc_get(f01, e)
                }
                if (wrow + 16u < pa.d && trow < tend) {
                    y[trow * pa.d + wrow + 16u] = mma_acc_get(f10, e)
                }
                if (wrow + 16u < pa.d && trow + 16u < tend) {
                    y[(trow + 16u) * pa.d + wrow + 16u] = mma_acc_get(f11, e)
                }
            }
        } else {
            let d = int(pa.d)
            let ybase = int((t0 + wn * 32u) * pa.d + m0 + wm * 32u)
            coopmatStore(f00, y, ybase, d, 1)
            coopmatStore(f01, y, ybase + 16 * d, d, 1)
            coopmatStore(f10, y, ybase + 16, d, 1)
            coopmatStore(f11, y, ybase + 16 * d + 16, d, 1)
        }
    }
}

//! the MXFP4 expert leaf on the FP4 tensor rung fed from the expert schedule (`MX`, `MOE`): gpt-oss's routed stacks over the
//! gathered rows' MXFP4 feed - raw e2m1 nibbles on both sides under the UE8M0 block scales, a 2880-wide row on the step's tail, a
//! 2880-wide plane's last column tile under the store's guard; the schedule's m column
[cuda_dispatch(name = "mx4_fp4_mmq_moe", grid = "wgs", params = "wgs : int64")]
class CuMx4Fp4MmqMoe : MmqFp4T {
    override MX = true
    override MOE = true

    [cuda_kernel(local_size_x = 512, name = "mx4_fp4_mmq_moe_cuda")]
    def run {
        mmq_body()
    }
}

//! ... its s column: the 32-token tile over a bucket's rows short of the m column
[cuda_dispatch(name = "mx4_fp4_mmq_moe_s", grid = "wgs", params = "wgs : int64")]
class CuMx4Fp4MmqMoeS : MmqFp4T {
    override MX = true
    override MOE = true
    override TN = 32u

    [cuda_kernel(local_size_x = 128, name = "mx4_fp4_mmq_moe_s_cuda")]
    def run {
        mmq_body()
    }
}

//! the NVFP4 leaf on the FP4 tensor rung: the window chain's GEMM for nv4 planes under DASLLAMA_CUDA_MMQ
[cuda_dispatch(name = "nv4_mmq", grid = "wgs", params = "wgs : int64")]
class CuNv4Mmq : MmqFp4T {
    override KSTEP = 256u

    [cuda_kernel(local_size_x = 512, name = "nv4_mmq_cuda")]
    def run {
        mmq_body()
    }
}

//! the NVFP4 expert leaf on the FP4 tensor rung fed from the expert schedule (`MOE`): a routed layer's nv4 stacks over the gathered
//! rows' FP4 feed - the nv4 weight stage on the superblock lattice, each expert plane's factor off its own scale rows, the store's
//! column and row guards; the schedule's m column
[cuda_dispatch(name = "nv4_fp4_mmq_moe", grid = "wgs", params = "wgs : int64")]
class CuNv4Fp4MmqMoe : MmqFp4T {
    override MOE = true
    override KSTEP = 256u

    [cuda_kernel(local_size_x = 512, name = "nv4_fp4_mmq_moe_cuda")]
    def run {
        mmq_body()
    }
}

//! ... its s column: the 32-token tile over a bucket's rows short of the m column
[cuda_dispatch(name = "nv4_fp4_mmq_moe_s", grid = "wgs", params = "wgs : int64")]
class CuNv4Fp4MmqMoeS : MmqFp4T {
    override MOE = true
    override TN = 32u
    override KSTEP = 256u

    [cuda_kernel(local_size_x = 128, name = "nv4_fp4_mmq_moe_s_cuda")]
    def run {
        mmq_body()
    }
}

let FP4_ROW_SCALE_DIV = 2688.0   //! 6 x 448: the e2m1 range times the UE4M3 range - the FP4 feed's row scale divides by it

let FP4_NIBBLES_PER_BYTE = 2l   //! the FP4 feeds' quant plane: two e2m1 nibbles a byte
let NV4_FEED_STRIP = 16l        //! the NVFP4 feed's code plane: one UE4M3 code byte a 16-element strip
let MX4_FEED_WORD_ELEMS = 64l   //! the MXFP4 feed's code plane: one 32-bit word a k64 chunk (its two 32-blocks' UE8M0 codes)

//! the strip pass's geometry as a kernel body reads it: a lane's chunk is four elements, so an NVFP4 strip is `NV4_STRIP_CHUNKS`
//! chunks and `NV4_CODES_PER_WORD` strips' codes share a word, an MXFP4 32-block is `MX4_BLOCK_CHUNKS` chunks and
//! `MX4_CODES_PER_WORD` blocks' codes share a word; a code is `FP4_CODE_BITS` wide in it
let FP4_CHUNK_ELEMS_U = 4u
let NV4_STRIP_CHUNKS = uint(NV4_FEED_STRIP) / FP4_CHUNK_ELEMS_U
let NV4_CODES_PER_WORD = 4u   //! four UE4M3 code bytes a word
let MX4_BLOCK_CHUNKS = KQ_B32_ELEMS_U / FP4_CHUNK_ELEMS_U
let MX4_CODES_PER_WORD = uint(MX4_FEED_WORD_ELEMS) / KQ_B32_ELEMS_U
let FP4_CODE_BITS = 8u

def fp4_amax4(v : float4) : float => max(max(abs(v.x), abs(v.y)), max(abs(v.z), abs(v.w)))

let FP4_CODE_MAX = 126u   //! the largest UE4M3 code a strip scale takes (448; the code past it is the format's NaN)

//! the UE4M3 code of a strip whose largest magnitude is `m`: the nearest to m / 6, stepped up once where that code's scale leaves `m` past e2m1's 6
def fp4_strip_code(m : float) : uint {
    let code = cvt_ue4m3(m / 6.0)
    return ue4m3_half_f32(code) * 12.0 < m && code < FP4_CODE_MAX ? code + 1u : code
}

//! the UE8M0 code of a 32-block of largest magnitude `m` by the MXFP4 rule (the nearest power of two to `m` over e2m1's top exponent, 2); 0 for an empty block
def mx4_block_code(m : float) : uint => m > 0.0 ? uint(clamp(int(round(log2(m))) - 2 + 127, 0, 254)) : 0u

//! the inverse of a UE8M0 code's scale: 2^(127 - code), exact
def mx4_code_inv(code : uint) : float => e8m0_half_f32(255u - code)

//! the strip pass over chunk `c` (a lane's `FP4_CHUNK_ELEMS_U` elements): `w` the nibble word in the (k, k + 8) pairing, valid where
//! c % 4 < 2; `cw` the code word, valid where c % 16 == 0; every subgroup lane calls it, a lane past the row with zeros. A code is a
//! UE8M0 a 32-block under `mx` (MXFP4), `MX4_CODES_PER_WORD` a k64 word; else (NVFP4) a UE4M3 a strip, `NV4_CODES_PER_WORD` a word,
//! the elements over the row scale; the max folds over the strip's chunks (the block's under `mx`) by lane xor
def fp4_strip_chunk(v : float4; c : uint; var w, cw : uint&; mx : bool) {
    var m = fp4_amax4(v)
    m = max(m, gk_subgroup_xor(m, 1u))
    m = max(m, gk_subgroup_xor(m, 2u))
    if (mx) {
        m = max(m, gk_subgroup_xor(m, NV4_STRIP_CHUNKS))
    }
    let code = mx ? mx4_block_code(m) : fp4_strip_code(m)
    let sval = mx ? 0.0 : ue4m3_half_f32(code) * 2.0
    let inv = mx ? mx4_code_inv(code) : (sval > 0.0 ? 1.0 / sval : 0.0)
    let p = float4(gk_subgroup_xor(v.x, 2u), gk_subgroup_xor(v.y, 2u), gk_subgroup_xor(v.z, 2u), gk_subgroup_xor(v.w, 2u))
    w = cvt_e2m1x2(v.x * inv, p.x * inv) | (cvt_e2m1x2(v.y * inv, p.y * inv) << 8u) | (cvt_e2m1x2(v.z * inv, p.z * inv) << 16u) | (cvt_e2m1x2(v.w * inv, p.w * inv) << 24u)
    let slot = mx ? (c / MX4_BLOCK_CHUNKS) % MX4_CODES_PER_WORD : (c / NV4_STRIP_CHUNKS) % NV4_CODES_PER_WORD
    cw = code << (slot * FP4_CODE_BITS)
    if (!mx) {
        cw |= gk_subgroup_xor_u(cw, NV4_STRIP_CHUNKS)
    }
    cw |= gk_subgroup_xor_u(cw, MX4_BLOCK_CHUNKS)
}

struct Fp4RowsArgs {
    k : uint        //! the row width, a multiple of 64
    inbase : uint   //! the source rows' element base
    act : uint      //! the activation code (the act form)
    ubase : uint    //! the act form's up side: its element base, and with `ustride` the rows of `ulen` elements sit `ustride` apart
    ustride : uint
    ulen : uint
    gboff : uint    //! the biased act form: this layer's row base in the gate-bias plane and the up-bias plane ([ne x k] rows a layer each)
}

//! The FP4 activation feed a workgroup a row (256 lanes), a lane four consecutive elements a round: the row's largest magnitude
//! over 6 x 448 as its f32 scale, then the strip pass (`fp4_strip_chunk`) into the nibble words, the code words and the row scale the
//! FP4 tensor rung reads; the source element is the stamp's (a float plane, or the gate / up pair through the activation),
//! read as float4 when the planes sit on the four lattice and the up rows are contiguous, and read twice
[ |> template_struct_instance]
class template Fp4FeedT : GkWgReduce {
    @template_constant ACT : bool = false    //!< the act form: element e is act(gate[e]) x up[e] (`gk_up_at` for the up side's layout)
    @template_constant BIAS : bool = false   //!< ... the biased act form (gpt-oss's stacks): the row's expert (`rex`) names the gate and up bias rows added before the activation
    @template_constant MX : bool = false     //!< the MXFP4 feed: a UE8M0 code a 32-block (two a k64 word), no row scale (1.0 stored)
    @ssbo @binding = 0 @readonly src : array<float>                      //! the rows (the act form's gate)
    @ssbo @binding = 1 @readonly @template_gate = ACT up : array<float>
    @ssbo @binding = 0 @readonly @role = "alias" src4 : array<float4>
    @ssbo @binding = 1 @readonly @role = "alias" @template_gate = ACT up4 : array<float4>
    @ssbo @binding = 2 outq : array<uint>      //! [row][k / 8] nibble words
    @ssbo @binding = 3 outsw : array<uint>     //! [row][k / 64] code words
    @ssbo @binding = 4 outrs : array<float>    //! [row] scales
    @ssbo @binding = 5 @readonly @role = "weight" @template_gate = BIAS gb : array<float>   //! the gate-bias plane
    @ssbo @binding = 6 @readonly @role = "weight" @template_gate = BIAS ub : array<float>   //! the up-bias plane
    @ssbo @binding = 7 @readonly @template_gate = BIAS rex : array<uint>                   //! row -> its expert
    @kargs pa : Fp4RowsArgs

    //! element `e`'s column in its row (the biased form's bias column)
    def bias_col(e : uint) : uint => e - pa.inbase - gl_WorkGroupID.x * pa.k

    def gate_up_at(e, ue : uint) : float2 {
        static_if (BIAS) {
            let ex = rex[gl_WorkGroupID.x]
            let c = bias_col(e)
            return float2(src[e] + gb[pa.gboff + ex * pa.k + c], up[ue] + ub[pa.gboff + ex * pa.k + c])
        } else {
            static_if (ACT) {
                return float2(src[e], up[ue])
            } else {
                return float2(src[e], 0.0)
            }
        }
    }

    def load1(e : uint) : float {
        static_if (ACT) {
            let p = gate_up_at(e, gk_up_at(e, pa.ubase, pa.ustride, pa.ulen))
            return gk_act_mul(p.x, p.y, pa.act)
        } else {
            return src[e]
        }
    }

    //! elements e .. e + 3 off the float4 bindings, `e` a four-multiple off a four-aligned row base
    def load4_lanes(e : uint) : float4 {
        let g = src4[e / 4u]
        static_if (ACT) {
            let u = up4[(pa.ubase + e) / 4u]
            static_if (BIAS) {
                let ex = rex[gl_WorkGroupID.x]
                let c = bias_col(e)
                let gbo = pa.gboff + ex * pa.k + c
                let ubo = pa.gboff + ex * pa.k + c
                return float4(gk_act_mul(g.x + gb[gbo], u.x + ub[ubo], pa.act), gk_act_mul(g.y + gb[gbo + 1u], u.y + ub[ubo + 1u], pa.act),
                    gk_act_mul(g.z + gb[gbo + 2u], u.z + ub[ubo + 2u], pa.act), gk_act_mul(g.w + gb[gbo + 3u], u.w + ub[ubo + 3u], pa.act))
            } else {
                return float4(gk_act_mul(g.x, u.x, pa.act), gk_act_mul(g.y, u.y, pa.act), gk_act_mul(g.z, u.z, pa.act), gk_act_mul(g.w, u.w, pa.act))
            }
        } else {
            return g
        }
    }

    //! elements e .. e + 3, `e` a four-multiple off the row base: the float4 lanes where both bases sit on the four lattice and the up side is unstrided, else four scalar reads
    def load4(e : uint) : float4 {
        if (pa.ustride == 0u && ((pa.inbase | pa.ubase) & 3u) == 0u) {
            let lanes = load4_lanes(e)
            return lanes
        }
        return float4(load1(e), load1(e + 1u), load1(e + 2u), load1(e + 3u))
    }

    //! chunk `cc` of row `tok` through the strip pass and its stores; `on` for a chunk inside the row
    def strip_put(tok, cc : uint; on : bool; v : float4) {
        var w = 0u
        var cw = 0u
        fp4_strip_chunk(v, cc, w, cw, MX)
        if (on && (cc & 3u) < 2u) {
            outq[tok * (pa.k / 8u) + (cc >> 2u) * 2u + (cc & 3u)] = w
        }
        if (on && (cc & 15u) == 0u) {
            outsw[tok * (pa.k / 64u) + (cc >> 4u)] = cw
        }
    }

    [spirv_inline, arch(at="../ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md#cuda-asymmetries")]
    def fp4_body {
        let tok = gl_WorkGroupID.x
        let base = pa.inbase + tok * pa.k
        let tid = gl_LocalInvocationID.x
        let nch = pa.k / 4u
        var amax = 0.0   // an `MX` feed's blocks carry the range; else the row's largest magnitude over the strip code's and e2m1's tops
        static_if (!MX) {
            var m = 0.0
            var c = tid
            while (c < nch) {
                m = max(m, fp4_amax4(load4(base + c * 4u)))
                c += 256u
            }
            wg_max_into(m, 0u, amax)
        }
        let rs = MX ? 1.0 : amax / FP4_ROW_SCALE_DIV
        let inv_rs = MX ? 1.0 : (rs > 0.0 ? 1.0 / rs : 0.0)
        if (tid == 0u) {
            outrs[tok] = rs
        }
        let nit = (nch + 255u) / 256u
        var i = 0u
        while (i < nit) {
            let cc = tid + i * 256u
            let on = cc < nch
            var v = float4(0.0)
            if (on) {
                v = load4(base + cc * 4u) * inv_rs
            }
            strip_put(tok, cc, on, v)
            i++
        }
    }
}

//! the FP4 feed of a float plane's rows
[cuda_dispatch(name = "fp4_rows", grid = "nrows", params = "nrows : int64")]
class CuFp4Rows : Fp4FeedT {
    [cuda_kernel(local_size_x = 256, name = "fp4_rows_cuda", precise = true)]
    def run {
        fp4_body()
    }
}

//! the FP4 feed of a gate / up pair through the activation: the down GEMM's hidden feed
[cuda_dispatch(name = "fp4_actrows", grid = "nrows", params = "nrows : int64")]
class CuFp4ActRows : Fp4FeedT {
    override ACT = true

    [cuda_kernel(local_size_x = 256, name = "fp4_actrows_cuda", precise = true)]
    def run {
        fp4_body()
    }
}

//! the MXFP4 feed of a float plane's rows: the routed block's gathered rows for the mx4 expert leaf
[cuda_dispatch(name = "mx4_rows", grid = "nrows", params = "nrows : int64")]
class CuMx4Rows : Fp4FeedT {
    override MX = true

    [cuda_kernel(local_size_x = 256, name = "mx4_rows_cuda", precise = true)]
    def run {
        fp4_body()
    }
}

//! the MXFP4 feed of a gate / up pair through the activation: the routed block's hidden rows for the mx4 down leaf
[cuda_dispatch(name = "mx4_actrows", grid = "nrows", params = "nrows : int64")]
class CuMx4ActRows : Fp4FeedT {
    override MX = true
    override ACT = true

    [cuda_kernel(local_size_x = 256, name = "mx4_actrows_cuda", precise = true)]
    def run {
        fp4_body()
    }
}

//! ... the biased twin (gpt-oss's stacks): each row's expert's gate and up bias rows added before the activation
[cuda_dispatch(name = "mx4_actrows_b", grid = "nrows", params = "nrows : int64")]
class CuMx4ActRowsB : Fp4FeedT {
    override MX = true
    override ACT = true
    override BIAS = true

    [cuda_kernel(local_size_x = 256, name = "mx4_actrows_b_cuda", precise = true)]
    def run {
        fp4_body()
    }
}

//! the residual step on `GkAddRmsRows` with the FP4 feed of its normed row in one dispatch, a workgroup a row: the x feed
//! of the FP4 tensor rung's q / k / v and gate / up sites
[ |> template_struct_instance]
class template ArRqFp4T : ArBase {
    override NORM_SWITCH = true
    @ssbo @binding = 3 outq4 : array<uint>      //! [row][dim / 8] nibble words (the Q8_0 form's `outq` sits off this stamp's gate)
    @ssbo @binding = 10 outsw : array<uint>     //! [row][dim / 64] code words - past every combine family's own bindings
    @ssbo @binding = 11 outrs : array<float>    //! [row] scales

    [spirv_inline]
    def ar_fp4_body {
        let tok = gl_WorkGroupID.x
        var ss = 0.0
        accum_row_into(tok * pa.dim, ss)
        var inv = 0.0
        row_inv_into(ss, inv)
        let tid = gl_LocalInvocationID.x
        var m = 0.0
        var e = tid
        while (e < pa.dim) {
            m = max(m, abs(normed_at(e, 0.0, inv)))
            e += 256u
        }
        var amax = 0.0
        wg_max_into(m, 0u, amax)
        let rs = amax / FP4_ROW_SCALE_DIV
        let inv_rs = rs > 0.0 ? 1.0 / rs : 0.0
        if (tid == 0u) {
            outrs[tok] = rs
        }
        let nch = pa.dim / 4u
        let nit = (nch + 255u) / 256u
        var i = 0u
        while (i < nit) {
            let cc = tid + i * 256u
            let on = cc < nch
            var v = float4(0.0)
            if (on) {
                let e0 = cc * 4u
                v = float4(normed_at(e0, 0.0, inv), normed_at(e0 + 1u, 0.0, inv), normed_at(e0 + 2u, 0.0, inv), normed_at(e0 + 3u, 0.0, inv)) * inv_rs
            }
            var w = 0u
            var cw = 0u
            fp4_strip_chunk(v, cc, w, cw, false)
            if (on && (cc & 3u) < 2u) {
                outq4[tok * (pa.dim / 8u) + (cc >> 2u) * 2u + (cc & 3u)] = w
            }
            if (on && (cc & 15u) == 0u) {
                outsw[tok * (pa.dim / 64u) + (cc >> 4u)] = cw
            }
            i++
        }
    }
}

//! the residual step with the FP4 feed, the window's rows
[cuda_dispatch(name = "cls_ar_fp4_b", grid = "nrows", params = "nrows : int64")]
class CuClsArAddRmsFp4B : ArRqFp4T {
    [cuda_kernel(local_size_x = 256, name = "cls_ar_fp4_b_cuda", precise = true)]
    def run {
        ar_fp4_body()
    }
}

//! the Q4_K leaf: the same tile over nibble codes decoded in the weight stage, with the min term's rank-sixteen correction
[cuda_dispatch(name = "k4_mmq", grid = "wgs", params = "wgs : int64")]
class CuK4Mmq : MmqT {
    typedef FMT = KqTag_q4032
    override KQ = true
    override WORDS = true
    override MIN = true
    override K4 = true

    [cuda_kernel(local_size_x = 512, name = "k4_mmq_cuda")]
    def run {
        mmq_body()
    }
}

//! the IQ4_XS leaf: the nibbles through the codebook to signed codes in the weight stage, a scale a block, no min term
[cuda_dispatch(name = "iq4xs_mmq", grid = "wgs", params = "wgs : int64")]
class CuIq4xsMmq : MmqT {
    typedef FMT = KqTag_q4032
    override KQ = true
    override WORDS = true
    override LUT = true

    [cuda_kernel(local_size_x = 512, name = "iq4xs_mmq_cuda")]
    def run {
        mmq_body()
    }
}

//! the superblock Q4_0 leaf (a Q4_0 plane on the 256 lattice): the nibbles less eight as signed codes, a d a block off the d-pair row
[cuda_dispatch(name = "q40_mmq", grid = "wgs", params = "wgs : int64")]
class CuQ40Mmq : MmqT {
    typedef FMT = KqTag_q4032
    override KQ = true
    override WORDS = true
    override QSC = true

    [cuda_kernel(local_size_x = 512, name = "q40_mmq_cuda")]
    def run {
        mmq_body()
    }
}

//! the superblock IQ4_NL leaf (an IQ4_NL plane on the 256 lattice): the nibbles through the codebook, a d a block off the d-pair row
[cuda_dispatch(name = "iq4nl_mmq", grid = "wgs", params = "wgs : int64")]
class CuIq4nlMmq : MmqT {
    typedef FMT = KqTag_q4032
    override KQ = true
    override WORDS = true
    override QSC = true
    override LUT = true

    [cuda_kernel(local_size_x = 512, name = "iq4nl_mmq_cuda")]
    def run {
        mmq_body()
    }
}

//! the Q5_1 leaf: five words a block, the nibbles with their fifth bits, d and m - the m through the rank-sixteen correction
[cuda_dispatch(name = "q51_mmq", grid = "wgs", params = "wgs : int64")]
class CuQ51Mmq : MmqT {
    typedef FMT = KqTag_q51
    override B32 = true
    override WORDS = true
    override MIN = true

    [cuda_kernel(local_size_x = 512, name = "q51_mmq_cuda")]
    def run {
        mmq_body()
    }
}

//! the Q4_0 leaf: four words a block, the nibbles less eight as signed codes, a d a block
[cuda_dispatch(name = "q4032_mmq", grid = "wgs", params = "wgs : int64")]
class CuQ4032Mmq : MmqT {
    typedef FMT = KqTag_q4032
    override B32 = true
    override WORDS = true

    [cuda_kernel(local_size_x = 512, name = "q4032_mmq_cuda")]
    def run {
        mmq_body()
    }
}

//! the Q5_0 leaf: five words a block, the five-bit codes less sixteen as signed codes, a d a block
[cuda_dispatch(name = "q5032_mmq", grid = "wgs", params = "wgs : int64")]
class CuQ5032Mmq : MmqT {
    typedef FMT = KqTag_q5032
    override B32 = true
    override WORDS = true

    [cuda_kernel(local_size_x = 512, name = "q5032_mmq_cuda")]
    def run {
        mmq_body()
    }
}

//! the IQ4_NL leaf: four words a block, the nibbles through the codebook, a d a block
[cuda_dispatch(name = "iq4nl32_mmq", grid = "wgs", params = "wgs : int64")]
class CuIq4nl32Mmq : MmqT {
    typedef FMT = KqTag_iq4nl32
    override B32 = true
    override WORDS = true

    [cuda_kernel(local_size_x = 512, name = "iq4nl32_mmq_cuda")]
    def run {
        mmq_body()
    }
}

//! the IQ4_XS expert leaf fed from the expert schedule (`MOE`, `ROWMAP`): a routed layer's gate and up stacks over the window's Q8_0
//! rows where they stand, a bucket row through the row map
[cuda_dispatch(name = "iq4xs_mmq_moe", grid = "wgs", params = "wgs : int64")]
class CuIq4xsMmqMoe : MmqT {
    typedef FMT = KqTag_q4032
    override KQ = true
    override WORDS = true
    override LUT = true
    override MOE = true
    override ROWMAP = true

    [cuda_kernel(local_size_x = 512, name = "iq4xs_mmq_moe_cuda")]
    def run {
        mmq_body()
    }
}

//! the iq3s4 expert leaf (`IQODD`, `SCGRID`): IQ4_XS's tiling under the odd codebook and the iq3 row's sub-scale
[cuda_dispatch(name = "iq3s4_mmq_moe", grid = "wgs", params = "wgs : int64")]
class CuIq3s4MmqMoe : MmqT {
    typedef FMT = KqTag_q4032
    override KQ = true
    override WORDS = true
    override IQODD = true
    override SCGRID = true
    override MOE = true
    override ROWMAP = true

    [cuda_kernel(local_size_x = 512, name = "iq3s4_mmq_moe_cuda")]
    def run {
        mmq_body()
    }
}

//! the IQ3_XXS expert leaf (`GRID3X`, `SCGRID`): the grid words signed to int8 off a codebook staged a tile
[cuda_dispatch(name = "iq3xxs_mmq_moe", grid = "wgs", params = "wgs : int64")]
class CuIq3xxsMmqMoe : MmqT {
    typedef FMT = KqTag_q4032
    override KQ = true
    override WORDS = true
    override GRID = true
    override GRID3X = true
    override SCGRID = true
    override MOE = true
    override ROWMAP = true

    [cuda_kernel(local_size_x = 512, name = "iq3xxs_mmq_moe_cuda")]
    def run {
        mmq_body()
    }
}

//! the IQ2_S expert leaf (`GRID2S`, `S16`): two codebook words an index, a 32-block's halves under their own strip scales
[cuda_dispatch(name = "iq2s_mmq_moe", grid = "wgs", params = "wgs : int64")]
class CuIq2sMmqMoe : MmqT {
    typedef FMT = KqTag_q4032
    override KQ = true
    override WORDS = true
    override GRID = true
    override GRID_WORDS = 2048u
    override GRID2S = true
    override S16 = true
    override MOE = true
    override ROWMAP = true

    [cuda_kernel(local_size_x = 512, name = "iq2s_mmq_moe_cuda")]
    def run {
        mmq_body()
    }
}

//! the per-32 IQ4_NL expert leaf fed from the expert schedule (`MOE`): a routed layer's down stack over the hidden Q8_0 rows
[cuda_dispatch(name = "iq4nl32_mmq_moe", grid = "wgs", params = "wgs : int64")]
class CuIq4nl32MmqMoe : MmqT {
    typedef FMT = KqTag_iq4nl32
    override B32 = true
    override WORDS = true
    override MOE = true

    [cuda_kernel(local_size_x = 512, name = "iq4nl32_mmq_moe_cuda")]
    def run {
        mmq_body()
    }
}

//! the Q2_0 expert leaf fed from the expert schedule (`MOE`): a routed layer's down stack over the hidden Q8_0 rows
[cuda_dispatch(name = "q20_mmq_moe", grid = "wgs", params = "wgs : int64")]
class CuQ20MmqMoe : MmqT {
    typedef FMT = KqTag_q20
    override B32 = true
    override WORDS = true
    override MOE = true

    [cuda_kernel(local_size_x = 512, name = "q20_mmq_moe_cuda")]
    def run {
        mmq_body()
    }
}

struct WordsArgs {
    n : uint
}

//! a word copy on the compute queue, CUDA-only: the token step's inputs off its mapped host block into their device buffers and its
//! logits into the mapped answer, so the captured graph holds kernel nodes alone - a memcpy node crosses to the copy engine and
//! back, two fence hops of 50-120 us each on this driver; a thread moves four words where the run allows (a 16-byte store
//! across PCIe is one transaction where four 4-byte stores are four), the tail a word at a time
[cuda_dispatch(name = "words_copy", grid = "wgs", params = "wgs : int64")]
class CuWordsCopy {
    @ssbo @binding = 0 @readonly src : array<uint>
    @ssbo @binding = 1 dst : array<uint>
    @ssbo @binding = 0 @readonly src4 : array<uint4>
    @ssbo @binding = 1 dst4 : array<uint4>
    @kargs pa : WordsArgs

    [cuda_kernel(local_size_x = 256, name = "words_copy_cuda")]
    def run {
        let i = gl_GlobalInvocationID.x
        let n4 = pa.n >> 2u
        if (i < n4) {
            dst4[i] = src4[i]
        } elif (i < pa.n - (n4 << 2u) + n4) {
            let w = (n4 << 2u) + (i - n4)
            dst[w] = src[w]
        }
    }
}

//! the words-copy grid over `words`: a thread a word quad, the tail's words a thread each
def public words_copy_wgs(words : int64) : int64 => ((words >> 2l) + (words & 3l) + 255l) / 256l

//! `words` words of device (or mapped) `src` into device `dst` by the copy kernel on stream `s`: a graph node a memcpy over mapped
//! memory cannot be
def public cud_words(var s : void?; src, dst : uint64; words : int64) {
    var pc = WordsArgs(n = uint(words))
    enc_words_copy(s, fixed_array(src, dst), pc, words_copy_wgs(words))
}

struct MarkArgs {
    at : uint
    v : uint
}

//! one word stored by one thread: a chain's own mark in a mapped host block, which the host reads in place with no driver call
[cuda_dispatch(name = "mark_word", grid = "wgs", params = "wgs : int64")]
class CuMarkWord {
    @ssbo @binding = 0 dst : array<uint>
    @kargs pa : MarkArgs

    [cuda_kernel(local_size_x = 1, name = "mark_word_cuda")]
    def run {
        dst[pa.at] = pa.v
    }
}

//! word `at` of mapped `dst` set to `v` behind everything queued on stream `s`
def public cud_mark(var s : void?; dst : uint64; at : int; v : uint) {
    var pc = MarkArgs(at = uint(at), v = v)
    enc_mark_word(s, fixed_array(dst), pc, 1l)
}

struct WaitArgs {
    at : uint
    want : uint
    limit : uint
    err_at : uint
}

let private CUD_WAIT_PASSES = 2_000_000u   //! the passes a device wait takes before it gives up: seconds, far past any step of a live host

[cuda_dispatch(name = "wait_word", grid = "wgs", params = "wgs : int64")]
class CuWaitWord {
    @ssbo @binding = 0 @readonly flag : array<uint>
    @ssbo @binding = 1 err : array<uint>
    @kargs pa : WaitArgs

    [cuda_kernel(local_size_x = 1, name = "wait_word_cuda"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#cuda-host-wait")]
    def run {
        if (err[pa.err_at] == 0u) {
            var n = 0u
            while (volatile_load(flag[pa.at]) < pa.want && n < pa.limit) {
                n += 1u
            }
            if (n >= pa.limit) {
                err[pa.err_at] = pa.want
            }
        }
    }
}

//! the device waits word `at` of mapped `flag` to reach `want`, behind everything queued on stream `s`; a wait that gives up
//! sets word `err_at` of mapped `err`
def public cud_wait(var s : void?; flag, err : uint64; at : int; want : uint; err_at : int) {
    var pc = WaitArgs(at = uint(at), want = want, limit = CUD_WAIT_PASSES, err_at = uint(err_at))
    enc_wait_word(s, fixed_array(flag, err), pc, 1l)
}

struct WaitWordsArgs {
    at : uint
    want : uint
    limit : uint
    err_at : uint
    n : uint
}

//! `CuWaitWord` and a word copy in one dispatch of one block: thread 0 waits the host's word, then the block copies `n` words -
//! the host's answer follows its signal with no kernel between
[cuda_dispatch(name = "wait_words", grid = "wgs", params = "wgs : int64")]
class CuWaitWords {
    @ssbo @binding = 0 @readonly flag : array<uint>
    @ssbo @binding = 1 err : array<uint>
    @ssbo @binding = 2 @readonly src : array<uint>
    @ssbo @binding = 3 dst : array<uint>
    @ssbo @binding = 2 @readonly src4 : array<uint4>
    @ssbo @binding = 3 dst4 : array<uint4>
    @kargs pa : WaitWordsArgs

    [cuda_kernel(local_size_x = 1024, name = "wait_words_cuda")]
    def run {
        let tid = gl_LocalInvocationID.x
        if (tid == 0u && err[pa.err_at] == 0u) {
            var n = 0u
            while (volatile_load(flag[pa.at]) < pa.want && n < pa.limit) {
                n += 1u
            }
            if (n >= pa.limit) {
                err[pa.err_at] = pa.want
            }
        }
        barrier()
        let n4 = pa.n >> 2u
        var i = tid
        while (i < n4) {
            dst4[i] = src4[i]
            i += 1024u
        }
        var w = (n4 << 2u) + tid
        while (w < pa.n) {
            dst[w] = src[w]
            w += 1024u
        }
    }
}

//! the device waits word `at` of mapped `flag` to reach `want` and then copies `words` words of `src` into `dst`, behind
//! everything queued on stream `s` (`cud_wait`, then `cud_words`, as one kernel)
def public cud_wait_words(var s : void?; flag, err : uint64; at : int; want : uint; err_at : int; src, dst : uint64; words : int64) {
    var pc = WaitWordsArgs(at = uint(at), want = want, limit = CUD_WAIT_PASSES, err_at = uint(err_at), n = uint(words))
    enc_wait_words(s, fixed_array(flag, err, src, dst), pc, 1l)
}

struct WordsMarkArgs {
    na : uint
    nb : uint
    at : uint
    v : uint
}

//! two word runs copied and a mark stored behind them in one dispatch of one block: a cut's rows and picks into the host's
//! mapped blocks, then - past a barrier - the word the host waits
[cuda_dispatch(name = "words_mark", grid = "wgs", params = "wgs : int64")]
class CuWordsMark {
    @ssbo @binding = 0 @readonly a : array<uint>
    @ssbo @binding = 1 da : array<uint>
    @ssbo @binding = 0 @readonly a4 : array<uint4>
    @ssbo @binding = 1 da4 : array<uint4>
    @ssbo @binding = 2 @readonly b : array<uint>
    @ssbo @binding = 3 db : array<uint>
    @ssbo @binding = 4 mark : array<uint>
    @kargs pa : WordsMarkArgs

    [cuda_kernel(local_size_x = 1024, name = "words_mark_cuda")]
    def run {
        let tid = gl_LocalInvocationID.x
        let n4 = pa.na >> 2u
        var i = tid
        while (i < n4) {
            da4[i] = a4[i]
            i += 1024u
        }
        var w = (n4 << 2u) + tid
        while (w < pa.na) {
            da[w] = a[w]
            w += 1024u
        }
        var j = tid
        while (j < pa.nb) {
            db[j] = b[j]
            j += 1024u
        }
        barrier()
        if (tid == 0u) {
            mark[pa.at] = pa.v
        }
    }
}

//! `na` words of `a` into `da` and `nb` of `b` into `db`, then word `at` of mapped `mark` set to `v`, behind everything
//! queued on stream `s` (two `cud_words` and a `cud_mark` as one kernel)
def public cud_words_mark(var s : void?; a, da : uint64; na : int64; b, db : uint64; nb : int64; mark : uint64; at : int; v : uint) {
    var pc = WordsMarkArgs(na = uint(na), nb = uint(nb), at = uint(at), v = v)
    enc_words_mark(s, fixed_array(a, da, b, db, mark), pc, 1l)
}

let public XF_CLAIM_HOST = 2u     //! a bundle's answer word: the host asked before the device began it, and the device ran nothing of it
let public XF_CLAIM_DEVICE = 3u   //! ... or the device began it with no ask standing: it is the device's

struct XfClaimArgs {
    at : uint      //! the bundle's word pair in the mapped claim block: the host's ask, then the device's answer
    rows : uint    //! the bundle's chunk rows
    map1 : uint    //! each schedule plane's map word offset and its workgroup count
    wg1 : uint
    map3 : uint
    wg3 : uint
    map2 : uint
    wg2 : uint
    front : uint   //! the word of the claim block the host's lanes write their frontier in: the lowest region they have reached
    hi : uint      //! the bundle's end region
    guard : uint   //! the bundle is the host's where it ends within this many regions of the frontier
}

[cuda_dispatch(name = "xf_claim", grid = "wgs", params = "wgs : int64")]
class CuXfClaim {
    @ssbo @binding = 0 claim : array<uint>
    @ssbo @binding = 1 sched1 : array<uint>
    @ssbo @binding = 2 sched3 : array<uint>
    @ssbo @binding = 3 sched2 : array<uint>
    @ssbo @binding = 4 w : array<uint>
    @ssbo @binding = 5 @readonly bkt : array<uint>
    @workgroup asked : uint[1]
    @kargs pa : XfClaimArgs

    [cuda_kernel(local_size_x = 1024, name = "xf_claim_cuda"), arch(at="../ARCHITECTURE_GPU_CUDA_RING.md#cuda-bundle-claim")]
    def run {
        let tid = gl_LocalInvocationID.x
        if (tid == 0u) {
            var a = volatile_load(claim[pa.at])
            let fr = volatile_load(claim[pa.front])
            if (pa.hi + pa.guard > fr) {
                a = 1u
            }
            asked[0] = a
            claim[pa.at + 1u] = a != 0u ? XF_CLAIM_HOST : XF_CLAIM_DEVICE
        }
        barrier()
        if (asked[0] != 0u) {
            var i = tid
            while (i < pa.wg1) {
                sched1[pa.map1 + i] = SCHED_NONE
                i += 1024u
            }
            i = tid
            while (i < pa.wg3) {
                sched3[pa.map3 + i] = SCHED_NONE
                i += 1024u
            }
            i = tid
            while (i < pa.wg2) {
                sched2[pa.map2 + i] = SCHED_NONE
                i += 1024u
            }
            var r = tid
            while (r < pa.rows) {
                w[bkt[r]] = 0u
                r += 1024u
            }
        }
    }
}

//! a bundle's claim kernel behind everything queued on stream `s`: word pair `at` of mapped `claim`, the bundle's three
//! schedule planes with their map offsets and workgroup counts, the window's weights and the bundle's row map
def public cud_xf_claim(var s : void?; claim, s1, s3, s2, w, bkt : uint64; at : int64; rows, map_off, wg1, wg3, wg2, front, hi, guard : int64) {
    var pc = XfClaimArgs(at = uint(at), rows = uint(rows), map1 = uint(map_off), wg1 = uint(wg1), map3 = uint(map_off), wg3 = uint(wg3),
        map2 = uint(map_off), wg2 = uint(wg2), front = uint(front), hi = uint(hi), guard = uint(guard))
    enc_xf_claim(s, fixed_array(claim, s1, s3, s2, w, bkt), pc, 1l)
}

struct XfCombineArgs {
    n : uint      //! the row width
    k : uint      //! the slots a position
    list : uint   //! the position records' word offset in the row map plane: (first index word, rows) a workgroup
}

//! a bundle's combine in one launch: a workgroup a window position the bundle reaches, its chunk rows in chunk order added
//! onto the position's accumulated row under their weights. The row map plane holds the chunk rows' grid entries, then at
//! `list` a (first index word, rows) pair a workgroup, then the chunk-row indices the pairs name
[cuda_dispatch(name = "xf_combine", grid = "wgs", params = "wgs : int64")]
class CuXfCombine {
    @ssbo @binding = 0 acc_rows : array<float>
    @ssbo @binding = 1 @readonly slot_w : array<float>
    @ssbo @binding = 2 @readonly down_rows : array<float>
    @ssbo @binding = 3 @readonly bkt : array<uint>
    @kargs pa : XfCombineArgs

    [cuda_kernel(local_size_x = 256, name = "xf_combine_cuda")]
    def run {
        let rec = pa.list + gl_WorkGroupID.x * 2u
        let st = bkt[rec]
        let cnt = bkt[rec + 1u]
        let p = bkt[bkt[st]] / pa.k
        var i = gl_LocalInvocationID.x
        while (i < pa.n) {
            var acc = acc_rows[p * pa.n + i]
            var j = 0u
            while (j < cnt) {
                let b = bkt[st + j]
                acc += slot_w[bkt[b]] * down_rows[b * pa.n + i]
                j++
            }
            acc_rows[p * pa.n + i] = acc
            i += 256u
        }
    }
}

//! a bundle's one-launch combine behind everything queued on stream `s`: `wgs` positions' records at word `list` of `bkt`
def public cud_xf_combine(var s : void?; acc, w, ydn, bkt : uint64; n, k, list, wgs : int64) {
    var pc = XfCombineArgs(n = uint(n), k = uint(k), list = uint(list))
    enc_xf_combine(s, fixed_array(acc, w, ydn, bkt), pc, wgs)
}

let private CUD_UP_BYTES = 16_777_216l   //! the staged uploads' block: a routed layer's maps and schedules are about a megabyte

//! a swept window opens and closes the staged uploads (`cud_up`)
def public cud_up_on(on : bool) {
    g_cud.up.on = on
}

//! `bytes` (whole words) of host memory `src` onto device `dst` on the device stream: inside a swept window (`cud_up_on`)
//! staged into the home's mapped block and copied by the word-copy kernel, so `src` is free once the call returns, a stage past
//! the block's end draining the stream first; outside one, for a block too wide to stage and on the lane mint's dry walk, the plain copy
[arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#stream-sweep")]
def public cud_up(dst : uint64; src : void?; bytes : int64) {
    assert((bytes & 3l) == 0l, "cud_up: an upload of whole words")
    return if (bytes == 0l)
    if (!g_cud.up.on || bytes > CUD_UP_BYTES || g_cud.dry) {
        cuda_memcpy_htod(dst, src, uint64(bytes), g_cud.stream)
        return
    }
    if (g_cud.up.host == null) {
        let m = cuda_mem_alloc_host_mapped(uint64(CUD_UP_BYTES))
        if (m.host == null) {
            panic("dasLLAMA cuda tier: the staged uploads' mapped block ({CUD_UP_BYTES} bytes) did not allocate: {cuda_last_error()}")
        }
        g_cud.up.host = m.host
        g_cud.up.dev = m.dev
        g_cud.up.at = 0l
    }
    if (g_cud.up.at + bytes > CUD_UP_BYTES && !cud_sync()) {
        panic("dasLLAMA cuda tier: the device stream did not drain for a staged upload: {cuda_last_error()}")
    }
    unsafe {
        memcpy(reinterpret<void?>(reinterpret<uint8?>(g_cud.up.host) + g_cud.up.at), src, bytes)
    }
    cud_words(g_cud.stream, g_cud.up.dev + uint64(g_cud.up.at), dst, bytes / 4l)
    g_cud.up.at = (g_cud.up.at + bytes + 15l) / 16l * 16l   // a stage starts on the copy kernel's four-word load
}

var private g_cud_dev_failures = 0l   //! the `cud_dev_zeroed` calls the card had no room for, since the process began

//! the `cud_dev_zeroed` calls that came back 0
def public cud_dev_failures() : int64 => g_cud_dev_failures

//! `bytes` of device memory, zeroed on the compute stream; 0 where the card has no room (`cud_dev_failures` counts it)
[arch(at="../ARCHITECTURE_GPU.md#gpu-backends")]
def public cud_dev_zeroed(bytes : int64) : uint64 {
    let d = cuda_mem_alloc(uint64(bytes))
    if (d != 0ul) {
        cuda_memset_d8(d, 0u8, uint64(bytes), g_cud.stream)
    } else {
        g_cud_dev_failures++
    }
    return d
}

// ===== the short window's split-K knee race (ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-short-split) over this file's q8 s column and reduce: synthetic planes, no model =====

//! a width's synthetic planes on the device: a ring of hashed q8 weight copies (`d` x K), `KNEE_S_ROWS` f16 activation rows,
//! the output, the split's partial planes and the one-region schedule of each split count (the map zero: every block region 0)
struct private CudKneeSite {
    wq, ws : array<uint64>
    xf, y, part : uint64
    sched : uint64[4]
}

//! a race's ring of q8 planes of `blocks` blocks: one hashed plane uploaded, the rest its device copies - an address each defeats the cache
def private knee_q8_ring(blocks : int64; var wq, ws : array<uint64>) {
    let copies = int(max(2l, KNEE_DISCRETE_RING_BYTES / (blocks * Q8_BLOCK_BYTES) + 1l))
    var inscope quant_words <- [for (i in range64(blocks * (Q8_QPB / 4l))); knee_q8_word(uint(i), 0u)]
    var inscope scale_words <- [for (_i in range64((blocks * Q8_SPB + 3l) / 4l)); KNEE_Q8_SCALE_WORD]
    let qbytes = uint64(long_length(quant_words) * 4l)
    let sbytes = uint64(long_length(scale_words) * 4l)
    wq |> reserve(copies)
    ws |> reserve(copies)
    wq |> push(buf_upload(quant_words, g_cud.stream))
    ws |> push(buf_upload(scale_words, g_cud.stream))
    for (_c in range(1, copies)) {
        let q = cuda_mem_alloc(qbytes)
        let sc = cuda_mem_alloc(sbytes)
        if (q == 0ul || sc == 0ul) {
            panic("dasLLAMA cuda: a knee race's weight ring found no room on the device ({cuda_last_error()})")
        }
        cuda_memcpy_dtod(q, wq[0], qbytes, g_cud.stream)
        cuda_memcpy_dtod(sc, ws[0], sbytes, g_cud.stream)
        wq |> push(q)
        ws |> push(sc)
    }
}

def private knee_site(d, n : int64) : CudKneeSite {
    var inscope xf_words <- [for (i in range64((KNEE_S_ROWS + TILE_READ_SLACK) * n / 2l)); knee_xf_word(uint(i))]
    var st = CudKneeSite(xf = buf_upload(xf_words, g_cud.stream), y = cud_dev_zeroed(KNEE_S_ROWS * d * 4l), part = cud_dev_zeroed(8l * KNEE_S_ROWS * d * 4l))
    knee_q8_ring(d * n / Q8_BLOCK_ELEMS, st.wq, st.ws)
    let groups = (d + 127l) / 128l
    for (si, nsk in range(4), [1l, 2l, 4l, 8l]) {
        var inscope words : array<uint>
        words |> resize(4l + groups * nsk)
        var cur = 4l
        batch_sched_map(unsafe(addr(words[0])), cur, 0l, 0l, KNEE_S_ROWS, groups * nsk)
        st.sched[si] = buf_upload(words, g_cud.stream)
    }
    return <- st
}

def private knee_site_release(var st : CudKneeSite) {
    for (b in st.wq) {
        cuda_mem_free(b)
    }
    for (b in st.ws) {
        cuda_mem_free(b)
    }
    for (b in [st.xf, st.y, st.part]) {
        cuda_mem_free(b)
    }
    for (b in st.sched) {
        cuda_mem_free(b)
    }
    delete st
}

//! One width's times at `nsk` chunks: a step is one role on the one stream - a window's GEMM waits on the role before it, so its
//! latency is the cost - its weights the next copy of the ring; the whole arm the s column into the output, the split arm through
//! the partial-plane scratch and its reduce
def private knee_times(st : CudKneeSite; d, n, nsk : int64) : tuple<b : double; t : double> {
    let groups = (d + 127l) / 128l
    let nring = length(st.wq)
    let ck = split_k_share(n, nsk, SplitKnee(align = 256l, exact = false))
    var cur = 0   // the ring cursor, carried across the runs: each run reads the copies after the last run's
    return knee_arms_us($ {
        for (_i in range(KNEE_STEPS)) {
            var pc = BatchArgs(n = uint(n), d = uint(d), map_off = 4u, ksplit = 0u)
            cud_cm2_enc(int(KqFmt.q8), CUD_CM2_TC_S, g_cud.stream, fixed_array(st.wq[cur % nring], st.ws[cur % nring], st.sched[0], st.xf, st.y), pc, groups)
            cur++
        }
        panic("dasLLAMA cuda: the knee race's whole arm did not land ({cuda_last_error()})") if (!cud_sync())
    }) $ {
        for (_i in range(KNEE_STEPS)) {
            var pc = BatchArgs(n = uint(n), d = uint(d), map_off = 4u, ksplit = uint(ck))
            cud_cm2_enc(int(KqFmt.q8), CUD_CM2_TC_S, g_cud.stream, fixed_array(st.wq[cur % nring], st.ws[cur % nring], st.sched[knee_way_index(nsk) + 1], st.xf, st.part), pc, groups * nsk)
            var pr = SkRedArgs(nelem = uint(KNEE_S_ROWS * d), k = uint(nsk), ybase = 0u)
            enc_splitk_reduce_cls(g_cud.stream, fixed_array(st.part, st.y), pr, splitk_reduce_wgs(KNEE_S_ROWS * d))
            cur++
        }
        panic("dasLLAMA cuda: the knee race's split arm did not land ({cuda_last_error()})") if (!cud_sync())
    }
}

//! The box's short-window knee on the CUDA s column (`cud_split_k_tgs`): the q8 rung table (`knee_q8_race`) at 31 rows, one role
//! a rung - the one stream co-runs none - priced as the other homes price theirs; the knob stands where the device serves no s
//! column. Leaves the knob set.
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-short-split")]
def cud_split_knee_race : int64 {
    if (!ensure_q8_batch_cm2s_cls() || !ensure_splitk_reduce_cls()) {
        to_log(LOG_INFO, "dasLLAMA cuda: short-window knee race skipped - no q8 s column on this device\n")
        return cud_split_k_tgs()
    }
    var site : array<CudKneeSite>   // the width the rungs time now
    let tgs = knee_q8_race("cuda knee", $(d : int64) => (d + 127l) / 128l, $(d : int64) {
        site |> emplace(knee_site(d, KNEE_Q8_K))
    }, $ {
        knee_site_release(site[0])
        site |> clear()
    }) $(d, nsk : int64) : tuple<b : double; t : double> {
        return knee_times(site[0], d, KNEE_Q8_K, nsk)
    }
    set_cud_split_k_tgs(tgs)
    return tgs
}

//! a width's synthetic planes for the MMQ split race: a ring of hashed q8 weight copies (`d` x K), `KNEE_MMQ_ROWS` Q8_0
//! activation rows with their block scales, the output, and the split's partial planes
struct private CudMmqKneeSite {
    wq, ws : array<uint64>
    xq, xs, y, part : uint64
}

def private mmq_knee_site(d, n : int64) : CudMmqKneeSite {
    var inscope xq_words <- [for (i in range64(KNEE_MMQ_ROWS * n / 4l)); knee_q8_word(uint(i), 0x5Du)]
    var inscope xs_rows <- [for (_i in range64(KNEE_MMQ_ROWS * n / Q8_BLOCK_ELEMS)); 0.125]
    var st = CudMmqKneeSite(xq = buf_upload(xq_words, g_cud.stream), xs = buf_upload(xs_rows, g_cud.stream),
        y = cud_dev_zeroed(KNEE_MMQ_ROWS * d * 4l), part = cud_dev_zeroed(8l * KNEE_MMQ_ROWS * d * 4l))
    knee_q8_ring(d * n / Q8_BLOCK_ELEMS, st.wq, st.ws)
    return <- st
}

def private mmq_knee_site_release(var st : CudMmqKneeSite) {
    for (b in st.wq) {
        cuda_mem_free(b)
    }
    for (b in st.ws) {
        cuda_mem_free(b)
    }
    for (b in [st.xq, st.xs, st.y, st.part]) {
        cuda_mem_free(b)
    }
    delete st
}

def private mmq_knee_times(st : CudMmqKneeSite; d, n, nsk : int64) : tuple<b : double; t : double> {
    let tiles = mmq_wgs(d, KNEE_MMQ_ROWS)
    let nring = length(st.wq)
    var cur = 0   // the ring cursor, carried across the runs
    return knee_arms_us($ {
        for (_i in range(KNEE_STEPS)) {
            var pc = MmqArgs(n = uint(n), d = uint(d), rows = uint(KNEE_MMQ_ROWS))
            enc_q8_mmq(g_cud.stream, fixed_array(st.wq[cur % nring], st.ws[cur % nring], st.xq, st.xs, st.y), pc, tiles)
            cur++
        }
        panic("dasLLAMA cuda: the MMQ split race's whole arm did not land ({cuda_last_error()})") if (!cud_sync())
    }) $ {
        for (_i in range(KNEE_STEPS)) {
            var pc = MmqArgs(n = uint(n), d = uint(d), rows = uint(KNEE_MMQ_ROWS), ksplit = uint(n / nsk))
            enc_q8_mmq_sk(g_cud.stream, fixed_array(st.wq[cur % nring], st.ws[cur % nring], st.xq, st.xs, st.part), pc, tiles * nsk)
            var pr = SkRedArgs(nelem = uint(KNEE_MMQ_ROWS * d), k = uint(nsk), ybase = 0u)
            enc_splitk_reduce_cls(g_cud.stream, fixed_array(st.part, st.y), pr, splitk_reduce_wgs(KNEE_MMQ_ROWS * d))
            cur++
        }
        panic("dasLLAMA cuda: the MMQ split race's split arm did not land ({cuda_last_error()})") if (!cud_sync())
    }
}

//! The box's split grid for the Q8_0 MMQ leaf (`cud_mmq_split_tgs`), left set; the knob stands where the device serves no leaf.
[arch(at="../ARCHITECTURE_GPU_CUDA_ATTN_WAVE.md#cuda-mmq-split")]
def cud_mmq_split_race : int64 {
    if (!ensure_q8_mmq() || !ensure_q8_mmq_sk() || !ensure_splitk_reduce_cls()) {
        to_log(LOG_INFO, "dasLLAMA cuda: the MMQ split race skipped - no q8 MMQ leaf on this device\n")
        return cud_mmq_split_tgs()
    }
    var site : array<CudMmqKneeSite>   // the width the rungs time now
    let tgs = knee_q8_race("cuda mmq split", $(d : int64) => mmq_wgs(d, KNEE_MMQ_ROWS), $(d : int64) {
        site |> emplace(mmq_knee_site(d, KNEE_Q8_K))
    }, $ {
        mmq_knee_site_release(site[0])
        site |> clear()
    }) $(d, nsk : int64) : tuple<b : double; t : double> {
        return mmq_knee_times(site[0], d, KNEE_Q8_K, nsk)
    }
    set_cud_mmq_split_tgs(tgs)
    return tgs
}

let private WAVE_HEADS = 32l
let private WAVE_KV_HEADS = 8l
let private WAVE_HS = 64l
let private WAVE_KEYS = 4096l
let private WAVE_ROUNDS = 5
let private WAVE_WARMUPS = 2
let private WAVE_LAUNCHES = 8
let private WAVE_LEVEL = 1.02lf
let private WAVE_SPLITS = fixed_array(2l, 3l, 4l, 6l, 9l, 12l, 16l)

[arch(at="../ARCHITECTURE_GPU_CUDA_ATTN_WAVE.md#cuda-attn-wave")]
def private cud_attn_wave_of(codec_blocks : bool; tag : string) : int64 {
    let kvd = WAVE_KV_HEADS * WAVE_HS
    let qd = int(WAVE_HEADS * WAVE_HS)
    let kv_mul = WAVE_HEADS / WAVE_KV_HEADS
    let row_wgs = da_attn_row_wgs(WAVE_HEADS, kv_mul, 1l)
    let kv = codec_blocks ? KVDtype.q8_0 : KVDtype.f16
    let mir_floats = int((WAVE_KEYS * kv_row_bytes(kv, kvd) + 1024l) / 4l)
    var s = g_cud.stream
    var toks : array<TokMeta>
    toks |> resize(1)
    toks[0].pos = uint(WAVE_KEYS - 1l)
    toks[0].cnt = uint(WAVE_KEYS)
    let cntoff = int(WAVE_HEADS * DA_NSPLIT_MAX * (WAVE_HS + 2l))
    let q = buf_fill(qd, 0.0, s)
    let kmir = buf_fill(mir_floats, 0.0, s)
    let vmir = buf_fill(mir_floats, 0.0, s)
    let tok = buf_upload(toks, s)
    let part = buf_fill(cntoff + 64, 0.0, s)
    let ys = fixed_array(buf_fill(qd, 0.0, s), buf_fill(qd, 0.0, s))
    var best : double[7]
    for (b in best) {
        b = 1.0e30lf
    }
    for (r in range(WAVE_WARMUPS + WAVE_ROUNDS)) {
        for (nsplit, slot in WAVE_SPLITS, count()) {
            let rowwg = da_attn_row_wgs(WAVE_HEADS, kv_mul, nsplit)
            var pa = DaAttnArgs(kvd = uint(kvd), hs = uint(WAVE_HS), kv_mul = uint(kv_mul), kbase = 0u, vbase = 0u, scale = 0.125,
                qstride = uint(WAVE_HS), gated = 0u, window = 0u, cap = 0.0, nsplit = uint(nsplit), rqk = DA_RQ_NONE, sinkoff = 0u,
                rowwg = uint(rowwg), qrow = uint(qd), cntoff = uint(cntoff), ring = 0u)
            let ms = cud_time_ms() {
                for (i in range(WAVE_LAUNCHES)) {
                    let bufs = fixed_array(q, kmir, vmir, ys[i & 1], tok, part, part, part)
                    if (codec_blocks) {
                        enc_da_attn_q8_cls(s, bufs, pa, rowwg)
                    } else {
                        enc_da_attn_f16_cls(s, bufs, pa, rowwg)
                    }
                }
            }
            if (r >= WAVE_WARMUPS) {
                best[slot] = min(best[slot], double(ms) * 1000.0lf / double(WAVE_LAUNCHES))
            }
        }
    }
    var fastest = 1.0e30lf
    for (b in best) {
        fastest = min(fastest, b)
    }
    var pick = 0l
    for (nsplit, b in WAVE_SPLITS, best) {
        to_log(LOG_INFO, "dasLLAMA cuda: {tag} at {nsplit} pieces ({nsplit * row_wgs} workgroups) {b:.2f} us a launch, timing-only\n")
        if (pick == 0l && b <= fastest * WAVE_LEVEL) {
            pick = nsplit
        }
    }
    cuda_mem_free(fixed_array(q, kmir, vmir, tok, part, ys[0], ys[1]))
    delete toks
    return pick * row_wgs
}

//! The box's decode attention waves (`cud_attn_wave`, `cud_attn_wave_blk`); the knobs stand where a stamp does not arm. Leaves the knobs set.
[arch(at="../ARCHITECTURE_GPU_CUDA_ATTN_WAVE.md#cuda-attn-wave")]
def cud_attn_wave_race {
    if (!ensure_da_attn_f16_cls() || !ensure_da_attn_q8_cls()) {
        to_log(LOG_INFO, "dasLLAMA cuda: decode attention wave race skipped - a row stamp did not arm on this device\n")
        return
    }
    set_cud_attn_wave(cud_attn_wave_of(false, "attention wave, f16 mirror"))
    set_cud_attn_wave_blk(cud_attn_wave_of(true, "attention wave, q8_0 mirror"))
}

let private MASKED_HEADS = 16l
let private MASKED_KV_HEADS = 2l
let private MASKED_ROWS = 96l
let private MASKED_KEYS = 4096l
let private MASKED_ROUNDS = 5
let private MASKED_WARMUPS = 2
let private MASKED_LAUNCHES = 4

//! The masked wide tile's form over an nvfp4 mirror on this card (`cud_fa_masked_fp4`), left set; the knob stands where a stamp does not arm.
[arch(at="../ARCHITECTURE_GPU_SHARED_KV_NVFP4.md#kv-nvfp4-kernels")]
def cud_fa_masked_race {
    if (!ensure_fa_mma_h256_g_f16_qsa_cls() || !ensure_fa_mma_h256_g_f16_qsa_fp4_cls()) {
        to_log(LOG_INFO, "dasLLAMA cuda: masked tile form race skipped - a stamp did not arm on this device\n")
        return
    }
    let hs = 256l
    let qd = int(MASKED_HEADS * hs)
    let kvd = MASKED_KV_HEADS * hs
    let ctx = int(MASKED_KEYS + MASKED_ROWS)
    let ratio = 4
    let mw = (ctx / ratio + 31) / 32
    let shadow_floats = (ctx + 64) * int(kvd) / 2   // halves, counted in the floats that hold them
    var s = g_cud.stream
    let q = buf_fill(int(MASKED_ROWS) * 2 * qd, 0.0, s)
    let ksh = buf_fill(shadow_floats, 0.0, s)
    let vsh = buf_fill(shadow_floats, 0.0, s)
    let kmir = buf_fill(int(((MASKED_KEYS + MASKED_ROWS) * kv_row_bytes(KVDtype.nvfp4, kvd) + 1024l) / 4l), 0.0, s)
    let mask = buf_fill(int(MASKED_ROWS) * mw, 0.0, s)
    let ys = fixed_array(buf_fill(int(MASKED_ROWS) * qd / 2 + 64, 0.0, s), buf_fill(int(MASKED_ROWS) * qd / 2 + 64, 0.0, s))
    var pc = FaArgs(rows = uint(MASKED_ROWS), w0 = uint(MASKED_KEYS), qd = uint(qd), kvd = uint(kvd), kv_mul = uint(MASKED_HEADS / MASKED_KV_HEADS),
        kvbase = 0u, scale = 0.0625, qstride = uint(2 * qd), qhs = uint(2l * hs), row0 = 0u, qsa_ratio = uint(ratio), qsa_mw = uint(mw))
    let wgs = cud_fa_wide_wgs(pc, hs)
    var best = fixed_array(1.0e30lf, 1.0e30lf)   // the f16 stamp, the product stamp
    for (r in range(MASKED_WARMUPS + MASKED_ROUNDS)) {
        for (form in range(2)) {
            let ms = cud_time_ms() {
                for (i in range(MASKED_LAUNCHES)) {
                    if (form == 0) {
                        enc_fa_mma_h256_g_f16_qsa_cls(s, fixed_array(q, ksh, vsh, ys[i & 1], mask), pc, wgs)
                    } else {
                        enc_fa_mma_h256_g_f16_qsa_fp4_cls(s, fixed_array(q, kmir, vsh, ys[i & 1], mask), pc, wgs)
                    }
                }
            }
            if (r >= MASKED_WARMUPS) {
                best[form] = min(best[form], double(ms) * 1000.0lf / double(MASKED_LAUNCHES))
            }
        }
    }
    to_log(LOG_INFO, "dasLLAMA cuda: masked wide tile over an nvfp4 mirror - the f16 stamp {best[0]:.2f} us a launch, the product stamp {best[1]:.2f}, timing-only\n")
    set_cud_fa_masked_fp4(best[1] < best[0] ? CUD_FA_MASKED_PRODUCT : CUD_FA_MASKED_F16)
    cuda_mem_free(fixed_array(q, ksh, vsh, kmir, mask, ys[0], ys[1]))
}

//! the split-k reduce (`SplitKReduceT`): the partial planes a split GEMM leaves summed into its y
[cuda_dispatch(name = "splitk_reduce_cls", grid = "wgs", params = "wgs : int64")]
class CuSplitKReduce : SplitKReduceT {
    [cuda_kernel(local_size_x = 256, name = "splitk_reduce_cls_cuda")]
    def run {
        splitk_reduce_body()
    }
}

//! the window's f32 rows as the next GEMM's f16 feed (`GkClampRows` at the half range)
[cuda_dispatch(name = "tower_clamp_cvt_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerClampCvt : GkClampRows {
    override OUT16 = true

    [cuda_kernel(local_size_x = 256, name = "tower_clamp_cvt_cls_cuda")]
    def run {
        clamp_rows_body()
    }
}

//! the cm2 flash attention at head size 64 (`FaH64T` over the shared 64 x 64 workgroup fragments): the window's rows against
//! the f16 mirror, the o rows as f32, and as the wo GEMM's f16 feed
[cuda_dispatch(name = "fa_cm2_h64_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class CuFaCm2H64 : FaH64T {
    typedef OT = float

    [cuda_kernel(local_size_x = 128, name = "fa_cm2_h64_cls_cuda")]
    def run {
        fa_body()
    }
}

[cuda_dispatch(name = "fa_cm2_h64_f16_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class CuFaCm2H64F16 : FaH64T {
    typedef OT = float16
    override OUT16 = true

    [cuda_kernel(local_size_x = 128, name = "fa_cm2_h64_f16_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the sink stamps at head 64 (gpt-oss, `FaH64T` under `SINK`): the online softmax seeded with the head's sink logit, the o rows
//! as f32 and as f16
[cuda_dispatch(name = "fa_cm2_h64_sink_cls", kernel = "run", family = "fa_cm2_sink_cls", grid = "wgs", params = "wgs : int64")]
class CuFaCm2H64Sink : FaH64T {
    typedef OT = float
    override SINK = true

    [cuda_kernel(local_size_x = 128, name = "fa_cm2_h64_sink_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the head-64 sink stamp with the f16 O store (`FaH64T`)
[cuda_dispatch(name = "fa_cm2_h64_sink_f16_cls", kernel = "run", family = "fa_cm2_sink_cls", grid = "wgs", params = "wgs : int64")]
class CuFaCm2H64SinkF16 : FaH64T {
    typedef OT = float16
    override OUT16 = true
    override SINK = true

    [cuda_kernel(local_size_x = 128, name = "fa_cm2_h64_sink_f16_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the flash tile at head 96 (`FaH96T`): phi-3's heads, 32 keys a step
[cuda_dispatch(name = "fa_cm2_h96_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class CuFaCm2H96 : FaH96T {
    typedef OT = float

    [cuda_kernel(local_size_x = 128, name = "fa_cm2_h96_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the head-96 flash tile with the f16 O store: `FaH96T` over `FaT`
[cuda_dispatch(name = "fa_cm2_h96_f16_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class CuFaCm2H96F16 : FaH96T {
    typedef OT = float16
    override OUT16 = true

    [cuda_kernel(local_size_x = 128, name = "fa_cm2_h96_f16_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the flash tile at head 128 (`FaH128T`): the llama 3B class and up, 32 keys a step
[cuda_dispatch(name = "fa_cm2_h128_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class CuFaCm2H128 : FaH128T {
    typedef OT = float

    [cuda_kernel(local_size_x = 128, name = "fa_cm2_h128_cls_cuda")]
    def run {
        fa_body()
    }
}

[cuda_dispatch(name = "fa_cm2_h128_f16_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class CuFaCm2H128F16 : FaH128T {
    typedef OT = float16
    override OUT16 = true

    [cuda_kernel(local_size_x = 128, name = "fa_cm2_h128_f16_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the flash tile at head 256 (`FaH256T`): the deltanet hybrids' attention heads, 32 keys a step; the `G` stamps gate each head's
//! output by the sigmoid of its [q | gate] half
[cuda_dispatch(name = "fa_cm2_h256_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class CuFaCm2H256 : FaH256T {
    typedef OT = float

    [cuda_kernel(local_size_x = 128, name = "fa_cm2_h256_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the head-256 flash tile with the f16 O store (`FaH256T`)
[cuda_dispatch(name = "fa_cm2_h256_f16_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class CuFaCm2H256F16 : FaH256T {
    typedef OT = float16
    override OUT16 = true

    [cuda_kernel(local_size_x = 128, name = "fa_cm2_h256_f16_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the head-256 gated flash tile (`FaH256T` under `GATED`)
[cuda_dispatch(name = "fa_cm2_h256_g_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class CuFaCm2H256G : FaH256T {
    typedef OT = float
    override GATED = true

    [cuda_kernel(local_size_x = 128, name = "fa_cm2_h256_g_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the head-256 gated flash tile with the f16 O store (`FaH256T` under `GATED`)
[cuda_dispatch(name = "fa_cm2_h256_g_f16_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class CuFaCm2H256GF16 : FaH256T {
    typedef OT = float16
    override OUT16 = true
    override GATED = true

    [cuda_kernel(local_size_x = 128, name = "fa_cm2_h256_g_f16_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the head-256 softcap flash tile (`FaH256T` under `CAP`): gemma-2's layers, every scaled score through cap * tanh(s / cap)
[cuda_dispatch(name = "fa_cm2_h256_cap_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class CuFaCm2H256Cap : FaH256T {
    typedef OT = float
    override CAP = true

    [cuda_kernel(local_size_x = 128, name = "fa_cm2_h256_cap_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the head-256 softcap flash tile with the f16 O store (`FaH256T` under `CAP`)
[cuda_dispatch(name = "fa_cm2_h256_cap_f16_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class CuFaCm2H256CapF16 : FaH256T {
    typedef OT = float16
    override OUT16 = true
    override CAP = true

    [cuda_kernel(local_size_x = 128, name = "fa_cm2_h256_cap_f16_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the flash tile at head 512 (`FaH512T`, gemma-4's global layers, V off the raw k row) on the template's KHR arm - the 16-row
//! q tile over the warps' 16 x 16 fragments: the workgroup-tile arm's 64-row q stage at 512 wide passes the card's shared memory
[cuda_dispatch(name = "fa_khr_h512_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class CuFaKhrH512 : FaH512T {
    override KHR = true
    typedef OT = float

    [cuda_kernel(local_size_x = 128, name = "fa_khr_h512_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the head-512 flash tile with the f16 O store (`FaH512T`, the KHR arm)
[cuda_dispatch(name = "fa_khr_h512_f16_cls", kernel = "run", family = "fa_khr_cls", grid = "wgs", params = "wgs : int64")]
class CuFaKhrH512F16 : FaH512T {
    override KHR = true
    typedef OT = float16
    override OUT16 = true

    [cuda_kernel(local_size_x = 128, name = "fa_khr_h512_f16_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the decode form of the head-512 KHR flash tile (`FaH512T`, `FaT`'s DEC): the rows of one session and a K/V head's query heads as the
//! tile's rows, a key piece a workgroup, the pieces left for the decode attention's combine-only dispatch
[cuda_dispatch(name = "fa_khr_dec_h512_cls", kernel = "run", family = "fa_khr_dec_cls", grid = "wgs", params = "wgs : int64")]
class CuFaKhrDecH512 : FaH512T {
    override DEC = true
    override WIDE = true
    override KHR = true
    typedef OT = float

    [cuda_kernel(local_size_x = 128, name = "fa_khr_dec_h512_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the decode form of the KHR flash tile at the 256 head (`FaH256T`)
[cuda_dispatch(name = "fa_khr_dec_h256_cls", kernel = "run", family = "fa_khr_dec_cls", grid = "wgs", params = "wgs : int64")]
class CuFaKhrDecH256 : FaH256T {
    override DEC = true
    override WIDE = true
    override KHR = true
    typedef OT = float

    [cuda_kernel(local_size_x = 128, name = "fa_khr_dec_h256_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the decode form of the KHR flash tile at the 128 head (`FaH128T`): the block drafter's dense layers
[cuda_dispatch(name = "fa_khr_dec_h128_cls", kernel = "run", family = "fa_khr_dec_cls", grid = "wgs", params = "wgs : int64")]
class CuFaKhrDecH128 : FaH128T {
    override DEC = true
    override WIDE = true
    override KHR = true
    typedef OT = float

    [cuda_kernel(local_size_x = 128, name = "fa_khr_dec_h128_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the decode form of the KHR flash tile at the 64 head (`FaH64T`): a one-row step's far keys on a Llama-class layer
[cuda_dispatch(name = "fa_khr_dec_h64_cls", kernel = "run", family = "fa_khr_dec_cls", grid = "wgs", params = "wgs : int64")]
class CuFaKhrDecH64 : FaH64T {
    override DEC = true
    override WIDE = true
    override KHR = true
    typedef OT = float

    [cuda_kernel(local_size_x = 128, name = "fa_khr_dec_h64_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the small f16 x f16 GEMM on the cm2 128 x 128 tile (`F16GemmCm2T`): the E-series pre-step's projection over the window's rows,
//! whole and at the panel's row 0 at its one site
[cuda_dispatch(name = "f16_gemm_cm2_cls", grid = "wgs", params = "wgs : int64")]
class CuF16GemmCm2 : F16GemmCm2T {
    override KSPLIT = false
    override WOFF = false
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "f16_gemm_cm2_cls_cuda")]
    def run {
        f16_gemm_body()
    }
}

//! `FaMmaCuT` serves heads 512 and 256 on one block shape, these constants: another tile makes them its template constants and
//! stamps it (`REVIEW_GPU_KERNEL_CLASSES.md`)
let FMC_KEYS = 32u      //! the keys a step
let FMC_NT = 384u       //! its threads: twelve subgroups
let FMC_PART = 128u     //! the head's columns a subgroup owns: eight fragments of sixteen
let FMC_QROWS = 192u    //! the query rows the twelve subgroups would cover at one part a head: a head of `p` parts covers 192 / p
let FMC_KST = 65u       //! the widest staged row in 16-byte quads: head 512's 64 and a pad
let FMC_PST = 5u        //! a P row's quads: a step's 16 pairs and a pad

//! the wide tile's query rows a block at head size `hs`: 48 at 512 (three groups of sixteen, a group four subgroups), 96 at 256
def fa_mma_rows(hs : uint) : uint => FMC_QROWS * FMC_PART / hs

//! the CUDA home's wide flash tile: a head's 48 query rows a block at head 512 and 96 at head 256, the keys walked once for
//! all of them; a subgroup owns `FMC_PART` columns of the head
[ |> template_struct_instance]
class template FaMmaCuT {
    @ssbo @binding = 0 @readonly qpanel4 : array<float4>   //! the prepped q rows, four floats a word
    @ssbo @binding = 1 @readonly kh4 : array<uint4>        //! the f16 K mirror, eight halves a word
    @ssbo @binding = 2 @readonly vh4 : array<uint4>        //! ... and the V mirror
    @ssbo @binding = 3 outp : array<OT>
    @push_constant pa : FaArgs
    @template_constant HS : uint = 512u          //! the head: 512, or 256
    @template_constant OUT16 : bool = false
    @template_constant GATED : bool = false      //! o times the sigmoid of the [q | gate] head's gate half (head 256, as `FaT`'s)
    @template_constant QSA : bool = false        //! an indexer layer's rows: a key of a block the row has finished is attended where the row's mask keeps the block (`FaT`'s KHR arm)
    @ssbo @binding = 4 @role = "read" @template_gate = "QSA" qmask : array<uint>   //! the window rows' indexer masks, a bit a block, `pa.qsa_mw` words a row
    @template_constant GATHER : bool = false     //! an indexer layer's window row gathers (the Vulkan home's `FaGatherT` on this tile's block): a block a (window row, K/V head), its tile rows the K/V head's query heads, its keys the cells of the row's listed blocks
    @template_constant NT : uint = 384u          //! the block's threads: the gather stamps run one group of sixteen rows, two subgroups
    @template_constant QROWS : uint = 192u       //! the query rows the block's subgroups cover at one part a head
    @template_constant KST : uint = 65u          //! the quads a staged row holds in `stg`: the gather stamps' head-256 row and its pad
    @ssbo @binding = 4 @role = "read" @template_gate = "GATHER" lst : array<uint>   //! the window rows' pick lists (`QsaListT`), `pa.qsa_mw` words a row: the entries, then the listed blocks ascending
    @template_constant KFP4 : bool = false       //! a stamp over an nvfp4 mirror at head 256: binding 1 is the K mirror, `pa.kvbase` its region's first byte; a key's run of four groups stages whole, the tile's query rows quantize by the cache's codec and the scores go through the block-scaled e2m1 product. A gather stamp's binding 2 is the V mirror at the same byte, its rows decoded into the f16 stage; a masked wide stamp's is the V shadow, its rows from its first half
    @workgroup @template_gate = "KFP4" qs4 : uint[int(QROWS * 2u)]   //! the tile rows' query scale words, [row][64-element chunk]

    def stg_word(kq, w : uint) : uint => quad_word(stg[kq + w / 4u], w & 3u)
    @workgroup stg : uint4[int(2u * FMC_KEYS * KST)]             //! the step's K rows, then its V rows, [key][dim] as f16 pairs; the q rows before the first step
    @workgroup ps : float[int(QROWS * FMC_KEYS)]                 //! the partial scores, [part][row][key]
    @workgroup fp : uint4[int(QROWS / 2u * FMC_PST)]             //! P as f16 pairs, [row][key], sized for head 256's rows
    @workgroup fa : float[int(QROWS / 2u)]                       //! a row's rescale of the step; its 1 / L at the end

    //! the 32 rows from `j` of the K mirror or the V mirror into their stage, a thread its own 16-byte chunks; a row past `kvlen` lands as zeros
    [spirv_inline, arch(at="../ARCHITECTURE_GPU_SHARED_KV_NVFP4.md#kv-nvfp4-kernels")]
    def stage_keys(v : bool; j, kvlen, kq0, krq : uint) {
        let tid = gl_LocalInvocationID.x
        static_if (GATHER) {   // a thread a part of one listed cell's row: slot `j + key` of the row's list, its mirror row read off the list once
            let per_key = NT / FMC_KEYS
            let quads = (HS / 8u) / per_key
            let key = tid / per_key
            let nkv = max(1u, pa.kvd / HS)
            let grow = gl_WorkGroupID.x / nkv
            var cell = 0xFFFFFFFFu   // a slot past the list, and a cell past the row's own position, land as zeros
            if (j + key < kvlen) {
                cell = lst[(pa.row0 + grow) * pa.qsa_mw + 1u + (j + key) / pa.qsa_ratio] * pa.qsa_ratio + (j + key) % pa.qsa_ratio
            }
            for [unroll] (i in range(int((HS / 8u) / (NT / FMC_KEYS)))) {
                let quad = (tid % per_key) * quads + uint(i)
                let dst = (v ? FMC_KEYS + key : key) * (HS / 8u + 1u) + quad
                if (KFP4) {   // the mirrors' rows stage below, nine quads a key
                } elif (cell > pa.w0 + grow) {
                    stg[dst] = uint4(0u, 0u, 0u, 0u)
                } elif (v) {
                    cp_async_16(unsafe(addr(stg[dst])), unsafe(addr(vh4[kq0 + cell * krq + quad])))
                } else {
                    cp_async_16(unsafe(addr(stg[dst])), unsafe(addr(kh4[kq0 + cell * krq + quad])))
                }
            }
            static_if (KFP4) {   // a thread copies the five quads its two groups sit in, the middle quad both threads'
                let krun = (pa.kvbase + cell * (pa.kvd / KQ_B32_ELEMS_U) * KV_NVFP4_BLOCK_BYTES + (gl_WorkGroupID.x % nkv) * (HS / 64u) * KV_NVFP4_GROUP_BYTES) / 16u
                for [unroll] (i in range(5)) {
                    let quad = (tid % per_key) * 4u + uint(i)
                    let raw = (v ? FMC_KEYS + key : key) * 9u + quad
                    if (cell > pa.w0 + grow) {
                        stg[raw] = uint4(0u, 0u, 0u, 0u)
                    } elif (v) {
                        cp_async_16(unsafe(addr(stg[raw])), unsafe(addr(vh4[krun + quad])))
                    } else {
                        cp_async_16(unsafe(addr(stg[raw])), unsafe(addr(kh4[krun + quad])))
                    }
                }
            }
        } else {
            if (KFP4 && !v) {
                if (tid < 2u * FMC_KEYS) {
                    let key = tid / 2u
                    for [unroll] (i in range(5)) {
                        let quad = (tid & 1u) * 4u + uint(i)
                        if (j + key >= kvlen) {
                            stg[key * 9u + quad] = uint4(0u, 0u, 0u, 0u)
                        } else {
                            cp_async_16(unsafe(addr(stg[key * 9u + quad])), unsafe(addr(kh4[kq0 + (j + key) * krq + quad])))
                        }
                    }
                }
            } else {
                for [unroll] (i in range(int((FMC_KEYS * (HS / 8u) + NT - 1u) / NT))) {
                    let e = tid + uint(i) * NT
                    if (e < FMC_KEYS * (HS / 8u)) {
                        let key = e / (HS / 8u)
                        let quad = e % (HS / 8u)
                        let dst = (v ? FMC_KEYS + key : key) * (HS / 8u + 1u) + quad
                        if (j + key >= kvlen) {
                            stg[dst] = uint4(0u, 0u, 0u, 0u)
                        } elif (v) {
                            cp_async_16(unsafe(addr(stg[dst])), unsafe(addr(vh4[kq0 + (j + key) * krq + quad])))
                        } else {
                            cp_async_16(unsafe(addr(stg[dst])), unsafe(addr(kh4[kq0 + (j + key) * krq + quad])))
                        }
                    }
                }
            }
        }
        cp_async_commit()
    }

    //! a gathering block's thread decodes its half of key `vkey`'s raw nvfp4 V run - a quant word one f16 quad - into row
    //! `vkey & 15` of the stage's V rows at quad `vdec`: the rows hold sixteen keys, a step's two halves in turn
    [spirv_inline, arch(at="../ARCHITECTURE_GPU_SHARED_KV_NVFP4.md#kv-nvfp4-kernels")]
    def gather_v_decode(vdec : uint) {
        let tid = gl_LocalInvocationID.x
        let vkey = tid / (NT / FMC_KEYS)
        let vhalf = tid % (NT / FMC_KEYS)
        var vq : uint4[5]   // the thread's five quads: its two groups' words start at word 0 of them, or at word 2
        for [unroll] (i in range(5)) {
            vq[i] = stg[(FMC_KEYS + vkey) * 9u + vhalf * 4u + uint(i)]
        }
        for [unroll] (gi in range(2)) {
            let vsw = vhalf == 0u ? quad_word(vq[(gi * 9 + 8) / 4], uint((gi * 9 + 8) & 3)) : quad_word(vq[(gi * 9 + 10) / 4], uint((gi * 9 + 10) & 3))
            for [unroll] (bi in range(4)) {
                let vsc = nvfp4kv_scale((vsw >> uint(bi * 8)) & 255u)
                let vd2 = packHalf2x16(float2(vsc, vsc))
                for [unroll] (wi in range(2)) {
                    let vj = gi * 9 + bi * 2 + wi
                    let vw = vhalf == 0u ? quad_word(vq[vj / 4], uint(vj & 3)) : quad_word(vq[(vj + 2) / 4], uint((vj + 2) & 3))
                    stg[vdec + (vkey & 15u) * (HS / 8u + 1u) + (vhalf * 2u + uint(gi)) * 8u + uint(bi * 2 + wi)] = uint4(
                        f16x2_mul(cvt_e2m1x2_f16x2(vw & 255u), vd2), f16x2_mul(cvt_e2m1x2_f16x2((vw >> 8u) & 255u), vd2),
                        f16x2_mul(cvt_e2m1x2_f16x2((vw >> 16u) & 255u), vd2), f16x2_mul(cvt_e2m1x2_f16x2(vw >> 24u), vd2))
                }
            }
        }
    }

    [spirv_inline, arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#cuda-fa-wide"), arch(at="../ARCHITECTURE_GPU_SHARED_KV_NVFP4.md#kv-nvfp4-kernels")]
    def fa_mma_body {   // nolint:STYLE037,STYLE038 - one flash pass, its phases coupled by the block's barriers
        let PARTS = HS / FMC_PART
        let ROWS = QROWS / PARTS
        let kst = int(HS / 8u + 1u)   // a staged row's quads and a pad: ldmatrix's eight rows land on eight bank groups
        let vdec = KFP4 && GATHER ? 2 * int(FMC_KEYS) * 9 : int(FMC_KEYS) * kst   // the step's V rows as halves: past the K rows, or, over an nvfp4 mirror's gathered cells, past the two raw runs of nine quads a key - sixteen keys' rows there, the stage holding no K row of halves
        let qtiles = (pa.rows + ROWS - 1u) / ROWS
        var h = gl_WorkGroupID.x / qtiles   // the tile's head; a gathering block's first query head
        var q0 = (gl_WorkGroupID.x % qtiles) * ROWS
        var grow = 0u   // a gathering block's window row, and its list's base
        var lb = 0u
        static_if (GATHER) {
            let nkv = max(1u, pa.kvd / HS)
            grow = gl_WorkGroupID.x / nkv
            h = (gl_WorkGroupID.x % nkv) * pa.kv_mul
            q0 = 0u
            lb = (pa.row0 + grow) * pa.qsa_mw
        }
        let tid = gl_LocalInvocationID.x
        let lane = tid & 31u
        let w = tid >> 5u
        let g = w / PARTS
        let c = w % PARTS
        let mt = int(lane >> 3u)
        let mr = int(lane & 7u)
        var kvlen = pa.w0 + pa.rows
        var kend = pa.w0 + min(q0 + ROWS, pa.rows)
        static_if (GATHER) {   // the row's listed cells stand where the keys do: the walk is the list's
            kvlen = lst[lb] * pa.qsa_ratio
            kend = kvlen
        }
        var kq0 = (pa.kvbase + (h / pa.kv_mul) * HS) / 8u   // the head's first 16-byte word of a K row and of a V row, and a K row's words
        var vq0 = kq0
        var krq = pa.kvd / 8u
        static_if (KFP4 && !GATHER) {
            kq0 = (pa.kvbase + (h / pa.kv_mul) * (HS / 64u) * KV_NVFP4_GROUP_BYTES) / 16u
            vq0 = (h / pa.kv_mul) * HS / 8u
            krq = pa.kvd / KQ_B32_ELEMS_U * KV_NVFP4_BLOCK_BYTES / 16u
        }
        let qstride = pa.qstride == 0u ? (GATED ? 2u * pa.qd : pa.qd) : pa.qstride   // a gated panel is [q | gate] a head
        let qhs = pa.qhs == 0u ? (GATED ? 2u * HS : HS) : pa.qhs
        for [unroll] (i in range(8)) {
            let e = tid + uint(i) * NT
            let qr = q0 + e / (HS / 8u)
            let quad = e % (HS / 8u)
            var lo = float4(0.0)
            var hi = float4(0.0)
            var qlive = qr < pa.rows
            var src = ((pa.row0 + qr) * qstride + h * qhs) / 4u + quad * 2u
            static_if (GATHER) {   // tile row `qr` is the K/V head's query head `qr` of the one window row
                qlive = qr < pa.kv_mul
                src = ((pa.row0 + grow) * qstride + (h + qr) * qhs) / 4u + quad * 2u
            }
            if (qlive) {
                lo = qpanel4[src] * pa.scale
                hi = qpanel4[src + 1u] * pa.scale
            }
            static_if (!KFP4) {
                stg[int(e / (HS / 8u)) * kst + int(quad)] = uint4(packHalf2x16(lo.xy), packHalf2x16(lo.zw), packHalf2x16(hi.xy), packHalf2x16(hi.zw))
            }
        }
        var qa : coopmatA_f16_16x16[8]
        var qa4 : coopmatA_e2m1_16x64[2]   // KFP4: the subgroup's two 64-element chunks of the sixteen query rows
        var qs_lo = 0u
        var qs_hi = 0u
        static_if (KFP4) {
            let frow = tid / 4u
            let fch = tid % 4u
            var fw : uint[8]
            var fsw = 0u
            var fsrc = ((pa.row0 + q0 + frow) * qstride + h * qhs) / 4u + fch * 16u
            var flive = q0 + frow < pa.rows
            static_if (GATHER) {   // tile row `frow` is the K/V head's query head `frow` of the one window row
                fsrc = ((pa.row0 + grow) * qstride + (h + frow) * qhs) / 4u + fch * 16u
                flive = frow < pa.kv_mul
            }
            for [unroll] (st in range(4)) {
                var v4 : float4[4]
                var amax = 0.0
                for [unroll] (k in range(4)) {
                    v4[k] = flive ? qpanel4[fsrc + uint(st * 4 + k)] * pa.scale : float4(0.0)
                    let av = abs(v4[k])
                    amax = max(amax, max(max(av.x, av.y), max(av.z, av.w)))
                }
                let code = nvfp4kv_scale_code(amax)
                let inv = nvfp4kv_scale_inv(code)
                fsw = fsw | (code << uint(st * 8))
                for [unroll] (k in range(2)) {
                    let a4 = v4[k * 2] * inv
                    let b4 = v4[k * 2 + 1] * inv
                    fw[st * 2 + k] = cvt_e2m1x2(a4.x, a4.y) | (cvt_e2m1x2(a4.z, a4.w) << 8u) | (cvt_e2m1x2(b4.x, b4.y) << 16u) | (cvt_e2m1x2(b4.z, b4.w) << 24u)
                }
            }
            stg[frow * 9u + fch * 2u] = uint4(fw[0], fw[1], fw[2], fw[3])
            stg[frow * 9u + fch * 2u + 1u] = uint4(fw[4], fw[5], fw[6], fw[7])
            qs4[frow * 4u + fch] = fsw
            barrier()
            for [unroll] (ch in range(2)) {
                ldmatrix(qa4[ch], unsafe(addr(stg[(int(g) * 16 + mr + 8 * (mt & 1)) * 9 + (int(c) * 2 + ch) * 2 + (mt >> 1)])))
            }
            let qsrow = g * 16u + (lane >> 2u) + 8u * (lane & 1u)   // the product reads row g's scale word off the lanes at lane % 4 == 0, row g + 8's at lane % 4 == 1
            qs_lo = qs4[qsrow * 4u + c * 2u]
            qs_hi = qs4[qsrow * 4u + c * 2u + 1u]
        } else {
            barrier()
            let qat = (int(g) * 16 + mr + 8 * (mt & 1)) * kst + int(c) * 16 + (mt >> 1)
            for [unroll] (f in range(8)) {
                ldmatrix(qa[f], unsafe(addr(stg[qat + f * 2])))
            }
        }
        barrier()
        var o : coopmatAcc_f16_16x16[8]   // the warp's part of O in f16: the biased row max keeps every P at an eighth or under
        var m : float[2]   // a softmax round's running max: a subgroup runs `4 / PARTS` rounds of four rows
        var l : float[2]
        for [unroll] (sp in range(2)) {
            m[sp] = -3.0e38
            l[sp] = 0.0
        }
        let srow0 = g * 16u + c * (16u / PARTS) + (lane >> 3u)   // the lane's softmax row of the first round
        let sk0 = (lane & 7u) * 4u                                // ... and the first of its four keys
        let arow = g * 16u + (lane >> 2u)            // the first of the two rows the lane's accumulator elements sit in
        var j = 0u
        stage_keys(false, j, kvlen, kq0, krq)
        while [dont_unroll] (j < kend) {
            cp_async_wait(0)
            barrier()   // the step's K rows are in; the last step's products are done with its V rows, its P and its rescales
            stage_keys(true, j, kvlen, vq0, pa.kvd / 8u)
            for [unroll] (kq in range(2)) {
                var s : coopmatAcc_f32_16x16
                let kat = (kq * 16 + mr + 8 * (mt >> 1)) * kst + int(c) * 16 + (mt & 1)
                static_if (KFP4) {
                    let k0 = (uint(kq * 16) + (lane >> 2u)) * 9u   // the staged rows of columns g and g + 8, in quads
                    let k1 = k0 + 72u
                    let lt = lane & 3u
                    for [unroll] (ch in range(2)) {
                        let cw = (c * 2u + uint(ch)) * 9u   // the chunk's group in a staged row: eight words of quants, then its scale word
                        var kb4 : coopmatB_e2m1_64x16
                        mma_frag_set(kb4, 0, stg_word(k0, cw + lt))
                        mma_frag_set(kb4, 1, stg_word(k0, cw + 4u + lt))
                        mma_frag_set(kb4, 2, stg_word(k1, cw + lt))
                        mma_frag_set(kb4, 3, stg_word(k1, cw + 4u + lt))
                        mma_block_scaled(s, qa4[ch], kb4, ch == 0 ? qs_lo : qs_hi, stg_word(k0, cw + 8u), stg_word(k1, cw + 8u))
                    }
                } else {
                    for [unroll] (f in range(8)) {
                        var kb : coopmatB_f16_16x16
                        ldmatrix(kb, unsafe(addr(stg[kat + f * 2])))
                        s = coopmatMulAdd(qa[f], kb, s)
                    }
                }
                for [unroll] (e in range(8)) {
                    ps[(c * ROWS + g * 16u + mma_acc_row(lane, e)) * FMC_KEYS + uint(kq) * 16u + mma_acc_col(lane, e)] = mma_acc_get(s, e)
                }
            }
            barrier()   // the partial scores are in; the K stage is free
            if (j + FMC_KEYS < kend) {
                stage_keys(false, j + FMC_KEYS, kvlen, kq0, krq)
            } else {
                cp_async_commit()
            }
            for [unroll] (sp in range(int(4u / PARTS))) {
                let srow = srow0 + uint(sp) * 4u
                var gq = pa.w0 + q0 + srow
                static_if (GATHER) {   // every tile row is the one window row's
                    gq = pa.w0 + grow
                }
                var sv : float[4]
                var mloc = -3.0e38
                var qsa_seen = 0u   // the blocks the row has finished, and its first mask word
                var qsa_word0 = 0u
                static_if (QSA) {
                    qsa_seen = (gq + 1u) / pa.qsa_ratio
                    qsa_word0 = (pa.row0 + min(q0 + srow, pa.rows - 1u)) * pa.qsa_mw
                }
                for [unroll] (i in range(4)) {
                    let at = srow * FMC_KEYS + sk0 + uint(i)
                    var v = ps[at]
                    for [unroll] (part in range(1, int(PARTS))) {
                        v += ps[uint(part) * ROWS * FMC_KEYS + at]
                    }
                    let gk = j + sk0 + uint(i)
                    var drop = gk > gq || gk >= kvlen
                    static_if (QSA) {
                        let blk = gk / pa.qsa_ratio
                        if (!drop && blk < qsa_seen) {
                            drop = ((qmask[qsa_word0 + min(blk >> 5u, pa.qsa_mw - 1u)] >> (blk & 31u)) & 1u) == 0u
                        }
                    }
                    static_if (GATHER) {   // `gk` is a slot of the row's list: its cell attends up to the row's own position
                        drop = gk >= kvlen
                        if (!drop) {
                            drop = lst[lb + 1u + gk / pa.qsa_ratio] * pa.qsa_ratio + gk % pa.qsa_ratio > gq
                        }
                    }
                    sv[i] = drop ? -3.0e38 : v
                    mloc = max(mloc, sv[i])
                }
                mloc = max(mloc, subgroupShuffleXor(mloc, 1u))
                mloc = max(mloc, subgroupShuffleXor(mloc, 2u))
                mloc = max(mloc, subgroupShuffleXor(mloc, 4u))
                let mtop = max(m[sp], mloc + FA_MAX_BIAS)
                var e0 = exp(sv[0] - mtop)
                var e1 = exp(sv[1] - mtop)
                var e2 = exp(sv[2] - mtop)
                var e3 = exp(sv[3] - mtop)
                static_if (QSA || GATHER) {   // a step whose every key is dropped leaves the running max at its floor, where a dropped score would read as the max
                    e0 = sv[0] <= -1.0e38 ? 0.0 : e0
                    e1 = sv[1] <= -1.0e38 ? 0.0 : e1
                    e2 = sv[2] <= -1.0e38 ? 0.0 : e2
                    e3 = sv[3] <= -1.0e38 ? 0.0 : e3
                }
                var lloc = e0 + e1 + e2 + e3
                lloc += subgroupShuffleXor(lloc, 1u)
                lloc += subgroupShuffleXor(lloc, 2u)
                lloc += subgroupShuffleXor(lloc, 4u)
                let alpha = exp(m[sp] - mtop)
                l[sp] = l[sp] * alpha + lloc
                m[sp] = mtop
                let pw = int((sk0 >> 1u) & 3u)
                fp[srow * FMC_PST + (sk0 >> 3u)][pw] = packHalf2x16(float2(e0, e1))
                fp[srow * FMC_PST + (sk0 >> 3u)][pw + 1] = packHalf2x16(float2(e2, e3))
                if ((lane & 7u) == 0u) {
                    fa[srow] = alpha
                }
            }
            cp_async_wait(1)
            static_if (KFP4 && GATHER) {   // the step's first sixteen keys' V rows; the next sixteen take their place once these are read
                if (tid / (NT / FMC_KEYS) < 16u) {
                    gather_v_decode(uint(vdec))
                }
            }
            barrier()   // P, the rescales and the step's V rows are in
            let a_lo = packHalf2x16(float2(fa[arow]))
            let a_hi = packHalf2x16(float2(fa[arow + 8u]))
            for [unroll] (f in range(8)) {
                mma_acc_scale_rows(o[f], a_lo, a_hi)
            }
            for [unroll] (kq in range(2)) {
                static_if (KFP4 && GATHER) {
                    if (kq == 1) {
                        barrier()   // every lane has read the first sixteen keys' V rows
                        if (tid / (NT / FMC_KEYS) >= 16u) {
                            gather_v_decode(uint(vdec))
                        }
                        barrier()
                    }
                }
                var pf : coopmatA_f16_16x16
                ldmatrix(pf, unsafe(addr(fp[(int(g) * 16 + mr + 8 * (mt & 1)) * int(FMC_PST) + kq * 2 + (mt >> 1)])))
                let vat = vdec + ((KFP4 && GATHER ? 0 : kq * 16) + mr + 8 * (mt & 1)) * kst + int(c) * 16 + (mt >> 1)
                for [unroll] (f in range(8)) {
                    var vb : coopmatB_f16_16x16
                    ldmatrix_trans(vb, unsafe(addr(stg[vat + f * 2])))
                    o[f] = coopmatMulAdd(pf, vb, o[f])
                }
            }
            j += FMC_KEYS
        }
        cp_async_wait(0)
        barrier()   // every lane has read its last rescales
        if ((lane & 7u) == 0u) {
            for [unroll] (sp in range(int(4u / PARTS))) {
                fa[srow0 + uint(sp) * 4u] = 1.0 / l[sp]
            }
        }
        barrier()
        let i_lo = fa[arow]
        let i_hi = fa[arow + 8u]
        for [unroll] (f in range(8)) {
            for [unroll] (e in range(8)) {
                let row = q0 + g * 16u + mma_acc_row(lane, e)
                var olive = row < pa.rows
                var orow = pa.row0 + row   // the window row the element lands in, and its query head
                var oh = h
                static_if (GATHER) {
                    olive = row < pa.kv_mul
                    orow = pa.row0 + grow
                    oh = h + row
                }
                if (olive) {
                    var ov = mma_acc_get(o[f], e) * ((e & 2) != 0 ? i_hi : i_lo)
                    let col = c * FMC_PART + uint(f) * 16u + mma_acc_col(lane, e)
                    static_if (GATED) {   // the gate half is read unscaled, one float of its word
                        let gat = orow * qstride + oh * qhs + HS + col
                        let gw = qpanel4[gat / 4u]
                        let gi = gat & 3u
                        ov *= sigmoid_f32(gi == 0u ? gw.x : (gi == 1u ? gw.y : (gi == 2u ? gw.z : gw.w)))
                    }
                    let at = orow * pa.qd + oh * HS + col
                    static_if (OUT16) {
                        outp[at] = float16(ov)
                    } else {
                        outp[at] = ov
                    }
                }
            }
        }
    }
}

//! the wide flash tile at head 512, the f32 O store
[cuda_dispatch(name = "fa_mma_h512_cls", kernel = "run", family = "fa_mma_cls", grid = "wgs", params = "wgs : int64")]
class CuFaMmaH512 : FaMmaCuT {
    typedef OT = float

    [cuda_kernel(local_size_x = 384, name = "fa_mma_h512_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

//! ... and the f16 O store
[cuda_dispatch(name = "fa_mma_h512_f16_cls", kernel = "run", family = "fa_mma_cls", grid = "wgs", params = "wgs : int64")]
class CuFaMmaH512F16 : FaMmaCuT {
    typedef OT = float16
    override OUT16 = true

    [cuda_kernel(local_size_x = 384, name = "fa_mma_h512_f16_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

//! the wide flash tile at head 256, the f32 O store: the deltanet hybrids' head
[cuda_dispatch(name = "fa_mma_h256_cls", kernel = "run", family = "fa_mma_cls", grid = "wgs", params = "wgs : int64")]
class CuFaMmaH256 : FaMmaCuT {
    typedef OT = float
    override HS = 256u

    [cuda_kernel(local_size_x = 384, name = "fa_mma_h256_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

//! ... and the f16 O store
[cuda_dispatch(name = "fa_mma_h256_f16_cls", kernel = "run", family = "fa_mma_cls", grid = "wgs", params = "wgs : int64")]
class CuFaMmaH256F16 : FaMmaCuT {
    typedef OT = float16
    override HS = 256u
    override OUT16 = true

    [cuda_kernel(local_size_x = 384, name = "fa_mma_h256_f16_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

//! the wide flash tile at head 256 under the head's gate, the f32 O store
[cuda_dispatch(name = "fa_mma_h256_g_cls", kernel = "run", family = "fa_mma_cls", grid = "wgs", params = "wgs : int64")]
class CuFaMmaH256G : FaMmaCuT {
    typedef OT = float
    override HS = 256u
    override GATED = true

    [cuda_kernel(local_size_x = 384, name = "fa_mma_h256_g_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

//! ... and the f16 O store
[cuda_dispatch(name = "fa_mma_h256_g_f16_cls", kernel = "run", family = "fa_mma_cls", grid = "wgs", params = "wgs : int64")]
class CuFaMmaH256GF16 : FaMmaCuT {
    typedef OT = float16
    override HS = 256u
    override OUT16 = true
    override GATED = true

    [cuda_kernel(local_size_x = 384, name = "fa_mma_h256_g_f16_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

//! the wide flash tile of an indexer layer's window (`QSA`): head 256 under the head's gate, the rows' masks its fifth plane
[cuda_dispatch(name = "fa_mma_h256_g_qsa_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuFaMmaH256GQsa : FaMmaCuT {
    typedef OT = float
    override HS = 256u
    override GATED = true
    override QSA = true

    [cuda_kernel(local_size_x = 384, name = "fa_mma_h256_g_qsa_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

//! ... and the f16 O store
[cuda_dispatch(name = "fa_mma_h256_g_f16_qsa_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuFaMmaH256GF16Qsa : FaMmaCuT {
    typedef OT = float16
    override HS = 256u
    override OUT16 = true
    override GATED = true
    override QSA = true

    [cuda_kernel(local_size_x = 384, name = "fa_mma_h256_g_f16_qsa_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

//! the gated pair over an nvfp4 mirror, K scored through the e2m1 product off the mirror's groups and V off the shadow: a model trained under the cache
[cuda_dispatch(name = "fa_mma_h256_g_qsa_fp4_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuFaMmaH256GQsaFp4 : FaMmaCuT {
    typedef OT = float
    override HS = 256u
    override GATED = true
    override QSA = true
    override KFP4 = true

    [cuda_kernel(local_size_x = 384, name = "fa_mma_h256_g_qsa_fp4_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

[cuda_dispatch(name = "fa_mma_h256_g_f16_qsa_fp4_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuFaMmaH256GF16QsaFp4 : FaMmaCuT {
    typedef OT = float16
    override HS = 256u
    override OUT16 = true
    override GATED = true
    override QSA = true
    override KFP4 = true

    [cuda_kernel(local_size_x = 384, name = "fa_mma_h256_g_f16_qsa_fp4_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

//! ... and the two with no gate: a tq4 mirror's window, whose un-rotation gates the rows after the tile
[cuda_dispatch(name = "fa_mma_h256_qsa_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuFaMmaH256Qsa : FaMmaCuT {
    typedef OT = float
    override HS = 256u
    override QSA = true

    [cuda_kernel(local_size_x = 384, name = "fa_mma_h256_qsa_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

[cuda_dispatch(name = "fa_mma_h256_f16_qsa_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuFaMmaH256F16Qsa : FaMmaCuT {
    typedef OT = float16
    override HS = 256u
    override OUT16 = true
    override QSA = true

    [cuda_kernel(local_size_x = 384, name = "fa_mma_h256_f16_qsa_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

//! an indexer layer's window rows that gather (`GATHER`): head 256, a block of two subgroups a (window row, K/V head); under the head's
//! gate, f32 and f16 O store ...
[cuda_dispatch(name = "fa_gather_h256_g_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuFaGatherH256G : FaMmaCuT {
    typedef OT = float
    override HS = 256u
    override GATED = true
    override GATHER = true
    override NT = 64u
    override QROWS = 32u
    override KST = 33u

    [cuda_kernel(local_size_x = 64, name = "fa_gather_h256_g_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

[cuda_dispatch(name = "fa_gather_h256_g_f16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuFaGatherH256GF16 : FaMmaCuT {
    typedef OT = float16
    override HS = 256u
    override OUT16 = true
    override GATED = true
    override GATHER = true
    override NT = 64u
    override QROWS = 32u
    override KST = 33u

    [cuda_kernel(local_size_x = 64, name = "fa_gather_h256_g_f16_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

//! the gated pair over an nvfp4 mirror, K scored through the e2m1 product and V decoded in the tile, both off the mirror's groups: a model trained under the cache
[cuda_dispatch(name = "fa_gather_h256_g_fp4_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuFaGatherH256GFp4 : FaMmaCuT {
    typedef OT = float
    override HS = 256u
    override GATED = true
    override GATHER = true
    override KFP4 = true
    override NT = 64u
    override QROWS = 32u
    override KST = 18u   // two raw runs of nine quads a key, then sixteen keys' V rows as halves: 576 + 528 quads - four blocks an SM where the head-256 row's 33 quads a key fit two

    [cuda_kernel(local_size_x = 64, name = "fa_gather_h256_g_fp4_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

[cuda_dispatch(name = "fa_gather_h256_g_f16_fp4_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuFaGatherH256GF16Fp4 : FaMmaCuT {
    typedef OT = float16
    override HS = 256u
    override OUT16 = true
    override GATED = true
    override GATHER = true
    override KFP4 = true
    override NT = 64u
    override QROWS = 32u
    override KST = 18u   // two raw runs of nine quads a key, then sixteen keys' V rows as halves: 576 + 528 quads - four blocks an SM where the head-256 row's 33 quads a key fit two

    [cuda_kernel(local_size_x = 64, name = "fa_gather_h256_g_f16_fp4_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

//! ... and the two with no gate: a tq4 mirror's window, whose un-rotation gates the rows after the tile
[cuda_dispatch(name = "fa_gather_h256_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuFaGatherH256 : FaMmaCuT {
    typedef OT = float
    override HS = 256u
    override GATHER = true
    override NT = 64u
    override QROWS = 32u
    override KST = 33u

    [cuda_kernel(local_size_x = 64, name = "fa_gather_h256_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

[cuda_dispatch(name = "fa_gather_h256_f16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuFaGatherH256F16 : FaMmaCuT {
    typedef OT = float16
    override HS = 256u
    override OUT16 = true
    override GATHER = true
    override NT = 64u
    override QROWS = 32u
    override KST = 33u

    [cuda_kernel(local_size_x = 64, name = "fa_gather_h256_f16_cls_cuda")]
    def run {
        fa_mma_body()
    }
}

//! the flash pass of `pc` at head 512 or 256 takes the wide tile: every position attended off the flat rows, the planes' bases
//! on the tile's 16-byte words
[arch(at="../ARCHITECTURE_GPU_SHARED_ATTN.md#cuda-fa-wide")]
def cud_fa_wide(pc : FaArgs) : bool
    => (g_env_vulkan.cuda_fa_wide != 0l && pc.window == 0u && pc.ring == 0u && (pc.kvbase & 7u) == 0u && (pc.kvd & 7u) == 0u
        && (pc.qd & 3u) == 0u && (pc.qstride & 3u) == 0u && (pc.qhs & 3u) == 0u)

//! the wide tile's grid at head size `hs`: a head's tiles of `fa_mma_rows`
def cud_fa_wide_wgs(pc : FaArgs; hs : int64 = 512l) : int64 => int64(pc.qd) / hs * int64((pc.rows + fa_mma_rows(uint(hs)) - 1u) / fa_mma_rows(uint(hs)))

//! the head-256 flash pass on the wide tile, plain or under the head's gate
def private cud_fa_enc_h256_wide(var s : void?; gated, f16out : bool; bufs : uint64 const[4]; var pc : FaArgs) {
    let wgs = cud_fa_wide_wgs(pc, 256l)
    if (gated && f16out) {
        enc_fa_mma_h256_g_f16_cls(s, bufs, pc, wgs)
    } elif (gated) {
        enc_fa_mma_h256_g_cls(s, bufs, pc, wgs)
    } elif (f16out) {
        enc_fa_mma_h256_f16_cls(s, bufs, pc, wgs)
    } else {
        enc_fa_mma_h256_cls(s, bufs, pc, wgs)
    }
}

//! the flash tile of head size `hs` takes the KHR arm's 16-row workgroups (`fa_stamp_wgs`): the 512 stamps alone
def cud_fa_khr(hs : int64) : bool => hs == 512l

//! the flash tile of head size `hs` serves a scored softcap: the h256 stamps alone carry the `CAP` arm (gemma-2's shape)
def cud_fa_cap_ok(hs : int64; cap : float) : bool => cap == 0.0 || hs == 256l

//! the head-512 flash pass: the wide tile where `cud_fa_wide` holds, else the KHR arm over its `wgs` 16-row workgroups
def private cud_fa_enc_h512(var s : void?; f16out : bool; bufs : uint64 const[4]; var pc : FaArgs; wgs : int64) {
    if (cud_fa_wide(pc)) {
        if (f16out) {
            enc_fa_mma_h512_f16_cls(s, bufs, pc, cud_fa_wide_wgs(pc))
        } else {
            enc_fa_mma_h512_cls(s, bufs, pc, cud_fa_wide_wgs(pc))
        }
    } elif (f16out) {
        enc_fa_khr_h512_f16_cls(s, bufs, pc, wgs)
    } else {
        enc_fa_khr_h512_cls(s, bufs, pc, wgs)
    }
}

//! the flash stamp of head size `hs` (64, 96, 128, 256 or 512) with the f32 or the f16 O store; the gate arm and the softcap arm
//! (`pc.cap` past zero) are the h256 stamps' alone, and `sink` takes the h64 sink stamps over the per-head sink plane `sinks` (the
//! sink upload holds the head size to 64); `bidir` takes the bidirectional stamps (64 or 128), the vision towers' attention over
//! the padded panels
def cud_fa_enc(var s : void?; hs : int64; gated, f16out, sink : bool; bufs : uint64 const[4]; sinks : uint64; var pc : FaArgs; wgs : int64; bidir : bool = false) {
    assert(cud_fa_cap_ok(hs, pc.cap), "cud flash: a softcap off head 256 - the cap stamps are the h256 tile's")
    if (bidir) {
        if (hs == 64l) {
            enc_fa_cm2_h64_bidir_cls(s, bufs, pc, wgs)
        } elif (hs == 128l) {
            enc_fa_cm2_h128_bidir_cls(s, bufs, pc, wgs)
        } else {
            panic("cud flash bidir: head size {hs} - the tower tiles are the h64 and h128 stamps")
        }
    } elif (sink) {
        let sbufs = fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], sinks)
        if (f16out) {
            enc_fa_cm2_h64_sink_f16_cls(s, sbufs, pc, wgs)
        } else {
            enc_fa_cm2_h64_sink_cls(s, sbufs, pc, wgs)
        }
    } elif (hs == 64l) {
        if (f16out) {
            enc_fa_cm2_h64_f16_cls(s, bufs, pc, wgs)
        } else {
            enc_fa_cm2_h64_cls(s, bufs, pc, wgs)
        }
    } elif (hs == 96l) {
        if (f16out) {
            enc_fa_cm2_h96_f16_cls(s, bufs, pc, wgs)
        } else {
            enc_fa_cm2_h96_cls(s, bufs, pc, wgs)
        }
    } elif (hs == 128l) {
        if (f16out) {
            enc_fa_cm2_h128_f16_cls(s, bufs, pc, wgs)
        } else {
            enc_fa_cm2_h128_cls(s, bufs, pc, wgs)
        }
    } elif (hs == 512l) {
        cud_fa_enc_h512(s, f16out, bufs, pc, wgs)
    } elif (pc.cap == 0.0 && cud_fa_wide(pc)) {   // head 256, whole and uncapped: the wide tile
        cud_fa_enc_h256_wide(s, gated, f16out, bufs, pc)
    } elif (gated) {
        if (f16out) {
            enc_fa_cm2_h256_g_f16_cls(s, bufs, pc, wgs)
        } else {
            enc_fa_cm2_h256_g_cls(s, bufs, pc, wgs)
        }
    } elif (pc.cap != 0.0) {
        if (f16out) {
            enc_fa_cm2_h256_cap_f16_cls(s, bufs, pc, wgs)
        } else {
            enc_fa_cm2_h256_cap_cls(s, bufs, pc, wgs)
        }
    } elif (f16out) {
        enc_fa_cm2_h256_f16_cls(s, bufs, pc, wgs)
    } else {
        enc_fa_cm2_h256_cls(s, bufs, pc, wgs)
    }
}

//! the batch attention over the mirror (`DaAttnBT`): the window's rows at a head size or a mirror width the flash tiles do not serve
[cuda_dispatch(name = "da_attn_b_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnB : DaAttnBT {
    typedef KT = float

    [cuda_kernel(local_size_x = 256, name = "da_attn_b_cls_cuda")]
    def run {
        at_attn_body()
    }
}

[cuda_dispatch(name = "da_attn_b_f16_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnBF16 : DaAttnBT {
    typedef KT = float16

    [cuda_kernel(local_size_x = 256, name = "da_attn_b_f16_cls_cuda")]
    def run {
        at_attn_body()
    }
}

//! the batch attention's wide-head twin (`DaAttnBWT`): a head past 256 (gemma-4's global layers at 512), a 4-row q tile
[cuda_dispatch(name = "da_attn_bw_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnBW : DaAttnBWT {
    typedef KT = float

    [cuda_kernel(local_size_x = 256, name = "da_attn_bw_cls_cuda")]
    def run {
        da_attn_bw_body()
    }
}

[cuda_dispatch(name = "da_attn_bw_f16_cls", grid = "wgs", params = "wgs : int64")]
class CuDaAttnBWF16 : DaAttnBWT {
    typedef KT = float16

    [cuda_kernel(local_size_x = 256, name = "da_attn_bw_f16_cls_cuda")]
    def run {
        da_attn_bw_body()
    }
}

//! the residual step with the Q8_0 requant and the normed row stored as floats (`ArRqT` under `STOREX`): the row the recurrent
//! head's f32 beta/alpha GEMV reads
[cuda_dispatch(name = "cls_ar_rqx", grid = "wgs", params = "wgs : int64")]
class CuArAddRmsRqX : ArRqT {
    override STOREX = true
    override LANES = 1024u

    [cuda_kernel(local_size_x = 1024, name = "cls_ar_rqx_cuda")]
    def run {
        ar_rq_body()
    }
}

//! ... and its Q8_K twin (`ArRqT` under `KBLK`)
[cuda_dispatch(name = "cls_ar_rqkx", grid = "wgs", params = "wgs : int64")]
class CuArAddRmsRqKX : ArRqT {
    override KBLK = true
    override STOREX = true
    override LANES = 1024u

    [cuda_kernel(local_size_x = 1024, name = "cls_ar_rqkx_cuda")]
    def run {
        ar_rq_body()
    }
}

//! the router GEMV over the f32 rows (`RouterGemvT`): the recurrent head's beta and alpha rows in one dispatch
[cuda_dispatch(name = "router_gemv_cls", grid = "ne", params = "ne : int64")]
class CuRouterGemv : RouterGemvT {
    typedef KT = float
    typedef XT = float

    [cuda_kernel(local_size_x = 256, name = "router_gemv_cls_cuda")]
    def run {
        router_body()
    }
}

//! the router GEMV (`RouterGemvT`) over the f32 rows a float4 a lane step: rows as wide as a hyper-connection site's streams
[cuda_dispatch(name = "router_gemv_v4_cls", grid = "ne", params = "ne : int64")]
class CuRouterGemvV4 : RouterGemvT {
    typedef KT = float4
    typedef XT = float4
    override VW = 4u

    [cuda_kernel(local_size_x = 256, name = "router_gemv_v4_cls_cuda")]
    def run {
        router_body()
    }
}

//! the router GEMV (`RouterGemvT`) over the f16 rows read as f16 pairs, one word a step (the E-series pre-step's projection,
//! the image's rows on the device)
[cuda_dispatch(name = "router_gemv_f16_cls", grid = "ne", params = "ne : int64")]
class CuRouterGemvF16 : RouterGemvT {
    typedef KT = uint
    typedef XT = float
    override VW = 2u

    [cuda_kernel(local_size_x = 256, name = "router_gemv_f16_cls_cuda")]
    def run {
        router_body()
    }
}

//! a routed layer's token router (`RouterGemvT`): the lane's f16 rows as pairs under an x rounded to a half
[cuda_dispatch(name = "router_gemv_half_cls", grid = "ne", params = "ne : int64")]
class CuRouterGemvHalf : RouterGemvT {
    typedef KT = uint
    typedef XT = float
    override VW = 2u
    override XHALF = true

    [cuda_kernel(local_size_x = 256, name = "router_gemv_half_cls_cuda")]
    def run {
        router_body()
    }
}

let TOK_ROUTER_ROWS = 16u   //! the token rows `TokRouterCuT` takes a launch

//! A token step's router GEMV for a card with more warps than weight rows: row e's logits for the step's token rows (nine to
//! `TOK_ROUTER_ROWS`), a workgroup of `LANES` a row. A thread takes a word pair of the row a pass and dots it against every
//! token row, the column sums in registers: two passes of a 2048-wide row at 512 threads, where `GkRouterGemv`'s 256 threads
//! each walk four words a column at a time - a chain that leaves most of the card's warps idle. The block size follows the rows
//! and the card (`tok_router_lanes`): every row resident at once. `XHALF` rounds x to a half ahead of the product (a routed
//! layer's router); without it x reads whole (the indexer projection). A column past the last reads it again and stores nothing
[ |> template_struct_instance]
class template TokRouterCuT {
    @ssbo @binding = 0 @role = "weight" w : array<uint>         //! the rows as f16 pairs, row-major [ne x dim] a layer
    @ssbo @binding = 1 @role = "read" x : array<float>          //! the token rows [rows x dim]
    @ssbo @binding = 2 @role = "write" logits : array<float>    //! [rows x ne] from `obase`
    @kargs pa : GkRouterArgs
    @workgroup part : float[512]   //! a subgroup's column sums at `sg * 16`
    @template_constant XHALF : bool = false
    @template_constant LANES : uint = 512u   //!< the threads a row: the stamp's block size

    def xr(i : uint) : float {
        static_if (XHALF) {
            return float(half_sat(x[i]))
        } else {
            return x[i]
        }
    }

    def tok_router_body {
        let e = gl_WorkGroupID.x
        let tid = gl_LocalInvocationID.x
        let nct = clamp(pa.ncols, 1u, TOK_ROUTER_ROWS)
        let nw = pa.dim / 2u
        let wb = (pa.woff + e * pa.dim) / 2u
        var acc : float[16]
        for [unroll_full] (c in range(16)) {
            acc[c] = 0.0
        }
        var i = tid
        while (i < nw) {
            let wv = unpackHalf2x16(w[wb + i])
            for [unroll_full] (c in range(16)) {
                let xb = min(uint(c), nct - 1u) * pa.dim + 2u * i
                acc[c] += wv.x * xr(xb) + wv.y * xr(xb + 1u)
            }
            i += LANES
        }
        for [unroll_full] (c in range(16)) {
            let ss = gk_subgroup_add(acc[c])
            if (gl_SubgroupInvocationID == 0u) {
                part[gl_SubgroupID * 16u + uint(c)] = ss
            }
        }
        barrier()
        if (tid < nct) {   // thread c sums column c over the subgroups
            var tot = 0.0
            var sg = 0u
            while (sg < gl_NumSubgroups) {
                tot += part[sg * 16u + tid]
                sg++
            }
            logits[pa.obase + tid * pa.ne + e] = tot
        }
    }
}

let TOK_ROUTER_MMA_ROWS = 16u   //! the weight rows a workgroup of `TokRouterMmaCuT` takes: a product's rows

//! The token step's router GEMV on the f16 product: a workgroup takes sixteen weight rows against the step's sixteen token
//! rows, its eight subgroups an eighth of the row width each, a k step of sixteen elements a product. A lane's fragment words
//! are the rows' f16 pairs as the plane holds them and pairs of the token rows' elements rounded to halves - saturated, the
//! `XHALF` stamps' rounding - so no weight element is widened to a float; the subgroups' partial tiles meet in shared memory and
//! the first subgroup sums them in k order. `TokRouterCuT` spends two loads and two multiply-adds a weight pair a token row,
//! and that instruction count is its time: 257 rows of 2048 are a megabyte. The row width is whole 512s; a column past the
//! last reads it again and stores nothing
[ |> template_struct_instance]
class template TokRouterMmaCuT {
    @ssbo @binding = 0 @role = "weight" w : array<uint>         //! the rows as f16 pairs, row-major [ne x dim] a layer
    @ssbo @binding = 1 @role = "read" x2 : array<float2>        //! the token rows [rows x dim], a pair an element
    @ssbo @binding = 2 @role = "write" logits : array<float>    //! [rows x ne] from `obase`
    @kargs pa : GkRouterArgs
    @workgroup part : float[2048]   //! the subgroups' tiles, [subgroup][lane][element]

    //! a pair of token-row elements as the product's word: halves, saturated
    def x_pair(i : uint) : uint => packHalf2x16(clamp(x2[i], float2(-65504.0), float2(65504.0)))

    def tok_router_mma_body {
        let tid = gl_LocalInvocationID.x
        let lane = gl_SubgroupInvocationID
        let g = lane >> 2u
        let t = lane & 3u
        let nct = clamp(pa.ncols, 1u, TOK_ROUTER_ROWS)
        let row0 = gl_WorkGroupID.x * TOK_ROUTER_MMA_ROWS
        let wa = (pa.woff + min(row0 + g, pa.ne - 1u) * pa.dim) / 2u        // the lane's two weight rows, in words
        let wb = (pa.woff + min(row0 + g + 8u, pa.ne - 1u) * pa.dim) / 2u
        let xa = min(g, nct - 1u) * (pa.dim / 2u)                           // ... and its two token rows
        let xb = min(g + 8u, nct - 1u) * (pa.dim / 2u)
        let sg_ksteps = pa.dim / 128u
        var f : coopmatAcc_f32_16x16
        var st = gl_SubgroupID * sg_ksteps
        let last = st + sg_ksteps
        while (st < last) {
            var aw, bw : uint[16]   // four steps' words loaded ahead of their products: sixteen loads in flight, where a load a product waits each out
            for [unroll] (u in range(4)) {
                let kw = (st + uint(u)) * 8u + t   // the lane's pair of the step's low half; its high half's is four words on
                aw[u * 4] = w[wa + kw]
                aw[u * 4 + 1] = w[wb + kw]
                aw[u * 4 + 2] = w[wa + kw + 4u]
                aw[u * 4 + 3] = w[wb + kw + 4u]
                bw[u * 4] = x_pair(xa + kw)
                bw[u * 4 + 1] = x_pair(xa + kw + 4u)
                bw[u * 4 + 2] = x_pair(xb + kw)
                bw[u * 4 + 3] = x_pair(xb + kw + 4u)
            }
            for [unroll] (u in range(4)) {
                var a : coopmatA_f16_16x16
                var b : coopmatB_f16_16x16
                for [unroll] (q in range(4)) {
                    mma_frag_set(a, q, aw[u * 4 + q])
                    mma_frag_set(b, q, bw[u * 4 + q])
                }
                f = coopmatMulAdd(a, b, f)
            }
            st += 4u
        }
        for [unroll] (k in range(8)) {
            part[tid * 8u + uint(k)] = mma_acc_get(f, k)
        }
        barrier()
        if (gl_SubgroupID == 0u) {
            for [unroll] (k in range(8)) {
                var tot = 0.0
                for [unroll] (sg in range(8)) {
                    tot += part[(uint(sg) * 32u + lane) * 8u + uint(k)]
                }
                let e = row0 + mma_acc_row(lane, k)
                let c = mma_acc_col(lane, k)
                if (e < pa.ne && c < nct) {
                    logits[pa.obase + c * pa.ne + e] = tot
                }
            }
        }
    }
}

[cuda_dispatch(name = "tok_router_mma_cls", grid = "wgs", params = "wgs : int64")]
class CuTokRouterMma : TokRouterMmaCuT {
    [cuda_kernel(local_size_x = 256, name = "tok_router_mma_cls_cuda")]
    def run {
        tok_router_mma_body()
    }
}

//! a routed layer's token router on `TokRouterCuT`: x rounded to a half
[cuda_dispatch(name = "tok_router_half_cls", grid = "ne", params = "ne : int64")]
class CuTokRouterHalf : TokRouterCuT {
    override XHALF = true

    [cuda_kernel(local_size_x = 512, name = "tok_router_half_cls_cuda")]
    def run {
        tok_router_body()
    }
}

//! ... at 256 threads a row
[cuda_dispatch(name = "tok_router_half_256_cls", grid = "ne", params = "ne : int64")]
class CuTokRouterHalf256 : TokRouterCuT {
    override XHALF = true
    override LANES = 256u

    [cuda_kernel(local_size_x = 256, name = "tok_router_half_256_cls_cuda")]
    def run {
        tok_router_body()
    }
}

//! ... and the stamps that read x whole: a token step's indexer projection
[cuda_dispatch(name = "tok_router_cls", grid = "ne", params = "ne : int64")]
class CuTokRouter : TokRouterCuT {
    [cuda_kernel(local_size_x = 512, name = "tok_router_cls_cuda")]
    def run {
        tok_router_body()
    }
}

[cuda_dispatch(name = "tok_router_256_cls", grid = "ne", params = "ne : int64")]
class CuTokRouter256 : TokRouterCuT {
    override LANES = 256u

    [cuda_kernel(local_size_x = 256, name = "tok_router_256_cls_cuda")]
    def run {
        tok_router_body()
    }
}

let private TOK_ROUTER_SM_THREADS = 2048u   //! twice the threads of `TokRouterCuT` an SM holds at once: the rows of two waves

[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#cuda-token-step-shapes")]
def tok_router_lanes(ne : uint) : uint => ne * 512u <= uint(g_cud.sm_count) * TOK_ROUTER_SM_THREADS ? 512u : 256u

//! whether `TokRouterMmaCuT` serves a token router dispatch: a row width of whole 512s, four k steps a subgroup's turn
def tok_router_mma_takes(pc : GkRouterArgs) : bool => cud_alt(CUD_ALT_TOK_ROUTER_MMA) && pc.dim % 512u == 0u && ensure_tok_router_mma_cls()

//! the token router's launch over [w, x, logits]: the f16 product where it serves, else `TokRouterCuT` on the stamp of `half` and the rows' block size
def tok_router_enc(half : bool; var s : void?; bufs : uint64 const[3]; var pc : GkRouterArgs; ne : int64) {
    if (half && tok_router_mma_takes(pc)) {   // the product rounds the token rows to halves, as only the half stamps do: a whole-x caller stays on `TokRouterCuT`
        enc_tok_router_mma_cls(s, bufs, pc, int64((pc.ne + TOK_ROUTER_MMA_ROWS - 1u) / TOK_ROUTER_MMA_ROWS))
        return
    }
    let wide = tok_router_lanes(pc.ne) == 512u
    if (half) {
        if (wide) {
            enc_tok_router_half_cls(s, bufs, pc, ne)
        } else {
            enc_tok_router_half_256_cls(s, bufs, pc, ne)
        }
    } elif (wide) {
        enc_tok_router_cls(s, bufs, pc, ne)
    } else {
        enc_tok_router_256_cls(s, bufs, pc, ne)
    }
}

//! whether a router dispatch is `TokRouterCuT`'s: nine token rows or more a row width apart (`tok_router_rows_enc` launches every sixteen), f16 pairs on their word grid, plain logits
[arch(at="../ARCHITECTURE_GPU_VULKAN_HC_QSA.md#cuda-token-step-shapes")]
def tok_router_takes(pc : GkRouterArgs) : bool =>
    (cud_alt(CUD_ALT_TOK_ROUTER) && pc.ncols > GEMV_COL_TILE && pc.norm_on == 0u && pc.ne_split == 0u
        && pc.hasb == 0u && pc.yscale == 0.0 && pc.col0 == 0u && (pc.xs == 0u || pc.xs == pc.dim) && gk_half_pairs(int64(pc.dim), int64(pc.woff)))

//! The token router over `pc.ncols` rows of any count past the GEMV's column tile: a launch every `TOK_ROUTER_ROWS` rows, a
//! tile's token rows and its logits bound at its first row - the rows are a row width apart, the logits `ne` a row
def tok_router_rows_enc(half : bool; var s : void?; bufs : uint64 const[3]; var pc : GkRouterArgs; ne : int64) {
    let total = pc.ncols
    each_row_tile(int64(total), int64(TOK_ROUTER_ROWS)) $(c0, n) {
        pc.ncols = uint(n)
        tok_router_enc(half, s, fixed_array(bufs[0], bufs[1] + uint64(c0) * uint64(pc.dim) * 4ul, bufs[2] + uint64(c0) * uint64(pc.ne) * 4ul), pc, ne)
    }
    pc.ncols = total
}

[arch(at="../ARCHITECTURE_GPU_VULKAN_NROW.md#nrow-col-tiles")]
def cud_router_half_enc_cols(var s : void?; bufs : uint64 const[4]; var pc : GkRouterArgs; ne : int64) {
    if (tok_router_takes(pc)) {
        tok_router_rows_enc(true, s, fixed_array(bufs[0], bufs[1], bufs[2]), pc, ne)
        return
    }
    each_col_tile(pc, max(pc.ncols, 1u), GEMV_COL_TILE) $ {
        enc_router_gemv_half_cls(s, bufs, pc, ne)
    }
}

//! the router GEMV stamp (`RouterGemvT`) over the f16 rows a halfword a lane, for an odd dim or base: a row then starts mid-word,
//! off the pairs' word grid
[cuda_dispatch(name = "router_gemv_f16_hw_cls", grid = "ne", params = "ne : int64")]
class CuRouterGemvF16Hw : RouterGemvT {
    typedef KT = uint16
    typedef XT = float
    override F16 = true

    [cuda_kernel(local_size_x = 256, name = "router_gemv_f16_hw_cls_cuda")]
    def run {
        router_body()
    }
}

//! the per-layer-embedding branch's activation, its Q8_0 requant and the proj GEMV in one dispatch (`Q8GemvPleActT`): a workgroup
//! rebuilds the side-wide x and dots one proj row a warp
[cuda_dispatch(name = "q8_gemv_pleact_cls", grid = "wgs", params = "wgs : int64")]
class CuQ8GemvPleAct : Q8GemvPleActT {
    [cuda_kernel(local_size_x = 256, name = "q8_gemv_pleact_cls_cuda"), arch(at="../ARCHITECTURE_GPU_SHARED_ROWS.md#q8-requant-byte-store")]
    def run {
        pleact_body()
    }
}

//! the E-series pre-step's finish on the template both discrete homes stamp (`GkPleFinish`): a workgroup a slice, the projection
//! rows arriving scaled (the router GEMV's `YSCALE`)
[cuda_dispatch(name = "ple_finish_cls", grid = "nslices", params = "nslices : int64")]
class CuPleFinish : GkPleFinish {
    [cuda_kernel(local_size_x = 256, name = "ple_finish_cls_cuda")]
    def run {
        finish_slice(gl_WorkGroupID.x)
    }
}

//! the conv front (`DnConvT` over the template every home stamps, `GkDnConv`)
[cuda_dispatch(name = "dn_conv_cls", grid = "wgs", params = "wgs : int64")]
class CuDnConv : DnConvT {
    [cuda_kernel(local_size_x = 256, name = "dn_conv_cls_cuda")]
    def run {
        dn_conv_body(gl_WorkGroupID.x, gl_LocalInvocationID.x)
    }
}

//! the window's scan (`DnScanT`)
[cuda_dispatch(name = "dn_scan_cls", grid = "wgs", params = "wgs : int64")]
class CuDnScan : DnScanT {
    typedef StateT = float

    [cuda_kernel(local_size_x = 128, name = "dn_scan_cls_cuda")]
    def run {
        dn_scan_body()
    }
}

//! the window's scan (`DnScanT`) over a state kept as halves
[cuda_dispatch(name = "dn_scan_st16_cls", grid = "wgs", params = "wgs : int64")]
class CuDnScanSt16 : DnScanT {
    typedef StateT = float16

    [cuda_kernel(local_size_x = 128, name = "dn_scan_st16_cls_cuda")]
    def run {
        dn_scan_body()
    }
}

let DNC_QS4 = uint(DN_MAX_DS / 8l) + 1u   //! a staged q / k / state row in 16-byte quads: `DN_MAX_DS / 8` halves-quads plus a pad quad, so ldmatrix's eight rows land on eight bank groups
let DNC_DB1 = uint(DN_MAX_DS / 32l)        //! the second state tile's first 16-row d block: half the largest head's blocks
let DNC_TS4 = 3u    //! a 16-wide pair matrix's row quads (T, P): two quads and a pad
let DNC_VS4 = 5u    //! a 32-wide pair matrix's row quads (delta / solved, solved-to-end): four quads and a pad
let DNC_LS = 17u    //! the lower matrix's row floats: sixteen and a pad
let DNC_REC_T = DN_CHUNK_C * DNC_TS4   //! a (chunk, head) record's quads a pair matrix: T's pairs, T's residues, P's pairs, P's residues
let DNC_REC_Q = 4u * DNC_REC_T + 3u * DN_CHUNK_C / 4u   //! ... and its quads in all: the four matrices, then the prefix, its exp and the beta as floats

[ |> template_struct_instance]
class template DnScanChunkCuT {
    @ssbo @binding = 0 @readonly conv : array<float>     //! the conv output rows (position-major: q | k | v)
    @ssbo @binding = 0 @readonly @role = "alias" conv4 : array<float4>
    @ssbo @binding = 1 state : array<StateT>             //! the persistent per-head state [nvh][ds][ds], in the stamp's element type
    @ssbo @binding = 2 @readonly smalls : array<float>   //! raw beta/g rows, a/dt per head (push offsets)
    @ssbo @binding = 3 orows : array<float>              //! the raw o rows at o_off
    @ssbo @binding = 4 @readonly caps : array<uint>      //! the window's capture records
    @ssbo @binding = 5 capst : array<StateT>             //! the checkpoint rows (`snap_dev`): a capture's state lands at its row's base plus the layer's
    @template_constant PRE : bool = false   //!< the chunks' state-free work is made ahead for the whole part (`dn_chunk_intra_body`, a workgroup a (chunk, head)) and the scan reads it: no gate, Gram or solve inside the chain
    @ssbo @binding = 6 @template_gate = PRE pre4 : array<uint4>   //! a record a (chunk, head): `DNC_REC_Q` quads
    @ssbo @binding = 6 @role = "alias" @template_gate = PRE pref : array<float>
    @kargs pa : DnScanArgs
    @workgroup qhi : uint4[int(DN_CHUNK_C) * int(DNC_QS4)]   //! the chunk's q rows as f16 pairs, [t][d], and their residues
    @workgroup qlo : uint4[int(DN_CHUNK_C) * int(DNC_QS4)]
    @workgroup khi : uint4[int(DN_CHUNK_C) * int(DNC_QS4)]   //! ... the k rows: the Gram products' B operand plain, the update's through the transposing load
    @workgroup klo : uint4[int(DN_CHUNK_C) * int(DNC_QS4)]
    @workgroup shi : uint4[int(DNC_V) * int(DNC_QS4)]        //! the state slice transposed, [v][d], as pairs: the K S and Q S products' B operand
    @workgroup slo : uint4[int(DNC_V) * int(DNC_QS4)]
    @workgroup dhi : uint4[int(DN_CHUNK_C) * int(DNC_VS4)]   //! delta, then solved, [t][v]: a B operand through the transposing load
    @workgroup dlo : uint4[int(DN_CHUNK_C) * int(DNC_VS4)]
    @workgroup ghi : uint4[int(DN_CHUNK_C) * int(DNC_VS4)]   //! solved x decay-to-end, [t][v]: the update's A operand through the transposing load
    @workgroup glo : uint4[int(DN_CHUNK_C) * int(DNC_VS4)]
    @workgroup thi : uint4[int(DN_CHUNK_C) * int(DNC_TS4)]   //! T = (I + beta A)^-1, [t][t']
    @workgroup tlo : uint4[int(DN_CHUNK_C) * int(DNC_TS4)]
    @workgroup phi : uint4[int(DN_CHUNK_C) * int(DNC_TS4)]   //! P = lower(Q K^T decay), [t][t']
    @workgroup plo : uint4[int(DN_CHUNK_C) * int(DNC_TS4)]
    @workgroup lower : float[int(DN_CHUNK_C) * int(DNC_LS)]   //! beta A strictly below the diagonal: the solve's f32 operand
    @workgroup prefix : float[int(DN_CHUNK_C)]
    @workgroup egs : float[int(DN_CHUNK_C)]
    @workgroup bts : float[int(DN_CHUNK_C)]

    //! eight floats as a quad of f16 pairs and the quad of their residues (`split_pair` four times)
    def split8(a, b : float4; var lo : uint4&) : uint4 {
        let p0 = split_pair(a.xy)
        let p1 = split_pair(a.zw)
        let p2 = split_pair(b.xy)
        let p3 = split_pair(b.zw)
        lo = uint4(p0.y, p1.y, p2.y, p3.y)
        return uint4(p0.x, p1.x, p2.x, p3.x)
    }

    //! a pair word, its residue word through the reference
    def split2(v : float2; var lo : uint&) : uint {
        let p = split_pair(v)
        lo = p.y
        return p.x
    }

    //! the chunk at `cs`'s rows into registers: a thread eight consecutive q and k values (`pq` / `pk`), subgroup 7's first sixteen
    //! lanes the raw gate and beta; a row past the window reads zero
    [spirv_inline]
    def fetch_chunk(cs, h : uint; gates : bool; var pq, pk : float4[2]; var pg, pb : float&) {
        let tid = gl_LocalInvocationID.x
        let lane = tid & 31u
        let sg = tid >> 5u
        let ds = pa.ds
        let dq = ds / 8u
        let kh = h % pa.nkh
        let cbase = pa.row0 * pa.cd
        {
            let t = tid / dq
            let d = (tid % dq) * 8u
            let on = tid < DN_CHUNK_C * dq && cs + t < pa.npos
            let crow = cbase + (cs + t) * pa.cd
            let q4 = (crow + kh * ds + d) / 4u
            let k4 = (crow + pa.kd + kh * ds + d) / 4u
            pq[0] = on ? conv4[q4] : float4(0.0)
            pq[1] = on ? conv4[q4 + 1u] : float4(0.0)
            pk[0] = on ? conv4[k4] : float4(0.0)
            pk[1] = on ? conv4[k4 + 1u] : float4(0.0)
        }
        if (gates && sg == 7u && lane < DN_CHUNK_C) {
            let on = cs + lane < pa.npos
            pg = on ? smalls[pa.g_off + (pa.row0 + cs + lane) * pa.nvh + h] : 0.0
            pb = on ? smalls[pa.beta_off + (pa.row0 + cs + lane) * pa.nvh + h] : 0.0
        }
    }

    //! the part's chunk `ri`'s record into registers (`PRE`): subgroup 7's first sixteen lanes the prefix, its exp and the beta,
    //! the first `4 x DNC_REC_T` threads a quad each of T's and P's pairs; a chunk past the part (`on` false) reads zero
    [spirv_inline]
    def fetch_pre(ri, h : uint; on : bool; var pg, pb, pe : float&; var pt : uint4&) {
        static_if (PRE) {
            let tid = gl_LocalInvocationID.x
            let rb = (ri * pa.nvh + h) * DNC_REC_Q
            if (tid < 4u * DNC_REC_T) {
                pt = on ? pre4[rb + tid] : uint4(0u)
            }
            if ((tid >> 5u) == 7u && (tid & 31u) < DN_CHUNK_C) {
                let fb = (rb + 4u * DNC_REC_T) * 4u + (tid & 31u)
                pg = on ? pref[fb] : 0.0
                pe = on ? pref[fb + DN_CHUNK_C] : 0.0
                pb = on ? pref[fb + 2u * DN_CHUNK_C] : 0.0
            }
        }
    }

    //! a (chunk, head)'s state-free work, a workgroup each over the whole part (`PRE`): the gates' prefix, the lower matrix
    //! beta K K^T under the decays, its inverse T and the query-key triangle P, written as the record the scan reads
    [spirv_inline]
    def dn_chunk_intra_body {   // nolint:STYLE037,STYLE038 - the scan's own phases, lifted out of its chain
        static_if (PRE) {
            let QS4 = DNC_QS4
            let LS = DNC_LS
            let ds = pa.ds
            let dq = ds / 8u
            let nblk = ds / 16u
            let chunk = gl_WorkGroupID.x / pa.nvh
            let h = gl_WorkGroupID.x - chunk * pa.nvh
            var c0 = 0u
            var valid = 0u
            {   // the scan's own cuts: sixteen rows a chunk from the part's start and from each capture row
                var left = chunk
                var start = 0u
                var found = false
                while (!found && start < pa.npos) {
                    var next = pa.npos
                    var ci = 0u
                    while (ci < pa.cap_n) {
                        let cr = caps[pa.cap_rec + ci * 2u]
                        if (cr > start && cr < next) {
                            next = cr
                        }
                        ci++
                    }
                    let n = (next - start + DN_CHUNK_C - 1u) / DN_CHUNK_C
                    if (left < n) {
                        c0 = start + left * DN_CHUNK_C
                        valid = min(DN_CHUNK_C, next - c0)
                        found = true
                    } else {
                        left -= n
                        start = next
                    }
                }
            }
            let tid = gl_LocalInvocationID.x
            let sg = tid >> 5u
            let lane = tid & 31u
            let mt = int(lane >> 3u)
            let mr = int(lane & 7u)
            let aa = smalls[pa.a_off + h]
            let dtb = smalls[pa.dt_off + h]
            var pq, pk : float4[2]
            var pg = 0.0
            var pb = 0.0
            fetch_chunk(c0, h, true, pq, pk, pg, pb)
            if (tid < DN_CHUNK_C * dq) {
                let on = tid / dq < valid
                let z = float4(0.0)
                let at = (tid / dq) * QS4 + tid % dq
                var lo : uint4
                qhi[at] = split8(on ? pq[0] : z, on ? pq[1] : z, lo)
                qlo[at] = lo
                khi[at] = split8(on ? pk[0] : z, on ? pk[1] : z, lo)
                klo[at] = lo
            }
            if (sg == 7u) {
                var g = lane < valid ? aa * softplus(pg + dtb) : 0.0
                for [unroll] (s in range(4)) {
                    let off = 1u << uint(s)
                    let up = subgroupShuffle(g, lane >= off ? lane - off : lane)
                    if (lane >= off) {
                        g += up
                    }
                }
                if (lane < DN_CHUNK_C) {
                    prefix[lane] = g
                    egs[lane] = exp(g)
                    bts[lane] = lane < valid ? sigmoid_f32(pb) : 0.0
                }
            }
            barrier()
            if (sg == 4u || sg == 5u) {   // K K^T and Q K^T, as the scan's subgroups 4 and 5 run them
                var acc : coopmatAcc_f32_16x16
                let aa0 = (mr + 8 * (mt & 1)) * int(QS4) + (mt >> 1)
                let bb0 = (mr + 8 * (mt >> 1)) * int(QS4) + (mt & 1)
                for (ks in range(int(nblk))) {
                    var a0, a1 : coopmatA_f16_16x16
                    var b0, b1 : coopmatB_f16_16x16
                    if (sg == 4u) {
                        ldmatrix(a0, unsafe(addr(khi[aa0 + ks * 2])))
                        ldmatrix(a1, unsafe(addr(klo[aa0 + ks * 2])))
                    } else {
                        ldmatrix(a0, unsafe(addr(qhi[aa0 + ks * 2])))
                        ldmatrix(a1, unsafe(addr(qlo[aa0 + ks * 2])))
                    }
                    ldmatrix(b0, unsafe(addr(khi[bb0 + ks * 2])))
                    ldmatrix(b1, unsafe(addr(klo[bb0 + ks * 2])))
                    acc = coopmatMulAdd(a1, b0, acc)
                    acc = coopmatMulAdd(a0, b1, acc)
                    acc = coopmatMulAdd(a0, b0, acc)
                }
                if (sg == 4u) {
                    for [unroll] (e in range(8)) {
                        let r = mma_acc_row(lane, e)
                        let c = mma_acc_col(lane, e)
                        lower[r * LS + c] = (c < r && r < valid) ? bts[r] * mma_acc_get(acc, e) * exp(prefix[r] - prefix[c]) : 0.0
                    }
                } else {
                    for [unroll] (i in range(4)) {
                        let e = i * 2
                        let r = mma_acc_row(lane, e)
                        let c = mma_acc_col(lane, e)
                        let p0 = (c <= r && r < valid) ? mma_acc_get(acc, e) * exp(prefix[r] - prefix[c]) : 0.0
                        let p1 = (c + 1u <= r && r < valid) ? mma_acc_get(acc, e + 1) * exp(prefix[r] - prefix[c + 1u]) : 0.0
                        var lo = 0u
                        let hi = split2(float2(p0, p1), lo)
                        phi[pair_at(r, c)][pair_word(c)] = hi
                        plo[pair_at(r, c)][pair_word(c)] = lo
                    }
                }
            }
            barrier()
            {   // T = (I + beta A)^-1, the scan's own walk
                let half = lane >> 4u
                let col = lane & 15u
                let ru = sg * 2u + half
                var x = col == ru ? 1.0 : (col < ru ? -lower[ru * LS + col] : 0.0)
                for [unroll] (i in range(15)) {
                    let pu = 15u - uint(i)
                    let xp = subgroupShuffle(x, half * 16u + pu)
                    if (pu < ru && col < pu) {
                        x -= xp * lower[pu * LS + col]
                    }
                }
                let xn = subgroupShuffle(x, half * 16u + ((col + 1u) & 15u))
                if ((col & 1u) == 0u) {
                    let tp = split_pair(float2(x, xn))
                    thi[pair_at(ru, col)][pair_word(col)] = tp.x
                    tlo[pair_at(ru, col)][pair_word(col)] = tp.y
                }
            }
            barrier()
            let rb = gl_WorkGroupID.x * DNC_REC_Q
            if (tid < DNC_REC_T) {
                pre4[rb + tid] = thi[tid]
                pre4[rb + DNC_REC_T + tid] = tlo[tid]
                pre4[rb + 2u * DNC_REC_T + tid] = phi[tid]
                pre4[rb + 3u * DNC_REC_T + tid] = plo[tid]
            }
            if (tid < DN_CHUNK_C) {
                let fb = (rb + 4u * DNC_REC_T) * 4u + tid
                pref[fb] = prefix[tid]
                pref[fb + DN_CHUNK_C] = egs[tid]
                pref[fb + 2u * DN_CHUNK_C] = bts[tid]
            }
        }
    }

    //! the chunk at `cs`'s v values at the lane's K S elements of its subgroup's 16-column half (subgroups 0 and 1), zero past the window
    [spirv_inline]
    def fetch_v(cs : uint; var pv : float[8]) {
        let tid = gl_LocalInvocationID.x
        let lane = tid & 31u
        let sg = tid >> 5u
        let ds = pa.ds
        let nsl = ds / DNC_V
        let h = gl_WorkGroupID.x / nsl
        let v0 = (gl_WorkGroupID.x % nsl) * DNC_V
        let cbase = pa.row0 * pa.cd
        for [unroll] (e in range(8)) {
            let t = mma_acc_row(lane, e)
            pv[e] = cs + t < pa.npos ? conv[cbase + (cs + t) * pa.cd + 2u * pa.kd + h * ds + v0 + sg * 16u + mma_acc_col(lane, e)] : 0.0
        }
    }

    //! the pair word of columns `c`, `c + 1` (`c` even) in row `r` of a `[t][16]` pair matrix (quad stride `DNC_TS4`) or a `[t][32]` one (`DNC_VS4`)
    def pair_at(r, c : uint) : uint => r * DNC_TS4 + c / 8u
    def pair_at_v(r, c : uint) : uint => r * DNC_VS4 + c / 8u
    def pair_word(c : uint) : int => int((c / 2u) & 3u)

    [spirv_inline, arch(at="../ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md#cuda-asymmetries")]
    def dn_scan_chunk_cu_body {   // nolint:STYLE037,STYLE038 - the chunk pipeline's barrier-coupled phases
        let QS4 = DNC_QS4
        let TS4 = DNC_TS4
        let LS = DNC_LS
        let VS4 = DNC_VS4
        let ds = pa.ds
        let dq = ds / 8u                  // a row's live quads
        let nblk = ds / 16u               // the state's d-blocks, one tile each
        let nsl = ds / DNC_V
        let h = gl_WorkGroupID.x / nsl
        let v0 = (gl_WorkGroupID.x % nsl) * DNC_V
        let tid = gl_LocalInvocationID.x
        let sg = tid >> 5u
        let lane = tid & 31u
        let mt = int(lane >> 3u)
        let mr = int(lane & 7u)
        let aa = smalls[pa.a_off + h]
        let dtb = smalls[pa.dt_off + h]
        let sbase = pa.region_state_base + h * ds * ds + v0
        let vh = sg & 1u                  // the subgroup's 16-column half of the slice
        let db0 = sg >> 1u
        let db1 = db0 + DNC_DB1
        let has0 = db0 < nblk
        let has1 = db1 < nblk
        var st0, st1 : coopmatAcc_f32_16x16   // the subgroup's state tiles, [v][d] for its half and d-blocks, the lane's elements off the state's [d][v] rows
        for [unroll] (e in range(8)) {
            let v = vh * 16u + mma_acc_row(lane, e)
            let d = db0 * 16u + mma_acc_col(lane, e)
            if (has0) {
                mma_acc_set(st0, e, float(state[sbase + d * ds + v]))   // nolint:PERF020,LINT019 - StateT widens on load; a no-op on the f32 stamps alone
            }
            if (has1) {
                mma_acc_set(st1, e, float(state[sbase + (d + DNC_DB1 * 16u) * ds + v]))   // nolint:PERF020,LINT019 - StateT widens on load; a no-op on the f32 stamps alone
            }
        }
        var pq, pk : float4[2]
        var pv : float[8]
        var pg = 0.0
        var pb = 0.0
        var pe = 0.0            // `PRE`: the chunk's decays' exp, beside its prefix in `pg` and its beta in `pb`
        var pt = uint4(0u)      // ... and the thread's quad of T's and P's pairs
        fetch_chunk(0u, h, !PRE, pq, pk, pg, pb)
        fetch_pre(0u, h, pa.npos > 0u, pg, pb, pe, pt)
        var ri = 0u             // ... the chunk's record
        if (sg < 2u) {
            fetch_v(0u, pv)
        }
        var base : coopmatAcc_f32_16x16   // subgroups 2 and 3: decay Q S of their half, the o rows' first term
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
            barrier()   // the last chunk's readers of the staged pairs are done
            // the q and k rows as pairs (zero past `valid`), the state tiles as [v][d] pairs, and on subgroup 7 the gates: the log decay's inclusive prefix (held past `valid`), its exp, the beta
            if (tid < DN_CHUNK_C * dq) {
                let on = tid / dq < valid
                let z = float4(0.0)
                let at = (tid / dq) * QS4 + tid % dq
                var lo : uint4
                qhi[at] = split8(on ? pq[0] : z, on ? pq[1] : z, lo)
                qlo[at] = lo
                khi[at] = split8(on ? pk[0] : z, on ? pk[1] : z, lo)
                klo[at] = lo
            }
            for [unroll] (i in range(4)) {
                let e = i * 2
                let v = vh * 16u + mma_acc_row(lane, e)
                let c = db0 * 16u + mma_acc_col(lane, e)
                var lo = 0u
                if (has0) {
                    let hi = split2(float2(mma_acc_get(st0, e), mma_acc_get(st0, e + 1)), lo)
                    shi[v * QS4 + c / 8u][pair_word(c)] = hi
                    slo[v * QS4 + c / 8u][pair_word(c)] = lo
                }
                if (has1) {
                    let hi1 = split2(float2(mma_acc_get(st1, e), mma_acc_get(st1, e + 1)), lo)
                    shi[v * QS4 + c / 8u + DNC_DB1 * 2u][pair_word(c)] = hi1
                    slo[v * QS4 + c / 8u + DNC_DB1 * 2u][pair_word(c)] = lo
                }
            }
            static_if (PRE) {   // the chunk's record off the registers: the gates, T's and P's pairs
                if (sg == 7u && lane < DN_CHUNK_C) {
                    prefix[lane] = pg
                    egs[lane] = pe
                    bts[lane] = pb
                }
                if (tid < DNC_REC_T) {
                    thi[tid] = pt
                } elif (tid < 2u * DNC_REC_T) {
                    tlo[tid - DNC_REC_T] = pt
                } elif (tid < 3u * DNC_REC_T) {
                    phi[tid - 2u * DNC_REC_T] = pt
                } elif (tid < 4u * DNC_REC_T) {
                    plo[tid - 3u * DNC_REC_T] = pt
                }
            } else {
                if (sg == 7u) {
                    var g = lane < valid ? aa * softplus(pg + dtb) : 0.0
                    for [unroll] (s in range(4)) {
                        let off = 1u << uint(s)
                        let up = subgroupShuffle(g, lane >= off ? lane - off : lane)
                        if (lane >= off) {
                            g += up
                        }
                    }
                    if (lane < DN_CHUNK_C) {
                        prefix[lane] = g
                        egs[lane] = exp(g)
                        bts[lane] = lane < valid ? sigmoid_f32(pb) : 0.0
                    }
                }
            }
            fetch_chunk(c0 + valid, h, !PRE, pq, pk, pg, pb)
            fetch_pre(ri + 1u, h, c0 + valid < pa.npos, pg, pb, pe, pt)
            barrier()
            // the six products, one a subgroup: K S and Q S over ds a half each (0-3), K K^T (4), Q K^T (5), each epilogue off the lane elements
            if (sg < (PRE ? 4u : 6u)) {
                var acc : coopmatAcc_f32_16x16
                let a_is_k = sg < 2u || sg == 4u
                let b_is_s = sg < 4u
                let bn0 = b_is_s ? int(vh) * 16 : 0
                let aa0 = (mr + 8 * (mt & 1)) * int(QS4) + (mt >> 1)
                let bb0 = (bn0 + mr + 8 * (mt >> 1)) * int(QS4) + (mt & 1)
                if (nblk == 8u) {   // the 128-wide head on a constant trip count: the steps' loads scheduled across the chain
                    for [unroll] (ks in range(8)) {
                        var a0, a1 : coopmatA_f16_16x16
                        var b0, b1 : coopmatB_f16_16x16
                        if (a_is_k) {
                            ldmatrix(a0, unsafe(addr(khi[aa0 + ks * 2])))
                            ldmatrix(a1, unsafe(addr(klo[aa0 + ks * 2])))
                        } else {
                            ldmatrix(a0, unsafe(addr(qhi[aa0 + ks * 2])))
                            ldmatrix(a1, unsafe(addr(qlo[aa0 + ks * 2])))
                        }
                        if (b_is_s) {
                            ldmatrix(b0, unsafe(addr(shi[bb0 + ks * 2])))
                            ldmatrix(b1, unsafe(addr(slo[bb0 + ks * 2])))
                        } else {
                            ldmatrix(b0, unsafe(addr(khi[bb0 + ks * 2])))
                            ldmatrix(b1, unsafe(addr(klo[bb0 + ks * 2])))
                        }
                        acc = coopmatMulAdd(a1, b0, acc)
                        acc = coopmatMulAdd(a0, b1, acc)
                        acc = coopmatMulAdd(a0, b0, acc)
                    }
                } else {
                    for (ks in range(int(nblk))) {
                        var a0, a1 : coopmatA_f16_16x16
                        var b0, b1 : coopmatB_f16_16x16
                        if (a_is_k) {
                            ldmatrix(a0, unsafe(addr(khi[aa0 + ks * 2])))
                            ldmatrix(a1, unsafe(addr(klo[aa0 + ks * 2])))
                        } else {
                            ldmatrix(a0, unsafe(addr(qhi[aa0 + ks * 2])))
                            ldmatrix(a1, unsafe(addr(qlo[aa0 + ks * 2])))
                        }
                        if (b_is_s) {
                            ldmatrix(b0, unsafe(addr(shi[bb0 + ks * 2])))
                            ldmatrix(b1, unsafe(addr(slo[bb0 + ks * 2])))
                        } else {
                            ldmatrix(b0, unsafe(addr(khi[bb0 + ks * 2])))
                            ldmatrix(b1, unsafe(addr(klo[bb0 + ks * 2])))
                        }
                        acc = coopmatMulAdd(a1, b0, acc)
                        acc = coopmatMulAdd(a0, b1, acc)
                        acc = coopmatMulAdd(a0, b0, acc)
                    }
                }
                if (sg < 2u) {
                    for [unroll] (i in range(4)) {
                        let e = i * 2
                        let t = mma_acc_row(lane, e)
                        let v = vh * 16u + mma_acc_col(lane, e)
                        let d0 = bts[t] * (pv[e] - egs[t] * mma_acc_get(acc, e))
                        let d1 = bts[t] * (pv[e + 1] - egs[t] * mma_acc_get(acc, e + 1))
                        var lo = 0u
                        let hi = split2(float2(d0, d1), lo)
                        dhi[pair_at_v(t, v)][pair_word(v)] = hi
                        dlo[pair_at_v(t, v)][pair_word(v)] = lo
                    }
                    fetch_v(c0 + valid, pv)   // the next chunk's v, its latency under the solve
                } elif (sg < 4u) {
                    for [unroll] (e in range(8)) {
                        mma_acc_set(base, e, egs[mma_acc_row(lane, e)] * mma_acc_get(acc, e))
                    }
                } elif (sg == 4u) {
                    for [unroll] (e in range(8)) {
                        let r = mma_acc_row(lane, e)
                        let c = mma_acc_col(lane, e)
                        lower[r * LS + c] = (c < r && r < valid) ? bts[r] * mma_acc_get(acc, e) * exp(prefix[r] - prefix[c]) : 0.0
                    }
                } else {
                    for [unroll] (i in range(4)) {
                        let e = i * 2
                        let r = mma_acc_row(lane, e)
                        let c = mma_acc_col(lane, e)
                        let p0 = (c <= r && r < valid) ? mma_acc_get(acc, e) * exp(prefix[r] - prefix[c]) : 0.0
                        let p1 = (c + 1u <= r && r < valid) ? mma_acc_get(acc, e + 1) * exp(prefix[r] - prefix[c + 1u]) : 0.0
                        var lo = 0u
                        let hi = split2(float2(p0, p1), lo)
                        phi[pair_at(r, c)][pair_word(c)] = hi
                        plo[pair_at(r, c)][pair_word(c)] = lo
                    }
                }
            }
            static_if (!PRE) {
                barrier()
                // T = (I + beta A)^-1, a row a lane half and a lane a column: the fifteen pivots walked on every lane under a predicate, so the shuffle chain stays converged
                {
                    let half = lane >> 4u
                    let col = lane & 15u
                    let ru = sg * 2u + half
                    var x = col == ru ? 1.0 : (col < ru ? -lower[ru * LS + col] : 0.0)
                    for [unroll] (i in range(15)) {
                        let pu = 15u - uint(i)
                        let xp = subgroupShuffle(x, half * 16u + pu)
                        if (pu < ru && col < pu) {
                            x -= xp * lower[pu * LS + col]
                        }
                    }
                    let xn = subgroupShuffle(x, half * 16u + ((col + 1u) & 15u))
                    if ((col & 1u) == 0u) {
                        let tp = split_pair(float2(x, xn))
                        thi[pair_at(ru, col)][pair_word(col)] = tp.x
                        tlo[pair_at(ru, col)][pair_word(col)] = tp.y
                    }
                }
            }
            barrier()
            // solved = T delta ([t][v]) over delta's pairs a half (subgroups 0, 1), and scaled to the chunk's end for the state update
            if (sg < 2u) {
                var acc : coopmatAcc_f32_16x16
                var a0, a1 : coopmatA_f16_16x16
                var b0, b1 : coopmatB_f16_16x16
                let aat = (mr + 8 * (mt & 1)) * int(TS4) + (mt >> 1)
                let bat = (mr + 8 * (mt & 1)) * int(VS4) + int(vh) * 2 + (mt >> 1)   // the [t'][v] rows as B's k rows, the half's columns
                ldmatrix(a0, unsafe(addr(thi[aat])))
                ldmatrix(a1, unsafe(addr(tlo[aat])))
                ldmatrix_trans(b0, unsafe(addr(dhi[bat])))
                ldmatrix_trans(b1, unsafe(addr(dlo[bat])))
                acc = coopmatMulAdd(a1, b0, acc)
                acc = coopmatMulAdd(a0, b1, acc)
                acc = coopmatMulAdd(a0, b0, acc)
                let gend = prefix[valid - 1u]
                for [unroll] (i in range(4)) {
                    let e = i * 2
                    let t = mma_acc_row(lane, e)
                    let v = vh * 16u + mma_acc_col(lane, e)
                    let s0 = mma_acc_get(acc, e)
                    let s1 = mma_acc_get(acc, e + 1)
                    var lo = 0u
                    let hi = split2(float2(s0, s1), lo)
                    dhi[pair_at_v(t, v)][pair_word(v)] = hi
                    dlo[pair_at_v(t, v)][pair_word(v)] = lo
                    let sc = exp(gend - prefix[t])
                    let ghi_w = split2(float2(s0 * sc, s1 * sc), lo)
                    ghi[pair_at_v(t, v)][pair_word(v)] = ghi_w
                    glo[pair_at_v(t, v)][pair_word(v)] = lo
                }
            }
            barrier()
            // o = decay Q S + P solved a half (subgroups 2, 3); every subgroup's state tiles decayed and advanced by (solved decay-to-end)^T K
            if (sg == 2u || sg == 3u) {
                var acc : coopmatAcc_f32_16x16
                var a0, a1 : coopmatA_f16_16x16
                var b0, b1 : coopmatB_f16_16x16
                let aat = (mr + 8 * (mt & 1)) * int(TS4) + (mt >> 1)
                let bat = (mr + 8 * (mt & 1)) * int(VS4) + int(vh) * 2 + (mt >> 1)
                ldmatrix(a0, unsafe(addr(phi[aat])))
                ldmatrix(a1, unsafe(addr(plo[aat])))
                ldmatrix_trans(b0, unsafe(addr(dhi[bat])))
                ldmatrix_trans(b1, unsafe(addr(dlo[bat])))
                acc = coopmatMulAdd(a1, b0, acc)
                acc = coopmatMulAdd(a0, b1, acc)
                acc = coopmatMulAdd(a0, b0, acc)
                for [unroll] (e in range(8)) {
                    let t = mma_acc_row(lane, e)
                    if (t < valid) {
                        orows[pa.o_off + (pa.row0 + c0 + t) * pa.di + h * ds + v0 + vh * 16u + mma_acc_col(lane, e)] = mma_acc_get(base, e) + mma_acc_get(acc, e)
                    }
                }
            }
            if (has0) {
                let gend = egs[valid - 1u]
                let gv = float4(gend, gend, gend, gend)
                var a0, a1 : coopmatA_f16_16x16
                let aat = (mr + 8 * (mt >> 1)) * int(VS4) + int(vh) * 2 + (mt & 1)   // the [t][v] rows as A's k rows: (solved decay-to-end)^T, the half's columns
                ldmatrix_trans(a0, unsafe(addr(ghi[aat])))
                ldmatrix_trans(a1, unsafe(addr(glo[aat])))
                var b0, b1 : coopmatB_f16_16x16
                let bat0 = (mr + 8 * (mt & 1)) * int(QS4) + int(db0) * 2 + (mt >> 1)   // the k rows [t][d] as B's k rows, the d-block
                ldmatrix_trans(b0, unsafe(addr(khi[bat0])))
                ldmatrix_trans(b1, unsafe(addr(klo[bat0])))
                mma_scale_cols(st0, gv)
                st0 = coopmatMulAdd(a1, b0, st0)
                st0 = coopmatMulAdd(a0, b1, st0)
                st0 = coopmatMulAdd(a0, b0, st0)
                if (has1) {
                    ldmatrix_trans(b0, unsafe(addr(khi[bat0 + 8])))
                    ldmatrix_trans(b1, unsafe(addr(klo[bat0 + 8])))
                    mma_scale_cols(st1, gv)
                    st1 = coopmatMulAdd(a1, b0, st1)
                    st1 = coopmatMulAdd(a0, b1, st1)
                    st1 = coopmatMulAdd(a0, b0, st1)
                }
            }
            ci = 0u
            while (ci < pa.cap_n) {   // the checkpoint after this chunk's last row, in the state's own [d][v] layout
                let rec = pa.cap_rec + ci * 2u
                if (caps[rec] == c0 + valid) {
                    let cb = dn_cap_row_base(caps[rec + 1u], typeinfo sizeof(type<StateT>) == 2) + pa.cap_state_off + h * ds * ds + v0
                    for [unroll] (e in range(8)) {
                        let v = vh * 16u + mma_acc_row(lane, e)
                        let d = db0 * 16u + mma_acc_col(lane, e)
                        if (has0) {
                            capst[cb + d * ds + v] = StateT(mma_acc_get(st0, e))   // nolint:PERF020,LINT019 - StateT narrows on store; the identity on the f32 stamps alone
                        }
                        if (has1) {
                            capst[cb + (d + DNC_DB1 * 16u) * ds + v] = StateT(mma_acc_get(st1, e))   // nolint:PERF020,LINT019 - StateT narrows on store; the identity on the f32 stamps alone
                        }
                    }
                }
                ci++
            }
            c0 += valid
            ri++
        }
        for [unroll] (e in range(8)) {
            let v = vh * 16u + mma_acc_row(lane, e)
            let d = db0 * 16u + mma_acc_col(lane, e)
            if (has0 && pa.no_state == 0u) {
                state[sbase + d * ds + v] = StateT(mma_acc_get(st0, e))   // nolint:PERF020,LINT019 - StateT narrows on store; the identity on the f32 stamps alone
            }
            if (has1 && pa.no_state == 0u) {
                state[sbase + (d + DNC_DB1 * 16u) * ds + v] = StateT(mma_acc_get(st1, e))   // nolint:PERF020,LINT019 - StateT narrows on store; the identity on the f32 stamps alone
            }
        }
    }
}

//! the chunks' state-free work of a window part, a workgroup a (chunk, head) (`DnScanChunkCuT` under `PRE`, `dn_chunk_intra_body`);
//! it reads no state, so the one stamp serves a state of either element type
[cuda_dispatch(name = "dn_chunk_intra_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDnChunkIntra : DnScanChunkCuT {
    typedef StateT = float
    override PRE = true

    [cuda_kernel(local_size_x = 256, name = "dn_chunk_intra_cls_cuda")]
    def run {
        dn_chunk_intra_body()
    }
}

//! ... and the scan that reads its records: no gate, Gram or solve inside the chain
[cuda_dispatch(name = "dn_scan_chunk_pre_cls", grid = "wgs", params = "wgs : int64")]
class CuDnScanChunkPre : DnScanChunkCuT {
    typedef StateT = float
    override PRE = true

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "dn_scan_chunk_pre_cls_cuda")]
    def run {
        dn_scan_chunk_cu_body()
    }
}

//! `CuDnScanChunkPre` over a state kept as halves (`DnScanChunkCuT`, `StateT` float16)
[cuda_dispatch(name = "dn_scan_chunk_pre_st16_cls", grid = "wgs", params = "wgs : int64")]
class CuDnScanChunkPreSt16 : DnScanChunkCuT {
    typedef StateT = float16
    override PRE = true

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "dn_scan_chunk_pre_st16_cls_cuda")]
    def run {
        dn_scan_chunk_cu_body()
    }
}

//! the window's chunked scan on the tensor cores (`DnScanChunkCuT`, this home's intrinsics form of the shared `DnScanChunkT`)
[cuda_dispatch(name = "dn_scan_chunk_cls", grid = "wgs", params = "wgs : int64")]
class CuDnScanChunk : DnScanChunkCuT {
    typedef StateT = float

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "dn_scan_chunk_cls_cuda")]
    def run {
        dn_scan_chunk_cu_body()
    }
}

//! `CuDnScanChunk` over a state kept as halves (`DnScanChunkCuT`, `StateT` float16)
[cuda_dispatch(name = "dn_scan_chunk_st16_cls", grid = "wgs", params = "wgs : int64")]
class CuDnScanChunkSt16 : DnScanChunkCuT {
    typedef StateT = float16

    [cuda_kernel(local_size_x = 256, min_blocks = 2, name = "dn_scan_chunk_st16_cls_cuda")]
    def run {
        dn_scan_chunk_cu_body()
    }
}

//! the gated out-norm (`DnScanP3T` over `GkDnGate`), silu and sigmoid out-gates
[cuda_dispatch(name = "dn_scan_p3_cls", kernel = "run", grid = "npos", params = "npos : int64")]
class CuDnScanP3 : DnScanP3T {
    [cuda_kernel(local_size_x = 256, name = "dn_scan_p3_cls_cuda")]
    def run {
        dn_gate_body()
    }
}

//! the gated out-norm's sigmoid out-gate stamp (`DnScanP3T`)
[cuda_dispatch(name = "dn_scan_p3_sig_cls", kernel = "run", grid = "npos", params = "npos : int64")]
class CuDnScanP3Sig : DnScanP3T {
    override ZSIG = true

    [cuda_kernel(local_size_x = 256, name = "dn_scan_p3_sig_cls_cuda")]
    def run {
        dn_gate_body()
    }
}

//! the window's conv ring hand-off (`DnTailRingT`)
[cuda_dispatch(name = "dn_tail_cls", grid = "wgs", params = "wgs : int64")]
class CuDnTail : DnTailRingT {
    [cuda_kernel(local_size_x = 256, name = "dn_tail_cls_cuda")]
    def run {
        tail_ring_body()
    }
}

//! a checkpoint capture's conv history into its checkpoint row (`DnCapTailT`)
[cuda_dispatch(name = "dn_cap_tail_cls", grid = "wgs", params = "wgs : int64")]
class CuDnCapTail : DnCapTailT {
    [cuda_kernel(local_size_x = 256, name = "dn_cap_tail_cls_cuda")]
    def run {
        cap_tail_body()
    }
}

//! the routed combine on the template both homes stamp (`GkMoeCombine`): a workgroup a position over its row; the hot expert pool's
//! hit rows added onto the host's sum under the slot window
[cuda_dispatch(name = "combine_cls", grid = "npos", params = "npos : int64")]
class CuMoeCombine : GkMoeCombine {
    [cuda_kernel(local_size_x = 256, name = "combine_cls_cuda")]
    def run {
        comb_body()
    }
}

//! the routed combine with every slot live (a step whose experts all ride the device): `TG` lanes a position stride its row,
//! the slots summed from zero four loads in flight - `GkMoeCombine` off the window
[ |> template_struct_instance]
class template MoeCombineWideCuT : GkMoeCombine {
    override WINDOW = false
    @template_constant TG : uint = 1024u   //!< the workgroup's lanes, the row loop's stride

    def comb_wide_body {
        var i = gl_LocalInvocationID.x
        while (i < pa.n) {
            comb_elem(gl_WorkGroupID.x, i)
            i += TG
        }
    }
}

[cuda_dispatch(name = "combine_wide_cls", grid = "npos", params = "npos : int64")]
class CuMoeCombineWide : MoeCombineWideCuT {
    [cuda_kernel(local_size_x = 1024, name = "combine_wide_cls_cuda")]
    def run {
        comb_wide_body()
    }
}

//! `GkMoeCombine`'s by-row form for the per-expert chain: a workgroup a window row, its weighted down row added onto its
//! position's accumulated row (the chain zeroes the accumulator at its first expert)
[cuda_dispatch(name = "combine_row_cls", grid = "rows", params = "rows : int64")]
class CuMoeCombineRow : GkMoeCombine {
    override GATHERED = false
    override BYROW = true

    [cuda_kernel(local_size_x = 256, name = "combine_row_cls_cuda"), arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-split")]
    def run {
        comb_body()
    }
}

//! the NextN head's eh_proj input rows, [a row ; b row] a row (`GkCat2`, the template both homes stamp)
[cuda_dispatch(name = "cat2_cls", grid = "wgs", params = "wgs : int64")]
class CuCat2 : GkCat2 {
    [cuda_kernel(local_size_x = 256, name = "cat2_cls_cuda")]
    def run {
        cat2_body()
    }
}

//! the wide residual's opening copies (`GkHcInit`, the template every home stamps)
[cuda_dispatch(name = "hc_init_cls", grid = "wgs", params = "wgs : int64"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC.md#hc-token-command")]
class CuHcInit : GkHcInit {
    [cuda_kernel(local_size_x = 256, name = "hc_init_cls_cuda")]
    def run {
        hc_init_body()
    }
}

struct HcNormInjArgs {
    dim : uint     //! a stream's width
    hc : uint      //! the residual streams, four at most
    woff : uint    //! the site's gamma rows in wn: stream c's at woff + c * dim
    ioff : uint    //! the site's scatter rows in winj: logit j's at ioff + j * hc * dim
    row0 : uint    //! the first wide row read; the normed rows and the logits land from row 0
    eps : float
}

//! whether a site's planes sit on whole float4 words for `HcNormInjCuT`: the streams, the gamma rows and the scatter rows
def hc_norm_inj_fits(dim, hc, woff, ioff : int64) : bool => hc >= 1l && hc <= 4l && dim % 4l == 0l && woff % 4l == 0l && ioff % 4l == 0l

//! a mixer site's grouped rms (`GkHcNorm`) and its scatter logits (the router GEMV over the normed streams) in one dispatch: a
//! workgroup a wide row, a lane the float4 words `TG` apart. Every stream's sum of squares comes off the slab, then the lane
//! norms its words, stores them and dots them against the site's scatter rows - the streams read once, two load waves a row
[ |> template_struct_instance]
class template HcNormInjCuT : GkWgReduce {
    @ssbo @binding = 0 @role = "read" res4 : array<float4>      //! the wide rows, [rows x hc x dim]
    @ssbo @binding = 1 @role = "write" xn4 : array<float4>      //! the normed streams, the same layout
    @ssbo @binding = 2 @role = "weight" wn4 : array<float4>     //! the gamma rows
    @ssbo @binding = 3 @role = "weight" winj4 : array<float4>   //! the scatter rows
    @ssbo @binding = 4 @role = "write" inj : array<float>       //! the logits, [rows x hc]
    @kargs pa : HcNormInjArgs
    @template_constant TG : uint = 1024u   //!< the workgroup's lanes: `part` holds four partials a subgroup, 32 subgroups

    def hc_norm_inj_body {   // nolint:STYLE038 - the two passes share the lane's words and the streams' inverse norms
        let row = gl_WorkGroupID.x
        let lane = gl_LocalInvocationID.x
        let wps = pa.dim / 4u
        let hcd4 = pa.hc * wps
        let src = (pa.row0 + row) * hcd4
        let dst = row * hcd4
        var s0 = 0.0
        var s1 = 0.0
        var s2 = 0.0
        var s3 = 0.0
        var w = lane
        while (w < hcd4) {
            let v = res4[src + w]
            let d = dot4_seq(v, v)
            let c = w / wps
            s0 += c == 0u ? d : 0.0
            s1 += c == 1u ? d : 0.0
            s2 += c == 2u ? d : 0.0
            s3 += c == 3u ? d : 0.0
            w += TG
        }
        s0 = gk_subgroup_add(s0)
        s1 = gk_subgroup_add(s1)
        s2 = gk_subgroup_add(s2)
        s3 = gk_subgroup_add(s3)
        if (gl_SubgroupInvocationID == 0u) {
            part[gl_SubgroupID * 4u] = s0
            part[gl_SubgroupID * 4u + 1u] = s1
            part[gl_SubgroupID * 4u + 2u] = s2
            part[gl_SubgroupID * 4u + 3u] = s3
        }
        barrier()
        var t0 = 0.0
        var t1 = 0.0
        var t2 = 0.0
        var t3 = 0.0
        var sgi = 0u
        while (sgi < gl_NumSubgroups) {
            t0 += part[sgi * 4u]
            t1 += part[sgi * 4u + 1u]
            t2 += part[sgi * 4u + 2u]
            t3 += part[sgi * 4u + 3u]
            sgi++
        }
        let i0 = rms_inv(t0 / float(pa.dim) + pa.eps, RSQRT)
        let i1 = rms_inv(t1 / float(pa.dim) + pa.eps, RSQRT)
        let i2 = rms_inv(t2 / float(pa.dim) + pa.eps, RSQRT)
        let i3 = rms_inv(t3 / float(pa.dim) + pa.eps, RSQRT)
        barrier()   // every lane holds the sums before the slab takes the logits' partials
        let wnb = pa.woff / 4u
        let ib = pa.ioff / 4u
        let j1 = min(1u, pa.hc - 1u) * hcd4   // a logit past the streams redots the last row: its loads ride along, never stored
        let j2 = min(2u, pa.hc - 1u) * hcd4
        let j3 = min(3u, pa.hc - 1u) * hcd4
        var a0 = 0.0
        var a1 = 0.0
        var a2 = 0.0
        var a3 = 0.0
        w = lane
        while (w < hcd4) {
            let c = w / wps
            let inv = c == 0u ? i0 : (c == 1u ? i1 : (c == 2u ? i2 : i3))
            let xv = (res4[src + w] * float4(inv)) * wn4[wnb + w]
            xn4[dst + w] = xv
            a0 += dot4_seq(winj4[ib + w], xv)
            a1 += dot4_seq(winj4[ib + j1 + w], xv)
            a2 += dot4_seq(winj4[ib + j2 + w], xv)
            a3 += dot4_seq(winj4[ib + j3 + w], xv)
            w += TG
        }
        a0 = gk_subgroup_add(a0)
        a1 = gk_subgroup_add(a1)
        a2 = gk_subgroup_add(a2)
        a3 = gk_subgroup_add(a3)
        if (gl_SubgroupInvocationID == 0u) {
            part[gl_SubgroupID * 4u] = a0
            part[gl_SubgroupID * 4u + 1u] = a1
            part[gl_SubgroupID * 4u + 2u] = a2
            part[gl_SubgroupID * 4u + 3u] = a3
        }
        barrier()
        if (lane < pa.hc) {   // lane j sums logit j
            var t = 0.0
            sgi = 0u
            while (sgi < gl_NumSubgroups) {
                t += part[sgi * 4u + lane]
                sgi++
            }
            inj[row * pa.hc + lane] = t
        }
    }
}

[cuda_dispatch(name = "hc_norm_inj_cls", grid = "wgs", params = "wgs : int64")]
class CuHcNormInj : HcNormInjCuT {
    [cuda_kernel(local_size_x = 1024, name = "hc_norm_inj_cls_cuda")]
    def run {
        hc_norm_inj_body()
    }
}

let HCSN_LANE_WORDS = 2   //! the float4 words of a wide row a lane of `HcScatNormQCuT` holds

struct HcScatNormArgs {
    dim : uint       //! a stream's width
    hc : uint        //! the residual streams, four at most
    woff : uint      //! the site's gamma rows in wn: stream c's at woff + c * dim
    ioff : uint      //! the site's scatter rows in winj: logit j's at ioff + j * hc * dim
    eps : float
    scat : uint      //! 1 = a block's output lands in the streams ahead of the norm, under the fields below (`GkHcCombArgs`'); 0 = the streams stand scattered
    moe_on : uint
    sh_on : uint
    gated : uint
    lstride : uint
}

//! whether a site's planes sit on the words `HcScatNormQCuT` holds: a wide row of `HCSN_LANE_WORDS` words a lane, whole Q8_0 blocks a stream
def hc_scat_norm_fits(dim, hc, woff, ioff : int64) : bool
    => hc >= 1l && hc <= 4l && hc * dim == 4l * 1024l * int64(HCSN_LANE_WORDS) && dim % 32l == 0l && woff % 4l == 0l && ioff % 4l == 0l

//! a window mixer site's whole read of the wide rows in one pass, a workgroup a wide row, a lane its `HCSN_LANE_WORDS` float4 words `TG` apart:
//! the landing block's output added under `scat` (`GkHcCombine`), the streams normed off the registers (`GkHcNorm`), each normed word
//! stored as half pairs and Q8_0 feed bytes and dotted into the scatter logits; the landing block's logits are read before the row's own land
[ |> template_struct_instance]
class template HcScatNormQCuT : GkQ8BlockStore {
    @ssbo @binding = 0 @role = "readwrite" res4 : array<float4>   //! the wide rows, [rows x hc x dim]
    @ssbo @binding = 1 @role = "write" xnh : array<uint>          //! the normed streams' half pairs, the same layout
    @ssbo @binding = 2 @role = "weight" wn4 : array<float4>       //! the gamma rows
    @ssbo @binding = 3 @role = "weight" winj4 : array<float4>     //! the scatter rows
    @ssbo @binding = 4 @role = "readwrite" inj : array<float>     //! the scatter logits, [rows x hc]
    @ssbo @binding = 5 @role = "read" outr4 : array<float4>       //! the landing block's output rows [rows x dim]
    @ssbo @binding = 6 @role = "read" acc4 : array<float4>        //! its routed sums [rows x dim], read under `moe_on`
    @ssbo @binding = 7 @role = "read" logits : array<float>       //! the router logits rows, read under `gated`
    @ssbo @binding = 8 @role = "write" outq : array<int8>         //! the normed streams' Q8_0 quants
    @ssbo @binding = 9 @role = "write" outs : array<float>        //! ... and block scales
    @kargs pa : HcScatNormArgs
    @template_constant TG : uint = 1024u   //!< the workgroup's lanes: `part` holds four partials a subgroup, 32 subgroups
    override OUT_Q8 = true

    def hc_scat_norm_body {   // nolint:STYLE038 - the scatter, the norm and the three stores share the lane's words and the streams' inverse norms
        let row = gl_WorkGroupID.x
        let lane = gl_LocalInvocationID.x
        let wps = pa.dim / 4u
        let hcd4 = pa.hc * wps
        let base = row * hcd4
        var gt = 1.0
        if (pa.scat != 0u && pa.moe_on != 0u && pa.gated != 0u) {
            gt = sigmoid_f32(logits[row * pa.lstride + pa.lstride - 1u])
        }
        var x : float4[HCSN_LANE_WORDS]
        var s0 = 0.0
        var s1 = 0.0
        var s2 = 0.0
        var s3 = 0.0
        for [unroll] (k in range(HCSN_LANE_WORDS)) {
            let w = lane + uint(k) * TG
            let c = w / wps
            var v = res4[base + w]
            if (pa.scat != 0u) {
                let o4 = row * wps + (w - c * wps)
                let wt = 2.0 / (1.0 + exp(-inj[row * pa.hc + c] / float(pa.hc)))
                var add = float4(0.0)
                if (pa.moe_on != 0u) {
                    add = acc4[o4] * float4(wt)
                    if (pa.sh_on != 0u) {
                        add = add + outr4[o4] * float4(gt * wt)
                    }
                } else {
                    add = outr4[o4] * float4(wt)
                }
                v = v + add
                res4[base + w] = v
            }
            x[k] = v
            let d = dot4_seq(v, v)
            s0 += c == 0u ? d : 0.0
            s1 += c == 1u ? d : 0.0
            s2 += c == 2u ? d : 0.0
            s3 += c == 3u ? d : 0.0
        }
        s0 = gk_subgroup_add(s0)
        s1 = gk_subgroup_add(s1)
        s2 = gk_subgroup_add(s2)
        s3 = gk_subgroup_add(s3)
        if (gl_SubgroupInvocationID == 0u) {
            part[gl_SubgroupID * 4u] = s0
            part[gl_SubgroupID * 4u + 1u] = s1
            part[gl_SubgroupID * 4u + 2u] = s2
            part[gl_SubgroupID * 4u + 3u] = s3
        }
        barrier()
        var t0 = 0.0
        var t1 = 0.0
        var t2 = 0.0
        var t3 = 0.0
        var sgi = 0u
        while (sgi < gl_NumSubgroups) {
            t0 += part[sgi * 4u]
            t1 += part[sgi * 4u + 1u]
            t2 += part[sgi * 4u + 2u]
            t3 += part[sgi * 4u + 3u]
            sgi++
        }
        let i0 = rms_inv(t0 / float(pa.dim) + pa.eps, RSQRT)
        let i1 = rms_inv(t1 / float(pa.dim) + pa.eps, RSQRT)
        let i2 = rms_inv(t2 / float(pa.dim) + pa.eps, RSQRT)
        let i3 = rms_inv(t3 / float(pa.dim) + pa.eps, RSQRT)
        barrier()   // every lane holds the sums before the slab takes the logits' partials
        let wnb = pa.woff / 4u
        let ib = pa.ioff / 4u
        let j1 = min(1u, pa.hc - 1u) * hcd4   // a logit past the streams redots the last row: its loads ride along, never stored
        let j2 = min(2u, pa.hc - 1u) * hcd4
        let j3 = min(3u, pa.hc - 1u) * hcd4
        var a0 = 0.0
        var a1 = 0.0
        var a2 = 0.0
        var a3 = 0.0
        for [unroll] (k in range(HCSN_LANE_WORDS)) {
            let w = lane + uint(k) * TG
            let c = w / wps
            let inv = c == 0u ? i0 : (c == 1u ? i1 : (c == 2u ? i2 : i3))
            let xv = (x[k] * float4(inv)) * wn4[wnb + w]
            xnh[(base + w) * 2u] = packHalf2x16(float2(xv.x, xv.y))
            xnh[(base + w) * 2u + 1u] = packHalf2x16(float2(xv.z, xv.w))
            blk_store((base + w) / 8u, lane % 8u, xv)
            a0 += dot4_seq(winj4[ib + w], xv)
            a1 += dot4_seq(winj4[ib + j1 + w], xv)
            a2 += dot4_seq(winj4[ib + j2 + w], xv)
            a3 += dot4_seq(winj4[ib + j3 + w], xv)
        }
        a0 = gk_subgroup_add(a0)
        a1 = gk_subgroup_add(a1)
        a2 = gk_subgroup_add(a2)
        a3 = gk_subgroup_add(a3)
        if (gl_SubgroupInvocationID == 0u) {
            part[gl_SubgroupID * 4u] = a0
            part[gl_SubgroupID * 4u + 1u] = a1
            part[gl_SubgroupID * 4u + 2u] = a2
            part[gl_SubgroupID * 4u + 3u] = a3
        }
        barrier()
        if (lane < pa.hc) {   // lane j sums logit j
            var t = 0.0
            sgi = 0u
            while (sgi < gl_NumSubgroups) {
                t += part[sgi * 4u + lane]
                sgi++
            }
            inj[row * pa.hc + lane] = t
        }
    }
}

[cuda_dispatch(name = "hc_scat_norm_q_cls", grid = "wgs", params = "wgs : int64"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain")]
class CuHcScatNormQ : HcScatNormQCuT {
    [cuda_kernel(local_size_x = 1024, name = "hc_scat_norm_q_cls_cuda")]
    def run {
        hc_scat_norm_body()
    }
}

//! the mixer's tail off the half-float streams (`HcMixF16T`)
[cuda_dispatch(name = "hc_mix_f16_cls", grid = "wgs", params = "wgs : int64")]
class CuHcMixF16 : HcMixF16T {
    [cuda_kernel(local_size_x = 256, name = "hc_mix_f16_cls_cuda")]
    def run {
        hc_mix_f16_body()
    }
}

//! ... with the up projection as half floats too (`G16`)
[cuda_dispatch(name = "hc_mix_g16_cls", grid = "wgs", params = "wgs : int64")]
class CuHcMixG16 : HcMixF16T {
    override G16 = true

    [cuda_kernel(local_size_x = 256, name = "hc_mix_g16_cls_cuda")]
    def run {
        hc_mix_f16_body()
    }
}

//! the grouped rms of the wide rows, a workgroup a stream row (`GkHcNorm`)
[cuda_dispatch(name = "hc_norm_cls", grid = "wgs", params = "wgs : int64")]
class CuHcNorm : GkHcNorm {
    [cuda_kernel(local_size_x = 256, name = "hc_norm_cls_cuda")]
    def run {
        hc_norm_body()
    }
}

//! the mixer's low-rank row activated into Q8_K superblocks, the feed of an up plane in a superblock format (`HcLoRqT` under `KBLK`)
[cuda_dispatch(name = "hc_lo_rq_k_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuHcLoRqK : HcLoRqT {
    override KBLK = true

    [cuda_kernel(local_size_x = 256, name = "hc_lo_rq_k_cls_cuda")]
    def run {
        rq_body()
    }
}

//! the mixer's low-rank row activated and requantized (`HcLoRqT`, the template both discrete homes stamp)
[cuda_dispatch(name = "hc_lo_rq_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuHcLoRq : HcLoRqT {
    [cuda_kernel(local_size_x = 256, name = "hc_lo_rq_cls_cuda")]
    def run {
        rq_body()
    }
}

//! the mixer's tail into the block input rows (`GkHcMix`)
[cuda_dispatch(name = "hc_mix_cls", grid = "wgs", params = "wgs : int64")]
class CuHcMix : GkHcMix {
    [cuda_kernel(local_size_x = 256, name = "hc_mix_cls_cuda")]
    def run {
        hc_mix_body()
    }
}

//! the scatter into the streams (`GkHcCombine`), its MoE arm on: a routed layer's output row is the host's routed sum in `acc`
//! plus the shared expert's row at its gate
[cuda_dispatch(name = "hc_comb_cls", grid = "wgs", params = "wgs : int64")]
class CuHcCombine : GkHcCombine {
    override MOE = true

    [cuda_kernel(local_size_x = 256, name = "hc_comb_cls_cuda")]
    def run {
        hc_combine_body()
    }
}

struct HcCombSlotsArgs {
    dim : uint       //! a stream's width
    hc : uint        //! the residual streams
    k : uint         //! the slots a row; 0 = no routed sum, the block output row alone is scattered
    rows : uint
    sh_on : uint     //! the shared expert's row joins the routed sum at its gate
    gated : uint     //! ... the gate: the sigmoid of the router logit at the row's last column (0 = the shared row at unit weight)
    lstride : uint   //! the logits row stride (elements)
}

//! a routed layer's scatter with the routed combine inside it, on a step whose experts all ride the device: a thread a
//! (row, element) sums the row's k slots' down rows under their weights - `GkMoeCombine`'s sum off the window, four loads in
//! flight, the slot map the identity - adds the shared expert's row at its gate, and lands the sum in every stream under the
//! stream's scatter weight. `GkMoeCombine` then `GkHcCombine` to the bit, as one launch over a quarter of the scatter's
//! workgroups: the sum is taken once an element, where the scatter reads it once a stream. With no slots it is the plain
//! scatter of a block output row on the same quarter of the workgroups
[ |> template_struct_instance]
class template HcCombSlotsCuT {
    @ssbo @binding = 0 @role = "readwrite" res : array<float>   //! the wide residual [rows x hc x dim], updated in place
    @ssbo @binding = 1 @role = "read" outr : array<float>       //! the shared expert's rows [rows x dim]
    @ssbo @binding = 2 @role = "read" inj : array<float>        //! the site's hc scatter logits [rows x hc]
    @ssbo @binding = 3 @role = "read" slot_w : array<float>     //! the slots' routing weights [rows x k]
    @ssbo @binding = 4 @role = "read" down_rows : array<float>  //! the slots' down rows [rows x k x dim]
    @ssbo @binding = 5 @role = "read" logits : array<float>     //! the router logits rows, read under `gated`
    @kargs pa : HcCombSlotsArgs

    def hc_comb_slots_body {
        let g = gl_GlobalInvocationID.x
        if (g < pa.rows * pa.dim) {
            let r = g / pa.dim
            let i = g - r * pa.dim
            let n = pa.dim
            let wb = r * pa.k
            var acc = 0.0
            var j = 0u
            while (j + 4u <= pa.k) {
                let d0 = down_rows[(wb + j) * n + i]
                let d1 = down_rows[(wb + j + 1u) * n + i]
                let d2 = down_rows[(wb + j + 2u) * n + i]
                let d3 = down_rows[(wb + j + 3u) * n + i]
                acc += slot_w[wb + j] * d0
                acc += slot_w[wb + j + 1u] * d1
                acc += slot_w[wb + j + 2u] * d2
                acc += slot_w[wb + j + 3u] * d3
                j += 4u
            }
            while (j < pa.k) {
                acc += slot_w[wb + j] * down_rows[(wb + j) * n + i]
                j++
            }
            var v = outr[r * n + i]   // no slots: the block output row as it stands (a head's, a dense FFN's)
            if (pa.k != 0u) {
                let gt = pa.gated != 0u ? sigmoid_f32(logits[r * pa.lstride + pa.lstride - 1u]) : 1.0
                v = acc + (pa.sh_on != 0u ? v * gt : 0.0)
            }
            var c = 0u
            while (c < pa.hc) {
                let w = 2.0 / (1.0 + exp(-inj[r * pa.hc + c] / float(pa.hc)))
                res[(r * pa.hc + c) * n + i] += v * w
                c++
            }
        }
    }
}

[cuda_dispatch(name = "hc_comb_slots_cls", grid = "wgs", params = "wgs : int64")]
class CuHcCombSlots : HcCombSlotsCuT {
    [cuda_kernel(local_size_x = 256, name = "hc_comb_slots_cls_cuda")]
    def run {
        hc_comb_slots_body()
    }
}

//! the n-gram side input's gate on the discrete homes' ring (`PleGateRingT`)
[cuda_dispatch(name = "ple_gate_cls", grid = "wgs", params = "wgs : int64")]
class CuPleGate : PleGateRingT {
    [cuda_kernel(local_size_x = 256, name = "ple_gate_cls_cuda")]
    def run {
        ple_gate_body()
    }
}

//! the side input's landing on the discrete homes' ring (`PleConvRingT`)
[cuda_dispatch(name = "ple_conv_cls", grid = "wgs", params = "wgs : int64")]
class CuPleConv : PleConvRingT {
    [cuda_kernel(local_size_x = 256, name = "ple_conv_cls_cuda")]
    def run {
        ple_conv_body()
    }
}

//! the verify rows' normed gated rows into the conv ring (`PleCommitT`)
[cuda_dispatch(name = "ple_commit_cls", grid = "wgs", params = "wgs : int64")]
class CuPleCommit : PleCommitT {
    [cuda_kernel(local_size_x = 256, name = "ple_commit_cls_cuda")]
    def run {
        ple_commit_body()
    }
}

//! the window mixer's low-rank rows as the up GEMM's f16 feed (`HcLoF16T`, the template both discrete homes stamp)
[cuda_dispatch(name = "hc_lo_f16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuHcLoF16 : HcLoF16T {
    [cuda_kernel(local_size_x = 256, name = "hc_lo_f16_cls_cuda")]
    def run {
        hc_lo_f16_body()
    }
}

//! the window's f32 beta/alpha tile GEMM (`DnBaGemmT`) over the window's f16 rows
[cuda_dispatch(name = "dn_ba_cls", grid = "wgs", params = "wgs : int64")]
class CuDnBaGemm : DnBaGemmT {
    typedef XT = float16

    [cuda_kernel(local_size_x = 256, name = "dn_ba_cls_cuda")]
    def run {
        dn_ba_body()
    }
}

//! the fused deltanet decode step (`DnStepFusedT`), silu and sigmoid out-gates
[cuda_dispatch(name = "dn_step_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDnStep : DnStepFusedT {
    typedef StateT = float
    override REREAD = true

    [cuda_kernel(local_size_x = 256, name = "dn_step_cls_cuda")]
    def run {
        dn_step_body()
    }
}

//! the fused decode step's sigmoid out-gate stamp (`DnStepFusedT`)
[cuda_dispatch(name = "dn_step_sig_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDnStepSig : DnStepFusedT {
    typedef StateT = float
    override ZSIG = true
    override REREAD = true

    [cuda_kernel(local_size_x = 256, name = "dn_step_sig_cls_cuda")]
    def run {
        dn_step_body()
    }
}

//! the fused decode step's sigmoid out-gate stamp with a part's state rows held in registers (`DnStepFusedT` off `REREAD`)
[cuda_dispatch(name = "dn_step_sig_hold_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDnStepSigHold : DnStepFusedT {
    typedef StateT = float
    override ZSIG = true

    [cuda_kernel(local_size_x = 256, name = "dn_step_sig_hold_cls_cuda")]
    def run {
        dn_step_body()
    }
}

//! the fused decode step (`DnStepFusedT`) over a state kept as halves, the silu out-gate
[cuda_dispatch(name = "dn_step_st16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDnStepSt16 : DnStepFusedT {
    typedef StateT = float16
    override REREAD = true

    [cuda_kernel(local_size_x = 256, name = "dn_step_st16_cls_cuda")]
    def run {
        dn_step_body()
    }
}

//! ... its sigmoid out-gate stamp (`DnStepFusedT`)
[cuda_dispatch(name = "dn_step_sig_st16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDnStepSigSt16 : DnStepFusedT {
    typedef StateT = float16
    override ZSIG = true
    override REREAD = true

    [cuda_kernel(local_size_x = 256, name = "dn_step_sig_st16_cls_cuda")]
    def run {
        dn_step_body()
    }
}

//! ... and the sigmoid stamp with a part's state rows held in registers (`DnStepFusedT` off `REREAD`)
[cuda_dispatch(name = "dn_step_sig_hold_st16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDnStepSigHoldSt16 : DnStepFusedT {
    typedef StateT = float16
    override ZSIG = true

    [cuda_kernel(local_size_x = 256, name = "dn_step_sig_hold_st16_cls_cuda")]
    def run {
        dn_step_body()
    }
}

//! the sigmoid stamp over a half state read and written eight elements a load (`DnStepFusedT` under `WIDE`)
[cuda_dispatch(name = "dn_step_sig_wide_st16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDnStepSigWideSt16 : DnStepFusedT {
    typedef StateT = uint4
    override ZSIG = true
    override WIDE = true

    [cuda_kernel(local_size_x = 256, name = "dn_step_sig_wide_st16_cls_cuda")]
    def run {
        dn_step_body()
    }
}

//! the window's router GEMM (`RouterGemmT`)
[cuda_dispatch(name = "router_gemm_cls", grid = "wgs", params = "wgs : int64")]
class CuRouterGemm : RouterGemmT {
    typedef WT = float4

    [cuda_kernel(local_size_x = 256, name = "router_gemm_cls_cuda")]
    def run {
        router_gemm_body()
    }
}

//! a routed layer's window router (`RouterGemmT`): the lane's f16 rows under a half x
[cuda_dispatch(name = "router_gemm_half_cls", grid = "wgs", params = "wgs : int64")]
class CuRouterGemmHalf : RouterGemmT {
    typedef WT = uint
    override HALFW = true
    override XHALF = true

    [cuda_kernel(local_size_x = 256, name = "router_gemm_half_cls_cuda")]
    def run {
        router_gemm_body()
    }
}

struct MoeShareArgs {
    nslots : uint    //! the step's picks: its rows' k slots each
}

let MOE_SHARE_SLOTS = 256u   //! the slots the count's one workgroup holds, a lane a slot

//! How far a step's rows share experts: the distinct experts among the picks' slots and the slots themselves, landed where
//! the host reads them - the count its next step of that width picks the routed sites' form by (a GEMV a pick, or an
//! expert's rows as one bucket on the tensor cores, which pays only for rows that share). One workgroup, a lane a slot
[ |> template_struct_instance]
class template MoeShareT {
    @ssbo @binding = 0 eidx : array<uint>    //! the picks' experts, a slot each
    @ssbo @binding = 1 share : array<uint>   //! [0] the distinct experts, [1] the slots counted
    @push_constant pa : MoeShareArgs
    @workgroup ex : uint[int(MOE_SHARE_SLOTS)]
    @workgroup lead : uint[int(MOE_SHARE_SLOTS)]   //! 1 where no earlier slot picked the slot's expert

    def share_body {
        let s = gl_LocalInvocationID.x
        let n = min(pa.nslots, MOE_SHARE_SLOTS)
        if (s < n) {
            ex[s] = eidx[s]
        }
        barrier()
        var f = 0u
        if (s < n) {
            f = 1u
            var t = 0u
            while (t < s) {
                if (ex[t] == ex[s]) {
                    f = 0u
                }
                t++
            }
        }
        lead[s] = f
        barrier()
        if (s == 0u) {
            var d = 0u
            var t = 0u
            while (t < n) {
                d += lead[t]
                t++
            }
            share[0] = d
            share[1] = pa.nslots
        }
    }
}

//! the distinct experts a step's picks touched (`MoeShareT`), one workgroup
[cuda_dispatch(name = "moe_share_cls", grid = "wgs", params = "wgs : int64")]
class CuMoeShare : MoeShareT {
    [cuda_kernel(local_size_x = 256, name = "moe_share_cls_cuda")]
    def run {
        share_body()
    }
}

//! the decode's per-row select with its slot records (`TopKRecords` under META): a row a workgroup, one logit a thread to 256 experts
[cuda_dispatch(name = "topk_n_cls", grid = "npos", params = "npos : int64")]
class CuTopKN : TopKRecords {
    [cuda_kernel(local_size_x = 256, name = "topk_n_cls_cuda")]
    def run {
        row_picks(gl_WorkGroupID.x)
    }
}

//! ... two logits a thread past 256 experts (`TopKRecords`)
[cuda_dispatch(name = "topk_n2_cls", kernel = "run", family = "topk_n_cls", grid = "npos", params = "npos : int64")]
class CuTopKN2 : TopKRecords {
    override DEPTH = 2

    [cuda_kernel(local_size_x = 256, name = "topk_n2_cls_cuda")]
    def run {
        row_picks(gl_WorkGroupID.x)
    }
}

//! the token step's select over the cache ring (`TopKRecords` under RING): a pick's hit records off the layer's ring row, the picks for the host
[cuda_dispatch(name = "topk_ring_cls", grid = "npos", params = "npos : int64")]
class CuTopKRing : TopKRecords {
    override RING = true

    [cuda_kernel(local_size_x = 256, name = "topk_ring_cls_cuda")]
    def run {
        row_picks(gl_WorkGroupID.x)
    }
}

//! the window's per-row select (`TopKRecords`): the picks and weights alone, which the bucket schedule reads
[cuda_dispatch(name = "topk_rows_cls", grid = "npos", params = "npos : int64")]
class CuTopKRows : TopKRecords {
    override META = false

    [cuda_kernel(local_size_x = 256, name = "topk_rows_cls_cuda")]
    def run {
        row_picks(gl_WorkGroupID.x)
    }
}

//! ... two logits a thread past 256 experts (`TopKRecords`)
[cuda_dispatch(name = "topk_rows2_cls", kernel = "run", family = "topk_rows_cls", grid = "npos", params = "npos : int64")]
class CuTopKRows2 : TopKRecords {
    override META = false
    override DEPTH = 2

    [cuda_kernel(local_size_x = 256, name = "topk_rows2_cls_cuda")]
    def run {
        row_picks(gl_WorkGroupID.x)
    }
}

//! the window's bucket schedule (`MoeSchedT`), a thread an expert: 256 experts, and the 512-thread stamp past them
[cuda_dispatch(name = "moe_sched_cls", grid = "one", params = "one : int64")]
class CuMoeSched : MoeSchedT {
    [cuda_kernel(local_size_x = 256, name = "moe_sched_cls_cuda")]
    def run {
        sched_body()
    }
}

//! the 512-thread bucket schedule past 256 experts (`MoeSchedT`)
[cuda_dispatch(name = "moe_sched2_cls", kernel = "run", family = "moe_sched_cls", grid = "one", params = "one : int64")]
class CuMoeSched2 : MoeSchedT {
    override WG = 512u

    [cuda_kernel(local_size_x = 512, name = "moe_sched2_cls_cuda")]
    def run {
        sched_body()
    }
}


//! the routed block's gather (`MoeGatherT`): every slot row's normed row into its bucket row as halves, the expert tiles' feed
[cuda_dispatch(name = "moe_gather_f16_cls", grid = "nk", params = "nk : int64")]
class CuMoeGatherF16 : MoeGatherT {
    typedef XG = float16

    [cuda_kernel(local_size_x = 256, name = "moe_gather_f16_cls_cuda")]
    def run {
        gather_body()
    }
}

//! the per-expert chain's gather (`MoeGatherT` BYROW): a workgroup a window row, over the rows of one expert alone
[cuda_dispatch(name = "moe_gather_f16_row_cls", grid = "rows", params = "rows : int64")]
class CuMoeGatherF16Row : MoeGatherT {
    typedef XG = float16
    override BYROW = true

    [cuda_kernel(local_size_x = 256, name = "moe_gather_f16_row_cls_cuda"), arch(at="../ARCHITECTURE_GPU_VULKAN_STREAM.md#streamed-layer-split")]
    def run {
        gather_body()
    }
}

//! the combine on the residual step (`ArCombBase`): the shared expert's row at its gate, the k weighted routed rows through the
//! slot map under their down biases, then the next norm as floats - a row a workgroup, the token step's and the window's
[cuda_dispatch(name = "cls_ar_comb", kernel = "run", grid = "nrows", params = "nrows : int64")]
class CuClsArComb : ArCombBase {
    override OUT_F32 = true
    override LANES = 1024u

    [cuda_kernel(local_size_x = 1024, name = "cls_ar_comb_cuda")]
    def run {
        ar_body()
    }
}

//! the gemma-4 combine on the template both homes stamp (`ArCombG4T`): the routed sum and the dense row each under its post norm,
//! their sum under the post-FFN norm onto the residual, the next norm as floats - a row a workgroup, the token step's and the window's
[cuda_dispatch(name = "cls_ar_comb_g4", kernel = "run", grid = "nrows", params = "nrows : int64")]
class CuClsArCombG4 : ArCombG4T {
    override OUT_F32 = true
    override TG = 1024u

    [cuda_kernel(local_size_x = 1024, name = "cls_ar_comb_g4_cuda")]
    def run {
        comb_g4_body()
    }
}

struct GatherFp4Args {
    n : uint    //! the row width, a multiple of 64
    k : uint    //! slots a position: grid entry r sits at position r / k
    r1 : uint   //! the bucket rows: an entry mapped past them is left out
}

//! the routed block's gather of rows already in the FP4 feed's form, a workgroup a grid entry: its bucket row takes its
//! position's nibble words, code words and row scale as they stand - a row is quantized once a position, not once a slot
[ |> template_struct_instance]
class template MoeGatherFp4CuT {
    @ssbo @binding = 0 @role = "read" xq4 : array<uint4>       //! the positions' nibble words, n / 32 a row
    @ssbo @binding = 1 @role = "read" xsw : array<uint>        //! ... their code words, n / 64 a row
    @ssbo @binding = 2 @role = "read" xrs : array<float>       //! ... their row scales
    @ssbo @binding = 3 @role = "read" slot_idx : array<uint>   //! grid entry -> its bucket row
    @ssbo @binding = 4 @role = "write" gq4 : array<uint4>      //! the bucket rows' nibble words
    @ssbo @binding = 5 @role = "write" gsw : array<uint>       //! ... code words
    @ssbo @binding = 6 @role = "write" grs : array<float>      //! ... row scales
    @kargs pa : GatherFp4Args
    @template_constant TG : uint = 64u   //!< the workgroup's lanes, the copies' stride

    def gather_fp4_body {
        let r = gl_WorkGroupID.x
        let b = slot_idx[r]
        if (b < pa.r1) {
            let p = r / pa.k
            let lane = gl_LocalInvocationID.x
            let nq = pa.n / 32u
            let nw = pa.n / 64u
            var i = lane
            while (i < nq) {
                gq4[b * nq + i] = xq4[p * nq + i]
                i += TG
            }
            i = lane
            while (i < nw) {
                gsw[b * nw + i] = xsw[p * nw + i]
                i += TG
            }
            if (lane == 0u) {
                grs[b] = xrs[p]
            }
        }
    }
}

[cuda_dispatch(name = "moe_gather_fp4_cls", grid = "nk", params = "nk : int64")]
class CuMoeGatherFp4 : MoeGatherFp4CuT {
    [cuda_kernel(local_size_x = 64, name = "moe_gather_fp4_cls_cuda")]
    def run {
        gather_fp4_body()
    }
}

//! the CUDA home's 64-bit words under the shared n-gram gather (`NgramGatherT`): PTX's, the vocabulary carrying no 64-bit integer
[ |> template_struct_instance]
class template NgramGatherCuT : NgramGatherT {
    def override mulhi(a, b : uint) : uint => cuda_asm_value("mul.hi.u32 %0, %1, %2;", a, b)
    def override rem64(hi, lo, div : uint) : uint
        => cuda_asm_value("\{ .reg .u64 a, b; cvt.u64.u32 a, %1; shl.b64 a, a, 32; cvt.u64.u32 b, %2; or.b64 a, a, b; cvt.u64.u32 b, %3; rem.u64 a, a, b; cvt.u32.u64 %0, a; \}", hi, lo, div)
}

//! the FP8 E4M3 table's stamp of `NgramGatherT`: a byte an element under the table's scale
[cuda_dispatch(name = "ngram_gather_f8_cls", grid = "wgs", params = "wgs : int64"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain")]
class CuNgramGatherF8 : NgramGatherCuT {
    [cuda_kernel(local_size_x = 32, name = "ngram_gather_f8_cls_cuda")]
    def run {
        ngram_gather_body()
    }
}

//! the half-float table's stamp of `NgramGatherT`
[cuda_dispatch(name = "ngram_gather_f16_cls", grid = "wgs", params = "wgs : int64"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain")]
class CuNgramGatherF16 : NgramGatherCuT {
    override F16 = true

    [cuda_kernel(local_size_x = 32, name = "ngram_gather_f16_cls_cuda")]
    def run {
        ngram_gather_body()
    }
}

//! the IQ4_NL table's stamp of `NgramGatherT`: a nibble's codebook value under its block's scale
[cuda_dispatch(name = "ngram_gather_nl4_cls", grid = "wgs", params = "wgs : int64"), arch(at="../ARCHITECTURE_GPU_VULKAN_HC_WINDOW.md#hc-window-chain")]
class CuNgramGatherNl4 : NgramGatherCuT {
    override NL4 = true

    [cuda_kernel(local_size_x = 32, name = "ngram_gather_nl4_cls_cuda")]
    def run {
        ngram_gather_body()
    }
}

//! the gather as floats (`MoeGatherT` F16 off): the rows the FP4 expert chain's MXFP4 feed reads
[cuda_dispatch(name = "moe_gather_f32_cls", grid = "nk", params = "nk : int64")]
class CuMoeGatherF32 : MoeGatherT {
    typedef XG = float
    override F16 = false

    [cuda_kernel(local_size_x = 256, name = "moe_gather_f32_cls_cuda")]
    def run {
        gather_body()
    }
}

//! the act to the f16 hidden plane under the picks' gate and up bias rows (`ActF16T` BIASED): gpt-oss's stacks
[cuda_dispatch(name = "actf16_b_cls", grid = "wgs", params = "wgs : int64")]
class CuActF16B : ActF16T {
    override BIASED = true

    [cuda_kernel(local_size_x = 256, name = "actf16_b_cls_cuda")]
    def run {
        actf16_body()
    }
}

//! the decode's per-row select over `ne` experts on the stamp its depth names
def cud_topk_n_ensure(ne : int64) : bool => topk_depth(ne) > 1 ? ensure_topk_n2_cls() : ensure_topk_n_cls()

def cud_topk_n_enc(ne : int64; var s : void?; bufs : uint64 const[8]; var pc : GkTopKArgs; npos : int64) {
    if (topk_depth(ne) > 1) {
        enc_topk_n2_cls(s, bufs, pc, npos)
    } else {
        enc_topk_n_cls(s, bufs, pc, npos)
    }
}

//! the token step's ring select, loaded: its one stamp holds a logit a thread, so it serves up to 256 experts
def cud_topk_ring_ensure(ne : int64) : bool => topk_depth(ne) <= 1 && ensure_topk_ring_cls()

//! the window's per-row select over `ne` experts, the same way
def cud_topk_rows_ensure(ne : int64) : bool => topk_depth(ne) > 1 ? ensure_topk_rows2_cls() : ensure_topk_rows_cls()

def cud_topk_rows_enc(ne : int64; var s : void?; bufs : uint64 const[5]; var pc : GkTopKArgs; npos : int64) {
    if (topk_depth(ne) > 1) {
        enc_topk_rows2_cls(s, bufs, pc, npos)
    } else {
        enc_topk_rows_cls(s, bufs, pc, npos)
    }
}

def cud_moe_sched_ensure(ne : int64) : bool => topk_depth(ne) > 1 ? ensure_moe_sched2_cls() : ensure_moe_sched_cls()

//! the window's bucket schedule over `ne` experts on the stamp that reaches them
def cud_moe_sched_enc(ne : int64; var s : void?; bufs : uint64 const[6]; var pc : SchedArgs) {
    if (topk_depth(ne) > 1) {
        enc_moe_sched2_cls(s, bufs, pc, 1l)
    } else {
        enc_moe_sched_cls(s, bufs, pc, 1l)
    }
}


//! the vision stems' patch im2col on the template every home stamps (`GkPatchIm2col`)
[cuda_dispatch(name = "tower_patch_im2col_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerPatchIm2col : GkPatchIm2col {
    [cuda_kernel(local_size_x = 256, name = "tower_patch_im2col_cls_cuda")]
    def run {
        patch_im2col_body()
    }
}

//! the gemma-4 towers' 2-axis position add (`GkPosAdd2D`)
[cuda_dispatch(name = "tower_pos_add_2d_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerPosAdd2d : GkPosAdd2D {
    [cuda_kernel(local_size_x = 256, name = "tower_pos_add_2d_cls_cuda")]
    def run {
        pos_add_2d_body()
    }
}

//! qwen3v's stem assemble (`GkStemAsm`)
[cuda_dispatch(name = "tower_stem_asm_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerStemAsm : GkStemAsm {
    [cuda_kernel(local_size_x = 256, name = "tower_stem_asm_cls_cuda")]
    def run {
        stem_asm_body()
    }
}

//! the gemma towers' grid pool (`GkPool2d`)
[cuda_dispatch(name = "tower_pool_2d_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerPool2d : GkPool2d {
    [cuda_kernel(local_size_x = 256, name = "tower_pool_2d_cls_cuda")]
    def run {
        pool_2d_body()
    }
}

//! gemma4v's scale-and-standardize rows (`GkAffineRows`)
[cuda_dispatch(name = "tower_affine_rows_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerAffineRows : GkAffineRows {
    [cuda_kernel(local_size_x = 256, name = "tower_affine_rows_cls_cuda")]
    def run {
        affine_rows_body()
    }
}

//! GEGLU-quick with the gemma4v bounds (`GkGeglu`)
[cuda_dispatch(name = "tower_geglu_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerGeglu : GkGeglu {
    [cuda_kernel(local_size_x = 256, name = "tower_geglu_cls_cuda")]
    def run {
        geglu_body()
    }
}

//! qwen25v's biased silu gate as the f16 tile's halves (`GkBiasGate`)
[cuda_dispatch(name = "tower_bias_gate16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerBiasGate16 : GkBiasGate {
    override OUT16 = true

    [cuda_kernel(local_size_x = 256, name = "tower_bias_gate16_cls_cuda")]
    def run {
        bias_gate_body()
    }
}

//! qwen25v's window attention over the compact rows, a workgroup a window and head (`GkWinAttn`)
[cuda_dispatch(name = "tower_win_attn_cls", kernel = "run", grid = "wgs", params = "wgs : int64"), arch(at = "../ARCHITECTURE_GPU_TOWER_VULKAN.md#vk-tower-routes")]
class CuTowerWinAttn : GkWinAttn {
    override HS = 80u

    [cuda_kernel(local_size_x = 256, name = "tower_win_attn_cls_cuda")]
    def run {
        win_attn_body()
    }
}

//! the vision towers' full-head NEOX rope off one table row a position (`GkRopeTab`)
[cuda_dispatch(name = "tower_rope_tab_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerRopeTab : GkRopeTab {
    override NEOX = true

    [cuda_kernel(local_size_x = 256, name = "tower_rope_tab_cls_cuda")]
    def run {
        rope_tab_body()
    }
}

//! gemma4v's 2D neox rope in place (`GkRope2d`)
[cuda_dispatch(name = "tower_rope2d_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerRope2d : GkRope2d {
    [cuda_kernel(local_size_x = 256, name = "tower_rope2d_cls_cuda")]
    def run {
        rope2d_body()
    }
}

//! rows clamped in place, a gemma4v ClippableLinear's output bounds (`GkClampRows`)
[cuda_dispatch(name = "tower_clamp_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerClamp : GkClampRows {
    [cuda_kernel(local_size_x = 256, name = "tower_clamp_cls_cuda")]
    def run {
        clamp_rows_body()
    }
}

//! the f32 copy of a clamped GEMM input, the exact lane's tile feed (`GkClampRows`)
[cuda_dispatch(name = "tower_clamp_copy_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerClampCopy : GkClampRows {
    override COPY = true

    [cuda_kernel(local_size_x = 256, name = "tower_clamp_copy_cls_cuda")]
    def run {
        clamp_rows_body()
    }
}

//! the Q8_0 feed of a clamped GEMM input, the shared rail feed's mul_mm arm (`RqPlainT`)
[cuda_dispatch(name = "tower_clamp_rq_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerClampRq : RqPlainT {
    override CLAMP = true

    [cuda_kernel(local_size_x = 256, name = "tower_clamp_rq_cls_cuda")]
    def run {
        rq_body()
    }
}

//! the row-broadcast bias and activation (`GkBiasAct`)
[cuda_dispatch(name = "tower_bias_act_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerBiasAct : GkBiasAct {
    [cuda_kernel(local_size_x = 256, name = "tower_bias_act_cls_cuda")]
    def run {
        bias_act_body()
    }
}

//! the bias and activation stored as the cm2 tile's f16 feed (`GkBiasAct`)
[cuda_dispatch(name = "tower_bias_act_cvt16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerBiasActCvt16 : GkBiasAct {
    override OUT16 = true

    [cuda_kernel(local_size_x = 256, name = "tower_bias_act_cvt16_cls_cuda")]
    def run {
        bias_act_body()
    }
}

//! the activation alone (`GkBiasAct`)
[cuda_dispatch(name = "tower_act_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerAct : GkBiasAct {
    override BIAS = false

    [cuda_kernel(local_size_x = 256, name = "tower_act_cls_cuda")]
    def run {
        bias_act_body()
    }
}

//! the bias row then the Zapformer's SwishR (`GkBiasAct`)
[cuda_dispatch(name = "tower_bias_act_swr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerBiasActSwr : GkBiasAct {
    override SHIFTED = 1

    [cuda_kernel(local_size_x = 256, name = "tower_bias_act_swr_cls_cuda")]
    def run {
        bias_act_body()
    }
}

//! the bias row then the Zapformer ConvNeXt's SwishL (`GkBiasAct`)
[cuda_dispatch(name = "tower_bias_act_swl_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerBiasActSwl : GkBiasAct {
    override SHIFTED = 2

    [cuda_kernel(local_size_x = 256, name = "tower_bias_act_swl_cls_cuda")]
    def run {
        bias_act_body()
    }
}

//! the Zapformer's SwishR alone (`GkBiasAct`)
[cuda_dispatch(name = "tower_act_swr_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerActSwr : GkBiasAct {
    override BIAS = false
    override SHIFTED = 1

    [cuda_kernel(local_size_x = 256, name = "tower_act_swr_cls_cuda")]
    def run {
        bias_act_body()
    }
}

//! the head restride onto the flash tile's padded width (`GkRestride`)
[cuda_dispatch(name = "tower_hpad_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerHpad : GkRestride {
    [cuda_kernel(local_size_x = 256, name = "tower_hpad_cls_cuda")]
    def run {
        restride_body()
    }
}

//! the restride's padded rows as the flash tile's f16 k / v panels (`GkRestride`)
[cuda_dispatch(name = "tower_hpad16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerHpad16 : GkRestride {
    override OUT16 = true

    [cuda_kernel(local_size_x = 256, name = "tower_hpad16_cls_cuda")]
    def run {
        restride_body()
    }
}

//! the restride with the q / k / v bias row folded in (`GkRestride`)
[cuda_dispatch(name = "tower_hpad_b_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerHpadB : GkRestride {
    override BIAS = true

    [cuda_kernel(local_size_x = 256, name = "tower_hpad_b_cls_cuda")]
    def run {
        restride_body()
    }
}

//! the f16 panels with the k / v bias row folded in (`GkRestride`)
[cuda_dispatch(name = "tower_hpad16_b_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerHpad16B : GkRestride {
    override OUT16 = true
    override BIAS = true

    [cuda_kernel(local_size_x = 256, name = "tower_hpad16_b_cls_cuda")]
    def run {
        restride_body()
    }
}

//! the attention rows back onto the compact width (`GkRestride`)
[cuda_dispatch(name = "tower_hunpad_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerHunpad : GkRestride {
    override PAD = false

    [cuda_kernel(local_size_x = 256, name = "tower_hunpad_cls_cuda")]
    def run {
        restride_body()
    }
}

//! the compact attention rows as the cm2 tile's f16 feed (`GkRestride`)
[cuda_dispatch(name = "tower_hunpad16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerHunpad16 : GkRestride {
    override PAD = false
    override OUT16 = true

    [cuda_kernel(local_size_x = 256, name = "tower_hunpad16_cls_cuda")]
    def run {
        restride_body()
    }
}

//! the residual seam and the next layernorm, a workgroup a row (`GkPostAddLn`)
[cuda_dispatch(name = "tower_post_add_ln_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerPostAddLn : GkPostAddLn {
    override RSQRT = true

    [cuda_kernel(local_size_x = 256, name = "tower_post_add_ln_cls_cuda")]
    def run {
        post_add_ln_body()
    }
}

//! the seam with the normed rows as the cm2 tile's f16 feed (`GkPostAddLn`)
[cuda_dispatch(name = "tower_post_add_ln16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerPostAddLn16 : GkPostAddLn {
    override RSQRT = true
    override OUT16 = true
    override OUT32 = false

    [cuda_kernel(local_size_x = 256, name = "tower_post_add_ln16_cls_cuda")]
    def run {
        post_add_ln_body()
    }
}

//! the rms rows alone over the weight row at lnoff (`GkPostAddLn`)
[cuda_dispatch(name = "tower_rms_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerRms : GkPostAddLn {
    override RSQRT = true
    override ADD = false
    override RMS = true

    [cuda_kernel(local_size_x = 256, name = "tower_rms_cls_cuda")]
    def run {
        post_add_ln_body()
    }
}

//! the gemma4v seam: the branch's post-norm, the add, the next rms (`GkPostAddLn`)
[cuda_dispatch(name = "tower_post_add_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerPostAdd : GkPostAddLn {
    override RSQRT = true
    override RMS = true
    override POST_NORM = true
    override BIAS = false

    [cuda_kernel(local_size_x = 256, name = "tower_post_add_cls_cuda")]
    def run {
        post_add_ln_body()
    }
}

//! the qwen25v seam: the biased add, the next rms (`GkPostAddLn`)
[cuda_dispatch(name = "tower_post_add_rms_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerPostAddRms : GkPostAddLn {
    override RSQRT = true
    override RMS = true

    [cuda_kernel(local_size_x = 256, name = "tower_post_add_rms_cls_cuda")]
    def run {
        post_add_ln_body()
    }
}

//! layernorm rows alone (`GkPostAddLn`)
[cuda_dispatch(name = "tower_ln_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerLn : GkPostAddLn {
    override RSQRT = true
    override ADD = false

    [cuda_kernel(local_size_x = 256, name = "tower_ln_cls_cuda")]
    def run {
        post_add_ln_body()
    }
}

//! layernorm rows alone as the cm2 tile's f16 feed (`GkPostAddLn`)
[cuda_dispatch(name = "tower_ln16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuTowerLn16 : GkPostAddLn {
    override RSQRT = true
    override ADD = false
    override OUT16 = true
    override OUT32 = false

    [cuda_kernel(local_size_x = 256, name = "tower_ln16_cls_cuda")]
    def run {
        post_add_ln_body()
    }
}

//! the f32 tile on the template both discrete homes stamp (`F32GemmT`): the vision stems, tails and exact lanes
[cuda_dispatch(name = "f32_gemm_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuF32Gemm : F32GemmT {
    [cuda_kernel(local_size_x = 256, name = "f32_gemm_cls_cuda")]
    def run {
        f32_gemm_body()
    }
}

//! the f32 tile with the bias row added at the store (`F32GemmT`)
[cuda_dispatch(name = "f32_gemm_b_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuF32GemmB : F32GemmT {
    override BIAS = true

    [cuda_kernel(local_size_x = 256, name = "f32_gemm_b_cls_cuda")]
    def run {
        f32_gemm_body()
    }
}

//! the f32 tile over the file's bf16 rows as stored (`F32GemmT`)
[cuda_dispatch(name = "f32_gemm_bf16_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuF32GemmBf16 : F32GemmT {
    override BF16W = true
    override WWORDS = true

    [cuda_kernel(local_size_x = 256, name = "f32_gemm_bf16_cls_cuda")]
    def run {
        f32_gemm_body()
    }
}

//! the f32 tile over the file's bf16 rows with the bias row added at the store (`F32GemmT`)
[cuda_dispatch(name = "f32_gemm_bf16_b_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuF32GemmBf16B : F32GemmT {
    override BIAS = true
    override BF16W = true
    override WWORDS = true

    [cuda_kernel(local_size_x = 256, name = "f32_gemm_bf16_b_cls_cuda")]
    def run {
        f32_gemm_body()
    }
}

//! the f32 tile over the file's Q8_0 blocks as stored (`F32GemmT`'s stored member), the bias row added where the args name one
[cuda_dispatch(name = "q8_f32_gemm_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuF32GemmQ8 : F32GemmT {
    override BIAS = true
    override WSTORED = true
    override WQ8 = true
    override WWORDS = true
    override WSC = true

    [cuda_kernel(local_size_x = 256, name = "q8_f32_gemm_cls_cuda")]
    def run {
        f32_gemm_body()
    }
}

//! the f32 tile over the file's Q4_K superblocks as stored (`F32GemmT`'s stored member), the bias row added where the args name one
[cuda_dispatch(name = "kq_f32_gemm_k4_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuF32GemmK4 : F32GemmT {
    override BIAS = true
    override WSTORED = true
    override WK4 = true
    override WWORDS = true
    override WQ4 = true
    override WSC = true

    [cuda_kernel(local_size_x = 256, name = "kq_f32_gemm_k4_cls_cuda")]
    def run {
        f32_gemm_body()
    }
}

//! the f32 tile over the file's Q5_K superblocks as stored (`F32GemmT`'s stored member), the bias row added where the args name one
[cuda_dispatch(name = "kq_f32_gemm_k5_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuF32GemmK5 : F32GemmT {
    override BIAS = true
    override WSTORED = true
    override WK5 = true
    override WWORDS = true
    override WQ4 = true
    override WSC = true

    [cuda_kernel(local_size_x = 256, name = "kq_f32_gemm_k5_cls_cuda")]
    def run {
        f32_gemm_body()
    }
}

//! the f32 tile over the file's Q6_K superblocks as stored (`F32GemmT`'s stored member), the bias row added where the args name one
[cuda_dispatch(name = "kq_f32_gemm_k6_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuF32GemmK6 : F32GemmT {
    override BIAS = true
    override WSTORED = true
    override WK6 = true
    override WWORDS = true
    override WQ4 = true
    override WSC = true

    [cuda_kernel(local_size_x = 256, name = "kq_f32_gemm_k6_cls_cuda")]
    def run {
        f32_gemm_body()
    }
}

//! the f32 tile over the file's half floats as stored (`F32GemmT`'s stored member), the bias row added where the args name one
[cuda_dispatch(name = "f16_f32_gemm_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuF32GemmF16 : F32GemmT {
    override BIAS = true
    override WSTORED = true
    override WF16 = true
    override WWORDS = true

    [cuda_kernel(local_size_x = 256, name = "f16_f32_gemm_cls_cuda")]
    def run {
        f32_gemm_body()
    }
}

//! the vision towers' bidirectional flash tile at head 64 (`FaH64T`), the o rows as f32
[cuda_dispatch(name = "fa_cm2_h64_bidir_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class CuFaCm2H64Bidir : FaH64T {
    typedef OT = float
    override CAUSAL = false

    [cuda_kernel(local_size_x = 128, name = "fa_cm2_h64_bidir_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the bidirectional flash tile at head 128 (`FaH128T`)
[cuda_dispatch(name = "fa_cm2_h128_bidir_cls", kernel = "run", family = "fa_cm2_cls", grid = "wgs", params = "wgs : int64")]
class CuFaCm2H128Bidir : FaH128T {
    typedef OT = float
    override CAUSAL = false

    [cuda_kernel(local_size_x = 128, name = "fa_cm2_h128_bidir_cls_cuda")]
    def run {
        fa_body()
    }
}

//! the f16 x f16 GEMM over the halfword plane's rows at `pa.woff` (`F16GemmCm2T` with its weight offset, the m column): every
//! tower's `rail_mm16` where `cud_f16_tc` picks m
[cuda_dispatch(name = "f16_gemm_cm2_w_cls", grid = "wgs", params = "wgs : int64")]
class CuF16GemmCm2W : F16GemmCm2T {
    override KSPLIT = false
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x128
    typedef ACC = coopmatWgAcc_f32_128x128

    [cuda_kernel(local_size_x = 256, name = "f16_gemm_cm2_w_cls_cuda")]
    def run {
        f16_gemm_body()
    }
}

//! the f16 GEMM's s column (`F16GemmCm2T` at 32 positions) with its weight offset, whole in k: every tower's `rail_mm16` where
//! `cud_f16_tc` picks s
[cuda_dispatch(name = "f16_gemm_cm2_ws_cls", grid = "wgs", params = "wgs : int64")]
class CuF16GemmCm2WS : F16GemmCm2T {
    override KSPLIT = false
    override BN = 32u
    typedef AT = coopmatWgA_f16_128x64
    typedef BT = coopmatWgB_f16_64x32
    typedef ACC = coopmatWgAcc_f32_128x32

    [cuda_kernel(local_size_x = 256, name = "f16_gemm_cm2_ws_cls_cuda")]
    def run {
        f16_gemm_body()
    }
}

//! the window-sort row gather of qwen25v's stem on the template every home stamps (`GkRowGather`)
[cuda_dispatch(name = "tts_row_gather_cls", kernel = "run", grid = "total/256", params = "total : int64")]
class CuTtsRowGather : GkRowGather {
    [cuda_kernel(local_size_x = 256, name = "tts_row_gather_cls_cuda")]
    def run {
        row_gather_body()
    }
}
