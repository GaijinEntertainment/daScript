options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_math_gen_kq_k shared public
options _function_length = 0   // kernel stub bodies are the domain shape

require dasllama/dasllama_lint public
require daslib/tune public  // [tune]/[tune_perm]/[tune_companion]; PUBLIC so the auto-policy infer pass reaches app roots that require this module
require dasllama/dasllama_tune_scope  // nolint:STYLE029,LINT019 — an ORDER dependency, not a symbol use: the dasllama [tune_scope] must be on the AST before this module's [tune] kernels pick their perms
require dasllama/dasllama_gemm_schema
require dasllama/dasllama_gemm_tile_grp  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_tile_sb  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_panel_bf16  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_tile_amx  // nolint:STYLE030 - its `def template` bodies are named by `src=` rows
require daslib/jobque_boost public
require dasllama/dasllama_math_gen_kq_ref

//! The per-format K-quant layout companions: plane interleave (mr) each format's stamped kernels
//! read. Each format tunes separately and takes its own winner's mr — k5/k6 tiles prefer grp4
//! while q8 crowns grp8 (M1, 2026-07-12). Reference bodies = grp4, declining in lockstep.
def k4q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def k5q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def k6q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

//! The kq families' amx companions (the amx_bf16 leg): tileform = the operand form (0 = quant planes +
//! Q8_K; N = a bf16 panel of N groups + bf16 activations, a tile call covering amx_bf16_tile_tokens()),
//! amx_cfg = the per-chunk LDTILECFG, witness = the XTILEDATA grant.
def k4q8_tileform_gen() : int => 0

def k4q8_amx_cfg_gen() : void {}

[hint(cold)]
def k4q8_witness_gen() : bool => false

def k5q8_tileform_gen() : int => 0

def k5q8_amx_cfg_gen() : void {}

[hint(cold)]
def k5q8_witness_gen() : bool => false

def k6q8_tileform_gen() : int => 0

def k6q8_amx_cfg_gen() : void {}

[hint(cold)]
def k6q8_witness_gen() : bool => false

def k3q8_tileform_gen() : int => 0

def k3q8_amx_cfg_gen() : void {}

[hint(cold)]
def k3q8_witness_gen() : bool => false

def k3q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(3, kqg, ksg, mr, nsb, n, ngr, dst)
}

def k2q8_tileform_gen() : int => 0

def k2q8_amx_cfg_gen() : void {}

[hint(cold)]
def k2q8_witness_gen() : bool => false

def k2q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(2, kqg, ksg, mr, nsb, n, ngr, dst)
}

//! the tile4 stubs read the packed group, or the byte-expanded group where the family's tile reads a byte panel (kq_reads_packed_planes)
def k4q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(4, int64(k4q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def k5q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(5, int64(k5q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def k6q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(6, int64(k6q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def k3q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(3, int64(k3q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def k2q8_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(2, int64(k2q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

def k4q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(4, kqg, ksg, mr, nsb, n, ngr, dst)
}

def k5q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(5, kqg, ksg, mr, nsb, n, ngr, dst)
}

def k6q8_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) : void {
    kq_panel_rows_bf16(6, kqg, ksg, mr, nsb, n, ngr, dst)
}

def k3q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

def k2q8_layout_gen() : int => q8q8_repack_type(GEMM_REFERENCE_MR()).interleave

//! The K-quant GEMV kernels (kq stage 4): rows [rb, re) of one plane-region pair off the grp<mr>
//! kq planes (each format's OWN layout companion). Reference bodies = kq_gemv_ref,
//! declining in lockstep. Not `private`: they ARE the kq_rows_* slots.
[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k4q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(k4q8_layout_gen()), K4_QSB, K4_SSB, KqTag_k4())
}

[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k5q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(k5q8_layout_gen()), K5_QSB, K5_SSB, KqTag_k5())
}

[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k6q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(k6q8_layout_gen()), K6_QSB, K6_SSB, KqTag_k6())
}

// The kq tune grids (one [tune] family per format): kstep pinned 1, ONE seat per ISA tier —
// mr4/nrsplit clones pruned (no box ever crowned one outside noise; the race exists only where
// an ISA unlock changes the kernel). bias128 rows absent — kq planes are natively unsigned.

//! The K-quant TILE kernels (kq batch family): 4 tokens x mr rows per call — kqg is the group's
//! QUANT panel (k4 the packed grp<mr> plane; k5/k6 a BYTE-EXPANDED scratch unpacked once per
//! (group, token-block)). One call is bit-exact vs 4 per-token GEMVs over the same weights.
[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "k4q8_gemv_gen", src = "sbg_gemv_template", bind = "fmt=k4"),
 tune_companion(fn = "k4q8_layout_gen", src = "grp_layout_template"),
 tune_companion(fn = "k4q8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "k4q8_amx_cfg_gen", src = "amx_cfg_template"),
 tune_companion(fn = "k4q8_witness_gen", src = "amx_witness_template"),
 tune_companion(fn = "k4q8_panel_gen", src = "sbg_panel_template", bind = "fmt=k4"),
 tune_companion(fn = "k4q8_tile4_gen", src = "sbg_tile_template", bind = "fmt=k4;form=tile4"),
 tune(src = "sbg_tile_template", bind = "fmt=k4", fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k4q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(4, int64(k4q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "k5q8_gemv_gen", src = "sbg_gemv_template", bind = "fmt=k5"),
 tune_companion(fn = "k5q8_layout_gen", src = "grp_layout_template"),
 tune_companion(fn = "k5q8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "k5q8_amx_cfg_gen", src = "amx_cfg_template"),
 tune_companion(fn = "k5q8_witness_gen", src = "amx_witness_template"),
 tune_companion(fn = "k5q8_panel_gen", src = "sbg_panel_template", bind = "fmt=k5"),
 tune_companion(fn = "k5q8_tile4_gen", src = "sbg_tile_template", bind = "fmt=k5;form=tile4"),
 tune(src = "sbg_tile_template", bind = "fmt=k5", fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k5q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(5, int64(k5q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "k6q8_gemv_gen", src = "sbg_gemv_template", bind = "fmt=k6"),
 tune_companion(fn = "k6q8_layout_gen", src = "grp_layout_template"),
 tune_companion(fn = "k6q8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "k6q8_amx_cfg_gen", src = "amx_cfg_template"),
 tune_companion(fn = "k6q8_witness_gen", src = "amx_witness_template"),
 tune_companion(fn = "k6q8_panel_gen", src = "sbg_panel_template", bind = "fmt=k6"),
 tune_companion(fn = "k6q8_tile4_gen", src = "sbg_tile_template", bind = "fmt=k6;form=tile4"),
 tune(src = "sbg_tile_template", bind = "fmt=k6", fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k6q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(6, int64(k6q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k3q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    kq_gemv_ref(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, int64(k3q8_layout_gen()), K3_QSB, K3_SSB, KqTag_k3())
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "k3q8_gemv_gen", src = "sbg_gemv_template", bind = "fmt=k3"),
 tune_companion(fn = "k3q8_layout_gen", src = "grp_layout_template"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "k3q8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "k3q8_amx_cfg_gen", src = "amx_cfg_template"),
 tune_companion(fn = "k3q8_witness_gen", src = "amx_witness_template"),
 tune_companion(fn = "k3q8_panel_gen", src = "sbg_panel_template", bind = "fmt=k3"),
 tune_companion(fn = "k3q8_tile4_gen", src = "sbg_tile_template", bind = "fmt=k3;form=tile4"),
 tune(src = "sbg_tile_template", bind = "fmt=k3", fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k3q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(3, int64(k3q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}

[unsafe_deref, hint(unsafe_range_check, noalias = kqp, noalias = ksp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k2q8_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    let mr = int64(k2q8_layout_gen())
    let nsb = n / 256l
    unsafe {
        for (i in range64(rb, re)) {
            let g = i / mr
            yp[i] = k2_grp_row_dot(kqp + g * mr * nsb * K2_QSB, ksp + g * mr * nsb * K2_SSB, i % mr, mr, xqp, xsp, xbsp, n)
        }
    }
}

[tune_perm(mr = 8, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "k2q8_gemv_gen", src = "sbg_gemv_template", bind = "fmt=k2"),
 tune_companion(fn = "k2q8_layout_gen", src = "grp_layout_template"),
 tune_perm(dot = "amx_bf16", width = 512, mr = 16, kstep = 1, nrsplit = 2, requires = "amx-bf16,avx512bf16,avx512vnni"),
 tune_companion(fn = "k2q8_tileform_gen", src = "sbg_tileform_template"),
 tune_companion(fn = "k2q8_amx_cfg_gen", src = "amx_cfg_template"),
 tune_companion(fn = "k2q8_witness_gen", src = "amx_witness_template"),
 tune_companion(fn = "k2q8_panel_gen", src = "sbg_panel_template", bind = "fmt=k2"),
 tune_companion(fn = "k2q8_tile4_gen", src = "sbg_tile_template", bind = "fmt=k2;form=tile4"),
 tune(src = "sbg_tile_template", bind = "fmt=k2", fallback = "dot_maddubs_width256_mr8;mr8"),
 hint(unsafe_range_check, noalias = kqg, noalias = ksg, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k2q8_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, t0 : int64) : void {
    kq_tile_ref(2, int64(k2q8_layout_gen()), yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, t0)
}
