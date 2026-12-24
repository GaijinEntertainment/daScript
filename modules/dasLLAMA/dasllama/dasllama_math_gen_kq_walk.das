options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_math_gen_kq_walk shared public
options _function_length = 0   // kernel stub bodies are the domain shape

require dasllama/dasllama_lint public
require dasllama/dasllama_math
require dasllama/dasllama_math_default  // the row-major tail dots of the slot walks
require dasllama/dasllama_repack  // the grp<mr> repack family + kq panel unpack (pure transforms; the _gen/_bake twins below feed them numbers)
require daslib/tune public  // PUBLIC so the auto-policy infer pass reaches app roots that require this module
require dasllama/dasllama_gemm_schema
require daslib/jobque_boost public
require dasllama/dasllama_par
require dasllama/dasllama_math_gen_base
require dasllama/dasllama_math_gen_kq_k
require dasllama/dasllama_math_gen_kq_nibble
require dasllama/dasllama_math_gen_kq_grid
require dasllama/dasllama_math_gen_rows_kq

def private kq_tileform(_f : KqTag_q8) : int => 0
def private kq_tileform(_f : KqTag_q51) : int => 0
def private kq_tileform(_f : KqTag_iq4nl32) : int => 0
def private kq_tileform(_f : KqTag_q4032) : int => 0
def private kq_tileform(_f : KqTag_q5032) : int => 0
def private kq_tileform(_f : KqTag_mx4) : int => 0
def private kq_tileform(_f : KqTag_k4) : int => k4q8_tileform_gen()
def private kq_tileform(_f : KqTag_k5) : int => k5q8_tileform_gen()
def private kq_tileform(_f : KqTag_k6) : int => k6q8_tileform_gen()
def private kq_tileform(_f : KqTag_q40) : int => q40q8_tileform_gen()
def private kq_tileform(_f : KqTag_nv4) : int => nv4q8_tileform_gen()
def private kq_tileform(_f : KqTag_iq4xs) : int => iq4xsq8_tileform_gen()
def private kq_tileform(_f : KqTag_iq3s4) : int => iq3s4q8_tileform_gen()
def private kq_tileform(_f : KqTag_k3) : int => k3q8_tileform_gen()
def private kq_tileform(_f : KqTag_iq3s) : int => iq3sq8_tileform_gen()
def private kq_tileform(_f : KqTag_iq3xxs) : int => iq3xxsq8_tileform_gen()
def private kq_tileform(_f : KqTag_iq4nl) : int => iq4nlq8_tileform_gen()
def private kq_tileform(_f : KqTag_k2) : int => k2q8_tileform_gen()
def private kq_tileform(_f : KqTag_tq2) : int => tq2q8_tileform_gen()
def private kq_tileform(_f : KqTag_tq1) : int => tq1q8_tileform_gen()
def private kq_tileform(_f : KqTag_iq2s) : int => iq2sq8_tileform_gen()
def private kq_tileform(_f : KqTag_iq2xs) : int => iq2xsq8_tileform_gen()
def private kq_tileform(_f : KqTag_iq2xxs) : int => iq2xxsq8_tileform_gen()

//! the operand form the format's stamped tile reads: 0 = quant planes, N = a bf16 panel of N row groups
def kq_tileform_of(fmt : int) : int {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    var form = 0
    let kf = kq_fmt_of_id(fmt, "kq_tileform_of")
    kq_fmt_stamp(kf) $(F) {
        form = kq_tileform(F)
    }
    return form
}

def private kq_amx_arm(_f : KqTag_q8) {}

def private kq_amx_arm(_f : KqTag_q51) {}

def private kq_amx_arm(_f : KqTag_iq4nl32) {}

def private kq_amx_arm(_f : KqTag_q4032) {}

def private kq_amx_arm(_f : KqTag_q5032) {}

def private kq_amx_arm(_f : KqTag_mx4) {}

def private kq_amx_arm(_f : KqTag_k4) {
    k4q8_witness_gen()
    k4q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_k5) {
    k5q8_witness_gen()
    k5q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_k6) {
    k6q8_witness_gen()
    k6q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_q40) {
    q40q8_witness_gen()
    q40q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_nv4) {
    nv4q8_witness_gen()
    nv4q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_iq4xs) {
    iq4xsq8_witness_gen()
    iq4xsq8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_iq3s4) {
    iq3s4q8_witness_gen()
    iq3s4q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_k3) {
    k3q8_witness_gen()
    k3q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_iq3s) {
    iq3sq8_witness_gen()
    iq3sq8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_iq3xxs) {
    iq3xxsq8_witness_gen()
    iq3xxsq8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_iq4nl) {
    iq4nlq8_witness_gen()
    iq4nlq8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_k2) {
    k2q8_witness_gen()
    k2q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_tq2) {
    tq2q8_witness_gen()
    tq2q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_tq1) {
    tq1q8_witness_gen()
    tq1q8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_iq2s) {
    iq2sq8_witness_gen()
    iq2sq8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_iq2xs) {
    iq2xsq8_witness_gen()
    iq2xsq8_amx_cfg_gen()
}

def private kq_amx_arm(_f : KqTag_iq2xxs) {
    iq2xxsq8_witness_gen()
    iq2xxsq8_amx_cfg_gen()
}

// the KernelBackend.kq_layout slot form of kq_layout_of (registered on both gen backends)
def kq_layout_fmt_gen(fmt : int) : int => int(kq_layout_of(fmt))

//! The stamped plane interleave for a runtime-dispatched format (the fmt-branched wrappers
//! below take fmt as a value).
def kq_layout_of(fmt : int) : int64 {
    if (fmt == 13) {
        return int64(iq1sq8_layout_gen())
    }
    if (fmt == 16) {
        return int64(iq1mq8_layout_gen())
    }
    if (fmt == 4) {
        return int64(k4q8_layout_gen())
    }
    if (fmt == 5) {
        return int64(k5q8_layout_gen())
    }
    if (fmt == 40) {
        return int64(q40q8_layout_gen())
    }
    if (fmt == 49) {
        return int64(nv4q8_layout_gen())
    }
    if (fmt == 44) {
        return int64(iq4xsq8_layout_gen())
    }
    if (fmt == 35) {
        return int64(iq3s4q8_layout_gen())
    }
    if (fmt == 3) {
        return int64(k3q8_layout_gen())
    }
    if (fmt == 33) {
        return int64(iq3sq8_layout_gen())
    }
    if (fmt == 34) {
        return int64(iq3xxsq8_layout_gen())
    }
    if (fmt == 45) {
        return int64(iq4nlq8_layout_gen())
    }
    if (fmt == 2) {
        return int64(k2q8_layout_gen())
    }
    if (fmt == 22) {
        return int64(tq2q8_layout_gen())
    }
    if (fmt == 21) {
        return int64(tq1q8_layout_gen())
    }
    if (fmt == 23) {
        return int64(iq2sq8_layout_gen())
    }
    if (fmt == 24) {
        return int64(iq2xsq8_layout_gen())
    }
    if (fmt == 25) {
        return int64(iq2xxsq8_layout_gen())
    }
    return int64(k6q8_layout_gen())
}

[arch(at = "../ARCHITECTURE_CPU_KERNELS_TEMPLATES.md#template-stamp")]
def kq_witness_of(fmt : int) : bool {
    if (fmt == 4) return k4q8_witness_gen()
    if (fmt == 5) return k5q8_witness_gen()
    if (fmt == 6) return k6q8_witness_gen()
    if (fmt == 40) return q40q8_witness_gen()
    if (fmt == 49) return nv4q8_witness_gen()
    if (fmt == 44) return iq4xsq8_witness_gen()
    if (fmt == 35) return iq3s4q8_witness_gen()
    if (fmt == 3) return k3q8_witness_gen()
    if (fmt == 33) return iq3sq8_witness_gen()
    if (fmt == 34) return iq3xxsq8_witness_gen()
    if (fmt == 45) return iq4nlq8_witness_gen()
    if (fmt == 2) return k2q8_witness_gen()
    if (fmt == 22) return tq2q8_witness_gen()
    if (fmt == 21) return tq1q8_witness_gen()
    if (fmt == 23) return iq2sq8_witness_gen()
    if (fmt == 24) return iq2xsq8_witness_gen()
    if (fmt == 25) return iq2xxsq8_witness_gen()
    if (fmt == 13) return iq1sq8_witness_gen()
    if (fmt == 16) return iq1mq8_witness_gen()
    return false
}

//! The panel a superblock tile reads for the group at (`kqg`, `ksg`), written to `dst`; returns the scale plane the tile reads beside it
def unpack_kq_tile_panel(fmt : int64; kqg, ksg : uint8 const?; var dst : uint8?; mr, nsb : int64) : uint8 const? {
    if (fmt == 13l) {
        iq1sq8_unpack_gen(kqg, ksg, dst, mr, nsb)
    } elif (fmt == 16l) {
        iq1mq8_unpack_gen(kqg, ksg, dst, mr, nsb)
    } else {
        unpack_kq_panel_grp(fmt, kqg, dst, mr, nsb)
        return ksg
    }
    unsafe {
        return reinterpret<uint8 const?>(dst + mr * nsb * KQ_SB_ELEMS)
    }
}

// the backend kq repack slot: per-format stamped companions only, since pool lanes run it and a
// lane's context cannot read math's globals; bake twin below
def repack_kq_gen(fmt : int; var kq : uint8?; var ks : uint8?; skq, sks : uint8 const?; n,
                  d : int64) {
    repack_kq_grp(kq_fmt_of_id(fmt, "repack_kq_gen"), kq, ks, n, d, kq_layout_of(fmt), skq, sks)
}

def repack_kq_bake(fmt : int; var kq : uint8?; var ks : uint8?; skq, sks : uint8 const?; n,
                   d : int64) {
    repack_kq_grp(kq_fmt_of_id(fmt, "repack_kq_bake"), kq, ks, n, d, active_kq_layout_mr(fmt), skq, sks)
}

// mm_kq slot: the K-quant twin of q8q8_kernel_gen/mx4q8_kernel_gen — group chunks handed to
// the stamped kq rows core for the format, row tail (d % mr) row-major via the portable dots
// (tail rows stay disk-order in the repack)
def kq_kernel_gen(   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
                  fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?;
                  xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) {
    let mr = kq_layout_of(fmt)
    let ng = d / mr
    var myp = yp
    let kf = kq_fmt_of_id(fmt, "kq_kernel_gen")
    kq_fmt_stamp(kf) $(F) {
        maybe_parallel_for(0, int(ng), matmul_chunks_gemv(int(ng * mr), get_q8_batch_chunks_per_job(), n * d)) $(rb, re) {
            kq_gemv_gen(myp, kqp, ksp, xqp, xsp, xbsp, n, int64(rb) * mr, int64(re) * mr, F)
        }
        kq_rows_kernel(F, kf, myp, kqp, ksp, xqp, xsp, xbsp, n, ng * mr, d)
    }
}

//! The kq GEMV family, one overload per `KqFmt` member: rows [rb, re) through the format's `<fmt>q8_gemv_gen`, a panic for
//! a format with no superblock GEMV.
def kq_gemv_gen(var _yp : float?; _kqp : uint8 const?; _ksp : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _rb, _re : int64; _f : KqTag_q8) {
    panic("q8 has no kq gemv stamp")
}

def kq_gemv_gen(var _yp : float?; _kqp : uint8 const?; _ksp : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _rb, _re : int64; _f : KqTag_q51) {
    panic("q51 has no kq gemv stamp")
}

def kq_gemv_gen(var _yp : float?; _kqp : uint8 const?; _ksp : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _rb, _re : int64; _f : KqTag_iq4nl32) {
    panic("iq4nl32 has no kq gemv stamp")
}

def kq_gemv_gen(var _yp : float?; _kqp : uint8 const?; _ksp : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _rb, _re : int64; _f : KqTag_q4032) {
    panic("q4032 has no kq gemv stamp")
}

def kq_gemv_gen(var _yp : float?; _kqp : uint8 const?; _ksp : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _rb, _re : int64; _f : KqTag_q5032) {
    panic("q5032 has no kq gemv stamp")
}

def kq_gemv_gen(var _yp : float?; _kqp : uint8 const?; _ksp : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _rb, _re : int64; _f : KqTag_mx4) {
    panic("mx4 has no kq gemv stamp")
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_k4) {
    k4q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_k5) {
    k5q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_k6) {
    k6q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_q40) {
    q40q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_nv4) {
    nv4q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_iq4xs) {
    iq4xsq8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}
def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_iq3s4) {
    iq3s4q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_k3) {
    k3q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_iq3s) {
    iq3sq8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_iq3xxs) {
    iq3xxsq8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_iq4nl) {
    iq4nlq8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_k2) {
    k2q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_tq2) {
    tq2q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_tq1) {
    tq1q8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_iq2s) {
    iq2sq8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_iq2xs) {
    iq2xsq8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; _f : KqTag_iq2xxs) {
    iq2xxsq8_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re)
}

[arch(at = "../ARCHITECTURE_ENGINE_FORMATS_IQ1.md#iq1-grp-cpu")]
def kq_gemv_gen(var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; f : KqTag_iq1s | KqTag_iq1m) {
    rm_gemv_gen(yp, kqp, ksp, xqp, xsp, xbsp, n, rb, re, f)
}

//! The kq 4-token tile family, one overload per `KqFmt` member: mr-group `g` at token `tk` through the format's
//! `<fmt>q8_tile_gen`, a panic for a format with no superblock tile.
def kq_tile_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_q8) {
    panic("q8 has no kq tile stamp")
}

def kq_tile_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_q51) {
    panic("q51 has no kq tile stamp")
}

def kq_tile_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_iq4nl32) {
    panic("iq4nl32 has no kq tile stamp")
}

def kq_tile_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_q4032) {
    panic("q4032 has no kq tile stamp")
}

def kq_tile_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_q5032) {
    panic("q5032 has no kq tile stamp")
}

def kq_tile_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_mx4) {
    panic("mx4 has no kq tile stamp")
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k4) {
    k4q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k5) {
    k5q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k6) {
    k6q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_q40) {
    q40q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_nv4) {
    nv4q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq4xs) {
    iq4xsq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}
def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq3s4) {
    iq3s4q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k3) {
    k3q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq3s) {
    iq3sq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq3xxs) {
    iq3xxsq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq4nl) {
    iq4nlq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k2) {
    k2q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_tq2) {
    tq2q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_tq1) {
    tq1q8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq2s) {
    iq2sq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq2xs) {
    iq2xsq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq2xxs) {
    iq2xxsq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq1s) {
    iq1sq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def kq_tile_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq1m) {
    iq1mq8_tile_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_q8) {
    panic("q8 has no kq tile4 stamp")
}

def private kq_tile4_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_q51) {
    panic("q51 has no kq tile4 stamp")
}

def private kq_tile4_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_iq4nl32) {
    panic("iq4nl32 has no kq tile4 stamp")
}

def private kq_tile4_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_q4032) {
    panic("q4032 has no kq tile4 stamp")
}

def private kq_tile4_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_q5032) {
    panic("q5032 has no kq tile4 stamp")
}

def private kq_tile4_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_mx4) {
    panic("mx4 has no kq tile4 stamp")
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k4) {
    k4q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k5) {
    k5q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k6) {
    k6q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_q40) {
    q40q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_nv4) {
    nv4q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq4xs) {
    iq4xsq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq3s4) {
    iq3s4q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k3) {
    k3q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq3s) {
    iq3sq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq3xxs) {
    iq3xxsq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq4nl) {
    iq4nlq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_k2) {
    k2q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_tq2) {
    tq2q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_tq1) {
    tq1q8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq2s) {
    iq2sq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq2xs) {
    iq2xsq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq2xxs) {
    iq2xxsq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq1s) {
    iq1sq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}
def private kq_tile4_gen(var yp : float?; kqg : uint8 const?; ksg : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, g, tk : int64; _f : KqTag_iq1m) {
    iq1mq8_tile4_gen(yp, kqg, ksg, xqp, xsp, xbsp, n, d, g, tk)
}

//! the panel a superblock format's walk decodes into: the bf16 panel under a bf16 tile form, the byte panel where the tile reads unpacked quants, none where it reads the packed planes
def kq_walk_panel_bytes(fmt : int; n, mr : int64) : int64 {
    let form = int64(kq_tileform_of(fmt))
    return bf16_panel_bytes(n, form) if (form > 0l)
    return 0l if (kq_reads_packed_planes(int64(fmt)))
    return mr * (n / KQ_SB_ELEMS) * KQ_SB_ELEMS + (kq_is_grid1(fmt) ? grid1_scale_panel_bytes(mr, n / KQ_SB_ELEMS) : 0l)
}

def private kq_panel_gen(_kqg : uint8 const?; _ksg : uint8 const?; _mr, _nsb, _n, _ngr : int64; var _dst : uint16?; _f : KqTag_q8) {
    panic("q8 has no kq bf16 panel")
}

def private kq_panel_gen(_kqg : uint8 const?; _ksg : uint8 const?; _mr, _nsb, _n, _ngr : int64; var _dst : uint16?; _f : KqTag_q51) {
    panic("q51 has no bf16 panel")
}

def private kq_panel_gen(_kqg : uint8 const?; _ksg : uint8 const?; _mr, _nsb, _n, _ngr : int64; var _dst : uint16?; _f : KqTag_iq4nl32) {
    panic("iq4nl32 has no bf16 panel")
}

def private kq_panel_gen(_kqg : uint8 const?; _ksg : uint8 const?; _mr, _nsb, _n, _ngr : int64; var _dst : uint16?; _f : KqTag_q4032) {
    panic("q4032 has no bf16 panel")
}

def private kq_panel_gen(_kqg : uint8 const?; _ksg : uint8 const?; _mr, _nsb, _n, _ngr : int64; var _dst : uint16?; _f : KqTag_q5032) {
    panic("q5032 has no bf16 panel")
}

def private kq_panel_gen(_kqg : uint8 const?; _ksg : uint8 const?; _mr, _nsb, _n, _ngr : int64; var _dst : uint16?; _f : KqTag_mx4) {
    panic("mx4 has no bf16 panel")
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_k4) {
    k4q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_k5) {
    k5q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_k6) {
    k6q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_q40) {
    q40q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_nv4) {
    nv4q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq4xs) {
    iq4xsq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq3s4) {
    iq3s4q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_k3) {
    k3q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq3s) {
    iq3sq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq3xxs) {
    iq3xxsq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq4nl) {
    iq4nlq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_k2) {
    k2q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_tq2) {
    tq2q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_tq1) {
    tq1q8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq2s) {
    iq2sq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq2xs) {
    iq2xsq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq2xxs) {
    iq2xxsq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}

def private kq_tileform(_f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b | KqTag_q20 | KqTag_q10) : int => 0
def private kq_amx_arm(_f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b | KqTag_q20 | KqTag_q10) {}
def private kq_tileform(_f : KqTag_iq1s) : int => iq1sq8_tileform_gen()
def private kq_amx_arm(_f : KqTag_iq1s) {
    iq1sq8_witness_gen()
    iq1sq8_amx_cfg_gen()
}
def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq1s) {
    iq1sq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}
def private kq_tileform(_f : KqTag_iq1m) : int => iq1mq8_tileform_gen()
def private kq_amx_arm(_f : KqTag_iq1m) {
    iq1mq8_witness_gen()
    iq1mq8_amx_cfg_gen()
}
def private kq_panel_gen(kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?; _f : KqTag_iq1m) {
    iq1mq8_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst)
}
def kq_gemv_gen(var _yp : float?; _kqp : uint8 const?; _ksp : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _rb, _re : int64; _f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b | KqTag_q20 | KqTag_q10) {
    panic("an affine or low-bit member has no kq gemv stamp")
}
def kq_tile_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b | KqTag_q20 | KqTag_q10) {
    panic("an affine or low-bit member has no kq tile stamp")
}
def private kq_tile4_gen(var _yp : float?; _kqg : uint8 const?; _ksg : uint8 const?; _xqp : int8 const?; _xsp : float const?; _xbsp : int const?; _n, _d, _g, _tk : int64; _f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b | KqTag_q20 | KqTag_q10) {
    panic("an affine or low-bit member has no kq tile4 stamp")
}
def private kq_panel_gen(_kqg : uint8 const?; _ksg : uint8 const?; _mr, _nsb, _n, _ngr : int64; var _dst : uint16?; _f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b | KqTag_q20 | KqTag_q10) {
    panic("an affine or low-bit member has no bf16 panel")
}

//! the format's stamped panel companion over grp16 planes, for a caller holding the format as a run-time id
def kq_panel_bf16(fmt : int; kqg : uint8 const?; ksg : uint8 const?; mr, nsb, n, ngr : int64; var dst : uint16?) {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    let kf = kq_fmt_of_id(fmt, "kq_panel_bf16")
    kq_fmt_stamp(kf) $(F) {
        kq_panel_gen(kqg, ksg, mr, nsb, n, ngr, dst, F)
    }
}

def private kq_batch_cell_bf16(fmt : int; var myp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; xbp : uint8 const?; n, d, mr, TB : int64; ub, ue : int; tb0, tend : int64; ngr : int64; var pp : uint16?) {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    let nsb = n / 256l
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    let nb16 = n / 16l
    let packed = kq_reads_packed_planes(int64(fmt))
    let kf = kq_fmt_of_id(fmt, "kq_batch_cell_bf16")
    kq_fmt_stamp(kf) $(F) {
        kq_amx_arm(F)
        unsafe {
            bf16_walk(int64(ub), int64(ue), ngr, tb0, tend, TB, amx_bf16_tile_tokens(), $(g : int64) {
                kq_panel_gen(kqp + g * mr * nsb * qsb, ksp + g * mr * nsb * ssb, mr, nsb, n, ngr, pp, F)
            }, $(g, tk : int64) {
                kq_tile_gen(myp, reinterpret<uint8 const?>(pp), ksp + g * mr * nsb * ssb, reinterpret<int8 const?>(xbp), xsp, xbsp, n, d, g, tk, F)
            }, $(g, tk : int64) {
                let kqg = kqp + g * mr * nsb * qsb
                if (packed) {
                    kq_tile4_gen(myp, kqg, ksp + g * mr * nsb * ssb, xqp, xsp, xbsp, n, d, g, tk, F)
                } else {   // the tile block is done with the slot's panel by now, so it is the scratch
                    unpack_kq_panel_grp(int64(fmt), kqg, reinterpret<uint8?>(pp), mr, nsb)
                    kq_tile4_gen(myp, reinterpret<uint8 const?>(pp), ksp + g * mr * nsb * ssb, xqp, xsp, xbsp, n, d, g, tk, F)
                }
            }, $(g, gn, tk : int64) {
                kq_gemv_gen(myp + tk * d, kqp, ksp, xqp + tk * n, xsp + tk * nsb, xbsp + tk * nb16, n, g * mr, (g + gn) * mr, F)
            })
        }
    }
}

//! one (group range x token range) cell of the superblock walk; `scp` is this dispatch slot's panel (`kq_walk_panel_bytes`)
def private kq_batch_cell_gen(fmt : int; var myp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; xbp : uint8 const?; n, d, mr, TB : int64; ub, ue : int; tb0, tend : int64; below_amx_step : bool; var scp : uint8?) { // nolint:STYLE037 — kq_fmt_stamp's generated arms, one a format
    let form = kq_tileform_of(fmt)
    if (form > 0 && !below_amx_step) {
        kq_batch_cell_bf16(fmt, myp, kqp, ksp, xqp, xsp, xbsp, xbp, n, d, mr, TB, ub, ue, tb0, tend, int64(form), unsafe(reinterpret<uint16?>(scp)))
        return
    }
    let nsb = n / 256l
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    let nb16 = n / 16l
    let packed = kq_reads_packed_planes(int64(fmt))
    let kf = kq_fmt_of_id(fmt, "kq_batch_cell_gen")
    kq_fmt_stamp(kf) $(F) {
        unsafe {
            var tb = tb0
            while (tb < tend) {
                let tbe = min(tb + TB, tend)
                let tb4 = tb + ((tbe - tb) / 4l) * 4l
                for (gi in range(ub, ue)) {
                    let g = int64(gi)
                    let kqg = kqp + g * mr * nsb * qsb
                    let ksg = ksp + g * mr * nsb * ssb
                    var tk = tb
                    var kssrc = ksg
                    if (tk < tb4 && !packed) {
                        kssrc = unpack_kq_tile_panel(int64(fmt), kqg, ksg, scp, mr, nsb)
                    }
                    let kqsrc = packed ? kqg : reinterpret<uint8 const?>(scp)   // a panel format's tile reads the byte-expanded panel
                    while (tk < tb4) {
                        if (below_amx_step) {
                            kq_tile4_gen(myp, kqsrc, kssrc, xqp, xsp, xbsp, n, d, g, tk, F)
                        } else {
                            kq_tile_gen(myp, kqsrc, kssrc, xqp, xsp, xbsp, n, d, g, tk, F)
                        }
                        tk += 4l
                    }
                    while (tk < tbe) {   // token tail (< 4): the rows core, one position
                        kq_gemv_gen(myp + tk * d, kqp, ksp, xqp + tk * n, xsp + tk * (n / 256l), xbsp + tk * nb16, n, g * mr, (g + 1l) * mr, F)
                        tk++
                    }
                }
                tb += TB
            }
        }
    }
}

//! the token block a superblock format's batch walk runs at row length `n`
def kq_token_block(fmt : int; n : int64) : int64 => kq_tileform_of(fmt) > 0 ? bf16_token_block() : effective_token_block(g_q8_token_block, n)

// kq_batch slot: batched K-quant GEMM over the repacked planes — group chunks parallel, the
// cell walk above per chunk, row tails (d % mr) disk-order per token via the portable dots
[hot_path]
def kq_batch_kernel_gen(   // nolint:STYLE037 - one batch walk, its bf16 and below-step arms
                        fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?;
                        xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, ntok : int64) {
    let mr = kq_layout_of(fmt)
    let ng = d / mr
    var myp = yp
    let TB = kq_token_block(fmt, n)
    let form = int64(kq_tileform_of(fmt))
    let below_amx_step = form > 0l && ntok < amx_bf16_tile_tokens()
    let xbp = form > 0l && !below_amx_step ? xbf16_build(xqp, xsp, n, ntok, 256l) : unsafe(reinterpret<uint8 const?>(null))
    // GEMM shaper, not GEMV: a batch row-unit is ntok dots, so the GEMV wave-cancel formula doesn't apply.
    let chunks = matmul_chunks(int(ng * mr), get_q8_batch_chunks_per_job(), n * d * ntok)
    var panels = walk_panels(kq_walk_panel_bytes(fmt, n, mr))
    var pbase = panels.base
    let pstride = panels.stride
    if (form > 0l && !below_amx_step) {
        let nu = bf16_units(ng, form)
        maybe_parallel_for_indexed(0, nu, min(chunks, nu)) $(slot, ub, ue) {
            unsafe {
                kq_batch_cell_gen(fmt, myp, kqp, ksp, xqp, xsp, xbsp, xbp, n, d, mr, TB, bf16_unit_group(ub, form, ng), bf16_unit_group(ue, form, ng), 0l, ntok, false, pbase + int64(slot) * pstride)
            }
        }
    } else {
        maybe_parallel_for_indexed(0, int(ng), chunks) $(slot, ub, ue) {
            unsafe {
                kq_batch_cell_gen(fmt, myp, kqp, ksp, xqp, xsp, xbsp, xbp, n, d, mr, TB, ub, ue, 0l, ntok, below_amx_step, pbase + int64(slot) * pstride)
            }
        }
    }
    let kf = kq_fmt_of_id(fmt, "kq_batch_kernel_gen")
    kq_fmt_stamp(kf) $(F) {
        kq_rows_batch_kernel(F, kf, myp, kqp, ksp, xqp, xsp, xbsp, n, d, ntok, ng * mr, d)   // row tails (d % mr): disk-order
    }
}

//! one expert's batched kq GEMM over `ntok` contiguous activation rows on the calling lane, y token-major; `tb` (kq_token_block) and `panel` (kq_walk_panel_bytes, null for a packed format) taken in the main context
def kq_expert_batch_core(fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d, ntok, tb : int64; var panel : uint8?) {   // nolint:STYLE037 — one dispatch ladder a format
    let mr = kq_layout_of(fmt)
    let ng = d / mr
    let form = int64(kq_tileform_of(fmt))
    let t4 = (ntok / 4l) * 4l
    if (t4 > 0l) {
        kq_batch_cell_gen(fmt, yp, kqp, ksp, xqp, xsp, xbsp, null, n, d, mr, tb, 0, int(ng), 0l, t4, form > 0l, panel)
    }
    let kf = kq_fmt_of_id(fmt, "kq_expert_batch_core")
    kq_fmt_stamp(kf) $(F) {
        unsafe {
            for (tk in range64(t4, ntok)) {
                kq_gemv_gen(yp + tk * d, kqp, ksp, xqp + tk * n, xsp + tk * (n / 256l), xbsp + tk * (n / 16l), n, 0l, ng * mr, F)
            }
            kq_rows_batch_kernel(F, kf, yp, kqp, ksp, xqp, xsp, xbsp, n, d, ntok, ng * mr, d)
        }
    }
}

// kq_batch_groupn slot: fused MoE prefill form — ONE dispatch runs every touched expert's
// batched GEMM through the SAME batch cell walk the per-expert tile uses, so it is bit-exact
// vs a per-region loop of kq_batch_kernel_gen.
[unsafe_deref, hot_path]
def kq_batch_groupn_gen(   // nolint:STYLE037 - one walk over regions x groups
                        fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?;
                        offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?;
                        xbsp : int const?; n, d : int64) {
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    let mr = kq_layout_of(fmt)
    let ng = d / mr
    let nb16 = n / 16l
    var myp = yp
    let TB = kq_token_block(fmt, n)
    var ntokAll = 0l
    unsafe {
        for (r in range64(nregions)) {
            ntokAll = max(ntokAll, offs[r * 3l + 1l] + offs[r * 3l + 2l])
        }
    }
    let bf16 = kq_tileform_of(fmt) > 0
    let xbp = bf16 ? xbf16_build(xqp, xsp, n, ntokAll, 256l) : unsafe(reinterpret<uint8 const?>(null))
    var panels = walk_panels(kq_walk_panel_bytes(fmt, n, mr))
    var pbase = panels.base
    let pstride = panels.stride
    maybe_parallel_for_indexed(0, int(nregions * ng), matmul_chunks_gemv(int(nregions * ng * mr), get_q8_batch_chunks_per_job(), n * d * nregions)) $(slot, gb, ge) {
        unsafe {
            var gg = int64(gb)
            while (gg < int64(ge)) {
                let r = gg / ng
                let gLocal = gg % ng
                let gEnd = min(int64(ge) - r * ng, ng)
                let sb = offs[r * 3l] / 256l
                let row0 = offs[r * 3l + 1l]
                let cnt = offs[r * 3l + 2l]
                kq_batch_cell_gen(fmt, myp, kqp + sb * qsb, ksp + sb * ssb, xqp, xsp, xbsp, xbp, n, d, mr, TB, int(gLocal), int(gEnd), row0, row0 + cnt, bf16 && cnt < amx_bf16_tile_tokens(), pbase + int64(slot) * pstride)
                gg = r * ng + gEnd
            }
        }
    }
    let kf = kq_fmt_of_id(fmt, "kq_batch_groupn_gen")
    kq_fmt_stamp(kf) $(F) {
        unsafe {
            for (r in range64(nregions)) {   // row tails (d % mr): disk-order per (region, token)
                let sb = offs[r * 3l] / 256l
                let row0 = offs[r * 3l + 1l]
                let cnt = offs[r * 3l + 2l]
                kq_rows_batch_kernel(F, kf, myp + row0 * d, kqp + sb * qsb, ksp + sb * ssb, xqp + row0 * n, xsp + row0 * (n / 256l), xbsp + row0 * nb16, n, d, cnt, ng * mr, d)
            }
        }
    }
}

// kq_groupn slot: region-list kq GEMV, the kq twin of q8q8_groupn_gen — region-contiguous group
// spans through the format's rows core, row tails disk-order per region. Not `private`: the
// groupn bit-exactness gate in test_kquant drives it directly.
[unsafe_deref]
def kq_groupn_gen(fmt : int; var yp : float?; kqp : uint8 const?; ksp : uint8 const?; offs : int64 const?; nregions : int64; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    let mr = kq_layout_of(fmt)
    let ng = d / mr
    var myp = yp
    let kf = kq_fmt_of_id(fmt, "kq_groupn_gen")
    kq_fmt_stamp(kf) $(F) {
        maybe_parallel_for(0, int(nregions * ng), matmul_chunks_gemv(int(nregions * ng * mr), get_q8_batch_chunks_per_job(), n * d * nregions)) $(gb, ge) {
            unsafe {
                var gg = int64(gb)
                while (gg < int64(ge)) {
                    let r = gg / ng
                    let gLocal = gg % ng
                    let gEnd = min(int64(ge) - r * ng, ng)
                    let sb = offs[r * 2l] / 256l
                    let xoff = offs[r * 2l + 1l]
                    kq_gemv_gen(myp + r * d, kqp + sb * qsb, ksp + sb * ssb, xqp + xoff, xsp + xoff / 256l, xbsp + xoff / 16l, n, gLocal * mr, gEnd * mr, F)
                    gg = r * ng + gEnd
                }
            }
        }
        unsafe {
            for (r in range64(nregions)) {   // row tails (d % mr): disk-order per region
                let sb = offs[r * 2l] / 256l
                let xoff = offs[r * 2l + 1l]
                kq_rows_kernel(F, kf, myp + r * d, kqp + sb * qsb, ksp + sb * ssb, xqp + xoff, xsp + xoff / 256l, xbsp + xoff / 16l, n, ng * mr, d)
            }
        }
    }
}
