options gen2
options indenting = 4
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_gemm_panel_bf16 shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gemm_rows_sb
require dasllama/dasllama_gemm_tile_sb
require dasllama/dasllama_gemm_tile_grp
require dasllama/dasllama_kqformat
require daslib/f16_cvt  // nolint:STYLE030,LINT019 — used by a template body, which compiles only where a perm stamps it
require daslib/x64_avx
require math  // nolint:STYLE030,LINT019 — used by a template body, which compiles only where a perm stamps it

//! what each of a group's sixteen rows scales a sixteen of block `blk` by, as a float - or, where `minimum`, what
//! the row takes off every weight of that sixteen. `sb` is a superblock's scale rows.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private pnl_scale(sb : auto(ST) const?; blk, half : int; minimum : bool; fmt : auto(F)) : vfloat16 {
    unsafe {
        if (fmt == KqFmt.q40 || fmt == KqFmt.iq4nl) return tsb_halves(sb + int64(blk * 32), type<vfloat16>)
        if (fmt == KqFmt.nv4) {
            let pairs = tsb_row_words(sb + int64(blk * 32), type<vint16>)
            return sb_ue4m3_halves(half == 0 ? (pairs & vint16(255)) : (pairs >> 8), type<vfloat16>)
        }
        if (fmt == KqFmt.k6 || fmt == KqFmt.k3 || fmt == KqFmt.k2) {
            let d = tsb_halves(sb + int64(minimum ? 288 : 256), type<vfloat16>)
            return d * vfloat16(tsb_sub_scale(sb, blk, 0, 16, half, minimum, fmt, type<vint16>))
        }
        if (fmt == KqFmt.k4 || fmt == KqFmt.k5) {
            let d = tsb_halves(sb + int64(minimum ? 32 : 0), type<vfloat16>)
            return d * vfloat16(tsb_sub_scale(sb, blk, 0, 16, half, minimum, fmt, type<vint16>))
        }
        let own_sixteen = fmt == KqFmt.iq2s || fmt == KqFmt.iq2xs
        var sub = tsb_row_ints(sb + int64(64 + (own_sixteen ? 2 * blk + half : blk) * 16), type<vint16>)
        if (!own_sixteen && fmt != KqFmt.iq2xxs) {
            sub = (sub ^ vint16(128)) - vint16(128)
        }
        return tsb_halves(sb, type<vfloat16>) * vfloat16(sub)
    }
}

//! the codes of dword group `j` of block `blk`, its low sixteen or its high (`half`), a dword a row: a grid
//! format's magnitudes out of `bytes` under the block's `signs`, a table format's nibbles through its table, any
//! other format's codes off its packed plane at `wb`
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private pnl_codes(wb : auto(WT) const?; bytes : uint8 const?; signs : ubyte64; blk, j, half : int; fmt : auto(F)) : ubyte64 {
    unsafe {
        if (tsb_grid_fmt(fmt)) {
            return tsb_grid_signed(vload(bytes + int64(tsb_panel_group(blk, half * 4 + j, 16)), type<ubyte64>), signs, half * 4 + j, type<byte64>)
        }
        if (tsb_signed_fmt(fmt)) {
            let pair = vload(wb + int64((blk * 16 + j * 4) * 16), type<ubyte64>)
            return reinterpret<ubyte64>(tsb_table(half == 0 ? (pair & ubyte64(15)) : (pair >> 4), fmt, type<byte64>))
        }
        return tsb_codes(wb, blk, j, 0, 16, half, fmt, false, type<byte64>, type<ubyte64>, type<vint16>)
    }
}

//! a dword group's four weights of sixteen rows, as bf16, to the two pair-rows at `pairs` (a pair of adjacent weights
//! of every row, the rows in order). Eight rows' dwords narrow to the pair's sixteen bytes and widen a lane each:
//! picked a byte at a time, the compiler picks each plane a code was assembled from on its own.
[unsafe_deref, hint(alwaysinline, unsafe_range_check)]
def private pnl_store(var pairs : uint16?; codes : auto(VU); scale, minimum : vfloat16; offset : int; signed_codes, has_minimum : bool) {
    unsafe {
        let rows = reinterpret<vuint16>(codes)
        for [unroll_full] (side in range(2)) {
            var eight = rows.lo
            if (side == 1) {
                eight = rows.hi
            }
            var by, less : vfloat16
            for [unroll_full] (lane in range(16)) {
                by[lane] = scale[side * 8 + lane / 2]
                less[lane] = minimum[side * 8 + lane / 2]
            }
            for [unroll_full] (pair in range(2)) {
                let two = ushort8(pair == 0 ? eight : (eight >> 16))
                var code = vint16(reinterpret<ubyte16>(two))
                if (signed_codes) {
                    code = vint16(reinterpret<byte16>(two))
                }
                var weight = vfloat16(code - vint16(offset)) * by
                if (has_minimum) {
                    weight = weight - less
                }
                vstore(pairs + int64(pair * 32 + side * 16), to_bf16(weight))
            }
        }
    }
}

//! `ngr` row groups of sixteen, `nsb` superblocks each, dequantized to the bf16 panel the matrix-unit tile reads: a
//! group after a group, each K step of 32 as sixteen pair-rows. `kqg` is the groups' packed quant planes and `ksg`
//! their scale planes.
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = dst, noalias = kqg, noalias = ksg)]
def amx_kq_panel(kqg : auto(WT) const?; ksg : auto(ST) const?; nsb, ngr : int64; var dst : uint16?; fmt : auto(F)) : void {
    let offset = fmt == KqFmt.k6 ? 32 : (fmt == KqFmt.q40 ? 8 : (fmt == KqFmt.k3 ? 4 : 0))
    let has_minimum = fmt == KqFmt.k4 || fmt == KqFmt.k5 || fmt == KqFmt.k2
    let grid = tsb_grid_fmt(fmt)
    var tables : SbTables
    if (grid) {
        tables = sb_tables(fmt)
    }
    var grid_bytes : uint8[4096]
    unsafe {
        var bytes = addr(grid_bytes[0])
        for (sbi in range64(ngr * nsb)) {
            let wb = kqg + sbi * int64(16 * (grid ? tsb_grid_record(fmt) : tsb_quant_bytes(fmt, false)))
            let sb = ksg + sbi * int64(16 * tsb_scale_bytes(fmt))
            var out = dst + sbi * 4096l
            if (grid) {
                tsb_grid_magnitudes(bytes, wb, tables.grid, 16, fmt, false)
            }
            for [unroll_full] (blk in range(8)) {
                var signs : ubyte64
                if (grid) {
                    signs = tsb_grid_sign_bytes(wb, tables.signs, blk, 0, 16, fmt, type<ubyte64>, type<vuint16>)
                }
                for [unroll_full] (half in range(2)) {
                    let scale = pnl_scale(sb, blk, half, false, fmt)
                    var minimum = vfloat16(0.0)
                    if (has_minimum) {
                        minimum = pnl_scale(sb, blk, half, true, fmt)
                    }
                    for [unroll_full] (j in range(4)) {
                        pnl_store(out + int64(blk * 512 + (half * 4 + j) * 64), pnl_codes(wb, bytes, signs, blk, j, half, fmt), scale, minimum, offset, tsb_signed_fmt(fmt), has_minimum)
                    }
                }
            }
        }
    }
}

//! `ngr` row groups of sixteen of Q8's grouped plane, `nb` blocks of 32 each, to the bf16 panel: a signed byte a
//! weight under its row's scale of the block - a float, or a half - off `sg`
[unsafe_deref, hint(alwaysinline, unsafe_range_check, noalias = dst, noalias = wg, noalias = sg)]
def amx_q8_panel(wg : auto(WT) const?; sg : auto(ST) const?; nb, ngr : int64; var dst : uint16?) : void {
    unsafe {
        for (bi in range64(ngr * nb)) {
            let scale = grp_scales(sg, bi * 16l, KqFmt.q8, false, type<vfloat16>)
            let wb = wg + bi * 512l
            for [unroll_full] (group in range(8)) {
                pnl_store(dst + bi * 512l + int64(group * 64), vload(wb + int64(group * 64), type<ubyte64>), scale, vfloat16(0.0), 0, true, false)
            }
        }
    }
}

//! the panel companion a perm of a superblock family stamps; the family's annotation binds `fmt`. A vector perm's
//! tile form is 0, nothing calls its panel, and it stamps nothing.
def template sbg_panel_template(kqg : uint8 const ?; ksg : uint8 const ?; mr, nsb, n, ngr : int64; var dst : uint16 ?;
        fmt : KqFmt = KqFmt.k4; dot : string = "") : void {
    if (dot == "amx_bf16") {
        amx_kq_panel(kqg, ksg, nsb, ngr, dst, fmt)
    }
}

//! Q8's panel companion, over a scale plane of floats or of halves
def template q8q8_panel_template(wg : int8 const ?; sg : float const ?; mr, nb, n, ngr : int64; var dst : uint16 ?; dot : string = "") : void {
    if (dot == "amx_bf16") {
        amx_q8_panel(wg, sg, nb, ngr, dst)
    }
}
