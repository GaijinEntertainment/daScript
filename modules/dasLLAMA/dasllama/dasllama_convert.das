options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_convert shared public

require dasllama/dasllama_lint public
require math
require daslib/f16_cvt // f16<->f32 halfword codecs — the Q5_K encoder + every f16 scale read
require daslib/jobque_boost public   // quantize_kq_plane threads its superblock loop
require dasllama/dasllama_par        // maybe_parallel_for (+ its emitted dispatch counters)
require dasllama/dasllama_math       // get_dispatch_lanes — the requant wrappers shape their fan-out
require dasllama/dasllama_math_default   // dequant_kq_row_grp - the repacked plane's group gather behind kq_plane_row_f32
require dasllama/dasllama_kqformat public   // KqFmt + the plane stride truth (K4_QSB et al.) — re-exported down the gguf chain
require dasllama/dasllama_gemm_schema   // Q8_BLOCK_ELEMS / Q8_BLOCK_BYTES: the interleaved Q8_0 block walk
require dasllama/dasllama_mint_only public
require dasllama/dasllama_gpu_math   // ue4m3_half_f32 - one nv4 sub-block scale's scalar decode, shared with the grp row dequant
require dasllama/dasllama_tune       // [tuned]: the f16 row converts carry per-box loop hints
require daslib/array_boost  // nolint:STYLE030 — temp_array is a [template] the rule misses
require dasllama/dasllama_tune_scope  // nolint:STYLE030 — the dasllama [tune_scope] must be on the AST before this module's [tuned] kernels pick their perms

// Tensor format conversion, platform-neutral: the pure codec layer — LE byte readers, K-quant
// superblock dequants (+ pointer twins), superblock->plane transcodes, plane dequants, the
// fp32->Q5_K encoder, and the plane stride constants. GGUF-coupled drivers (metadata lookup,
// threading, dst guards) stay in dasllama_gguf, which requires this module PUBLIC so the
// byte-reader surface (rd_u16/rd_u32/rd_f32) keeps reaching the bin readers through it.

// ===== little-endian byte readers =====

def rd_u16(b : array<uint8> | #; o : int64) : uint => uint(b[o]) | (uint(b[o + 1l]) << 8u)

def rd_u32(b : array<uint8> | #; o : int64) : uint =>
    uint(b[o]) | (uint(b[o + 1l]) << 8u) | (uint(b[o + 2l]) << 16u) | (uint(b[o + 3l]) << 24u)

def rd_f32(b : array<uint8> | #; o : int64) : float => unsafe(reinterpret<float>(rd_u32(b, o)))

//! the little-endian u64 at byte `o` of `b`
def rd_u64(b : array<uint8> | #; o : int64) : uint64 => uint64(rd_u32(b, o)) | (uint64(rd_u32(b, o + 4l)) << 32ul)

//! `n` elements of a ggml bin tensor at byte `off` into `dst[dst_off..)` as f32: byte-wise, the bin stores its data
//! unaligned; a Q8_0 element is its block's scale times its quant
def ggml_bin_read_f32(b : array<uint8> | #; ttype : int; off, n : int64; var dst : array<float>; dst_off : int64) {
    if (ttype == GGML_TYPE_F32) {
        for (i in range64(n)) {
            dst[dst_off + i] = rd_f32(b, off + i * 4l)
        }
    } elif (ttype == GGML_TYPE_F16) {
        for (i in range64(n)) {
            dst[dst_off + i] = f16_to_f32(rd_u16(b, off + i * 2l))
        }
    } else {
        let nb = n / Q8_BLOCK_ELEMS
        return if (nb == 0l)
        if (off < 0l || off + nb * Q8_BLOCK_BYTES > long_length(b) || dst_off < 0l || dst_off + nb * Q8_BLOCK_ELEMS > long_length(dst)) {
            panic("ggml_bin_read_f32: {nb} Q8_0 blocks at byte {off} of {long_length(b)}, into {dst_off} of {long_length(dst)}")
        }
        dequant_q8_blocks(unsafe(addr<uint8 const?>(b[off])), nb, unsafe(addr(dst[dst_off])))
    }
}

//! `nb` interleaved Q8_0 blocks at `bp` (an f16 scale, then the int8 quants) into `dst[0 ..nb * Q8_BLOCK_ELEMS)`: an element is
//! its quant times its block's scale
def dequant_q8_blocks(bp : uint8 const?; nb : int64; var dst : float?) {
    unsafe {
        for (b in range64(nb)) {
            let bo = b * Q8_BLOCK_BYTES
            let sc = f16_to_f32(uint(bp[bo]) | (uint(bp[bo + 1l]) << 8u))
            let qp = reinterpret<int8 const?>(bp + bo + 2l)
            let base = b * Q8_BLOCK_ELEMS
            for (k in range64(Q8_BLOCK_ELEMS)) {
                dst[base + k] = float(qp[k]) * sc
            }
        }
    }
}

//! the dot of `nb` interleaved Q8_0 blocks at `bp` with the floats at `xp`: per block the quant-times-x sum, then times its
//! scale
def dot_q8_blocks(bp : uint8 const?; nb : int64; xp : float const?) : float {
    var acc = 0.0
    unsafe {
        for (b in range64(nb)) {
            let bo = b * Q8_BLOCK_BYTES
            let sc = f16_to_f32(uint(bp[bo]) | (uint(bp[bo + 1l]) << 8u))
            let qp = reinterpret<int8 const?>(bp + bo + 2l)
            let xo = b * Q8_BLOCK_ELEMS
            var sub = 0.0
            for (k in range64(Q8_BLOCK_ELEMS)) {
                sub += float(qp[k]) * xp[xo + k]
            }
            acc += sub * sc
        }
    }
    return acc
}


def rd_i32(b : array<uint8> | #; o : int64) : int => int(rd_u32(b, o))

// ===== K-quant superblock dequant (256-weight superblocks, on-disk Q4_K / Q6_K) =====

// int8 read (K-quant sub-scales are signed bytes)
def private rd_i8(b : array<uint8> | #; o : int64) : int {
    let u = int(b[o])
    return u < 128 ? u : u - 256
}

def private k4_sc_mn(b : array<uint8> | #; so, j : int64) : int2 => k4_sc_mn(unsafe(addr<uint8 const?>(b[so])), j)

//! Dequantize one Q4_K superblock (144B at `bo`) into dst[doff..doff+256). w = (d*sc)*q - (dmin*m),
//! q the RAW nibble (min term absorbs offset); 32 quant bytes carry weights 0..31 low nibble, 32..63

def dequant_q4k_superblock(bytes : array<uint8> | #; bo : int64; var dst : array<float>; doff : int64) {
    let d = f16_to_f32(rd_u16(bytes, bo))
    let dmin = f16_to_f32(rd_u16(bytes, bo + 2l))
    let so = bo + 4l    // 12 scale/min bytes
    var qo = bo + 16l   // 128 quant bytes
    var dsto = doff
    for (js in range64(4l)) {   // 4 chunks of 64 weights = sub-blocks 2js, 2js+1
        let s0 = k4_sc_mn(bytes, so, 2l * js)
        let s1 = k4_sc_mn(bytes, so, 2l * js + 1l)
        let d1 = d * float(s0.x)
        let m1 = dmin * float(s0.y)
        let d2 = d * float(s1.x)
        let m2 = dmin * float(s1.y)
        for (l in range64(32l)) {
            let b = int(bytes[qo + l])
            dst[dsto + l] = d1 * float(b & 15) - m1
            dst[dsto + 32l + l] = d2 * float(b >> 4) - m2
        }
        qo += 32l
        dsto += 64l
    }
}

//! Dequantize one Q5_K superblock (176B at `bo`) into dst[doff..doff+256). w = (d*sc)*q - (dmin*m),
//! q = nibble | (high bit << 4); the high bit for chunk js lives in bit 2js (low)/2js+1 (high) of
//! qh[l], qh base fixed per superblock. Bit-exact with the on-disk Q5_K dequant.
def dequant_q5k_superblock(bytes : array<uint8> | #; bo : int64; var dst : array<float>; doff : int64) {
    let d = f16_to_f32(rd_u16(bytes, bo))
    let dmin = f16_to_f32(rd_u16(bytes, bo + 2l))
    let so = bo + 4l     // 12 scale/min bytes
    let qho = bo + 16l   // 32 high-bit bytes (fixed base for the whole superblock)
    var qo = bo + 48l    // 128 nibble bytes
    var dsto = doff
    for (js in range64(4l)) {
        let s0 = k4_sc_mn(bytes, so, 2l * js)
        let s1 = k4_sc_mn(bytes, so, 2l * js + 1l)
        let d1 = d * float(s0.x)
        let m1 = dmin * float(s0.y)
        let d2 = d * float(s1.x)
        let m2 = dmin * float(s1.y)
        let u1 = 1 << (int(js) * 2)
        let u2 = 2 << (int(js) * 2)
        for (l in range64(32l)) {
            let b = int(bytes[qo + l])
            let h = int(bytes[qho + l])
            dst[dsto + l] = d1 * float((b & 15) + ((h & u1) != 0 ? 16 : 0)) - m1
            dst[dsto + 32l + l] = d2 * float((b >> 4) + ((h & u2) != 0 ? 16 : 0)) - m2
        }
        qo += 32l
        dsto += 64l
    }
}

//! Dequantize one Q6_K superblock (210 bytes at `bo`: 128 low-nibble bytes ql, 64 high-2-bit
//! bytes qh, 16 int8 sub-scales for 16 sub-blocks of 16, fp16 d) into dst[doff .. doff+256).
//! w = (d*sc)*q with q = (ql | qh<<4) - 32. Bit-exact with the on-disk Q6_K dequant.
def dequant_q6k_superblock(bytes : array<uint8> | #; bo : int64; var dst : array<float>; doff : int64) {
    let d = f16_to_f32(rd_u16(bytes, bo + 208l))
    var qlo = bo          // ql cursor (64 bytes per 128-weight half)
    var qho = bo + 128l   // qh cursor (32 bytes per half)
    var sco = bo + 192l   // sub-scale cursor (8 per half)
    var dsto = doff
    for (_half in range(2)) {
        for (l in range64(32l)) {
            let si = l / 16l
            let hl = int(bytes[qho + l])
            let q1 = ((int(bytes[qlo + l]) & 15) | (((hl >> 0) & 3) << 4)) - 32
            let q2 = ((int(bytes[qlo + 32l + l]) & 15) | (((hl >> 2) & 3) << 4)) - 32
            let q3 = ((int(bytes[qlo + l]) >> 4) | (((hl >> 4) & 3) << 4)) - 32
            let q4 = ((int(bytes[qlo + 32l + l]) >> 4) | (((hl >> 6) & 3) << 4)) - 32
            dst[dsto + l] = d * float(rd_i8(bytes, sco + si)) * float(q1)
            dst[dsto + 32l + l] = d * float(rd_i8(bytes, sco + si + 2l)) * float(q2)
            dst[dsto + 64l + l] = d * float(rd_i8(bytes, sco + si + 4l)) * float(q3)
            dst[dsto + 96l + l] = d * float(rd_i8(bytes, sco + si + 6l)) * float(q4)
        }
        qlo += 64l
        qho += 32l
        sco += 8l
        dsto += 128l
    }
}

// Pointer twins of the three superblock dequants — same math op-for-op, no bounds checks; the
// threaded gguf_read_tensor_f32 arms drive these from worker lanes (raw pointers only).

def private rd_i8_p(p : uint8 const?; o : int64) : int {
    unsafe {
        let v = int(p[o])
        return v < 128 ? v : v - 256
    }
}

def dequant_q4k_superblock_p(sp : uint8 const?; bo : int64; var dp : float?; doff : int64) {
    unsafe {
        let d = f16_to_f32(u16_le(sp, bo))
        let dmin = f16_to_f32(u16_le(sp, bo + 2l))
        let so = bo + 4l
        var qo = bo + 16l
        var dsto = doff
        for (js in range64(4l)) {
            let s0 = k4_sc_mn(sp + so, 2l * js)
            let s1 = k4_sc_mn(sp + so, 2l * js + 1l)
            let d1 = d * float(s0.x)
            let m1 = dmin * float(s0.y)
            let d2 = d * float(s1.x)
            let m2 = dmin * float(s1.y)
            for (l in range64(32l)) {
                let b = int(sp[qo + l])
                dp[dsto + l] = d1 * float(b & 15) - m1
                dp[dsto + 32l + l] = d2 * float(b >> 4) - m2
            }
            qo += 32l
            dsto += 64l
        }
    }
}

def dequant_q5k_superblock_p(sp : uint8 const?; bo : int64; var dp : float?; doff : int64) {
    unsafe {
        let d = f16_to_f32(u16_le(sp, bo))
        let dmin = f16_to_f32(u16_le(sp, bo + 2l))
        let so = bo + 4l
        let qho = bo + 16l
        var qo = bo + 48l
        var dsto = doff
        for (js in range64(4l)) {
            let s0 = k4_sc_mn(sp + so, 2l * js)
            let s1 = k4_sc_mn(sp + so, 2l * js + 1l)
            let d1 = d * float(s0.x)
            let m1 = dmin * float(s0.y)
            let d2 = d * float(s1.x)
            let m2 = dmin * float(s1.y)
            let u1 = 1 << (int(js) * 2)
            let u2 = 2 << (int(js) * 2)
            for (l in range64(32l)) {
                let b = int(sp[qo + l])
                let h = int(sp[qho + l])
                dp[dsto + l] = d1 * float((b & 15) + ((h & u1) != 0 ? 16 : 0)) - m1
                dp[dsto + 32l + l] = d2 * float((b >> 4) + ((h & u2) != 0 ? 16 : 0)) - m2
            }
            qo += 32l
            dsto += 64l
        }
    }
}

def dequant_q6k_superblock_p(sp : uint8 const?; bo : int64; var dp : float?; doff : int64) {
    unsafe {
        let d = f16_to_f32(u16_le(sp, bo + 208l))
        var qlo = bo
        var qho = bo + 128l
        var sco = bo + 192l
        var dsto = doff
        for (_half in range(2)) {
            for (l in range64(32l)) {
                let si = l / 16l
                let hl = int(sp[qho + l])
                let q1 = ((int(sp[qlo + l]) & 15) | (((hl >> 0) & 3) << 4)) - 32
                let q2 = ((int(sp[qlo + 32l + l]) & 15) | (((hl >> 2) & 3) << 4)) - 32
                let q3 = ((int(sp[qlo + l]) >> 4) | (((hl >> 4) & 3) << 4)) - 32
                let q4 = ((int(sp[qlo + 32l + l]) >> 4) | (((hl >> 6) & 3) << 4)) - 32
                dp[dsto + l] = d * float(rd_i8_p(sp, sco + si)) * float(q1)
                dp[dsto + 32l + l] = d * float(rd_i8_p(sp, sco + si + 2l)) * float(q2)
                dp[dsto + 64l + l] = d * float(rd_i8_p(sp, sco + si + 4l)) * float(q3)
                dp[dsto + 96l + l] = d * float(rd_i8_p(sp, sco + si + 6l)) * float(q4)
            }
            qlo += 64l
            qho += 32l
            sco += 8l
            dsto += 128l
        }
    }
}

//! a span under 64 bytes copies inline as uint64 moves; 64 and up go through memcpy - measured:
//! an inlined 192-byte copy runs 30% slower than the libc call, a 32-byte memcpy call 30% slower
//! than the inline moves (uint8 source and destination regions never overlap)
def private bcopy(var d : uint8?; s : uint8 const?; n : int64) {
    unsafe {
        var d8 = reinterpret<uint64?>(d)
        let s8 = reinterpret<uint64 const?>(s)
        for (i in range64(n / 8l)) {
            d8[i] = s8[i]
        }
        for (i in range64((n / 8l) * 8l, n)) {
            d[i] = s[i]
        }
    }
}

def private zero_bytes(var d : uint8?; n : int64) {
    for (i in range64(n)) {
        unsafe(d[i]) = 0u8
    }
}

def private d_header(var ks : uint8?; src : uint8 const?) {
    unsafe {
        ks[0] = src[0]
        ks[1] = src[1]
        ks[2] = 0u8
        ks[3] = 0u8
    }
}

//! d EIGHTH-ed: three exact exponent decrements, so ggml's (0.5+ls)*0.25 becomes (2ls+1) x d/8; then two zero bytes.
def private d8_header(var ks : uint8?; src : uint8 const?) {
    unsafe {
        let d8 = f16_half_bits(f16_half_bits(f16_half_bits(uint(src[0]) | (uint(src[1]) << 8u))))
        ks[0] = uint8(d8 & 0xFFu)
        ks[1] = uint8(d8 >> 8u)
        ks[2] = 0u8
        ks[3] = 0u8
    }
}

// n packed 4-bit strips (low nibble = even strip) decoded to (1 + 2s)
def private nib_strips(var dst : uint8?; src : uint8 const?; n : int64) {
    unsafe {
        for (g in range64(n)) {
            let nib = g % 2l == 0l ? int(src[g / 2l]) & 15 : int(src[g / 2l]) >> 4
            dst[g] = uint8(1 + 2 * nib)
        }
    }
}

//! One disk block (a scale group) of `fmt` into its planes, bounds-checked; `bo`, `kqo`, `kso` are byte offsets into `bytes`, `kq`, `ks`
def kq_transcode_superblock(fmt : KqFmt; bytes : array<uint8> | #; bo : int64; var kq : array<uint8>; kqo : int64; var ks : array<uint8>; kso : int64) {
    let d = kq_desc(fmt)
    let qgb = d.qsb * d.sgroup
    if (bo < 0l || bo + d.disk_bytes > long_length(bytes) || kqo < 0l || kqo + qgb > long_length(kq) || kso < 0l || kso + d.ssb > long_length(ks)) {
        panic("kq_transcode_superblock: {fmt} block at {bo} (+{d.disk_bytes} of {long_length(bytes)}) -> kq {kqo} (+{qgb} of {long_length(kq)}), ks {kso} (+{d.ssb} of {long_length(ks)}) is out of range")
    }
    unsafe {
        kq_transcode_units(fmt, addr<uint8 const?>(bytes[bo]), addr(kq[kqo]), addr(ks[kso]), 0l, 1l, 0l, 0l, 0l)
    }
}

//! Disk blocks [b0, b1) of a tensor's block stream through the format's codec: `qsb` quant and `ssb` scale bytes a block
[arch(at = "../ARCHITECTURE_CPU_KERNELS.md#jit-partition-inlining")]
def kq_transcode_units(fmt : KqFmt; srcp : uint8 const?; var kqp : uint8?; var ksp : uint8?; b0, b1, disk, qsb, ssb : int64) {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    kq_fmt_stamp(fmt) <| $(F) {
        unsafe {
            for (blk in range64(b0, b1)) {
                kq_transcode_p(srcp + blk * disk, kqp + blk * qsb, ksp + blk * ssb, F)
            }
        }
    }
}

def kq_transcode_p(_src : uint8 const?; var _kq : uint8?; var _ks : uint8?; _f : KqTag_q8) {
    panic("q8 has no plane transcode - the q8 tensors ride gguf_transcode_q8_0")
}

def kq_transcode_p(_src : uint8 const?; var _kq : uint8?; var _ks : uint8?; _f : KqTag_mx4) {
    panic("mx4 has no plane transcode - the expert stacks ride gguf_transcode_mx4")
}

//! Transcode one Q4_K superblock (144 bytes at `src`) into the k4 planes: nibbles verbatim to
//! kq[0..128), the disk scale block verbatim to ks[0..16) (f16 d, f16 dmin, 12 bytes of 6-bit
//! sub-scales/mins) + 4 zero pad bytes (stride 20 — see the plane-layout comment above).
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_k4) {
    unsafe {
        bcopy(ks, src, 16l)
        zero_bytes(ks + 16l, 4l)
        memcpy(kq, src + 16l, 128l)
    }
}

//! Transcode one Q5_K superblock (176 bytes at `src`) into the k5 planes: [nibbles][high-bits]
//! to kq[0..160), the disk scale block verbatim to ks[0..16) (f16 d, f16 dmin, 12 bytes of
//! 6-bit sub-scales/mins) + 4 zero pad bytes (the k4 form — stride 20).
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_k5) {
    unsafe {
        bcopy(ks, src, 16l)
        zero_bytes(ks + 16l, 4l)
        memcpy(kq, src + 48l, 128l)
        bcopy(kq + 128l, src + 16l, 32l)
    }
}

//! Transcode one Q6_K superblock (210 bytes at `src`) into the k6 planes: [ql][qh] to
//! kq[0..192), the native int8 sub-scales + f16 d to ks[0..18) — all verbatim (exact).
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_k6) {
    unsafe {
        memcpy(kq, src, 192l)
        bcopy(ks, src + 192l, 18l)
    }
}

//! Reference dequant of one k4-plane superblock (the exact math the k4 kernels must reproduce):
//! w = (d*sc)*q - (dmin*m) with the plane's verbatim disk scale block — bit-identical to the
//! disk dequant (kq v2: the plane IS the disk block, split).
def dequant_k4_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    let d = f16_to_f32(rd_u16(ks, kso))
    let dmin = f16_to_f32(rd_u16(ks, kso + 2l))
    var dsto = doff
    for (js in range64(4l)) {
        let s0 = k4_sc_mn(ks, kso + 4l, 2l * js)
        let s1 = k4_sc_mn(ks, kso + 4l, 2l * js + 1l)
        let d1 = d * float(s0.x)
        let m1 = dmin * float(s0.y)
        let d2 = d * float(s1.x)
        let m2 = dmin * float(s1.y)
        for (l in range64(32l)) {
            let b = int(kq[kqo + 32l * js + l])
            dst[dsto + l] = d1 * float(b & 15) - m1
            dst[dsto + 32l + l] = d2 * float(b >> 4) - m2
        }
        dsto += 64l
    }
}

//! Reference dequant of one k5-plane superblock: w = (d*sc)*q - (dmin*m), q = nibble | (high
//! bit << 4), with the plane's verbatim disk scale block — bit-identical to the disk dequant.
def dequant_k5_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    let d = f16_to_f32(rd_u16(ks, kso))
    let dmin = f16_to_f32(rd_u16(ks, kso + 2l))
    var dsto = doff
    for (js in range64(4l)) {
        let s0 = k4_sc_mn(ks, kso + 4l, 2l * js)
        let s1 = k4_sc_mn(ks, kso + 4l, 2l * js + 1l)
        let d1 = d * float(s0.x)
        let m1 = dmin * float(s0.y)
        let d2 = d * float(s1.x)
        let m2 = dmin * float(s1.y)
        let u1 = 1 << (int(js) * 2)
        let u2 = 2 << (int(js) * 2)
        for (l in range64(32l)) {
            let b = int(kq[kqo + 32l * js + l])
            let h = int(kq[kqo + 128l + l])
            dst[dsto + l] = d1 * float((b & 15) + ((h & u1) != 0 ? 16 : 0)) - m1
            dst[dsto + 32l + l] = d2 * float((b >> 4) + ((h & u2) != 0 ? 16 : 0)) - m2
        }
        dsto += 64l
    }
}

// Round-half-to-even via the fp32 add-magic trick - bit-exact with the reference rounding, so
// encoder output stays byte-comparable against it. Caller guarantees |fval| <= 4194303.

def private nearest_int(fval : float) : int {
    let v = fval + 12582912.0
    let i = int(unsafe(reinterpret<uint>(v)))
    return (i & int(0x007fffff)) - int(0x00400000)
}

// Weighted joint scale/min fit for one 32-weight sub-block of an `nmax`-level format (Q5_K: 31, base 30.5, 16 steps; Q4_K: 15,
// base 14, 21 steps): sweeps `nsteps` iscale values from `base` / range in steps of 0.1 / range around the naive max/min fit and
// keeps the weighted-least-squares (scale, min) with the lowest weighted square error. Returns (scale, -min).
def private kq_fit_sub(x : float const?; wt : float const?; var lout : int?; fit : KqFit) : float2 {
    let nmax = fit.nmax
    let base = fit.base
    let nsteps = fit.steps
    unsafe {
        var vmin = x[0]
        var vmax = x[0]
        var sum_w = wt[0]
        var sum_x = wt[0] * x[0]
        for (i in range64(1l, 32l)) {
            vmin = min(vmin, x[i])
            vmax = max(vmax, x[i])
            sum_w += wt[i]
            sum_x += wt[i] * x[i]
        }
        if (vmin > 0.0) {
            vmin = 0.0
        }
        if (vmax == vmin) {
            for (i in range64(32l)) {
                lout[i] = 0
            }
            return float2(0.0, -vmin)
        }
        let iscale0 = float(nmax) / (vmax - vmin)
        var scale = 1.0 / iscale0
        var best_mad = 0.0
        for (i in range64(32l)) {
            let l = clamp(nearest_int(iscale0 * (x[i] - vmin)), 0, nmax)
            lout[i] = l
            let diff = scale * float(l) + vmin - x[i]
            best_mad += wt[i] * diff * diff
        }
        var laux : int[32]
        for (istep in range64(nsteps)) {
            let isc = (base + 0.1 * float(istep)) / (vmax - vmin)
            var sum_l = 0.0
            var sum_l2 = 0.0
            var sum_xl = 0.0
            for (i in range64(32l)) {
                let l = clamp(nearest_int(isc * (x[i] - vmin)), 0, nmax)
                laux[i] = l
                let fl = float(l)
                sum_l += wt[i] * fl
                sum_l2 += wt[i] * fl * fl
                sum_xl += wt[i] * fl * x[i]
            }
            let dd = sum_w * sum_l2 - sum_l * sum_l
            if (dd <= 0.0) {
                continue
            }
            var this_scale = (sum_w * sum_xl - sum_x * sum_l) / dd
            var this_min = (sum_l2 * sum_x - sum_l * sum_xl) / dd
            if (this_min > 0.0) {   // min is clamped non-positive; refit scale alone
                this_min = 0.0
                this_scale = sum_xl / sum_l2
            }
            var mad = 0.0
            for (i in range64(32l)) {
                let diff = this_scale * float(laux[i]) + this_min - x[i]
                mad += wt[i] * diff * diff
            }
            if (mad < best_mad) {
                for (i in range64(32l)) {
                    lout[i] = laux[i]
                }
                best_mad = mad
                scale = this_scale
                vmin = this_min
            }
        }
        return float2(scale, -vmin)
    }
}

// Encode one 256-weight superblock into the k4 (`nmax` 15) or k5 (`nmax` 31) planes - the exact inverse of
// dequant_k4_plane_superblock / dequant_k5_plane_superblock; the k5 form is bit-exact with the Q5_K reference encoder.
def private quantize_k45_superblock_p(x : float const?; var kq : uint8?; kqo : int64; var ks : uint8?; kso : int64; fit : KqFit; high_bits : bool) {
    let nmax = fit.nmax
    unsafe {
        var lq : int[256]
        var lsub : int[32]
        var wt : float[32]
        var scales, mins : float[8]
        var max_scale = 0.0
        var max_min = 0.0
        for (j in range64(8l)) {
            var sum_x2 = 0.0
            for (l in range64(32l)) {
                sum_x2 += x[j * 32l + l] * x[j * 32l + l]
            }
            let av_x = sqrt(sum_x2 / 32.0)
            for (l in range64(32l)) {
                wt[l] = av_x + abs(x[j * 32l + l])
            }
            let sm = kq_fit_sub(x + j * 32l, addr(wt[0]), addr(lsub[0]), fit)
            scales[j] = sm.x
            mins[j] = sm.y
            max_scale = max(max_scale, sm.x)
            max_min = max(max_min, sm.y)
            for (l in range64(32l)) {
                lq[j * 32l + l] = lsub[l]
            }
        }
        let inv_scale = max_scale > 0.0 ? 63.0 / max_scale : 0.0
        let inv_min = max_min > 0.0 ? 63.0 / max_min : 0.0
        for (b in range64(16l)) {   // the |= packing below needs a zeroed strip; also clears the 4B pad
            ks[kso + 4l + b] = 0u8
        }
        for (j in range64(8l)) {
            let ls = min(63, nearest_int(inv_scale * scales[j]))
            let lm = min(63, nearest_int(inv_min * mins[j]))
            if (j < 4l) {
                ks[kso + 4l + j] = uint8(ls)
                ks[kso + 8l + j] = uint8(lm)
            } else {
                ks[kso + 8l + j] = uint8((ls & 15) | ((lm & 15) << 4))
                ks[kso + j] = uint8(int(ks[kso + j]) | ((ls >> 4) << 6))
                ks[kso + 4l + j] = uint8(int(ks[kso + 4l + j]) | ((lm >> 4) << 6))
            }
        }
        let d = f32_to_f16(max_scale / 63.0)
        let dmin = f32_to_f16(max_min / 63.0)
        ks[kso] = uint8(d & 0xFFu)
        ks[kso + 1l] = uint8((d >> 8u) & 0xFFu)
        ks[kso + 2l] = uint8(dmin & 0xFFu)
        ks[kso + 3l] = uint8((dmin >> 8u) & 0xFFu)
        // second pass: re-derive quants against the ROUNDED 6-bit sc/mn, not the fitted floats
        let df = f16_to_f32(d)
        let dmf = f16_to_f32(dmin)
        for (j in range64(8l)) {
            let sm = k4_sc_mn(ks + kso + 4l, j)
            let dj = df * float(sm.x)
            if (dj == 0.0) {
                continue
            }
            let mj = dmf * float(sm.y)
            for (l in range64(32l)) {
                lq[j * 32l + l] = clamp(nearest_int((x[j * 32l + l] + mj) / dj), 0, nmax)
            }
        }
        kq45_pack(addr(lq[0]), kq, kqo, high_bits)
    }
}

// the 256 quants of a k4 / k5 superblock into its quant plane: sub-blocks 2js and 2js + 1 share 32 nibble bytes, and k5's
// fifth bits ride the 32 qh bytes after them, bit 2js / 2js + 1
def private kq45_pack(lq : int const?; var kq : uint8?; kqo : int64; high_bits : bool) {
    unsafe {
        for (l in range64(high_bits ? 32l : 0l)) {
            kq[kqo + 128l + l] = 0u8
        }
        for (js in range64(4l)) {
            for (l in range64(32l)) {
                var l1 = lq[js * 64l + l]
                var l2 = lq[js * 64l + l + 32l]
                var h = 0
                if (l1 > 15) {
                    l1 -= 16
                    h |= 1 << int(2l * js)
                }
                if (l2 > 15) {
                    l2 -= 16
                    h |= 2 << int(2l * js)
                }
                if (high_bits) {
                    kq[kqo + 128l + l] = uint8(int(kq[kqo + 128l + l]) | h)
                }
                kq[kqo + js * 32l + l] = uint8(l1 | (l2 << 4))
            }
        }
    }
}

// Scale-only fit for one 16-weight sub-block of Q6_K (levels -32..31, weights x^2): the naive fit at the largest
// magnitude, then 18 iscale values around it, keeping the least-squares scale with the largest explained energy.
def private k6_fit_sub(x : float const?; var lout : int?) : float {
    unsafe {
        var vmax = 0.0
        var amax = 0.0
        for (i in range64(16l)) {
            if (abs(x[i]) > amax) {
                amax = abs(x[i])
                vmax = x[i]
            }
        }
        for (i in range64(16l)) {
            lout[i] = 32
        }
        return 0.0 if (amax < 1e-8)
        var scale = 0.0
        var best = 0.0
        for (trial in range(19)) {   // the naive fit first (step 0), then the steps around it
            let istep = trial == 0 ? 0 : (trial <= 9 ? trial - 10 : trial - 9)
            let isc = -(32.0 + 0.1 * float(istep)) / vmax
            var sumlx = 0.0
            var suml2 = 0.0
            for (i in range64(16l)) {
                let fl = float(clamp(nearest_int(isc * x[i]), -32, 31))
                let w = x[i] * x[i]
                sumlx += w * x[i] * fl
                suml2 += w * fl * fl
            }
            if (suml2 > 0.0 && (trial == 0 || sumlx * sumlx > best * suml2)) {
                for (i in range64(16l)) {
                    lout[i] = 32 + clamp(nearest_int(isc * x[i]), -32, 31)
                }
                scale = sumlx / suml2
                best = scale * sumlx
            }
        }
        return scale
    }
}

// Encode one 256-weight superblock into the k6 planes - the exact inverse of dequant_k6_plane_superblock: sixteen
// signed 8-bit sub-block scales under one f16 step, the 6-bit quants re-derived against the rounded scales.
def private quantize_k6_superblock_p(x : float const?; var kq : uint8?; kqo : int64; var ks : uint8?; kso : int64) {
    unsafe {
        var lq : int[256]
        var scales : float[16]
        var max_scale = 0.0
        var max_abs = 0.0
        for (ib in range64(16l)) {
            scales[ib] = k6_fit_sub(x + ib * 16l, addr(lq[ib * 16l]))
            if (abs(scales[ib]) > max_abs) {
                max_abs = abs(scales[ib])
                max_scale = scales[ib]
            }
        }
        for (b in range64(K6_QSB)) {
            kq[kqo + b] = 0u8
        }
        for (b in range64(K6_SSB)) {
            ks[kso + b] = 0u8
        }
        return if (max_abs < 1e-15)
        let iscale = -128.0 / max_scale
        let d = f32_to_f16(1.0 / iscale)
        ks[kso + 16l] = uint8(d & 0xFFu)
        ks[kso + 17l] = uint8((d >> 8u) & 0xFFu)
        let df = f16_to_f32(d)
        for (ib in range64(16l)) {
            let sc = min(127, nearest_int(iscale * scales[ib]))
            ks[kso + ib] = uint8(sc & 0xFF)
            let dj = df * float(sc)
            if (dj == 0.0) {
                continue
            }
            for (l in range64(16l)) {
                lq[ib * 16l + l] = 32 + clamp(nearest_int(x[ib * 16l + l] / dj), -32, 31)
            }
        }
        for (half in range64(2l)) {
            let base = half * 128l
            let qlo = kqo + half * 64l
            let qho = kqo + 128l + half * 32l
            for (l in range64(32l)) {
                let q1 = lq[base + l]
                let q2 = lq[base + 32l + l]
                let q3 = lq[base + 64l + l]
                let q4 = lq[base + 96l + l]
                kq[qlo + l] = uint8((q1 & 15) | ((q3 & 15) << 4))
                kq[qlo + 32l + l] = uint8((q2 & 15) | ((q4 & 15) << 4))
                kq[qho + l] = uint8((q1 >> 4) | ((q2 >> 4) << 2) | ((q3 >> 4) << 4) | ((q4 >> 4) << 6))
            }
        }
    }
}

//! one sub-block fit's sweep: `steps` iscale values from `base` / range, 0.1 / range apart, over the levels 0..nmax
struct private KqFit {
    nmax : int
    base : float
    steps : int64
}

//! the members with no encoder: one list for the predicate and the refusal
typedef KqTagNoEncoder = KqTag_q8 | KqTag_q40 | KqTag_q51 | KqTag_iq4xs | KqTag_k3 | KqTag_iq3s | KqTag_iq3xxs | KqTag_iq4nl | KqTag_k2 | KqTag_iq2s | KqTag_iq2xs | KqTag_iq2xxs | KqTag_mx4 | KqTag_iq4nl32 | KqTag_iq3s4 | KqTag_q4032 | KqTag_q5032 | KqTag_nv4 | KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b | KqTag_q20 | KqTag_q10 | KqTag_iq1s | KqTag_iq1m | KqTag_tq2 | KqTag_tq1

// the encoder of a member, behind its tag: Q4_K and Q5_K share the scale-and-min superblock, Q6_K is scale-only; a member with
// no overload here has no encoder, and `kq_has_encoder` says so before a plane is touched
def private kq_has_encoder(_f : KqTag_k4 | KqTag_k5 | KqTag_k6) : bool => true
def private kq_has_encoder(_f : KqTagNoEncoder) : bool => false

def private quantize_kq_superblock_p(x : float const?; var kq : uint8?; kqo : int64; var ks : uint8?; kso : int64; _f : KqTag_k4) {
    quantize_k45_superblock_p(x, kq, kqo, ks, kso, KqFit(nmax = K4_LEVEL_MAX, base = 14.0, steps = 21l), false)
}

def private quantize_kq_superblock_p(x : float const?; var kq : uint8?; kqo : int64; var ks : uint8?; kso : int64; _f : KqTag_k5) {
    quantize_k45_superblock_p(x, kq, kqo, ks, kso, KqFit(nmax = K5_LEVEL_MAX, base = 30.5, steps = 16l), true)
}

def private quantize_kq_superblock_p(x : float const?; var kq : uint8?; kqo : int64; var ks : uint8?; kso : int64; _f : KqTag_k6) {
    quantize_k6_superblock_p(x, kq, kqo, ks, kso)
}

[unused_argument(x, kq, kqo, ks, kso)]
def private quantize_kq_superblock_p(x : float const?; var kq : uint8?; kqo : int64; var ks : uint8?; kso : int64; _f : KqTagNoEncoder) {
    panic("quantize_kq_plane: no encoder for this format")
}

//! One superblock of the k4 planes back as its Q4_K disk block (144 bytes at `dst`): `kq_transcode_p`'s inverse, byte for byte.
def kq_disk_block_p(var dst : uint8?; kq, ks : uint8 const?; _f : KqTag_k4) {
    unsafe {
        memcpy(dst, ks, 16l)
        memcpy(dst + 16l, kq, 128l)
    }
}

//! ... of the k5 planes as its Q5_K block (176 bytes): the scale block, the high bits, the nibbles.
def kq_disk_block_p(var dst : uint8?; kq, ks : uint8 const?; _f : KqTag_k5) {
    unsafe {
        memcpy(dst, ks, 16l)
        memcpy(dst + 16l, kq + 128l, 32l)
        memcpy(dst + 48l, kq, 128l)
    }
}

//! ... of the k6 planes as its Q6_K block (210 bytes): the quants, then the sub-scales and d.
def kq_disk_block_p(var dst : uint8?; kq, ks : uint8 const?; _f : KqTag_k6) {
    unsafe {
        memcpy(dst, kq, 192l)
        memcpy(dst + 192l, ks, 18l)
    }
}

[unused_argument(dst, kq, ks)]
def kq_disk_block_p(var dst : uint8?; kq, ks : uint8 const?; _f : KqTagNoEncoder) {
    panic("kq_disk_block_p: the engine writes the formats it encodes - Q4_K, Q5_K and Q6_K")
}

//! The planes of `n` weights in `fmt` - Q4_K, Q5_K or Q6_K, in disk order (no backend's repack) - appended to `out` as the
//! format's GGUF blocks: the K-quant transcode's inverse, byte for byte.
def kq_planes_to_disk(fmt : KqFmt; kq, ks : array<uint8>; n : int64; @exact_size var out : array<uint8>) {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    let nsb = n / KQ_SB_ELEMS
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    if (n % KQ_SB_ELEMS != 0l || long_length(kq) < nsb * qsb || long_length(ks) < nsb * ssb) {
        panic("kq_planes_to_disk: {n} weights of {fmt} are not whole superblocks of planes {long_length(kq)} + {long_length(ks)} bytes long")
    }
    let dsb = kq_desc(fmt).disk_bytes
    let at = long_length(out)
    out |> reserve(at + nsb * dsb)
    out |> resize_no_init(at + nsb * dsb)
    kq_fmt_stamp(fmt) $(F) {
        for (b in range64(nsb)) {
            unsafe {
                kq_disk_block_p(addr(out[at + b * dsb]), addr<uint8 const?>(kq[b * qsb]), addr<uint8 const?>(ks[b * ssb]), F)
            }
        }
    }
}

def private kq_encodes(fmt : KqFmt) : bool {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    var has = false
    kq_fmt_stamp(fmt) $(F) {
        has = kq_has_encoder(F)
    }
    return has
}

// superblocks [b0, b1) of `srcp` through the format's encoder, stamped here so the per-superblock call inlines
def private kq_encode_units(fmt : KqFmt; srcp : float const?; var kqp : uint8?; var ksp : uint8?; b0, b1, qsb, ssb : int64) {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    kq_fmt_stamp(fmt) $(F) {
        for (blk in range64(b0, b1)) {
            quantize_kq_superblock_p(unsafe(srcp + blk * KQ_SB_ELEMS), kqp, blk * qsb, ksp, blk * ssb, F)
        }
    }
}

//! Encode n fp32 weights (whole superblocks) into the planes of `fmt` - a member with an encoder: Q4_K, Q5_K or Q6_K - at
//! plane-local element offset `eloff`: the encode counterpart of the K-quant transcode, for weights a file does not already store in that format.
def quantize_kq_plane(fmt : KqFmt; src : array<float> | #; n : int64; var kq : array<uint8>; var ks : array<uint8>; eloff : int64) {
    if (!kq_encodes(fmt)) {
        panic("quantize_kq_plane: no encoder for {fmt} - Q4_K, Q5_K and Q6_K are the formats the engine mints")
    }
    if (n % KQ_SB_ELEMS != 0l) {
        panic("quantize_kq_plane: n={n} is not a multiple of {KQ_SB_ELEMS}")
    }
    // O(1) source guard — the loop below reads n weights through a raw pointer, bypassing bounds checks
    if (n > long_length(src)) {
        panic("quantize_kq_plane: n={n} exceeds src length {long_length(src)}")
    }
    let nb = n / KQ_SB_ELEMS
    if (nb <= 0l) {
        return
    }
    let qsb = kq_qsb(fmt)
    let ssb = kq_ssb(fmt)
    let sb0 = eloff / KQ_SB_ELEMS
    guard_dst("<kq encode>", "{fmt} quant plane", sb0 * qsb, nb * qsb, long_length(kq))
    guard_dst("<kq encode>", "{fmt} scale plane", sb0 * ssb, nb * ssb, long_length(ks))
    unsafe {
        let srcp = addr<float const?>(src[0])
        var kqp = addr(kq[sb0 * qsb])
        var ksp = addr(ks[sb0 * ssb])
        // the fit sweep is ~100x a byte copy per superblock, so thread far earlier than transcode_jobs
        let njobs = is_job_que_available() ? int(clamp(nb / 64l, 1l, 64l)) : 1
        maybe_parallel_for(0, int(nb), njobs) $(rb, re) {
            kq_encode_units(fmt, srcp, kqp, ksp, int64(rb), int64(re), qsb, ssb)
        }
    }
}

//! Reference dequant of one k6-plane superblock: w = (d*sc16)*(q - 32) — bit-identical to the
//! disk dequant (the k6 planes are verbatim).

def dequant_k6_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_k6_plane_superblock_at(kq, kqo, ks, kso, kso + 16l, dst, doff)
}

//! One superblock of a kq plane pair dequantized into `dst[doff..]`, reading the scale plane in
//! whichever form the carrier holds: the CPU row form, or on a Metal-blob model the split GPU
//! form (the kept planes - `metal_kq_scale_moves` - as the CPU reads them). `sb` = superblock index.
[arch(at = "../ARCHITECTURE_GPU_QUANT_PLANES.md#metal-kq-split-scale-plane")]
def dequant_kq_plane_sb(fmt : KqFmt; kq : array<uint8> | #; ks : array<uint8> | #; sb : int64; metal_blob : bool; var dst : array<float> | #; doff : int64) { // nolint:STYLE037 — one arm per format, two carrier forms
    if (fmt == KqFmt.k4) {
        dequant_k4_plane_superblock(kq, sb * K4_QSB, ks, sb * (metal_blob ? 16l : K4_SSB), dst, doff)
    } elif (fmt == KqFmt.k5) {
        dequant_k5_plane_superblock(kq, sb * K5_QSB, ks, sb * (metal_blob ? 16l : K5_SSB), dst, doff)
    } elif (fmt == KqFmt.q40) {
        dequant_q40_plane_superblock(kq, sb * Q40_QSB, ks, sb * Q40_SSB, dst, doff)
    } elif (fmt == KqFmt.iq4nl) {
        dequant_iq4nl_plane_superblock(kq, sb * Q40_QSB, ks, sb * Q40_SSB, dst, doff)
    } elif (fmt == KqFmt.nv4) {   //! the compact UE4M3 row is one form on both carriers
        dequant_nv4_plane_superblock(kq, sb * NV4_QSB, ks, sb * NV4_SSB, dst, doff)
    } elif (fmt == KqFmt.iq1s) {
        dequant_iq1s_plane_superblock(kq, sb * IQ1S_QSB, ks, sb * IQ1S_SSB, dst, doff)
    } elif (fmt == KqFmt.iq1m) {
        dequant_iq1m_plane_superblock(kq, sb * IQ1M_QSB, ks, sb * IQ1M_SSB, dst, doff)
    } elif (fmt == KqFmt.tq2) {
        dequant_tq2_plane_superblock(kq, sb * TQ2_QSB, ks, sb * TQ2_SSB, dst, doff)
    } elif (fmt == KqFmt.tq1) {
        dequant_tq1_plane_superblock(kq, sb * TQ1_QSB, ks, sb * TQ1_SSB, dst, doff)
    } elif (!metal_blob) {
        if (fmt == KqFmt.k6) {
            dequant_k6_plane_superblock(kq, sb * K6_QSB, ks, sb * K6_SSB, dst, doff)
        } elif (fmt == KqFmt.iq4xs) {
            dequant_iq4xs_plane_superblock(kq, sb * IQ4XS_QSB, ks, sb * IQ4XS_SSB, dst, doff)
        } elif (fmt == KqFmt.iq3s4) {
            dequant_iq3s4_plane_superblock(kq, sb * IQ4XS_QSB, ks, sb * IQ3S_SSB, dst, doff)
        } elif (fmt == KqFmt.k3) {
            dequant_k3_plane_superblock(kq, sb * K3_QSB, ks, sb * K3_SSB, dst, doff)
        } elif (fmt == KqFmt.iq3s) {
            dequant_iq3s_plane_superblock(kq, sb * IQ3S_QSB, ks, sb * IQ3S_SSB, dst, doff)
        } elif (fmt == KqFmt.iq3xxs) {
            dequant_iq3xxs_plane_superblock(kq, sb * IQ3XXS_QSB, ks, sb * IQ3XXS_SSB, dst, doff)
        } elif (fmt == KqFmt.k2) {
            dequant_k2_plane_superblock(kq, sb * K2_QSB, ks, sb * K2_SSB, dst, doff)
        } elif (fmt == KqFmt.iq2s) {
            dequant_iq2s_plane_superblock(kq, sb * IQ2S_QSB, ks, sb * IQ2S_SSB, dst, doff)
        } elif (fmt == KqFmt.iq2xs) {
            dequant_iq2xs_plane_superblock(kq, sb * IQ2XS_QSB, ks, sb * IQ2XS_SSB, dst, doff)
        } elif (fmt == KqFmt.iq2xxs) {
            dequant_iq2xxs_plane_superblock(kq, sb * IQ2XXS_QSB, ks, sb * IQ2XXS_SSB, dst, doff)
        } else {
            panic("dequant_kq_plane_sb: '{fmt}' has no kq plane pair")
        }
    } else {
        // the split GPU form: every strip region is 16B/sb, the tail 2B/sb (k2: 4B - d and dmin)
        let tail = fmt == KqFmt.k2 ? 4l : 2l
        let d0 = (long_length(ks) / (16l + tail)) * 16l
        if (fmt == KqFmt.k6) {
            dequant_k6_plane_superblock_at(kq, sb * K6_QSB, ks, sb * 16l, d0 + sb * 2l, dst, doff)
        } elif (fmt == KqFmt.iq4xs) {
            dequant_iq4xs_plane_superblock_at(kq, sb * IQ4XS_QSB, ks, sb * 16l, d0 + sb * 2l, dst, doff)
        } elif (fmt == KqFmt.iq3s4) {
            dequant_iq3s4_plane_superblock_at(kq, sb * IQ4XS_QSB, ks, sb * 16l, d0 + sb * 2l, dst, doff)
        } elif (fmt == KqFmt.k3) {
            dequant_k3_plane_superblock_at(kq, sb * K3_QSB, ks, sb * 16l, d0 + sb * 2l, dst, doff)
        } elif (fmt == KqFmt.iq3s) {
            dequant_iq3s_plane_superblock_at(kq, sb * IQ3S_QSB, ks, sb * 16l, d0 + sb * 2l, dst, doff)
        } elif (fmt == KqFmt.iq3xxs) {
            dequant_iq3xxs_plane_superblock_at(kq, sb * IQ3XXS_QSB, ks, sb * 16l, d0 + sb * 2l, dst, doff)
        } elif (fmt == KqFmt.k2) {
            dequant_k2_plane_superblock_at(kq, sb * K2_QSB, ks, sb * 16l, d0 + sb * 4l, dst, doff)
        } elif (fmt == KqFmt.iq2s) {
            dequant_iq2s_plane_superblock_at(kq, sb * IQ2S_QSB, ks, sb * 16l, d0 + sb * 2l, dst, doff)
        } elif (fmt == KqFmt.iq2xs) {
            dequant_iq2xs_plane_superblock_at(kq, sb * IQ2XS_QSB, ks, sb * 16l, d0 + sb * 2l, dst, doff)
        } elif (fmt == KqFmt.iq2xxs) {
            dequant_iq2xxs_plane_superblock_at(kq, sb * IQ2XXS_QSB, ks, sb * 16l, d0 + sb * 2l, dst, doff)
        } else {
            panic("dequant_kq_plane_sb: '{fmt}' has no kq plane pair")
        }
    }
}


//! The split-layout twin: `dso` names the f16 d halfword's byte offset within ks independently
//! of the 16B sub-scale strip at kso — metal-blob models keep k6s in the GPU split form
//! ([nsb x 16B sub-scales][nsb x f16 d]) where d lives in the plane's tail.
def dequant_k6_plane_superblock_at(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso, dso : int64; var dst : array<float> | #; doff : int64) {
    let d = f16_to_f32(rd_u16(ks, dso))
    var qlo = kqo
    var qho = kqo + 128l
    var sco = kso
    var dsto = doff
    for (_half in range(2)) {
        for (l in range64(32l)) {
            let si = l / 16l
            let hl = int(kq[qho + l])
            let q1 = ((int(kq[qlo + l]) & 15) | (((hl >> 0) & 3) << 4)) - 32
            let q2 = ((int(kq[qlo + 32l + l]) & 15) | (((hl >> 2) & 3) << 4)) - 32
            let q3 = ((int(kq[qlo + l]) >> 4) | (((hl >> 4) & 3) << 4)) - 32
            let q4 = ((int(kq[qlo + 32l + l]) >> 4) | (((hl >> 6) & 3) << 4)) - 32
            dst[dsto + l] = d * float(rd_i8(ks, sco + si)) * float(q1)
            dst[dsto + 32l + l] = d * float(rd_i8(ks, sco + si + 2l)) * float(q2)
            dst[dsto + 64l + l] = d * float(rd_i8(ks, sco + si + 4l)) * float(q3)
            dst[dsto + 96l + l] = d * float(rd_i8(ks, sco + si + 6l)) * float(q4)
        }
        qlo += 64l
        qho += 32l
        sco += 8l
        dsto += 128l
    }
}

//! Transcode one Q4_0 superblock (8 x 18-byte disk blocks at `src`) into the q40 planes: per
//! block the f16 d halfword to ks[2*blk), the 16 nibble bytes verbatim to kq (exact).
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_q40) {
    unsafe {
        for (blk in range64(8l)) {
            let b = src + blk * 18l
            ks[blk * 2l] = b[0]
            ks[blk * 2l + 1l] = b[1]
            bcopy(kq + blk * 16l, b + 2l, 16l)
        }
    }
}

//! Transcode one IQ4_NL superblock into the iq4nl planes: the disk bytes ARE q40's shape - per
//! 32-block f16 d + 16 nibble bytes, split verbatim; only the nibble semantics differ (IQ4NL_LUT
//! at decode, no -8 offset, no bsum term).
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_iq4nl) {
    kq_transcode_p(src, kq, ks, KqTag_q40())
}

//! Reference dequant of one q40-plane superblock: w = d * (q - 8) per 32-block, q = nibble
//! (low = k, high = k+16 — the disk pairing, kept verbatim by the transcode).
def dequant_q40_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    for (blk in range64(8l)) {
        let d = f16_to_f32(rd_u16(ks, kso + blk * 2l))
        for (l in range64(16l)) {
            let b = int(kq[kqo + blk * 16l + l])
            dst[doff + blk * 32l + l] = d * float((b & 15) - 8)
            dst[doff + blk * 32l + 16l + l] = d * float((b >> 4) - 8)
        }
    }
}

//! Transcode one IQ4_XS superblock (136 bytes at `src`: f16 d, u16 scales_h, 4 scales_l bytes,
//! 128 nibble bytes) into the iq4xs planes: nibbles verbatim (the disk k/k+16 pairing IS the
//! q40 tiling), the scale row DECODED — f16 d, 2 pad, 8 x int8 (ls - 32), 8 pad (exact).
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_iq4xs) {
    unsafe {
        d_header(ks, src)
        let sh = uint(src[2]) | (uint(src[3]) << 8u)
        for (blk in range64(8l)) {
            let lo = (uint(src[4l + blk / 2l]) >> uint(4l * (blk % 2l))) & 15u
            let ls = int(lo | (((sh >> uint(2l * blk)) & 3u) << 4u))
            ks[4l + blk] = uint8(ls - 32)
        }
        zero_bytes(ks + 12l, 8l)
        memcpy(kq, src + 8l, 128l)
    }
}

//! Transcode one IQ3_S superblock (110 bytes at `src`) into the iq3s4 planes: every weight is a signed
//! odd 1..15 times d * (1 + 2s), so grid entry, qh ninth bit and sign fold into ONE iq3s4_lut index
//! laid in the k4 nibble tiling (byte j of block b: element j low, j + 16 high); the scale row is iq3s's.
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_iq3s4) {
    unsafe {
        d_header(ks, src)
        nib_strips(ks + 4l, src + 106l, 8l)
        zero_bytes(ks + 12l, 8l)
        let grid = iq3s_grid()
        var v : int[32]
        for (b in range64(8l)) {
            let qh = int(src[2l + 64l + b])
            for (l in range64(4l)) {
                let sgn = int(src[2l + 72l + b * 4l + l])
                let g1 = grid[int(src[2l + b * 8l + 2l * l]) | ((qh << int(8l - 2l * l)) & 256)]
                let g2 = grid[int(src[2l + b * 8l + 2l * l + 1l]) | ((qh << int(7l - 2l * l)) & 256)]
                for (j in range64(4l)) {
                    let w1 = int((g1 >> uint(8l * j)) & 0xFFu)
                    let w2 = int((g2 >> uint(8l * j)) & 0xFFu)
                    v[l * 8l + j] = ((sgn >> int(j)) & 1) != 0 ? -w1 : w1
                    v[l * 8l + 4l + j] = ((sgn >> int(4l + j)) & 1) != 0 ? -w2 : w2
                }
            }
            for (j in range64(16l)) {
                kq[b * 16l + j] = uint8(iq3s4_index(v[j]) | (iq3s4_index(v[j + 16l]) << 4))
            }
        }
    }
}

//! Reference dequant of one iq3s4-plane superblock: iq4xs's walk over the iq3s4 codebook.
def dequant_iq3s4_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_lut_plane_superblock_at(kq, kqo, ks, kso + 4l, kso, dst, doff, iq3s4_lut())
}

//! The split-layout twin (the metal blob's `[16B strips][f16 d]` plane): the strip at kso, the d halfword at dso.
def dequant_iq3s4_plane_superblock_at(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso, dso : int64; var dst : array<float> | #; doff : int64) {
    dequant_lut_plane_superblock_at(kq, kqo, ks, kso, dso, dst, doff, iq3s4_lut())
}

//! The signed sub-scale of an iq4xs plane row: byte 4 + blk of the 20B row, read as int8.
def iq4xs_sc(ks : array<uint8> | #; kso, blk : int64) : int => rd_i8(ks, kso + 4l + blk)

//! Reference dequant of one iq4xs-plane superblock: w = (d * sc) * IQ4NL_LUT[q] per 32-block
//! (ggml's own float order: dl = d * (ls - 32), then dl * kvalue), q = nibble (low = k, high =
//! k+16 — the disk pairing, kept verbatim by the transcode).
def dequant_iq4xs_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_iq4xs_plane_superblock_at(kq, kqo, ks, kso + 4l, kso, dst, doff)
}

//! The split-layout twin: `dso` names the f16 d halfword's byte offset independently of the
//! 8-byte signed sub-scale strip at kso — metal-blob models keep iq4xss in the k6 split form
//! ([nsb x 16B strips][nsb x f16 d]); the CPU row is the same math at kso + 4 / kso.
def dequant_iq4xs_plane_superblock_at(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso, dso : int64; var dst : array<float> | #; doff : int64) {
    dequant_lut_plane_superblock_at(kq, kqo, ks, kso, dso, dst, doff, iq4nl_lut())
}

//! The LUT-plane superblock dequant the iq4xs and iq3s4 forms share: w = (d * sc_blk) * lut[q] over
//! the k4 nibble tiling, the signed int8 sub-scale strip at kso, the f16 d at dso.
def private dequant_lut_plane_superblock_at(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso, dso : int64; var dst : array<float> | #; doff : int64; lut : int8[16]) {
    let d = f16_to_f32(rd_u16(ks, dso))
    for (blk in range64(8l)) {
        let dl = d * float(rd_i8(ks, kso + blk))
        for (l in range64(16l)) {
            let b = int(kq[kqo + blk * 16l + l])
            dst[doff + blk * 32l + l] = dl * float(lut[b & 15])
            dst[doff + blk * 32l + 16l + l] = dl * float(lut[b >> 4])
        }
    }
}

//! Transcode one Q2_K superblock (84 bytes at `src`: 16 sc/min nibble-pair bytes, 64 qs, f16 d,
//! f16 dmin) into the k2 planes: qs verbatim to kq[0..64), the scale row REORDERED to
//! [f16 d][f16 dmin][16 sc/min bytes] at ks[0..20) - all bytes verbatim (exact).
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_k2) {
    unsafe {
        bcopy(ks, src + 80l, 4l)
        bcopy(ks + 4l, src, 16l)
        memcpy(kq, src + 16l, 64l)
    }
}

//! Reference dequant of one k2-plane superblock: w = (d * sc) * q - (dmin * mn) per 16-elem group
//! g (sc/mn = the group's nibble pair); q = the 2-bit lane of qs byte (g/8)*32 + (g%2)*16 + l at
//! shift 2*((g%8)/2) - ggml's dequantize_row_q2_K float order (dl*q - ml).
def dequant_k2_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_k2_plane_superblock_at(kq, kqo, ks, kso + 4l, kso, dst, doff)
}

//! The split-layout twin: `sso` names the 16 pair-byte strip, `dso` the 4B d+dmin header -
//! independent bases, so the metal-blob split plane reads through the same math.
def dequant_k2_plane_superblock_at(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; sso, dso : int64; var dst : array<float> | #; doff : int64) {
    dequant_k2l_superblock_at(kq, kqo, ks, sso, dso, dst, doff, KqTag_k2())
}

//! k2's group g sub-scale and min nibble pair (`sc | mn << 4`), the strip byte g at `so`
def k2l_pair(ks : array<uint8> | #; so, g : int64; _f : KqTag_k2) : int => int(ks[so + g])

//! tq2's: every sub-scale and min is 1
def k2l_pair(_ks : array<uint8> | #; _so, _g : int64; _f : KqTag_tq2) : int => TQ2_K2_PAIR

//! k2's (d, dmin) header at `dso`
def k2l_head(ks : array<uint8> | #; dso : int64; _f : KqTag_k2) : float2 => float2(f16_to_f32(rd_u16(ks, dso)), f16_to_f32(rd_u16(ks, dso + 2l)))

//! tq2's: its one d is dmin too
def k2l_head(ks : array<uint8> | #; dso : int64; _f : KqTag_tq2) : float2 {
    let d = f16_to_f32(rd_u16(ks, dso))
    return float2(d, d)
}

//! The 2-bit lattice's superblock dequant k2 and tq2 share, over the member's `k2l_pair` / `k2l_head` reads: w = (d * sc) * q -
//! (dmin * mn) per 16-elem group g, in ggml's float order - tq2's d * q - d is `dequantize_row_tq2_0`'s (q - 1) * d exactly
def private dequant_k2l_superblock_at(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; sso, dso : int64; var dst : array<float> | #; doff : int64; tag : auto(TT)) {
    let dm = k2l_head(ks, dso, tag)
    let d = dm.x
    let dmin = dm.y
    for (g in range64(16l)) {
        let scb = k2l_pair(ks, sso, g, tag)
        let dl = d * float(scb & 15)
        let ml = dmin * float(scb >> 4)
        let qb = kqo + (g / 8l) * 32l + (g % 2l) * 16l
        let sh = int(((g % 8l) / 2l) * 2l)
        for (l in range64(16l)) {
            dst[doff + g * 16l + l] = dl * float((int(kq[qb + l]) >> sh) & 3) - ml
        }
    }
}

def private verbatim_fmt(_f : KqTag_tq2) : KqFmt => KqFmt.tq2
def private verbatim_fmt(_f : KqTag_tq1) : KqFmt => KqFmt.tq1
def private verbatim_fmt(_f : KqTag_iq1m) : KqFmt => KqFmt.iq1m

//! Transcode one TQ2_0 (66 bytes: 64 qs, f16 d), TQ1_0 (54: 48 qs, 4 qh, f16 d) or IQ1_M (56: 32 qs, 16 qh, 8 scale bytes)
//! superblock into its planes verbatim: the quant bytes ahead to kq, the scale bytes after them to ks (exact)
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; f : KqTag_tq2 | KqTag_tq1 | KqTag_iq1m) {
    let qsb = kq_qsb(verbatim_fmt(f))
    bcopy(kq, src, qsb)
    bcopy(ks, unsafe(src + qsb), kq_ssb(verbatim_fmt(f)))
}

//! Reference dequant of one tq2-plane superblock: k2's walk under sub-scale 1, min 1 and dmin = d.
def dequant_tq2_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_k2l_superblock_at(kq, kqo, ks, kso, kso, dst, doff, KqTag_tq2())
}

//! Reference dequant of one tq1-plane superblock: d x (q - 1) a trit, `dequantize_row_tq1_0`'s float order.
def dequant_tq1_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    tq1_dequant_sb(kq, kqo, 0l, 1l, f16_to_f32(rd_u16(ks, kso)), dst, doff)
}

//! The 6-bit sub-scale i (0..15) of a Q3_K disk block off its 12 packed scale bytes at `so` —
//! ggml's kmask unpack: low nibbles of bytes 0..7 carry scales 0..7, their high nibbles 8..15,
//! bytes 8..11 carry every scale's top two bits at shift 2 * (i / 4).
def q3k_scale6(bytes : array<uint8> | #; so, i : int64) : int {
    let lo = i < 8l ? int(bytes[so + i]) & 15 : int(bytes[so + i - 8l]) >> 4
    let hi = int(bytes[so + 8l + i % 4l]) >> int(2l * (i / 4l))
    return lo | ((hi & 3) << 4)
}

//! Transcode one Q3_K superblock (110 bytes at `src`: 32 hmask, 64 qs, 12 packed 6-bit scales,
//! f16 d) into the k3 planes: [qs 64][hmask 32] verbatim to kq[0..96), the 16 sub-scales
//! DECODED to int8 (scale - 32) + the f16 d to ks[0..18) — the k6 row shape (exact).
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_k3) {
    unsafe {
        memcpy(kq, src + 32l, 64l)
        bcopy(kq + 64l, src, 32l)
        for (i in range64(16l)) {
            let lo = i < 8l ? int(src[96l + i]) & 15 : int(src[96l + i - 8l]) >> 4
            let hi = int(src[104l + i % 4l]) >> int(2l * (i / 4l))
            ks[i] = uint8((lo | ((hi & 3) << 4)) - 32)
        }
        ks[16l] = src[108l]
        ks[17l] = src[109l]
    }
}

//! Reference dequant of one k3-plane superblock: w = (d * sc16) * (q - 4) with q = the 2-bit lane
//! of qs byte h*32 + l at shift 2j | hmask bit (4h + j) of byte l << 2, block 4h + j — ggml's
//! own float order (dl = d * (scale - 32), then dl * (q3 - 4)).
def dequant_k3_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_k3_plane_superblock_at(kq, kqo, ks, kso, kso + 16l, dst, doff)
}

//! The split-layout twin: `dso` names the f16 d halfword's byte offset independently of the
//! 16-byte sub-scale strip at kso — the k6 split form a metal-blob model keeps.
def dequant_k3_plane_superblock_at(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso, dso : int64; var dst : array<float> | #; doff : int64) {
    let d = f16_to_f32(rd_u16(ks, dso))
    for (blk in range64(8l)) {
        let qb = kqo + (blk / 4l) * 32l
        let sh = int((blk % 4l) * 2l)
        let dl0 = d * float(rd_i8(ks, kso + 2l * blk))
        let dl1 = d * float(rd_i8(ks, kso + 2l * blk + 1l))
        for (l in range64(32l)) {
            let q2 = (int(kq[qb + l]) >> sh) & 3
            let hb = (int(kq[kqo + 64l + l]) >> int(blk)) & 1
            dst[doff + blk * 32l + l] = (l < 16l ? dl0 : dl1) * float((q2 | (hb << 2)) - 4)
        }
    }
}

//! Reference dequant of one iq4nl-plane superblock: w = d * IQ4NL_LUT[nibble], the q40 k/k+16
//! pairing, per-32-block f16 d - ggml's dequantize_row_iq4_nl float order.
def dequant_iq4nl_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    let lut = iq4nl_lut()
    for (blk in range64(8l)) {
        let d = f16_to_f32(rd_u16(ks, kso + blk * 2l))
        for (l in range64(16l)) {
            let b = int(kq[kqo + blk * 16l + l])
            dst[doff + blk * 32l + l] = d * float(int(lut[b & 15]))
            dst[doff + blk * 32l + 16l + l] = d * float(int(lut[b >> 4]))
        }
    }
}

[arch(at="../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-planes")]
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_nv4) {
    unsafe {
        for (g in range64(8l)) {
            let b = src + (g / 2l) * 36l
            let s0 = b + 4l + (g % 2l) * 16l
            let s1 = s0 + 8l
            ks[g * 2l] = b[(g % 2l) * 2l]
            ks[g * 2l + 1l] = b[(g % 2l) * 2l + 1l]
            for (j in range64(8l)) {
                let lo = int(s0[j])
                let hi = int(s1[j])
                kq[g * 16l + j] = uint8((lo & 15) | ((hi & 15) << 4))
                kq[g * 16l + 8l + j] = uint8((lo >> 4) | ((hi >> 4) << 4))
            }
        }
    }
}

[arch(at="../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-planes")]
def dequant_nv4_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    let lut = mx4_lut()
    for (g in range64(8l)) {
        let slo = ue4m3_half_f32(uint(ks[kso + g * 2l]))
        let shi = ue4m3_half_f32(uint(ks[kso + g * 2l + 1l]))
        for (l in range64(16l)) {
            let b = int(kq[kqo + g * 16l + l])
            dst[doff + g * 32l + l] = float(int(lut[b & 15])) * slo
            dst[doff + g * 32l + 16l + l] = float(int(lut[b >> 4])) * shi
        }
    }
}

//! `nb` NVFP4 disk blocks at `src` as f32 at `dst`: a weight its e2m1 code times its sub-block's scale at half
def nvfp4_blocks_f32(src : uint8 const?; var dst : float?; nb : int64) {
    let lut = mx4_lut()
    let half = NV4_SUB_ELEMS / FP4_BYTE_CODES
    unsafe {
        for (blk in range64(nb)) {
            let b = src + blk * NV4_BLOCK_BYTES
            var d = dst + blk * NV4_BLOCK_ELEMS
            for (s in range64(NV4_BLOCK_SUBS)) {
                let sc = ue4m3_half_f32(uint(b[s]))
                for (j in range64(half)) {
                    let c = int(b[NV4_BLOCK_SUBS + s * half + j])
                    d[s * NV4_SUB_ELEMS + j] = float(int(lut[c & 15])) * sc
                    d[s * NV4_SUB_ELEMS + half + j] = float(int(lut[c >> 4])) * sc
                }
            }
        }
    }
}

//! `FP4_SB_CODES` code bytes and `FP4_SB_SCALES` block scales in, `NV4_DISK_SB` disk bytes out: one superblock
[arch(at="../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-codes-apart")]
def fp4_disk_superblock(codes, scales : uint8 const?; var disk : uint8?) {
    let half = NV4_SUB_ELEMS / FP4_BYTE_CODES
    unsafe {
        for (b in range64(KQ_SB_ELEMS / NV4_BLOCK_ELEMS)) {
            var d = disk + b * NV4_BLOCK_BYTES
            for (sub in range64(NV4_BLOCK_SUBS)) {
                d[sub] = uint8(uint(scales[b * NV4_BLOCK_SUBS + sub]) & 0x7Fu)
                let c = codes + (b * NV4_BLOCK_SUBS + sub) * half
                for (j in range64(half)) {
                    let sh = uint((j & 1l) * 4l)
                    let lo = (uint(c[j / FP4_BYTE_CODES]) >> sh) & 15u
                    let hi = (uint(c[(half + j) / FP4_BYTE_CODES]) >> sh) & 15u
                    d[NV4_BLOCK_SUBS + sub * half + j] = uint8(lo | (hi << 4u))
                }
            }
        }
    }
}

//! Transcode one IQ3_XXS superblock (98 bytes at `src`) into the iq3xxs planes: qs+aux copy
//! verbatim, the iq3s-shaped scale row carries d HALVED (f16_half_bits) and strips (2*ls + 1) -
//! with the halved grid this absorbs upstream's 0.25 exactly.
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_iq3xxs) {
    unsafe {
        memcpy(kq, src + 2l, 96l)
        let dh = f16_half_bits(uint(src[0]) | (uint(src[1]) << 8u))
        ks[0] = uint8(dh & 0xFFu)
        ks[1] = uint8(dh >> 8u)
        ks[2] = 0u8
        ks[3] = 0u8
        for (b in range64(8l)) {
            ks[4l + b] = uint8(1 + 2 * (int(src[66l + b * 4l + 3l]) >> 4))
        }
        zero_bytes(ks + 12l, 8l)
    }
}

//! Reference dequant of one iq3xxs-plane superblock: w = (d_halved * (2ls + 1)) * halved_grid
//! byte * sign — ggml's 0.25 * d * (2ls+1) * grid * sign exactly (both halvings are lossless).
//! Grid entry = one qs byte; sign byte = ksigns_iq2xs[(aux32 >> 7l) & 127], bit j (bit 7 = parity).
def dequant_iq3xxs_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_iq3xxs_plane_superblock_at(kq, kqo, ks, kso + 4l, kso, dst, doff)
}

//! The split-layout twin: `dso` names the f16 d halfword's byte offset independently of the
//! 8-byte sub-scale strip at kso (the metal split form keeps them apart).
def dequant_iq3xxs_plane_superblock_at(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso, dso : int64; var dst : array<float> | #; doff : int64) {
    let d = f16_to_f32(rd_u16(ks, dso))
    let grid = iq3xxs_grid()
    let signs = ksigns_iq2xs()
    for (b in range64(8l)) {
        let db = d * float(int(int8(ks[kso + b])))
        let aux = uint(kq[kqo + 64l + b * 4l]) | (uint(kq[kqo + 64l + b * 4l + 1l]) << 8u) | (uint(kq[kqo + 64l + b * 4l + 2l]) << 16u) | (uint(kq[kqo + 64l + b * 4l + 3l]) << 24u)
        for (l in range64(4l)) {
            let sgn = int(signs[int((aux >> uint(7l * l)) & 127u)])
            let g1 = grid[int(kq[kqo + b * 8l + 2l * l])]
            let g2 = grid[int(kq[kqo + b * 8l + 2l * l + 1l])]
            store_grid_pair(dst, doff + b * 32l + l * 8l, db, g1, g2, sgn)
        }
    }
}

//! Transcode one IQ3_S superblock (110 bytes at `src`: f16 d, 64 qs, 8 qh, 32 signs, 4 packed
//! 4-bit scales) into the iq3s planes: [qs][qh][signs] verbatim to kq[0..104), the 8
//! sub-scales DECODED to int8 (1 + 2s) + the f16 d to ks[0..20) — the k4 row shape (exact).
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_iq3s) {
    unsafe {
        memcpy(kq, src + 2l, 104l)
        d_header(ks, src)
        nib_strips(ks + 4l, src + 106l, 8l)
        zero_bytes(ks + 12l, 8l)
    }
}

//! Reference dequant of one iq3s-plane superblock: w = (d * (1 + 2s)) * grid_byte * sign, grid
//! entry qs[b*8 + 2l + half] | (qh[b] bit (2l + half) << 8), sign byte signs[b*4 + l] bit j —
//! ggml's own float order (dequantize_row_iq3_s: db per block, then db * grid * +-1).
def dequant_iq3s_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_iq3s_plane_superblock_at(kq, kqo, ks, kso + 4l, kso, dst, doff)
}

//! The split-layout twin: `dso` names the f16 d halfword's byte offset independently of the
//! 8-byte sub-scale strip at kso (the metal split form keeps them apart).
def dequant_iq3s_plane_superblock_at(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso, dso : int64; var dst : array<float> | #; doff : int64) {
    let d = f16_to_f32(rd_u16(ks, dso))
    let grid = iq3s_grid()
    for (b in range64(8l)) {
        let db = d * float(int(int8(ks[kso + b])))
        let qh = int(kq[kqo + 64l + b])
        for (l in range64(4l)) {
            let sgn = int(kq[kqo + 72l + b * 4l + l])
            let g1 = grid[int(kq[kqo + b * 8l + 2l * l]) | ((qh << int(8l - 2l * l)) & 256)]
            let g2 = grid[int(kq[kqo + b * 8l + 2l * l + 1l]) | ((qh << int(7l - 2l * l)) & 256)]
            store_grid_pair(dst, doff + b * 32l + l * 8l, db, g1, g2, sgn)
        }
    }
}

//! Transcode one IQ2_S superblock (82 B at `src`: f16 d, 32 idx + 32 sign bytes, 8 qh, 8 packed
//! scale nibbles): [idx][signs][qh] verbatim to kq[0..72), d EIGHTH-ed (d8_header) + 16 strips
//! (1+2s) to ks[0..20).
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_iq2s) {
    unsafe {
        memcpy(kq, src + 2l, 72l)
        d8_header(ks, src)
        nib_strips(ks + 4l, src + 74l, 16l)
    }
}

//! Reference dequant of one iq2s-plane superblock: w = (d8 * (1 + 2s)) * grid_byte * sign -
//! grid entry idx[b*4+l] | ((qh[b] << (8-2l)) & 0x300) is TWO uint words (8 magnitudes), sign
//! byte signs[b*4+l] bit j, strip = the 16-chunk 2b + l/2. ggml's dequantize_row_iq2_s order.
def dequant_iq2s_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_iq2s_plane_superblock_at(kq, kqo, ks, kso + 4l, kso, dst, doff)
}

//! The split-layout twin: `sso` names the 16-strip base, `dso` the f16 d8 halfword.
def dequant_iq2s_plane_superblock_at(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; sso, dso : int64; var dst : array<float> | #; doff : int64) {
    let d8 = f16_to_f32(rd_u16(ks, dso))
    let grid = iq2s_grid2()
    for (b in range64(8l)) {
        let qh = int(kq[kqo + 64l + b])
        for (l in range64(4l)) {
            let db = d8 * float(int(ks[sso + 2l * b + l / 2l]))
            let sgn = int(kq[kqo + 32l + b * 4l + l])
            let idx = int(kq[kqo + b * 4l + l]) | ((qh << int(8l - 2l * l)) & 0x300)
            let g1 = grid[idx * 2]
            let g2 = grid[idx * 2 + 1]
            store_grid_pair(dst, doff + b * 32l + l * 8l, db, g1, g2, sgn)
        }
    }
}

//! Transcode one IQ2_XS superblock (74 bytes at `src`: f16 d, 32 u16 qs words, 8 packed scale
//! nibbles) into the iq2xs planes: the 64B qs region verbatim to kq[0..64), d EIGHTH-ed
//! (d8_header) + the 16 strips (1 + 2s) to ks[0..20).
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_iq2xs) {
    unsafe {
        memcpy(kq, src + 2l, 64l)
        d8_header(ks, src)
        nib_strips(ks + 4l, src + 66l, 16l)
    }
}

//! Reference dequant of one iq2xs-plane superblock: w = (d8 * (1 + 2s)) * grid_byte * sign -
//! u16 word (b*4+l)'s low 9 bits pick TWO grid words (8 magnitudes), its high 7 bits pick the
//! ksigns sign byte (bit j), strip = the 16-chunk 2b + l/2. ggml's dequantize_row_iq2_xs order.
def dequant_iq2xs_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_iq2xs_plane_superblock_at(kq, kqo, ks, kso + 4l, kso, dst, doff)
}

//! The split-layout twin: `sso` names the 16-strip base, `dso` the f16 d8 halfword.
def dequant_iq2xs_plane_superblock_at(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; sso, dso : int64; var dst : array<float> | #; doff : int64) {
    let d8 = f16_to_f32(rd_u16(ks, dso))
    let grid = iq2xs_grid2()
    let ksg = ksigns_iq2xs()
    for (b in range64(8l)) {
        for (l in range64(4l)) {
            let db = d8 * float(int(ks[sso + 2l * b + l / 2l]))
            let w16 = uint(kq[kqo + (b * 4l + l) * 2l]) | (uint(kq[kqo + (b * 4l + l) * 2l + 1l]) << 8u)
            let sgn = int(ksg[int(w16 >> 9u)])
            let idx = int(w16 & 511u)
            let g1 = grid[idx * 2]
            let g2 = grid[idx * 2 + 1]
            store_grid_pair(dst, doff + b * 32l + l * 8l, db, g1, g2, sgn)
        }
    }
}


//! Transcode one IQ2_XXS superblock (66 bytes at `src`: f16 d, 8 x [4 grid bytes][aux32]) into
//! the iq2xxs planes: the 64B qs region verbatim to kq[0..64), d EIGHTH-ed (d8_header) + the 8
//! per-32 strips (1 + 2s) to ks[0..20).
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_iq2xxs) {
    unsafe {
        memcpy(kq, src + 2l, 64l)
        d8_header(ks, src)
        for (b in range64(8l)) {
            ks[4l + b] = uint8(1 + 2 * (int(src[2l + b * 8l + 7l]) >> 4))
        }
        zero_bytes(ks + 12l, 8l)
    }
}

//! Reference dequant of one iq2xxs-plane superblock: w = (d8 * (1 + 2s)) * grid_byte * sign -
//! block b's aux32[0] bytes pick u64 grid entries, its aux32[1] carries four 7-bit ksigns
//! indices (bit j flips element j). ggml's dequantize_row_iq2_xxs order.
def dequant_iq2xxs_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_iq2xxs_plane_superblock_at(kq, kqo, ks, kso + 4l, kso, dst, doff)
}

//! The split-layout twin: `sso` names the 8-strip base, `dso` the f16 d8 halfword.
def dequant_iq2xxs_plane_superblock_at(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; sso, dso : int64; var dst : array<float> | #; doff : int64) {
    let d8 = f16_to_f32(rd_u16(ks, dso))
    let grid = iq2xxs_grid2()
    let signs = ksigns_iq2xs()
    for (b in range64(8l)) {
        let db = d8 * float(int(ks[sso + b]))
        let aux = uint(kq[kqo + b * 8l + 4l]) | (uint(kq[kqo + b * 8l + 5l]) << 8u) | (uint(kq[kqo + b * 8l + 6l]) << 16u) | (uint(kq[kqo + b * 8l + 7l]) << 24u)
        for (l in range64(4l)) {
            let sgn = int(signs[int((aux >> uint(7l * l)) & 127u)])
            let idx = int(kq[kqo + b * 8l + l])
            let g1 = grid[idx * 2]
            let g2 = grid[idx * 2 + 1]
            store_grid_pair(dst, doff + b * 32l + l * 8l, db, g1, g2, sgn)
        }
    }
}

[arch(at="../ARCHITECTURE_ENGINE_FORMATS_IQ1.md#iq1-planes")]
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_iq1s) {
    bcopy(kq, unsafe(src + IQ1S_SSB), IQ1S_QSB)
    bcopy(ks, src, IQ1S_SSB)
}

//! Reference dequant of one iq1s-plane superblock: `dequant_grid1_sb`'s body, `dequantize_row_iq1_s`'s order
def dequant_iq1s_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_grid1_plane_sb(KqFmt.iq1s, kq, kqo, ks, kso, dst, doff, KqTag_iq1s())
}

//! Reference dequant of one iq1m-plane superblock: `dequant_grid1_sb`'s body, `dequantize_row_iq1_m`'s order
def dequant_iq1m_plane_superblock(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_grid1_plane_sb(KqFmt.iq1m, kq, kqo, ks, kso, dst, doff, KqTag_iq1m())
}

//! a 1-bit superblock of the plane arrays through the pointer-form dequant, its planes' and the output's bounds checked
def private dequant_grid1_plane_sb(fmt : KqFmt; kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64; f : auto(TT)) {
    if (kqo + kq_qsb(fmt) > long_length(kq) || kso + kq_ssb(fmt) > long_length(ks) || doff + KQ_SB_ELEMS > long_length(dst)) {
        panic("dequant_grid1_plane_sb: a {fmt} superblock at kq {kqo}, ks {kso} -> dst {doff} is out of range")
    }
    unsafe {
        dequant_grid1_sb(addr(kq[kqo]), addr(ks[kso]), addr(dst[doff]), f)
    }
}

//! Transcode one Q5_1 disk block (24 bytes at `src`: d f16, m f16, qh u32, 16 nibble bytes) into
//! the q51 planes — verbatim splits, exact: the 4 scale bytes to ks, the nibbles then qh to kq.
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_q51) {
    unsafe {
        bcopy(ks, src, 4l)
        bcopy(kq, src + 8l, 16l)
        bcopy(kq + 16l, src + 4l, 4l)
    }
}

//! Transcode one IQ4_NL disk block (18 bytes at `src`: d f16, 16 nibble bytes) into the iq4nl32
//! planes — verbatim splits, exact: the 2 scale bytes to ks, the 16 nibble bytes to kq.
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_iq4nl32) {
    bcopy(ks, src, 2l)
    bcopy(kq, unsafe(src + 2l), 16l)
}

//! Transcode one Q4_0 disk block (18 bytes at `src`: d f16, 16 nibble bytes) into the q4032 planes - iq4nl32's verbatim split.
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_q4032) {
    kq_transcode_p(src, kq, ks, KqTag_iq4nl32())
}

//! Transcode one Q5_0 disk block (22 bytes at `src`: d f16, qh u32, 16 nibble bytes) into the q5032 planes - verbatim splits,
//! exact: the 2 scale bytes to ks, the nibbles then qh to kq (q51's quant form).
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_q5032) {
    unsafe {
        bcopy(ks, src, Q5032_SB)
        bcopy(kq, src + Q5032_SB + B5_QH_BYTES, B32_NIB_BYTES)
        bcopy(kq + B32_NIB_BYTES, src + Q5032_SB, B5_QH_BYTES)
    }
}

//! Reference dequant of one q5032-plane 32-block: w = d * (q - 16),
//! q = nibble | qh_bit << 4 (elem k reads qh bit k, elem k + 16 bit
//! k + 16), `dequantize_row_q5_0`'s order.
def dequant_q5032_plane_block(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #;
                              kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_b5_plane_block(kq, kqo, ks, kso, dst, doff, KqTag_q5032())
}

//! Transcode one Q2_0 or Q1_0 disk block (18 bytes: f16 d, 16 code bytes) verbatim: d to ks as the group's scale unit, codes to kq
def kq_transcode_p(src : uint8 const?; var kq : uint8?; var ks : uint8?; _f : KqTag_q20 | KqTag_q10) {
    kq_transcode_p(src, kq, ks, KqTag_iq4nl32())
}

//! Reference dequant of one low-bit plane 32-block: w = level x d, element k at slot k % c of byte k / c, d the group's
def dequant_lowbit_plane_block(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64; f : auto(TT)) {
    let d = f16_to_f32(rd_u16(ks, kso))
    let c = lowbit_codes_a_byte(f)
    for (k in range64(KQ_B32_ELEMS)) {
        let byte = int(kq[kqo + k / c])
        dst[doff + k] = float(lowbit_level(byte, k % c, f)) * d
    }
}

def dequant_q20_plane_block(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_lowbit_plane_block(kq, kqo, ks, kso, dst, doff, KqTag_q20())
}

//! Reference dequant of one q10-plane 32-block: +d where bit k % 8 of byte k / 8 is set, -d where it is clear
def dequant_q10_plane_block(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_lowbit_plane_block(kq, kqo, ks, kso, dst, doff, KqTag_q10())
}

//! the affine planes ride `gguf_transcode_mlx`: their disk form is three tensors, never one block stream
def kq_transcode_p(_src : uint8 const?; var _kq : uint8?; var _ks : uint8?; _f : KqTag_mlx4 | KqTag_mlx8 | KqTag_mlx4b | KqTag_mlx8b | KqTag_mlx6b) {
    panic("an affine plane transcodes off its code, scale and bias tensors (gguf_transcode_mlx), not one block stream")
}

//! the (scale, bias) pair of the block whose scale-plane bytes start at `ks[kso]` (its group's pair: the even block's offset)
def mlx_pair(ks : array<uint8> | #; kso : int64; f : auto(TT)) : float2 {
    let po = kso & ~(MLX_PAIR_BYTES - 1l)
    return float2(mlx_half(ks[po], ks[po + 1l], f), mlx_half(ks[po + 2l], ks[po + 3l], f))
}

//! Reference dequant of one affine-plane 32-block: w = scale * q + bias, q unsigned, the group's pair shared by its two blocks
def dequant_mlx_plane_block(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64;
                            f : auto(TT)) {
    let sb = mlx_pair(ks, kso, f)
    let qp = unsafe(addr<uint8 const?>(kq[kqo]))
    for (k in range64(KQ_B32_ELEMS)) {
        dst[doff + k] = sb.x * float(mlx_code(qp, k, f)) + sb.y
    }
}

//! Reference dequant of one q4032-plane 32-block: w = d * (q - 8), `dequantize_row_q4_0`'s order - the codebook block under
//! the linear table.
def dequant_q4032_plane_block(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_nl32_plane_block(kq, kqo, ks, kso, dst, doff, q40_lut())
}

//! Reference dequant of one iq4nl32-plane 32-block: w = d * lut[q], elem k off the low nibble of
//! byte k and elem k + 16 off its high nibble (`dequantize_row_iq4_nl`'s order).
def dequant_iq4nl32_plane_block(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64) {
    dequant_nl32_plane_block(kq, kqo, ks, kso, dst, doff, iq4nl_lut())
}

//! one per-32 codebook block (iq4nl32's form: f16 d, 16 nibble bytes) under the 16-entry table `lut`
def private dequant_nl32_plane_block(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64; var dst : array<float> | #; doff : int64; lut : int8[16]) {
    let d = f16_to_f32(rd_u16(ks, kso))
    for (k in range64(16l)) {
        let b = int(kq[kqo + k])
        dst[doff + k] = d * float(lut[b & 15])
        dst[doff + k + 16l] = d * float(lut[b >> 4])
    }
}

//! Reference dequant of one q51-plane 32-block: w = d * q + m with q = nibble | qh_bit << 4
//! (elem k reads qh bit k, elem k+16 bit k+16 — the on-disk Q5_1 bit map, kept verbatim).
def dequant_q51_plane_block(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #; kso : int64;
                            var dst : array<float> | #; doff : int64) {
    dequant_b5_plane_block(kq, kqo, ks, kso, dst, doff, KqTag_q51())
}

//! one 5-bit per-32 block (q51's quant form) under the format's
//! level, each weight its block fold over one unit of activation:
//! q51's d·q + m, q5032's d·(q - 16)
def private dequant_b5_plane_block(kq : array<uint8> | #; kqo : int64; ks : array<uint8> | #;
                                   kso : int64; var dst : array<float> | #; doff : int64;
                                   f : auto(TT)) {
    let qh = rd_u32(kq, kqo + B32_NIB_BYTES)
    let sp = unsafe(addr<uint8 const?>(ks[kso]))
    for (k in range64(B32_NIB_BYTES)) {
        let b = int(kq[kqo + k])
        let h0 = (int(qh >> uint(k)) & 1) << 4
        let h1 = (int(qh >> uint(k + B32_NIB_BYTES)) & 1) << 4
        dst[doff + k] = b5_fold(sp, b5_level((b & 15) | h0, f), 1, f)
        dst[doff + k + B32_NIB_BYTES] = b5_fold(sp, b5_level((b >> 4) | h1, f), 1, f)
    }
}

//! one affine block of format `f` dequantized through its member's tag
def private dequant_mlx_block_of(f : KqFmt; kq : array<uint8> | #; qo : int64; ks : array<uint8> | #; so : int64; var dst : array<float> | #; doff : int64) {   // nolint:STYLE037 - the stamp's ladder, one arm per KqFmt member
    kq_fmt_stamp(f) $(F) {
        dequant_mlx_plane_block(kq, qo, ks, so, dst, doff, F)
    }
}

//! block `bi` of a per-32 plane pair dequantized into dst[doff..]:
//! the format's verbatim block form
def dequant_b32_plane_block(f : KqFmt; kq : array<uint8> | #; ks : array<uint8> | #; bi : int64;
                            var dst : array<float> | #; doff : int64) {
    let qo = bi * kq_qsb(f)
    let so = kq_soff(f, bi)
    if (f == KqFmt.q51) {
        dequant_q51_plane_block(kq, qo, ks, so, dst, doff)
    } elif (f == KqFmt.iq4nl32) {
        dequant_iq4nl32_plane_block(kq, qo, ks, so, dst, doff)
    } elif (f == KqFmt.q4032) {
        dequant_q4032_plane_block(kq, qo, ks, so, dst, doff)
    } elif (f == KqFmt.q5032) {
        dequant_q5032_plane_block(kq, qo, ks, so, dst, doff)
    } elif (f == KqFmt.q20) {
        dequant_q20_plane_block(kq, qo, ks, so, dst, doff)
    } elif (f == KqFmt.q10) {
        dequant_q10_plane_block(kq, qo, ks, so, dst, doff)
    } elif (kq_mlx_affine(f)) {
        dequant_mlx_block_of(f, kq, qo, ks, so, dst, doff)
    } else {
        panic("dequant_b32_plane_block: '{f}' has no per-32 plane pair")
    }
}

//! kq_plane_row_f32's per-32 arm: a whole grp<mr> group's row through
//! `repack_unit_form`'s interleave, a block at a time into a scratch
//! block; a tail row in disk order
def private b32_plane_row_f32(f : KqFmt; kq, ks : array<uint8>; nin, nout, mr, r : int64;
                              var dst : array<float>; doff : int64; blk0 : int64) {
    let nb = nin / KQ_B32_ELEMS
    if ((kq_mlx_affine(f) || kq_sgroup(f) > 1l) && mr > 1l) {
        panic("b32_plane_row_f32: the {f} planes sit in disk order - no grp<{mr}> interleave carries their shared scale units")
    }
    if (mr <= 1l || r >= (nout / mr) * mr) {
        for (bi in range64(nb)) {
            dequant_b32_plane_block(f, kq, ks, blk0 + r * nb + bi, dst, doff + bi * KQ_B32_ELEMS)
        }
        return
    }
    let qb = kq_qsb(f)
    let sb = kq_ssb(f)
    var qbuf : uint8[B32_MAX_QB]
    var sbuf : uint8[B32_MAX_SB]
    let gbase = blk0 + (r / mr) * mr * nb
    let rg = r % mr
    unsafe {
        var tq <- temp_array(addr(qbuf[0]), qb, type<uint8>)
        var ts <- temp_array(addr(sbuf[0]), sb, type<uint8>)
        for (bi in range64(nb)) {
            let qo = (gbase + bi * mr) * qb
            for (j in range64(qb)) {
                tq[j] = kq[qo + (j / 4l) * 4l * mr + rg * 4l + j % 4l]
            }
            let so = (gbase + bi * mr) * sb + rg * sb
            for (j in range64(sb)) {
                ts[j] = ks[so + j]
            }
            dequant_b32_plane_block(f, tq, ts, 0l, dst, doff + bi * KQ_B32_ELEMS)
        }
    }
}

// Raw byte copy via unaligned u64 moves + byte tail — the workhorse of the pointerized transcode

//! One-time destination-range guard for the pointerized copy loops: the raw-pointer writes bypass
//! per-element bounds checks, so fail loudly up front instead — same trap, O(1) cost per tensor.
def guard_dst(name : string; what : string; off, need, have : int64) {
    if (off < 0l || need < 0l || off + need > have) {
        panic("dasLLAMA: tensor '{name}' {what} range [{off}, +{need}) exceeds {have}")
    }
}

// ===== f16 row converts (generic f32 <-> binary16-in-uint16, [tuned]) =====
// Dual-use and HOT: the f16 KV-cache codec's store/read (per token), the weight-scale plane
// convert and gguf's bulk f16 dequant (load), and the Accelerate batch prep (per prefill chunk).

//! bf16 halfwords widened to f32 - each the top halfword of its float, so the shift is exact
def widen_bf16(var dst : float?; src : uint16 const?; n : int64) {
    unsafe {
        for (i in range64(n)) {
            dst[i] = reinterpret<float>(uint(src[i]) << 16u)
        }
    }
}

//! f32 -> f16 row convert. Clamps to ±65504 so inf can NEVER enter a cache/plane —
//! O(kv_dim) per token at the KV store seam, free next to the reads.
[hint(unsafe_range_check, noalias = d, noalias = s)]
def template cvt_f32_to_f16_template(var d : uint16 ?; s : float const ?; n : int64) : void {
    for [tune = 1] (j in range64(n)) {
        unsafe {
            d[j] = uint16(f32_to_f16(clamp(s[j], -65504.0, 65504.0)))
        }
    }
}
[hint(unsafe_range_check, noalias = d, noalias = s), tuned]
def cvt_f32_to_f16(var d : uint16?; s : float const?; n : int64) {}

//! f16 -> f32 row convert (bulk dequant into f32 scratch).
[hint(unsafe_range_check, noalias = d, noalias = s)]
def template cvt_f16_to_f32_template(var d : float ?; s : uint16 const ?; n : int64) : void {
    for [tune = 1] (j in range64(n)) {
        unsafe {
            d[j] = f16_to_f32(uint(s[j]))
        }
    }
}
[hint(unsafe_range_check, noalias = d, noalias = s), tuned]
def cvt_f16_to_f32(var d : float?; s : uint16 const?; n : int64) {}

// ===== fp32 -> Q8_0 / Q8_K / Q4_0 quantizers (split-plane weight layout) + quality stats =====
// These write the SPLIT planes (quants + f32 scales) the GEMM kernels read — the interleaved
// f16-scale KV-cache twins live in dasllama_kv_codec (same math, different contractual bytes).

let QK8 = 32l  // Q8_0 block size: 32 weights share one scale

//! A Q8_0-quantized tensor: int8 quants (length n) plus one fp32 scale per 32-element
//! block. Dequant is w[i] ~= q[i] * scales[i / 32]. Symmetric (zero-centered, no offset).
struct Q8Tensor {
    q : array<int8>
    scales : array<float>
    n : int64
}

//! Quantize a flat fp32 tensor to Q8_0. Per block: d = max(|w|)/127, q = round(w/d)
//! in [-127,127]. The scale factors out of the block so a later dot is d * sum(q[i]*x[i]).
//! A short final block (n not a multiple of 32) is handled.
def quantize_q8_0(src : array<float> | #; n : int64) : Q8Tensor {
    var qt : Q8Tensor
    qt.n = n
    qt.q |> reserve(n)
    qt.q |> resize(n)
    let nblocks = (n + QK8 - 1l) / QK8
    qt.scales |> reserve(nblocks)
    qt.scales |> resize(nblocks)
    for (b in range64(nblocks)) {
        let base = b * QK8
        let blen = min(QK8, n - base)
        var amax = 0.0
        for (i in range64(blen)) {
            amax = max(amax, abs(src[base + i]))
        }
        let d = amax / 127.0
        let id = d != 0.0 ? 1.0 / d : 0.0  // all-zero block: scale 0, quants 0
        qt.scales[b] = d
        for (i in range64(blen)) {
            qt.q[base + i] = int8(round(src[base + i] * id))
        }
    }
    return <- qt
}

//! Row r of a K-quant or per-32 plane pair as f32 into dst[doff..]:
//! `mr` its repack interleave (1 = disk), `sb0` its first stride unit
//! in a larger pair, `metal_blob` the split GPU scale form.
def kq_plane_row_f32(f : KqFmt; kq, ks : array<uint8>; nin, nout, mr : int64; r : int64; var dst : array<float>; doff : int64;
                     sb0 : int64 = 0l; metal_blob : bool = false) {
    if (!kq_sb(f)) {
        b32_plane_row_f32(f, kq, ks, nin, nout, mr, r, dst, doff, sb0)
        return
    }
    let nsb = nin / kq_elems(f)
    let packed_rows = mr > 1l ? (nout / mr) * mr : 0l
    if (r < packed_rows) {
        let sbg = sb0 + (r / mr) * mr * nsb
        unsafe {
            dequant_kq_row_grp(int64(kq_schema_id(f)), addr(kq[sbg * kq_qsb(f)]), addr(ks[sbg * kq_ssb(f)]), r % mr, mr, nin, addr(dst[doff]))
        }
    } else {
        for (s in range64(nsb)) {
            dequant_kq_plane_sb(f, kq, ks, sb0 + r * nsb + s, metal_blob, dst, doff + s * kq_elems(f))
        }
    }
}

let private KQ_UNIT_MAX_QB = 256   //! a superblock format's largest plane quant stride, the device decoder's scratch
let private KQ_UNIT_MAX_SB = 32    //! ... and its largest plane scale stride

//! the 4-bit value `v` of weight `k` into a disk-order k4/k5 nibble row (`k45_nib`'s inverse) or, `k6`, a k6 ql row (`k6_nib`'s)
def private kq_disk_nib_put(var rowq : uint8?; k : int64; v : uint; k6 : bool) {
    let at = k6 ? (k / 128l) * 64l + (((k % 128l) / 32l) % 2l) * 32l + k % 32l : (k / 64l) * 32l + (k % 64l) % 32l
    let high = k6 ? (k % 128l) / 32l >= 2l : k % 64l >= 32l
    unsafe {
        rowq[at] = uint8(uint(rowq[at]) | (high ? v << 4u : v))
    }
}

//! superblock unit `dq` / scale row `dsc` of a device-layout row written back as the format's disk-order plane superblock at
//! `pq` / `ps` - the inverse of the device gather's disk arm, every byte the plane decoder reads
def private kq_dev_unit_to_plane(f : KqFmt; dq, dsc : uint8 const?; var pq, ps : uint8?) {   // nolint:STYLE037 - one arm per device form
    let qsb = kq_qsb(f)
    let ssb = kq_ssb(f)
    let k6 = f == KqFmt.k6
    unsafe {
        for (i in range64(qsb)) {
            pq[i] = 0u8
        }
        for (i in range64(ssb)) {
            ps[i] = 0u8
        }
        if (f == KqFmt.k4 || f == KqFmt.k5 || k6) {   // the device pairs nibbles k / k+16, the disk k / k+32
            for (m in range64(128l)) {
                let k = (m / 16l) * 32l + m % 16l
                kq_disk_nib_put(pq, k, uint(dq[m]) & 15u, k6)
                kq_disk_nib_put(pq, k + 16l, uint(dq[m]) >> 4u, k6)
            }
        } elif (f == KqFmt.nv4) {
            for (g in range64(KQ_SB_ELEMS / KQ_B32_ELEMS)) {
                for (j in range64(8l)) {
                    let u0 = uint(dq[g * 16l + j])
                    let u1 = uint(dq[g * 16l + 8l + j])
                    pq[g * 16l + j] = uint8((u0 & 15u) | ((u1 & 15u) << 4u))
                    pq[g * 16l + j + 8l] = uint8((u0 >> 4u) | (u1 & 0xF0u))
                }
            }
        } else {
            for (i in range64(qsb)) {
                pq[i] = dq[i]
            }
        }
        if (f == KqFmt.k5) {   // the device's high-bit byte bj holds weights k..k+3 and k+16..k+19 of its 32-group
            for (bj in range64(32l)) {
                let k = (bj / 4l) * 32l + (bj % 4l) * 4l
                for (tt in range64(8l)) {
                    let e = k + (tt < 4l ? tt : 12l + tt)
                    let bit = (uint(dq[128l + bj]) >> uint(tt)) & 1u
                    let at = 128l + (e % 64l) % 32l
                    pq[at] = uint8(uint(pq[at]) | (bit << uint(2l * (e / 64l) + (e % 64l >= 32l ? 1l : 0l))))
                }
            }
        } elif (k6) {
            for (p in range64(64l)) {
                pq[128l + p] = dq[128l + p]
            }
        }
        if (f == KqFmt.k4 || f == KqFmt.k5) {   // d and dmin, then the decoded sub-scales and mins packed back to the 6-bit block
            for (i in range64(4l)) {
                ps[i] = dsc[i]
            }
            for (j in range64(4l)) {
                let sc = uint(dsc[4l + j])
                let mn = uint(dsc[12l + j])
                let sc4 = uint(dsc[8l + j])
                let mn4 = uint(dsc[16l + j])
                ps[4l + j] = uint8(sc | ((sc4 >> 4u) << 6u))
                ps[8l + j] = uint8(mn | ((mn4 >> 4u) << 6u))
                ps[12l + j] = uint8((sc4 & 15u) | ((mn4 & 15u) << 4u))
            }
        } elif (kq_two_word_row(f)) {   // word 0: d, the fields' high bits; word 1: their low nibbles
            ps[0] = dsc[0]
            ps[1] = dsc[1]
            let hi = uint(dsc[2]) | (uint(dsc[3]) << 8u)
            let lo = uint(dsc[4]) | (uint(dsc[5]) << 8u) | (uint(dsc[6]) << 16u) | (uint(dsc[7]) << 24u)
            for (ib in range64(8l)) {
                let fv = int(((lo >> uint(4l * ib)) & 15u) | (((hi >> uint(2l * ib)) & 3u) << 4u))
                ps[4l + ib] = uint8((f == KqFmt.iq4xs ? fv - 32 : 2 * fv + 1) & 0xFF)
            }
        } elif (f == KqFmt.nv4) {
            for (i in range64(NV4_SSB)) {
                ps[i] = dq[NV4_QSB + i]
            }
        } else {
            for (i in range64(ssb)) {
                ps[i] = dsc[i]
            }
        }
    }
}

//! row `r` of `n` weights of a token table in a discrete home's device layout (`dev_rows_bytes`: q8's row-major quants and an
//! f16 scale a block, a superblock format's device units and scale rows, a per-32 format's disk-order planes) as f32 at `dst`
def kq_dev_row_f32(f : KqFmt; wq, ws : array<uint8>; n, r : int64; var dst : float?) {
    if (f == KqFmt.q8) {
        let nb = n / Q8_BLOCK_ELEMS
        unsafe {
            let qp = reinterpret<int8 const?>(addr<uint8 const?>(wq[r * n]))
            for (b in range64(nb)) {
                let so = (r * nb + b) * Q8_SPB
                let sc = f16_to_f32(uint(ws[so]) | (uint(ws[so + 1l]) << 8u))
                for (k in range64(Q8_BLOCK_ELEMS)) {
                    dst[b * Q8_BLOCK_ELEMS + k] = float(qp[b * Q8_BLOCK_ELEMS + k]) * sc
                }
            }
        }
        return
    }
    var row <- unsafe(temp_array(dst, n, type<float>))
    if (!kq_sb(f)) {
        kq_plane_row_f32(f, wq, ws, n, r + 1l, 1l, r, row, 0l)
        return
    }
    let nsb = n / KQ_SB_ELEMS
    let dqsb = kq_dev_qsb(f)
    let dssb = kq_dev_ssb(f)
    var qbuf : uint8[KQ_UNIT_MAX_QB]
    var sbuf : uint8[KQ_UNIT_MAX_SB]
    unsafe {
        var pq <- temp_array(addr(qbuf[0]), kq_qsb(f), type<uint8>)
        var ps <- temp_array(addr(sbuf[0]), kq_ssb(f), type<uint8>)
        for (s in range64(nsb)) {
            let u = r * nsb + s
            kq_dev_unit_to_plane(f, addr<uint8 const?>(wq[u * dqsb]), addr<uint8 const?>(ws[u * dssb]), addr(qbuf[0]), addr(sbuf[0]))
            dequant_kq_plane_sb(f, pq, ps, 0l, false, row, s * KQ_SB_ELEMS)
        }
    }
}

//! scale `i` of an f32 scale plane
def q8_plane_scale(s : float const?; i : int64) : float => unsafe(s[i])

//! scale `i` of an f16 scale plane, widened
def q8_plane_scale(s : uint16 const?; i : int64) : float => f16_to_f32(uint(unsafe(s[i])))

//! row r of the Q8_0 plane pair `q` / `s` (f32 or f16 scales) as `lay` repacked them, dequantized to f32 at dst; a pointer
//! core, a row range a job lane
def q8_plane_row_f32(q : int8 const?; s : auto(ST); nin, nout : int64; lay : Q8RepackLayout; r : int64; var dst : float?) {
    let nb = nin / QK8
    let mr = lay.mr
    let kg = lay.kgroup
    unsafe {
        if (r < (nout / mr) * mr) {
            let rg = r % mr
            let gq = q + (r / mr) * mr * nin + rg * kg
            for (bi in range64(nb)) {
                let d = q8_plane_scale(s, ((r / mr) * nb + bi) * mr + rg)
                for (c in range64(bi * QK8 / kg, (bi + 1l) * QK8 / kg)) {
                    for (j in range64(kg)) {
                        dst[c * kg + j] = float(int8(uint8(int(gq[c * kg * mr + j]) ^ int(lay.wbias)))) * d
                    }
                }
            }
        } else {
            for (bi in range64(nb)) {
                let d = q8_plane_scale(s, r * nb + bi)
                for (j in range64(bi * QK8, bi * QK8 + QK8)) {
                    dst[j] = float(q[r * nin + j]) * d
                }
            }
        }
    }
}

//! row `r` of a disk-order Q8_0 matrix `cols` wide with halfword scales (a GPU staging's form) read back as floats at `dst`
def q8_half_row_f32(qp : int8 const?; hp : uint16 const?; cols, r : int64; var dst : float?) {
    let nb = cols / Q8_BLOCK_ELEMS
    unsafe {
        for (bi in range64(nb)) {
            let d = f16_to_f32(uint(hp[r * nb + bi]))
            for (j in range64(Q8_BLOCK_ELEMS)) {
                dst[bi * Q8_BLOCK_ELEMS + j] = float(qp[r * cols + bi * Q8_BLOCK_ELEMS + j]) * d
            }
        }
    }
}

//! Quantize a flat fp32 tensor to Q8_0 directly into pre-allocated slices: quants land at
//! qdst[qoff..], scales at sdst[soff..]. No allocation — the memory-honest loader uses this to
//! quantize one tensor at a time into the model's shared qblob/qscales. n must be a multiple of 32.
def quantize_q8_0_into(src : array<float> | #; n : int64; var qdst : array<int8>; var sdst : array<float>; qoff, soff : int64) {
    assert(n % QK8 == 0l, "quantize_q8_0_into requires n to be a multiple of 32")
    // O(1) range guards — the pointerized path below bypasses per-element bounds checks
    if (n > long_length(src) || qoff < 0l || qoff + n > long_length(qdst) || soff < 0l || soff + n / QK8 > long_length(sdst)) {
        panic("quantize_q8_0_into: [{qoff}, +{n}) / scales [{soff}, +{n / QK8}) exceeds dst ({long_length(qdst)}, {long_length(sdst)}) or src {long_length(src)}")
    }
    // threads only past ~2M elements (the load-time bulk requant); decode-sized calls stay inline
    let njobs = is_job_que_available() ? int(clamp(n / 2097152l, 1l, 64l)) : 1
    unsafe {
        let sp = addr<float const?>(src[0])
        var qp = addr(qdst[0])
        var scp = addr(sdst[0])
        maybe_parallel_for(0, int(n / QK8), njobs) $(rb, re) {
            unsafe {
                quantize_q8_0_into_ptr(sp + int64(rb) * QK8, (int64(re) - int64(rb)) * QK8,
                    qp, scp, qoff + int64(rb) * QK8, soff + int64(rb))
            }
        }
    }
}

[hint(noalias = src, noalias = qdst, noalias = sdst)]
def template quantize_q8_0_into_ptr_template(src : float const ?; n : int64; var qdst : int8 ?; var sdst : float ?; qoff, soff : int64) : void {
    let nblocks = n / QK8
    unsafe {
        let p4 = reinterpret<float4 const?>(src)
        for (b in range64(nblocks)) {
            let base = b * QK8
            // hand-vectorized |x| max: LLVM won't auto-vectorize fmax reduction without nnan/nsz
            // fast-math we don't emit, so reassociate by hand — two float4 lanes hide fmax latency.
            // Bit-exact on finite input (max is order-free); weights/activations are always finite.
            let f4 = base / 4l
            var m0 = abs(p4[f4])
            var m1 = abs(p4[f4 + 1l])
            for (k in range64(1l, 4l)) {
                m0 = max(m0, abs(p4[f4 + 2l * k]))
                m1 = max(m1, abs(p4[f4 + 2l * k + 1l]))
            }
            let m = max(m0, m1)
            let amax = max(max(m.x, m.y), max(m.z, m.w))
            let d = amax / 127.0
            let id = d != 0.0 ? 1.0 / d : 0.0
            sdst[soff + b] = d
            for [tune = 1] (i in range64(QK8)) {
                qdst[qoff + base + i] = int8(round(src[base + i] * id))
            }
        }
    }
}

//! Pointer core of quantize_q8_0_into — the batched prefill requant threads over positions in fork
//! contexts, which can only touch raw addresses; destinations are `var int8?`/`var float?`, written
//! directly. Bit-identical to the array overload. fallback "plain" ships unhinted; a box profile can vectorize.
[hint(noalias = src, noalias = qdst, noalias = sdst), tuned(fallback = "plain")]
def quantize_q8_0_into_ptr(src : float const?; n : int64; var qdst : int8?; var sdst : float?; qoff, soff : int64) {}

//! quantize_q8_0_into + per-16 block sums: bdst[boff + i/16] = sum of the 16 int8 quants — the
//! K-quant dot's offset term is o*(sum of activation quants) per weight sub-block, emitted in one pass.
//! Quants/scales are bit-identical to quantize_q8_0_into. n must be a multiple of 32.
def quantize_q8_0_bs_into(src : array<float> | #; n : int64; var qdst : array<int8>; var sdst : array<float>; var bdst : array<int>; qoff, soff, boff : int64) {
    assert(n % QK8 == 0l, "quantize_q8_0_bs_into requires n to be a multiple of 32")
    quantize_q8_0_bs_into_ptr(unsafe(addr(src[0])), n, unsafe(addr(qdst[0])), unsafe(addr(sdst[0])), unsafe(addr(bdst[0])), qoff, soff, boff)
}

[hint(noalias = src, noalias = qdst, noalias = sdst, noalias = bdst)]
def template quantize_q8_0_bs_into_ptr_template(src : float const ?; n : int64; var qdst : int8 ?; var sdst : float ?; var bdst : int ?; qoff, soff, boff : int64) : void {
    let nblocks = n / QK8
    unsafe {
        let p4 = reinterpret<float4 const?>(src)
        for (b in range64(nblocks)) {
            let base = b * QK8
            // amax reduction: same hand-vectorized two-lane shape as quantize_q8_0_into_ptr_template
            let f4 = base / 4l
            var m0 = abs(p4[f4])
            var m1 = abs(p4[f4 + 1l])
            for (k in range64(1l, 4l)) {
                m0 = max(m0, abs(p4[f4 + 2l * k]))
                m1 = max(m1, abs(p4[f4 + 2l * k + 1l]))
            }
            let m = max(m0, m1)
            let amax = max(max(m.x, m.y), max(m.z, m.w))
            let d = amax / 127.0
            let id = d != 0.0 ? 1.0 / d : 0.0
            sdst[soff + b] = d
            for [tune = 1] (i in range64(QK8)) {
                qdst[qoff + base + i] = int8(round(src[base + i] * id))
            }
            // per-16 sums of the just-stored quants (L1-hot); plain loop — 16 int8 adds is not
            // the kernel's cost, the fp32 read above is
            for (h in range64(2l)) {
                var bs = 0
                let hb = qoff + base + h * 16l
                for (i in range64(16l)) {
                    bs += int(qdst[hb + i])
                }
                bdst[boff + b * 2l + h] = bs
            }
        }
    }
}

//! Pointer core of quantize_q8_0_bs_into (see there); fork-context callers thread raw addresses.
[hint(noalias = src, noalias = qdst, noalias = sdst, noalias = bdst), tuned(fallback = "plain")]
def quantize_q8_0_bs_into_ptr(src : float const?; n : int64; var qdst : int8?; var sdst : float?; var bdst : int?; qoff, soff, boff : int64) {}

//! Q8_K-form activation quantization (kq v2 — the K-quant dot contract): ONE scale per
//! 256-element superblock (sdst) + per-16 quant sums (bdst, 16/superblock) — lets K-quant kernels
//! fold sub-scale/bsums-x-mins per superblock instead of per 32-block. Separate plane from Q8_0.
def quantize_q8_k_into(src : array<float> | #; n : int64; var qdst : array<int8>; var sdst : array<float>; var bdst : array<int>; qoff, soff, boff : int64) {
    assert(n % 256l == 0l, "quantize_q8_k_into requires n to be a multiple of 256")
    quantize_q8_k_into_ptr(unsafe(addr(src[0])), n, unsafe(addr(qdst[0])), unsafe(addr(sdst[0])), unsafe(addr(bdst[0])), qoff, soff, boff)
}

//! Pointer core of quantize_q8_k_into (see there); fork-context callers thread raw addresses.
[hint(noalias = src, noalias = qdst, noalias = sdst, noalias = bdst)]
def quantize_q8_k_into_ptr(src : float const?; n : int64; var qdst : int8?; var sdst : float?; var bdst : int?; qoff, soff, boff : int64) {
    let nsb = n / 256l
    unsafe {
        let p4 = reinterpret<float4 const?>(src)
        for (s in range64(nsb)) {
            let base = s * 256l
            // amax reduction: the same hand-vectorized two-lane shape as the Q8_0 quantizers
            let f4 = base / 4l
            var m0 = abs(p4[f4])
            var m1 = abs(p4[f4 + 1l])
            for (k in range64(1l, 32l)) {
                m0 = max(m0, abs(p4[f4 + 2l * k]))
                m1 = max(m1, abs(p4[f4 + 2l * k + 1l]))
            }
            let m = max(m0, m1)
            let amax = max(max(m.x, m.y), max(m.z, m.w))
            let d = amax / 127.0
            let id = d != 0.0 ? 1.0 / d : 0.0
            sdst[soff + s] = d
            for (i in range64(256l)) {
                qdst[qoff + base + i] = int8(round(src[base + i] * id))
            }
            for (h in range64(16l)) {
                var bs = 0
                let hb = qoff + base + h * 16l
                for (i in range64(16l)) {
                    bs += int(qdst[hb + i])
                }
                bdst[boff + s * 16l + h] = bs
            }
        }
    }
}

//! Dequantize Q8_0 back to fp32 in place: dst[i] = q[i] * scales[i / 32]. The exact
//! reference the dequant-in-dot kernel must reproduce, and the input to the fp32 forward
//! when measuring end-to-end quantization loss. dst must be pre-sized to qt.n.
def dequantize_q8_0(qt : Q8Tensor; var dst : array<float> | #) {
    let nblocks = (qt.n + QK8 - 1l) / QK8
    for (b in range64(nblocks)) {
        let base = b * QK8
        let blen = min(QK8, qt.n - base)
        let d = qt.scales[b]
        for (i in range64(blen)) {
            dst[base + i] = float(qt.q[base + i]) * d
        }
    }
}

//! Quantization-error report between an original tensor and its dequantized approximation.
//! snr_db (signal-to-noise ratio) is the headline number: higher = less loss. Q8 typically
//! lands ~45-50 dB, Q4 ~25-30 dB.
struct QuantStats {
    n : int64
    mean_abs_err : double
    max_abs_err : double
    rms_signal : double
    rms_error : double
    snr_db : double
}

//! Reconstruction error of `approx` vs `orig` over n elements. Accumulates in double so
//! the sums stay accurate across millions of weights.
def quant_error_stats(orig : array<float> | #; approx : array<float> | #; n : int64) : QuantStats {
    var st : QuantStats
    st.n = n
    var sum_abs = 0.0lf
    var max_abs = 0.0lf
    var sum_sig2 = 0.0lf
    var sum_err2 = 0.0lf
    for (i in range64(n)) {
        let s = double(orig[i])
        let e = abs(double(approx[i]) - s)
        sum_abs += e
        max_abs = max(max_abs, e)
        sum_err2 += e * e
        sum_sig2 += s * s
    }
    st.mean_abs_err = sum_abs / double(n)
    st.max_abs_err = max_abs
    st.rms_signal = sqrt(sum_sig2 / double(n))
    st.rms_error = sqrt(sum_err2 / double(n))
    st.snr_db = st.rms_error > 0.0lf ? 20.0lf * log10(st.rms_signal / st.rms_error) : 0.0lf
    return st
}

// ===== batch activation requant (token-major image -> per-row Q8 planes) =====

//! Threaded per-row Q8_0 requant of a token-major activation image (row p at x[p*n..] ->
//! xqb[p*n..]). Feeds matmul_q8q8_batch/group3; `par` gates the thread fan-out (callers own
//! their threshold policy).
def requant_rows_q8(x : array<float>; n, npos : int64; var xqb : array<int8>; var xsb : array<float>; par : bool) {
    unsafe {
        let xp = addr<float const?>(x[0])
        var qp = addr(xqb[0])
        var sp = addr(xsb[0])
        maybe_parallel_for(par, 0, int(npos), get_dispatch_lanes()) $(rb, re) {
            requant_rows_ptr(false, xp, n, qp, sp, null, rb, re)
        }
    }
}

//! rows `rb .. re` of a batch of `n`-wide rows requantized on the calling thread: under `sb` the Q8_K form with its per-16
//! sums into `bp`, else Q8_0 (`bp` unread) - the requants' row loop, which a dispatch stage calls where it runs
def requant_rows_ptr(sb : bool; xp : float const?; n : int64; var qp : int8?; var sp : float?; var bp : int?; rb, re : int) {
    unsafe {
        for (p in range(rb, re)) {
            let pp = int64(p)
            if (sb) {
                quantize_q8_k_into_ptr(xp + pp * n, n, qp, sp, bp, pp * n, pp * (n / 256l), pp * (n / 16l))
            } else {
                quantize_q8_0_into_ptr(xp + pp * n, n, qp, sp, pp * n, pp * (n / 32l))
            }
        }
    }
}

//! `rows` rows of `n` floats into Q8_0's quants and its scales as half floats; `room` has the scales on their way
[mint_only(description = "this quantizes floats into Q8_0 quants and half-float scales")]
def quantize_rows_q8_halves(values : float const?; n, rows : int64; var quants : int8?; var halves : uint16?; @exact_size var room : array<float>) {
    let blocks = rows * n / 32l
    room |> reserve_resize(blocks)
    unsafe {
        var scales = addr(room[0])
        maybe_parallel_for(0, int(rows), lanes_for_work(rows * n, 0)) $(r0, r1) {
            requant_rows_ptr(false, values, n, quants, scales, null, r0, r1)
        }
        cvt_f32_to_f16(halves, addr<float const?>(room[0]), blocks)
    }
}

//! Q8_K-form batch requant (kq v2): per-256 scales + per-16 sums of the per-256-scaled quants.
//! k4-weight batch matmuls and MoE gathers consume these rows.
def requant_rows_q8k_bs(x : array<float>; n, npos : int64; var xqb : array<int8>; var xsb : array<float>; var xbsb : array<int>; par : bool) {
    unsafe {
        let xp = addr<float const?>(x[0])
        var qp = addr(xqb[0])
        var sp = addr(xsb[0])
        var bp = addr(xbsb[0])
        maybe_parallel_for(par, 0, int(npos), get_dispatch_lanes()) $(rb, re) {
            requant_rows_ptr(true, xp, n, qp, sp, bp, rb, re)
        }
    }
}

//! Saturating f32 -> f16 range convert: out-of-range clamps to +-65504, so inf can never enter
//! a downstream GEMM — the f16-plane bake's spelling (`cvt_f32_to_f16` is the raw fast convert).
def cvt_f32_to_f16_sat(var d : uint16?; s : float const?; n : int64) {
    unsafe {
        for (i in range64(n)) {
            d[i] = uint16(f32_to_f16(clamp(s[i], -65504.0, 65504.0)))
        }
    }
}

//! the saturating f16 image of a staged f32 slab, one halfword an element - the halfword twin a device upload takes
def cvt_f32_to_f16_sat_array(src : array<float>) : array<uint16> {
    var @exact_size out : array<uint16>
    out |> reserve_resize(long_length(src))
    if (!empty(src)) {
        unsafe {
            cvt_f32_to_f16_sat(addr(out[0]), addr(src[0]), long_length(src))
        }
    }
    return <- out
}

let Q51_BLOCK = 24l   //! a Q5_1 block's bytes: the scale and the offset as halves, four bytes of fifth bits, sixteen of nibbles

//! where Q5_1 values go: whole blocks, or the q51 member's two planes; a block's codes are 16 bytes of nibbles and 4 of fifth bits
struct Q51Places {
    scales : uint8?
    nibbles : uint8?
    fifths : uint8?
    scale_step : int64
    code_step : int64
}

//! 4-bit affine codes `q` in 32-groups under halves `s` and `b` (bf16 under `bf`) as `blocks` blocks of Q5_1: the scale its d,
//! the bias its m, code j the low nibble of byte j (the first sixteen) or the high nibble of byte j - 16, the fifth bits clear.
//! Returns how many scales and biases a half does not hold, and the most a weight moves for it
[mint_only(description = "this converts 4-bit affine codes in 32-groups into Q5_1 blocks")]
def q51_from_affine4(var places : Q51Places; q, s, b : uint8 const?; blocks : int64; bf : bool) : tuple<lossy : int64; moved : float> {
    var lossy = 0l
    var moved = 0.0
    unsafe {
        for (g in range64(blocks)) {
            var scale = places.scales + g * places.scale_step
            var nibbles = places.nibbles + g * places.code_step
            var fifths = places.fifths + g * places.code_step
            for (plane, src in [0l, 1l], [s, b]) {
                var h = uint(src[g * 2l]) | (uint(src[g * 2l + 1l]) << 8u)
                if (bf) {
                    let x = uint_bits_to_float(h << 16u)
                    h = f32_to_f16(x)
                    let gap = abs(f16_to_f32(h) - x) * (plane == 0l ? 15.0 : 1.0)   //! a scale moves its largest code's weight
                    lossy += gap != 0.0 ? 1l : 0l
                    moved = max(moved, gap)
                }
                scale[plane * 2l] = uint8(h & 0xffu)
                scale[plane * 2l + 1l] = uint8(h >> 8u)
            }
            for (j in range64(4l)) {
                fifths[j] = 0u8
            }
            let c = q + g * 16l
            for (j in range64(16l)) {
                let sh = uint((j & 1l) * 4l)
                nibbles[j] = uint8(((uint(c[j / 2l]) >> sh) & 15u) | (((uint(c[8l + j / 2l]) >> sh) & 15u) << 4u))
            }
        }
    }
    return (lossy = lossy, moved = moved)
}
