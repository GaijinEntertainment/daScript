options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_math_gen_kq_nibble shared public
options _function_length = 0   // kernel stub bodies are the domain shape

require dasllama/dasllama_lint public
require daslib/tune public  // [tune]/[tune_perm]/[tune_companion]; PUBLIC so the auto-policy infer pass reaches app roots that require this module
require dasllama/dasllama_tune_scope  // nolint:STYLE029,LINT019 — an ORDER dependency, not a symbol use: the dasllama [tune_scope] must be on the AST before this module's [tune] kernels pick their perms
require dasllama/dasllama_gemm_schema
require dasllama/dasllama_gemm_rows_rm  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_tile_grp  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_tile_sb  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_panel_bf16  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_tile_amx  // nolint:STYLE030 - its `def template` bodies are named by `src=` rows
require daslib/jobque_boost public
require dasllama/dasllama_math_gen_kq_ref

def q40q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def nv4q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def q40q8_tileform_gen() : int => 0

def q40q8_amx_cfg_gen() : void {}

[hint(cold)]
def q40q8_witness_gen() : bool => false

def q40q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(40, kqg, ksg, mr, nsb, n, ngr, dst)
}

def nv4q8_tileform_gen() : int => 0

def nv4q8_amx_cfg_gen() : void {}

[hint(cold)]
def nv4q8_witness_gen() : bool => false

def nv4q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(49, kqg, ksg, mr, nsb, n, ngr, dst)
}

def iq4xsq8_tileform_gen() : int => 0

def iq4xsq8_amx_cfg_gen() : void {}

[hint(cold)]
def iq4xsq8_witness_gen() : bool => false

def iq4xsq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(44, kqg, ksg, mr, nsb, n, ngr, dst)
}

def iq3s4q8_tileform_gen() : int => 0

def iq3s4q8_amx_cfg_gen() : void {}

[hint(cold)]
def iq3s4q8_witness_gen() : bool => false

def iq3s4q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(35, kqg, ksg, mr, nsb, n, ngr, dst)
}

def iq4nlq8_tileform_gen() : int => 0

def iq4nlq8_amx_cfg_gen() : void {}

[hint(cold)]
def iq4nlq8_witness_gen() : bool => false

def iq4nlq8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(45, kqg, ksg, mr, nsb, n, ngr, dst)
}

def tq2q8_tileform_gen() : int => 0

def tq2q8_amx_cfg_gen() : void {}

def tq2q8_witness_gen() : bool => false

def tq2q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(22, kqg, ksg, mr, nsb, n, ngr, dst)
}

def tq1q8_tileform_gen() : int => 0

def tq1q8_amx_cfg_gen() : void {}

def tq1q8_witness_gen() : bool => false

def tq1q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(21, kqg, ksg, mr, nsb, n, ngr, dst)
}

def q40q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(40, int64(q40q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def nv4q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(49, int64(nv4q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq4xsq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(44, int64(iq4xsq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq3s4q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(35, int64(iq3s4q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq4nlq8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(45, int64(iq4nlq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def tq2q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(22, int64(tq2q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def tq1q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(21, int64(tq1q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def iq4xsq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def iq3s4q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def iq4nlq8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def tq2q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def tq1q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q40q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(q40q8_layout_gen()), Q40_QSB, Q40_SSB, KqTag_q40())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "q40q8_gemv_gen", src = "sbg_gemv_template", bind = "fmt=q40"),
 tune_companion(fn = "q40q8_layout_gen", src = "grp_layout_template"),
 tune_companion(fn = "q40q8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "q40q8_amx_cfg_gen", src = "amx_cfg_template"),
 tune_companion(fn = "q40q8_witness_gen", src = "amx_witness_template"),
 tune_companion(fn = "q40q8_panel_gen", src = "sbg_panel_template", bind = "fmt=q40"),
 tune_companion(fn = "q40q8_tile4_gen", src = "sbg_tile_template", bind = "fmt=q40;form=tile4"),
 tune(src = "sbg_tile_template", bind = "fmt=q40", fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q40q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(40, int64(q40q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def nv4q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(nv4q8_layout_gen()), NV4_QSB, NV4_SSB, KqTag_nv4())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "nv4q8_gemv_gen", src = "sbg_gemv_template", bind = "fmt=nv4"),
 tune_companion(fn = "nv4q8_layout_gen", src = "grp_layout_template"),
 tune_companion(fn = "nv4q8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "nv4q8_amx_cfg_gen", src = "amx_cfg_template"),
 tune_companion(fn = "nv4q8_witness_gen", src = "amx_witness_template"),
 tune_companion(fn = "nv4q8_panel_gen", src = "sbg_panel_template", bind = "fmt=nv4"),
 tune_companion(fn = "nv4q8_tile4_gen", src = "sbg_tile_template", bind = "fmt=nv4;form=tile4"),
 tune(src = "sbg_tile_template", bind = "fmt=nv4", fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def nv4q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(49, int64(nv4q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4xsq8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq4xsq8_layout_gen()), IQ4XS_QSB, IQ4XS_SSB, KqTag_iq4xs())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "iq4xsq8_gemv_gen", src = "sbg_gemv_template", bind = "fmt=iq4xs"),
 tune_companion(fn = "iq4xsq8_layout_gen", src = "grp_layout_template"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "iq4xsq8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "iq4xsq8_amx_cfg_gen", src = "amx_cfg_template"),
 tune_companion(fn = "iq4xsq8_witness_gen", src = "amx_witness_template"),
 tune_companion(fn = "iq4xsq8_panel_gen", src = "sbg_panel_template", bind = "fmt=iq4xs"),
 tune_companion(fn = "iq4xsq8_tile4_gen", src = "sbg_tile_template", bind = "fmt=iq4xs;form=tile4"),
 tune(src = "sbg_tile_template", bind = "fmt=iq4xs", fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4xsq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(44, int64(iq4xsq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3s4q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq3s4q8_layout_gen()), IQ4XS_QSB, IQ4XS_SSB, KqTag_iq3s4())
}

//! iq3s4's tile: iq4xs's grid over the iq3s4 codebook (the served form of an IQ3_S expert stack on the CPU rail).
[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "iq3s4q8_gemv_gen", src = "sbg_gemv_template", bind = "fmt=iq3s4"),
 tune_companion(fn = "iq3s4q8_layout_gen", src = "grp_layout_template"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "iq3s4q8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "iq3s4q8_amx_cfg_gen", src = "amx_cfg_template"),
 tune_companion(fn = "iq3s4q8_witness_gen", src = "amx_witness_template"),
 tune_companion(fn = "iq3s4q8_panel_gen", src = "sbg_panel_template", bind = "fmt=iq3s4"),
 tune_companion(fn = "iq3s4q8_tile4_gen", src = "sbg_tile_template", bind = "fmt=iq3s4;form=tile4"),
 tune(src = "sbg_tile_template", bind = "fmt=iq3s4", fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3s4q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(35, int64(iq3s4q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4nlq8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(iq4nlq8_layout_gen()), Q40_QSB, Q40_SSB, KqTag_iq4nl())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "iq4nlq8_gemv_gen", src = "sbg_gemv_template", bind = "fmt=iq4nl"),
 tune_companion(fn = "iq4nlq8_layout_gen", src = "grp_layout_template"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "iq4nlq8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "iq4nlq8_amx_cfg_gen", src = "amx_cfg_template"),
 tune_companion(fn = "iq4nlq8_witness_gen", src = "amx_witness_template"),
 tune_companion(fn = "iq4nlq8_panel_gen", src = "sbg_panel_template", bind = "fmt=iq4nl"),
 tune_companion(fn = "iq4nlq8_tile4_gen", src = "sbg_tile_template", bind = "fmt=iq4nl;form=tile4"),
 tune(src = "sbg_tile_template", bind = "fmt=iq4nl", fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4nlq8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(45, int64(iq4nlq8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tq2q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(tq2q8_layout_gen()), TQ2_QSB, TQ2_SSB, KqTag_tq2())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "tq2q8_gemv_gen", src = "sbg_gemv_template", bind = "fmt=tq2"),
 tune_companion(fn = "tq2q8_layout_gen", src = "grp_layout_template"),
 tune_companion(fn = "tq2q8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "tq2q8_amx_cfg_gen", src = "sbg_cfg_template"),
 tune_companion(fn = "tq2q8_witness_gen", src = "rm_witness_template"),
 tune_companion(fn = "tq2q8_panel_gen", src = "sbg_panel_template"),
 tune_companion(fn = "tq2q8_tile4_gen", src = "sbg_tile_template", bind = "fmt=tq2"),
 tune(src = "sbg_tile_template", bind = "fmt=tq2", fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tq2q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(22, int64(tq2q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tq1q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(tq1q8_layout_gen()), TQ1_QSB, TQ1_SSB, KqTag_tq1())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "tq1q8_gemv_gen", src = "sbg_gemv_template", bind = "fmt=tq1"),
 tune_companion(fn = "tq1q8_layout_gen", src = "grp_layout_template"),
 tune_companion(fn = "tq1q8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "tq1q8_amx_cfg_gen", src = "sbg_cfg_template"),
 tune_companion(fn = "tq1q8_witness_gen", src = "rm_witness_template"),
 tune_companion(fn = "tq1q8_panel_gen", src = "sbg_panel_template"),
 tune_companion(fn = "tq1q8_tile4_gen", src = "sbg_tile_template", bind = "fmt=tq1"),
 tune(src = "sbg_tile_template", bind = "fmt=tq1", fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tq1q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(21, int64(tq1q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}
