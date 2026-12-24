options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_math_gen_kq_grid shared public
options _function_length = 0   // kernel stub bodies are the domain shape

require dasllama/dasllama_lint public
require dasllama/dasllama_repack
require daslib/tune public  // [tune]/[tune_perm]/[tune_companion]; PUBLIC so the auto-policy infer pass reaches app roots that require this module
require dasllama/dasllama_tune_scope  // nolint:STYLE029,LINT019 — an ORDER dependency, not a symbol use: the dasllama [tune_scope] must be on the AST before this module's [tune] kernels pick their perms
require dasllama/dasllama_gemm_schema
require dasllama/dasllama_gemm_rows_rm  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_rows_sb  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_tile_grp  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_tile_sb  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_panel_bf16  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_tile_amx  // nolint:STYLE030 - its `def template` bodies are named by `src=` rows
require daslib/jobque_boost public
require dasllama/dasllama_math_gen_kq_ref

def iq3sq8_tileform_gen() : int => 0

def iq3sq8_amx_cfg_gen() : void {}

[hint(cold)]
def iq3sq8_witness_gen() : bool => false

def iq3sq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(33, kqg, ksg, mr, nsb, n, ngr, dst)
}

def iq3xxsq8_tileform_gen() : int => 0

def iq3xxsq8_amx_cfg_gen() : void {}

[hint(cold)]
def iq3xxsq8_witness_gen() : bool => false

def iq3xxsq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(34, kqg, ksg, mr, nsb, n, ngr, dst)
}

def iq2sq8_tileform_gen() : int => 0

def iq2sq8_amx_cfg_gen() : void {}

[hint(cold)]
def iq2sq8_witness_gen() : bool => false

def iq2sq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(23, kqg, ksg, mr, nsb, n, ngr, dst)
}

def iq2xsq8_tileform_gen() : int => 0

def iq2xsq8_amx_cfg_gen() : void {}

[hint(cold)]
def iq2xsq8_witness_gen() : bool => false

def iq2xsq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(24, kqg, ksg, mr, nsb, n, ngr, dst)
}

def iq2xxsq8_tileform_gen() : int => 0

def iq2xxsq8_amx_cfg_gen() : void {}

[hint(cold)]
def iq2xxsq8_witness_gen() : bool => false

def iq2xxsq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(25, kqg, ksg, mr, nsb, n, ngr, dst)
}

def iq3sq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(33, int64(iq3sq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq3xxsq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(34, int64(iq3xxsq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq2sq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(23, int64(iq2sq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq2xsq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(24, int64(iq2xsq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq2xxsq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(25, int64(iq2xxsq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq3sq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def iq3xxsq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def iq2sq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def iq2xsq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def iq2xxsq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3sq8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq3sq8_layout_gen()), IQ3S_QSB, IQ3S_SSB, KqTag_iq3s())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "iq3sq8_gemv_gen", src = "sbg_grid_gemv_template", bind = "fmt=iq3s"),
 tune_companion(fn = "iq3sq8_layout_gen", src = "grp_layout_template"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "iq3sq8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "iq3sq8_amx_cfg_gen", src = "amx_cfg_template"),
 tune_companion(fn = "iq3sq8_witness_gen", src = "amx_witness_template"),
 tune_companion(fn = "iq3sq8_panel_gen", src = "sbg_panel_template", bind = "fmt=iq3s"),
 tune_companion(fn = "iq3sq8_tile4_gen", src = "sbg_tile_template", bind = "fmt=iq3s;form=tile4"),
 tune(src = "sbg_tile_template", bind = "fmt=iq3s", fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3sq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(33, int64(iq3sq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3xxsq8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq3xxsq8_layout_gen()), IQ3XXS_QSB, IQ3XXS_SSB, KqTag_iq3xxs())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, grid = "vbmi", requires = "avx512vnni,avx512bw,avx512vbmi"),
 tune_companion(fn = "iq3xxsq8_gemv_gen", src = "sbg_grid_gemv_template", bind = "fmt=iq3xxs"),
 tune_companion(fn = "iq3xxsq8_layout_gen", src = "grp_layout_template"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "iq3xxsq8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "iq3xxsq8_amx_cfg_gen", src = "amx_cfg_template"),
 tune_companion(fn = "iq3xxsq8_witness_gen", src = "amx_witness_template"),
 tune_companion(fn = "iq3xxsq8_panel_gen", src = "sbg_panel_template", bind = "fmt=iq3xxs"),
 tune_companion(fn = "iq3xxsq8_tile4_gen", src = "sbg_tile_template", bind = "fmt=iq3xxs;form=tile4"),
 tune(src = "sbg_tile_template", bind = "fmt=iq3xxs", fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3xxsq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(34, int64(iq3xxsq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2sq8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq2sq8_layout_gen()), IQ2S_QSB, IQ2S_SSB, KqTag_iq2s())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, grid = "vbmi", requires = "avx512vnni,avx512bw,avx512vbmi"),
 tune_companion(fn = "iq2sq8_gemv_gen", src = "sbg_grid_gemv_template", bind = "fmt=iq2s"),
 tune_companion(fn = "iq2sq8_layout_gen", src = "grp_layout_template"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "iq2sq8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "iq2sq8_amx_cfg_gen", src = "amx_cfg_template"),
 tune_companion(fn = "iq2sq8_witness_gen", src = "amx_witness_template"),
 tune_companion(fn = "iq2sq8_panel_gen", src = "sbg_panel_template", bind = "fmt=iq2s"),
 tune_companion(fn = "iq2sq8_tile4_gen", src = "sbg_tile_template", bind = "fmt=iq2s;form=tile4"),
 tune(src = "sbg_tile_template", bind = "fmt=iq2s", fallback = "dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2sq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(23, int64(iq2sq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2xsq8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq2xsq8_layout_gen()), IQ2XS_QSB, IQ2XS_SSB, KqTag_iq2xs())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, grid = "vbmi", requires = "avx512vnni,avx512bw,avx512vbmi"),
 tune_companion(fn = "iq2xsq8_gemv_gen", src = "sbg_grid_gemv_template", bind = "fmt=iq2xs"),
 tune_companion(fn = "iq2xsq8_layout_gen", src = "grp_layout_template"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "iq2xsq8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "iq2xsq8_amx_cfg_gen", src = "amx_cfg_template"),
 tune_companion(fn = "iq2xsq8_witness_gen", src = "amx_witness_template"),
 tune_companion(fn = "iq2xsq8_panel_gen", src = "sbg_panel_template", bind = "fmt=iq2xs"),
 tune_companion(fn = "iq2xsq8_tile4_gen", src = "sbg_tile_template", bind = "fmt=iq2xs;form=tile4"),
 tune(src = "sbg_tile_template", bind = "fmt=iq2xs", fallback = "dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2xsq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(24, int64(iq2xsq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2xxsq8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq2xxsq8_layout_gen()), IQ2XXS_QSB, IQ2XXS_SSB, KqTag_iq2xxs())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, grid = "vbmi", requires = "avx512vnni,avx512bw,avx512vbmi"),
 tune_companion(fn = "iq2xxsq8_gemv_gen", src = "sbg_grid_gemv_template", bind = "fmt=iq2xxs"),
 tune_companion(fn = "iq2xxsq8_layout_gen", src = "grp_layout_template"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "iq2xxsq8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "iq2xxsq8_amx_cfg_gen", src = "amx_cfg_template"),
 tune_companion(fn = "iq2xxsq8_witness_gen", src = "amx_witness_template"),
 tune_companion(fn = "iq2xxsq8_panel_gen", src = "sbg_panel_template", bind = "fmt=iq2xxs"),
 tune_companion(fn = "iq2xxsq8_tile4_gen", src = "sbg_tile_template", bind = "fmt=iq2xxs;form=tile4"),
 tune(src = "sbg_tile_template", bind = "fmt=iq2xxs", fallback = "dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2xxsq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(25, int64(iq2xxsq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq1sq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def iq1sq8_tileform_gen() : int => 0

def iq1sq8_amx_cfg_gen() : void {}

def iq1sq8_witness_gen() : bool => false

def iq1sq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(13, kqg, ksg, mr, nsb, n, ngr, dst)
}

//! the iq1s tile panel decode, a group of `mr` rows (`tsb_unpack_bits`); its table indices stay scalars
[unsafe_deref, hint(no_auto_vectors, unsafe_range_check, noalias = kqg, noalias = ksg, noalias = dst)]
def iq1sq8_unpack_gen(kqg : uint8 const?; ksg : uint8 const?; var dst : uint8?; mr, nsb : int64) : void {
    unpack_grid1_panel(kqg, ksg, dst, mr, nsb, IQ1S_QSB, IQ1S_SSB, KqTag_iq1s())
}

def iq1sq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(13, int64(iq1sq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq1sq8_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, qp, sp, xqp, xsp, xbsp, n, rb, re, int64(iq1sq8_layout_gen()), IQ1S_QSB, IQ1S_SSB, KqTag_iq1s())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "iq1sq8_gemv_gen", src = "sb_rm_gemv_template", bind = "fmt=iq1s"),
 tune_companion(fn = "iq1sq8_layout_gen", src = "grp_layout_template"),
 tune_companion(fn = "iq1sq8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "iq1sq8_amx_cfg_gen", src = "sbg_cfg_template"),
 tune_companion(fn = "iq1sq8_witness_gen", src = "rm_witness_template"),
 tune_companion(fn = "iq1sq8_panel_gen", src = "sbg_panel_template"),
 tune_companion(fn = "iq1sq8_tile4_gen", src = "sbg_tile_template", bind = "fmt=iq1s"),
 tune_companion(fn = "iq1sq8_unpack_gen", src = "sbg_unpack_template", bind = "fmt=iq1s"),
 tune(src = "sbg_tile_template", bind = "fmt=iq1s", fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq1sq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(13, int64(iq1sq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq1mq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def iq1mq8_tileform_gen() : int => 0

def iq1mq8_amx_cfg_gen() : void {}

def iq1mq8_witness_gen() : bool => false

def iq1mq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(16, kqg, ksg, mr, nsb, n, ngr, dst)
}

//! the iq1m tile panel decode, a group of `mr` rows (`tsb_unpack_bits`); its table indices stay scalars
[unsafe_deref, hint(no_auto_vectors, unsafe_range_check, noalias = kqg, noalias = ksg, noalias = dst)]
def iq1mq8_unpack_gen(kqg : uint8 const?; ksg : uint8 const?; var dst : uint8?; mr, nsb : int64) : void {
    unpack_grid1_panel(kqg, ksg, dst, mr, nsb, IQ1M_QSB, IQ1M_SSB, KqTag_iq1m())
}

def iq1mq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(16, int64(iq1mq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq1mq8_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, qp, sp, xqp, xsp, xbsp, n, rb, re, int64(iq1mq8_layout_gen()), IQ1M_QSB, IQ1M_SSB, KqTag_iq1m())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "iq1mq8_gemv_gen", src = "sb_rm_gemv_template", bind = "fmt=iq1m"),
 tune_companion(fn = "iq1mq8_layout_gen", src = "grp_layout_template"),
 tune_companion(fn = "iq1mq8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "iq1mq8_amx_cfg_gen", src = "sbg_cfg_template"),
 tune_companion(fn = "iq1mq8_witness_gen", src = "rm_witness_template"),
 tune_companion(fn = "iq1mq8_panel_gen", src = "sbg_panel_template"),
 tune_companion(fn = "iq1mq8_tile4_gen", src = "sbg_tile_template", bind = "fmt=iq1m"),
 tune_companion(fn = "iq1mq8_unpack_gen", src = "sbg_unpack_template", bind = "fmt=iq1m"),
 tune(src = "sbg_tile_template", bind = "fmt=iq1m", fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq1mq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(16, int64(iq1mq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}
