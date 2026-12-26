options gen2
options indenting = 4
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward
options disable_auto_inline

module dasllama_cuda_classes_dflash shared public

require dasllama/dasllama_lint public
require cuda/cuda_kernel public
require spirv/spirv_markers
require dasllama/dasllama_cuda_common public
require dasllama/dasllama_cuda_dispatch
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gpu_kernels_common public
require dasllama/dasllama_gpu_kernels_discrete public
require daslib/templates
require daslib/typemacro_boost
require daslib/math_bits   // float_bits_to_uint: the walk's confidences land as a float's bits
require math

//! the block drafter's dynamic two-tap convolution (`GkDflashConv`)
[cuda_dispatch(name = "dflash_conv_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDflashConv : GkDflashConv {
    [cuda_kernel(local_size_x = 256, name = "dflash_conv_cls_cuda")]
    def run {
        dflash_conv_body()
    }
}

//! the block drafter's head norm and rope (`GkDflashQkn`), the inverse norm `1 / sqrt` as the CPU pass spells it
[cuda_dispatch(name = "dflash_qkn_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDflashQkn : GkDflashQkn {
    [cuda_kernel(local_size_x = 256, name = "dflash_qkn_cls_cuda")]
    def run {
        dflash_qkn_body()
    }
}

//! a key tile of the block drafter's attention over its ring and its own rows (`GkDflashAttnTile`)
[cuda_dispatch(name = "dflash_attn_tile_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDflashAttnTile : GkDflashAttnTile {
    [cuda_kernel(local_size_x = 256, name = "dflash_attn_tile_cls_cuda")]
    def run {
        dflash_attn_tile_body()
    }
}

//! the attention's tiles joined a (row, head) (`GkDflashAttnMerge`)
[cuda_dispatch(name = "dflash_attn_merge_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDflashAttnMerge : GkDflashAttnMerge {
    [cuda_kernel(local_size_x = 256, name = "dflash_attn_merge_cls_cuda")]
    def run {
        dflash_attn_merge_body()
    }
}

//! the device selector's top-k (`GkDflashTopk`): a row's slices' lists, then the row's list off them
[cuda_dispatch(name = "dflash_topk_slices_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDflashTopkSlices : GkDflashTopk {
    [cuda_kernel(local_size_x = 256, name = "dflash_topk_slices_cls_cuda")]
    def run {
        topk_slices_body()
    }
}

//! the selector's greedy walk over the draft rows' top-k (`GkDflashWalk`), one workgroup
[cuda_dispatch(name = "dflash_walk_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDflashWalk : GkDflashWalk {
    override CONF = true

    [cuda_kernel(local_size_x = 256, name = "dflash_walk_cls_cuda")]
    def run {
        walk_body()
    }
}

//! the sampled walk (`GkDflashWalk` under `SOFT`): each position's draw from its candidates' softmax at `temp`, its q in `qo`
[cuda_dispatch(name = "dflash_walk_soft_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDflashWalkSoft : GkDflashWalk {
    override SOFT = true

    [cuda_kernel(local_size_x = 256, name = "dflash_walk_soft_cls_cuda")]
    def run {
        walk_body()
    }
}

//! the top-k's merge stage (`GkDflashTopk`): a workgroup a row over its slices' lists
[cuda_dispatch(name = "dflash_topk_merge_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDflashTopkMerge : GkDflashTopk {
    [cuda_kernel(local_size_x = 256, name = "dflash_topk_merge_cls_cuda")]
    def run {
        topk_merge_body()
    }
}

//! A trunk layer's rows into their part of the wide rows the drafter's context is joined from (`GkClampRows`): `rown` values a row, landed
//! every `hxs`, as they are
[cuda_dispatch(name = "dflash_take_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDflashTake : GkClampRows {
    override COPY = true
    override STRIDED = true

    [cuda_kernel(local_size_x = 256, name = "dflash_take_cls_cuda")]
    def run {
        clamp_rows_body()
    }
}

//! ... as halves (`GkClampRows`), the form a window's wide rows are multiplied in
[cuda_dispatch(name = "dflash_take_half_cls", kernel = "run", grid = "wgs", params = "wgs : int64")]
class CuDflashTakeHalf : GkClampRows {
    override OUT16 = true
    override STRIDED = true

    [cuda_kernel(local_size_x = 256, name = "dflash_take_half_cls_cuda")]
    def run {
        clamp_rows_body()
    }
}
