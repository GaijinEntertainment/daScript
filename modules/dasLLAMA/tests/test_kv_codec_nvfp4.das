options gen2
options persistent_heap
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_common   // kv_store_row / kv_load_row: the CPU cache's own codec
require dasllama/dasllama_kv_codec   // the nvfp4 codec's kernels under unit test
require dasllama/dasllama_kv_dtype
require daslib/fp4_cvt   // f32_to_ue4m3 / f32_to_e2m1: the nvfp4 encoders the codec and the kernel homes share
require daslib/math_bits   // float_bits_to_uint: a decoded scale compared by its bits
require dasllama/dasllama_gpu_math   // nvfp4kv_quant2, nvfp4kv_scale_half: the decode pair every home's kernels read
require dasllama/dasllama_kqformat   // mx4_lut: the CPU codec's table of doubled e2m1 values
require _compares   // sin_row
require math

//! The nvfp4 K/V codec's CPU units, model-free and never skipping: the scale byte's and the code's encoders against search
//! references, the quantizer's bytes and its dequant, the row reads (`dot_nvfp4kv`, `axpy_nvfp4kv`, `kv_load`), a head slot's
//! store and load at its group offset, and the codec's sizes and spelling.

let private E2M1_MAGS = fixed_array<float>(0.0, 0.5, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0)

def private pow2(k : int) : float {
    var v = 1.0
    for (_ in range(abs(k))) {
        v *= k < 0 ? 0.5 : 2.0
    }
    return v
}

//! An E4M3 byte's value by the format's definition: m x 2^-9 at exponent 0, (8 + m) x 2^(e - 10) above it.
def private e4m3_value(b : int) : float {
    let e = (b >> 3) & 15
    let m = b & 7
    return e == 0 ? float(m) * pow2(-9) : float(8 + m) * pow2(e - 10)
}

//! The finite E4M3 byte nearest `x` by search, a tie to the even byte: the encoder's independent reference.
def private nearest_e4m3(x : float) : int {
    var best = 1
    for (b in range(2, 127)) {
        let err = abs(double(x) - double(e4m3_value(b)))
        let best_err = abs(double(x) - double(e4m3_value(best)))
        if (err < best_err || (err == best_err && (b & 1) == 0)) {
            best = b
        }
    }
    return best
}

//! The e2m1 nibble nearest `y` by search, a tie to the even code, the sign bit `y`'s own.
def private nearest_e2m1(y : float) : uint {
    var best = 0
    for (c in range(1, 8)) {
        let err = abs(abs(y) - E2M1_MAGS[c])
        let best_err = abs(abs(y) - E2M1_MAGS[best])
        if (err < best_err || (err == best_err && (c & 1) == 0)) {
            best = c
        }
    }
    return uint(best) | (y < 0.0 ? 8u : 0u)
}

//! Element `i` of the nvfp4 run at byte `at` of `b`, by the layout: 36-byte groups of 64 elements, nibble `i % 64` of a
//! group's 32 code bytes under its scale byte `32 + i % 64 / 16`.
def private nvfp4_elem(b : array<uint8>; at, i : int64) : float {
    let gb = at + i / 64l * 36l
    let e = i % 64l
    let by = int(b[gb + e / 2l])
    let nib = (e & 1l) == 0l ? (by & 15) : (by >> 4)
    let mag = E2M1_MAGS[nib & 7] * e4m3_value(int(b[gb + 32l + e / 16l]))
    return (nib & 8) != 0 ? -mag : mag
}

[test(description = "`f32_to_ue4m3` is the nearest finite E4M3 byte by search, ties to the even byte, at every code's value, at every midpoint between neighbours and a hair to each side of it, and saturates at 0x7E past 448")]
def test_kv_codec_nvfp4_scale_byte(t : T?) {
    var misses = 0
    var checked = 0
    for (b in range(1, 126)) {
        let lo = e4m3_value(b)
        let mid = 0.5 * (lo + e4m3_value(b + 1))
        for (x in fixed_array(lo, mid, mid * 0.999999, mid * 1.000001, lo * 1.01)) {
            checked++
            if (int(f32_to_ue4m3(x)) != nearest_e4m3(x)) {
                misses++
                t |> failure("x = {x}: byte {int(f32_to_ue4m3(x))}, nearest {nearest_e4m3(x)}")
            }
        }
    }
    t |> equal(misses, 0, "of {checked} values")
    t |> equal(int(f32_to_ue4m3(pow2(-9))), 1, "the floor, 2^-9, is byte 1")
    t |> equal(int(f32_to_ue4m3(448.0)), 126, "448 is the last finite byte, 0x7E")
    for (x in fixed_array(449.0, 464.0, 480.0, 1.0e6, 3.0e38)) {
        t |> equal(int(f32_to_ue4m3(x)), 126, "{x} saturates, never the NaN code")
    }
    t |> success(e4m3_value(56) == 1.0 && e4m3_value(126) == 448.0, "the reference's own values: 0x38 is 1, 0x7E is 448")
}

[test(description = "`f32_to_e2m1` is the nearest e2m1 nibble by search, ties to the even code, at every magnitude, every midpoint and a hair to each side, in both signs; magnitudes past 6 saturate at code 7 and a negative zero keeps its sign bit")]
def test_kv_codec_nvfp4_code(t : T?) {
    var misses = 0
    var checked = 0
    for (c in range(7)) {
        let lo = E2M1_MAGS[c]
        let mid = 0.5 * (lo + E2M1_MAGS[c + 1])
        for (a in fixed_array(lo, mid, mid * 0.999999, mid * 1.000001, E2M1_MAGS[c + 1])) {
            for (y in fixed_array(a, -a)) {
                checked++
                if (f32_to_e2m1(y) != nearest_e2m1(y) && a != 0.0) {
                    misses++
                    t |> failure("y = {y}: code {f32_to_e2m1(y)}, nearest {nearest_e2m1(y)}")
                }
            }
        }
    }
    t |> equal(misses, 0, "of {checked} values")
    t |> equal(f32_to_e2m1(0.25), 0u, "the tie at 0.25 goes to zero, the even code")
    t |> equal(f32_to_e2m1(0.75), 2u, "the tie at 0.75 goes to 1.0")
    t |> equal(f32_to_e2m1(5.0), 6u, "the tie at 5 goes to 4")
    t |> equal(f32_to_e2m1(7.0), 7u, "past 6 saturates")
    t |> equal(f32_to_e2m1(-1.0e9), 15u, "in both signs")
    t |> equal(f32_to_e2m1(0.0), 0u, "zero")
    t |> equal(f32_to_e2m1(-0.0), 8u, "a negative zero keeps its sign bit")
    t |> equal(f32_to_e2m1(-0.1), 8u, "as does a negative that rounds to zero")
}

//! `src`'s nvfp4 bytes by the store's rule over the search references: the scale byte of amax / 6 floored at 2^-9, then each
//! element times the stored scale's reciprocal as a nibble.
def private nvfp4_ref_row(src : array<float>) : array<uint8> {
    var want : array<uint8>
    want |> resize(length(src) / 32 * 18)
    for (sb in range(length(src) / 16)) {
        var amax = 0.0
        for (i in range(16)) {
            amax = max(amax, abs(src[sb * 16 + i]))
        }
        let at = (sb / 4) * 36
        let byte = nearest_e4m3(max(amax * (1.0 / 6.0), pow2(-9)))
        want[at + 32 + (sb & 3)] = uint8(byte)
        let inv = 1.0 / e4m3_value(byte)
        for (k in range(8)) {
            let lo = nearest_e2m1(src[sb * 16 + 2 * k] * inv)
            let hi = nearest_e2m1(src[sb * 16 + 2 * k + 1] * inv)
            want[at + (sb & 3) * 8 + k] = uint8(lo | (hi << 4u))
        }
    }
    return <- want
}

//! the nvfp4 bytes of `src` and their dequant
def private nvfp4_quantized(src : array<float>) : tuple<blk : array<uint8>; dq : array<float>> {
    let n = long_length(src)
    var blk : array<uint8>
    blk |> resize(n / 32l * 18l)
    var dq : array<float>
    dq |> resize(n)
    unsafe {
        quantize_nvfp4kv_row(addr(blk[0]), addr<float const?>(src[0]), n)
        cvt_nvfp4kv_to_f32(addr(dq[0]), addr<uint8 const?>(blk[0]), n)
    }
    return <- (blk <- blk, dq <- dq)
}

//! the elements of `dq` within one of their sub-block's scales of `src`, and the dequant read as the layout's value
def private within_scale_count(src, dq : array<float>; blk : array<uint8>) : tuple<near : int; layout : int> {
    var near = 0
    var layout = 0
    for (i in range64(long_length(src))) {
        let scale = e4m3_value(int(blk[i / 64l * 36l + 32l + i % 64l / 16l]))
        near += abs(src[i] - dq[i]) <= scale ? 1 : 0
        layout += dq[i] == nvfp4_elem(blk, 0l, i) ? 1 : 0
    }
    return (near = near, layout = layout)
}

[test(description = "`quantize_nvfp4kv_row` writes the reference's bytes over four sub-blocks of 16 at different magnitudes; every element reads back within one scale of its source - a source with one element's sign flipped landing outside it - and as the layout's value - a code byte poisoned reading another, the largest of each sub-block lands on code 7, and re-quantizing the dequant is byte-identical")]
def test_kv_codec_nvfp4_roundtrip(t : T?) {
    let n = 64l
    var src <- sin_row(n, 1.75, 0.53, 0.07)
    for (i in range(16, 32)) {
        src[i] *= 37.0
    }
    for (i in range(48, 64)) {
        src[i] *= 0.02
    }
    var q <- nvfp4_quantized(src)
    var want <- nvfp4_ref_row(src)
    var same = true
    for (x, y in q.blk, want) {
        same &&= x == y
    }
    t |> success(same, "the stored bytes are the reference's")
    t |> success(q.blk[32] != q.blk[33] && q.blk[34] != q.blk[35], "the fixture's sub-blocks carry different scales")
    let held = within_scale_count(src, q.dq, q.blk)
    t |> equal(held.near, 64, "every element within one scale of its source")
    t |> equal(held.layout, 64, "every element the layout's value")
    var flipped := src
    flipped[20] = -flipped[20]
    var qf <- nvfp4_quantized(flipped)
    let off = within_scale_count(src, qf.dq, qf.blk)
    t |> equal(off.near, 63, "control: the row with element 20's sign flipped reads back outside one scale of the source there alone")
    var poisoned := q.blk
    poisoned[10] = uint8(uint(poisoned[10]) ^ 0x88u)
    let pois = within_scale_count(src, q.dq, poisoned)
    t |> success(pois.layout < 64, "control: code byte 10's sign bits flipped, the layout reads {64 - pois.layout} elements off the dequant")
    var ok_top = true
    for (sb in range64(n / 16l)) {
        let at = sb / 4l * 36l
        var top = 0
        for (i in range64(16l)) {
            let e = (sb & 3l) * 16l + i
            let by = int(q.blk[at + e / 2l])
            top = max(top, ((e & 1l) == 0l ? by : (by >> 4)) & 7)
        }
        ok_top &&= top == 7
    }
    t |> success(ok_top, "each sub-block's largest element is code 7")
    var q2 <- nvfp4_quantized(q.dq)
    var idem = true
    for (x, y in q.blk, q2.blk) {
        idem &&= x == y
    }
    t |> success(idem, "quantize(dequantize(row)) is byte-identical")
    delete src
    delete q
    delete q2
    delete qf
    delete flipped
    delete poisoned
    delete want
}

[test(description = "An nvfp4 store of an all-zero sub-block writes scale byte 1 and zero nibbles, one of magnitudes past the scale range saturates at byte 0x7E with code 7, a poisoned group (every byte 0xFF) reads NaN, and no stored scale byte is the NaN code")]
def test_kv_codec_nvfp4_edges(t : T?) {
    var src : array<float>
    src |> resize(64)
    for (i in range(16, 32)) {
        src[i] = (i & 1) == 0 ? 1.0e6 : -1.0e6
    }
    var blk : array<uint8>
    blk |> resize(36)
    var dq : array<float>
    dq |> resize(64)
    unsafe {
        quantize_nvfp4kv_row(addr(blk[0]), addr<float const?>(src[0]), 64l)
        cvt_nvfp4kv_to_f32(addr(dq[0]), addr<uint8 const?>(blk[0]), 64l)
    }
    t |> equal(int(blk[32]), 1, "a zero sub-block's scale is the floor's byte")
    t |> equal(int(blk[33]), 126, "a sub-block past the range saturates its scale at 0x7E")
    var zeros = true
    var sat = true
    for (k in range(8)) {
        zeros &&= blk[k] == 0u8
        sat &&= blk[8 + k] == 0xF7u8
    }
    t |> success(zeros, "the zero sub-block's nibbles are zero")
    t |> success(sat, "the saturated one's are +6 and -6")
    t |> success(dq[0] == 0.0 && dq[16] == 2688.0 && dq[17] == -2688.0, "reading back 0 and +-6 x 448")
    for (b in blk) {
        b = 0xFFu8
    }
    unsafe {
        cvt_nvfp4kv_to_f32(addr(dq[0]), addr<uint8 const?>(blk[0]), 64l)
    }
    var all_nan = true
    for (v in dq) {
        all_nan &&= is_nan(v)
    }
    t |> success(all_nan, "a poisoned group reads NaN at every element")
    delete src
    delete blk
    delete dq
}

//! over the nvfp4 row at byte 36 of `row`: `a`'s dot with it, `dst` after the axpy of it at -0.8, and the elements `kv_load`
//! reads as the layout's value in `ref`
def private nvfp4_reads(row, ref : array<uint8>; a, dst0 : array<float>) : tuple<dot : float; dst : array<float>; loads : int> {
    let n = long_length(a)
    var dst := dst0
    var loads = 0
    unsafe {
        let rp = addr<uint8 const?>(row[36])
        for (i in range64(n)) {
            loads += kv_load(reinterpret<NVFP4B const?>(addr<uint8 const?>(row[0])), 36l, i) == nvfp4_elem(ref, 36l, i) ? 1 : 0
        }
        let dot = dot_nvfp4kv(addr<float const?>(a[0]), rp, n)
        axpy_nvfp4kv(addr(dst[0]), rp, -0.8, n)
        return <- (dot = dot, dst <- dst, loads = loads)
    }
}

//! the elements of `dst` past 1e-5 of `dref`, relative to their magnitude floored at 1
def private axpy_misses(dst, dref : array<float>) : int {
    var misses = 0
    for (x, y in dst, dref) {
        misses += abs(x - y) <= 1.0e-5 * max(abs(y), 1.0) ? 0 : 1
    }
    return misses
}

[test(description = "Over an nvfp4 KV row `dot_nvfp4kv` matches the layout's value sum within 1e-4 relative, `axpy_nvfp4kv` adds the scaled row within 1e-5 of one mad an element, and `kv_load` reads each element as the layout's value from a byte offset; the same reads over the row with its first sub-block's scale byte poisoned land outside each bar")]
def test_kv_codec_nvfp4_reads(t : T?) {
    let n = 128l
    var src <- sin_row(n, 2.5, 0.61, 0.23)
    var a <- sin_row(n, 1.0, 0.13, 1.97)
    var row : array<uint8>
    row |> resize(36l + n / 64l * 36l)
    unsafe {
        quantize_nvfp4kv_row(addr(row[36]), addr<float const?>(src[0]), n)
    }
    var dst0 <- [for (i in range64(n)); 1.0 - float(i) * 0.0625]
    var want = 0.0lf
    var dref : array<float>
    dref |> reserve(n)
    for (i in range64(n)) {
        let v = nvfp4_elem(row, 36l, i)
        want += double(a[i]) * double(v)
        dref |> push(mad(-0.8, v, dst0[i]))
    }
    var r <- nvfp4_reads(row, row, a, dst0)
    t |> success(abs(double(r.dot) - want) <= 1.0e-4lf * max(abs(want), 1.0lf), "dot_nvfp4kv {r.dot} against {want}")
    t |> success(abs(want) > 0.5lf, "the fixture's dot is not near zero ({want})")
    t |> equal(r.loads, int(n), "kv_load reads every element of two groups at a byte offset of one group")
    t |> equal(axpy_misses(r.dst, dref), 0, "axpy_nvfp4kv per element")
    var poisoned := row
    poisoned[36 + 32] = uint8(uint(poisoned[36 + 32]) + 8u)
    var p <- nvfp4_reads(poisoned, row, a, dst0)
    t |> success(abs(double(p.dot) - want) > 1.0e-4lf * max(abs(want), 1.0lf), "control: the dot over the poisoned row ({p.dot}) lands outside the bar of {want}")
    t |> success(axpy_misses(p.dst, dref) > 0, "control: the axpy of the poisoned row misses the bar ({axpy_misses(p.dst, dref)} elements)")
    t |> success(p.loads < int(n), "control: kv_load over the poisoned row reads {int(n) - p.loads} elements off the layout's value")
    delete src
    delete a
    delete row
    delete poisoned
    delete dst0
    delete dref
    delete r
    delete p
}

[test(description = "nvfp4 `kv_store_row` and `kv_load_row` land a head-slot partial row at its 36-byte group offset: the slot reads back the quantizer's values - a byte of it poisoned reading others - and the groups around it keep their fill")]
def test_kv_store_row_nvfp4(t : T?) {
    let kv_dim = 192l
    var slab : array<uint8>
    slab |> resize(4l * kv_row_bytes(KVDtype.nvfp4, kv_dim))
    for (b in slab) {
        b = 0xA5u8
    }
    var src <- sin_row(64l, 3.0, 0.37, 0.4)
    var got, want, got_poisoned : array<float>
    got |> resize(64)
    want |> resize(64)
    got_poisoned |> resize(64)
    var blk : array<uint8>
    blk |> resize(36)
    let at = int((2l * kv_dim + 64l) / 64l * 36l)
    unsafe {
        kv_store_row(addr(slab[0]), KVDtype.nvfp4, kv_dim, 2l, 64l, 64l, addr<float const?>(src[0]))
        kv_load_row(addr<uint8 const?>(slab[0]), KVDtype.nvfp4, kv_dim, 2l, 64l, 64l, addr(got[0]))
        quantize_nvfp4kv_row(addr(blk[0]), addr<float const?>(src[0]), 64l)
        cvt_nvfp4kv_to_f32(addr(want[0]), addr<uint8 const?>(blk[0]), 64l)
    }
    var same = true
    for (i in range(36)) {
        same &&= slab[at + i] == blk[i]
    }
    t |> success(same, "the group sits at row 2's second head slot, 36 bytes a 64 elements")
    var kept = true
    for (i in range(length(slab))) {
        kept &&= (i >= at && i < at + 36) || slab[i] == 0xA5u8
    }
    t |> success(kept, "every other byte keeps its fill")
    var read = true
    for (x, y in got, want) {
        read &&= x == y
    }
    t |> success(read, "kv_load_row reads the slot back as the codec's dequant")
    slab[at + 3] = uint8(uint(slab[at + 3]) ^ 0x88u)
    unsafe {
        kv_load_row(addr<uint8 const?>(slab[0]), KVDtype.nvfp4, kv_dim, 2l, 64l, 64l, addr(got_poisoned[0]))
    }
    var differ = 0
    for (x, y in got_poisoned, want) {
        differ += x == y ? 0 : 1
    }
    t |> success(differ > 0, "control: the slot's code byte 3 poisoned, kv_load_row reads {differ} elements off the codec's dequant")
    delete slab
    delete src
    delete got
    delete want
    delete got_poisoned
    delete blk
}

[test(description = "nvfp4 is a block codec of 36-byte groups, 18 bytes a 32 elements, its ordinal past `automatic`'s so stored ordinals keep their codec, and `kv_dtype_named` reads its spelling in any case")]
def test_kv_dtype_nvfp4(t : T?) {
    t |> success(kv_block_codec(KVDtype.nvfp4), "a block codec")
    t |> equal(kv_side_off(KVDtype.nvfp4, 128l), 72l, "128 elements are two groups")
    t |> equal(kv_row_bytes(KVDtype.nvfp4, 256l), 144l, "a 256-wide row is 144 bytes")
    t |> equal(kv_row_units(KVDtype.nvfp4, 256l), 8l, "in eight units")
    t |> equal(kv_unit_bytes(KVDtype.nvfp4), 18l, "of 18 bytes")
    t |> equal(kv_row_bytes(KVDtype.nvfp4, 256l), kv_row_bytes(KVDtype.tq4, 256l), "tq4's bytes")
    t |> success(int(KVDtype.nvfp4) > int(KVDtype.automatic), "appended past automatic")
    t |> equal(int(KVDtype.tq4), 3, "tq4 keeps the ordinal a context file stored")
    t |> equal(kv_dtype_of(int(KVDtype.nvfp4)), KVDtype.nvfp4, "its ordinal names it")
    let named = kv_dtype_named("NVFP4")
    t |> success(named.known && named.dt == KVDtype.nvfp4, "the spelling, any case")
}

[test(description = "The nvfp4 decode pair every home's kernels read, over every input: `nvfp4kv_quant2` reads each of the 16 e2m1 nibbles as the CPU codec's table entry, bits above the nibble ignored, and `nvfp4kv_scale_half` reads each scale byte as half the E4M3 value of its low seven bits bit for bit - the subnormal bytes among them - and both NaN codes as NaN")]
def test_kv_codec_nvfp4_decode_pair(t : T?) {
    let lut = mx4_lut()
    for (n in urange(16u)) {
        t |> equal(nvfp4kv_quant2(n), float(lut[n]), "nibble {n} reads the table's doubled value")
        t |> equal(nvfp4kv_quant2(n | 0xA5F0u), float(lut[n]), "nibble {n} under higher bits reads the same value")
    }
    var subnormal = 0
    var nans = 0
    for (b in urange(256u)) {
        let got = float_bits_to_uint(nvfp4kv_scale_half(b))
        if ((b & 0x7Fu) == 0x7Fu) {
            nans += (got & 0x7F800000u) == 0x7F800000u && (got & 0x7FFFFFu) != 0u ? 1 : 0
            continue
        }
        t |> equal(got, float_bits_to_uint(0.5 * f8_e4m3_f32(b & 0x7Fu)), "scale byte {b} reads half its E4M3 value bit for bit")
        subnormal += (b & 0x7Fu) < 8u ? 1 : 0
    }
    t |> equal(subnormal, 16, "the bytes swept hold every subnormal scale, under both sign bits")
    t |> equal(nans, 2, "both NaN codes read NaN")
}
