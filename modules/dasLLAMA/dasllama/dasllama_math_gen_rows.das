options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_math_gen_rows shared public
options _function_length = 0   // kernel stub bodies are the domain shape

require dasllama/dasllama_lint public
require dasllama/dasllama_math_default  // the row-major tail dots of the slot walks
require daslib/tune public  // [tune]/[tune_perm]/[tune_companion]; PUBLIC so the auto-policy infer pass reaches app roots that require this module
require dasllama/dasllama_tune_scope  // nolint:STYLE029,LINT019 — an ORDER dependency, not a symbol use: the dasllama [tune_scope] must be on the AST before this module's [tune] kernels pick their perms
require dasllama/dasllama_gemm_schema
require dasllama/dasllama_gemm_rows_rm  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require daslib/jobque_boost public

//! the row-major families' witness companions: the reference body reads false, a stamped perm's true
def q8q8_rm_witness_gen() : bool => false

def iq4nl32q8_rm_witness_gen() : bool => false

def q4032q8_rm_witness_gen() : bool => false

def q51q8_rm_witness_gen() : bool => false

def q5032q8_rm_witness_gen() : bool => false

def mx4q8_rm_witness_gen() : bool => false

def mlx4q8_rm_witness_gen() : bool => false

def mlx8q8_rm_witness_gen() : bool => false

def mlx4bq8_rm_witness_gen() : bool => false

def mlx8bq8_rm_witness_gen() : bool => false

def mlx6bq8_rm_witness_gen() : bool => false

//! the four-token tile of the row-major q8 kernel (the q8q8_rm_gemv_gen family's companion): token t's row at yp + t * d
[unsafe_deref, hint(unsafe_range_check, noalias = wp, noalias = sp, noalias = xqp, noalias = xsp)]
def q8q8_rm_tile4_gen(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; n, d : int64) : void {
    let nb = n / 32l
    for (t in range64(4l)) {
        for (r in range64(d)) {
            unsafe {
                yp[t * d + r] = dot_q8q8_f16s(wp + r * n, sp + r * nb, xqp + t * n, xsp + t * nb, n)
            }
        }
    }
}

[unsafe_deref, tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "q8q8_rm_tile4_gen", src = "q8q8_rm_tile4_template"),
 tune_companion(fn = "q8q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "q8q8_rm_gemv_template",
      fallback = "dot_vpdpbusd_width512_mr16_accs2;dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = wp, noalias = sp, noalias = xqp, noalias = xsp)]
def q8q8_rm_gemv_gen(var yp : float?; wp : int8 const?; sp : uint16 const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64) : void {
    let nb = n / 32l
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_q8q8_f16s(wp + r * n, sp + r * nb, xqp, xsp, n)
        }
    }
}

//! the row-major per-32 and MXFP4 kernels over the DEVICE planes (the disk order): the 9-argument kq rows contract, the sums plane unread
[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4nl32q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    let nb = n / 32l
    for (t in range64(4l)) {
        for (r in range64(d)) {
            unsafe {
                yp[t * d + r] = dot_iq4nl32q8_scalar(qp + r * nb * IQ4NL32_QB, sp + r * nb * IQ4NL32_SB, xqp + t * n, xsp + t * nb, n)
            }
        }
    }
}

[unsafe_deref, tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "iq4nl32q8_rm_tile4_gen", src = "b32_rm_tile4_template", bind = "fmt=iq4nl32"),
 tune_companion(fn = "iq4nl32q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "b32_rm_gemv_template", bind = "fmt=iq4nl32",
      fallback = "dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8_accs1;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4nl32q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    let nb = n / 32l
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_iq4nl32q8_scalar(qp + r * nb * IQ4NL32_QB, sp + r * nb * IQ4NL32_SB, xqp, xsp, n)
        }
    }
}

[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q4032q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    let nb = n / 32l
    for (t in range64(4l)) {
        for (r in range64(d)) {
            unsafe {
                yp[t * d + r] = dot_q4032q8_scalar(qp + r * nb * Q4032_QB, sp + r * nb * IQ4NL32_SB, xqp + t * n, xsp + t * nb, n)
            }
        }
    }
}

[unsafe_deref, tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "q4032q8_rm_tile4_gen", src = "b32_rm_tile4_template", bind = "fmt=q4032"),
 tune_companion(fn = "q4032q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "b32_rm_gemv_template", bind = "fmt=q4032",
      fallback = "dot_vpdpbusd_width256_mr8_accs1;dot_maddubs_width256_mr8_accs2;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q4032q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    let nb = n / 32l
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_q4032q8_scalar(qp + r * nb * Q4032_QB, sp + r * nb * IQ4NL32_SB, xqp, xsp, n)
        }
    }
}

[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q51q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    let nb = n / 32l
    for (t in range64(4l)) {
        for (r in range64(d)) {
            unsafe {
                yp[t * d + r] = dot_q51q8_scalar(qp + r * nb * Q51_QPB, sp + r * nb * Q51_SPB, xqp + t * n, xsp + t * nb, n)
            }
        }
    }
}

[unsafe_deref, tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_companion(fn = "q51q8_rm_tile4_gen", src = "b32_rm_tile4_template", bind = "fmt=q51"),
 tune_companion(fn = "q51q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "b32_rm_gemv_template", bind = "fmt=q51",
      fallback = "dot_vpdpbusd_width256_mr8_accs2;dot_maddubs_width256_mr8_accs2;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q51q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    let nb = n / 32l
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_q51q8_scalar(qp + r * nb * Q51_QPB, sp + r * nb * Q51_SPB, xqp, xsp, n)
        }
    }
}

[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q5032q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    let nb = n / 32l
    for (t in range64(4l)) {
        for (r in range64(d)) {
            unsafe {
                yp[t * d + r] = dot_q5032q8_scalar(qp + r * nb * Q5032_QB, sp + r * nb * Q5032_SB, xqp + t * n, xsp + t * nb, n)
            }
        }
    }
}

[unsafe_deref, tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "q5032q8_rm_tile4_gen", src = "b32_rm_tile4_template", bind = "fmt=q5032"),
 tune_companion(fn = "q5032q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "b32_rm_gemv_template", bind = "fmt=q5032",
      fallback = "dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8_accs2;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q5032q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    let nb = n / 32l
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_q5032q8_scalar(qp + r * nb * Q5032_QB, sp + r * nb * Q5032_SB, xqp, xsp, n)
        }
    }
}

[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mx4q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    let nb = n / 32l
    var lut = mx4_lut()
    for (t in range64(4l)) {
        for (r in range64(d)) {
            unsafe {
                yp[t * d + r] = dot_mx4q8_scalar(addr(lut[0]), qp + r * nb * MX4_QB, sp + r * nb * MX4_SB, xqp + t * n, xsp + t * nb, n)
            }
        }
    }
}

[unsafe_deref, tune_perm(dot = "vpdpbusd", width = 256, mr = 8, requires = "avxvnni|avx512vnni"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_companion(fn = "mx4q8_rm_tile4_gen", src = "b32_rm_tile4_template", bind = "fmt=mx4"),
 tune_companion(fn = "mx4q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "b32_rm_gemv_template", bind = "fmt=mx4",
      fallback = "dot_vpdpbusd_width256_mr8;dot_maddubs_width256_mr8_accs1;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mx4q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    let nb = n / 32l
    var lut = mx4_lut()
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_mx4q8_scalar(addr(lut[0]), qp + r * nb * MX4_QB, sp + r * nb * MX4_SB, xqp, xsp, n)
        }
    }
}

//! the affine row-major families' reference rows over the disk-order planes (the device layout: no repack interleaves an
//! affine plane): rows [rb, re) against activation row `xqp`, a row's `dot_mlxq8_scalar`
[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp)]
def private mlx_rm_rows_ref(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64; f : auto(TT)) {
    let nb = n / 32l
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_mlxq8_scalar(qp + r * nb * b32_qb(f), sp + r * nb * MLX_SB, xqp, xsp, n, f)
        }
    }
}

//! the affine four-token tile's reference: token t's rows at yp + t * d, each `mlx_rm_rows_ref` over activation row t
def private mlx_rm_tile4_ref(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; n, d : int64; f : auto(TT)) {
    let nb = n / 32l
    for (t in range64(4l)) {
        unsafe {
            mlx_rm_rows_ref(yp + t * d, qp, sp, xqp + t * n, xsp + t * nb, n, 0l, d, f)
        }
    }
}

[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx4q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    mlx_rm_tile4_ref(yp, qp, sp, xqp, xsp, n, d, KqTag_mlx4())
}

[tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_companion(fn = "mlx4q8_rm_tile4_gen", src = "b32_rm_tile4_template", bind = "fmt=mlx4"),
 tune_companion(fn = "mlx4q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "b32_rm_gemv_template", bind = "fmt=mlx4",
      fallback = "dot_vpdpbusd_width256_mr8_accs1;dot_maddubs_width256_mr8_accs2;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx4q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    mlx_rm_rows_ref(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_mlx4())
}

[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx8q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    mlx_rm_tile4_ref(yp, qp, sp, xqp, xsp, n, d, KqTag_mlx8())
}

[tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "mlx8q8_rm_tile4_gen", src = "b32_rm_tile4_template", bind = "fmt=mlx8"),
 tune_companion(fn = "mlx8q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "b32_rm_gemv_template", bind = "fmt=mlx8",
      fallback = "dot_vpdpbusd_width256_mr8_accs1;dot_maddubs_width256_mr8_accs2;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx8q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    mlx_rm_rows_ref(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_mlx8())
}

[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx4bq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    mlx_rm_tile4_ref(yp, qp, sp, xqp, xsp, n, d, KqTag_mlx4b())
}

[tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "mlx4bq8_rm_tile4_gen", src = "b32_rm_tile4_template", bind = "fmt=mlx4b"),
 tune_companion(fn = "mlx4bq8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "b32_rm_gemv_template", bind = "fmt=mlx4b",
      fallback = "dot_vpdpbusd_width256_mr8_accs1;dot_maddubs_width256_mr8_accs2;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx4bq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    mlx_rm_rows_ref(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_mlx4b())
}

[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx8bq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    mlx_rm_tile4_ref(yp, qp, sp, xqp, xsp, n, d, KqTag_mlx8b())
}

[tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "mlx8bq8_rm_tile4_gen", src = "b32_rm_tile4_template", bind = "fmt=mlx8b"),
 tune_companion(fn = "mlx8bq8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "b32_rm_gemv_template", bind = "fmt=mlx8b",
      fallback = "dot_vpdpbusd_width256_mr8_accs1;dot_maddubs_width256_mr8_accs2;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx8bq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    mlx_rm_rows_ref(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_mlx8b())
}

[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx6bq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    mlx_rm_tile4_ref(yp, qp, sp, xqp, xsp, n, d, KqTag_mlx6b())
}

[tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "mlx6bq8_rm_tile4_gen", src = "b32_rm_tile4_template", bind = "fmt=mlx6b"),
 tune_companion(fn = "mlx6bq8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "b32_rm_gemv_template", bind = "fmt=mlx6b",
      fallback = "dot_vpdpbusd_width256_mr8_accs1;dot_maddubs_width256_mr8_accs2;mr4"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def mlx6bq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    mlx_rm_rows_ref(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_mlx6b())
}

//! a low-bit row-major family's reference rows over the disk-order planes (no repack interleaves a group's shared d): rows
//! [rb, re) against activation row `xqp`, a row's `dot_lowbit_q8_scalar`
[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp)]
def private lowbit_rm_rows_ref(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; n, rb, re : int64; f : auto(TT)) {
    let nb = n / KQ_B32_ELEMS
    let srow = b32_sbytes(nb, f)
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_lowbit_q8_scalar(qp + r * nb * b32_qb(f), sp + r * srow, xqp, xsp, n, f)
        }
    }
}

//! ... and its four-token tile: every row against each of four activation rows
[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp)]
def private lowbit_rm_tile4_ref(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; n, d : int64; f : auto(TT)) {
    let nb = n / KQ_B32_ELEMS
    for (t in range64(4l)) {
        unsafe {
            lowbit_rm_rows_ref(yp + t * d, qp, sp, xqp + t * n, xsp + t * nb, n, 0l, d, f)
        }
    }
}

[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q20q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    lowbit_rm_tile4_ref(yp, qp, sp, xqp, xsp, n, d, KqTag_q20())
}

def q20q8_rm_witness_gen() : bool => false

[tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "s", spread = "shift", requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "u", spread = "mshift", accs = 1, requires = "avx512vnni,avx512bw,avx512vbmi"),
 tune_perm(mr = 4, lev = "s", spread = "plane", requires = "neon"),
 tune_companion(fn = "q20q8_rm_tile4_gen", src = "b32_rm_tile4_template", bind = "fmt=q20"),
 tune_companion(fn = "q20q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "b32_rm_gemv_template", bind = "fmt=q20",
      fallback = "dot_vpdpbusd_width512_mr16_lev_u_spread_mshift_accs1;dot_maddubs_width256_mr8_lev_s_spread_shift;mr4_lev_s_spread_plane"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q20q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    lowbit_rm_rows_ref(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_q20())
}

[unsafe_deref, unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q10q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    lowbit_rm_tile4_ref(yp, qp, sp, xqp, xsp, n, d, KqTag_q10())
}

def q10q8_rm_witness_gen() : bool => false

[tune_perm(dot = "maddubs", width = 256, mr = 8, lev = "s", spread = "shuf", accs = 2, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, lev = "s", spread = "shuf", accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, lev = "s", spread = "plane", requires = "neon"),
 tune_companion(fn = "q10q8_rm_tile4_gen", src = "b32_rm_tile4_template", bind = "fmt=q10"),
 tune_companion(fn = "q10q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "b32_rm_gemv_template", bind = "fmt=q10",
      fallback = "dot_vpdpbusd_width512_mr16_lev_s_spread_shuf_accs1;dot_maddubs_width256_mr8_lev_s_spread_shuf_accs2;mr4_lev_s_spread_plane"),
 unused_argument(xbsp), hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q10q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    lowbit_rm_rows_ref(yp, qp, sp, xqp, xsp, n, rb, re, KqTag_q10())
}
