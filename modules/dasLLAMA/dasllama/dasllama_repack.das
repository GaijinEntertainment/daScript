options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_repack shared public

require dasllama/dasllama_kqformat   // iq3s_grid - the panel unpack gathers through the codebook
require dasllama/dasllama_lint public
require dasllama/dasllama_math_default  // k4_sc_mn — the kq 6-bit sc/mn decoder (stays there: hot in the kq dots, auto-inline is same-module-only)
require dasllama/dasllama_math          // transpose_ct
require dasllama/dasllama_convert       // cvt_f32_to_f16_sat - the transducer's halves

// Disk-order -> compute-order kernel data repacking, ALL weight formats, platform-neutral.
// Each repack rearranges one 2D tensor IN PLACE into the grp<mr> interleave the stamped CPU
// row cores read; GPU backends never repack (they gather device planes in dasllama_layout).
// Number sources stay with their owners: the dasllama_math_gen_* `_gen` twins feed stamped
// companion numbers, dasllama_math's `_bake` selectors feed cross-box override numbers —
// this module is the pure transform, parameterized by (mr, wbias, kgroup).

// ===== disk-order bit extractors (the K-quant on-disk packing) =====

//! low 4 bits of weight k off a disk-order k4/k5 nibble row (128 bytes per superblock)
def k45_nib(rowq : uint8 const?; k : int64) : uint {
    let js = k / 64l
    let rem = k % 64l
    let b = uint(unsafe(rowq[js * 32l + rem % 32l]))
    return rem < 32l ? b & 15u : b >> 4u
}

//! the 5th bit of weight k off a disk-order k5 qh row (32 bytes per superblock)
def k5_hbit(rowh : uint8 const?; k : int64) : uint {
    let js = int(k / 64l)
    let rem = k % 64l
    return (uint(unsafe(rowh[rem % 32l])) >> uint(2 * js + (rem < 32l ? 0 : 1))) & 1u
}

//! low 4 bits of weight k off a disk-order k6 ql row (128 bytes per superblock)
def k6_nib(rowq : uint8 const?; k : int64) : uint {
    let h = k / 128l
    let g = (k % 128l) / 32l
    let b = uint(unsafe(rowq[h * 64l + (g % 2l) * 32l + k % 32l]))
    return g < 2l ? b & 15u : b >> 4u
}

struct private RepackField {
    src : int64     //!< byte offset of the field in the unit's disk-order scale row
    width : int64   //!< bytes per element
    count : int64   //!< elements
}

//! Runs `blk` with each plane's source rows: `sq` / `ss` where given (the interleave written once, the tail rows past the
//! last whole group of `mr` copied verbatim), else a copy of the plane the interleave then rewrites in place
def private repack_from(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; qbytes, sbytes, d, mr : int64;
                        blk : block<(tqp : uint8 const?; tsp : uint8 const?) : void>) {
    var tq, ts : array<uint8>
    unsafe {
        var qp = sq
        if (qp == null && qbytes > 0l) {
            tq |> reserve(qbytes)
            tq |> resize(qbytes)
            memcpy(addr(tq[0]), kq, qbytes)
            qp = addr<uint8 const?>(tq[0])
        }
        var sp = ss
        if (sp == null && sbytes > 0l) {
            ts |> reserve(sbytes)
            ts |> resize(sbytes)
            memcpy(addr(ts[0]), ks, sbytes)
            sp = addr<uint8 const?>(ts[0])
        }
        invoke(blk, qp, sp)
        let tail = (d / mr) * mr
        if (tail < d) {
            if (sq != null) {
                let row = qbytes / d
                memcpy(kq + tail * row, sq + tail * row, (d - tail) * row)
            }
            if (ss != null) {
                let row = sbytes / d
                memcpy(ks + tail * row, ss + tail * row, (d - tail) * row)
            }
        }
    }
    delete tq
    delete ts
}

//! The quant-plane interleave of a unit made of `colw`-byte columns: column c of unit u in row r
//! lands at [g][u][c][r][colw] - the form the column kernels read, mr rows' columns adjacent.
[unsafe_deref, arch(at = "../ARCHITECTURE_CPU_KERNELS.md#grp-repack-interleaves")]
def private repack_columns(var dst : uint8?; src : uint8 const?; nunits, ubytes, colw, d, mr : int64; xb : uint = 0u) {
    let row = nunits * ubytes
    let cols = ubytes / colw
    let x4 = xb * 0x01010101u
    let x8 = uint64(x4) | (uint64(x4) << 32ul)
    unsafe {
        for (g in range64(d / mr)) {
            for (u in range64(nunits)) {
                let db = g * mr * row + u * ubytes * mr
                for (r in range64(mr)) {
                    let sb = (g * mr + r) * row + u * ubytes
                    if (colw == 4l) {
                        var d4 = reinterpret<uint?>(dst + db)
                        let s4 = reinterpret<uint const?>(src + sb)
                        for (c in range64(cols)) {
                            d4[c * mr + r] = s4[c] ^ x4
                        }
                    } elif (colw == 8l) {
                        var d8 = reinterpret<uint64?>(dst + db)
                        let s8 = reinterpret<uint64 const?>(src + sb)
                        for (c in range64(cols)) {
                            d8[c * mr + r] = s8[c] ^ x8
                        }
                    } else {
                        for (c in range64(cols)) {
                            for (t in range64(colw)) {
                                dst[db + (c * mr + r) * colw + t] = uint8(uint(src[sb + c * colw + t]) ^ xb)
                            }
                        }
                    }
                }
            }
        }
    }
}

//! The scale-plane interleave, field-major: each field of the unit's disk-order row lands as
//! [g][u][field][i][r][width], the fields in destination order with their source offsets.
[unsafe_deref]
def private repack_fields(var dst : uint8?; src : uint8 const?; nunits, ssb, d, mr : int64; fields : array<RepackField>) {
    let srow = nunits * ssb
    unsafe {
        for (g in range64(d / mr)) {
            for (u in range64(nunits)) {
                var fb = g * mr * srow + u * ssb * mr
                for (f in fields) {
                    for (r in range64(mr)) {
                        let sb = (g * mr + r) * srow + u * ssb + f.src
                        if (f.width == 1l) {
                            for (i in range64(f.count)) {
                                dst[fb + i * mr + r] = src[sb + i]
                            }
                        } elif (f.width == 2l) {
                            var d2 = reinterpret<uint16?>(dst + fb)
                            let s2 = reinterpret<uint16 const?>(src + sb)
                            for (i in range64(f.count)) {
                                d2[i * mr + r] = s2[i]
                            }
                        } else {
                            for (i in range64(f.count)) {
                                for (b in range64(f.width)) {
                                    dst[fb + (i * mr + r) * f.width + b] = src[sb + i * f.width + b]
                                }
                            }
                        }
                    }
                    fb += f.width * f.count * mr
                }
            }
        }
    }
}

//! the k4 row: [f16 d x mr][f16 dmin (or pad) x mr][8 sub-scales x mr][8 mins (or pad) x mr]
def private k4_row_fields() : array<RepackField> => [RepackField(src = 0l, width = 2l, count = 1l), RepackField(src = 2l, width = 2l, count = 1l), RepackField(src = 4l, width = 1l, count = 16l)]

// the k6 row: [16 int8 sub-scales x mr][f16 d x mr] - k6 and k3
def private k6_row_fields() : array<RepackField> => [RepackField(src = 0l, width = 1l, count = 16l), RepackField(src = 16l, width = 2l, count = 1l)]

def private verbatim_unit_field(width, count : int64) : array<RepackField> => [RepackField(src = 0l, width = width, count = count)]

//! The unit form of a repack: `nunits` units of `qsb` quant bytes as four-byte columns, the scale row's `fields` interleaved
def private repack_unit_form(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; nunits, d, mr, qsb, ssb : int64; fields : array<RepackField>) {
    repack_from(kq, ks, sq, ss, d * nunits * qsb, d * nunits * ssb, d, mr) $(tqp, tsp) {
        repack_columns(kq, tqp, nunits, qsb, 4l, d, mr)
        repack_fields(ks, tsp, nunits, ssb, d, mr, fields)
    }
}

//! One weight tensor's planes ([d rows x n cols] at the pointers) into the grp<mr> interleave the
//! format's kernels read - in place, or read from the source planes `sq` / `ss` where given (the
//! format's `repack_grp` overload through the stamp).
def repack_kq_grp(fmt : KqFmt; var kq : uint8?; var ks : uint8?; n, d, mr : int64; sq : uint8 const? = null; ss : uint8 const? = null) {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    kq_fmt_stamp(fmt) $(F) {
        repack_grp(kq, ks, sq, ss, n, d, mr, F)
    }
}

[unused_argument(_sq, _ss)]
def repack_grp(var _kq : uint8?; var _ks : uint8?; _sq, _ss : uint8 const?; _n, _d, _mr : int64; _f : KqTag_q8) {
    panic("q8 planes repack through repack_q8q8_grp (int8 quants, f32 scales, the bias and k-group axes)")
}

//! mr-generalized Q8 interleave repack (the q8q8_repack_type(mr) layout), the scale plane `swidth` bytes a block (4 = f32,
//! 2 = binary16), read from the source planes `swp` / `ssp` where given, else in place. Group bytes biased by wbias
//! (bias128: w^0x80) in the interleave's write; tail rows stay row-major AND unbiased.
def repack_q8q8_planes(var wp : int8?; var sp : uint8?; swidth, n, d, mr : int64; wbias : int64 = 0l; kgroup : int64 = 4l;
                       swp : int8 const? = null; ssp : uint8 const? = null) {
    // a zero here means the caller read layout numbers a lane context cannot see — name the
    // failure instead of a bare div0
    if (mr <= 0l || kgroup <= 0l) {
        panic("repack_q8q8_grp: mr={mr} kgroup={kgroup} - layout numbers unreadable (pool-lane context globals?)")
    }
    if (wbias != 0l && wbias != 128l) {
        panic("repack_q8q8_grp: a bias of {wbias} - the group bytes carry bias128 (the byte xor 0x80) or none")
    }
    let nb = n / 32l
    let xb = wbias != 0l ? 0x80u : 0u   //! int8 truncation makes +128 the byte xor 0x80
    unsafe {
        var wb = reinterpret<uint8?>(wp)
        repack_from(wb, sp, reinterpret<uint8 const?>(swp), ssp, d * n, d * nb * swidth, d, mr) $(twp, tsp) {
            repack_columns(wb, twp, 1l, n, kgroup, d, mr, xb)
            repack_fields(sp, tsp, nb, swidth, d, mr, verbatim_unit_field(swidth, 1l))
        }
    }
}

//! repack_q8q8_planes over an f32 scale plane
def repack_q8q8_grp(var wp : int8?; var sp : float?; n, d, mr : int64; wbias : int64 = 0l; kgroup : int64 = 4l) {
    repack_q8q8_planes(wp, unsafe(reinterpret<uint8?>(sp)), 4l, n, d, mr, wbias, kgroup)
}

//! repack_q8q8_planes over a binary16 scale plane
def repack_q8q8_grp(var wp : int8?; var sp : uint16?; n, d, mr : int64; wbias : int64 = 0l; kgroup : int64 = 4l) {
    repack_q8q8_planes(wp, unsafe(reinterpret<uint8?>(sp)), 2l, n, d, mr, wbias, kgroup)
}

//! mr-generalized MXFP4 plane repack (mr=4 reproduces the old hand arm64-laneq mx interleave
//! byte-for-byte): the nibble bytes as four-byte columns per block, mapping byte-for-byte onto
//! the grp<mr> Q8 order (see expand_mx4_region_q8); the e8m0 scale one byte per block.
def repack_grp(var np : uint8?; var ep : uint8?; sq, ss : uint8 const?; n, d, mr : int64; _f : KqTag_mx4) {
    repack_unit_form(np, ep, sq, ss, n / KQ_B32_ELEMS, d, mr, MX4_QB, MX4_SB, verbatim_unit_field(MX4_SB, 1l))
}

//! mr-generalized per-32 plane repack (grp1 == disk order): quant bytes as four-byte columns in mx4 order; q20 and q10 panic past mr 1
def repack_grp(var qp : uint8?; var sp : uint8?; sq, ss : uint8 const?; n, d, mr : int64;
               f : KqTag_q51 | KqTag_iq4nl32 | KqTag_q4032 | KqTag_q5032 | KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b | KqTag_q20 | KqTag_q10) {
    let sg = b32_sgroup(f)
    if (sg > 1l && mr > 1l) {
        panic("repack_grp: a {sg}-block scale group's planes sit in disk order - no grp<{mr}> interleave carries the group's shared unit")
    }
    repack_unit_form(qp, sp, sq, ss, n / (KQ_B32_ELEMS * sg), d, mr, b32_qb(f) * sg, b32_sb(f), verbatim_unit_field(b32_sb(f), 1l))
}

def private grid1_fmt(_f : KqTag_iq1s) : KqFmt => KqFmt.iq1s
def private grid1_fmt(_f : KqTag_iq1m) : KqFmt => KqFmt.iq1m

//! the 1-bit members keep disk order: in place nothing moves, from the source planes they are copied
[unused_argument(mr)]
def repack_grp(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr : int64; f : KqTag_iq1s | KqTag_iq1m) {
    let fmt = grid1_fmt(f)
    let nsb = n / kq_elems(fmt)
    unsafe {
        if (sq != null) {
            memcpy(kq, sq, d * nsb * kq_qsb(fmt))
        }
        if (ss != null) {
            memcpy(ks, ss, d * kq_sbytes(fmt, nsb))
        }
    }
}

//! the bytes of the decoded scale rows a 1-bit group's panel carries past its weights: iq2xs's grp scale row a superblock and row
def grid1_scale_panel_bytes(mr, nsb : int64) : int64 => mr * nsb * IQ2XS_SSB

//! a 1-bit superblock's f16 d bits off its disk-order scale bytes: IQ1_S's d, IQ1_M's assembled off its four words
def private grid1_d_bits(s : uint8 const?; _f : KqTag_iq1s) : uint => u16_le(s, 0l)
def private grid1_d_bits(s : uint8 const?; _f : KqTag_iq1m) : uint {
    let w = iq1m_scale_words(s, 0l)
    return iq1m_d_bits(w[0], w[1], w[2], w[3])
}

//! a 1-bit superblock's octet (`ib`, `l`): its grid index, its delta sign and its 16-weight strip's scale field, off the
//! disk-order quant bytes `q` and scale bytes `s`
typedef Grid1OctetFields = tuple<idx : int; neg : bool; sc : int>   //! an octet's grid index, delta sign (-1/8) and strip scale 2s + 1

[unused_argument(s)]
def private grid1_octet_fields(q, s : uint8 const?; ib, l : int64; _f : KqTag_iq1s) : Grid1OctetFields {
    let qh = u16_le(q, IQ1_QS_BYTES + 2l * ib)
    unsafe {
        return (idx = int(q[4l * ib + l]) | int(iq1s_hi(qh, uint(l)) << 8u), neg = iq1s_neg(qh) != 0u, sc = int(iq1s_sc(qh)))
    }
}
def private grid1_octet_fields(q, s : uint8 const?; ib, l : int64; _f : KqTag_iq1m) : Grid1OctetFields {
    unsafe {
        let qhb = uint(q[IQ1_QS_BYTES + 2l * ib + l / 2l])
        let o = uint(l % 2l)
        let hb = int(2l * ib + l / 2l)
        return (idx = int(q[4l * ib + l]) | int(iq1m_hi(qhb, o) << 8u), neg = iq1m_neg(qhb, o) != 0u, sc = 2 * iq1m_half_scale(u16_le(s, int64(2 * (hb / 4))), hb) + 1)
    }
}

[arch(at = "../ARCHITECTURE_ENGINE_FORMATS_IQ1.md#iq1-grp-cpu")]
def unpack_grid1_panel(kqg, ksg : uint8 const?; var dst : uint8?; mr, nsb, qsb, ssb : int64; f : auto(TT)) {
    let grid = iq1s_grid()
    unsafe {
        var sdst = dst + mr * nsb * KQ_SB_ELEMS
        var wd = reinterpret<uint?>(dst)
        for (sbi in range64(nsb)) {
            let ow = sbi * (KQ_SB_ELEMS / 4l) * mr
            let so = sbi * IQ2XS_SSB * mr
            for (r in range64(mr)) {
                let q = kqg + (r * nsb + sbi) * qsb
                let sc = ksg + (r * nsb + sbi) * ssb
                let dbits = grid1_d_bits(sc, f)
                sdst[so + 2l * r] = uint8(dbits & 0xFFu)
                sdst[so + 2l * r + 1l] = uint8(dbits >> 8u)
                sdst[so + 2l * mr + 2l * r] = 0u8
                sdst[so + 2l * mr + 2l * r + 1l] = 0u8
                for (ib in range64(8l)) {
                    for (l in range64(4l)) {
                        let fd = grid1_octet_fields(q, sc, ib, l, f)
                        let w = grid1_octet_words(iq1_grid_entry(grid, fd.idx), fd.neg ? -1 : 1)
                        let wo = ow + (l / 2l) * 32l * mr + (ib * 4l + 2l * (l % 2l)) * mr + r   // `store_grid_panel_pair`'s two dwords
                        wd[wo] = w.x
                        wd[wo + mr] = w.y
                        if (l % 2l == 0l) {
                            sdst[so + 4l * mr + (2l * ib + l / 2l) * mr + r] = uint8(fd.sc)
                        }
                    }
                }
            }
        }
    }
}

//! the k4/k5 scale row: d and dmin verbatim, then the 12 packed 6-bit sc/mn bytes DECODED into the two 8-strip fields
[unsafe_deref]
def private repack_k45_scales(var ks : uint8?; tsp : uint8 const?; nsb, d, mr : int64) {
    repack_fields(ks, tsp, nsb, K4_SSB, d, mr, [RepackField(src = 0l, width = 2l, count = 1l), RepackField(src = 2l, width = 2l, count = 1l)])
    let srow = nsb * K4_SSB
    unsafe {
        for (g in range64(d / mr)) {
            for (sbi in range64(nsb)) {
                let ds = g * mr * srow + sbi * K4_SSB * mr
                for (r in range64(mr)) {
                    let ss = (g * mr + r) * srow + sbi * K4_SSB
                    for (blk in range64(8l)) {
                        let sm = k4_sc_mn(tsp + ss + 4l, blk)
                        ks[ds + 4l * mr + blk * mr + r] = uint8(sm.x)
                        ks[ds + 12l * mr + blk * mr + r] = uint8(sm.y)
                    }
                }
            }
        }
    }
}

// the k4/k5 nibble re-pairing: the disk k/k+32 pairs become the kernels' k/k+16 pairs, four-byte
// columns of (blk, j); k5 also packs the two high bits per column into its qh plane
[unsafe_deref]
def private repack_k45_quants(var kq : uint8?; tqp : uint8 const?; nsb, d, mr : int64; qsb : int64) {
    let qrow = nsb * qsb
    unsafe {
        for (g in range64(d / mr)) {
            for (sbi in range64(nsb)) {
                let dq = g * mr * qrow + sbi * qsb * mr
                for (r in range64(mr)) {
                    let sq = (g * mr + r) * qrow + sbi * qsb
                    for (blk in range64(8l)) {
                        for (j in range64(4l)) {
                            var hb = 0u
                            for (t in range64(4l)) {
                                let k = blk * 32l + j * 4l + t
                                let lo = k45_nib(tqp + sq, k)
                                let hi = k45_nib(tqp + sq, k + 16l)
                                kq[dq + ((blk * 4l + j) * mr + r) * 4l + t] = uint8(lo | (hi << 4u))
                                if (qsb == K5_QSB) {
                                    hb |= k5_hbit(tqp + sq + 128l, k) << uint(t)
                                    hb |= k5_hbit(tqp + sq + 128l, k + 16l) << uint(4l + t)
                                }
                            }
                            if (qsb == K5_QSB) {
                                kq[dq + 128l * mr + (blk * 4l + j) * mr + r] = uint8(hb)
                            }
                        }
                    }
                }
            }
        }
    }
}

//! mr-generalized K-quant plane repack, one overload per format. k4/k5 (kq v2) also DECODE the
//! 6-bit scale packing into the u8 sc/mn planes — the padded-disk 20B rows and the decoded
//! 20B/row grp regions share one stride.
def repack_grp(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr : int64; _f : KqTag_k4) {
    let nsb = n / 256l
    repack_from(kq, ks, sq, ss, d * nsb * K4_QSB, d * nsb * K4_SSB, d, mr) $(tqp, tsp) {
        repack_k45_quants(kq, tqp, nsb, d, mr, K4_QSB)
        repack_k45_scales(ks, tsp, nsb, d, mr)
    }
}

def repack_grp(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr : int64; _f : KqTag_k5) {
    let nsb = n / 256l
    repack_from(kq, ks, sq, ss, d * nsb * K5_QSB, d * nsb * K5_SSB, d, mr) $(tqp, tsp) {
        repack_k45_quants(kq, tqp, nsb, d, mr, K5_QSB)
        repack_k45_scales(ks, tsp, nsb, d, mr)
    }
}

//! k6: the disk ql nibbles re-paired into four-byte columns of (blk, j), the qh two-bit tops
//! re-packed per sub-block into the high plane; the k6 scale row verbatim.
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#kq-subblock-planes")]
def repack_grp(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr : int64; _f : KqTag_k6) {
    let nsb = n / 256l
    repack_from(kq, ks, sq, ss, d * nsb * K6_QSB, d * nsb * K6_SSB, d, mr) $(tqp, tsp) {
        repack_k6_quants(kq, tqp, nsb, d, mr)
        repack_fields(ks, tsp, nsb, K6_SSB, d, mr, k6_row_fields())
    }
}

//! a hand loop takes its operands as arguments: a block body reloads its captures through the frame after every byte store, measurable on a plane-sized loop
[unsafe_deref]
def private repack_k6_quants(var kq : uint8?; tqp : uint8 const?; nsb, d, mr : int64) {
    let qrow = nsb * K6_QSB
    unsafe {
        for (g in range64(d / mr)) {
            for (sbi in range64(nsb)) {
                let dq = g * mr * qrow + sbi * K6_QSB * mr
                for (r in range64(mr)) {
                    let sq = (g * mr + r) * qrow + sbi * K6_QSB
                    for (blk in range64(8l)) {
                        for (j in range64(4l)) {
                            for (t in range64(4l)) {
                                let k = blk * 32l + j * 4l + t
                                let lo = k6_nib(tqp + sq, k)
                                let hi = k6_nib(tqp + sq, k + 16l)
                                kq[dq + ((blk * 4l + j) * mr + r) * 4l + t] = uint8(lo | (hi << 4u))
                            }
                        }
                    }
                    for (blk in range64(8l)) {   // qh re-packed per sub-block
                        for (half in range64(2l)) {
                            for (t in range64(4l)) {
                                var qhbyte = 0u
                                for (j in range64(4l)) {
                                    let l = (blk / 4l) * 32l + half * 16l + j * 4l + t
                                    qhbyte |= ((uint(tqp[sq + 128l + l]) >> uint(2l * (blk % 4l))) & 3u) << uint(2l * j)
                                }
                                kq[dq + 128l * mr + ((blk * 2l + half) * mr + r) * 4l + t] = uint8(qhbyte)
                            }
                        }
                    }
                }
            }
        }
    }
}

//! q40: the disk bytes already carry the k / k+16 nibble pairing, so the quants are a pure
//! column gather; scales interleave per block: [blk 0..7][mr x f16 d].
def repack_grp(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr : int64; _f : KqTag_q40) {
    repack_unit_form(kq, ks, sq, ss, n / KQ_SB_ELEMS, d, mr, Q40_QSB, Q40_SSB, verbatim_unit_field(2l, 8l))
}

//! iq4nl: q40's plane shapes byte for byte.
def repack_grp(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr : int64; _f : KqTag_iq4nl) {
    repack_grp(kq, ks, sq, ss, n, d, mr, KqTag_q40())
}

[arch(at="../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-planes")]
def repack_grp(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr : int64; _f : KqTag_nv4) {
    repack_unit_form(kq, ks, sq, ss, n / KQ_SB_ELEMS, d, mr, NV4_QSB, NV4_SSB, verbatim_unit_field(2l, 8l))
}

//! iq4xs: the q40 quant gather (the disk k/k+16 pairing IS the k4 tiling) and the k4 row over
//! the DECODED 20B scale row (its pad bytes are zero on the plane, so verbatim lands them).
def repack_grp(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr : int64; _f : KqTag_iq4xs) {
    repack_column_form(kq, ks, sq, ss, n, d, mr, IQ4XS_QSB, IQ4XS_SSB)
}

//! iq3s4: iq4xs's plane pair exactly (the k4 nibble tiling under the 20B signed-sub-scale row).
def repack_grp(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr : int64; _f : KqTag_iq3s4) {
    repack_grp(kq, ks, sq, ss, n, d, mr, KqTag_iq4xs())
}

//! k3: qs and hmask re-packed per sub-block into four-byte columns (the 2-bit lanes and the
//! high bits gathered per column); scales interleave as k6's row ([16 x mr int8][mr x f16 d]).
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#kq-subblock-planes")]
def repack_grp(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr : int64; _f : KqTag_k3) {
    let nsb = n / 256l
    repack_from(kq, ks, sq, ss, d * nsb * K3_QSB, d * nsb * K3_SSB, d, mr) $(tqp, tsp) {
        repack_k3_quants(kq, tqp, nsb, d, mr)
        repack_fields(ks, tsp, nsb, K3_SSB, d, mr, k6_row_fields())
    }
}

[unsafe_deref]
def private repack_k3_quants(var kq : uint8?; tqp : uint8 const?; nsb, d, mr : int64) {
    let qrow = nsb * K3_QSB
    unsafe {
        for (g in range64(d / mr)) {
            for (sbi in range64(nsb)) {
                let dq = g * mr * qrow + sbi * K3_QSB * mr
                for (r in range64(mr)) {
                    let sq = (g * mr + r) * qrow + sbi * K3_QSB
                    for (blk in range64(8l)) {   // qs and hmask re-packed per sub-block
                        for (half in range64(2l)) {
                            for (t in range64(4l)) {
                                var qbyte = 0u
                                for (j in range64(4l)) {
                                    let l = (blk / 4l) * 32l + half * 16l + j * 4l + t
                                    qbyte |= ((uint(tqp[sq + l]) >> uint(2l * (blk % 4l))) & 3u) << uint(2l * j)
                                }
                                kq[dq + ((blk * 2l + half) * mr + r) * 4l + t] = uint8(qbyte)
                            }
                        }
                        for (t in range64(4l)) {
                            var hbyte = 0u
                            for (sidx in range64(8l)) {
                                hbyte |= ((uint(tqp[sq + 64l + sidx * 4l + t]) >> uint(blk)) & 1u) << uint(sidx)
                            }
                            kq[dq + 64l * mr + (blk * mr + r) * 4l + t] = uint8(hbyte)
                        }
                    }
                }
            }
        }
    }
}

// the column-form formats: the whole quant row as four-byte columns (qs, qh, sign, aux and grid
// bytes stay in place per column - the kernels compose per block), the k4 row for the scales
def private repack_column_form(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr, qsb, ssb : int64) {
    repack_unit_form(kq, ks, sq, ss, n / KQ_SB_ELEMS, d, mr, qsb, ssb, k4_row_fields())
}

//! iq3s: 26 four-byte columns of [qs 64][qh 8][signs 32], the k4 scale row.
def repack_grp(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr : int64; _f : KqTag_iq3s) {
    repack_column_form(kq, ks, sq, ss, n, d, mr, IQ3S_QSB, IQ3S_SSB)
}

//! k2: the qs bytes as 16 four-byte columns (the 2-bit lanes stay in place - the kernels shift
//! per group); the scale row interleaves FIELD-MAJOR as [16 sc/min bytes x mr][mr x f16 d]
//! [mr x f16 dmin] (contiguous d rows for the emitter's f16 vector loads).
def repack_grp(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr : int64; _f : KqTag_k2) {
    repack_unit_form(kq, ks, sq, ss, n / KQ_SB_ELEMS, d, mr, K2_QSB, K2_SSB, [RepackField(src = 4l, width = 1l, count = 16l), RepackField(src = 0l, width = 2l, count = 1l), RepackField(src = 2l, width = 2l, count = 1l)])
}

def private tern_fmt(_f : KqTag_tq2) : KqFmt => KqFmt.tq2
def private tern_fmt(_f : KqTag_tq1) : KqFmt => KqFmt.tq1

//! the ternary members: the quant row as four-byte columns (tq2's 16 are k2's, tq1's 13), the scale row [mr x f16 d] alone.
def repack_grp(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr : int64; f : KqTag_tq2 | KqTag_tq1) {
    repack_unit_form(kq, ks, sq, ss, n / KQ_SB_ELEMS, d, mr, kq_qsb(tern_fmt(f)), kq_ssb(tern_fmt(f)), verbatim_unit_field(2l, 1l))
}

//! iq2s: 18 four-byte columns of [idx 32][signs 32][qh 8], the k4 row with 16 strips.
def repack_grp(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr : int64; _f : KqTag_iq2s) {
    repack_column_form(kq, ks, sq, ss, n, d, mr, IQ2S_QSB, IQ2S_SSB)
}

//! iq2xs: 16 four-byte columns of the u16 qs words (a word's two bytes share a column), the
//! k4 row with 16 strips.
def repack_grp(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr : int64; _f : KqTag_iq2xs) {
    repack_column_form(kq, ks, sq, ss, n, d, mr, IQ2XS_QSB, IQ2XS_SSB)
}

//! iq2xxs: 16 four-byte columns of [grid bytes][aux32] per block, the k4 row with 16 strips.
def repack_grp(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr : int64; _f : KqTag_iq2xxs) {
    repack_column_form(kq, ks, sq, ss, n, d, mr, IQ2XXS_QSB, IQ2XXS_SSB)
}

// ===== grp<mr> panel unpack (the byte-expanded tile form the kq stamps load) =====

//! Unpack ONE group's packed grp<mr> k5/k6 quant panel into the BYTE-EXPANDED tile form (wlo/whi
//! kqBytes stamps load verbatim). SWAR over uint64 lanes: k5 deposit uses an add-carry test
//! ((x+0x7F)&0x80) to fold the high bit; k6 tops sit at a uniform shift per block.
[unsafe_deref, hint(unsafe_range_check, noalias = kqg, noalias = dst)]
//! iq3s panel unpack: the grid gather + sign apply, packed grp planes -> the byte-expanded
//! signed panel. One grid word = 4 elements = ONE i32 store; the sign nibble expands through
//! the mask table and negates byte-wise (magnitudes are odd 1..15 - no cross-byte carry).
def unpack_iq3s_panel_grp(kqg : uint8 const?; var dst : uint8?; mr, nsb : int64) {
    let grid = iq3s_grid()
    let smask = sign_masks_iq()
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * 104l * mr
            let ob = sbi * 256l * mr
            for (r in range64(mr)) {
                for (blk in range64(8l)) {
                    let hp = 64l + blk
                    let qh = int(kqg[qb + ((hp / 4l) * mr + r) * 4l + hp % 4l])
                    for (l in range64(4l)) {
                        let sp = 72l + blk * 4l + l
                        let sgn = int(kqg[qb + ((sp / 4l) * mr + r) * 4l + sp % 4l])
                        let q1p = blk * 8l + 2l * l
                        let q2p = q1p + 1l
                        let i1 = int(kqg[qb + ((q1p / 4l) * mr + r) * 4l + q1p % 4l]) | ((qh << int(8l - 2l * l)) & 256)
                        let i2 = int(kqg[qb + ((q2p / 4l) * mr + r) * 4l + q2p % 4l]) | ((qh << int(7l - 2l * l)) & 256)
                        store_grid_panel_pair(dst, ob, blk, l, r, mr, grid[i1], grid[i2], sgn, smask)
                    }
                }
            }
        }
    }
}

//! iq3xxs: 24 four-byte columns of [qs][aux] per block, the k4 scale row (d halved, strips, pads).
def repack_grp(var kq : uint8?; var ks : uint8?; sq, ss : uint8 const?; n, d, mr : int64; _f : KqTag_iq3xxs) {
    repack_column_form(kq, ks, sq, ss, n, d, mr, IQ3XXS_QSB, IQ3XXS_SSB)
}

//! iq3xxs panel unpack: the halved-grid gather + ksigns sign apply, packed grp planes -> the
//! byte-expanded signed panel (the iq3s panel form — the shared fmt-33/34 tile reads it).
[unsafe_deref]
def unpack_iq3xxs_panel_grp(kqg : uint8 const?; var dst : uint8?; mr, nsb : int64) {
    let grid = iq3xxs_grid()
    let ksg = ksigns_iq2xs()
    let smask = sign_masks_iq()
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * 96l * mr
            let ob = sbi * 256l * mr
            for (r in range64(mr)) {
                for (blk in range64(8l)) {
                    var aux = 0u
                    for (t in range64(4l)) {
                        let ap = 64l + blk * 4l + t
                        aux |= uint(kqg[qb + ((ap / 4l) * mr + r) * 4l + ap % 4l]) << uint(8l * t)
                    }
                    for (l in range64(4l)) {
                        let sgn = int(ksg[int((aux >> uint(7l * l)) & 127u)])
                        let q1p = blk * 8l + 2l * l
                        let q2p = q1p + 1l
                        let i1 = int(kqg[qb + ((q1p / 4l) * mr + r) * 4l + q1p % 4l])
                        let i2 = int(kqg[qb + ((q2p / 4l) * mr + r) * 4l + q2p % 4l])
                        store_grid_panel_pair(dst, ob, blk, l, r, mr, grid[i1], grid[i2], sgn, smask)
                    }
                }
            }
        }
    }
}

//! iq2s panel unpack: the 10-bit qs|qh gather off the u64 grid (TWO words per index - eight
//! magnitudes {8, 25, 43}) + the block's own sign bytes, packed grp planes -> the shared
//! byte-expanded signed panel (the fmt-33/34 panel form; d is pre-eighth-ed at transcode).
[unsafe_deref]
def unpack_iq2s_panel_grp(kqg : uint8 const?; var dst : uint8?; mr, nsb : int64) {
    let grid = iq2s_grid2()
    let smask = sign_masks_iq()
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * 72l * mr
            let ob = sbi * 256l * mr
            for (r in range64(mr)) {
                for (blk in range64(8l)) {
                    let hp = 64l + blk
                    let qh = int(kqg[qb + ((hp / 4l) * mr + r) * 4l + hp % 4l])
                    for (l in range64(4l)) {
                        let sp = 32l + blk * 4l + l
                        let sgn = int(kqg[qb + ((sp / 4l) * mr + r) * 4l + sp % 4l])
                        let ip = blk * 4l + l
                        let ix = (int(kqg[qb + ((ip / 4l) * mr + r) * 4l + ip % 4l]) | ((qh << int(8l - 2l * l)) & 0x300)) * 2
                        store_grid_panel_pair(dst, ob, blk, l, r, mr, grid[ix], grid[ix + 1], sgn, smask)
                    }
                }
            }
        }
    }
}

//! iq2xs panel unpack: the u16 qs word's 9-bit index doubles into the u64 grid's word pair,
//! its high 7 bits pick the KSIGNS sign byte - packed grp planes -> the shared signed panel.
[unsafe_deref]
def unpack_iq2xs_panel_grp(kqg : uint8 const?; var dst : uint8?; mr, nsb : int64) {
    let grid = iq2xs_grid2()
    let ksgn = ksigns_iq2xs()
    let smask = sign_masks_iq()
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * 64l * mr
            let ob = sbi * 256l * mr
            for (r in range64(mr)) {
                for (blk in range64(8l)) {
                    for (l in range64(4l)) {
                        let lp = (blk * 4l + l) * 2l
                        let w16 = uint(kqg[qb + ((lp / 4l) * mr + r) * 4l + lp % 4l]) | (uint(kqg[qb + ((lp / 4l) * mr + r) * 4l + lp % 4l + 1l]) << 8u)
                        let sgn = int(ksgn[int(w16 >> 9u)])
                        let ix = int(w16 & 511u) * 2
                        store_grid_panel_pair(dst, ob, blk, l, r, mr, grid[ix], grid[ix + 1], sgn, smask)
                    }
                }
            }
        }
    }
}

//! iq2xxs panel unpack: block b's grid BYTES (column 2b) each double into the u64 grid's word
//! pair, its aux32 (column 2b+1) picks the KSIGNS sign bytes - packed grp planes -> the
//! shared signed panel (the per-32 scale rides the strip row).
[unsafe_deref]
def unpack_iq2xxs_panel_grp(kqg : uint8 const?; var dst : uint8?; mr, nsb : int64) {
    let grid = iq2xxs_grid2()
    let ksgn = ksigns_iq2xs()
    let smask = sign_masks_iq()
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * 64l * mr
            let ob = sbi * 256l * mr
            for (r in range64(mr)) {
                for (blk in range64(8l)) {
                    let ac = (2l * blk + 1l) * mr + r
                    let aux = uint(kqg[qb + ac * 4l]) | (uint(kqg[qb + ac * 4l + 1l]) << 8u) | (uint(kqg[qb + ac * 4l + 2l]) << 16u) | (uint(kqg[qb + ac * 4l + 3l]) << 24u)
                    let gc = (2l * blk) * mr + r
                    for (l in range64(4l)) {
                        let sgn = int(ksgn[int((aux >> uint(7l * l)) & 127u)])
                        let ix = int(kqg[qb + gc * 4l + l]) * 2
                        store_grid_panel_pair(dst, ob, blk, l, r, mr, grid[ix], grid[ix + 1], sgn, smask)
                    }
                }
            }
        }
    }
}

[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#kq-subblock-planes")]
def unpack_kq_panel_grp(fmt : int64; kqg : uint8 const?; var dst : uint8?; mr, nsb : int64) {
    if (fmt == 33l) {
        unpack_iq3s_panel_grp(kqg, dst, mr, nsb)
        return
    }
    if (fmt == 34l) {
        unpack_iq3xxs_panel_grp(kqg, dst, mr, nsb)
        return
    }
    if (fmt == 23l) {
        unpack_iq2s_panel_grp(kqg, dst, mr, nsb)
        return
    }
    if (fmt == 25l) {
        unpack_iq2xxs_panel_grp(kqg, dst, mr, nsb)
        return
    }
    if (fmt == 24l) {
        unpack_iq2xs_panel_grp(kqg, dst, mr, nsb)
        return
    }
    let LO4 = 0x0F0F0F0F0F0F0F0Ful
    let SEL = 0x0804020108040201ul   // LE lane t (0..3, twice) selects high-bit t
    let C7F = 0x7F7F7F7F7F7F7F7Ful
    let C80 = 0x8080808080808080ul
    let TOP2 = 0x0303030303030303ul
    unsafe {
        for (sbi in range64(nsb)) {
            let qb = sbi * (fmt == 5l ? 160l : 192l) * mr
            let ob = sbi * 256l * mr
            for (blk in range64(8l)) {
                let hbase = qb + 128l * mr + blk * 2l * mr * 4l   // k6 high plane (k5 ignores)
                for (j in range64(4l)) {
                    let sj = uint64(2l * j)
                    let gcol = ((blk * 4l + j) * mr) * 4l
                    var r4 = 0l
                    while (r4 < mr) {
                        let np = kqg + (qb + gcol + r4 * 4l)
                        let nw = reinterpret<uint64 const?>(np)
                        var lop = dst + (ob + gcol + r4 * 4l)
                        var hip = dst + (ob + 128l * mr + gcol + r4 * 4l)
                        var low = reinterpret<uint64?>(lop)
                        var hiw = reinterpret<uint64?>(hip)
                        if (fmt == 5l) {
                            let hp = kqg + (qb + 128l * mr + (blk * 4l + j) * mr + r4)
                            let hb = reinterpret<uint const?>(hp)[0]   // 4 rows' high-bit bytes
                            for (w in range64(2l)) {
                                let n = nw[w]
                                let b0 = uint64((hb >> uint(16l * w)) & 0xFFu) * 0x01010101ul
                                let b1 = uint64((hb >> uint(16l * w + 8l)) & 0xFFu) * 0x01010101ul
                                let hbw = b0 | (b1 << 32ul)
                                let dl = (((hbw & SEL) + C7F) & C80) >> 3ul
                                let dh = ((((hbw >> 4ul) & SEL) + C7F) & C80) >> 3ul
                                low[w] = (n & LO4) | dl
                                hiw[w] = ((n >> 4ul) & LO4) | dh
                            }
                        } else {
                            let h0w = reinterpret<uint64 const?>(kqg + (hbase + r4 * 4l))
                            let h1w = reinterpret<uint64 const?>(kqg + (hbase + (mr + r4) * 4l))
                            for (w in range64(2l)) {
                                let n = nw[w]
                                low[w] = (n & LO4) | (((h0w[w] >> sj) & TOP2) << 4ul)
                                hiw[w] = ((n >> 4ul) & LO4) | (((h1w[w] >> sj) & TOP2) << 4ul)
                            }
                        }
                        r4 += 4l
                    }
                }
            }
        }
    }
}

// ===== f32 tower and transducer planes =====

//! A conv1d weight `raw`, torch [nout][cin][k], into `dst` at `off` tap-major, [nout][k][cin] - the im2col column order;
//! a depthwise conv is `nout` 1 over `cin` = its channels, [k][d].
def repack_conv_out_tap_in(raw : array<auto(T)>; var dst : array<T>; off, nout, cin, k : int64) {
    for (o in range64(nout)) {
        for (c in range64(cin)) {
            for (tap in range64(k)) {
                dst[off + (o * k + tap) * cin + c] = raw[(o * cin + c) * k + tap]
            }
        }
    }
}

//! A conv1d weight `src`, [cout][cin][k], into `dst` as [cin][k][cout]: a tap's weights over every output channel back to back.
def repack_conv_in_tap_out(src : array<float>; var dst : array<float>; cout, cin, k : int64) {
    transpose_ct(src, cout, cin * k, dst)
}

//! `n` floats of `s` stored at `d` in the row's element form: saturated halves, or the floats
def private rows_store(var d : uint16?; s : float const?; n : int64) {
    cvt_f32_to_f16_sat(d, s, n)
}

def private rows_store(var d : float?; s : float const?; n : int64) {
    copy_floats(d, s, n)
}

//! `ih`/`hh` ([4 pd][pd], i f g o under `torch_gates`) at `wl` in element form as i f o g, ih, hh; biases summed at `bl` (`b2` null: one)
[unsafe_deref]
def repack_lstm_gates(var wl : auto(WT)?; var bl : float?; ih, hh, b, b2 : float const?; pd : int64; torch_gates : bool) {
    let gate_src = torch_gates ? int4(0, 1, 3, 2) : int4(0, 1, 2, 3)
    unsafe {
        for (k in range(4)) {
            let src = int64(gate_src[k]) * pd
            rows_store(wl + int64(k) * pd * pd, ih + src * pd, pd * pd)
            rows_store(wl + 4l * pd * pd + int64(k) * pd * pd, hh + src * pd, pd * pd)
            for (j in range64(pd)) {
                bl[int64(k) * pd + j] = b[src + j]
            }
            if (b2 != null) {
                for (j in range64(pd)) {
                    bl[int64(k) * pd + j] += b2[src + j]
                }
            }
        }
    }
}

//! `wp` [n_logits][jd] at `tp` in element form as [block][jd][blk], a block's columns back to back, zero past the last logit; `cp` scratch
[unsafe_deref]
def repack_joint_cols(var tp : auto(WT)?; var cp : float?; wp : float const?; jd, n_logits, blk : int64) {
    let nblk = (n_logits + blk - 1l) / blk
    unsafe {
        for (b in range64(nblk)) {
            let live = min(blk, n_logits - b * blk)
            for (j in range64(jd)) {
                for (i in range64(live)) {
                    cp[i] = wp[(b * blk + i) * jd + j]
                }
                for (i in range64(live, blk)) {
                    cp[i] = 0.0
                }
                rows_store(tp + (b * jd + j) * blk, cp, blk)
            }
        }
    }
}
