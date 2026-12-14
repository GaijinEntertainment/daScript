options gen2
options indenting = 4
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_gemm_tile_f32 shared public

require dasllama/dasllama_lint public
require math

//! one k position of a column block: every row's `a` broadcast against the block's B vectors
[never_fast_math, unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = ap, noalias = bp)]
def private f32_k_step(var acc : auto(VT)[]; ap, bp : float const?; i0, j, k, astride, bs : int64; mr, ncv : int) {
    let lanes = typeinfo sizeof(type<VT>) / typeinfo sizeof(type<float>)
    unsafe {
        var bv : VT[8]
        for (v in range(ncv)) {
            bv[v] = vload(bp + k * bs + j + int64(v * lanes), type<VT>)
        }
        for (r in range(mr)) {
            let av = VT(ap[(i0 + int64(r)) * astride + k])
            for (v in range(ncv)) {
                acc[r * ncv + v] = mad(bv[v], av, acc[r * ncv + v])
            }
        }
    }
}

//! rows [i0, i0 + mr) by `ncv` vectors of type `VT`, block after block from column `jfrom` while a whole block fits
//! before `jend`: C's elements loaded, every k added in k order, stored. Returns the column it stopped at.
[never_fast_math, unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = cp, noalias = ap, noalias = bp)]
def private f32_walk(var cp : float?; ap, bp : float const?; i0, jfrom, jend, kn, cs, astride, bs : int64;
                     _t : type<auto(VT)>; mr, ncv, kstep : int) : int64 {
    let lanes = typeinfo sizeof(type<VT>) / typeinfo sizeof(type<float>)
    var j = jfrom
    let step = int64(ncv * lanes)
    unsafe {
        while (j + step <= jend) {
            var acc : VT[64]
            for (r in range(mr)) {
                for (v in range(ncv)) {
                    acc[r * ncv + v] = vload(cp + (i0 + int64(r)) * cs + j + int64(v * lanes), type<VT>)
                }
            }
            let kmain = kn - kn % int64(kstep)
            for [dont_unroll] (kq in range64(kmain / int64(kstep))) {
                for (u in range(kstep)) {
                    f32_k_step(acc, ap, bp, i0, j, kq * int64(kstep) + int64(u), astride, bs, mr, ncv)
                }
            }
            for [dont_unroll] (kk in range64(kmain, kn)) {
                f32_k_step(acc, ap, bp, i0, j, kk, astride, bs, mr, ncv)
            }
            for (r in range(mr)) {
                for (v in range(ncv)) {
                    vstore(cp + (i0 + int64(r)) * cs + j + int64(v * lanes), acc[r * ncv + v])
                }
            }
            j += step
        }
    }
    return j
}

//! C[mr rows from i0][nc columns from j0] += A x B over `kn` k, the planes' row strides `cs`, `astride` and `bs`.
//! The scalar tail steps two columns before one: two keep twice the sums in flight where one column's are a chain.
[never_fast_math, unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = cp, noalias = ap, noalias = bp), arch(at = "../ARCHITECTURE_CPU_KERNELS_TEMPLATES.md#template-kernel-body")]
def f32_tile(var cp : float?; ap, bp : float const?; i0, j0, nc, kn, cs, astride, bs : int64;
             _t : type<auto(VT)>; mr, nv, kstep : int) : void {
    let jend = j0 + nc
    var j = j0
    if (nv > 1) {
        j = f32_walk(cp, ap, bp, i0, j, jend, kn, cs, astride, bs, type<VT>, mr, nv, kstep)
    }
    j = f32_walk(cp, ap, bp, i0, j, jend, kn, cs, astride, bs, type<VT>, mr, 1, kstep)
    static_if (typeinfo sizeof(type<VT>) > typeinfo sizeof(type<vfloat8>)) {
        j = f32_walk(cp, ap, bp, i0, j, jend, kn, cs, astride, bs, type<vfloat8>, mr, 1, kstep)
    }
    static_if (typeinfo sizeof(type<VT>) > typeinfo sizeof(type<float4>)) {
        j = f32_walk(cp, ap, bp, i0, j, jend, kn, cs, astride, bs, type<float4>, mr, 1, kstep)
    }
    j = f32_walk(cp, ap, bp, i0, j, jend, kn, cs, astride, bs, type<float>, mr, 2, kstep)
    f32_walk(cp, ap, bp, i0, j, jend, kn, cs, astride, bs, type<float>, mr, 1, kstep)
}

//! the bodies a perm of the f32 GEMM tile family stamps: the perm's values stand in the trailing parameters

def template gemm_f32_tile_template(var cp : float ?; ap, bp : float const ?; i0, j0, nc, kn, cs, astride, bs : int64;
                                    width : int = 128; mr : int = 4; nv : int = 4; kstep : int = 1) : void {
    static_if (width == 512) {
        f32_tile(cp, ap, bp, i0, j0, nc, kn, cs, astride, bs, type<vfloat16>, mr, nv, kstep)
    } static_elif (width == 256) {
        f32_tile(cp, ap, bp, i0, j0, nc, kn, cs, astride, bs, type<vfloat8>, mr, nv, kstep)
    } else {
        f32_tile(cp, ap, bp, i0, j0, nc, kn, cs, astride, bs, type<float4>, mr, nv, kstep)
    }
}

//! the row companion: one row of the same width, eight vectors abreast, for the rows past the last whole tile
def template gemm_f32_row_template(var cp : float ?; ap, bp : float const ?; i0, j0, nc, kn, cs, astride, bs : int64;
                                   width : int = 128; kstep : int = 1) : void {
    static_if (width == 512) {
        f32_tile(cp, ap, bp, i0, j0, nc, kn, cs, astride, bs, type<vfloat16>, 1, 8, kstep)
    } static_elif (width == 256) {
        f32_tile(cp, ap, bp, i0, j0, nc, kn, cs, astride, bs, type<vfloat8>, 1, 8, kstep)
    } else {
        f32_tile(cp, ap, bp, i0, j0, nc, kn, cs, astride, bs, type<float4>, 1, 8, kstep)
    }
}

//! the full tile's columns
def template gemm_f32_cols_template(width : int = 128; nv : int = 4) : int => nv * (width / 32)

//! 1 where the stamp's target converts halves in hardware; the reference body answers 0
def template half_converts_template() : int => jit_converts_halves() ? 1 : 0
