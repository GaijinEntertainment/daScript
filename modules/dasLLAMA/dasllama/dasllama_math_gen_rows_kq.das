options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_math_gen_rows_kq shared public
options _function_length = 0   // kernel stub bodies are the domain shape

require dasllama/dasllama_lint public
require dasllama/dasllama_math_default  // the row-major tail dots of the slot walks
require dasllama/dasllama_gpu_math      // ue4m3_half_f32 - the nv4 sub-block scale's one decode
require daslib/math_bits
require daslib/f16_cvt
require daslib/tune public  // [tune]/[tune_perm]/[tune_companion]; PUBLIC so the auto-policy infer pass reaches app roots that require this module
require dasllama/dasllama_tune_scope  // nolint:STYLE029,LINT019 — an ORDER dependency, not a symbol use: the dasllama [tune_scope] must be on the AST before this module's [tune] kernels pick their perms
require dasllama/dasllama_gemm_schema
require dasllama/dasllama_gemm_rows_rm  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require dasllama/dasllama_gemm_rows_sb  // nolint:STYLE030 — its `def template` bodies are named by this module's [tune] rows (`src=`), not by a symbol
require daslib/jobque_boost public
require dasllama/dasllama_math_gen_rows

def k4q8_rm_witness_gen() : bool => false

def k5q8_rm_witness_gen() : bool => false

def k6q8_rm_witness_gen() : bool => false

def k3q8_rm_witness_gen() : bool => false

def k2q8_rm_witness_gen() : bool => false

def tq2q8_rm_witness_gen() : bool => false

def tq1q8_rm_witness_gen() : bool => false

def q40q8_rm_witness_gen() : bool => false

def nv4q8_rm_witness_gen() : bool => false

def iq4nlq8_rm_witness_gen() : bool => false

def iq4xsq8_rm_witness_gen() : bool => false

def iq3s4q8_rm_witness_gen() : bool => false

def iq3sq8_rm_witness_gen() : bool => false

def iq3xxsq8_rm_witness_gen() : bool => false

def iq2sq8_rm_witness_gen() : bool => false

def iq2xsq8_rm_witness_gen() : bool => false

def iq2xxsq8_rm_witness_gen() : bool => false

//! the row-major K-quant kernels' reference: a row's dot over the DEVICE planes decoded a weight at a time - the k / k+16
//! nibble pairing a block (nv4: the file's k / k+8, its sub-scales the unit's last quad), the fifth and high bits off the qh bytes, the 2-bit
//! lanes off their byte fields, the decoded scale row (d, dmin, the sub-scales and mins; a codebook row's two words) - under the Q8_K activation
[unsafe_deref]
def private rm_kq_dev_row(f : KqFmt; q : uint8 const?; s : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n : int64) : float { // nolint:STYLE037 - one decode ladder a format family
    let qsb = kq_dev_qsb(f)
    let ssb = kq_dev_ssb(f)
    let nv4 = f == KqFmt.nv4
    let lutv = f == KqFmt.q40 ? q40_lut() : (f == KqFmt.iq3s4 ? iq3s4_lut() : (nv4 ? mx4_lut() : iq4nl_lut()))
    let lut = f == KqFmt.q40 || f == KqFmt.iq4nl || f == KqFmt.iq4xs || f == KqFmt.iq3s4 || nv4
    let two_word = f == KqFmt.iq4xs || f == KqFmt.iq3s4
    let per_block_d = f == KqFmt.q40 || f == KqFmt.iq4nl
    var acc = 0.0
    unsafe {
        for (sb in range64(n / 256l)) {
            let qp = q + sb * qsb
            let sp = s + sb * ssb
            let xp = xq + sb * 256l
            let bp = xbs + sb * 16l
            var w0 = 0u
            var w1 = 0u
            var d = 0.0
            var dmin = 0.0
            var site = 1.0
            if (nv4) {
                site = uint_bits_to_float(uint(sp[0]) | (uint(sp[1]) << 8u) | (uint(sp[2]) << 16u) | (uint(sp[3]) << 24u))
            } elif (two_word) {
                w0 = uint(sp[0]) | (uint(sp[1]) << 8u) | (uint(sp[2]) << 16u) | (uint(sp[3]) << 24u)
                w1 = uint(sp[4]) | (uint(sp[5]) << 8u) | (uint(sp[6]) << 16u) | (uint(sp[7]) << 24u)
                d = f16_to_f32(w0 & 0xFFFFu)
            } elif (f == KqFmt.k6 || f == KqFmt.k3) {
                d = f16_to_f32(uint(sp[16]) | (uint(sp[17]) << 8u))
            } elif (f == KqFmt.tq2 || f == KqFmt.tq1) {
                d = f16_to_f32(u16_le(sp, 0l))
                dmin = d
            } elif (!per_block_d) {
                d = f16_to_f32(uint(sp[0]) | (uint(sp[1]) << 8u))
                dmin = f16_to_f32(uint(sp[2]) | (uint(sp[3]) << 8u))
            }
            var isum = 0
            var bsum = 0
            var fblk = 0.0
            for (j in range64(8l)) {
                var sc_lo = 0
                var sc_hi = 0
                var mn_lo = 0
                var mn_hi = 0
                var bd = 0.0
                var bd_hi = 0.0
                if (nv4) {
                    bd = ue4m3_half_f32(uint(qp[NV4_QSB + 2l * j])) * site
                    bd_hi = ue4m3_half_f32(uint(qp[NV4_QSB + 2l * j + 1l])) * site
                } elif (f == KqFmt.k4 || f == KqFmt.k5) {
                    sc_lo = int(sp[4l + j])
                    sc_hi = sc_lo
                    mn_lo = int(sp[12l + j])
                    mn_hi = mn_lo
                } elif (f == KqFmt.k6 || f == KqFmt.k3) {
                    sc_lo = int(int8(sp[2l * j]))
                    sc_hi = int(int8(sp[2l * j + 1l]))
                } elif (f == KqFmt.tq2 || f == KqFmt.tq1) {
                    sc_lo = TQ2_K2_PAIR & 15
                    sc_hi = sc_lo
                    mn_lo = TQ2_K2_PAIR >> 4
                    mn_hi = mn_lo
                } elif (f == KqFmt.k2) {
                    let p0 = int(sp[4l + 2l * j])
                    let p1 = int(sp[5l + 2l * j])
                    sc_lo = p0 & 15
                    mn_lo = p0 >> 4
                    sc_hi = p1 & 15
                    mn_hi = p1 >> 4
                } elif (f == KqFmt.iq4xs) {
                    sc_lo = int(((w1 >> uint(4l * j)) & 15u) | (((w0 >> uint(16l + 2l * j)) & 3u) << 4u)) - 32
                    sc_hi = sc_lo
                } elif (f == KqFmt.iq3s4) {
                    sc_lo = 1 + 2 * int((w1 >> uint(4l * j)) & 15u)
                    sc_hi = sc_lo
                } else {
                    bd = f16_to_f32(uint(sp[2l * j]) | (uint(sp[2l * j + 1l]) << 8u))
                }
                var dot_lo = 0
                var dot_hi = 0
                for (i in range64(32l)) {
                    var code = 0
                    if (f == KqFmt.k6) {
                        let nb = int(qp[16l * j + i % 16l])
                        code = (i < 16l ? nb & 15 : nb >> 4) | (((int(qp[128l + (j / 4l) * 32l + i]) >> int(2l * (j % 4l))) & 3) << 4)
                    } elif (f == KqFmt.k3) {
                        code = ((int(qp[(j / 4l) * 32l + i]) >> int(2l * (j % 4l))) & 3) | (((int(qp[64l + i]) >> int(j)) & 1) << 2)
                    } elif (f == KqFmt.k2 || f == KqFmt.tq2) {
                        code = (int(qp[(j / 4l) * 32l + i]) >> int(2l * (j % 4l))) & 3
                    } elif (f == KqFmt.tq1) {
                        let ct = tq1_dword_trit(int((32l * j + i) / 4l))
                        code = tq1_trit(qp[int64(ct.x) * 4l + i % 4l], ct.y)
                    } elif (nv4) {
                        let nb = int(qp[16l * j + (i / 16l) * 8l + i % 8l])
                        code = i % 16l < 8l ? nb & 15 : nb >> 4
                    } else {
                        let nb = int(qp[16l * j + i % 16l])
                        code = i < 16l ? nb & 15 : nb >> 4
                        if (f == KqFmt.k5) {
                            code |= ((int(qp[128l + 4l * j + (i % 16l) / 4l]) >> int((i % 16l) % 4l + (i < 16l ? 0l : 4l))) & 1) << 4
                        }
                    }
                    let w = lut ? int(lutv[code]) : (f == KqFmt.k6 ? code - 32 : (f == KqFmt.k3 ? code - 4 : code))
                    let x = int(xp[32l * j + i])
                    if (i < 16l) {
                        dot_lo += w * x
                    } else {
                        dot_hi += w * x
                    }
                }
                if (per_block_d) {
                    fblk += bd * float(dot_lo + dot_hi)
                } elif (nv4) {
                    fblk += float(dot_lo) * bd + float(dot_hi) * bd_hi
                } else {
                    isum += sc_lo * dot_lo + sc_hi * dot_hi
                    bsum += mn_lo * bp[2l * j] + mn_hi * bp[2l * j + 1l]
                }
            }
            let x8 = xs[sb]
            if (per_block_d || nv4) {
                acc += fblk * x8
            } else {
                acc += float(isum) * (d * x8) - float(bsum) * (dmin * x8)
            }
        }
    }
    return acc
}

//! a word at byte `o` of a device plane
def private rm_u32(p : uint8 const?; o : int64) : uint {
    unsafe {
        return uint(p[o]) | (uint(p[o + 1l]) << 8u) | (uint(p[o + 2l]) << 16u) | (uint(p[o + 3l]) << 24u)
    }
}

//! `src`'s words into `grid` - a format's grid table, the per-call copy a worker-run reference reads (no heap)
def private rm_copy_words(src : auto; var grid : uint[2048]) {
    for (i in range(length(src))) {
        grid[i] = src[i]
    }
}

//! the row-major grid kernels' reference: a row's dot over the DEVICE planes decoded a weight at a time - the block's
//! grid indices, its magnitudes off the format's grid, its signs off its own sign bytes or the ksigns rows of its 7-bit
//! codes, the sub-scales 1 + 2 x the two-word row's fields or the per-16 strips after d - under the Q8_K activation
[unsafe_deref]
def private rm_grid_dev_row(f : KqFmt; q : uint8 const?; s : uint8 const?; xq : int8 const?; xs : float const?; n : int64) : float {
    let qsb = kq_dev_qsb(f)
    let ssb = kq_dev_ssb(f)
    let iq3 = f == KqFmt.iq3s || f == KqFmt.iq3xxs
    let two_word = kq_two_word_row(f)
    var grid : uint[2048]
    if (f == KqFmt.iq3s) {
        rm_copy_words(iq3s_grid(), grid)
    } elif (f == KqFmt.iq3xxs) {
        rm_copy_words(iq3xxs_grid(), grid)
    } elif (f == KqFmt.iq2s) {
        rm_copy_words(iq2s_grid2(), grid)
    } elif (f == KqFmt.iq2xs) {
        rm_copy_words(iq2xs_grid2(), grid)
    } else {
        rm_copy_words(iq2xxs_grid2(), grid)
    }
    let ksigns = ksigns_iq2xs()
    var acc = 0.0
    unsafe {
        for (sb in range64(n / 256l)) {
            let qp = q + sb * qsb
            let sp = s + sb * ssb
            let xp = xq + sb * 256l
            let d = f16_to_f32(uint(sp[0]) | (uint(sp[1]) << 8u))
            let w1 = rm_u32(sp, 4l)
            var isum = 0
            for (j in range64(8l)) {
                var sc_lo = 0
                var sc_hi = 0
                if (two_word) {
                    sc_lo = 1 + 2 * int((w1 >> uint(4l * j)) & 15u)
                    sc_hi = sc_lo
                } else {
                    sc_lo = int(sp[4l + 2l * j])
                    sc_hi = int(sp[5l + 2l * j])
                }
                var dot_lo = 0
                var dot_hi = 0
                for (i in range64(32l)) {
                    let grid_entry = iq3 ? i / 4l : i / 8l
                    let sign_byte = i / 8l
                    var idx = 0
                    var sbyte = 0
                    if (f == KqFmt.iq3s) {
                        idx = int(qp[8l * j + grid_entry]) | (((int(qp[64l + j]) >> int(grid_entry)) & 1) << 8)
                        sbyte = int(qp[72l + 4l * j + sign_byte])
                    } elif (f == KqFmt.iq3xxs) {
                        idx = int(qp[8l * j + grid_entry])
                        sbyte = int(ksigns[int((rm_u32(qp, 64l + 4l * j) >> uint(7l * sign_byte)) & 127u)])
                    } elif (f == KqFmt.iq2s) {
                        idx = int(qp[4l * j + grid_entry]) | (((int(qp[64l + j]) >> int(2l * grid_entry)) & 3) << 8)
                        sbyte = int(qp[32l + 4l * j + sign_byte])
                    } elif (f == KqFmt.iq2xs) {
                        let w16 = int(qp[8l * j + 2l * grid_entry]) | (int(qp[8l * j + 2l * grid_entry + 1l]) << 8)
                        idx = w16 & 511
                        sbyte = int(ksigns[w16 >> 9])
                    } else {
                        idx = int(qp[8l * j + grid_entry])
                        sbyte = int(ksigns[int((rm_u32(qp, 8l * j + 4l) >> uint(7l * sign_byte)) & 127u)])
                    }
                    let word = iq3 ? grid[idx] : grid[2 * idx + int(i % 8l) / 4]
                    let mag = int((word >> uint(8l * (i % 4l))) & 255u)
                    let w = ((sbyte >> int(i % 8l)) & 1) != 0 ? -mag : mag
                    let x = int(xp[32l * j + i])
                    if (i < 16l) {
                        dot_lo += w * x
                    } else {
                        dot_hi += w * x
                    }
                }
                isum += sc_lo * dot_lo + sc_hi * dot_hi
            }
            acc += float(isum) * (d * xs[sb])
        }
    }
    return acc
}

//! the stubs' body: every row of the range through the device-plane reference
[unsafe_deref]
def private rm_kq_rows_ref(f : KqFmt; var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) {
    let nsb = n / 256l
    let qsb = kq_dev_qsb(f)
    let ssb = kq_dev_ssb(f)
    let grid = f == KqFmt.iq3s || f == KqFmt.iq3xxs || f == KqFmt.iq2s || f == KqFmt.iq2xs || f == KqFmt.iq2xxs
    for (r in range64(rb, re)) {
        unsafe {
            if (grid) {
                yp[r] = rm_grid_dev_row(f, qp + r * nsb * qsb, sp + r * nsb * ssb, xqp, xsp, n)
            } else {
                yp[r] = rm_kq_dev_row(f, qp + r * nsb * qsb, sp + r * nsb * ssb, xqp, xsp, xbsp, n)
            }
        }
    }
}

//! the row-major K-quant kernels over the DEVICE planes, one [tune] family a format: the 9-argument kq rows contract under the Q8_K activation
[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k4q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.k4, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_companion(fn = "k4q8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=k4"),
 tune_companion(fn = "k4q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=k4",
      fallback = "dot_vpdpbusd_width256_mr8_accs1;dot_maddubs_width256_mr8_accs1;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k4q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.k4, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k5q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.k5, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_companion(fn = "k5q8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=k5"),
 tune_companion(fn = "k5q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=k5",
      fallback = "dot_maddubs_width256_mr8_accs1;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k5q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.k5, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k6q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.k6, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "k6q8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=k6"),
 tune_companion(fn = "k6q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=k6",
      fallback = "dot_vpdpbusd_width512_mr16_accs2;dot_vpdpbusd_width256_mr8_accs1;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k6q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.k6, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k3q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.k3, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_companion(fn = "k3q8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=k3"),
 tune_companion(fn = "k3q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=k3",
      fallback = "dot_vpdpbusd_width512_mr16_accs1;dot_vpdpbusd_width256_mr8_accs1;dot_maddubs_width256_mr8_accs1;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k3q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.k3, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k2q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.k2, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 2, requires = "avx512vnni,avx512bw"),
 tune_companion(fn = "k2q8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=k2"),
 tune_companion(fn = "k2q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=k2",
      fallback = "dot_vpdpbusd_width512_mr16_accs2;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def k2q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.k2, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tq2q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.tq2, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "tq2q8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=tq2"),
 tune_companion(fn = "tq2q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=tq2",
      fallback = "dot_vpdpbusd_width512_mr16_accs1;dot_maddubs_width256_mr8_accs1;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tq2q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.tq2, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tq1q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.tq1, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "tq1q8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=tq1"),
 tune_companion(fn = "tq1q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=tq1",
      fallback = "dot_vpdpbusd_width512_mr16_accs1;dot_maddubs_width256_mr8_accs2;mr4_accs2"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def tq1q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.tq1, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q40q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.q40, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "q40q8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=q40"),
 tune_companion(fn = "q40q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=q40",
      fallback = "dot_vpdpbusd_width256_mr8_accs1;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def q40q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.q40, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def nv4q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.nv4, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "nv4q8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=nv4"),
 tune_companion(fn = "nv4q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=nv4",
      fallback = "dot_vpdpbusd_width256_mr8_accs1;dot_maddubs_width256_mr8_accs1;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def nv4q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.nv4, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4nlq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.iq4nl, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 2, requires = "avxvnni|avx512vnni"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "iq4nlq8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=iq4nl"),
 tune_companion(fn = "iq4nlq8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=iq4nl",
      fallback = "dot_vpdpbusd_width256_mr8_accs1;dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4nlq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.iq4nl, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4xsq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.iq4xs, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_companion(fn = "iq4xsq8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=iq4xs"),
 tune_companion(fn = "iq4xsq8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=iq4xs",
      fallback = "dot_maddubs_width256_mr8_accs1;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq4xsq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.iq4xs, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3s4q8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.iq3s4, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_companion(fn = "iq3s4q8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=iq3s4"),
 tune_companion(fn = "iq3s4q8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=iq3s4",
      fallback = "dot_maddubs_width256_mr8_accs1;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3s4q8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.iq3s4, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3sq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.iq3s, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_companion(fn = "iq3sq8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=iq3s"),
 tune_companion(fn = "iq3sq8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=iq3s",
      fallback = "dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3sq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.iq3s, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3xxsq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.iq3xxs, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_companion(fn = "iq3xxsq8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=iq3xxs"),
 tune_companion(fn = "iq3xxsq8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=iq3xxs",
      fallback = "dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq3xxsq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.iq3xxs, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2sq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.iq2s, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(dot = "vpdpbusd", width = 512, mr = 16, accs = 1, requires = "avx512vnni,avx512bw"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "iq2sq8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=iq2s"),
 tune_companion(fn = "iq2sq8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=iq2s",
      fallback = "dot_vpdpbusd_width512_mr16_accs1;dot_maddubs_width256_mr8_accs1;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2sq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.iq2s, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2xsq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.iq2xs, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "vpdpbusd", width = 256, mr = 8, accs = 1, requires = "avxvnni|avx512vnni"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 2, requires = "avx2"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "iq2xsq8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=iq2xs"),
 tune_companion(fn = "iq2xsq8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=iq2xs",
      fallback = "dot_vpdpbusd_width256_mr8_accs1;dot_maddubs_width256_mr8_accs2;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2xsq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.iq2xs, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2xxsq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    for (t in range64(4l)) {
        unsafe {
            rm_kq_rows_ref(KqFmt.iq2xxs, yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / 256l), xbsp + t * (n / 16l), n, 0l, d)
        }
    }
}

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(mr = 4, requires = "neon"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_companion(fn = "iq2xxsq8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=iq2xxs"),
 tune_companion(fn = "iq2xxsq8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=iq2xxs",
      fallback = "dot_maddubs_width256_mr8;mr4"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq2xxsq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    rm_kq_rows_ref(KqFmt.iq2xxs, yp, qp, sp, xqp, xsp, xbsp, n, rb, re)
}

//! the 1-bit members' row-major reference rows: their device planes ARE their disk-order planes, so a row is the portable
//! `dot_kq` - rows [rb, re) against activation row `xqp`
[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def private grid1_rm_rows_ref(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64; fmt : KqFmt; f : auto(TT)) {
    let nsb = n / KQ_SB_ELEMS
    let qrow = nsb * kq_qsb(fmt)
    let srow = nsb * kq_ssb(fmt)
    for (r in range64(rb, re)) {
        unsafe {
            yp[r] = dot_kq(qp + r * qrow, sp + r * srow, xqp, xsp, xbsp, n, f)
        }
    }
}

//! ... and its four-token tile: every row against each of four activation rows at a row's stride
def private grid1_rm_tile4_ref(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64; fmt : KqFmt; f : auto(TT)) {
    for (t in range64(4l)) {
        unsafe {
            grid1_rm_rows_ref(yp + t * d, qp, sp, xqp + t * n, xsp + t * (n / KQ_SB_ELEMS), xbsp + t * (n / Q8K_SUM_ELEMS), n, 0l, d, fmt, f)
        }
    }
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq1sq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    grid1_rm_tile4_ref(yp, qp, sp, xqp, xsp, xbsp, n, d, KqFmt.iq1s, KqTag_iq1s())
}

def iq1sq8_rm_witness_gen() : bool => false

[tune_perm(dot = "vpdpbusd", width = 512, mr = 16, requires = "avx512vnni,avx512bw"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_perm(mr = 4, accs = 2, requires = "neon"),
 tune_companion(fn = "iq1sq8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=iq1s"),
 tune_companion(fn = "iq1sq8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=iq1s",
      fallback = "dot_vpdpbusd_width512_mr16;dot_maddubs_width256_mr8_accs1;mr4_accs1"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq1sq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    grid1_rm_rows_ref(yp, qp, sp, xqp, xsp, xbsp, n, rb, re, KqFmt.iq1s, KqTag_iq1s())
}

[unsafe_deref, hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq1mq8_rm_tile4_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, d : int64) : void {
    grid1_rm_tile4_ref(yp, qp, sp, xqp, xsp, xbsp, n, d, KqFmt.iq1m, KqTag_iq1m())
}

def iq1mq8_rm_witness_gen() : bool => false

[tune_perm(dot = "maddubs", width = 256, mr = 8, requires = "avx2"),
 tune_perm(dot = "maddubs", width = 256, mr = 8, accs = 1, requires = "avx2"),
 tune_perm(mr = 4, accs = 1, requires = "neon"),
 tune_companion(fn = "iq1mq8_rm_tile4_gen", src = "sb_rm_tile4_template", bind = "fmt=iq1m"),
 tune_companion(fn = "iq1mq8_rm_witness_gen", src = "rm_witness_template"),
 tune(src = "sb_rm_gemv_template", bind = "fmt=iq1m",
      fallback = "dot_maddubs_width256_mr8;mr4_accs1"),
 hint(unsafe_range_check, noalias = qp, noalias = sp, noalias = xqp, noalias = xsp, noalias = xbsp)]
def iq1mq8_rm_gemv_gen(var yp : float?; qp : uint8 const?; sp : uint8 const?; xqp : int8 const?; xsp : float const?; xbsp : int const?; n, rb, re : int64) : void {
    grid1_rm_rows_ref(yp, qp, sp, xqp, xsp, xbsp, n, rb, re, KqFmt.iq1m, KqTag_iq1m())
}

//! the row-major families by tag, the rare rail's and the cells' one dispatch under `kq_fmt_stamp`: rows [rb, re) of a device
//! plane against one activation row (`rm_gemv_gen`), and every row against four token rows at a row's stride (`rm_tile4_gen`);
//! q8's planes are the int8 rows and the f16 scales the other members' byte planes stand in for
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; _xbs : int const?; n, rb, re : int64; _f : KqTag_q8) {
    unsafe {
        q8q8_rm_gemv_gen(yp, reinterpret<int8 const?>(dq), reinterpret<uint16 const?>(ds), xq, xs, n, rb, re)
    }
}

def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; _xbs : int const?; n, d : int64; _f : KqTag_q8) {
    unsafe {
        q8q8_rm_tile4_gen(yp, reinterpret<int8 const?>(dq), reinterpret<uint16 const?>(ds), xq, xs, n, d)
    }
}

def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_k4) => k4q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_k5) => k5q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_k6) => k6q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_q40) => q40q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_q51) => q51q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq4xs) => iq4xsq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_k3) => k3q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq3s) => iq3sq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq3xxs) => iq3xxsq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq4nl) => iq4nlq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_k2) => k2q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq2s) => iq2sq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq2xs) => iq2xsq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq2xxs) => iq2xxsq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_mx4) => mx4q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq4nl32) => iq4nl32q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq3s4) => iq3s4q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_q4032) => q4032q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_q5032) => q5032q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_nv4) => nv4q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_mlx4) => mlx4q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_mlx8) => mlx8q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_mlx4b) => mlx4bq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_mlx8b) => mlx8bq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_mlx6b) => mlx6bq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_q20) => q20q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_q10) => q10q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq1s) => iq1sq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)
def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_iq1m) => iq1mq8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)

def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_tq2) => tq2q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)

def rm_gemv_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, rb, re : int64; _f : KqTag_tq1) => tq1q8_rm_gemv_gen(yp, dq, ds, xq, xs, xbs, n, rb, re)

def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_k4) => k4q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_k5) => k5q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_k6) => k6q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_q40) => q40q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_q51) => q51q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq4xs) => iq4xsq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_k3) => k3q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq3s) => iq3sq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq3xxs) => iq3xxsq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq4nl) => iq4nlq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_k2) => k2q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq2s) => iq2sq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq2xs) => iq2xsq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq2xxs) => iq2xxsq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_mx4) => mx4q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq4nl32) => iq4nl32q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq3s4) => iq3s4q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_q4032) => q4032q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_q5032) => q5032q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_nv4) => nv4q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_mlx4) => mlx4q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_mlx8) => mlx8q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_mlx4b) => mlx4bq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_mlx8b) => mlx8bq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_mlx6b) => mlx6bq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_q20) => q20q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_q10) => q10q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq1s) => iq1sq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_iq1m) => iq1mq8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_tq2) => tq2q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)

def rm_tile4_gen(var yp : float?; dq, ds : uint8 const?; xq : int8 const?; xs : float const?; xbs : int const?; n, d : int64; _f : KqTag_tq1) => tq1q8_rm_tile4_gen(yp, dq, ds, xq, xs, xbs, n, d)
