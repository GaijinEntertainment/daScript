options gen2
options indenting = 4
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward
options disable_auto_inline

//! The Metal home's tower stamps on the rail: the kernels a shared tower chain body (`dasllama_tower_chains*`) dispatches on
//! `MtRail` beyond the TTS driver's, each on the template the discrete homes stamp under the same dispatch name
//! (`dasllama_gpu_kernels_common`), with the discrete homes' constants and workgroup counts.
module dasllama_metal_classes_tower shared public

require dasllama/dasllama_lint public
require metal/msl_shader
require metal/das_metal_boost
require daslib/shader_lingua_franca
require dasllama/dasllama_metal_rail public
require dasllama/dasllama_metal_dispatch
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gpu_kernels_common public
require daslib/templates
require daslib/typemacro_boost
require math

//! the Zapformer front's first conv (stride 1, two zero rows above the time axis, one column each side of the mel axis) as the
//! f16 GEMM's feed (`GkIm2col2d`)
[metal_rail_dispatch(name = "tower_im2col_zk1_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerIm2colZk1 : GkIm2col2d {
    typedef OT = float16
    override STRIDE = 1u
    override PAD_T = 2u
    override PAD_B = 0u
    override PAD_L = 1u
    override PAD_R = 1u

    [metal_kernel(name = "tower_im2col_zk1_cls_msl")]
    def run {
        im2col2d_body()
    }
}

//! the Zapformer front's stride-2 convs (one zero row each side of the time axis, the mel axis unpadded) as the f16 GEMM's
//! feed (`GkIm2col2d`)
[metal_rail_dispatch(name = "tower_im2col_zk2_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerIm2colZk2 : GkIm2col2d {
    typedef OT = float16
    override STRIDE = 2u
    override PAD_T = 1u
    override PAD_B = 1u
    override PAD_L = 0u
    override PAD_R = 0u

    [metal_kernel(name = "tower_im2col_zk2_cls_msl")]
    def run {
        im2col2d_body()
    }
}

//! the Zapformer ConvNeXt's causal depthwise 3x3 (stride 1, two zero rows above the time axis, one column each side) over
//! channel-major taps (`GkDwConv2d`)
[metal_rail_dispatch(name = "tower_dw_conv_zk1_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerDwConvZk1 : GkDwConv2d {
    override STRIDE = 1u
    override PAD_T = 2u
    override PAD_B = 0u
    override PAD_L = 1u
    override PAD_R = 1u

    [metal_kernel(name = "tower_dw_conv_zk1_cls_msl")]
    def run {
        dw_conv2d_body()
    }
}

//! the subsample stack's feature rows, each frame's channels major (`GkFeatShuffle`)
[metal_rail_dispatch(name = "tower_feat_shuffle_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerFeatShuffle : GkFeatShuffle {
    [metal_kernel(name = "tower_feat_shuffle_cls_msl")]
    def run {
        feat_shuffle_body()
    }
}

//! the bias row then the Zapformer's SwishR (`GkBiasAct`)
[metal_rail_dispatch(name = "tower_bias_act_swr_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerBiasActSwr : GkBiasAct {
    override SHIFTED = 1

    [metal_kernel(name = "tower_bias_act_swr_cls_msl")]
    def run {
        bias_act_body()
    }
}

//! the bias row then the Zapformer ConvNeXt's SwishL (`GkBiasAct`)
[metal_rail_dispatch(name = "tower_bias_act_swl_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerBiasActSwl : GkBiasAct {
    override SHIFTED = 2

    [metal_kernel(name = "tower_bias_act_swl_cls_msl")]
    def run {
        bias_act_body()
    }
}

//! the Zapformer's SwishR alone (`GkBiasAct`)
[metal_rail_dispatch(name = "tower_act_swr_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerActSwr : GkBiasAct {
    override BIAS = false
    override SHIFTED = 1

    [metal_kernel(name = "tower_act_swr_cls_msl")]
    def run {
        bias_act_body()
    }
}

//! the activation `pa.act` names alone (`GkBiasAct`)
[metal_rail_dispatch(name = "tower_act_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerAct : GkBiasAct {
    override BIAS = false

    [metal_kernel(name = "tower_act_cls_msl")]
    def run {
        bias_act_body()
    }
}

//! the Zapformer's value and output gates: value rows times the sigmoid of gate rows over two strided planes (`GkGatedSpan`)
[metal_rail_dispatch(name = "tower_gate_span_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerGateSpan : GkGatedSpan {
    [metal_kernel(name = "tower_gate_span_cls_msl")]
    def run {
        gated_span_body()
    }
}

//! the Zapformer conv module's gate: the column-mean row added to each value row ahead of the sigmoid gate (`GkGatedSpan`)
[metal_rail_dispatch(name = "tower_gate_span_row_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerGateSpanRow : GkGatedSpan {
    override ROW = true

    [metal_kernel(name = "tower_gate_span_row_cls_msl")]
    def run {
        gated_span_body()
    }
}

//! the f16 feed of a clamped GEMM input: the input bounds applied on the way into the f16 tile (`GkClampRows`)
[metal_rail_dispatch(name = "tower_clamp_cvt_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerClampCvt : GkClampRows {
    override OUT16 = true

    [metal_kernel(name = "tower_clamp_cvt_cls_msl")]
    def run {
        clamp_rows_body()
    }
}

//! f16 rows widened to f32 rows, the f32 tile's feed off an f16 one (`GkClampRows`)
[metal_rail_dispatch(name = "tower_widen16_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerWiden16 : GkClampRows {
    override IN16 = true
    override COPY = true

    [metal_kernel(name = "tower_widen16_cls_msl")]
    def run {
        clamp_rows_body()
    }
}

//! rows times a scalar, the bias row subtracted and the scale row applied under `pa.std` (`GkAffineRows`)
[metal_rail_dispatch(name = "tower_affine_rows_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerAffineRows : GkAffineRows {
    [metal_kernel(name = "tower_affine_rows_cls_msl")]
    def run {
        affine_rows_body()
    }
}

//! the weighted rms rows alone, a threadgroup a row (`GkPostAddLn`, ADD off)
[metal_rail_dispatch(name = "tower_rms_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerRms : GkPostAddLn {
    override ADD = false
    override RMS = true

    [metal_kernel(name = "tower_rms_cls_msl")]
    def run {
        post_add_ln_body()
    }
}

//! the plain seam x += ascale . y with the next rms behind it, no bias row (`GkPostAddLn`)
[metal_rail_dispatch(name = "tower_post_add_plain_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerPostAddPlain : GkPostAddLn {
    override RMS = true
    override BIAS = false

    [metal_kernel(name = "tower_post_add_plain_cls_msl")]
    def run {
        post_add_ln_body()
    }
}

//! GigaAM's depthwise conv: centered over tap-major taps, the bias first and no epilogue (`GkDwConvRows`)
[metal_rail_dispatch(name = "tower_ga_dw_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerGaDw : GkDwConvRows {
    override FORM = 3
    override TAP_MAJOR = true

    [metal_kernel(name = "tower_ga_dw_cls_msl")]
    def run {
        dw_conv_rows_body()
    }
}

//! the compact rows onto the attention's padded panel (`GkRestride`)
[metal_rail_dispatch(name = "tower_hpad_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerHeadPad : GkRestride {
    [metal_kernel(name = "tower_hpad_cls_msl")]
    def run {
        restride_body()
    }
}

//! the padded panel's rows back compact (`GkRestride`)
[metal_rail_dispatch(name = "tower_hunpad_cls", kernel = "run", grid = "wgs", params = "wgs : int64", tg = 256)]
class MtTowerHeadUnpad : GkRestride {
    override PAD = false

    [metal_kernel(name = "tower_hunpad_cls_msl")]
    def run {
        restride_body()
    }
}
