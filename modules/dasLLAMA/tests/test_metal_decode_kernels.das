options gen2
options stack = 524288   // every dasLLAMA program root takes this budget
options indenting = 4
options _function_length = 0        // per-kernel gates: fixture + builder dispatch + oracle compare, one flat run each
options _cyclomatic_complexity = 0  // same — the arm ladders follow the kernel's own binding/variant axes
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require dasllama/dasllama_kv_codec  // quantize/cvt q8kv + tq4kv rows, fwht rows, tq4_fill_signs — the codec fixtures + their dequant truth
require dasllama/dasllama_common   // Model: the rope table's rope
require ?das_metal dasllama/dasllama_metal_kernels  // the decode kernel set: the sq_attn family, the fused rope+KV-store family (Apple builds)
require ?das_metal dasllama/dasllama_metal_common   // the pipeline globals the generated builders read
require ?das_metal metal/das_metal_boost  // device/pipeline/buffer plumbing + the leak gate
require ?das_metal _metal_kernel_common   // the MetalCell record, check_buf, the device shell
require _attn_oracle
require _compares   // Bar, Shape: the cells' bars
require _kernel_oracles   // attn_q_val / attn_q_row: the query rows; rope_tab_ref: the engine's table rope by its pairing; the indexer's picks, norm and rope, scores
require math


// The single-query attention kernels vs a direct CPU oracle on synthetic data — the model-less
// unit gate for the shared sq_attn stages (score fill, window mask, both softmax halves, V
// accumulate) and for every call-site fold that surrounds them: attention sinks, the sliding
// window, the split-K partial/combine pair. Seconds per cell, so a stage bug surfaces here
// instead of ten minutes into a model parity arm.
//
// Coverage boundary: this cell exercises the f16 codec, which is the one the shared f16/f32
// generic instantiates twice. The q8_0 and tq4 fill/accumulate stages have their own loads and
// are gated token-for-token by the decode parity arms (arm7-q8kv / arm7b-tq4kv / arm7c-nv4kv).
//
// Skips: without das_metal in the build or a Metal device every cell skips; the QSA indexer's matrix-unit score cells
// skip by name on a box whose toolchain has no Metal-4 tensor ops (`tensor_pso_or_skip`), and a far cell skips by name where the
// device makes no buffer of its planes' length or cannot hold them all (`far_room`, `cell_record`).

let HS = 64                             // head_size == threads per group; epl = HS/32 = 2
let N_HEADS = 4
let KV_MUL = 2                          // 2 kv heads
let KV_DIM = (N_HEADS / KV_MUL) * HS
let QD = N_HEADS * HS
let NBLK = KV_DIM / 32                  // q8/tq4 blocks per KV row
let CHUNK = 64                          // the split-K chunk height the part kernels hardcode
let private FAR_ROW_BLOCKS = 4_194_304     //! a far layer's row stride in 32-element blocks under a block codec (`FAR_KV_ELEMS` in elements): its rows pass 4 GiB by row 31 under q8, by row 57 under tq4 and nv4
let private FAR_ROWS = 100                 //! the keys a far one-stream cell holds: the later of them past what 32 bits reach
let private FAR_NEAR_ROWS = 30             //! ... and the first of them, which a 32-bit offset still reaches under either stride

let private BAR_ATTN = Bar(rel = 2e-3, poison_scaled = true)   //! reduction-order noise against the f16-exact fixture and the dequant truth; the poisoned last element moves 0.5 of its magnitude floored at 1

// K/V hold f16-exact small values so the oracle sees the same numbers the kernel loads
def private kv_at(j, d : int) : float => float((j * 7 + d * 3) % 9 - 4) * 0.25

//! every head's attention row at the test shape, K and V both the one slab the gates bind twice; `window` > 0 starts the keys at cnt - window
def private f16_oracle_all(cnt : int; scale, softcap : float; hass : bool; sink : float; window : int) : array<float> {
    let wstart = window > 0 && cnt > window ? cnt - window : 0
    var inscope kv : array<float>
    kv |> resize(cnt * KV_DIM)
    for (j in range(cnt)) {
        for (d in range(KV_DIM)) {
            kv[j * KV_DIM + d] = kv_at(j, d)
        }
    }
    var inscope q <- attn_q_row(QD)
    var want : array<float>
    want |> resize(QD)
    for (h in range(N_HEADS)) {
        attn_row_oracle(q, h * HS, kv, 0, kv, 0, KV_DIM, h, HS, KV_MUL, cnt, scale, want, h * HS, wstart, softcap, hass, sink)
    }
    return <- want
}

//! the gated arm's expectation: `want` under the gates, which must move most of it past the bar
def private gate_want(t : T?; tag : string; var want : array<float>; gate : array<float>) {
    var inscope ungated := want
    gate_rows(want, gate)
    t |> success(check_count(want, ungated, BAR_ATTN) * 2 > length(want), "decode {tag}: the gate moves most of the row past the bar (the gated compare has teeth)")
}

// the single-threadgroup form: one dispatch, the whole context in one pass
def private sq_single_gate(t : T?; var dev, queue; tag : string; cnt : int; softcap : float; hass : bool; gated : bool = false; far : bool = false) {
    let far_stride = uint64(FAR_KV_ELEMS) * 2ul
    return if (far && !far_room(t, dev, tag, [uint64(cnt) * far_stride]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_attn16_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, "{tag} sq_attn16", pso, err))
        let scale = 1.0 / sqrt(float(HS))
        let sink_v = 0.375
        var inscope kc <- kv_f16(cnt)
        var inscope gate <- attn_gate_row(QD)
        let bk = far ? (mc |> in_strided(kc, cnt, far_stride)) : (mc |> in_plain(kc))
        let bv = bk            // V reads the same slab — the oracle mirrors that
        let bq = gated ? (mc |> in_(q_gate_plane(attn_q_row(QD), gate, HS))) : (mc |> in_(attn_q_row(QD)))
        let by = mc |> out_words(QD, -1000.0)
        let bsink = mc |> in_(plane_of(N_HEADS, sink_v))
        var ka = SqAttnArgs(cnt = uint(cnt), kstride = uint(far ? FAR_KV_ELEMS : KV_DIM), nheads = uint(N_HEADS),
            kv_mul = uint(KV_MUL), hs = uint(HS), scale = scale, softcap = softcap,
            hass = hass ? 1u : 0u, qhs = gated ? uint(2 * HS) : 0u, gated = gated ? 1u : 0u)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bk], 0ul, mc.buf[bv], 0ul, mc.buf[bq], mc.buf[by], ka, mc.buf[bsink], int64(N_HEADS), int64(HS))
            }
        }
        return if (!ran)
        var inscope want <- f16_oracle_all(cnt, scale, softcap, hass, sink_v, 0)
        if (gated) {
            gate_want(t, tag, want, gate)
        }
        check_buf(t, "decode {tag}", mc.buf[by], want, BAR_ATTN, Shape(row_width = HS))
        if (far) {
            var inscope kf <- [for (h in kc); float(h)]
            near_rows_control(t, "decode {tag}", kf, kf, attn_q_row(QD), scale, softcap, hass, sink_v, 0, want)
        }
    }
}

// the split-K pair: one threadgroup per (head, chunk) writes an unnormalized partial, the comb
// kernel rescales across chunks. `window` > 0 also exercises the chunk mask + the chlo skip.
def private sq_part_gate(t : T?; var dev, queue; tag : string; cnt, window : int; gated : bool = false; far : bool = false) {
    let far_stride = uint64(FAR_KV_ELEMS) * 2ul
    return if (far && !far_room(t, dev, tag, [uint64(cnt) * far_stride]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sp = stamp_of(@@enc_attnp16_c)
        let sc = stamp_of(@@enc_attncomb_c)
        var pso_p = mc |> keep_stamp(sp, err)
        let part_ok = pso_ok(t, "{tag} part16", pso_p, err)
        var pso_c = mc |> keep_stamp(sc, err)
        return if (!pso_ok(t, "{tag} comb", pso_c, err) || !part_ok)
        let scale = 1.0 / sqrt(float(HS))
        let nchunks = (cnt + CHUNK - 1) / CHUNK
        let wstart = window > 0 && cnt > window ? cnt - window : 0
        let chlo = wstart / CHUNK             // the driver's first live chunk
        var inscope kc <- kv_f16(cnt)
        var inscope gate <- attn_gate_row(QD)
        let bk = far ? (mc |> in_strided(kc, cnt, far_stride)) : (mc |> in_plain(kc))
        let bv = bk
        let bq = gated ? (mc |> in_(q_gate_plane(attn_q_row(QD), gate, HS))) : (mc |> in_(attn_q_row(QD)))
        let bpart = mc |> out_words(N_HEADS * nchunks * (HS + 2), -1000.0)
        let by = mc |> out_words(QD, -1000.0)
        let bsink = mc |> in_(plane_of(N_HEADS, 0.0))
        var kap = SqAttnPartArgs(cnt = uint(cnt), kstride = uint(far ? FAR_KV_ELEMS : KV_DIM), nheads = uint(N_HEADS),
            kv_mul = uint(KV_MUL), hs = uint(HS), scale = scale, nchunks = uint(nchunks),
            softcap = 0.0, window = uint(window), qhs = gated ? uint(2 * HS) : 0u, gated = gated ? 1u : 0u)
        var kac = SqAttnCombArgs(nch = uint(nchunks), nheads = uint(N_HEADS), hs = uint(HS),
            chlo = uint(chlo), hass = 0u)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(sp, pso_p) {
                invoke(sp.enc, enc, mc.buf[bk], 0ul, mc.buf[bv], 0ul, mc.buf[bq], mc.buf[bpart], kap, int64(N_HEADS * nchunks), int64(HS))
            }
            stamp_run(sc, pso_c) {
                invoke(sc.enc, enc, mc.buf[bpart], mc.buf[by], kac, mc.buf[bsink], int64(N_HEADS), int64(HS))
            }
        }
        return if (!ran)
        var inscope want <- f16_oracle_all(cnt, scale, 0.0, false, 0.0, window)
        if (gated) {
            gate_want(t, tag, want, gate)
        }
        check_buf(t, "decode {tag}", mc.buf[by], want, BAR_ATTN, Shape(row_width = HS))
        if (far) {
            var inscope kf <- [for (h in kc); float(h)]
            near_rows_control(t, "decode {tag}", kf, kf, attn_q_row(QD), scale, 0.0, false, 0.0, window, want)
        }
    }
}

[test(description = "The Metal f16 single-query attention kernels, single-threadgroup and split-K with combine, match a CPU attention oracle within 2e-3 under plain, softcap, sink, sliding-window and gated-q variants")]
def test_metal_sq_attn_kernels(t : T?) {
    t |> run("single-query attention kernels == CPU attention oracle (sinks, softcap, split-K, window)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_gate(t) $(var dev : MetalDevice?; var queue : MetalCommandQueue?) {
                sq_single_gate(t, dev, queue, "plain", 40, 0.0, false)
                sq_single_gate(t, dev, queue, "softcap", 40, 30.0, false)
                sq_single_gate(t, dev, queue, "sink", 40, 0.0, true)
                sq_part_gate(t, dev, queue, "splitk", 100, 0)
                sq_part_gate(t, dev, queue, "window", 100, 48)
                sq_single_gate(t, dev, queue, "gated sink", 40, 0.0, true, true)
                sq_part_gate(t, dev, queue, "gated window", 100, 48, true)
                sq_single_gate(t, dev, queue, "far", FAR_ROWS, 0.0, false, far = true)
                sq_part_gate(t, dev, queue, "far splitk", FAR_ROWS, 0, far = true)
            }
        } else {
            t |> skip("das_metal is not built on this platform; attention kernel checks skipped")
        }
    }
}

def private kv_f16(cnt : int) : array<float16> {
    var kv : array<float16>
    kv |> resize(cnt * KV_DIM)
    for (j in range(cnt)) {
        for (d in range(KV_DIM)) {
            kv[j * KV_DIM + d] = float16(kv_at(j, d))
        }
    }
    return <- kv
}


// The single-query attention codec twins (f32 / q8_0 / tq4, single-tg + split-K + comb) vs a
// direct CPU attention oracle. The KV fixtures quantize synthetic f32 rows through the SHIPPED
// codec stores (quantize_q8kv_row / quantize_tq4kv_row) and the oracle attends over the
// DEQUANTIZED values (cvt_*_to_f32) — exactly the numbers the kernel's stream dequant loads,
// so only reduction-order noise separates the sides (the shared 2e-3 bar). Covers per twin:
// sinks, softcap, the sliding window + chlo chunk skip. The f16 single-query cell above owns the f16
// twins these mirror. Without das_metal in the build, or with no Metal device, every check skips.

// synthetic pre-quant K/V rows
def private kv_val(j, d : int) : float => float((j * 7 + d * 3) % 9 - 4) * 0.25 + 0.03 * float((j + d) % 5)

//! every head's attention row into want[obase + h * HS]: kvbase/qbase place the row inside batch-shared planes; window > 0 starts the keys at cnt - window
def private oracle_all(kdeq, vdeq : array<float>; kvbase : int; q : array<float>; qbase, cnt : int;
                       scale, softcap : float; hass : bool; sink : float; window : int; var want : array<float>; obase : int) {
    let wstart = window > 0 && cnt > window ? cnt - window : 0
    for (h in range(N_HEADS)) {
        attn_row_oracle(q, qbase + h * HS, kdeq, kvbase, vdeq, kvbase, KV_DIM, h, HS, KV_MUL, cnt, scale, want, obase + h * HS,
            wstart, softcap, hass, sink)
    }
}

//! a far one-stream cell's control: the attention over its first `FAR_NEAR_ROWS` keys alone - the rows a 32-bit offset still
//! reaches - outside the bar of the whole row `want`
def private near_rows_control(t : T?; tag : string; k, v, q : array<float>; scale, softcap : float; hass : bool; sink : float; window : int;
                              want : array<float>) {
    var inscope near : array<float>
    near |> resize(QD)
    oracle_all(k, v, 0, q, 0, FAR_NEAR_ROWS, scale, softcap, hass, sink, window, near, 0)
    check_exceeds(t, "{tag}: the attention over the near rows alone (the far rows' control)", near, want, BAR_ATTN)
}

// Build one codec's K or V fixture: the pre-quant floats, the quantized slab bytes (empty for
// f32), and the dequantized truth the oracle attends over.
//! the K/V codec a fixture's `codec` key names: the engine's own codec calls take it from here
def private codec_dtype(codec : string) : KVDtype {
    return KVDtype.q8_0 if (codec == "q8")
    return KVDtype.tq4 if (codec == "tq4")
    return KVDtype.nvfp4 if (codec == "nv4")
    return codec == "f32" ? KVDtype.f32 : KVDtype.f16
}

//! a fixture's block codecs: their arenas are bytes, their route bases byte offsets
def private block_codec(codec : string) : bool => kv_block_codec(codec_dtype(codec))

//! `raw`'s `n` floats at `ro` quantized under block `codec` into `slab` at byte `sb`, their dequantized floats into `deq` at `dq`
def private codec_quant_row(codec : string; var slab : array<uint8>; sb : int; var deq : array<float>; dq : int; raw : array<float>; ro : int;
                            n : int = KV_DIM) {
    unsafe {
        kv_store_row(addr(slab[sb]), codec_dtype(codec), int64(n), 0l, 0l, int64(n), addr<float const?>(raw[ro]))
        kv_load_row(addr<uint8 const?>(slab[sb]), codec_dtype(codec), int64(n), 0l, 0l, int64(n), addr(deq[dq]))
    }
}

//! a block codec's bytes a 32-element block
def private codec_block_bytes(codec : string) : int => int(kv_row_bytes(codec_dtype(codec), 32l))

def private codec_rows(codec : string; seed, cnt : int; var slab : array<uint8>; var deq : array<float>) {
    var raw : array<float>
    raw |> resize(cnt * KV_DIM)
    for (j in range(cnt)) {
        for (d in range(KV_DIM)) {
            raw[j * KV_DIM + d] = kv_val(j * 3 + seed, d)
        }
    }
    if (codec == "f32") {
        deq <- raw   // nolint:PERF030 — every call site passes a fresh empty local
        return
    }
    let rowb = NBLK * codec_block_bytes(codec)
    slab |> resize(cnt * rowb)
    deq |> resize(cnt * KV_DIM)
    for (j in range(cnt)) {
        codec_quant_row(codec, slab, j * rowb, deq, j * KV_DIM, raw, j * KV_DIM)
    }
    delete raw
}

//! a far one-stream cell's row stride under `codec`: its units a row (`kstride`) and its bytes
def private far_row_units(codec : string) : int => codec == "f32" ? FAR_KV_ELEMS : FAR_ROW_BLOCKS

def private far_row_bytes(codec : string) : uint64
    => codec == "f32" ? uint64(FAR_KV_ELEMS) * 4ul : uint64(FAR_ROW_BLOCKS) * uint64(codec_block_bytes(codec))

//! the K or V rows of a one-stream codec cell as its read plane; under `far` a row a far stride apart
def private codec_plane(var mc; codec : string; slab : array<uint8>; deq : array<float>; cnt : int; far : bool) : int {
    if (far) {
        return codec == "f32" ? (mc |> in_strided(deq, cnt, far_row_bytes(codec))) : (mc |> in_strided(slab, cnt, far_row_bytes(codec)))
    }
    return codec == "f32" ? (mc |> in_(deq)) : (mc |> in_plain(slab))
}

// the single-threadgroup codec twins: one dispatch, the whole context in one pass
def private sq_codec_single_gate(t : T?; var dev, queue; codec : string; cnt : int; softcap : float; hass : bool; gated : bool = false; far : bool = false) {
    let tag = "sq_attn_{codec} cnt={cnt} softcap={softcap} sink={hass} gated={gated}{far ? " far" : ""}"
    return if (far && !far_room(t, dev, tag, [uint64(cnt) * far_row_bytes(codec), uint64(cnt) * far_row_bytes(codec)]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let quant = codec != "f32"
        let sp = stamp_of(@@enc_attn32_c)
        let sq = codec == "q8" ? stamp_of(@@enc_attn_q8_c) : (codec == "nv4" ? stamp_of(@@enc_attn_nv4_c) : stamp_of(@@enc_attn_tq4_c))
        var pso = quant ? (mc |> keep_stamp(sq, err)) : (mc |> keep_stamp(sp, err))
        return if (!pso_ok(t, tag, pso, err))
        var inscope kslab, vslab : array<uint8>
        var inscope kdeq, vdeq : array<float>
        codec_rows(codec, 1, cnt, kslab, kdeq)
        codec_rows(codec, 2, cnt, vslab, vdeq)
        var inscope q <- attn_q_row(QD)
        if (softcap > 0.0) {
            // softcap must be OBSERVABLE: at the base fixture's |raw| <= 0.07 the tanh is identity
            // to 1e-8 and the arm passes with the branch deleted. x300 puts |raw| ~ 21, moving the
            // compared output by 1.4e-2 (measured) against the shared 2e-3 bar.
            for (qv in q) {
                qv *= 300.0
            }
        }
        let sink_v = 0.375
        let scale = 1.0 / sqrt(float(HS))
        var inscope want : array<float>
        want |> resize(QD)
        oracle_all(kdeq, vdeq, 0, q, 0, cnt, scale, softcap, hass, sink_v, 0, want, 0)
        let bk = mc |> codec_plane(codec, kslab, kdeq, cnt, far)
        let bv = mc |> codec_plane(codec, vslab, vdeq, cnt, far)
        let bq = gated ? (mc |> in_(gated_batch(t, tag, q, 1, QD, QD, HS, QD, want))) : (mc |> in_(q))
        let by = mc |> out_words(QD, -1000.0)
        let bsink = mc |> in_(plane_of(N_HEADS, sink_v))
        var ka = SqAttnArgs(cnt = uint(cnt), kstride = uint(far ? far_row_units(codec) : (codec == "f32" ? KV_DIM : NBLK)),
            nheads = uint(N_HEADS), kv_mul = uint(KV_MUL), hs = uint(HS), scale = scale,
            softcap = softcap, hass = hass ? 1u : 0u, qhs = gated ? uint(2 * HS) : 0u, gated = gated ? 1u : 0u)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let (k, v, qp, y, s) = (mc.buf[bk], mc.buf[bv], mc.buf[bq], mc.buf[by], mc.buf[bsink])
            if (quant) {
                stamp_run(sq, pso) {
                    invoke(sq.enc, enc, k, 0ul, k, v, 0ul, v, qp, y, ka, s, int64(N_HEADS), int64(HS))
                }
            } else {
                stamp_run(sp, pso) {
                    invoke(sp.enc, enc, k, 0ul, v, 0ul, qp, y, ka, s, int64(N_HEADS), int64(HS))
                }
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_ATTN, Shape(row_width = HS))
        if (far) {
            near_rows_control(t, tag, kdeq, vdeq, q, scale, softcap, hass, sink_v, 0, want)
        }
    }
}

// the split-K pair: codec part kernel writes unnormalized chunk partials, the dtype-agnostic
// comb rescales across chunks; window > 0 also exercises the chunk mask + the chlo skip
def private sq_codec_part_gate(t : T?; var dev, queue; codec : string; cnt, window : int; gated : bool = false; far : bool = false) {
    let tag = "sq_attn_part_{codec} cnt={cnt} window={window} gated={gated}{far ? " far" : ""}"
    return if (far && !far_room(t, dev, tag, [uint64(cnt) * far_row_bytes(codec), uint64(cnt) * far_row_bytes(codec)]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let quant = codec != "f32"
        let sp = stamp_of(@@enc_attnp32_c)
        let sq = codec == "q8" ? stamp_of(@@enc_attnp_q8_c) : (codec == "nv4" ? stamp_of(@@enc_attnp_nv4_c) : stamp_of(@@enc_attnp_tq4_c))
        let sc = stamp_of(@@enc_attncomb_c)
        var pso_p = quant ? (mc |> keep_stamp(sq, err)) : (mc |> keep_stamp(sp, err))
        let part_ok = pso_ok(t, "{tag} part", pso_p, err)
        var pso_c = mc |> keep_stamp(sc, err)
        return if (!pso_ok(t, "{tag} comb", pso_c, err) || !part_ok)
        var inscope kslab, vslab : array<uint8>
        var inscope kdeq, vdeq : array<float>
        codec_rows(codec, 1, cnt, kslab, kdeq)
        codec_rows(codec, 2, cnt, vslab, vdeq)
        var inscope q <- attn_q_row(QD)
        let scale = 1.0 / sqrt(float(HS))
        let nchunks = (cnt + CHUNK - 1) / CHUNK
        let wstart = window > 0 && cnt > window ? cnt - window : 0
        let chlo = wstart / CHUNK
        var inscope want : array<float>
        want |> resize(QD)
        oracle_all(kdeq, vdeq, 0, q, 0, cnt, scale, 0.0, false, 0.0, window, want, 0)
        let bk = mc |> codec_plane(codec, kslab, kdeq, cnt, far)
        let bv = mc |> codec_plane(codec, vslab, vdeq, cnt, far)
        let bq = gated ? (mc |> in_(gated_batch(t, tag, q, 1, QD, QD, HS, QD, want))) : (mc |> in_(q))
        let bpart = mc |> out_words(N_HEADS * nchunks * (HS + 2), -1000.0)
        let by = mc |> out_words(QD, -1000.0)
        let bsink = mc |> in_(plane_of(N_HEADS, 0.0))
        var kap = SqAttnPartArgs(cnt = uint(cnt), kstride = uint(far ? far_row_units(codec) : (codec == "f32" ? KV_DIM : NBLK)),
            nheads = uint(N_HEADS), kv_mul = uint(KV_MUL), hs = uint(HS), scale = scale,
            nchunks = uint(nchunks), softcap = 0.0, window = uint(window), qhs = gated ? uint(2 * HS) : 0u, gated = gated ? 1u : 0u)
        var kac = SqAttnCombArgs(nch = uint(nchunks), nheads = uint(N_HEADS), hs = uint(HS),
            chlo = uint(chlo), hass = 0u)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let (k, v, qp, p) = (mc.buf[bk], mc.buf[bv], mc.buf[bq], mc.buf[bpart])
            let ntg = int64(N_HEADS * nchunks)
            if (quant) {
                stamp_run(sq, pso_p) {
                    invoke(sq.enc, enc, k, 0ul, k, v, 0ul, v, qp, p, kap, ntg, int64(HS))
                }
            } else {
                stamp_run(sp, pso_p) {
                    invoke(sp.enc, enc, k, 0ul, v, 0ul, qp, p, kap, ntg, int64(HS))
                }
            }
            stamp_run(sc, pso_c) {
                invoke(sc.enc, enc, p, mc.buf[by], kac, mc.buf[bsink], int64(N_HEADS), int64(HS))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_ATTN, Shape(row_width = HS))
        if (far) {
            near_rows_control(t, tag, kdeq, vdeq, q, scale, 0.0, false, 0.0, window, want)
        }
    }
}


// Per-row fixture into shared K/V arenas: quantized (or f16/f32) rows at the table's bases,
// dequant truth flattened at deq row offsets (roff[r] element base).
struct private BatchAttnFix {
    kslab : array<uint8>        // q8/tq4 K arena bytes (empty otherwise)
    vslab : array<uint8>
    kh : array<float16>         // f16 arenas (empty otherwise)
    vh : array<float16>
    kf : array<float>           // f32 arenas (empty otherwise)
    vf : array<float>
    kdeq : array<float>         // [sum cnt x KV_DIM] dequant truth
    vdeq : array<float>
    roff : array<int>           // per-row element base into kdeq/vdeq
    rt : array<uint4>
    q : array<float>            // [B x qstride] fused rows (q region at h*HS)
}

let private B_LAY = 1
let private B_LAYSTRIDE = 4000      // element arenas (f16/f32)
let private B_LAYSTRIDE_B = 2048    // byte arenas (q8/tq4)

//! A far slice: `FAR_LAY` units of layer prefix a row over `FAR_CAP` rows put the layer's base `FAR_BIND`, 4 MiB past 2^32, of the plane's
//! unit - its elements, or its bytes under a block codec - so a base taken in 32 bits lands 4 MiB into the plane, on rows no
//! cell wrote
let private FAR_LAY = 65536
let private FAR_CAP = int(FAR_BIND / uint64(FAR_LAY))
let private FAR_PLANE_SLACK = 16_777_216ul   //! past a far cell's shift: more than any fixture's own planes

//! the bytes a fixture's route base counts in under `codec`: an element, or a byte under a block codec
def private codec_unit(codec : string) : int => codec == "f32" ? 4 : codec == "f16" ? 2 : 1

//! the layer prefix a cell's kernels take: the fixture's, the far slice's, or none where the far base rides the ring prefix
def private slice_lay(far : bool; ring : bool = false) : uint => far ? (ring ? 0u : uint(FAR_LAY)) : uint(B_LAY)

//! the ring prefix a cell's kernels take: the far slice's whole base where `ring` carries it (`lay` 0, the prefix past 2^32), else none
def private slice_layr(far, ring : bool) : uint64 => far && ring ? uint64(FAR_LAY) * uint64(FAR_CAP) : 0ul

//! the bytes a far cell's planes sit past the fixture's own layout, whose layer base is `near` units of `unit` bytes
def private far_shift(unit, near : int) : uint64 => (FAR_BIND - uint64(near)) * uint64(unit)

def private batch_far_shift(codec : string) : uint64
    => far_shift(codec_unit(codec), B_LAY * (block_codec(codec) ? B_LAYSTRIDE_B : B_LAYSTRIDE))

//! a fixture's route rows - its bases in `unit` bytes, as its oracle reads them - as the kernels read them: every base a route
//! entry (`route_entry`), a count of the steps a kernel moves its arena planes by; `unit` untyped: the Apple half alone instantiates it
//! `reach` a row's sliding-window end where it falls short of its keys, a row at a time from the first (0: its key count)
def private route_rows(rt : array<uint4>; unit; far : bool = false; reach : array<int> = array<int>()) : array<uint64> {
    var inscope at <- [for (r, i in rt, count()); RouteAt(koff = uint64(r.x) * uint64(unit), voff = uint64(r.y) * uint64(unit),
        cap = int64(far ? FAR_CAP : int(r.z)), cnt = int64(r.w), reach = i < length(reach) ? int64(reach[i]) : 0l)]
    return <- route_table(at)
}

def private build_batch_fix(codec : string; cnts : array<int>; qstride : int; var fx : BatchAttnFix) {
    let nb2 = length(cnts)
    let rowb = NBLK * codec_block_bytes(codec)
    // row spacing must clear the deepest slab: cnt <= 200 rows x KV_DIM elems (or rowb bytes)
    var easz = 90000
    for (r in range(nb2)) {
        easz = max(easz, 512 + r * 27008 + 304 + (B_LAY + 1) * B_LAYSTRIDE + cnts[r] * KV_DIM)
    }
    let basz = 92160
    if (codec == "f16") {
        fx.kh |> resize(easz)
        fx.vh |> resize(easz)
    } elif (codec == "f32") {
        fx.kf |> resize(easz)
        fx.vf |> resize(easz)
    } else {
        fx.kslab |> resize(basz)
        fx.vslab |> resize(basz)
    }
    fx.rt |> resize(nb2)
    fx.roff |> resize(nb2)
    var total = 0
    for (r in range(nb2)) {
        fx.roff[r] = total * KV_DIM
        total += cnts[r]
    }
    fx.kdeq |> resize(total * KV_DIM)
    fx.vdeq |> resize(total * KV_DIM)
    fx.q |> resize(nb2 * qstride)
    for (i in range(nb2 * qstride)) {
        fx.q[i] = attn_q_val(i % (QD + 13))
    }
    var raw : array<float>
    raw |> resize(KV_DIM)
    unsafe {
        for (r in range(nb2)) {
            let ebase = 512 + r * 27008   //! every base on a route step: 32 bytes, in halves, floats or bytes
            let bbase = 512 + r * 30016
            let blocks = block_codec(codec)
            fx.rt[r] = uint4(uint(blocks ? bbase : ebase), uint((blocks ? bbase : ebase) + (blocks ? 0 : 304)),
                uint(blocks ? B_LAYSTRIDE_B : B_LAYSTRIDE), uint(cnts[r]))
            let kb0 = int(fx.rt[r].x) + B_LAY * int(fx.rt[r].z)
            let vb0 = int(fx.rt[r].y) + B_LAY * int(fx.rt[r].z)
            for (j in range(cnts[r])) {
                for (side in range(2)) {
                    for (d in range(KV_DIM)) {
                        //! the values repeat every 45 keys: a V row past 8192 keys is lifted, so a walk that drops the deep keys shows
                        raw[d] = kv_val(j * 3 + r * 7 + side * 11, d) + (side == 1 ? float(j / 8192) * 8.0 : 0.0)
                    }
                    let dq = fx.roff[r] + j * KV_DIM
                    if (codec == "f16") {
                        for (d in range(KV_DIM)) {
                            let hv = float16(raw[d])
                            if (side == 0) {
                                fx.kh[kb0 + j * KV_DIM + d] = hv
                                fx.kdeq[dq + d] = float(hv)
                            } else {
                                fx.vh[vb0 + j * KV_DIM + d] = hv
                                fx.vdeq[dq + d] = float(hv)
                            }
                        }
                    } elif (codec == "f32") {
                        for (d in range(KV_DIM)) {
                            if (side == 0) {
                                fx.kf[kb0 + j * KV_DIM + d] = raw[d]
                                fx.kdeq[dq + d] = raw[d]
                            } else {
                                fx.vf[vb0 + j * KV_DIM + d] = raw[d]
                                fx.vdeq[dq + d] = raw[d]
                            }
                        }
                    } elif (side == 0) {
                        codec_quant_row(codec, fx.kslab, kb0 + j * rowb, fx.kdeq, dq, raw, 0)
                    } else {
                        codec_quant_row(codec, fx.vslab, vb0 + j * rowb, fx.vdeq, dq, raw, 0)
                    }
                }
            }
        }
    }
    delete raw
}

def private batch_want(fx : BatchAttnFix; cnts : array<int>; qstride : int; scale, softcap : float; hass : bool; sink : float; window : int) : array<float> {
    let nb2 = length(cnts)
    var want : array<float>
    want |> resize(nb2 * QD)
    for (r in range(nb2)) {
        oracle_all(fx.kdeq, fx.vdeq, fx.roff[r], fx.q, r * qstride, cnts[r], scale, softcap, hass, sink, window, want, r * QD)
    }
    return <- want
}

//! the fixture's K and V arenas as the cell's two read planes: the codec's slab bytes, halves or floats; under `far` each
//! behind the far slice's bytes
def private kv_planes(var mc; codec : string; fx : BatchAttnFix; far : bool = false) : int2 {
    let shift = far ? batch_far_shift(codec) : 0ul
    if (block_codec(codec)) {
        return int2(mc |> row_in(fx.kslab, shift), mc |> row_in(fx.vslab, shift))
    } elif (codec == "f16") {
        return int2(mc |> row_in(fx.kh, shift), mc |> row_in(fx.vh, shift))
    }
    return int2(mc |> row_in(fx.kf, shift), mc |> row_in(fx.vf, shift))
}

//! the gated arm over `nrows` query rows `qstride` apart: their `qd` q elements as a [q | gate] plane, rows 2 qd apart, and
//! the oracle rows (`wstride` apart) under the same gates, the gate asserted to move them past the bar
def private gated_batch(t : T?; tag : string; q : array<float>; nrows, qstride, qd, hs, wstride : int; var want : array<float>) : array<float> {
    var inscope qs <- [for (k in range(nrows * qd)); q[(k / qd) * qstride + k % qd]]
    var inscope gate <- attn_gate_row(nrows * qd)
    var inscope gw <- gated_rows([for (k in range(nrows * qd)); want[(k / qd) * wstride + k % qd]], gate)
    var inscope ungated := want
    for (k in range(nrows * qd)) {
        want[(k / qd) * wstride + k % qd] = gw[k]
    }
    t |> success(check_count(want, ungated, BAR_ATTN) * 2 > nrows * qd, "{tag}: the gate moves most of the rows past the bar (the gated compare has teeth)")
    return <- q_gate_plane(qs, gate, hs)
}

//! The batched stream stamp over the fused gate's fixture, routes and oracle rows: the other form of the same attention at
//! the gate's head, so a block codec's score and accumulate stages run their wide-head arms (a lane holds `hs / 32` elements);
//! `mc` untyped: the Apple half alone instantiates it
def private sq_d_stream_leg(t : T?; var mc; tag, codec : string; kv : int2; bq, brt, bsink : int; rtoff : uint64;
                            want : array<float>; nb2, nheads, kvmul, hs, kstride, qstride : int; scale, softcap : float; sinks : bool;
                            far : bool = false; ring : bool = false) {
    var err : string
    let quant = block_codec(codec)
    let sp = codec == "f16" ? stamp_of(@@enc_attnb16_c) : stamp_of(@@enc_attnb32_c)
    let sq = codec == "q8" ? stamp_of(@@enc_attnb_q8_c) : (codec == "nv4" ? stamp_of(@@enc_attnb_nv4_c) : stamp_of(@@enc_attnb_tq4_c))
    var pso = quant ? (mc |> keep_stamp(sq, err)) : (mc |> keep_stamp(sp, err))
    return if (!pso_ok(t, "{tag} stream", pso, err))
    let by = mc |> out_words(nb2 * nheads * hs, -1000.0)
    var ka = SqAttnBArgs(lay = slice_lay(far, ring), layr = slice_layr(far, ring), kstride = uint(kstride), nheads = uint(nheads), kv_mul = uint(kvmul), hs = uint(hs), scale = scale,
        qstride = uint(qstride), softcap = softcap, hass = sinks ? 1u : 0u, qhs = 0u, gated = 0u)
    let ran = mc |> cell_record(t, "{tag} stream") $(enc : MetalComputeEncoder?) {
        let (k, v, q, y, rt, sk) = (mc.buf[kv.x], mc.buf[kv.y], mc.buf[bq], mc.buf[by], mc.buf[brt], mc.buf[bsink])
        let wgs = int64(nheads * nb2)
        if (quant) {
            stamp_run(sq, pso) {
                invoke(sq.enc, enc, k, k, v, v, q, y, rt, rtoff, ka, sk, wgs, int64(hs))
            }
        } else {
            stamp_run(sp, pso) {
                invoke(sp.enc, enc, k, v, q, y, rt, rtoff, ka, sk, wgs, int64(hs))
            }
        }
    }
    return if (!ran)
    check_buf(t, "{tag} stream", mc.buf[by], want, BAR_ATTN, Shape(row_width = nheads * hs, head_width = hs))
}

def private sq_b_gate(t : T?; var dev, queue; codec : string; cnts : array<int>; softcap : float; hass : bool; gated : bool = false;
                      far : bool = false; ring : bool = false) {
    let tag = "sq_attn_b_{codec} B={length(cnts)} softcap={softcap} sink={hass} gated={gated}{far ? " far" : ""}{ring ? " ring" : ""}"
    return if (far && !far_room(t, dev, tag, [batch_far_shift(codec) + FAR_PLANE_SLACK, batch_far_shift(codec) + FAR_PLANE_SLACK]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let quant = block_codec(codec)
        let sp = codec == "f16" ? stamp_of(@@enc_attnb16_c) : stamp_of(@@enc_attnb32_c)
        let sq = codec == "q8" ? stamp_of(@@enc_attnb_q8_c) : (codec == "nv4" ? stamp_of(@@enc_attnb_nv4_c) : stamp_of(@@enc_attnb_tq4_c))
        var pso = quant ? (mc |> keep_stamp(sq, err)) : (mc |> keep_stamp(sp, err))
        return if (!pso_ok(t, tag, pso, err))
        let nb2 = length(cnts)
        let qstride = QD + 37
        var inscope fx : BatchAttnFix
        build_batch_fix(codec, cnts, qstride, fx)
        if (softcap > 0.0) {
            // same x300 amplitude boost as the single gate — softcap under the base fixture is identity
            for (qv in fx.q) {
                qv *= 300.0
            }
        }
        let sink_v = 0.375
        let scale = 1.0 / sqrt(float(HS))
        var inscope want <- batch_want(fx, cnts, qstride, scale, softcap, hass, sink_v, 0)
        let kv = mc |> kv_planes(codec, fx, far)
        let bq = gated ? (mc |> in_(gated_batch(t, tag, fx.q, nb2, qstride, QD, HS, QD, want))) : (mc |> in_(fx.q))
        let by = mc |> out_words(nb2 * QD, -1000.0)
        var inscope krt <- route_rows(fx.rt, codec_unit(codec), far)
        let brt = mc |> in_plain(krt)
        let bsink = mc |> in_(plane_of(N_HEADS, sink_v))
        var ka = SqAttnBArgs(lay = slice_lay(far, ring), layr = slice_layr(far, ring), kstride = uint(quant ? NBLK : KV_DIM), nheads = uint(N_HEADS),
            kv_mul = uint(KV_MUL), hs = uint(HS), scale = scale, qstride = uint(gated ? 2 * QD : qstride),
            softcap = softcap, hass = hass ? 1u : 0u, qhs = gated ? uint(2 * HS) : 0u, gated = gated ? 1u : 0u)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let (k, v, q, y, rt, s) = (mc.buf[kv.x], mc.buf[kv.y], mc.buf[bq], mc.buf[by], mc.buf[brt], mc.buf[bsink])
            let wgs = int64(N_HEADS * nb2)
            if (quant) {
                stamp_run(sq, pso) {
                    invoke(sq.enc, enc, k, k, v, v, q, y, rt, 0ul, ka, s, wgs, int64(HS))
                }
            } else {
                stamp_run(sp, pso) {
                    invoke(sp.enc, enc, k, v, q, y, rt, 0ul, ka, s, wgs, int64(HS))
                }
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_ATTN, Shape(row_width = QD, head_width = HS))
    }
}

def private sq_partb_gate(t : T?; var dev, queue; codec : string; cnts : array<int>; window : int; hass : bool; gated : bool = false;
                          far : bool = false) {
    let tag = "sq_attn_part_b_{codec} B={length(cnts)} window={window} sink={hass} gated={gated}{far ? " far" : ""}"
    return if (far && !far_room(t, dev, tag, [batch_far_shift(codec) + FAR_PLANE_SLACK, batch_far_shift(codec) + FAR_PLANE_SLACK]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let quant = block_codec(codec)
        let sp = codec == "f16" ? stamp_of(@@enc_attnpb16_c) : stamp_of(@@enc_attnpb32_c)
        let sq = codec == "q8" ? stamp_of(@@enc_attnpb_q8_c) : (codec == "nv4" ? stamp_of(@@enc_attnpb_nv4_c) : stamp_of(@@enc_attnpb_tq4_c))
        let sc = stamp_of(@@enc_attn_comb_b)
        var pso_p = quant ? (mc |> keep_stamp(sq, err)) : (mc |> keep_stamp(sp, err))
        let part_ok = pso_ok(t, "{tag} part", pso_p, err)
        var pso_c = mc |> keep_stamp(sc, err)
        return if (!pso_ok(t, "{tag} comb", pso_c, err) || !part_ok)
        let nb2 = length(cnts)
        let qstride = QD + 37
        var inscope fx : BatchAttnFix
        build_batch_fix(codec, cnts, qstride, fx)
        var cmax = 0
        for (c in cnts) {
            cmax = max(cmax, c)
        }
        let nchmax = (cmax + CHUNK - 1) / CHUNK
        let sink_v = 0.375
        let scale = 1.0 / sqrt(float(HS))
        var inscope want <- batch_want(fx, cnts, qstride, scale, 0.0, hass, sink_v, window)
        let kv = mc |> kv_planes(codec, fx, far)
        let bq = gated ? (mc |> in_(gated_batch(t, tag, fx.q, nb2, qstride, QD, HS, QD, want))) : (mc |> in_(fx.q))
        let bpart = mc |> out_words(nb2 * N_HEADS * nchmax * (HS + 2), -1000.0)
        let by = mc |> out_words(nb2 * QD, -1000.0)
        var inscope krt <- route_rows(fx.rt, codec_unit(codec), far)
        let brt = mc |> in_plain(krt)
        let bsink = mc |> in_(plane_of(N_HEADS, sink_v))
        var kap = SqAttnPartBArgs(lay = slice_lay(far), kstride = uint(quant ? NBLK : KV_DIM), nheads = uint(N_HEADS),
            kv_mul = uint(KV_MUL), hs = uint(HS), scale = scale, qstride = uint(gated ? 2 * QD : qstride),
            nchmax = uint(nchmax), softcap = 0.0, window = uint(window), qhs = gated ? uint(2 * HS) : 0u, gated = gated ? 1u : 0u)
        var kac = SqAttnCombArgs(nch = uint(nchmax), nheads = uint(N_HEADS), hs = uint(HS),
            window = uint(window), hass = hass ? 1u : 0u)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let (k, v, q, p, rt) = (mc.buf[kv.x], mc.buf[kv.y], mc.buf[bq], mc.buf[bpart], mc.buf[brt])
            let wgs = int64(N_HEADS * nchmax * nb2)
            if (quant) {
                stamp_run(sq, pso_p) {
                    invoke(sq.enc, enc, k, k, v, v, q, p, rt, 0ul, kap, wgs, int64(HS))
                }
            } else {
                stamp_run(sp, pso_p) {
                    invoke(sp.enc, enc, k, v, q, p, rt, 0ul, kap, wgs, int64(HS))
                }
            }
            stamp_run(sc, pso_c) {
                invoke(sc.enc, enc, p, mc.buf[by], kac, rt, 0ul, mc.buf[bsink], int64(N_HEADS * nb2), int64(HS))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_ATTN, Shape(row_width = QD, head_width = HS))
    }
}

// D reuses build_batch_fix: nheads=2, kv_mul=2, hs=128 gives the SAME kv_dim/qd as the hs=64
// shape, so only the oracle's head geometry differs. D is plain causal (no window/softcap/sink).

let private D_HS = 128
let private D_NHEADS = 2
let private D_KVMUL = 2
let private D_CAP = 0.05   //! a logit cap inside the fixture's score range: an uncapped kernel lands outside the bar

//! `lead` route rows sit ahead of the cell's own and both kernels bind the table past them (the verify's layer offset):
//! each is the first stream's slab at ONE key, so a kernel reading the table from its start lands outside the bar
//! A head of 256 (the WIDE stamps, float codecs) reads the same slab as ONE head over rows twice as wide: each stream holds
//! `cnts / 2` keys of 256, and the combine takes the partials as two heads of 128. A head of 512 reads it as rows four times
//! as wide - `cnts / 4` keys, four heads of 128 to the combine - over a query row as wide as the head.
//! `window` keys of sliding span (0 = the whole context) and, under `sinks`, a sink logit a head that differs head to head.
//! `softcap` > 0 caps every logit; the ragged counts leave lanes past a slice's rows, which must still weigh nothing under it.
//! `xtab` runs the combine's table stamp (`enc_attncombd_xt_c`) beside it: its rows the plain combine's bit for bit, the rows8
//! x table those rows' halves at their k-slots, the sums within 1e-5, the rows read in their own order the control.
//! `reach` > 0 is a row's sliding-window end short of its keys (a media span's row, `rt_reach`): the window counts back from it.
def private sq_d_gate(t : T?; var dev, queue; codec : string; cnts : array<int>; nsgs : int; hs : int = D_HS; lead : int = 0;
                      window : int = 0; sinks : bool = false; softcap : float = 0.0; gated : bool = false; xtab : bool = false;
                      stream : bool = false; far : bool = false; ring : bool = false; qlead : int = 0; reach : array<int> = array<int>()) {
    let halves = hs > D_HS ? hs / D_HS : 1
    let wide = halves > 1
    let rowx = wide ? halves : (D_HS % hs == 0 ? 1 : 3)   //! fixture rows read as ONE kernel row: a wide head's halves, three for a head of 96 (four K/V heads of 96)
    let kvdim = rowx * KV_DIM
    let kvmul = wide ? 1 : D_KVMUL
    let nheads = wide ? 1 : (kvdim / hs) * kvmul   //! a narrower head keeps the slab's bytes: more heads over the same rows
    let qd_row = max(QD, nheads * hs)
    let tag = "sq_attn_d_{codec} B={length(cnts)} nsgs={nsgs} hs={hs} lead={lead} window={window} sinks={sinks} cap={softcap} gated={gated}{far ? " far" : ""}{ring ? " ring" : ""} qlead={qlead} reach={reach}"
    return if (far && !far_room(t, dev, tag, [batch_far_shift(codec) + FAR_PLANE_SLACK, batch_far_shift(codec) + FAR_PLANE_SLACK]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let quant = block_codec(codec)
        let sp = (halves == 4 ? (codec == "f16" ? stamp_of(@@enc_attndx16_c) : stamp_of(@@enc_attndx32_c))
            : wide ? (codec == "f16" ? stamp_of(@@enc_attndw16_c) : stamp_of(@@enc_attndw32_c))
            : (codec == "f16" ? stamp_of(@@enc_attnd16_c) : stamp_of(@@enc_attnd32_c)))
        let sq = (halves == 4 ? (codec == "q8" ? stamp_of(@@enc_attndx_q8_c) : (codec == "nv4" ? stamp_of(@@enc_attndx_nv4_c) : stamp_of(@@enc_attndx_tq4_c)))
            : wide ? (codec == "q8" ? stamp_of(@@enc_attndw_q8_c) : (codec == "nv4" ? stamp_of(@@enc_attndw_nv4_c) : stamp_of(@@enc_attndw_tq4_c)))
            : (codec == "q8" ? stamp_of(@@enc_attnd_q8_c) : (codec == "nv4" ? stamp_of(@@enc_attnd_nv4_c) : stamp_of(@@enc_attnd_tq4_c))))
        let sc = stamp_of(@@enc_attncombd_c)
        var pso_d = quant ? (mc |> keep_stamp(sq, err)) : (mc |> keep_stamp(sp, err))
        let part_ok = pso_ok(t, "{tag} part", pso_d, err)
        var pso_c = mc |> keep_stamp(sc, err)
        return if (!pso_ok(t, "{tag} comb", pso_c, err) || !part_ok)
        let nb2 = length(cnts)
        let qstride = qd_row + 36               // q reads through a float4 view — keep the stride % 4
        var inscope fx : BatchAttnFix
        build_batch_fix(codec, cnts, qstride, fx)
        let scale = 1.0 / sqrt(float(hs))
        var inscope want : array<float>
        want |> resize(nb2 * qd_row)
        var inscope snk <- [for (h in range(nheads)); 0.375 + 0.25 * float(h)]
        for (r in range(nb2)) {
            let keys = cnts[r] / rowx
            let wend = r < length(reach) && reach[r] > 0 ? reach[r] : keys
            let kstart = window > 0 && wend > window ? wend - window : 0
            for (h in range(nheads)) {
                attn_row_oracle(fx.q, r * qstride + h * hs, fx.kdeq, fx.roff[r], fx.vdeq, fx.roff[r], kvdim, h, hs, kvmul, keys, scale,
                    want, r * qd_row + h * hs, kstart, softcap, sinks, snk[h])
            }
        }
        let bsink = mc |> in_(snk)
        let kv = mc |> kv_planes(codec, fx, far)
        let qd = nheads * hs
        assert(qlead == 0 || !gated, "a Q byte offset rides the ungated rows")
        var inscope qrows <- [for (_ in range(qlead * qstride)); 977.0]   //! foreign rows ahead of the queries: a read off the offset turns its row
        qrows |> push_from(fx.q)
        let qoff = uint64(qlead * qstride * 4)
        let bq = gated ? (mc |> in_(gated_batch(t, tag, fx.q, nb2, qstride, qd, hs, qd_row, want))) : (mc |> in_(qrows))
        let bpart = mc |> out_words(nb2 * nheads * halves * nsgs * (hs / halves + 4), -1000.0)
        let by = mc |> out_words(nb2 * qd_row, -1000.0)
        var inscope routes <- [for (_ in range(lead)); uint4(fx.rt[0].x, fx.rt[0].y, fx.rt[0].z, 1u)]
        routes |> push_from([for (row in fx.rt); uint4(row.x, row.y, row.z, row.w / uint(rowx))])
        var inscope rreach <- [for (i in range(lead + length(reach))); i < lead ? 0 : reach[i - lead]]
        var inscope krt <- route_rows(routes, codec_unit(codec), far, rreach)
        let brt = mc |> in_plain(krt)
        let rtoff = uint64(lead) * ROUTE_ROW_BYTES
        var kad = SqAttnDArgs(lay = slice_lay(far, ring), layr = slice_layr(far, ring), kstride = uint(quant ? NBLK * rowx : kvdim), nheads = uint(nheads),
            kv_mul = uint(kvmul), hs = uint(hs), scale = scale, qstride = uint(gated ? 2 * qd : qstride), nsgs = uint(nsgs), window = uint(window),
            softcap = softcap, qhs = gated ? uint(2 * hs) : 0u, gated = gated ? 1u : 0u)
        var kac = SqAttnCombDArgs(nchmax = uint(nsgs), nheads = uint(nheads * halves), hs = uint(hs / halves),
            hass = sinks ? 1u : 0u, hdiv = uint(halves))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let (k, v, q, p, rt) = (mc.buf[kv.x], mc.buf[kv.y], mc.buf[bq], mc.buf[bpart], mc.buf[brt])
            let (nh, ns, nr) = (int64(nheads), int64(nsgs), int64(nb2))
            if (quant) {
                stamp_run(sq, pso_d) {
                    invoke(sq.enc, enc, k, k, v, v, q, qoff, p, rt, rtoff, kad, nh, ns, nr)
                }
            } else {
                stamp_run(sp, pso_d) {
                    invoke(sp.enc, enc, k, v, q, qoff, p, rt, rtoff, kad, nh, ns, nr)
                }
            }
            stamp_run(sc, pso_c) {
                invoke(sc.enc, enc, p, mc.buf[by], 0ul, rt, rtoff, kac, mc.buf[bsink], nh * int64(halves), nr)
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_ATTN, Shape(row_width = qd_row, head_width = hs))
        if (stream) {
            t |> success(qd == qd_row && window == 0 && !gated, "{tag}: the stream leg reads the fused gate's rows at their own width, whole context, ungated")
            sq_d_stream_leg(t, mc, tag, codec, kv, bq, brt, bsink, rtoff, want, nb2, nheads, kvmul, hs, quant ? NBLK * rowx : kvdim, qstride,
                scale, softcap, sinks, far, ring)
        }
        return if (!xtab)
        let width = nheads * hs
        t |> equal(width, qd_row, "{tag}: the table cell's rows are the combine's width")
        let sx = stamp_of(@@enc_attncombd_xt_c)
        var pso_x = mc |> keep_stamp(sx, err)
        return if (!pso_ok(t, "{tag} comb xt", pso_x, err))
        let sent = -1000.0
        let by2 = mc |> out_words(nb2 * qd_row, sent)
        let bxt = mc |> out_words(8 * width, float16(sent))
        let bxs = mc |> out_words(width / 32 * 8, sent)
        let ran2 = mc |> cell_record(t, "{tag} xt") $(enc : MetalComputeEncoder?) {
            stamp_run(sx, pso_x) {
                invoke(sx.enc, enc, mc.buf[bpart], mc.buf[by2], 0ul, mc.buf[brt], rtoff, kac, mc.buf[bxt], mc.buf[bxs], mc.buf[bsink], int64(nheads * halves), int64(nb2))
            }
        }
        return if (!ran2)
        var inscope y1 <- buf_download(mc.buf[by], nb2 * qd_row, type<float>)
        check_buf_exact(t, "{tag} xt rows", mc.buf[by2], y1)
        var inscope h <- [for (v in y1); float16(v)]
        var inscope tab <- rows8_table_of(h, nb2, width, float(float16(sent)), sent)
        check_buf_h(t, "{tag} xt table", mc.buf[bxt], tab.xt, BAR_EXACT, Shape(row_width = width))
        check_buf(t, "{tag} xt sums", mc.buf[bxs], tab.xs, Bar(rel = 1e-5), Shape(row_width = 8))
        var inscope plain <- [for (k in range(8 * width)); float(k < nb2 * width ? h[k] : float16(sent))]
        var inscope got <- buf_download(mc.buf[bxt], 8 * width, type<float16>)
        var inscope gotf <- [for (v in got); float(v)]
        check_exceeds(t, "{tag}: the table against the rows' own order (the k-slot order's control)", gotf, plain, BAR_EXACT)
    }
}

//! The tile form with the fused form's combine against the row oracle: `kvh` K/V heads of `hs` serving `kvmul` q heads
//! each, row r `keys[r]` keys deep. The plain stamp (`enc_attn_tile16_c`) reads a stream a row; the packed one
//! (`enc_attn_tilepk16_c`, `pack`) its rows off one stream, a chunk holding two rows' queries masked at different counts,
//! the slots past the last query idle. A count under 64 runs the lanes, one off a multiple of 64 the slid-back last step,
//! one under a piece's first key leaves that piece empty, one past 8192 gives a piece two steps; `lead` route rows sit
//! ahead of the cell's own, as in `sq_d_gate`; `gated` (the packed stamp's) reads the q at its [q | gate] stride. `all` is
//! the all-queries form (`enc_attn_all_q_c` then `enc_attn_all16_c`) over the packed stamp's fixture: a step of 32 keys, a
//! row group of eight rows, its queries halves
def private sq_tile_gate(t : T?; var dev, queue; pack : bool; keys : array<int>; hs, kvh, kvmul : int; lead : int = 0; gated : bool = false;
                         all : bool = false; tgs : int = 0; codec : string = "f16"; far : bool = false; ring : bool = false) {
    assert(codec == "f16" || all, "the tile stamps read an f16 region: a block codec has the all-queries form alone")
    let blocks = block_codec(codec)
    let rowx = kvh * hs / KV_DIM
    let kvdim = kvh * hs
    let nheads = kvh * kvmul
    let qd = nheads * hs
    let halves = hs / D_HS
    let nrows = length(keys)
    var deepest = 0
    for (k in keys) {
        deepest = max(deepest, k)
    }
    let pieces = int(attn_step_pieces(int64(deepest), int64(tgs), 1l))
    let tag = "sq_attn_{all ? "all" : "tile"}{pack && !all ? "_pk" : ""}_{codec} keys={keys} hs={hs} kvh={kvh} kv_mul={kvmul} lead={lead} gated={gated} tgs={tgs}{far ? " far" : ""}{ring ? " ring" : ""}"
    return if (far && !far_room(t, dev, tag, [batch_far_shift(codec) + FAR_PLANE_SLACK, batch_far_shift(codec) + FAR_PLANE_SLACK]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let stt = stamp_of(@@enc_attn_tile16_c)
        let stp = stamp_of(@@enc_attn_tilepk16_c)
        let sc = stamp_of(@@enc_attncombd_c)
        let sta = stamp_of(@@enc_attn_all16_c)
        let stb = codec == "q8" ? stamp_of(@@enc_attn_all_q8_c) : (codec == "nv4" ? stamp_of(@@enc_attn_all_nv4_c) : stamp_of(@@enc_attn_all_tq4_c))
        let stq = stamp_of(@@enc_attn_all_q_c)
        var pso_t = (blocks ? (mc |> keep_stamp(stb, err)) : all ? (mc |> keep_stamp(sta, err))
            : pack ? (mc |> keep_stamp(stp, err)) : (mc |> keep_stamp(stt, err)))
        var tile_ok = pso_ok(t, "{tag} tile", pso_t, err)
        var pso_q = pso_t
        if (all) {
            pso_q = mc |> keep_stamp(stq, err)
            tile_ok = pso_ok(t, "{tag} q table", pso_q, err) && tile_ok
        }
        var pso_c = mc |> keep_stamp(sc, err)
        return if (!pso_ok(t, "{tag} comb", pso_c, err) || !tile_ok)
        let qstride = qd + 36
        var inscope fx : BatchAttnFix
        build_batch_fix(codec, pack ? [deepest * rowx] : [for (k in keys); k * rowx], qstride, fx)
        if (blocks) {   //! the form stages a decoded row as halves: the truth is the decoded values rounded as the stage rounds them
            for (kd, vd in fx.kdeq, fx.vdeq) {
                kd = float(float16(kd))
                vd = float(float16(vd))
            }
        }
        var inscope q <- [for (i in range(nrows * qstride)); attn_q_val(i % (QD + 13))]
        let scale = 1.0 / sqrt(float(hs))
        var inscope want : array<float>
        want |> resize(nrows * qd)
        for (r in range(nrows)) {
            let slab = fx.roff[pack ? 0 : r]
            for (h in range(nheads)) {
                attn_row_oracle(q, r * qstride + h * hs, fx.kdeq, slab, fx.vdeq, slab, kvdim, h, hs, kvmul, keys[r], scale, want, r * qd + h * hs)
            }
        }
        let kv = mc |> kv_planes(codec, fx, far)
        let bq = gated ? (mc |> in_(gated_batch(t, tag, q, nrows, qstride, qd, hs, qd, want))) : (mc |> in_(q))
        let bpart = mc |> out_words(nrows * nheads * halves * pieces * 132, -1000.0)
        let by = mc |> out_words(nrows * qd, -1000.0)
        let rgroups = attn_all_rgroups(int64(nrows), int64(kvmul))
        let bqh = mc |> out_words(int(attn_all_q_halves(int64(nrows), int64(kvh), int64(kvmul)) / 2l), -1000.0)
        var inscope routes <- [for (_ in range(lead)); uint4(fx.rt[0].x, fx.rt[0].y, fx.rt[0].z, 1u)]
        routes |> push_from([for (r in range(nrows)); uint4(fx.rt[pack ? 0 : r].x, fx.rt[pack ? 0 : r].y, fx.rt[pack ? 0 : r].z, uint(keys[r]))])
        var inscope krt <- route_rows(routes, codec_unit(codec), far)
        let brt = mc |> in_plain(krt)
        let rtoff = uint64(lead) * ROUTE_ROW_BYTES
        let bsink = mc |> in_(plane_of(nheads * halves, 0.0))
        var kat = SqAttnTileArgs(lay = slice_lay(far, ring), layr = slice_layr(far, ring), kstride = uint(blocks ? kvdim / 32 : kvdim), nheads = uint(nheads), kv_mul = uint(kvmul), hs = uint(hs),
            scale = scale, qstride = uint(gated ? 2 * qd : qstride), keys = uint(deepest), rows = uint(nrows),
            qhs = gated ? uint(2 * hs) : 0u, gated = gated ? 1u : 0u, np = uint(pieces))
        var kac = SqAttnCombDArgs(nchmax = uint(pieces), nheads = uint(nheads * halves), hs = uint(D_HS), hass = 0u, hdiv = uint(halves))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let (k, v, qb, p, rt) = (mc.buf[kv.x], mc.buf[kv.y], mc.buf[bq], mc.buf[bpart], mc.buf[brt])
            if (all) {
                stamp_run(stq, pso_q) {
                    invoke(stq.enc, enc, qb, 0ul, mc.buf[bqh], kat, int64(nheads), rgroups * attn_all_rows_tg(int64(kvmul)))
                }
                if (blocks) {
                    stamp_run(stb, pso_t) {
                        invoke(stb.enc, enc, k, v, qb, p, rt, rtoff, kat, mc.buf[bqh], k, v, int64(pieces), int64(kvh), rgroups)
                    }
                } else {
                    stamp_run(sta, pso_t) {
                        invoke(sta.enc, enc, k, v, qb, p, rt, rtoff, kat, mc.buf[bqh], int64(pieces), int64(kvh), rgroups)
                    }
                }
            } elif (pack) {
                stamp_run(stp, pso_t) {
                    invoke(stp.enc, enc, k, v, qb, p, rt, rtoff, kat, int64(pieces), int64(kvh) * attn_tile_pack_chunks(int64(nrows), int64(kvmul)))
                }
            } else {
                stamp_run(stt, pso_t) {
                    invoke(stt.enc, enc, k, v, qb, p, rt, rtoff, kat, int64(pieces), int64(nheads / 8), int64(nrows))
                }
            }
            stamp_run(sc, pso_c) {
                invoke(sc.enc, enc, p, mc.buf[by], 0ul, rt, rtoff, kac, mc.buf[bsink], int64(nheads * halves), int64(nrows))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_ATTN, Shape(row_width = qd, head_width = hs))
    }
}

[test(description = "The Metal single-query attention kernels over f16, f32, q8 and tq4 KV - single, split-K, batched and fused D forms, heads 64 to 512, windows, sinks, softcap, gated q - and over nvfp4 KV on every form at a head of 64, the fused D form and the batched stream form at heads of 128, 256 and 512 match CPU attention over the dequant truth within 2e-3")]
def test_metal_attn_codec_kernels(t : T?) {
    t |> run("sq_attn codec twins (f32/q8/tq4, single + split-K) == CPU attention over the dequant truth") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_gate(t) $(var dev : MetalDevice?; var queue : MetalCommandQueue?) {
                sq_codec_single_gate(t, dev, queue, "f32", 40, 0.0, false)
                sq_codec_single_gate(t, dev, queue, "f32", 40, 0.0, true)
                sq_codec_single_gate(t, dev, queue, "q8", 40, 0.0, false)
                sq_codec_single_gate(t, dev, queue, "q8", 40, D_CAP, false)
                sq_codec_single_gate(t, dev, queue, "tq4", 40, 0.0, false)
                sq_codec_single_gate(t, dev, queue, "tq4", 40, 0.0, true)
                sq_codec_part_gate(t, dev, queue, "f32", 100, 0)
                sq_codec_part_gate(t, dev, queue, "f32", 100, 48)
                sq_codec_part_gate(t, dev, queue, "q8", 100, 0)
                sq_codec_part_gate(t, dev, queue, "q8", 200, 80)
                sq_codec_part_gate(t, dev, queue, "tq4", 100, 0)
                sq_codec_part_gate(t, dev, queue, "tq4", 100, 48)
                sq_codec_single_gate(t, dev, queue, "nv4", 40, 0.0, false)
                sq_codec_single_gate(t, dev, queue, "nv4", 40, D_CAP, true)
                sq_codec_part_gate(t, dev, queue, "nv4", 100, 0)
                sq_codec_part_gate(t, dev, queue, "nv4", 200, 80)
                // batched twins: ragged depths through the row table, one dispatch
                sq_b_gate(t, dev, queue, "f16", [21, 64, 127], 0.0, false)
                sq_b_gate(t, dev, queue, "f16", [30, 90], 0.0, true)
                sq_b_gate(t, dev, queue, "f32", [21, 64, 127], 0.0, false)
                sq_b_gate(t, dev, queue, "q8", [21, 64, 127], 0.0, false)
                sq_b_gate(t, dev, queue, "q8", [30, 90], D_CAP, false)
                sq_b_gate(t, dev, queue, "tq4", [21, 64, 127], 0.0, false)
                sq_b_gate(t, dev, queue, "nv4", [21, 64, 127], 0.0, false)
                sq_b_gate(t, dev, queue, "nv4", [30, 90], D_CAP, true)
                // batched split-K + the batched comb (per-row chunk counts, window, sinks)
                sq_partb_gate(t, dev, queue, "f16", [30, 100, 200], 0, false)
                sq_partb_gate(t, dev, queue, "f16", [30, 100, 200], 80, false)
                sq_partb_gate(t, dev, queue, "f32", [30, 100, 200], 0, true)
                sq_partb_gate(t, dev, queue, "q8", [30, 100, 200], 0, false)
                sq_partb_gate(t, dev, queue, "q8", [64, 200], 80, false)
                sq_partb_gate(t, dev, queue, "tq4", [30, 100, 200], 0, false)
                sq_partb_gate(t, dev, queue, "tq4", [30, 100, 200], 80, true)
                sq_partb_gate(t, dev, queue, "nv4", [30, 100, 200], 0, false)
                sq_partb_gate(t, dev, queue, "nv4", [64, 200], 80, true)
                // the fused single-pass D family (hs = 128): slice-group counts off the 4-sg grid
                sq_d_gate(t, dev, queue, "f16", [21, 64, 200], 3)
                sq_d_gate(t, dev, queue, "f16", [21, 64, 200], 3, qlead = 3)          //! Q at a byte offset: a later segment's rows
                sq_d_gate(t, dev, queue, "f32", [40, 130], 5)
                sq_d_gate(t, dev, queue, "f16", [21, 64, 200], 3, hs = 64)
                sq_d_gate(t, dev, queue, "f16", [21, 64, 200], 3, xtab = true)            //! the combine's table stamp, three rows of eight
                sq_d_gate(t, dev, queue, "f32", [40, 130], 5, hs = 64, xtab = true)
                sq_d_gate(t, dev, queue, "f16", [21, 64, 200], 3, window = 40, sinks = true, softcap = D_CAP, xtab = true)
                sq_d_gate(t, dev, queue, "f32", [40, 130], 5, hs = 64)
                sq_d_gate(t, dev, queue, "f16", [21, 64, 200], 3, hs = 64, lead = 2)
                sq_d_gate(t, dev, queue, "f16", [42, 128, 200], 3, hs = 256)   //! the wide stamps: 21, 64 and 100 keys of a 256 head, the last past the slice groups
                sq_d_gate(t, dev, queue, "f32", [80, 132], 5, hs = 256)
                sq_d_gate(t, dev, queue, "f16", [42, 128, 200], 2, hs = 256, lead = 2)
                sq_d_gate(t, dev, queue, "q8", [21, 64, 200], 3, lead = 3)
                sq_d_gate(t, dev, queue, "f16", [21, 64, 200], 3, hs = 64, window = 40, sinks = true)
                sq_d_gate(t, dev, queue, "f16", [21, 64, 200], 5, window = 100)
                sq_d_gate(t, dev, queue, "f32", [40, 130], 5, hs = 64, sinks = true)
                sq_d_gate(t, dev, queue, "f16", [42, 128, 200], 3, hs = 256, window = 30, sinks = true)
                sq_d_gate(t, dev, queue, "q8", [21, 64, 200], 3, window = 40, sinks = true)
                //! a media span's rows: 48 and 200 keys each, the window ending at the row's own position 40 and 120 keys in
                sq_d_gate(t, dev, queue, "f16", [21, 48, 200], 3, window = 20, reach = [0, 40, 120])
                sq_d_gate(t, dev, queue, "q8", [21, 48, 200], 3, window = 20, reach = [0, 40, 120])
                sq_d_gate(t, dev, queue, "tq4", [30, 100], 2, lead = 1, window = 300)
                sq_d_gate(t, dev, queue, "f16", [84, 128, 200], 3, hs = 512)   //! the head-of-512 stamps: 21, 32 and 50 keys, the last past the slice groups
                sq_d_gate(t, dev, queue, "f32", [160, 132], 2, hs = 512)
                sq_d_gate(t, dev, queue, "f16", [84, 128, 200], 2, hs = 512, lead = 2, window = 30, sinks = true)
                sq_d_gate(t, dev, queue, "f16", [84, 128, 200], 3, hs = 512, softcap = D_CAP)
                sq_d_gate(t, dev, queue, "f16", [21, 64, 200], 3, softcap = D_CAP)
                sq_d_gate(t, dev, queue, "f16", [21, 64, 200], 3, hs = 64, window = 40, sinks = true, softcap = D_CAP)
                sq_d_gate(t, dev, queue, "f32", [40, 130], 5, softcap = D_CAP)
                sq_d_gate(t, dev, queue, "f16", [42, 128, 200], 3, hs = 256, softcap = D_CAP)
                sq_d_gate(t, dev, queue, "q8", [21, 64, 200], 3, softcap = D_CAP)
                sq_d_gate(t, dev, queue, "tq4", [30, 100], 2, softcap = D_CAP)
                sq_d_gate(t, dev, queue, "q8", [21, 64, 200], 3)
                sq_d_gate(t, dev, queue, "tq4", [30, 100], 2)
                sq_d_gate(t, dev, queue, "tq4", [30, 100], 2, qlead = 2)              //! ... on the quant stamp
                sq_d_gate(t, dev, queue, "q8", [21, 64, 200], 3, hs = 64)
                sq_d_gate(t, dev, queue, "tq4", [30, 100], 2, hs = 64, window = 40, sinks = true)
                sq_d_gate(t, dev, queue, "q8", [42, 128, 200], 3, hs = 256)
                sq_d_gate(t, dev, queue, "q8", [42, 128, 200], 2, hs = 256, lead = 2, window = 30, sinks = true, softcap = D_CAP)
                sq_d_gate(t, dev, queue, "tq4", [60, 200], 2, hs = 256)
                sq_d_gate(t, dev, queue, "q8", [84, 128, 200], 3, hs = 512)
                sq_d_gate(t, dev, queue, "tq4", [120, 200], 2, hs = 512, lead = 1, window = 30, sinks = true)
                sq_d_gate(t, dev, queue, "f32", [80, 132], 3, hs = 256, window = 30, sinks = true, softcap = D_CAP)    // the wide and quant wide stamps under a window and the cap
                sq_d_gate(t, dev, queue, "f32", [160, 132], 2, hs = 512, window = 20, softcap = D_CAP)
                sq_d_gate(t, dev, queue, "tq4", [60, 200], 2, hs = 256, window = 30, sinks = true, softcap = D_CAP)
                sq_d_gate(t, dev, queue, "q8", [84, 128, 200], 2, hs = 512, lead = 1, window = 20, softcap = D_CAP)
                sq_d_gate(t, dev, queue, "tq4", [120, 200], 2, hs = 512, softcap = D_CAP)
                sq_d_gate(t, dev, queue, "nv4", [21, 64, 200], 3)
                sq_d_gate(t, dev, queue, "nv4", [21, 64, 127], 3, stream = true)                  //! ... the batched stream stamp beside it (128 keys a pass at most), four elements a lane
                sq_d_gate(t, dev, queue, "nv4", [21, 64, 200], 3, lead = 3, window = 40, sinks = true, softcap = D_CAP)
                sq_d_gate(t, dev, queue, "nv4", [30, 100], 2, hs = 64)
                sq_d_gate(t, dev, queue, "nv4", [42, 128, 200], 3, hs = 256, stream = true)        //! ... eight
                sq_d_gate(t, dev, queue, "nv4", [60, 200], 2, hs = 256, lead = 2, window = 30, sinks = true, softcap = D_CAP)
                sq_d_gate(t, dev, queue, "nv4", [84, 128, 200], 3, hs = 512, stream = true)        //! ... sixteen
                sq_d_gate(t, dev, queue, "nv4", [120, 200], 2, hs = 512, lead = 1, window = 20, softcap = D_CAP)
                sq_d_gate(t, dev, queue, "f16", [21, 63, 198], 3, hs = 96)   //! a head of 96 (phi-3): 24 lanes own a quad, three 32-element blocks a head on the block codecs
                sq_d_gate(t, dev, queue, "f32", [60, 198], 3, hs = 96, lead = 1, window = 20, sinks = true, softcap = D_CAP)
                sq_d_gate(t, dev, queue, "q8", [21, 63, 198], 3, hs = 96)
                sq_d_gate(t, dev, queue, "tq4", [60, 198], 2, hs = 96, window = 30, sinks = true)
                //! the tile form: the lanes, whole steps and the slid-back last one, an empty piece, a table offset, two steps a piece
                sq_tile_gate(t, dev, queue, false, [21, 64, 200], 128, 1, 8)
                sq_tile_gate(t, dev, queue, false, [128, 200], 128, 1, 8, lead = 2)
                sq_tile_gate(t, dev, queue, false, [21, 64, 100], 256, 1, 8)
                sq_tile_gate(t, dev, queue, false, [21, 32, 50], 512, 1, 8)
                sq_tile_gate(t, dev, queue, false, [150], 512, 1, 8)
                sq_tile_gate(t, dev, queue, false, [8300], 128, 1, 8)
                //! the packed stamp: two rows' queries a chunk, idle slots past the last query, a row ending on a step's edge, the gate
                sq_tile_gate(t, dev, queue, true, [99, 100], 128, 2, 4)
                sq_tile_gate(t, dev, queue, true, [98, 99, 100], 256, 1, 6)
                sq_tile_gate(t, dev, queue, true, [64, 65], 128, 2, 4)
                sq_tile_gate(t, dev, queue, true, [98, 99, 100], 256, 1, 6, lead = 1, gated = true)
                sq_tile_gate(t, dev, queue, true, [99, 100], 256, 1, 8, all = true)
                sq_tile_gate(t, dev, queue, true, [21, 64, 65, 97, 98, 99, 100, 101], 256, 2, 8, all = true)
                sq_tile_gate(t, dev, queue, true, [8290, 8291, 8300], 256, 1, 8, lead = 1, gated = true, all = true)
                sq_tile_gate(t, dev, queue, true, [90, 91, 92, 93, 94, 95, 96, 97, 98, 99, 100], 256, 1, 8, all = true)
                //! six q heads a K/V head: a row's heads cross a tile's edge, eight rows fill three tiles and leave the fourth empty
                sq_tile_gate(t, dev, queue, true, [93, 94, 95, 96, 97, 98, 99, 100], 256, 4, 6, all = true)
                sq_tile_gate(t, dev, queue, true, [99, 100, 101], 256, 1, 6, all = true)
                sq_tile_gate(t, dev, queue, true, [8280, 8281, 8282, 8283, 8284, 8285, 8286, 8287, 8288, 8289, 8290, 8300], 256, 2, 6, lead = 1, gated = true, all = true)
                //! a piece count under the most: 130 steps over 7 pieces is uneven shares, the short rows ending inside one
                sq_tile_gate(t, dev, queue, true, [8290, 8291, 8300], 256, 1, 8, all = true, tgs = 7)
                for (codec in ["q8", "tq4", "nv4"]) {   //! the all-queries form over a block codec's region: the tiles staged by a decode
                    sq_tile_gate(t, dev, queue, true, [21, 64, 65, 97, 98, 99, 100, 101], 256, 2, 8, all = true, codec = codec)
                    sq_tile_gate(t, dev, queue, true, [93, 94, 95, 96, 97, 98, 99, 100], 256, 2, 6, lead = 1, gated = true, all = true, codec = codec)
                }
                sq_tile_gate(t, dev, queue, false, [8300], 128, 1, 8, tgs = 5)
                sq_tile_gate(t, dev, queue, true, [98, 99, 100], 256, 1, 6, tgs = 1)
                //! a gated model's q (qwen35): the head read at its [q | gate] stride, the out under the gate's sigmoid, on every form
                sq_codec_single_gate(t, dev, queue, "f32", 40, 0.0, false, true)
                sq_codec_single_gate(t, dev, queue, "q8", 40, 0.0, true, true)
                sq_codec_part_gate(t, dev, queue, "f32", 100, 48, true)
                sq_codec_part_gate(t, dev, queue, "q8", 200, 80, true)
                sq_codec_single_gate(t, dev, queue, "nv4", 40, 0.0, true, true)
                sq_codec_part_gate(t, dev, queue, "nv4", 200, 80, true)
                sq_b_gate(t, dev, queue, "f16", [21, 64, 127], 0.0, false, true)
                sq_b_gate(t, dev, queue, "q8", [30, 90], 0.0, true, true)
                sq_partb_gate(t, dev, queue, "f16", [30, 100, 200], 80, false, true)
                sq_partb_gate(t, dev, queue, "q8", [30, 100, 200], 0, true, true)
                sq_b_gate(t, dev, queue, "nv4", [21, 64, 127], 0.0, false, true)
                sq_partb_gate(t, dev, queue, "nv4", [30, 100, 200], 80, false, true)
                sq_d_gate(t, dev, queue, "nv4", [21, 64, 200], 3, lead = 2, gated = true)
                sq_d_gate(t, dev, queue, "nv4", [42, 128, 200], 2, hs = 256, window = 30, sinks = true, gated = true)
                sq_d_gate(t, dev, queue, "f16", [21, 64, 200], 3, gated = true)
                sq_d_gate(t, dev, queue, "q8", [21, 64, 200], 3, lead = 2, gated = true)
                sq_d_gate(t, dev, queue, "f16", [42, 128, 200], 3, hs = 256, gated = true)
                sq_d_gate(t, dev, queue, "q8", [42, 128, 200], 2, hs = 256, window = 30, sinks = true, gated = true)
                sq_d_gate(t, dev, queue, "f32", [160, 132], 2, hs = 512, gated = true)
                for (codec in ["f32", "q8", "tq4", "nv4"]) {
                    sq_codec_single_gate(t, dev, queue, codec, FAR_ROWS, 0.0, false, far = true)
                    sq_codec_part_gate(t, dev, queue, codec, FAR_ROWS, 0, far = true)
                }
                for (codec in ["f16", "f32", "q8", "tq4", "nv4"]) {
                    sq_b_gate(t, dev, queue, codec, [21, 64, 127], 0.0, false, far = true)
                    sq_partb_gate(t, dev, queue, codec, [30, 100, 200], 80, false, far = true)
                    sq_d_gate(t, dev, queue, codec, [21, 64, 200], 3, lead = 2, far = true)
                    sq_d_gate(t, dev, queue, codec, [42, 128, 200], 3, hs = 256, stream = codec == "nv4", far = true)
                    sq_b_gate(t, dev, queue, codec, [21, 64, 127], 0.0, false, far = true, ring = true)
                    sq_d_gate(t, dev, queue, codec, [42, 128, 200], 3, hs = 256, stream = codec == "nv4", far = true, ring = true)
                }
                sq_tile_gate(t, dev, queue, false, [21, 64, 200], 128, 1, 8, far = true)
                sq_tile_gate(t, dev, queue, true, [98, 99, 100], 256, 1, 6, lead = 1, far = true)
                for (codec in ["f16", "q8", "tq4", "nv4"]) {
                    sq_tile_gate(t, dev, queue, true, [21, 64, 65, 97, 98, 99, 100, 101], 256, 2, 8, all = true, codec = codec, far = true)
                    sq_tile_gate(t, dev, queue, true, [21, 64, 65, 97, 98, 99, 100, 101], 256, 2, 8, all = true, codec = codec, far = true,
                        ring = true)
                }
            }
        } else {
            t |> skip("das_metal is not built on this platform; attention codec kernel checks skipped")
        }
    }
}


// The fused rope + KV-row-store family (all four region codecs, flat + head-cooperative +
// batched) vs the shipped CPU seam on synthetic data: the CPU side is the SAME rope tables
// (rope_scaled_*_tab) followed by the SAME codec stores (quantize_q8kv_row / fwht_signs_row +
// quantize_tq4kv_row) the CPU fallback runs — so the quantized regions compare BYTE-EXACT (the
// codec contract: CPU fallback steps read what the GPU stored). f32 rope outputs compare within
// the shared fp bar; f16 regions within the f16-rounding envelope. The batched arms compare the
// WHOLE region arena against a sentinel-filled expectation, so a stray write outside the row
// table's target row is a red, not silence. Without das_metal in the build, or with no Metal
// device, every check skips.

let private BAR_FP = Bar(rel = 1e-4, poison_scaled = true)   //! the f32 rope outputs; the poisoned last element moves 0.5 of its magnitude floored at 1
let private BAR_F16 = Bar(rel = 1e-3, abs_floor = 1e-3, poison_scaled = true)   //! the f16 regions: the store rounds at 2^-11 relative


//! a block codec's store arena `barena` against its whole expectation; a far cell's read past its `shift`, the bytes an offset
//! cut to 32 bits reaches held to the device's zeros
def private byte_arena_checks(t : T?; var mc; tag : string; barena : int; want_a : array<uint8>; shift : uint64) {
    check_buf_exact(t, "{tag} arena", mc.buf[mc |> row_seen(barena, shift)], want_a)
    row_low_untouched(t, mc, tag, [barena], length(want_a), 1, shift)
}

//! the arenas `bka` and `bva` against their whole expectations; a far cell's read past its `shift`, the bytes an offset cut
//! to 32 bits reaches held to the device's zeros
def private rope_arena_checks(t : T?; var mc; tag : string; f16dst : bool; bka, bva : int; want_ka, want_va : array<float>; shift : uint64) {
    let ck = mc |> row_seen(bka, shift)
    let cv = mc |> row_seen(bva, shift)
    if (f16dst) {
        check_buf_h(t, "{tag} karena", mc.buf[ck], want_ka, BAR_F16, FLAT_SHAPE)
        check_buf_h(t, "{tag} varena", mc.buf[cv], want_va, BAR_F16, FLAT_SHAPE)
    } else {
        check_buf(t, "{tag} karena", mc.buf[ck], want_ka, BAR_FP, FLAT_SHAPE)
        check_buf(t, "{tag} varena", mc.buf[cv], want_va, BAR_FP, FLAT_SHAPE)
    }
    row_low_untouched(t, mc, tag, [bka, bva], length(want_ka), f16dst ? 2 : 4, shift)
}

def private rpst_flat_gate(t : T?; var dev, queue; f16dst : bool; hs, nheads, kv_mul, rot : int; neox, hasbias : bool; far : bool = false) {
    let tag = "rpst{f16dst ? 16 : 32} hs={hs} nh={nheads} kvm={kv_mul} rot={rot} neox={neox} bias={hasbias}{far ? " far" : ""}"
    return if (far && !far_room(t, dev, tag, [FAR_BIND_ROOM, FAR_BIND_ROOM]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = f16dst ? stamp_of(@@enc_rpst16_c) : stamp_of(@@enc_rpst32_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let nkvh = nheads / kv_mul
        let qd = nheads * hs
        let kvd = nkvh * hs
        let half = hs / 2
        let halfr = rot / 2
        let npairs_q = qd / 2
        let npairs = (qd + kvd) / 2
        var inscope qk, vsrc, bias, tcos, tsin : array<float>
        qk |> resize(qd + kvd)
        vsrc |> resize(kvd)
        bias |> resize(qd + 2 * kvd)
        tcos |> resize(half)
        tsin |> resize(half)
        for (k in range(qd + kvd)) {
            qk[k] = 0.11 * float(k % 41) - 2.2
        }
        for (k in range(kvd)) {
            vsrc[k] = 0.07 * float(k % 29) - 1.1
        }
        for (k in range(qd + 2 * kvd)) {
            bias[k] = hasbias ? 0.03 * float(k % 17) - 0.25 : 0.0
        }
        for (j in range(half)) {
            tcos[j] = j < halfr ? cos(0.013 * float((j * 7) % 91)) : 1.0
            tsin[j] = j < halfr ? sin(0.013 * float((j * 7) % 91)) : 0.0
        }
        // CPU: bias -> the shipped rope tables over the q and k regions; v = raw v + its bias
        var inscope qk_exp := qk
        var inscope v_exp := vsrc
        if (hasbias) {
            for (k in range(qd + kvd)) {
                qk_exp[k] += bias[k]
            }
            for (k in range(kvd)) {
                v_exp[k] += bias[qd + kvd + k]
            }
        }
        rope_tab_ref(qk_exp, 0, hs, rot, qd, neox, tcos, tsin)
        rope_tab_ref(qk_exp, qd, hs, rot, kvd, neox, tcos, tsin)
        // the kernel ropes q IN PLACE and k INTO THE MIRROR — the k third of qk must stay raw
        var inscope want_qk := qk
        for (k in range(qd)) {
            want_qk[k] = qk_exp[k]
        }
        var inscope want_k : array<float>
        want_k |> resize(kvd)
        for (k in range(kvd)) {
            want_k[k] = qk_exp[qd + k]
        }
        let bqk = mc |> io_(qk)
        let bvs = mc |> in_(vsrc)
        let bkd = f16dst ? (mc |> row_out(kvd, float16(-1000.0), bind_at(far))) : (mc |> row_out(kvd, -1000.0, bind_at(far)))
        let bvd = f16dst ? (mc |> row_out(kvd, float16(-1000.0), bind_at(far))) : (mc |> row_out(kvd, -1000.0, bind_at(far)))
        let btc = mc |> in_(tcos)
        let bts = mc |> in_(tsin)
        let bbias = mc |> in_(bias)
        var ka = gk_rope_kv_args(int64(qd), int64(kvd), int64(hs), int64(npairs_q), int64(npairs), neox, hasbias, int64(rot))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                //! the shared template's binds: q, the k view of the same buffer, the v rows, the region K and V rows, the bias, the cos and sin rows
                invoke(st.enc, enc, mc.buf[bqk], mc.buf[bqk], mc.buf[bvs], 0ul, mc.buf[bkd], bind_at(far), mc.buf[bvd], bind_at(far), mc.buf[bbias], mc.buf[btc], 0ul, mc.buf[bts], ka, int64(npairs))
            }
        }
        return if (!ran)
        let heads = Shape(row_width = hs)
        t |> success(abs(want_qk[3] - qk[3]) > 1e-3, "{tag}: the roped q row differs from its input at a rotated index (the in-place compare has teeth)")
        check_buf(t, "{tag} q", mc.buf[bqk], want_qk, BAR_FP, heads)
        let ck = mc |> row_seen(bkd, bind_at(far))
        let cv = mc |> row_seen(bvd, bind_at(far))
        if (f16dst) {
            check_buf_h(t, "{tag} k", mc.buf[ck], want_k, BAR_F16, heads)
            check_buf_h(t, "{tag} v", mc.buf[cv], v_exp, BAR_F16, heads)
        } else {
            check_buf(t, "{tag} k", mc.buf[ck], want_k, BAR_FP, heads)
            check_buf(t, "{tag} v", mc.buf[cv], v_exp, BAR_FP, heads)
        }
        row_low_untouched(t, mc, tag, [bkd, bvd], kvd * 4, 1, bind_at(far))
    }
}

let private QKN_VPLAIN = 0   //! the V row: its projection
let private QKN_VNORM = 1    //! ... scaled by its own rms
let private QKN_VFK = 2      //! ... the raw k row under the k norm's rms

//! the CPU form of one head: `x` plus its bias, its inverse rms
def private qkn_head_ref(src, bias : array<float>; base, bbase, hs : int; hasbias : bool; eps : float) : tuple<x : array<float>; inv : float> {
    var x : array<float>
    x |> resize(hs)
    var ss = 0.0
    for (e in range(hs)) {
        x[e] = src[base + e] + (hasbias ? bias[bbase + e] : 0.0)
        ss += x[e] * x[e]
    }
    return (x <- x, inv = 1.0 / sqrt(ss / float(hs) + eps))
}

//! the rows form's dispatch over the cell's planes `b` (q rows, K arena, V arena, cos, weights, sin, bias, route table)
def private qkn_record_rows(t : T?; var mc : MetalCell; tag : string; st : auto(ST); b : int[8]; var ka : GkQknRopeArgs; nwg, nb : int64) : bool {
    var err : string
    var pso = mc |> keep_stamp(st, err)
    return false if (!pso_ok(t, tag, pso, err))
    return mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
        stamp_run(st, pso) {
            invoke(st.enc, enc, mc.buf[b[0]], mc.buf[b[0]], mc.buf[b[1]], 0ul, mc.buf[b[2]], 0ul, mc.buf[b[3]], 0ul, mc.buf[b[4]], mc.buf[b[5]], 0ul,
                mc.buf[b[6]], mc.buf[b[7]], 0ul, mc.buf[b[0]], ka, nwg, nb, int64(ka.hs / 2u))
        }
    }
}

//! ... and the one-row form's, the K and V rows bound `koffb` / `voffb` bytes into their arenas
def private qkn_record_one(t : T?; var mc : MetalCell; tag : string; st : auto(ST); b : int[8]; var ka : GkQknRopeArgs; nwg : int64; koffb, voffb : uint64) : bool {
    var err : string
    var pso = mc |> keep_stamp(st, err)
    return false if (!pso_ok(t, tag, pso, err))
    return mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
        stamp_run(st, pso) {
            invoke(st.enc, enc, mc.buf[b[0]], mc.buf[b[0]], mc.buf[b[1]], koffb, mc.buf[b[2]], voffb, mc.buf[b[3]], 0ul, mc.buf[b[4]], mc.buf[b[5]], 0ul,
                mc.buf[b[6]], mc.buf[b[0]], ka, nwg, int64(ka.hs / 2u))
        }
    }
}

def private qkn_gate(t : T?; var dev, queue; f16dst, rows : bool; hs, nheads, kv_mul, rot, nb : int; neox, hasbias : bool; vmode : int;
                     far : bool = false; ring : bool = false) {
    let tag = "qkn{rows ? "_b" : ""}{f16dst ? 16 : 32} hs={hs} nh={nheads} kvm={kv_mul} rot={rot} nb={nb} neox={neox} bias={hasbias} v={vmode}{far ? " far" : ""}{ring ? " ring" : ""}"
    let unit = f16dst ? 2 : 4
    let shift = !far ? 0ul : rows ? far_shift(unit, 9000) : FAR_BIND
    return if (far && !far_room(t, dev, tag, [shift + FAR_PLANE_SLACK, shift + FAR_PLANE_SLACK]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        let nkvh = nheads / kv_mul
        let qd = nheads * hs
        let kvd = nkvh * hs
        let halfr = rot / 2
        let qkvd = qd + 2 * kvd
        let eps = 1.0e-6
        let lay = 1
        let laystride = 9000
        let k_one_row_off = 96    //! the one-row form's K and V rows bound this many elements into the arenas
        let v_one_row_off = 400
        let asz = rows ? 36000 : 400 + kvd
        var inscope qk, bias, w, tcos, tsin : array<float>
        var inscope rt : array<uint4>
        qk |> resize(nb * qkvd)
        bias |> resize(qkvd)
        w |> resize(2 * hs)
        tcos |> resize(nb * halfr)
        tsin |> resize(nb * halfr)
        rt |> resize(nb)
        for (k in range(nb * qkvd)) {
            qk[k] = 0.13 * float(k % 37) - 1.9
        }
        for (k in range(qkvd)) {
            bias[k] = hasbias ? 0.02 * float(k % 19) - 0.2 : 0.0
        }
        for (k in range(2 * hs)) {
            w[k] = 0.6 + 0.04 * float(k % 11)
        }
        for (k in range(nb * halfr)) {
            tcos[k] = cos(0.017 * float((k * 5) % 83))
            tsin[k] = sin(0.017 * float((k * 5) % 83))
        }
        for (r in range(nb)) {
            rt[r] = uint4(uint(r * 2496), uint(1008 + r * 2496), uint(laystride), uint(r + 2))   //! bases on a route step
        }
        var inscope want_qk := qk
        var inscope want_ka, want_va : array<float>
        want_ka |> resize(asz)
        want_va |> resize(asz)
        for (k in range(asz)) {
            want_ka[k] = -1000.0
            want_va[k] = -1000.0
        }
        for (r in range(nb)) {
            let qb = r * qkvd
            let kdst = rows ? int(rt[r].x) + lay * laystride + (int(rt[r].w) - 1) * kvd : k_one_row_off
            let vdst = rows ? int(rt[r].y) + lay * laystride + (int(rt[r].w) - 1) * kvd : v_one_row_off
            for (h in range(nheads)) {
                let hq = qkn_head_ref(qk, bias, qb + h * hs, h * hs, hs, hasbias, eps)
                for (e in range(hs)) {
                    want_qk[qb + h * hs + e] = w[e] * (hq.x[e] * hq.inv)
                }
            }
            rope_tab_ref(want_qk, qb, hs, rot, qd, neox, tcos, tsin, r * halfr)
            var inscope kv <- kv_rows_ref(qk, qb + qd, qk, qb + qd + kvd, bias, qd, qd + kvd, hasbias, w, hs, tcos, tsin, r * halfr, nkvh, hs,
                rot, neox, true, vmode, eps)
            for (k in range(kvd)) {
                want_ka[kdst + k] = kv.k[k]
                want_va[vdst + k] = kv.v[k]
            }
        }
        let bqk = mc |> io_(qk)
        let bka = f16dst ? (mc |> row_out(asz, float16(-1000.0), shift)) : (mc |> row_out(asz, -1000.0, shift))
        let bva = f16dst ? (mc |> row_out(asz, float16(-1000.0), shift)) : (mc |> row_out(asz, -1000.0, shift))
        let btc = mc |> in_(tcos)
        let bts = mc |> in_(tsin)
        let bw = mc |> in_(w)
        var inscope krt <- route_rows(rt, unit, far)
        let brt = mc |> in_plain(krt)
        let bbias = mc |> in_(bias)
        let esz = f16dst ? 2ul : 4ul
        var ka = GkQknRopeArgs(qd = uint(qd), kvd = uint(kvd), hs = uint(hs), half = uint(halfr), neox = neox ? 1u : 0u, nh = uint(nheads),
            layerbase = far && rows ? slice_lay(true, ring) : uint(lay), layr = slice_layr(far && rows, ring), kwoff = uint(hs), eps = eps, hasb = hasbias ? 1u : 0u, vfk = vmode == QKN_VFK ? 1u : 0u,
            vnorm = vmode == QKN_VNORM ? 1u : 0u, kvrow = uint(qkvd), qrow = uint(qkvd), cosrow = uint(halfr))
        let nwg = int64(nheads + (rows ? 2 : 1) * nkvh)   //! the rows stamps give the V rows workgroups of their own
        let b = fixed_array(bqk, bka, bva, btc, bw, bts, bbias, brt)
        var ran = false
        if (rows) {
            ran = (f16dst ? qkn_record_rows(t, mc, tag, stamp_of(@@enc_qkn_rope_b16), b, ka, nwg, int64(nb))
                : qkn_record_rows(t, mc, tag, stamp_of(@@enc_qkn_rope_b32), b, ka, nwg, int64(nb)))
        } else {
            let (kat, vat) = (uint64(k_one_row_off) * esz + shift, uint64(v_one_row_off) * esz + shift)
            ran = (f16dst ? qkn_record_one(t, mc, tag, stamp_of(@@enc_qkn_rope16), b, ka, nwg, kat, vat)
                : qkn_record_one(t, mc, tag, stamp_of(@@enc_qkn_rope32), b, ka, nwg, kat, vat))
        }
        return if (!ran)
        t |> success(moved_off(want_qk, qk, 3, BAR_FP), "{tag}: the normed q row differs from its input past the bar (the in-place compare has teeth)")
        check_buf(t, "{tag} q", mc.buf[bqk], want_qk, BAR_FP, Shape(row_width = hs))
        rope_arena_checks(t, mc, tag, f16dst, bka, bva, want_ka, want_va, shift)
    }
}

//! a gated model's [q | gate] rows: each row's q heads off `src` (rows `sstride` apart) under `attn_gate_row`'s gates
def private gated_q_rows(src : array<float>; nrows, sstride, nheads, hs : int) : array<float> {
    let qd = nheads * hs
    var inscope q <- [for (k in range(nrows * qd)); src[(k / qd) * sstride + k % qd]]
    return <- q_gate_plane(q, attn_gate_row(nrows * qd), hs)
}


[arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#metal-rope-store-rot")]
def private rpst_q8_gate(t : T?; var dev, queue; hs, nheads, kv_mul : int; neox, hasbias : bool; rot : int = 0; gated : bool = false; nv4 : bool = false;
                         far : bool = false) {
    let tag = "rpst_{nv4 ? "nv4" : "q8"} hs={hs} nh={nheads} kvm={kv_mul} neox={neox} bias={hasbias} rot={rot} gated={gated}{far ? " far" : ""}"
    return if (far && !far_room(t, dev, tag, [FAR_BIND_ROOM, FAR_BIND_ROOM]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_rpst_q8_c)
        let sn = stamp_of(@@enc_rpst_nv4_c)
        var pso = nv4 ? (mc |> keep_stamp(sn, err)) : (mc |> keep_stamp(st, err))
        let blkb = codec_block_bytes(nv4 ? "nv4" : "q8")
        return if (!pso_ok(t, tag, pso, err))
        let nkvh = nheads / kv_mul
        let qd = nheads * hs
        let kvd = nkvh * hs
        let half = rot > 0 ? rot / 2 : hs / 2   // the rope table row: rot/2 wide on a partial carrier
        let nblk = kvd / 32
        let npairs_q = qd / 2
        let nthreads = int(q8_store_threads(int64(qd), int64(kvd)))   // the dispatcher's own count: a thread a q pair, then a lane an element from the next simdgroup boundary
        var inscope qk, vsrc, bias, tcos, tsin : array<float>
        qk |> resize(qd + kvd)
        vsrc |> resize(kvd)
        bias |> resize(qd + 2 * kvd)
        tcos |> resize(half)
        tsin |> resize(half)
        for (k in range(qd + kvd)) {
            qk[k] = 0.17 * float(k % 43) - 2.7
        }
        for (k in range(kvd)) {
            vsrc[k] = 0.11 * float(k % 27) - 1.5
        }
        for (k in range(qd + 2 * kvd)) {
            bias[k] = hasbias ? 0.03 * float(k % 13) - 0.15 : 0.0
        }
        for (j in range(half)) {
            tcos[j] = cos(0.019 * float((j * 3) % 79))
            tsin[j] = sin(0.019 * float((j * 3) % 79))
        }
        var inscope qk_exp := qk
        var inscope v_exp := vsrc
        if (hasbias) {
            for (k in range(qd + kvd)) {
                qk_exp[k] += bias[k]
            }
            for (k in range(kvd)) {
                v_exp[k] += bias[qd + kvd + k]
            }
        }
        var inscope kwant, vwant : array<uint8>
        kwant |> resize(nblk * blkb)
        vwant |> resize(nblk * blkb)
        rope_tab_ref(qk_exp, 0, hs, rot, qd, neox, tcos, tsin)
        rope_tab_ref(qk_exp, qd, hs, rot, kvd, neox, tcos, tsin)
        unsafe {
            let dt = nv4 ? KVDtype.nvfp4 : KVDtype.q8_0
            kv_store_row(addr(kwant[0]), dt, int64(kvd), 0l, 0l, int64(kvd), addr<float const?>(qk_exp[qd]))
            kv_store_row(addr(vwant[0]), dt, int64(kvd), 0l, 0l, int64(kvd), addr<float const?>(v_exp[0]))
        }
        var inscope want_qk := qk
        for (k in range(qd)) {
            want_qk[k] = qk_exp[k]
        }
        let bqk = mc |> io_(qk)
        let bvs = mc |> in_(vsrc)
        let bkrow = mc |> row_out(nblk * blkb, uint8(0xA5), bind_at(far))
        let bvrow = mc |> row_out(nblk * blkb, uint8(0xA5), bind_at(far))
        let btc = mc |> in_(tcos)
        let bts = mc |> in_(tsin)
        let bbias = mc |> in_(bias)
        var ka = RopeStoreQ8Args(qd = uint(qd), head_size = uint(hs), npairs_q = uint(npairs_q),
            nblk = uint(nblk), neox = neox ? 1u : 0u, has_bias = hasbias ? 1u : 0u, rot = uint(rot), qhs = gated ? uint(2 * hs) : 0u)
        //! the gated arm: the q heads ride their [q | gate] rows 2 hs apart, the gates past them untouched, the projection row's q span unread
        var inscope qg <- gated_q_rows(qk, 1, 0, nheads, hs)
        var inscope qg_want <- gated_q_rows(want_qk, 1, 0, nheads, hs)
        let bqg = mc |> io_(qg)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            if (nv4) {
                stamp_run(sn, pso) {
                    invoke(sn.enc, enc, mc.buf[bqk], mc.buf[bvs], 0ul, mc.buf[bkrow], bind_at(far), mc.buf[bvrow], bind_at(far), mc.buf[btc], mc.buf[bts], mc.buf[bbias], ka,
                        gated ? mc.buf[bqg] : mc.buf[bqk], int64(nthreads))
                }
            } else {
                stamp_run(st, pso) {
                    invoke(st.enc, enc, mc.buf[bqk], mc.buf[bvs], 0ul, mc.buf[bkrow], bind_at(far), mc.buf[bkrow], mc.buf[bvrow], bind_at(far), mc.buf[bvrow], mc.buf[btc], mc.buf[bts], mc.buf[bbias], ka,
                        gated ? mc.buf[bqg] : mc.buf[bqk], int64(nthreads))
                }
            }
        }
        return if (!ran)
        if (gated) {
            check_buf(t, "{tag} q in the gated rows", mc.buf[bqg], qg_want, BAR_FP, Shape(row_width = 2 * hs))
            check_buf(t, "{tag} projection row untouched", mc.buf[bqk], qk, BAR_EXACT, Shape(row_width = hs))
        } else {
            check_buf(t, "{tag} q", mc.buf[bqk], want_qk, BAR_FP, Shape(row_width = hs))
        }
        check_buf_exact(t, "{tag} kbytes", mc.buf[mc |> row_seen(bkrow, bind_at(far))], kwant)
        check_buf_exact(t, "{tag} vbytes", mc.buf[mc |> row_seen(bvrow, bind_at(far))], vwant)
        row_low_untouched(t, mc, tag, [bkrow, bvrow], length(kwant), 1, bind_at(far))
    }
}


//! the K and V rows a head pass must leave off K rows at `kb` of `ks` and V rows at `vb` of `vs`, before any codec: each plus its
//! bias row (`hasbias`: `bias` at `kbb` / `vbb`), K normed under `w` from `woff` (`norm`) and roped on the cos and sin rows at
//! `tb`, V as `vmode` names it - the engine's CPU order
def private kv_rows_ref(ks : array<float>; kb : int; vs : array<float>; vb : int; bias : array<float>; kbb, vbb : int; hasbias : bool;
                        w : array<float>; woff : int; tcos, tsin : array<float>; tb, nkvh, hs, rot : int; neox, norm : bool; vmode : int;
                        eps : float) : tuple<k : array<float>; v : array<float>> {
    let kvd = nkvh * hs
    var k, v : array<float>
    k |> resize(kvd)
    v |> resize(kvd)
    for (h in range(nkvh)) {
        let hk = qkn_head_ref(ks, bias, kb + h * hs, kbb + h * hs, hs, hasbias, eps)
        let hv = qkn_head_ref(vs, bias, vb + h * hs, vbb + h * hs, hs, hasbias, eps)
        for (e in range(hs)) {
            k[h * hs + e] = norm ? w[woff + e] * (hk.x[e] * hk.inv) : hk.x[e]
            v[h * hs + e] = (vmode == QKN_VFK ? hk.x[e] * hk.inv : (vmode == QKN_VNORM ? hv.x[e] * hv.inv : hv.x[e]))
        }
    }
    rope_tab_ref(k, 0, hs, rot, kvd, neox, tcos, tsin, tb)
    return <- (k <- k, v <- v)
}

//! `kv_rows_ref` over the fused store's panels: panel row `prow`'s K and V, no bias, its cos and sin rows
def private kvstore_ref(ks, vs, w, tcos, tsin : array<float>; prow, nkvh, hs, rot : int; neox, norm : bool; vmode : int;
                        eps : float) : tuple<k : array<float>; v : array<float>> {
    let none : array<float>
    let kvd = nkvh * hs
    return <- kv_rows_ref(ks, prow * kvd, vs, prow * kvd, none, 0, 0, false, w, 0, tcos, tsin, prow * (rot / 2), nkvh, hs, rot, neox, norm,
        vmode, eps)
}

def private kvstore_gate(t : T?; var dev, queue; dt : KVDtype; rows, nkvh, hs, rot : int; neox, norm : bool; vmode : int; ring : bool;
                         far : bool = false) {
    let tag = "kvstore {dt} rows={rows} nkvh={nkvh} hs={hs} rot={rot} neox={neox} norm={norm} v={vmode} ring={ring}{far ? " far" : ""}"
    return if (far && !far_room(t, dev, tag, [FAR_BIND_ROOM, FAR_BIND_ROOM]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let s16 = stamp_of(@@enc_pf_kv_store_f16)
        let s32 = stamp_of(@@enc_pf_kv_store_f32)
        let sq = stamp_of(@@enc_pf_kv_store_q8)
        let sn = stamp_of(@@enc_pf_kv_store_nv4)
        let st = stamp_of(@@enc_pf_kv_store_tq4)
        var pso = (dt == KVDtype.f16 ? (mc |> keep_stamp(s16, err)) : (dt == KVDtype.f32 ? (mc |> keep_stamp(s32, err))
            : (dt == KVDtype.q8_0 ? (mc |> keep_stamp(sq, err)) : (dt == KVDtype.nvfp4 ? (mc |> keep_stamp(sn, err)) : (mc |> keep_stamp(st, err))))))
        return if (!pso_ok(t, tag, pso, err))
        let kvd = nkvh * hs
        let row0 = 2
        let pos0 = 5
        let nslots = ring ? 6 : pos0 + rows + 1   // a ring of six: positions 5, 6, 7 land at slots 5, 0, 1
        let halfr = rot / 2
        let rowb = int(kv_row_bytes(dt, int64(kvd)))
        let eps = 1e-5
        var inscope ks <- [for (k in range((row0 + rows) * kvd)); 0.17 * float(k % 43) - 2.7]
        var inscope vs <- [for (k in range((row0 + rows) * kvd)); 0.11 * float(k % 27) - 1.5]
        var inscope w <- [for (k in range(hs)); 0.6 + 0.04 * float(k % 11)]
        var inscope tcos <- [for (k in range((row0 + rows) * halfr)); cos(0.017 * float((k * 5) % 83))]
        var inscope tsin <- [for (k in range((row0 + rows) * halfr)); sin(0.017 * float((k * 5) % 83))]
        var inscope signs : array<float>
        tq4_fill_signs(signs, int64(hs))
        var inscope kwant, vwant : array<uint8>
        kwant |> resize(nslots * rowb)
        vwant |> resize(nslots * rowb)
        for (i in range(nslots * rowb)) {
            kwant[i] = 0xFFu8   //! a NaN half and float, an unwritten block's NaN scale
            vwant[i] = 0xFFu8
        }
        var inscope slots : array<int>
        var kmax, vmax = 0.0   //! the CPU rows' largest magnitudes, the bar's scale
        var inscope kraw : array<uint8>   //! tq4: the K rows quantized without their rotation, the rotation's control
        kraw |> resize(nslots * rowb)
        for (r in range(rows)) {
            var inscope ref <- kvstore_ref(ks, vs, w, tcos, tsin, row0 + r, nkvh, hs, rot, neox, norm, vmode, eps)
            let slot = ring ? (pos0 + r) % nslots : pos0 + r
            slots |> push(slot)
            for (e in range(kvd)) {
                kmax = max(kmax, abs(ref.k[e]))
                vmax = max(vmax, abs(ref.v[e]))
            }
            unsafe {
                if (dt == KVDtype.tq4) {
                    kv_store_row(addr(kraw[0]), dt, int64(kvd), int64(slot), 0l, int64(kvd), addr<float const?>(ref.k[0]))
                    for (h in range(nkvh)) {
                        fwht_signs_row(addr(ref.k[h * hs]), addr<float const?>(signs[0]), int64(hs))
                        fwht_signs_row(addr(ref.v[h * hs]), addr<float const?>(signs[0]), int64(hs))
                    }
                }
                kv_store_row(addr(kwant[0]), dt, int64(kvd), int64(slot), 0l, int64(kvd), addr<float const?>(ref.k[0]))
                kv_store_row(addr(vwant[0]), dt, int64(kvd), int64(slot), 0l, int64(kvd), addr<float const?>(ref.v[0]))
            }
        }
        let shift = bind_at(far)
        let bks = mc |> in_(ks)
        let bvs = mc |> in_(vs)
        let bw = mc |> in_(w)
        let bcos = mc |> in_(tcos)
        let bsin = mc |> in_(tsin)
        let bsg = mc |> in_(signs)
        let bkd = mc |> row_out(nslots * rowb, 0xFFu8, shift)
        let bvd = mc |> row_out(nslots * rowb, 0xFFu8, shift)
        var ka = PfKvStoreArgs(hs = uint(hs), kvd = uint(kvd), half = uint(halfr), neox = neox ? 1u : 0u,
            norm = norm ? 1u : 0u, eps = eps, v_from_k = vmode == QKN_VFK ? 1u : 0u, vnorm = vmode != QKN_VPLAIN ? 1u : 0u,
            row0 = uint(row0), pos0 = uint(pos0), ring = ring ? uint(nslots) : 0u)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let (k, v, bwn, c, s, kd, vd) = (mc.buf[bks], mc.buf[bvs], mc.buf[bw], mc.buf[bcos], mc.buf[bsin], mc.buf[bkd], mc.buf[bvd])
            let (nwg, nr, h64) = (2l * int64(nkvh), int64(rows), int64(hs))
            if (dt == KVDtype.f16) {
                stamp_run(s16, pso) {
                    invoke(s16.enc, enc, k, v, c, s, bwn, ka, kd, shift, vd, shift, nwg, nr, h64)
                }
            } elif (dt == KVDtype.f32) {
                stamp_run(s32, pso) {
                    invoke(s32.enc, enc, k, v, c, s, bwn, ka, kd, shift, vd, shift, nwg, nr, h64)
                }
            } elif (dt == KVDtype.q8_0) {
                stamp_run(sq, pso) {
                    invoke(sq.enc, enc, k, v, c, s, bwn, ka, kd, shift, vd, shift, kd, vd, nwg, nr, h64)
                }
            } elif (dt == KVDtype.nvfp4) {
                stamp_run(sn, pso) {
                    invoke(sn.enc, enc, k, v, c, s, bwn, ka, kd, shift, vd, shift, nwg, nr, h64)
                }
            } else {
                stamp_run(st, pso) {
                    invoke(st.enc, enc, k, v, c, s, bwn, ka, kd, shift, vd, shift, kd, vd, mc.buf[bsg], nwg, nr, h64)
                }
            }
        }
        return if (!ran)
        var inscope kgot <- buf_download(mc.buf[mc |> row_seen(bkd, shift)], nslots * rowb, type<uint8>)
        var inscope vgot <- buf_download(mc.buf[mc |> row_seen(bvd, shift)], nslots * rowb, type<uint8>)
        row_low_untouched(t, mc, tag, [bkd, bvd], nslots * rowb, 1, shift)
        //! a quant step of the codec over a row's largest magnitude
        let rel_quant_step = (dt == KVDtype.f32 ? 1e-5 : (dt == KVDtype.f16 ? 2e-3 : (dt == KVDtype.q8_0 ? 1.0 / 127.0 : 0.25)))
        var kdiff, vdiff = 0.0
        var worst_slot = -1
        var bytes_off = 0
        var first_off = -1
        var fill_kept = true
        for (slot in range(nslots)) {
            let written = find_index(slots, slot) >= 0
            for (i in range(rowb)) {
                let at = slot * rowb + i
                if (!written) {
                    fill_kept = fill_kept && kgot[at] == 0xFFu8 && vgot[at] == 0xFFu8
                } elif (kgot[at] != kwant[at] || vgot[at] != vwant[at]) {
                    bytes_off += (kgot[at] != kwant[at] ? 1 : 0) + (vgot[at] != vwant[at] ? 1 : 0)
                    first_off = first_off < 0 ? at : first_off
                }
            }
            continue if (!written)
            let dk = kv_row_max_diff(kgot, kwant, int64(slot * rowb), dt, int64(kvd))
            let dv = kv_row_max_diff(vgot, vwant, int64(slot * rowb), dt, int64(kvd))
            worst_slot = max(dk, dv) > max(kdiff, vdiff) ? slot : worst_slot
            kdiff = max(kdiff, dk)
            vdiff = max(vdiff, dv)
        }
        //! the controls' byte misses: each written row against the CPU bytes of the next one, and under tq4 the K rows quantized
        //! without their rotation
        var swapped_off = 0
        var raw_off = 0
        for (r in range(rows)) {
            let (a, b) = (slots[r] * rowb, slots[(r + 1) % rows] * rowb)
            for (i in range(rowb)) {
                swapped_off += (kgot[a + i] != kwant[b + i] ? 1 : 0) + (vgot[a + i] != vwant[b + i] ? 1 : 0)
                raw_off += kgot[a + i] != kraw[a + i] ? 1 : 0
            }
        }
        to_log(LOG_INFO, ("{tag}: K off by {kdiff} of {kmax}, V off by {vdiff} of {vmax}, the worst at slot {worst_slot}; {bytes_off} bytes of " +
            "{2 * rows * rowb} not the CPU codec's, the first at byte {first_off}; {swapped_off} off against the next row's\n"))
        t |> success(fill_kept, "{tag}: the slots no row reaches keep the fill")
        t |> success(kdiff <= rel_quant_step * kmax && vdiff <= rel_quant_step * vmax, "{tag}: the rows decode within a quant step of the CPU's (K {kdiff} of {kmax}, V {vdiff} of {vmax})")
        if (dt != KVDtype.f32) {   // an f32 row's bytes are its floats, an ulp apart where the sums' order differs
            t |> success(bytes_off * 50 <= 2 * rows * rowb, "{tag}: all but a fiftieth of the written bytes are the CPU codec's ({bytes_off} not)")
            t |> success(swapped_off * 50 > 2 * rows * rowb, "{tag}: each row against the next row's CPU bytes misses more than a fiftieth ({swapped_off}), the byte compare's control")
        }
        if (dt == KVDtype.tq4) {
            t |> success(raw_off * 50 > rows * rowb, "{tag}: the K rows quantized without their rotation are other bytes ({raw_off}), the rotation's control")
        }
        if (norm || rot > 0 || vmode != QKN_VPLAIN) {
            var inscope ref <- kvstore_ref(ks, vs, w, tcos, tsin, row0, nkvh, hs, rot, neox, norm, vmode, eps)
            var inscope off <- kvstore_ref(ks, vs, w, tcos, tsin, row0, nkvh, hs, rot, neox, !norm, vmode == QKN_VPLAIN ? QKN_VNORM : QKN_VPLAIN, eps)
            t |> success(all_finite(ref.k) && all_finite(ref.v) && all_finite(off.k) && all_finite(off.v), "{tag}: the control's rows are finite")
            var cdiff = 0.0
            for (e in range(kvd)) {
                cdiff = max(cdiff, max(abs(ref.k[e] - off.k[e]), abs(ref.v[e] - off.v[e])))
            }
            t |> success(cdiff > rel_quant_step * max(kmax, vmax), "{tag}: the rows with the norm and the V mode swapped land outside the bar ({cdiff})")
        }
    }
}

def private rpst_tq4_gate(t : T?; var dev, queue; hs, nheads, kv_mul : int; neox, hasbias : bool; rot : int = 0; gated : bool = false; far : bool = false;
                          huge : bool = false) {
    let tag = "rpst_tq4 hs={hs} nh={nheads} kvm={kv_mul} neox={neox} bias={hasbias} rot={rot} gated={gated}{far ? " far" : ""}{huge ? " huge" : ""}"
    return if (far && !far_room(t, dev, tag, [FAR_BIND_ROOM, FAR_BIND_ROOM]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_rpst_tq4_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let nkvh = nheads / kv_mul
        let qd = nheads * hs
        let kvd = nkvh * hs
        let half = rot > 0 ? rot / 2 : hs / 2   // the rope table row: rot/2 wide on a partial carrier
        let rowb = (kvd / 32) * 18
        var inscope qk, vsrc, bias, tcos, tsin, signs : array<float>
        qk |> resize(qd + kvd)
        vsrc |> resize(kvd)
        bias |> resize(qd + 2 * kvd)
        tcos |> resize(half)
        tsin |> resize(half)
        tq4_fill_signs(signs, int64(hs))
        for (k in range(qd + kvd)) {
            qk[k] = 0.15 * float(k % 47) - 2.9
        }
        for (k in range(kvd)) {   //! `huge`: V blocks whose scale passes the half's range
            vsrc[k] = (0.13 * float(k % 33) - 1.7) * (huge ? 1e6 : 1.0)
        }
        for (k in range(qd + 2 * kvd)) {
            bias[k] = hasbias ? 0.02 * float(k % 23) - 0.2 : 0.0
        }
        for (j in range(half)) {
            tcos[j] = cos(0.021 * float((j * 11) % 73))
            tsin[j] = sin(0.021 * float((j * 11) % 73))
        }
        var inscope qk_exp := qk
        var inscope v_exp := vsrc
        if (hasbias) {
            for (k in range(qd + kvd)) {
                qk_exp[k] += bias[k]
            }
            for (k in range(kvd)) {
                v_exp[k] += bias[qd + kvd + k]
            }
        }
        var inscope kwant, vwant : array<uint8>
        kwant |> resize(rowb)
        vwant |> resize(rowb)
        rope_tab_ref(qk_exp, 0, hs, rot, qd, neox, tcos, tsin)
        rope_tab_ref(qk_exp, qd, hs, rot, kvd, neox, tcos, tsin)
        unsafe {
            for (h in range(nheads)) {
                fwht_signs_row(addr(qk_exp[h * hs]), addr<float const?>(signs[0]), int64(hs))
            }
            for (h in range(nkvh)) {
                fwht_signs_row(addr(qk_exp[qd + h * hs]), addr<float const?>(signs[0]), int64(hs))
                fwht_signs_row(addr(v_exp[h * hs]), addr<float const?>(signs[0]), int64(hs))
            }
            quantize_tq4kv_row(addr(kwant[0]), addr<float const?>(qk_exp[qd]), int64(kvd))
            quantize_tq4kv_row(addr(vwant[0]), addr<float const?>(v_exp[0]), int64(kvd))
        }
        //! a block scale past the half's range stores as the half's largest (0x7BFF, 0xFBFF), where the CPU codec stores an infinity
        var clamped = 0
        for (b in range(kvd / 32)) {
            let hi = vwant[b * 18 + 1]
            if (vwant[b * 18] == 0x00u8 && (hi == 0x7Cu8 || hi == 0xFCu8)) {
                vwant[b * 18] = 0xFFu8
                vwant[b * 18 + 1] = hi == 0x7Cu8 ? 0x7Bu8 : 0xFBu8
                clamped++
            }
        }
        if (huge) {
            t |> success(clamped > 0, "{tag}: the V blocks' scales pass the half's range ({clamped} of {kvd / 32})")
        }
        var inscope want_qk := qk
        for (k in range(qd)) {
            want_qk[k] = qk_exp[k]
        }
        let bqk = mc |> io_(qk)
        let bvs = mc |> in_(vsrc)
        let bkrow = mc |> row_out(rowb, uint8(0xA5), bind_at(far))
        let bvrow = mc |> row_out(rowb, uint8(0xA5), bind_at(far))
        let btc = mc |> in_(tcos)
        let bts = mc |> in_(tsin)
        let bsg = mc |> in_(signs)
        let bbias = mc |> in_(bias)
        var ka = RopeStoreTq4Args(qd = uint(qd), head_size = uint(hs), nheads = uint(nheads),
            kv_mul = uint(kv_mul), neox = neox ? 1u : 0u, has_bias = hasbias ? 1u : 0u, rot = uint(rot), qhs = gated ? uint(2 * hs) : 0u)
        var inscope qg <- gated_q_rows(qk, 1, 0, nheads, hs)
        var inscope qg_want <- gated_q_rows(want_qk, 1, 0, nheads, hs)
        let bqg = mc |> io_(qg)
        let ntg = nheads + 2 * nkvh
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bqk], mc.buf[bvs], 0ul, mc.buf[bkrow], bind_at(far), mc.buf[bkrow], mc.buf[bvrow], bind_at(far), mc.buf[bvrow], mc.buf[btc], mc.buf[bts], mc.buf[bsg], mc.buf[bbias], ka,
                    gated ? mc.buf[bqg] : mc.buf[bqk], int64(ntg), int64(hs))
            }
        }
        return if (!ran)
        if (gated) {
            check_buf(t, "{tag} q in the gated rows", mc.buf[bqg], qg_want, BAR_FP, Shape(row_width = 2 * hs))
            check_buf(t, "{tag} projection row untouched", mc.buf[bqk], qk, BAR_EXACT, Shape(row_width = hs))
        } else {
            check_buf(t, "{tag} q", mc.buf[bqk], want_qk, BAR_FP, Shape(row_width = hs))
        }
        check_buf_exact(t, "{tag} kbytes", mc.buf[mc |> row_seen(bkrow, bind_at(far))], kwant)
        check_buf_exact(t, "{tag} vbytes", mc.buf[mc |> row_seen(bvrow, bind_at(far))], vwant)
        row_low_untouched(t, mc, tag, [bkrow, bvrow], length(kwant), 1, bind_at(far))
    }
}


def private rpst_b_gate(t : T?; var dev, queue; f16dst : bool; hs, nheads, kv_mul, rot, nb : int; neox, hasbias : bool; far : bool = false; ring : bool = false) {
    let tag = "rpst_b{f16dst ? 16 : 32} hs={hs} nh={nheads} kvm={kv_mul} rot={rot} nb={nb} neox={neox} bias={hasbias}{far ? " far" : ""}{ring ? " ring" : ""}"
    let unit = f16dst ? 2 : 4
    let shift = far ? far_shift(unit, 9000) : 0ul
    return if (far && !far_room(t, dev, tag, [shift + FAR_PLANE_SLACK, shift + FAR_PLANE_SLACK]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = f16dst ? stamp_of(@@enc_rpstb16_c) : stamp_of(@@enc_rpstb32_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let nkvh = nheads / kv_mul
        let qd = nheads * hs
        let kvd = nkvh * hs
        let halfr = rot / 2
        let npairs_q = qd / 2
        let npairs = (qd + kvd) / 2
        let qstride = qd + 2 * kvd
        let lay = 1
        let laystride = 9000
        let asz = 36000
        var inscope qk, bias, tcos, tsin : array<float>
        var inscope rt : array<uint4>
        qk |> resize(nb * qstride)
        bias |> resize(qd + 2 * kvd)
        tcos |> resize(nb * halfr)
        tsin |> resize(nb * halfr)
        rt |> resize(nb)
        for (k in range(nb * qstride)) {
            qk[k] = 0.11 * float(k % 53) - 2.4
        }
        for (k in range(qd + 2 * kvd)) {
            bias[k] = hasbias ? 0.03 * float(k % 17) - 0.25 : 0.0
        }
        for (k in range(nb * halfr)) {
            tcos[k] = cos(0.011 * float((k * 7) % 97))
            tsin[k] = sin(0.011 * float((k * 7) % 97))
        }
        for (r in range(nb)) {
            rt[r] = uint4(uint(r * 2496), uint(1008 + r * 2496), uint(laystride), uint(r + 2))   //! bases on a route step
        }
        // CPU: per row, bias -> rope q in the fused row, rope k -> the k arena, v third + bias -> the
        // v arena. Whole arenas compare against sentinel-filled expectations — stray writes are reds.
        var inscope want_qk := qk
        var inscope want_ka, want_va : array<float>
        want_ka |> resize(asz)
        want_va |> resize(asz)
        for (k in range(asz)) {
            want_ka[k] = -1000.0
            want_va[k] = -1000.0
        }
        for (r in range(nb)) {
            let qb = r * qstride
            if (hasbias) {
                for (k in range(qd + kvd)) {
                    want_qk[qb + k] += bias[k]
                }
            }
            rope_tab_ref(want_qk, qb, hs, rot, qd, neox, tcos, tsin, r * halfr)
            rope_tab_ref(want_qk, qb + qd, hs, rot, kvd, neox, tcos, tsin, r * halfr)
            let kdst = int(rt[r].x) + lay * laystride + (int(rt[r].w) - 1) * kvd
            let vdst = int(rt[r].y) + lay * laystride + (int(rt[r].w) - 1) * kvd
            for (k in range(kvd)) {
                want_ka[kdst + k] = want_qk[qb + qd + k]
                want_va[vdst + k] = qk[qb + qd + kvd + k] + (hasbias ? bias[qd + kvd + k] : 0.0)
            }
            // the kernel leaves the fused row's k and v thirds raw — undo the k-third rope/bias
            for (k in range(qd, qd + kvd)) {
                want_qk[qb + k] = qk[qb + k]
            }
        }
        let bqk = mc |> io_(qk)
        let bka = f16dst ? (mc |> row_out(asz, float16(-1000.0), shift)) : (mc |> row_out(asz, -1000.0, shift))
        let bva = f16dst ? (mc |> row_out(asz, float16(-1000.0), shift)) : (mc |> row_out(asz, -1000.0, shift))
        let btc = mc |> in_(tcos)
        let bts = mc |> in_(tsin)
        var inscope krt <- route_rows(rt, unit, far)
        let brt = mc |> in_plain(krt)
        let bbias = mc |> in_(bias)
        var ka = gk_rope_kv_args(int64(qd), int64(kvd), int64(hs), int64(npairs_q), int64(npairs), neox, hasbias, int64(rot),
            0l, 0l, int64(nb), int64(qstride), int64(qstride), int64(rot / 2), far ? int64(slice_lay(true, ring)) : int64(lay), layr = slice_layr(far, ring))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                //! the shared template's binds: the fused rows as q, k and v views, the region K and V arenas, the bias, the cos and sin rows, the row table
                invoke(st.enc, enc, mc.buf[bqk], mc.buf[bqk], mc.buf[bqk], 0ul, mc.buf[bka], 0ul, mc.buf[bva], 0ul, mc.buf[bbias], mc.buf[btc], 0ul, mc.buf[bts], mc.buf[brt], 0ul, ka, int64(npairs), int64(nb))
            }
        }
        return if (!ran)
        t |> success(moved_off(want_qk, qk, 3, BAR_FP), "{tag}: the roped q row differs from its input at a rotated index past the bar (the in-place compare has teeth)")
        check_buf(t, "{tag} q", mc.buf[bqk], want_qk, BAR_FP, Shape(row_width = qstride))
        rope_arena_checks(t, mc, tag, f16dst, bka, bva, want_ka, want_va, shift)
    }
}


def private rpst_bq8_gate(t : T?; var dev, queue; hs, nheads, kv_mul, nb : int; neox, hasbias : bool; rot : int = 0; gated : bool = false; nv4 : bool = false;
                          far : bool = false; ring : bool = false) {
    let tag = "rpst_b_{nv4 ? "nv4" : "q8"} hs={hs} nh={nheads} kvm={kv_mul} nb={nb} neox={neox} bias={hasbias} rot={rot} gated={gated}{far ? " far" : ""}{ring ? " ring" : ""}"
    let shift = far ? far_shift(1, 8192) : 0ul
    return if (far && !far_room(t, dev, tag, [shift + FAR_PLANE_SLACK]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_rpstb_q8_c)
        let sn = stamp_of(@@enc_rpstb_nv4_c)
        var pso = nv4 ? (mc |> keep_stamp(sn, err)) : (mc |> keep_stamp(st, err))
        return if (!pso_ok(t, tag, pso, err))
        let nkvh = nheads / kv_mul
        let qd = nheads * hs
        let kvd = nkvh * hs
        let half = rot > 0 ? rot / 2 : hs / 2   // the rope table row: rot/2 wide on a partial carrier
        let nblk = kvd / 32
        let rowb = nblk * codec_block_bytes(nv4 ? "nv4" : "q8")
        let npairs_q = qd / 2
        let nthreads = int(q8_store_threads(int64(qd), int64(kvd)))   // the dispatcher's own count: a thread a q pair, then a lane an element from the next simdgroup boundary
        let qstride = qd + 2 * kvd
        let lay = 1
        let laystride = 8192
        let asz = 28672
        var inscope qk, bias, tcos, tsin : array<float>
        var inscope rt : array<uint4>
        qk |> resize(nb * qstride)
        bias |> resize(qd + 2 * kvd)
        tcos |> resize(nb * half)
        tsin |> resize(nb * half)
        rt |> resize(nb + 1)
        for (k in range(nb * qstride)) {
            qk[k] = 0.19 * float(k % 59) - 3.1
        }
        for (k in range(qd + 2 * kvd)) {
            bias[k] = hasbias ? 0.02 * float(k % 21) - 0.18 : 0.0
        }
        for (k in range(nb * half)) {
            tcos[k] = cos(0.009 * float((k * 13) % 89))
            tsin[k] = sin(0.009 * float((k * 13) % 89))
        }
        rt[0] = uint4(0u, 0u, 0u, 1u)   //! a foreign lead row: the table binds one row past it, and a kernel reading from its start lands every row a slot off and one at arena byte 0
        for (r in range(nb)) {
            rt[r + 1] = uint4(uint(r * 1024), uint(16384 + r * 1024), uint(laystride), uint(r + 1))
        }
        var inscope want_qk := qk
        var inscope want_a : array<uint8>
        want_a |> resize(asz)
        for (k in range(asz)) {
            want_a[k] = uint8(0xA5)
        }
        unsafe {
            for (r in range(nb)) {
                let qb = r * qstride
                var inscope krow, vrow : array<float>
                krow |> resize(kvd)
                vrow |> resize(kvd)
                for (k in range(kvd)) {
                    krow[k] = qk[qb + qd + k] + (hasbias ? bias[qd + k] : 0.0)
                    vrow[k] = qk[qb + qd + kvd + k] + (hasbias ? bias[qd + kvd + k] : 0.0)
                }
                if (hasbias) {
                    for (k in range(qd)) {
                        want_qk[qb + k] += bias[k]
                    }
                }
                rope_tab_ref(want_qk, qb, hs, rot, qd, neox, tcos, tsin, r * half)
                rope_tab_ref(krow, 0, hs, rot, kvd, neox, tcos, tsin, r * half)
                let kb0b = int(rt[r + 1].x) + lay * laystride + (int(rt[r + 1].w) - 1) * rowb
                let vb0b = int(rt[r + 1].y) + lay * laystride + (int(rt[r + 1].w) - 1) * rowb
                let dt = nv4 ? KVDtype.nvfp4 : KVDtype.q8_0
                kv_store_row(addr(want_a[kb0b]), dt, int64(kvd), 0l, 0l, int64(kvd), addr<float const?>(krow[0]))
                kv_store_row(addr(want_a[vb0b]), dt, int64(kvd), 0l, 0l, int64(kvd), addr<float const?>(vrow[0]))
            }
        }
        let bqk = mc |> io_(qk)
        let barena = mc |> row_out(asz, uint8(0xA5), shift)
        let btc = mc |> in_(tcos)
        let bts = mc |> in_(tsin)
        var inscope krt <- route_rows(rt, 1, far)
        let brt = mc |> in_plain(krt)
        let bbias = mc |> in_(bias)
        var ka = RopeStoreBQ8Args(lay = far ? slice_lay(true, ring) : uint(lay), layr = slice_layr(far, ring), nblk = uint(nblk), qd = uint(qd), head_size = uint(hs),
            npairs_q = uint(npairs_q), qstride = uint(qstride), neox = neox ? 1u : 0u, has_bias = hasbias ? 1u : 0u, rot = uint(rot),
            qhs = gated ? uint(2 * hs) : 0u, qrow = gated ? uint(2 * qd) : 0u)
        var inscope qg <- gated_q_rows(qk, nb, qstride, nheads, hs)
        var inscope qg_want <- gated_q_rows(want_qk, nb, qstride, nheads, hs)
        let bqg = mc |> io_(qg)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            if (nv4) {
                stamp_run(sn, pso) {
                    invoke(sn.enc, enc, mc.buf[bqk], mc.buf[barena], mc.buf[barena], mc.buf[btc], mc.buf[bts], mc.buf[brt], ROUTE_ROW_BYTES, mc.buf[bbias], ka,
                        gated ? mc.buf[bqg] : mc.buf[bqk], int64(nthreads), int64(nb))
                }
            } else {
                stamp_run(st, pso) {
                    invoke(st.enc, enc, mc.buf[bqk], mc.buf[barena], mc.buf[barena], mc.buf[barena], mc.buf[barena], mc.buf[btc], mc.buf[bts], mc.buf[brt], ROUTE_ROW_BYTES, mc.buf[bbias], ka,
                        gated ? mc.buf[bqg] : mc.buf[bqk], int64(nthreads), int64(nb))
                }
            }
        }
        return if (!ran)
        if (gated) {
            check_buf(t, "{tag} q in the gated rows", mc.buf[bqg], qg_want, BAR_FP, Shape(row_width = 2 * hs))
            check_buf(t, "{tag} projection rows untouched", mc.buf[bqk], qk, BAR_EXACT, Shape(row_width = qstride))
        } else {
            check_buf(t, "{tag} q", mc.buf[bqk], want_qk, BAR_FP, Shape(row_width = qstride))
        }
        byte_arena_checks(t, mc, tag, barena, want_a, shift)
    }
}


def private rpst_btq4_gate(t : T?; var dev, queue; hs, nheads, kv_mul, nb : int; neox, hasbias : bool; rot : int = 0; gated : bool = false;
                           far : bool = false; ring : bool = false) {
    let tag = "rpst_b_tq4 hs={hs} nh={nheads} kvm={kv_mul} nb={nb} neox={neox} bias={hasbias} rot={rot} gated={gated}{far ? " far" : ""}{ring ? " ring" : ""}"
    let shift = far ? far_shift(1, 8192) : 0ul
    return if (far && !far_room(t, dev, tag, [shift + FAR_PLANE_SLACK]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_rpstb_tq4_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let nkvh = nheads / kv_mul
        let qd = nheads * hs
        let kvd = nkvh * hs
        let half = rot > 0 ? rot / 2 : hs / 2   // the rope table row: rot/2 wide on a partial carrier
        let rowb = (kvd / 32) * 18
        let qstride = qd + 2 * kvd
        let lay = 1
        let laystride = 8192
        let asz = 28672
        var inscope qk, bias, tcos, tsin, signs : array<float>
        var inscope rt : array<uint4>
        qk |> resize(nb * qstride)
        bias |> resize(qd + 2 * kvd)
        tcos |> resize(nb * half)
        tsin |> resize(nb * half)
        tq4_fill_signs(signs, int64(hs))
        rt |> resize(nb + 1)
        for (k in range(nb * qstride)) {
            qk[k] = 0.21 * float(k % 61) - 3.3
        }
        for (k in range(qd + 2 * kvd)) {
            bias[k] = hasbias ? 0.02 * float(k % 25) - 0.22 : 0.0
        }
        for (k in range(nb * half)) {
            tcos[k] = cos(0.007 * float((k * 17) % 101))
            tsin[k] = sin(0.007 * float((k * 17) % 101))
        }
        rt[0] = uint4(0u, 0u, 0u, 1u)   //! a foreign lead row: the table binds one row past it, and a kernel reading from its start lands every row a slot off and one at arena byte 0
        for (r in range(nb)) {
            rt[r + 1] = uint4(uint(r * 1024), uint(16384 + r * 1024), uint(laystride), uint(r + 1))
        }
        var inscope want_qk := qk
        var inscope want_a : array<uint8>
        want_a |> resize(asz)
        for (k in range(asz)) {
            want_a[k] = uint8(0xA5)
        }
        unsafe {
            for (r in range(nb)) {
                let qb = r * qstride
                var inscope krow, vrow : array<float>
                krow |> resize(kvd)
                vrow |> resize(kvd)
                for (k in range(kvd)) {
                    krow[k] = qk[qb + qd + k] + (hasbias ? bias[qd + k] : 0.0)
                    vrow[k] = qk[qb + qd + kvd + k] + (hasbias ? bias[qd + kvd + k] : 0.0)
                }
                if (hasbias) {
                    for (k in range(qd)) {
                        want_qk[qb + k] += bias[k]
                    }
                }
                rope_tab_ref(want_qk, qb, hs, rot, qd, neox, tcos, tsin, r * half)
                rope_tab_ref(krow, 0, hs, rot, kvd, neox, tcos, tsin, r * half)
                for (h in range(nheads)) {
                    fwht_signs_row(addr(want_qk[qb + h * hs]), addr<float const?>(signs[0]), int64(hs))
                }
                for (h in range(nkvh)) {
                    fwht_signs_row(addr(krow[h * hs]), addr<float const?>(signs[0]), int64(hs))
                    fwht_signs_row(addr(vrow[h * hs]), addr<float const?>(signs[0]), int64(hs))
                }
                let kb0b = int(rt[r + 1].x) + lay * laystride + (int(rt[r + 1].w) - 1) * rowb
                let vb0b = int(rt[r + 1].y) + lay * laystride + (int(rt[r + 1].w) - 1) * rowb
                quantize_tq4kv_row(addr(want_a[kb0b]), addr<float const?>(krow[0]), int64(kvd))
                quantize_tq4kv_row(addr(want_a[vb0b]), addr<float const?>(vrow[0]), int64(kvd))
            }
        }
        let bqk = mc |> io_(qk)
        let barena = mc |> row_out(asz, uint8(0xA5), shift)
        let btc = mc |> in_(tcos)
        let bts = mc |> in_(tsin)
        let bsg = mc |> in_(signs)
        var inscope krt <- route_rows(rt, 1, far)
        let brt = mc |> in_plain(krt)
        let bbias = mc |> in_(bias)
        var ka = RopeStoreBTq4Args(lay = far ? slice_lay(true, ring) : uint(lay), layr = slice_layr(far, ring), qd = uint(qd), head_size = uint(hs), nheads = uint(nheads),
            kv_mul = uint(kv_mul), qstride = uint(qstride), neox = neox ? 1u : 0u, has_bias = hasbias ? 1u : 0u, rot = uint(rot),
            qhs = gated ? uint(2 * hs) : 0u, qrow = gated ? uint(2 * qd) : 0u)
        var inscope qg <- gated_q_rows(qk, nb, qstride, nheads, hs)
        var inscope qg_want <- gated_q_rows(want_qk, nb, qstride, nheads, hs)
        let bqg = mc |> io_(qg)
        let ntg = nheads + 2 * nkvh
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bqk], mc.buf[barena], mc.buf[barena], mc.buf[barena], mc.buf[barena], mc.buf[btc], mc.buf[bts], mc.buf[bsg], mc.buf[brt], ROUTE_ROW_BYTES, mc.buf[bbias], ka,
                    gated ? mc.buf[bqg] : mc.buf[bqk], int64(ntg), int64(nb), int64(hs))
            }
        }
        return if (!ran)
        if (gated) {
            check_buf(t, "{tag} q in the gated rows", mc.buf[bqg], qg_want, BAR_FP, Shape(row_width = 2 * hs))
            check_buf(t, "{tag} projection rows untouched", mc.buf[bqk], qk, BAR_EXACT, Shape(row_width = qstride))
        } else {
            check_buf(t, "{tag} q", mc.buf[bqk], want_qk, BAR_FP, Shape(row_width = qstride))
        }
        byte_arena_checks(t, mc, tag, barena, want_a, shift)
    }
}


//! The tq4 rotation of `nrows` query rows from row `lead` of the source plane into a scratch plane's first rows
//! (`enc_fwht_sign_c`) against `fwht_signs_row`: the rows ahead of `lead` NaN, the floats past a row's heads and the rows
//! past `nrows` the fill
def private sign_gate(t : T?; var dev, queue; hs, nheads, nrows, pad, lead : int) {
    let tag = "fwht_sign hs={hs} nh={nheads} rows={nrows} pad={pad} lead={lead}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_fwht_sign_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let qstride = nheads * hs + pad
        var inscope signs : array<float>
        tq4_fill_signs(signs, int64(hs))
        var inscope src <- [for (k in range((lead + nrows) * qstride)); k < lead * qstride ? NAN_SENTINEL : 0.23 * float(k % 67) - 3.5]
        let fill = -1000.0
        var inscope want <- [for (k in range((nrows + 1) * qstride)); k < nrows * qstride && k % qstride < nheads * hs ? src[lead * qstride + k] : fill]
        unsafe {
            for (r in range(nrows)) {
                for (h in range(nheads)) {
                    fwht_signs_row(addr(want[r * qstride + h * hs]), addr<float const?>(signs[0]), int64(hs))
                }
            }
        }
        let bsrc = mc |> in_(src)
        let bdst = mc |> out_words((nrows + 1) * qstride, fill)
        let bsg = mc |> in_(signs)
        let bhs = mc |> in_plain([uint(hs)])
        let bqs = mc |> in_plain([uint(qstride)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bsrc], uint64(lead * qstride * 4), mc.buf[bdst], mc.buf[bsg], mc.buf[bhs], mc.buf[bqs], int64(nheads), int64(nrows), int64(hs))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bdst], want, BAR_FP, Shape(row_width = qstride))
    }
}

def private unsign_gate(t : T?; var dev, queue; hs, nheads, nrows, pad : int; gated : bool = false) {
    let tag = "fwht_unsign hs={hs} nh={nheads} rows={nrows} pad={pad} gated={gated}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_unsign_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let qstride = nheads * hs + pad
        var inscope yo, signs : array<float>
        yo |> resize(nrows * qstride)
        tq4_fill_signs(signs, int64(hs))
        for (k in range(nrows * qstride)) {
            yo[k] = 0.23 * float(k % 67) - 3.5
        }
        var inscope want := yo
        unsafe {
            for (r in range(nrows)) {
                for (h in range(nheads)) {
                    fwht_unsign_row(addr(want[r * qstride + h * hs]), addr<float const?>(signs[0]), int64(hs))
                }
            }
        }
        //! the gated arm: each head's output under its gate's sigmoid after the un-rotation, the gates in [q | gate] rows
        let qd = nheads * hs
        var inscope gate <- attn_gate_row(nrows * qd)
        var inscope qg <- q_gate_plane(attn_q_row(nrows * qd), gate, hs)
        var inscope want_g := want
        for (r in range(nrows)) {
            var inscope grow <- gated_rows([for (e in range(qd)); want[r * qstride + e]], [for (e in range(qd)); gate[r * qd + e]])
            for (e in range(qd)) {
                want_g[r * qstride + e] = grow[e]
            }
        }
        let byo = mc |> io_(yo)
        let bsg = mc |> in_(signs)
        let bhs = mc |> in_plain([uint(hs)])
        let bqs = mc |> in_plain([uint(qstride)])
        let bqg = mc |> in_(qg)
        let bgs = mc |> in_plain([gated ? uint(2 * qd) : 0u])   //! a zero stride is the ungated form, the gate rows bound but unread
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[byo], 0ul, mc.buf[bsg], mc.buf[bhs], mc.buf[bqs], mc.buf[bqg], mc.buf[bgs], int64(nheads), int64(nrows), int64(hs))
            }
        }
        return if (!ran)
        if (gated) {
            t |> success(check_count(want_g, want, BAR_FP) * 2 > length(want), "{tag}: the gate moves most of the un-rotated rows past the bar (the gated compare has teeth)")
            check_buf(t, tag, mc.buf[byo], want_g, BAR_FP, Shape(row_width = qstride))
        } else {
            check_buf(t, tag, mc.buf[byo], want, BAR_FP, Shape(row_width = qstride))
        }
    }
}

[test(description = "The tile attention's gates as pure functions: the step gate on each side of the far count, off under a negative one, with the packed stamp's one-stream and five-query floors; the model gate's f16, sinks, cap and gated-q arms; the layer gate's heads, chunks, window and ring; the piece count's 64-key steps under its cap of 128, and the partial plane's wider entry count.")]
def test_metal_attn_tile_gates(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        t |> run("the step gate: the far count, and the packed stamp's floors") <| @(t : T?) {
            t |> success(attn_tile_step_ok(1l, 1l, 8l, 8192l, 8192l, false), "one row at the far count takes the plain stamp")
            t |> success(!attn_tile_step_ok(8l, 1l, 8l, 8191l, 8192l, false), "a key under the far count keeps the fused form")
            t |> success(!attn_tile_step_ok(8l, 1l, 8l, 1000000l, -1l, false), "a negative far count turns the form off")
            t |> success(attn_tile_step_ok(1l, 1l, 8l, 1l, 0l, false), "a far count of 0 takes every step")
            t |> success(attn_tile_step_ok(4l, 4l, 8l, 8192l, 8192l, false), "the plain stamp takes the rows of several streams")
            t |> success(!attn_tile_step_ok(4l, 2l, 4l, 8192l, 8192l, true), "the packed stamp refuses two streams' rows")
            t |> success(!attn_tile_step_ok(1l, 1l, 4l, 8192l, 8192l, true), "the packed stamp refuses four queries a K/V head")
            t |> success(attn_tile_step_ok(1l, 1l, 6l, 8192l, 8192l, true), "the packed stamp takes six queries a K/V head")
            t |> success(attn_tile_step_ok(2l, 1l, 4l, 8192l, 8192l, true), "the packed stamp takes two rows of four")
            t |> equal(attn_tile_far_pieces(1l, 1l, 64l, 8l, 128l, 8191l), 0l, "a family's step under the far count keeps the fused form")
            t |> success(attn_tile_far_pieces(1l, 1l, 64l, 8l, 128l, 8192l) > 0l, "... and takes the plain stamp from it on")
            t |> equal(attn_tile_far_pieces(1l, 1l, 32l, 8l, 64l, 9000l), 0l, "a head of 64 has no tile")
            t |> equal(attn_tile_far_pieces(1l, 1l, 24l, 4l, 256l, 9000l), 0l, "six queries a K/V head are not the plain stamp's")
            t |> success(attn_tile_far_pieces(1l, 1l, 24l, 4l, 256l, 9000l, true) > 0l, "... but the packed one's")
            t |> success(!attn_tile_step_ok(2l, 1l, 4l, 8191l, 8192l, true), "the packed stamp keeps the far count")
        }
        t |> run("the model gate: an f16 region, no sinks, no cap, a gated q on the packed stamp read in place") <| @(t : T?) {
            t |> success(attn_tile_model_ok(true, false, false, false, false, false), "a plain f16 model has a stamp")
            t |> success(!attn_tile_model_ok(false, false, false, false, false, false), "a block-codec region has none")
            t |> success(!attn_tile_model_ok(true, true, false, false, false, false), "attention sinks have none")
            t |> success(!attn_tile_model_ok(true, false, true, false, false, true), "a logit cap has none")
            t |> success(!attn_tile_model_ok(true, false, false, true, true, false), "a gated q has no plain stamp")
            t |> success(attn_tile_model_ok(true, false, false, true, true, true), "a gated q read in place has the packed stamp")
            t |> success(!attn_tile_model_ok(true, false, false, true, false, true), "a gated q not read in place has none")
        }
        t |> run("the layer gate: heads of 128 to 512, whole chunks of eight on the plain stamp, no window, no ring") <| @(t : T?) {
            t |> success(attn_tile_layer_ok(128l, 8l, 0u, 0u) && attn_tile_layer_ok(256l, 16l, 0u, 0u) && attn_tile_layer_ok(512l, 8l, 0u, 0u), "the plain heads")
            t |> success(!attn_tile_layer_ok(64l, 8l, 0u, 0u), "a head of 64 has no stamp")
            t |> success(!attn_tile_layer_ok(128l, 4l, 0u, 0u), "four q heads a K/V head have no plain stamp")
            t |> success(attn_tile_layer_ok(128l, 4l, 0u, 0u, true) && attn_tile_layer_ok(256l, 6l, 0u, 0u, true), "... and have the packed one")
            t |> success(!attn_tile_layer_ok(512l, 8l, 0u, 0u, true), "a head of 512 has no packed stamp")
            t |> success(!attn_tile_layer_ok(128l, 8l, 30u, 0u), "a window keeps the fused form")
            t |> success(!attn_tile_layer_ok(128l, 8l, 0u, 1u), "a ring keeps the fused form")
            t |> success(!attn_tile_layer_ok(128l, 0l, 0u, 0u, true), "no q head, no stamp")
        }
        t |> run("the piece count and the partial plane's entries") <| @(t : T?) {
            t |> equal(attn_tile_pieces(0l), 1l, "no key is one piece")
            t |> equal(attn_tile_pieces(64l), 1l, "a whole step is one piece")
            t |> equal(attn_tile_pieces(65l), 2l, "a key past it opens the second")
            t |> equal(attn_tile_pieces(8192l), 128l, "128 steps are 128 pieces")
            t |> equal(attn_tile_pieces(100000l), 128l, "the cap holds past them")
            t |> equal(attn_step_pieces(100000l, 0l, 2l), 128l, "no raced count: the most pieces")
            t |> equal(attn_step_pieces(100000l, 188l, 2l), 94l, "a raced count shared over the grid's other dimensions")
            t |> equal(attn_step_pieces(100000l, 240l, 4l), 60l, "... a larger factor, fewer pieces")
            t |> equal(attn_step_pieces(100000l, 188l, 400l), 1l, "a factor past the count is one piece")
            t |> equal(attn_step_pieces(1000l, 188l, 2l), 16l, "a row with fewer steps than the count keeps a step a piece")
            t |> equal(attn_step_pieces(100000l, 1000l, 2l), 128l, "a count past the plane's depth keeps the most")
            t |> equal(attn_d_entries(16l, 0l), 16l, "no tile stamp: the fused form's groups")
            t |> equal(attn_d_entries(16l, 8192l), 128l, "the tile form's pieces where they are more")
            t |> equal(attn_d_entries(16l, 200l), 16l, "the fused form's groups where they are more")
        }
    }
}

[test(description = "The fused Metal rope + KV-store kernels (flat, q/k-norm, batched, partial and gated rope, the tq4 rotation and un-rotation) match the CPU rope and codec seam: f32 rows within 1e-4 and f16 regions within 1e-3 relative, q8, tq4 and nvfp4 bytes exact, inputs untouched")]
def test_metal_rope_store_kernels(t : T?) {
    t |> run("fused rope + KV-store kernels == the CPU rope/codec seam (all four regions, flat/head/batched)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_gate(t) $(var dev : MetalDevice?; var queue : MetalCommandQueue?) {
                // flat f16/f32: NORM + NEOX + partial-NEOX (the qwen35 shape), bias on/off
                rpst_flat_gate(t, dev, queue, true, 64, 4, 2, 64, false, true)
                rpst_flat_gate(t, dev, queue, true, 64, 4, 2, 64, true, false)
                rpst_flat_gate(t, dev, queue, true, 64, 4, 2, 32, true, false)
                rpst_flat_gate(t, dev, queue, false, 64, 4, 2, 64, true, true)
                rpst_flat_gate(t, dev, queue, false, 64, 4, 2, 64, false, false)
                // the fused q/k norm form, one row and rows: NORM, NEOX, the partial NEOX of qwen35, the wide heads, the three V forms
                for (f16dst in fixed_array(true, false)) {
                    for (rows in fixed_array(false, true)) {
                        let nb = rows ? 3 : 1
                        qkn_gate(t, dev, queue, f16dst, rows, 64, 4, 2, 64, nb, true, true, QKN_VPLAIN)
                        qkn_gate(t, dev, queue, f16dst, rows, 128, 4, 2, 128, nb, false, false, QKN_VPLAIN)
                        qkn_gate(t, dev, queue, f16dst, rows, 256, 2, 2, 64, nb, true, false, QKN_VPLAIN)
                        qkn_gate(t, dev, queue, f16dst, rows, 256, 2, 1, 256, nb, true, false, QKN_VNORM)
                        qkn_gate(t, dev, queue, f16dst, rows, 512, 2, 2, 512, nb, true, false, QKN_VFK)
                        qkn_gate(t, dev, queue, f16dst, rows, 96, 4, 2, 96, nb, true, true, QKN_VNORM)
                    }
                }
                // quantized regions: byte-exact vs quantize_q8kv_row / quantize_tq4kv_row
                rpst_q8_gate(t, dev, queue, 64, 4, 2, true, true)
                rpst_q8_gate(t, dev, queue, 64, 4, 2, false, false)
                //! a q span off the 32-pair lattice (three heads of 96: 144 pairs): the K/V lanes start at the next simdgroup boundary past it
                rpst_q8_gate(t, dev, queue, 96, 3, 3, true, false)
                rpst_bq8_gate(t, dev, queue, 96, 3, 3, 2, false, true)
                for (dt in [KVDtype.f16, KVDtype.f32, KVDtype.q8_0, KVDtype.nvfp4, KVDtype.tq4]) {
                    kvstore_gate(t, dev, queue, dt, 3, 2, 128, 128, true, true, QKN_VPLAIN, false)
                    kvstore_gate(t, dev, queue, dt, 3, 4, 64, 64, false, false, QKN_VNORM, true)
                    kvstore_gate(t, dev, queue, dt, 3, 2, 256, 64, true, true, QKN_VFK, true)
                    kvstore_gate(t, dev, queue, dt, 2, 1, 512, 512, true, true, QKN_VNORM, false)
                    if (dt != KVDtype.tq4) {
                        kvstore_gate(t, dev, queue, dt, 3, 2, 96, 96, false, true, QKN_VPLAIN, false)
                    }
                }
                rpst_tq4_gate(t, dev, queue, 64, 4, 2, true, true)
                rpst_tq4_gate(t, dev, queue, 64, 4, 2, false, false)
                rpst_tq4_gate(t, dev, queue, 64, 4, 2, false, false, huge = true)   //! the scale clamps to the half's range
                // the partial carrier (qwen35: rope 64 of head 256) on both block codecs, the neox flag either way
                rpst_q8_gate(t, dev, queue, 256, 2, 2, true, true, 64)
                rpst_q8_gate(t, dev, queue, 256, 2, 2, false, false, 64)
                rpst_tq4_gate(t, dev, queue, 256, 2, 2, true, false, 64)
                rpst_tq4_gate(t, dev, queue, 256, 2, 2, false, true, 64)
                // the whole head named as the prefix (rot == head_size, what every full-rope layer sends): the same bytes as the default
                rpst_q8_gate(t, dev, queue, 64, 4, 2, true, true, 64)
                rpst_tq4_gate(t, dev, queue, 64, 4, 2, false, false, 64)
                // batched twins: row tables + whole-arena sentinel compares
                rpst_b_gate(t, dev, queue, true, 64, 4, 2, 64, 3, true, true)
                rpst_b_gate(t, dev, queue, true, 64, 4, 2, 64, 2, false, false)
                rpst_b_gate(t, dev, queue, false, 64, 4, 2, 32, 2, true, false)
                rpst_bq8_gate(t, dev, queue, 64, 4, 2, 3, true, false)
                rpst_bq8_gate(t, dev, queue, 64, 4, 2, 2, false, true)
                rpst_btq4_gate(t, dev, queue, 64, 4, 2, 2, true, true)
                rpst_btq4_gate(t, dev, queue, 64, 4, 2, 2, false, false)
                // the partial carrier's batched twins: per-row rope rows rot/2 wide
                rpst_bq8_gate(t, dev, queue, 256, 2, 2, 3, true, true, 64)
                rpst_bq8_gate(t, dev, queue, 256, 2, 2, 2, false, false, 64)
                rpst_btq4_gate(t, dev, queue, 256, 2, 2, 2, true, false, 64)
                rpst_btq4_gate(t, dev, queue, 256, 2, 2, 3, false, true, 64)
                rpst_bq8_gate(t, dev, queue, 64, 4, 2, 3, true, false, 64)
                rpst_btq4_gate(t, dev, queue, 64, 4, 2, 2, true, true, 64)
                // the tq4 un-rotate partner
                unsign_gate(t, dev, queue, 64, 4, 3, 32)
                unsign_gate(t, dev, queue, 128, 2, 1, 0)
                sign_gate(t, dev, queue, 256, 3, 5, 0, 2)
                sign_gate(t, dev, queue, 128, 4, 3, 36, 0)
                //! a gated model's q rows (qwen35: head 256, rope 64): the [q | gate] heads roped and rotated in their own rows, the gate after the un-rotation
                rpst_q8_gate(t, dev, queue, 256, 2, 2, true, false, 64, true)
                rpst_q8_gate(t, dev, queue, 64, 4, 2, false, true, 0, true)
                rpst_q8_gate(t, dev, queue, 64, 4, 2, true, true, nv4 = true)
                rpst_q8_gate(t, dev, queue, 64, 4, 2, false, false, nv4 = true)
                rpst_q8_gate(t, dev, queue, 256, 2, 2, true, true, 64, nv4 = true)
                rpst_q8_gate(t, dev, queue, 256, 2, 2, true, false, 64, true, nv4 = true)
                rpst_tq4_gate(t, dev, queue, 256, 2, 2, true, false, 64, true)
                rpst_tq4_gate(t, dev, queue, 64, 4, 2, false, true, 0, true)
                rpst_bq8_gate(t, dev, queue, 256, 2, 2, 3, true, false, 64, true)
                rpst_bq8_gate(t, dev, queue, 64, 4, 2, 3, true, false, nv4 = true)
                rpst_bq8_gate(t, dev, queue, 64, 4, 2, 2, false, true, nv4 = true)
                rpst_bq8_gate(t, dev, queue, 256, 2, 2, 3, true, true, 64, nv4 = true)
                rpst_bq8_gate(t, dev, queue, 256, 2, 2, 3, true, false, 64, true, nv4 = true)
                rpst_btq4_gate(t, dev, queue, 256, 2, 2, 2, true, false, 64, true)
                unsign_gate(t, dev, queue, 256, 2, 3, 0, true)
                unsign_gate(t, dev, queue, 64, 4, 2, 32, true)
                for (f16dst in fixed_array(true, false)) {
                    rpst_b_gate(t, dev, queue, f16dst, 64, 4, 2, 64, 3, true, true, far = true)
                    qkn_gate(t, dev, queue, f16dst, true, 128, 4, 2, 128, 3, false, false, QKN_VPLAIN, far = true)
                    rpst_b_gate(t, dev, queue, f16dst, 64, 4, 2, 64, 3, true, true, far = true, ring = true)
                    qkn_gate(t, dev, queue, f16dst, true, 128, 4, 2, 128, 3, false, false, QKN_VPLAIN, far = true, ring = true)
                }
                rpst_bq8_gate(t, dev, queue, 64, 4, 2, 3, true, false, far = true)
                for (f16dst in fixed_array(true, false)) {
                    rpst_flat_gate(t, dev, queue, f16dst, 64, 4, 2, 64, true, true, far = true)
                    qkn_gate(t, dev, queue, f16dst, false, 128, 4, 2, 128, 1, false, false, QKN_VPLAIN, far = true)
                }
                rpst_q8_gate(t, dev, queue, 64, 4, 2, true, true, far = true)
                rpst_q8_gate(t, dev, queue, 64, 4, 2, true, true, nv4 = true, far = true)
                rpst_tq4_gate(t, dev, queue, 64, 4, 2, true, true, far = true)
                for (dt in [KVDtype.f16, KVDtype.q8_0, KVDtype.nvfp4, KVDtype.tq4]) {
                    kvstore_gate(t, dev, queue, dt, 3, 2, 128, 128, true, true, QKN_VPLAIN, true, far = true)
                }
                rpst_bq8_gate(t, dev, queue, 64, 4, 2, 3, true, false, nv4 = true, far = true)
                rpst_btq4_gate(t, dev, queue, 64, 4, 2, 2, true, true, far = true)
                rpst_bq8_gate(t, dev, queue, 64, 4, 2, 3, true, false, nv4 = true, far = true, ring = true)
                rpst_btq4_gate(t, dev, queue, 64, 4, 2, 2, true, true, far = true, ring = true)
            }
        } else {
            t |> skip("das_metal is not built on this platform; rope-store kernel checks skipped")
        }
    }
}

// The QSA indexer's kernels (`MetalQsaProj` .. `MetalQsaSelect`, `MetalSqAttnGatherF16`) against CPU forms written from the
// indexer's math, one stream's rows at consecutive positions: Flash-Next's indexer shape (a key of 128, four query heads, a
// block of four positions, 512 blocks kept), the rope partial over 64 dims through a table.

let private QSA_HS = 128
let private QSA_NH = 4
let private QSA_NOUT = QSA_HS + QSA_NH * QSA_HS
let private QSA_RATIO = 4
let private QSA_ROT = 64
let private QSA_CROW = QSA_ROT / 2   //! a rope table row: the rotated pairs
let private QSA_LEAD = 16     //! the elements ahead of a plane bound at an offset, read by no right bind
let private QSA_EPS = 1e-6
let private QSA_KEEP = 512
let private QSA_POS_UNSEATED = 0x40000000   //! a first position no row sits at: a routed stamp that read the arguments' would misplace every row
let private QSA_SLOT = 1      //! every cell's planes hold two slots and the dispatch takes the second

//! the keys of `hs` halves ahead of a far cell's keys in their plane: `FAR_BIND` halves, 4 MiB of them past 2^32
def private qsa_far_keys(hs : int) : int => int(FAR_BIND / uint64(hs))

//! the bytes a far cell's key plane sits past the fixture's own layout, whose keys start `near` keys of `hs` halves in
def private qsa_far_shift(near, hs : int) : uint64 => far_shift(2, near * hs)
let private BAR_QSA_F32 = Bar(rel = 1e-5, abs_floor = 1e-5)    //! an f32 row against its double form: a few ulps of its sums
let private BAR_QSA_HALF = Bar(rel = 1e-3, abs_floor = 1e-3, poison_scaled = true)   //! a pooled key stored as a half: one half step off the double form's rounding

//! a float in [lo, hi) off a 24-bit hash of `i` and `salt`
def private qsa_rand(i, salt : int; lo, hi : float) : float {
    var h = uint(i) * 2654435761u + uint(salt) * 40503u + 0x9E3779B9u
    h = (h ^ (h >> 16u)) * 0x7feb352du
    h = (h ^ (h >> 15u)) * 0x846ca68bu
    h = h ^ (h >> 16u)
    return lo + (hi - lo) * float(h >> 8u) / 16777216.0
}

struct private QsaTables {
    c : array<float>
    s : array<float>
}

//! the rope table's cos and sin planes for positions [0, npos), `QSA_LEAD` NaN ahead: `QSA_CROW` floats a position, the pad NaN,
//! pair j's angle the partial NeoX rope's over `QSA_ROT` dims at theta 1e7
def private qsa_tables(npos : int) : QsaTables {
    var c <- [for (_ in range(QSA_LEAD + npos * QSA_CROW)); NAN_SENTINEL]
    var s <- [for (_ in range(QSA_LEAD + npos * QSA_CROW)); NAN_SENTINEL]
    for (p in range(npos)) {
        for (j in range(QSA_ROT / 2)) {
            let ang = double(p) / pow(1.0e7lf, double(2 * j) / double(QSA_ROT))
            c[QSA_LEAD + p * QSA_CROW + j] = float(cos(ang))
            s[QSA_LEAD + p * QSA_CROW + j] = float(sin(ang))
        }
    }
    return <- QsaTables(c <- c, s <- s)
}

//! a gain row of `QSA_HS` behind `QSA_LEAD` NaN
def private qsa_gain(salt : int) : array<float> => <- [for (i in range(QSA_LEAD + QSA_HS)); i < QSA_LEAD ? NAN_SENTINEL : qsa_rand(i, salt, 0.5, 1.5)]

//! row `v` RMS-normed under `gain` and rotated to position `pos` off the tables, in place (`qsa_norm_rope_ref`)
def private qsa_row_norm_rope(var v : array<float>; gain : array<float>; tb : QsaTables; pos : int) {
    qsa_norm_rope_ref(v, 0, QSA_HS, QSA_ROT, gain, QSA_LEAD, QSA_EPS, tb.c, tb.s, QSA_LEAD + pos * QSA_CROW)
}

//! the indexer kernels' arguments for `rows` rows from `pos0` over planes of `seq` positions a slot; untyped, so it
//! instantiates only inside the Apple static_if
def private qsa_args(pos0, rows, seq)
    => GkQsaArgs(dim = 2560u, hs = uint(QSA_HS), nh = uint(QSA_NH), ratio = uint(QSA_RATIO), keep = uint(QSA_KEEP), pos0 = uint(pos0),
        rows = uint(rows), rbase = uint(QSA_SLOT), rstride = uint(seq), pbase = uint(QSA_SLOT), pstride = uint(seq / QSA_RATIO),
        prow = uint(QSA_NOUT), half = uint(QSA_ROT / 2), eps = QSA_EPS, wscale = 1.0 / sqrt(float(QSA_HS)))

//! The projection over the slot's 640 half rows of 2560 against the double dot, within the f32 sum's envelope; the weights
//! bound at the second slot's rows, the first slot's outputs outside the bar (the bind's control). The columns start at x's
//! second row, its first NaN, and land from y's second row, its first left at the sentinel
def private qsa_proj_gate(t : T?; var dev, queue; rows : int) {
    let dim = 2560
    let tag = "qsa_proj rows={rows}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_qsa_rows_gemv)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope wh <- probe_halves(2 * QSA_NOUT * dim, 0x2468aceu, 1.0)
        var inscope x <- [for (i in range((1 + rows) * dim)); i < dim ? NAN_SENTINEL : qsa_rand(i, 11, -1.0, 1.0)]
        let bw = mc |> in_plain(wh)
        let bx = mc |> in_plain(x)
        let by = mc |> out_words((1 + rows) * QSA_NOUT, -1000.0)
        var ka = GkRouterArgs(ne = uint(QSA_NOUT), dim = uint(dim), woff = uint(QSA_NOUT * dim), ncols = uint(rows), col0 = 1u)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bw], mc.buf[bx], mc.buf[by], ka, int64(QSA_NOUT), int64(rows))
            }
        }
        return if (!ran)
        var inscope xs <- [for (i in range(rows * dim)); x[dim + i]]
        var inscope ref <- dense_ref_env(rows, dim, QSA_NOUT, xs) $(j; var w) {
            for (c in range(dim)) {
                w[c] = float(wh[(QSA_NOUT + j) * dim + c])
            }
        }
        var inscope want <- [for (i in range((1 + rows) * QSA_NOUT)); i < QSA_NOUT ? -1000.0 : ref.want[i - QSA_NOUT]]
        var inscope env <- [for (i in range((1 + rows) * QSA_NOUT)); i < QSA_NOUT ? 0.0 : ref.env[i - QSA_NOUT]]
        check_buf(t, tag, mc.buf[by], want, staged_bar(0, dim, env), Shape(row_width = QSA_NOUT), env)
        var inscope ctl <- dense_ref_env(rows, dim, QSA_NOUT, xs) $(j; var w) {
            for (c in range(dim)) {
                w[c] = float(wh[j * dim + c])
            }
        }
        var inscope got <- buf_download(mc.buf[by], (1 + rows) * QSA_NOUT, type<float>)
        var inscope ctl_full <- [for (i in range((1 + rows) * QSA_NOUT)); i < QSA_NOUT ? -1000.0 : ctl.want[i - QSA_NOUT]]
        check_exceeds(t, "{tag}: against the first slot's rows (the weight bind's control)", got, ctl_full, Bar(rel = 1e-2))
    }
}

//! The raw keys and the pooled blocks of `rows` rows from `pos0`: the raw plane bit for bit the rows' halves over what it held,
//! and each block a row completes the double form's mean of its members as stored, normed and roped, within a half step. The
//! plane holds a junk value at and past `pos0`, so the pool of a block whose members straddle the dispatch reads them off the
//! projected rows - the same block over the plane's junk members outside the bar is the control. The dispatch's rows sit from
//! projected row `row0`, the rows ahead of it NaN
def private qsa_key_gate(t : T?; var dev, queue; pos0, rows : int; row0 : int = 0; far : bool = false) {
    let cap = 64
    let nblk = cap / QSA_RATIO
    let tag = "qsa_key pos0={pos0} rows={rows} row0={row0}{far ? " far" : ""}"
    let rshift = far ? qsa_far_shift(QSA_SLOT * cap, QSA_HS) : 0ul
    let pshift = far ? qsa_far_shift(QSA_SLOT * nblk, QSA_HS) : 0ul
    return if (far && !far_room(t, dev, tag, [rshift + FAR_PLANE_SLACK, pshift + FAR_PLANE_SLACK]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_qsa_key)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let lead = row0 * QSA_NOUT
        var inscope y <- [for (i in range(lead + rows * QSA_NOUT)); i < lead ? NAN_SENTINEL : qsa_rand(i - lead, 23 + pos0, -2.0, 2.0)]
        let rlen = QSA_LEAD + 2 * cap * QSA_HS
        var inscope raw0 : array<float>
        raw0 |> resize(rlen)
        for (i in range(rlen)) {
            let p = ((i - QSA_LEAD) / QSA_HS) % cap
            raw0[i] = i < QSA_LEAD ? -7.0 : (p < pos0 ? float(float16(qsa_rand(i, 5, -2.0, 2.0))) : 9.0 + float(i % 7))
        }
        var inscope rawh <- [for (v in raw0); float16(v)]
        let plen = QSA_LEAD + 2 * nblk * QSA_HS
        var inscope gain <- qsa_gain(31)
        var inscope tb <- qsa_tables(cap)
        let by = mc |> in_plain(y)
        let braw = mc |> row_in(rawh, rshift)
        let bpool = mc |> row_out(plen, float16(-1000.0), pshift)
        let bc = mc |> in_plain(tb.c)
        let bs = mc |> in_plain(tb.s)
        let bg = mc |> in_plain(gain)
        var qa = qsa_args(pos0, rows, cap)
        qa.row0 = uint(row0)
        if (far) {
            qa.rbase = 1u
            qa.rstride = uint(qsa_far_keys(QSA_HS))
            qa.pbase = 1u
            qa.pstride = uint(qsa_far_keys(QSA_HS))
        }
        let hb = uint64(QSA_LEAD * 2)
        let fb = uint64(QSA_LEAD * 4)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[by], mc.buf[braw], hb, mc.buf[bpool], hb, mc.buf[bg], fb, mc.buf[bc], fb, mc.buf[bs], fb, qa, int64(rows))
            }
        }
        return if (!ran)
        var inscope raw_want := raw0
        for (r in range(rows)) {
            for (i in range(QSA_HS)) {
                raw_want[QSA_LEAD + (QSA_SLOT * cap + pos0 + r) * QSA_HS + i] = float(float16(y[lead + r * QSA_NOUT + i]))
            }
        }
        let craw = mc |> row_seen(braw, rshift)
        let cpool = mc |> row_seen(bpool, pshift)
        check_buf_h(t, "{tag} raw", mc.buf[craw], raw_want, BAR_EXACT, Shape(row_width = QSA_HS))
        row_low_untouched(t, mc, tag, [braw], rlen, 2, rshift)
        row_low_untouched(t, mc, tag, [bpool], plen, 2, pshift)
        var inscope pool_want <- [for (_ in range(plen)); -1000.0]
        var inscope pool_ctl := pool_want
        var pooled = 0
        for (r in range(rows)) {
            let p = pos0 + r
            continue if ((p + 1) % QSA_RATIO != 0)
            pooled++
            let b = p / QSA_RATIO
            for (side in range(2)) {   //! 0: the truth; 1: every member read off the plane as it stood
                var inscope x <- [for (_ in range(QSA_HS)); 0.0lf]
                for (m in range(QSA_RATIO)) {
                    let pm = b * QSA_RATIO + m
                    for (i in range(QSA_HS)) {
                        x[i] += double(pm >= pos0 && side == 0 ? float(float16(y[lead + (pm - pos0) * QSA_NOUT + i]))
                            : raw0[QSA_LEAD + (QSA_SLOT * cap + pm) * QSA_HS + i])
                    }
                }
                for (i in range(QSA_HS)) {
                    x[i] /= double(QSA_RATIO)
                }
                var inscope o <- [for (v in x); float(v)]
                qsa_row_norm_rope(o, gain, tb, b * QSA_RATIO)
                for (i in range(QSA_HS)) {
                    let at = QSA_LEAD + (QSA_SLOT * nblk + b) * QSA_HS + i
                    if (side == 0) {
                        pool_want[at] = float(float16(o[i]))
                    } else {
                        pool_ctl[at] = float(float16(o[i]))
                    }
                }
            }
        }
        check_buf_h(t, "{tag} pool", mc.buf[cpool], pool_want, BAR_QSA_HALF, Shape(row_width = QSA_HS))
        if (pooled > 0) {
            var inscope ph <- buf_download(mc.buf[cpool], plen, type<float16>)
            var inscope pf <- [for (h in ph); float(h)]
            check_exceeds(t, "{tag}: the pool over the plane's junk members (the straddle's control)", pf, pool_ctl, BAR_QSA_HALF)
        }
    }
}

//! The pool-only key stamp over rows [0, rows): every block they complete the double form's mean of its members as the plane
//! holds them, normed and roped, within a half step; a block they do not complete and the raw plane untouched. The control:
//! the same blocks over the first slot's members. Under `far` the slot sits at keys past 2^32 elements (`qsa_far_keys`), the raw
//! and pooled planes behind far shifts and the bytes an offset cut to 32 bits reaches the device's zeros still
def private qsa_key_pool_gate(t : T?; var dev, queue; rows : int; far : bool = false) {
    let cap = 64
    let nblk = cap / QSA_RATIO
    let tag = "qsa_key_pool rows={rows}{far ? " far" : ""}"
    let rshift = far ? qsa_far_shift(QSA_SLOT * cap, QSA_HS) : 0ul
    let pshift = far ? qsa_far_shift(QSA_SLOT * nblk, QSA_HS) : 0ul
    return if (far && !far_room(t, dev, tag, [rshift + FAR_PLANE_SLACK, pshift + FAR_PLANE_SLACK]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_qsa_key_pool)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let rlen = QSA_LEAD + 2 * cap * QSA_HS
        var inscope raw0 <- [for (i in range(rlen)); i < QSA_LEAD ? -7.0 : float(float16(qsa_rand(i, 5, -2.0, 2.0)))]
        var inscope rawh <- [for (v in raw0); float16(v)]
        let plen = QSA_LEAD + 2 * nblk * QSA_HS
        var inscope gain <- qsa_gain(31)
        var inscope tb <- qsa_tables(cap)
        let braw = mc |> row_in(rawh, rshift)
        let bpool = mc |> row_out(plen, float16(-1000.0), pshift)
        let bc = mc |> in_plain(tb.c)
        let bs = mc |> in_plain(tb.s)
        let bg = mc |> in_plain(gain)
        var qa = qsa_args(0, rows, cap)
        if (far) {
            qa.rstride = uint(qsa_far_keys(QSA_HS))
            qa.pstride = uint(qsa_far_keys(QSA_HS))
        }
        let hb = uint64(QSA_LEAD * 2)
        let fb = uint64(QSA_LEAD * 4)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[braw], hb, mc.buf[bpool], hb, mc.buf[bg], fb, mc.buf[bc], fb, mc.buf[bs], fb, qa, int64(rows))
            }
        }
        return if (!ran)
        let cpool = mc |> row_seen(bpool, pshift)
        check_buf_h(t, "{tag} raw", mc.buf[mc |> row_seen(braw, rshift)], raw0, BAR_EXACT, Shape(row_width = QSA_HS))
        row_low_untouched(t, mc, tag, [braw], rlen, 2, rshift)
        row_low_untouched(t, mc, tag, [bpool], plen, 2, pshift)
        var inscope pool_want <- [for (_ in range(plen)); -1000.0]
        var inscope pool_ctl := pool_want
        for (b in range(rows / QSA_RATIO)) {
            for (side in range(2)) {   //! 0: the dispatch's slot; 1: the first slot's members
                var inscope x <- [for (_ in range(QSA_HS)); 0.0lf]
                for (m in range(QSA_RATIO)) {
                    for (i in range(QSA_HS)) {
                        x[i] += double(raw0[QSA_LEAD + ((side == 0 ? QSA_SLOT : 0) * cap + b * QSA_RATIO + m) * QSA_HS + i])
                    }
                }
                var inscope o <- [for (v in x); float(v / double(QSA_RATIO))]
                qsa_row_norm_rope(o, gain, tb, b * QSA_RATIO)
                for (i in range(QSA_HS)) {
                    let at = QSA_LEAD + (QSA_SLOT * nblk + b) * QSA_HS + i
                    if (side == 0) {
                        pool_want[at] = float(float16(o[i]))
                    } else {
                        pool_ctl[at] = float(float16(o[i]))
                    }
                }
            }
        }
        check_buf_h(t, "{tag} pool", mc.buf[cpool], pool_want, BAR_QSA_HALF, Shape(row_width = QSA_HS))
        var inscope ph <- buf_download(mc.buf[cpool], plen, type<float16>)
        var inscope pf <- [for (h in ph); float(h)]
        check_exceeds(t, "{tag}: the pool over the first slot's members (the raw bind's control)", pf, pool_ctl, BAR_QSA_HALF)
    }
}

//! The raw keys of `rows` positions from `pos0` between a plane of `slots` slots, `cap` positions each, and a page's rows, a
//! position's slots together: down, the page holds the plane's keys and the plane stands; `up`, the plane holds the page's at
//! those positions and nothing else moved. Both planes sit behind a lead no bind reads. The control: the move one position on
def private qsa_rows_move_gate(t : T?; var dev, queue; pos0, rows, slots : int; up : bool; far : bool = false) {
    assert(!far || slots == 1, "a far move is one slot's: the positions sit past the far keys, a second slot a slot's keys further")
    let cap = 40
    let hs = 32
    let tag = "qsa_rows_move pos0={pos0} rows={rows} slots={slots} up={up}{far ? " far" : ""}"
    let rshift = far ? qsa_far_shift(0, hs) : 0ul
    return if (far && !far_room(t, dev, tag, [rshift + FAR_PLANE_SLACK]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_qsa_rows_move)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let rlen = QSA_LEAD + slots * cap * hs
        let plen = QSA_LEAD + (rows + 1) * slots * hs
        //! the side the move writes holds the top bit in every element and the side it reads in none: an element the move skips is no key
        let raw_top = up ? 0x8000u : 0u
        var inscope raw0 <- [for (i in range(rlen)); uint16((((uint(i) * 2654435761u) >> 16u) & 0x7FFFu) | raw_top)]
        var inscope page0 <- [for (i in range(plen)); uint16(((uint(i) * 40503u + 0x9E37u) & 0x7FFFu) | (0x8000u - raw_top))]
        let braw = mc |> row_in(raw0, rshift)
        let bpage = mc |> in_plain(page0)
        var ma = QsaMoveArgs(hs = uint(hs), slots = uint(slots), seq = uint(cap), pos0 = uint(far ? qsa_far_keys(hs) + pos0 : pos0),
            rows = uint(rows), up = up ? 1u : 0u)
        let hb = uint64(QSA_LEAD * 2)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[braw], hb, mc.buf[bpage], hb, ma, int64(rows * slots * hs))
            }
        }
        return if (!ran)
        var inscope raw_want := raw0
        var inscope page_want := page0
        var inscope ctl := up ? raw0 : page0
        for (j in range(rows)) {
            for (slot in range(slots)) {
                for (e in range(hs)) {
                    let r = QSA_LEAD + (slot * cap + pos0 + j) * hs + e
                    let p = QSA_LEAD + (j * slots + slot) * hs + e
                    if (up) {
                        raw_want[r] = page0[p]
                        ctl[r + hs] = page0[p]
                    } else {
                        page_want[p] = raw0[r]
                        ctl[p] = raw0[r + hs]
                    }
                }
            }
        }
        var inscope raw_got <- buf_download(mc.buf[mc |> row_seen(braw, rshift)], rlen, type<uint16>)
        row_low_untouched(t, mc, tag, [braw], rlen, 2, rshift)
        var inscope page_got <- buf_download(mc.buf[bpage], plen, type<uint16>)
        let bad_raw = mismatch_exact(raw_got, raw_want)
        let bad_page = mismatch_exact(page_got, page_want)
        let off_ctl = up ? mismatch_exact(raw_got, ctl) : mismatch_exact(page_got, ctl)
        t |> equal(bad_raw, 0, "{tag}: the plane holds the keys asked and the keys around them stand ({bad_raw} off, the first at {first_mismatch(raw_got, raw_want)})")
        t |> equal(bad_page, 0, "{tag}: the page holds the keys asked and the rows around them stand ({bad_page} off, the first at {first_mismatch(page_got, page_want)})")
        t |> success(off_ctl > 0, "{tag}: control - the move one position on is another plane ({off_ctl} elements off)")
    }
}

//! The query heads of rows at the positions `ps` through the query stamp `st`, dispatched by `run` over the bound rows, gains,
//! rope tables and indexer route rows: each head normed under the query gain and rotated to its row's position, in place in
//! the projected rows from row `row0`, against the double form; the keys and the rows ahead untouched. The route rows hold
//! each row's position + 1 behind three words of a sentinel. The control: the heads rotated to the next position
def private qsa_query_stamp_gate(t : T?; var dev, queue; tag : string; st : auto(ST); ps : array<int>; row0 : int;
                                 run : block<(enc : MetalComputeEncoder?; by, bg, bc, bs, brt : MetalBuffer?; var qa : GkQsaArgs) : void>) {
    let rows = length(ps)
    var deepest = 0
    for (p in ps) {
        deepest = max(deepest, p)
    }
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let lead = row0 * QSA_NOUT
        var inscope y <- [for (i in range(lead + rows * QSA_NOUT)); i < lead ? -7.0 : qsa_rand(i - lead, 41 + ps[0], -2.0, 2.0)]
        var inscope gain <- qsa_gain(43)
        var inscope tb <- qsa_tables(deepest + 3)
        var inscope rt <- [for (i in range(rows * 4)); i % 4 != 3 ? 0xDEADBEEFul : uint64(ps[i / 4] + 1)]
        let by = mc |> in_plain(y)
        let bc = mc |> in_plain(tb.c)
        let bs = mc |> in_plain(tb.s)
        let bg = mc |> in_plain(gain)
        let brt = mc |> in_plain(rt)
        var qa = qsa_args(ps[0], rows, 64)
        qa.row0 = uint(row0)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(run, enc, mc.buf[by], mc.buf[bg], mc.buf[bc], mc.buf[bs], mc.buf[brt], qa)
            }
        }
        return if (!ran)
        var inscope want := y
        var inscope ctl := y
        for (r in range(rows)) {
            for (h in range(QSA_NH)) {
                let at = lead + r * QSA_NOUT + QSA_HS + h * QSA_HS
                var inscope o <- [for (i in range(QSA_HS)); y[at + i]]
                var inscope o1 := o
                qsa_row_norm_rope(o, gain, tb, ps[r])
                qsa_row_norm_rope(o1, gain, tb, ps[r] + 1)
                for (i in range(QSA_HS)) {
                    want[at + i] = o[i]
                    ctl[at + i] = o1[i]
                }
            }
        }
        check_buf(t, tag, mc.buf[by], want, BAR_QSA_F32, Shape(row_width = QSA_NOUT))
        var inscope got <- buf_download(mc.buf[by], length(want), type<float>)
        t |> success(got[lead + QSA_HS] != y[lead + QSA_HS], "{tag}: the first row's first head element left its input's value")
        check_exceeds(t, "{tag}: the heads at the next position (the rope position's control)", got, ctl, BAR_QSA_F32)
    }
}

//! the query heads of `rows` rows from `pos0` (`MetalQsaQuery`), the rows `row0` projected rows in
def private qsa_query_gate(t : T?; var dev, queue; pos0, rows : int; row0 : int = 0) {
    let st = stamp_of(@@enc_qsa_query)
    let fb = uint64(QSA_LEAD * 4)
    var inscope ps <- [for (r in range(rows)); pos0 + r]
    qsa_query_stamp_gate(t, dev, queue, "qsa_query pos0={pos0} rows={rows} row0={row0}", st, ps, row0) $(enc; by, bg, bc, bs, brt; qa) {
        invoke(st.enc, enc, by, bg, fb, bc, fb, bs, fb, qa, int64(QSA_NH * rows))
    }
}

//! the query heads of several streams' rows in one dispatch (`MetalQsaQueryRouted`): a row's position its indexer route
//! row's alone
def private qsa_query_routed_gate(t : T?; var dev, queue; ps : array<int>) {
    let st = stamp_of(@@enc_qsa_query_routed)
    let fb = uint64(QSA_LEAD * 4)
    qsa_query_stamp_gate(t, dev, queue, "qsa_query_routed positions={ps}", st, ps, 0) $(enc; by, bg, bc, bs, brt; qa) {
        qa.pos0 = uint(QSA_POS_UNSEATED)
        invoke(st.enc, enc, by, bg, fb, bc, fb, bs, fb, brt, qa, int64(QSA_NH * length(ps)))
    }
}

//! The scores of `rows` rows from `pos0` - the queries in the projected rows from row `row0`, the keys between them NaN - each
//! row's seen blocks against the double form, every other block of its row -1, the rows ahead of the plane's row `srow0`, where
//! the dispatch's scores start, and the row past the dispatch at the sentinel; the scores without the heads' rectification are
//! the control
def private qsa_score_gate(t : T?; var dev, queue; pos0, rows : int; row0 : int = 0; srow0 : int = 0; far : bool = false) {
    let cap = 256
    let nblk = cap / QSA_RATIO
    let sw = nblk + 6
    let tag = "qsa_score pos0={pos0} rows={rows} row0={row0} srow0={srow0}{far ? " far" : ""}"
    let pshift = far ? qsa_far_shift(QSA_SLOT * nblk, QSA_HS) : 0ul
    return if (far && !far_room(t, dev, tag, [pshift + FAR_PLANE_SLACK]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_qsa_score)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope ph <- probe_halves(QSA_LEAD + 2 * nblk * QSA_HS, 0x1357bdfu, 1.0)
        for (i in range(QSA_LEAD)) {
            ph[i] = float16(NAN_SENTINEL)
        }
        var inscope y <- [for (i in range((row0 + rows) * QSA_NOUT)); i < row0 * QSA_NOUT || i % QSA_NOUT < QSA_HS ? NAN_SENTINEL : qsa_rand(i, 53, -1.0, 1.0)]
        let bq = mc |> in_plain(y)
        let bp = mc |> row_in(ph, pshift)
        let nsc = (srow0 + rows + 1) * sw
        let bs = mc |> out_words(nsc, -1000.0)
        var qa = qsa_args(pos0, rows, cap)
        qa.cap = uint(sw)
        qa.row0 = uint(row0)
        if (far) {
            qa.pbase = 1u
            qa.pstride = uint(qsa_far_keys(QSA_HS))
        }
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bq], mc.buf[bp], uint64(QSA_LEAD * 2), mc.buf[bs], uint64(srow0 * sw * 4), qa, int64(rows * sw))
            }
        }
        return if (!ran)
        var inscope want <- [for (i in range(nsc)); i >= srow0 * sw && i < (srow0 + rows) * sw ? -1.0 : -1000.0]
        var inscope ctl := want
        for (r in range(rows)) {
            let seen = (pos0 + r + 1) / QSA_RATIO
            for (b in range(seen)) {
                let s = qsa_score_ref(y, (row0 + r) * QSA_NOUT + QSA_HS, QSA_NH, QSA_HS, ph, QSA_LEAD + (QSA_SLOT * nblk + b) * QSA_HS)
                want[(srow0 + r) * sw + b] = s.sc
                ctl[(srow0 + r) * sw + b] = s.lin
            }
        }
        check_buf(t, tag, mc.buf[bs], want, BAR_QSA_F32, Shape(row_width = sw))
        var inscope got <- buf_download(mc.buf[bs], nsc, type<float>)
        check_exceeds(t, "{tag}: the scores without the heads' rectification (its control)", got, ctl, BAR_QSA_F32)
    }
}

let private BAR_QSA_MT_HALF = Bar(rel = 2e-3, abs_floor = 2e-3)   //! a query head rounded to half: a half step of each product, summed

//! The matrix-unit scores' fixture: `rows` rows from `pos0`, the queries `row0` projected rows in among NaN keys and NaN lead
//! rows, every slot's pooled keys behind a NaN lead and the plane's blocks past the deepest row's seen line NaN
struct private QsaMtFix {
    cap : int       //! the scores a row: the deepest row's seen blocks and one more, to a whole 32
    nblk : int      //! a slot's blocks
    y : array<float>
    ph : array<float16>
}

def private qsa_mt_fix(pos0, rows, row0) : QsaMtFix {   //! untyped: the Apple half alone instantiates it
    let seenmax = (pos0 + rows) / QSA_RATIO
    let cap = (seenmax + 32) / 32 * 32
    let nblk = cap + 16
    var ph <- probe_halves(QSA_LEAD + 2 * nblk * QSA_HS, 0x1357bdfu, 1.0)
    for (i in range(length(ph))) {
        let b = (i - QSA_LEAD) / QSA_HS - QSA_SLOT * nblk
        if (i < QSA_LEAD || b >= seenmax) {
            ph[i] = float16(NAN_SENTINEL)
        }
    }
    var y <- [for (i in range((row0 + rows) * QSA_NOUT)); i < row0 * QSA_NOUT || i % QSA_NOUT < QSA_HS ? NAN_SENTINEL : qsa_rand(i, 59 + pos0, -1.0, 1.0)]
    return <- QsaMtFix(cap = cap, nblk = nblk, y <- y, ph <- ph)
}

//! the scores of the fixture `fx` through `pso`, dispatched by `run` (a score stamp's dispatch over the bound rows, keys and
//! scores), into a fresh plane of `srow0 + rows + 1` rows at the sentinel: the plane read back, empty where the dispatch did
//! not run
def private qsa_mt_run(t : T?; var mc; tag : string; st : auto(ST); var pso; fx : QsaMtFix; pos0, rows, row0, srow0 : int; far : bool;
                       run : block<(enc : MetalComputeEncoder?; by, bp, bs : MetalBuffer?; var qa : GkQsaArgs) : void>) : array<float> {
    var got : array<float>
    let bq = mc |> in_plain(fx.y)
    let bp = mc |> row_in(fx.ph, far ? qsa_far_shift(QSA_SLOT * fx.nblk, QSA_HS) : 0ul)
    let bs = mc |> out_words((srow0 + rows + 1) * fx.cap, -1000.0)
    var qa = qsa_args(pos0, rows, fx.nblk * QSA_RATIO)
    qa.cap = uint(fx.cap)
    qa.row0 = uint(row0)
    if (far) {
        qa.pbase = 1u
        qa.pstride = uint(qsa_far_keys(QSA_HS))
    }
    let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
        stamp_run(st, pso) {
            invoke(run, enc, mc.buf[bq], mc.buf[bp], mc.buf[bs], qa)
        }
    }
    if (ran) {
        got <- buf_download(mc.buf[bs], (srow0 + rows + 1) * fx.cap, type<float>)
    }
    return <- got
}

//! The matrix-unit scores (`enc_qsa_score_mt`) of `rows` rows from `pos0`, the queries `row0` projected rows in, the keys at a
//! slot past a NaN lead: each row's seen blocks against the double form over the queries rounded to half, every other block
//! of its row -1, the rows ahead of the plane's row `srow0`, where the dispatch's scores start, and the row past the dispatch
//! at the sentinel; the scores without the heads' rectification are the control. A box whose toolchain has no Metal 4 tensor
//! ops skips by name
def private qsa_score_mt_gate(t : T?; var dev, queue; pos0, rows : int; row0 : int = 0; srow0 : int = 0; far : bool = false) {
    let tag = "qsa_score_mt pos0={pos0} rows={rows} row0={row0} srow0={srow0}{far ? " far" : ""}"
    return if (far && !far_room(t, dev, tag, [qsa_far_shift(0, QSA_HS) + FAR_PLANE_SLACK]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_qsa_score_mt)
        var pso = mc |> keep_stamp(st, err)
        return if (!tensor_pso_or_skip(t, tag, pso, dev, err))
        var inscope fx <- qsa_mt_fix(pos0, rows, row0)
        var inscope got <- qsa_mt_run(t, mc, tag, st, pso, fx, pos0, rows, row0, srow0, far) $(enc; by, bp, bs; qa) {
            invoke(st.enc, enc, by, bp, uint64(QSA_LEAD * 2), bs, uint64(srow0 * fx.cap * 4), qa, int64(fx.cap), int64(rows))
        }
        return if (empty(got))
        let cap = fx.cap
        var inscope yh <- [for (v in fx.y); float(float16(v))]
        var inscope want <- [for (i in range((srow0 + rows + 1) * cap)); i >= srow0 * cap && i < (srow0 + rows) * cap ? -1.0 : -1000.0]
        var inscope ctl := want
        for (r in range(rows)) {
            let seen = (pos0 + r + 1) / QSA_RATIO
            for (b in range(seen)) {
                let s = qsa_score_ref(yh, (row0 + r) * QSA_NOUT + QSA_HS, QSA_NH, QSA_HS, fx.ph, QSA_LEAD + (QSA_SLOT * fx.nblk + b) * QSA_HS)
                want[(srow0 + r) * cap + b] = s.sc
                ctl[(srow0 + r) * cap + b] = s.lin
            }
        }
        check(t, tag, got, want, BAR_QSA_F32, Shape(row_width = cap))
        check_exceeds(t, "{tag}: the scores without the heads' rectification (its control)", got, ctl, BAR_QSA_F32)
    }
}

//! The matrix-unit scores of several streams' rows in one dispatch (`enc_qsa_score_mt_routed`), the rows at the positions `ps`:
//! each row a stream of its own, its pooled keys a region of one plane at the region's route entry, the region's rows a
//! stream longer than the last, its first slot and the blocks past the row's seen line NaN. A row that sees more blocks than
//! it keeps holds its seen blocks' scores against the double form over the queries rounded to half and -1 past them; a row
//! that keeps every block it sees is -1 throughout, and the row past the dispatch stays at the sentinel. The control: the
//! scores without the heads' rectification. A box whose toolchain has no Metal 4 tensor ops skips by name
def private qsa_score_mt_routed_gate(t : T?; var dev, queue; ps : array<int>; far : bool = false) {
    assert(!far || length(ps) == 1, "a far routed cell is one stream's: a slot's keys ahead are the stream's own blocks a slot")
    let tag = "qsa_score_mt_routed positions={ps}{far ? " far" : ""}"
    let rows = length(ps)
    return if (far && !far_room(t, dev, tag, [qsa_far_shift(0, QSA_HS) + FAR_PLANE_SLACK]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_qsa_score_mt_routed)
        var pso = mc |> keep_stamp(st, err)
        return if (!tensor_pso_or_skip(t, tag, pso, dev, err))
        var seenmax = 0
        var inscope nblk : array<int>   //! a stream's blocks a slot
        var inscope base : array<int>   //! ... and its region's first half in the plane
        var halves = 0
        for (r in range(rows)) {
            let seen = (ps[r] + 1) / QSA_RATIO
            seenmax = max(seenmax, seen)
            nblk |> push(seen + 16 + 3 * r)
            base |> push(halves)
            halves += 2 * nblk[r] * QSA_HS
        }
        let cap = (seenmax + 32) / 32 * 32
        var inscope ph <- probe_halves(halves, 0x2468aceu, 1.0)
        for (r in range(rows)) {
            let seen = (ps[r] + 1) / QSA_RATIO
            for (i in range(2 * nblk[r] * QSA_HS)) {
                let b = i / QSA_HS - QSA_SLOT * nblk[r]
                if (b < 0 || b >= seen) {
                    ph[base[r] + i] = float16(NAN_SENTINEL)
                }
            }
        }
        var inscope y <- [for (i in range(rows * QSA_NOUT)); i % QSA_NOUT < QSA_HS ? NAN_SENTINEL : qsa_rand(i, 73, -1.0, 1.0)]
        var inscope rt : array<uint64>
        for (r in range(rows)) {
            rt |> push_from([0xDEADBEEFul, route_entry(uint64(base[r]) * 2ul), uint64(nblk[r] * QSA_RATIO), uint64(ps[r] + 1)])
        }
        let far_slot = qsa_far_keys(QSA_HS) / nblk[0] + 1   // the slots ahead of a far cell's: their blocks' keys pass the far keys
        let bq = mc |> in_plain(y)
        let bp = mc |> row_in(ph, far ? uint64(far_slot - QSA_SLOT) * uint64(nblk[0] * QSA_HS * 2) : 0ul)
        let brt = mc |> in_plain(rt)
        let bs = mc |> out_words((rows + 1) * cap, -1000.0)
        var qa = qsa_args(QSA_POS_UNSEATED, rows, QSA_RATIO)
        qa.pbase = uint(far ? far_slot : QSA_SLOT)
        qa.cap = uint(cap)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bq], mc.buf[brt], mc.buf[bp], 0ul, mc.buf[bs], 0ul, qa, int64(cap), int64(rows))
            }
        }
        return if (!ran)
        var inscope got <- buf_download(mc.buf[bs], (rows + 1) * cap, type<float>)
        var inscope yh <- [for (v in y); float(float16(v))]
        var inscope want <- [for (i in range((rows + 1) * cap)); i < rows * cap ? -1.0 : -1000.0]
        var inscope ctl := want
        for (r in range(rows)) {
            let seen = (ps[r] + 1) / QSA_RATIO
            continue if (seen <= QSA_KEEP)
            for (b in range(seen)) {
                let s = qsa_score_ref(yh, r * QSA_NOUT + QSA_HS, QSA_NH, QSA_HS, ph, base[r] + (QSA_SLOT * nblk[r] + b) * QSA_HS)
                want[r * cap + b] = s.sc
                ctl[r * cap + b] = s.lin
            }
        }
        check(t, tag, got, want, BAR_QSA_F32, Shape(row_width = cap))
        check_exceeds(t, "{tag}: the scores without the heads' rectification (its control)", got, ctl, BAR_QSA_F32)
    }
}

//! The matrix-unit scores against the stamp's over the same rows: the queries' half rounding within its bound, every -1 alike
def private qsa_score_mt_vs_stamp(t : T?; var dev, queue; pos0, rows : int) {
    let tag = "qsa_score_mt vs stamp pos0={pos0} rows={rows}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let smt = stamp_of(@@enc_qsa_score_mt)
        var pmt = mc |> keep_stamp(smt, err)
        return if (!tensor_pso_or_skip(t, tag, pmt, dev, err))
        let sst = stamp_of(@@enc_qsa_score)
        var pst = mc |> keep_stamp(sst, err)
        return if (!pso_ok(t, tag, pst, err))
        var inscope fx <- qsa_mt_fix(pos0, rows, 1)
        var inscope got <- qsa_mt_run(t, mc, tag, smt, pmt, fx, pos0, rows, 1, 0, false) $(enc; by, bp, bs; qa) {
            invoke(smt.enc, enc, by, bp, uint64(QSA_LEAD * 2), bs, 0ul, qa, int64(fx.cap), int64(rows))
        }
        var inscope ref <- qsa_mt_run(t, mc, "{tag} (the stamp)", sst, pst, fx, pos0, rows, 1, 0, false) $(enc; by, bp, bs; qa) {
            invoke(sst.enc, enc, by, bp, uint64(QSA_LEAD * 2), bs, 0ul, qa, int64(rows * fx.cap))
        }
        return if (empty(got) || empty(ref))
        let n = rows * fx.cap   //! the sentinel row is the gate cells' to hold: its -1000 would swallow a relative poison
        var inscope got_rows <- [for (i in range(n)); got[i]]
        var inscope ref_rows <- [for (i in range(n)); ref[i]]
        check(t, tag, got_rows, ref_rows, BAR_QSA_MT_HALF, Shape(row_width = fx.cap))
    }
}

enum private QsaScores {
    spread      //! 24-bit random scores in [0, 4)
    quarters    //! multiples of a quarter in [0, 2): many ties at the bar
    equal       //! every score 0.5
    zeros       //! 300 random scores, the rest 0: the bar at zero
}

//! the scores of rows at the positions `ps`, `sw` a row, of `kind`; past a row's seen blocks huge, so a select reading them misses
def private qsa_select_scores(ps : array<int>; sw : int; kind : QsaScores) : array<float> {
    var sc : array<float>
    sc |> resize(length(ps) * sw)
    for (r in range(length(ps))) {
        let seen = (ps[r] + 1) / QSA_RATIO
        for (b in range(sw)) {
            let i = r * sw + b
            var v = qsa_rand(i, 61, 0.0, 4.0)
            if (kind == QsaScores.quarters) {
                v = floor(qsa_rand(i, 67, 0.0, 8.0)) * 0.25
            } elif (kind == QsaScores.equal) {
                v = 0.5
            } elif (kind == QsaScores.zeros) {
                v = (b * 7919) % max(seen, 1) < 300 ? qsa_rand(i, 71, 0.01, 4.0) : 0.0
            }
            sc[i] = b < seen ? v : 1.0e30
        }
    }
    return <- sc
}

//! The bit masks of `rows` rows from `pos0` (`MetalQsaSelectBits`) against the CPU picks, word for word: a row's `sw / 32`
//! words from row `lrow0`, the sentinel ahead of `lrow0` and in the guard words past the last row - a row with fewer words
//! than the threadgroup's threads whose threads all wrote would overrun into both. The control: each row against the next
//! row's picks
def private qsa_select_bits_gate(t : T?; var dev, queue; pos0, rows : int; kind : QsaScores; lrow0 : int = 0) {
    let seen_max = (pos0 + rows) / QSA_RATIO
    let sw = (seen_max + 32) / 32 * 32   //! `qsa_score_cap`: the seen blocks and one more, to a whole 32
    let mw = sw / 32
    let guard = 1100   //! words past the last row: more than a row's threads
    let sent = 0xDEADBEEFu
    let tag = "qsa_select_bits pos0={pos0} rows={rows} scores={kind} lrow0={lrow0}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_qsa_select_bits)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope ps <- [for (r in range(rows)); pos0 + r]
        var inscope sc <- qsa_select_scores(ps, sw, kind)
        let bs = mc |> in_plain(sc)
        let nw = (lrow0 + rows) * mw + guard
        let bm = mc |> out_words(nw, sent)
        var qa = qsa_args(pos0, rows, 4 * sw)
        qa.cap = uint(sw)
        qa.row0 = uint(lrow0)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bs], mc.buf[bm], qa, int64(rows))
            }
        }
        return if (!ran)
        var inscope want <- [for (_ in range(nw)); sent]
        var inscope ctl := want
        for (r in range(rows)) {
            let seen = (pos0 + r + 1) / QSA_RATIO
            for (w in range(mw)) {
                want[(lrow0 + r) * mw + w] = 0u
                ctl[(lrow0 + r) * mw + w] = 0u
            }
            var inscope picks <- qsa_picks_ref(sc, r * sw, seen, QSA_KEEP, false)
            for (b in picks) {
                want[(lrow0 + r) * mw + b / 32] |= 1u << uint(b % 32)
            }
            if (r + 1 < rows) {
                let seen1 = (pos0 + r + 2) / QSA_RATIO
                var inscope next <- qsa_picks_ref(sc, (r + 1) * sw, seen1, QSA_KEEP, false)
                for (b in next) {
                    ctl[(lrow0 + r) * mw + b / 32] |= 1u << uint(b % 32)
                }
            }
        }
        check_buf_exact(t, tag, mc.buf[bm], want)
        if (rows > 1) {
            var inscope got <- buf_download(mc.buf[bm], nw, type<uint>)
            t |> success(mismatch_exact(got, ctl) > 0, "{tag}: the masks differ from the next row's picks (the compare's control)")
        }
    }
}

//! The pick lists of rows at the positions `ps` through the list stamp `st`, dispatched by `run` over the bound scores, route
//! rows and lists, against the CPU form (`qsa_kept_list`: the kept blocks, then the unfinished one), word for word, the
//! sentinel past each row's list and in the rows ahead of `lrow0`; the scores past a row's seen blocks are huge, so a select
//! reading them misses. The indexer route rows hold each row's position + 1 behind three words of a sentinel. The control:
//! the ties at the bar taken last-first where a row keeps fewer than it sees, else the row's kept blocks in descending order
def private qsa_select_stamp_gate(t : T?; var dev, queue; tag : string; st : auto(ST); ps : array<int>; kind : QsaScores; lrow0 : int;
                                  run : block<(enc : MetalComputeEncoder?; bs, brt, bl : MetalBuffer?; var qa : GkQsaArgs) : void>) {
    let rows = length(ps)
    var seen_max = 0
    for (p in ps) {
        seen_max = max(seen_max, (p + 1) / QSA_RATIO)
    }
    let sw = seen_max + 5
    let lw = QSA_KEEP + 3
    let sent = 0xDEADBEEFu
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope sc <- qsa_select_scores(ps, sw, kind)
        var inscope rt <- [for (i in range(rows * 4)); i % 4 != 3 ? uint64(sent) : uint64(ps[i / 4] + 1)]
        let bs = mc |> in_plain(sc)
        let brt = mc |> in_plain(rt)
        let bl = mc |> out_words((lrow0 + rows) * lw, sent)
        var qa = qsa_args(ps[0], rows, 4 * sw)
        qa.cap = uint(sw)
        qa.lw = uint(lw)
        qa.row0 = uint(lrow0)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(run, enc, mc.buf[bs], mc.buf[brt], mc.buf[bl], qa)
            }
        }
        return if (!ran)
        var inscope want <- [for (_ in range((lrow0 + rows) * lw)); sent]
        var inscope ctl := want
        for (r in range(rows)) {
            let lb = (lrow0 + r) * lw   //! the row's list: the rows ahead of `lrow0` keep their sentinel
            let keys = ps[r] + 1
            let seen = keys / QSA_RATIO
            var inscope picks <- qsa_picks_ref(sc, r * sw, seen, QSA_KEEP, false)
            let cut = kind != QsaScores.spread && seen > QSA_KEEP
            var inscope other <- qsa_picks_ref(sc, r * sw, seen, QSA_KEEP, cut)
            let n = length(other)
            var inscope ctl_kept <- [for (i in range(n)); cut ? other[i] : other[n - 1 - i]]
            var inscope lst <- qsa_kept_list(picks, keys, QSA_RATIO)
            var inscope lst_ctl <- qsa_kept_list(ctl_kept, keys, QSA_RATIO)
            want[lb] = uint(length(lst))
            ctl[lb] = uint(length(lst))
            for (i in range(length(lst))) {
                want[lb + 1 + i] = uint(lst[i])
                ctl[lb + 1 + i] = uint(lst_ctl[i])
            }
        }
        check_buf_exact(t, tag, mc.buf[bl], want)
        var inscope got <- buf_download(mc.buf[bl], (lrow0 + rows) * lw, type<uint>)
        t |> success(mismatch_exact(got, ctl) > 0, "{tag}: the lists differ from the control's (the tie order, or the list order)")
    }
}

//! the pick lists of `rows` rows from `pos0` (`MetalQsaSelect`), a stream's lists from row `lrow0`
def private qsa_select_gate(t : T?; var dev, queue; pos0, rows : int; kind : QsaScores; lrow0 : int = 0) {
    let st = stamp_of(@@enc_qsa_select)
    var inscope ps <- [for (r in range(rows)); pos0 + r]
    qsa_select_stamp_gate(t, dev, queue, "qsa_select pos0={pos0} rows={rows} scores={kind} lrow0={lrow0}", st, ps, kind, lrow0) $(enc; bs, brt, bl; qa) {
        invoke(st.enc, enc, bs, bl, qa, int64(rows))
    }
}

//! the pick lists of several streams' rows in one dispatch (`MetalQsaSelectRouted`): a row's position its route row's alone
def private qsa_select_routed_gate(t : T?; var dev, queue; ps : array<int>; kind : QsaScores) {
    let st = stamp_of(@@enc_qsa_select_routed)
    qsa_select_stamp_gate(t, dev, queue, "qsa_select_routed positions={ps} scores={kind}", st, ps, kind, 0) $(enc; bs, brt, bl; qa) {
        qa.pos0 = uint(QSA_POS_UNSEATED)
        invoke(st.enc, enc, bs, brt, bl, qa, int64(length(ps)))
    }
}

[test(description = "The Metal QSA indexer's key-side kernels against double forms of the indexer's math: the projection over a slot's 640 half rows of 2560 within the f32 sum's envelope at one, five and nine rows from x's second row; the raw keys stored as halves bit for bit, the pooled block a row completes - its members straddling the dispatch's first row, two blocks in one dispatch, none, the rows three projected rows in - within a half step; the query heads normed and roped within 1e-5, and four streams' rows' heads in one dispatch, each roped at its indexer route row's position")]
def test_metal_qsa_rows_kernels(t : T?) {
    t |> run("the indexer's projection, keys, pool and queries == their double forms") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_gate(t) $(var dev : MetalDevice?; var queue : MetalCommandQueue?) {
                qsa_proj_gate(t, dev, queue, 1)
                qsa_proj_gate(t, dev, queue, 5)
                qsa_proj_gate(t, dev, queue, 9)      //! two column groups, the second one column live
                qsa_key_gate(t, dev, queue, 7, 1)    //! block 1: three members off the plane, one off the row
                qsa_key_gate(t, dev, queue, 5, 1)    //! no block completes: the pooled plane untouched
                qsa_key_gate(t, dev, queue, 7, 5)    //! blocks 1 and 2: the second's members all this dispatch's
                qsa_key_gate(t, dev, queue, 2, 8)    //! blocks 0 and 1, the first straddling at its third member
                qsa_key_gate(t, dev, queue, 2, 8, 3)   //! the same rows three projected rows in, as a window's segment
                qsa_key_pool_gate(t, dev, queue, 8)    //! two whole blocks
                qsa_key_pool_gate(t, dev, queue, 11)   //! two blocks and three members of a third, which stays unpooled
                qsa_rows_move_gate(t, dev, queue, 5, 7, 3, false)   //! a page's run down: three slots, positions off a block's grid
                qsa_rows_move_gate(t, dev, queue, 5, 7, 3, true)    //! ... and up
                qsa_rows_move_gate(t, dev, queue, 0, 9, 1, true)    //! one slot: the plane and the page laid out alike
                qsa_key_gate(t, dev, queue, 2, 8, far = true)
                qsa_key_pool_gate(t, dev, queue, 11, far = true)
                qsa_rows_move_gate(t, dev, queue, 5, 7, 1, false, far = true)
                qsa_rows_move_gate(t, dev, queue, 5, 7, 1, true, far = true)
                qsa_query_gate(t, dev, queue, 13, 1)
                qsa_query_gate(t, dev, queue, 13, 5)
                qsa_query_gate(t, dev, queue, 13, 5, 2)   //! the rows two projected rows in
                var inscope depths <- [13, 2051, 7, 8203]   //! four streams' rows
                qsa_query_routed_gate(t, dev, queue, depths)
            }
        } else {
            t |> skip("das_metal is not built on this platform; QSA indexer kernel checks skipped")
        }
    }
}

[test(description = "The Metal QSA indexer's scores and picks: the scores of rows seeing different blocks against the double form within 1e-5, the heads' rectification told apart; the matrix-unit scores at 1, 5, 8 and 256 rows over runs and threadgroups straddling the seen line, against the double form over the half queries within 1e-5 and against the stamp within the half queries' bound, and the routed form's scores of five streams' rows in one dispatch, each row against its own stream's keys at its route entry and a row that keeps every block it sees unscored, skipped by name without the Metal 4 tensor toolchain; the stamp's and the matrix-unit scores landing from a row four rows into the score plane, the rows ahead of it untouched; the pick lists word for word the CPU form's over random scores, ties at the bar in quarters, every score equal and the bar at zero, at seen = keep - 1, keep, keep + 1, 4 keep + 3 and 32768, several rows a dispatch; the routed lists of six streams' rows in one dispatch, each row's position read off its indexer route row, at none, keep - 1, keep, keep + 1, 4 keep + 3 and 32768 blocks; the bit masks word for word the CPU picks' at keep - 1, keep, keep + 1, around a word's last block and across a 32-block edge and at 32768, from a mask row three rows in, the words ahead of it and the guard words past the last row untouched, each row against the next row's picks the control")]
def test_metal_qsa_select_kernels(t : T?) {
    t |> run("the indexer's scores and pick lists == their CPU forms") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_gate(t) $(var dev : MetalDevice?; var queue : MetalCommandQueue?) {
                qsa_score_gate(t, dev, queue, 13, 1)
                qsa_score_gate(t, dev, queue, 150, 5)   //! 37 and 38 blocks: the rows' last blocks apart
                qsa_score_gate(t, dev, queue, 150, 3, 2)   //! the queries two projected rows in
                qsa_score_gate(t, dev, queue, 150, 3, 2, 4)   //! a stream's scores four rows into the step's
                qsa_score_mt_gate(t, dev, queue, 63, 1)       //! sixteen blocks seen: the fewest the form serves, one run
                qsa_score_mt_gate(t, dev, queue, 100, 1)      //! 25 blocks: the second run starts back over the seen line
                qsa_score_mt_gate(t, dev, queue, 150, 5, 2)   //! 37 and 38 blocks, the queries two projected rows in
                qsa_score_mt_gate(t, dev, queue, 507, 8, 3)   //! 127 and 128 blocks: the rows straddle a threadgroup's blocks
                qsa_score_mt_gate(t, dev, queue, 150, 5, 2, 4)   //! a stream's scores four rows into the step's
                qsa_score_mt_gate(t, dev, queue, 1000, 256, 1)   //! 250 to 314 blocks, 32 row tiles, three threadgroups of blocks
                qsa_score_mt_vs_stamp(t, dev, queue, 1000, 256)
                qsa_score_mt_vs_stamp(t, dev, queue, 2049, 9)  //! a verify's rows at the dense line
                var inscope streams <- [2051, 8203, 2047, 4099, 2055]   //! five streams' rows: 513, 2051, 512 - every block kept, unscored -, 1025 and 514 blocks
                qsa_score_mt_routed_gate(t, dev, queue, streams)
                qsa_score_gate(t, dev, queue, 150, 5, far = true)
                qsa_score_mt_gate(t, dev, queue, 150, 5, 2, far = true)
                qsa_score_mt_routed_gate(t, dev, queue, [4 * (QSA_KEEP + 88) - 1], far = true)
                let k4 = 4 * QSA_KEEP
                qsa_select_gate(t, dev, queue, k4 - 5, 8, QsaScores.spread)          //! keep - 1 and keep blocks: every block
                qsa_select_gate(t, dev, queue, k4 + 3, 5, QsaScores.spread)          //! keep + 1, then keep + 2
                qsa_select_gate(t, dev, queue, 4 * (4 * QSA_KEEP + 3) - 3, 3, QsaScores.spread)   //! 4 keep + 2 and 4 keep + 3
                qsa_select_gate(t, dev, queue, 131070, 2, QsaScores.spread)          //! 32767 and 32768 blocks
                qsa_select_gate(t, dev, queue, k4 + 3, 5, QsaScores.quarters)
                qsa_select_gate(t, dev, queue, 4 * (4 * QSA_KEEP + 3) - 3, 3, QsaScores.quarters)
                qsa_select_gate(t, dev, queue, 131070, 2, QsaScores.quarters)
                qsa_select_gate(t, dev, queue, k4 - 5, 8, QsaScores.equal)
                qsa_select_gate(t, dev, queue, k4 + 3, 5, QsaScores.equal)
                qsa_select_gate(t, dev, queue, 131070, 2, QsaScores.equal)
                qsa_select_gate(t, dev, queue, 4 * (4 * QSA_KEEP + 3) - 3, 3, QsaScores.zeros)
                qsa_select_gate(t, dev, queue, k4 + 3, 5, QsaScores.spread, 3)   //! a stream's lists three rows into the step's
                qsa_select_gate(t, dev, queue, k4 - 5, 2, QsaScores.equal, 1)
                var inscope depths <- [k4 + 3, 131071, k4 - 5, 4 * (4 * QSA_KEEP + 3) - 1, k4 - 1, 2]   //! six streams' rows: keep + 1, 32768, keep - 1, 4 keep + 3, keep and no block
                qsa_select_routed_gate(t, dev, queue, depths, QsaScores.spread)
                qsa_select_routed_gate(t, dev, queue, depths, QsaScores.quarters)
                qsa_select_routed_gate(t, dev, queue, depths, QsaScores.zeros)
                qsa_select_bits_gate(t, dev, queue, k4 - 5, 8, QsaScores.spread)      //! keep - 1 and keep blocks: every block
                qsa_select_bits_gate(t, dev, queue, k4 + 3, 5, QsaScores.spread)      //! keep + 1, then keep + 2
                qsa_select_bits_gate(t, dev, queue, k4 + 3, 5, QsaScores.quarters, 3)   //! ties at the bar, the masks three rows in
                qsa_select_bits_gate(t, dev, queue, k4 - 5, 8, QsaScores.equal)
                qsa_select_bits_gate(t, dev, queue, 4 * 1024 - 9, 9, QsaScores.spread)   //! 1022 to 1024 blocks: the rows straddle a word's last block
                qsa_select_bits_gate(t, dev, queue, 4 * 2080 - 1, 37, QsaScores.zeros, 2)   //! 37 rows, 2080 to 2089 blocks: words across a 32-block edge
                qsa_select_bits_gate(t, dev, queue, 131070, 2, QsaScores.spread)      //! 32767 and 32768 blocks: two words a thread
            }
        } else {
            t |> skip("das_metal is not built on this platform; QSA indexer kernel checks skipped")
        }
    }
}

//! row `r`'s keys in the gather cells: row `r` at `pos0 + r`, under `two` an odd row - the second stream's - eleven positions
//! shallower
def private gather_row_cnt(pos0, r : int; two : bool) : int => pos0 + r + 1 - (two && r % 2 == 1 ? 11 : 0)

//! The attention of `rows` rows from `pos0` over their pick lists (`enc_attn_gather16_c`, then the tile form's combine), `kvh`
//! K/V heads of `hs` serving `kvmul` q heads each, the keys split over `pieces`. `dense`: each row lists every block it sees,
//! and the rows match the packed tile stamp's over the same region through the same combine - a list one block short outside
//! the bar the control. Else each row lists eight hashed blocks of those it sees (each block's cells, then its unfinished
//! block's) against the CPU attention over exactly those cells, the attention over every cell outside the bar the control.
//! The route table sits past a row of a key at the plane's poisoned lead. `lead`: the queries bound past that many rows of NaN
//! and the combined rows landing past as many sentinel rows, which stay as they were. `two`: the rows are two streams' in
//! turn, each stream's K/V planes its own region of the arena and its rows eleven positions apart from the other's
//! `codec`: a block codec's region, the planes' rows quantized and the compare over their decoded values as halves
def private qsa_gather_gate(t : T?; var dev, queue; kvh, kvmul, hs, pos0, rows, pieces : int; dense : bool; gated : bool = false; lead_rows : int = 0;
                            two : bool = false; codec : string = "f16"; far : bool = false) {
    assert(codec == "f16" || !dense, "the dense compare runs the packed tile stamp, which reads an f16 region")
    assert(!far || !dense, "a far cell runs the pick-list stamp alone")
    let blocks = block_codec(codec)
    let nheads = kvh * kvmul
    let kvdim = kvh * hs
    let qd = nheads * hs
    let parts = hs / D_HS
    let qstride = qd + 36
    let lead = 512   //! the halves ahead of the K and V rows: one route step's worth of NaN
    let ncell = pos0 + rows
    let nsel = 8
    let lw = (dense ? ncell / QSA_RATIO : nsel) + 3
    let scale = 1.0 / sqrt(float(hs))
    let tag = "qsa_gather_{codec} kvh={kvh} kv_mul={kvmul} hs={hs} pos0={pos0} rows={rows} pieces={pieces} dense={dense} gated={gated} lead={lead_rows} two={two}{far ? " far" : ""}"
    let shift = far ? far_shift(block_codec(codec) ? 1 : 2, 0) : 0ul
    return if (far && !far_room(t, dev, tag, [shift + FAR_PLANE_SLACK, shift + FAR_PLANE_SLACK]))
    assert(lead_rows == 0 || !gated, "the gather stamp reads a gate off the queries' first row: an offset query plane carries none")
    assert(!two || !dense, "the tile form reads its first row's planes alone: two streams' rows compare against the CPU attention")
    let ns = two ? 2 : 1
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sg = hs == 256 ? stamp_of(@@enc_attn_gather16_c) : stamp_of(@@enc_attn_gather128_c)
        let sgb = (hs == 256
            ? (codec == "q8" ? stamp_of(@@enc_attn_gather_q8_c) : (codec == "nv4" ? stamp_of(@@enc_attn_gather_nv4_c) : stamp_of(@@enc_attn_gather_tq4_c)))
            : (codec == "q8" ? stamp_of(@@enc_attn_gather128_q8_c) : (codec == "nv4" ? stamp_of(@@enc_attn_gather128_nv4_c) : stamp_of(@@enc_attn_gather128_tq4_c))))
        let sgq = stamp_of(@@enc_attn_gather_q_c)
        let sc = stamp_of(@@enc_attncombd_c)
        let stp = stamp_of(@@enc_attn_tilepk16_c)
        var pso_g = blocks ? (mc |> keep_stamp(sgb, err)) : (mc |> keep_stamp(sg, err))
        var gather_ok = pso_ok(t, "{tag} gather", pso_g, err)
        var pso_q = mc |> keep_stamp(sgq, err)
        gather_ok = pso_ok(t, "{tag} gather q", pso_q, err) && gather_ok
        var pso_t = pso_g
        if (dense) {
            pso_t = mc |> keep_stamp(stp, err)
            gather_ok = pso_ok(t, "{tag} tile", pso_t, err) && gather_ok
        }
        var pso_c = mc |> keep_stamp(sc, err)
        return if (!pso_ok(t, "{tag} comb", pso_c, err) || !gather_ok)
        var inscope kh <- probe_halves(lead + ns * ncell * kvdim, 0x51ed27u + uint(hs), 1.0)
        var inscope vh <- probe_halves(lead + ns * ncell * kvdim, 0x2c1b3du + uint(kvmul), 1.0)
        for (i in range(lead)) {
            kh[i] = float16(NAN_SENTINEL)
            vh[i] = float16(NAN_SENTINEL)
        }
        var inscope kf <- [for (i in range(ns * ncell * kvdim)); float(kh[lead + i])]
        var inscope vf <- [for (i in range(ns * ncell * kvdim)); float(vh[lead + i])]
        //! a block codec's planes: the same route step of lead, then each key row's bytes; the truth its decoded values as halves
        let rowb = kvdim / 32 * codec_block_bytes(codec)
        var inscope kb, vb : array<uint8>
        if (blocks) {
            kb |> resize(2 * lead + ns * ncell * rowb)
            vb |> resize(2 * lead + ns * ncell * rowb)
            var inscope kraw := kf
            var inscope vraw := vf
            for (j in range(ns * ncell)) {
                codec_quant_row(codec, kb, 2 * lead + j * rowb, kf, j * kvdim, kraw, j * kvdim, kvdim)
                codec_quant_row(codec, vb, 2 * lead + j * rowb, vf, j * kvdim, vraw, j * kvdim, kvdim)
            }
            for (i in range(ns * ncell * kvdim)) {
                kf[i] = float(float16(kf[i]))
                vf[i] = float(float16(vf[i]))
            }
        }
        var inscope q <- [for (i in range(rows * qstride)); qsa_rand(i, 83, -2.0, 2.0)]
        var inscope blocks_of : array<array<int>>
        var inscope lst <- [for (_ in range(rows * lw)); 0xDEADBEEFu]
        var inscope short := lst   //! each row's list less its first block: the dense compare's control
        for (r in range(rows)) {
            let cnt = gather_row_cnt(pos0, r, two)
            let seen = cnt / QSA_RATIO
            var inscope kept <- dense ? [for (b in range(seen)); b] : hashed_blocks(0, seen, nsel, 1000 + r)
            var bl <- qsa_kept_list(kept, cnt, QSA_RATIO)
            lst[r * lw] = uint(length(bl))
            short[r * lw] = uint(length(bl) - 1)
            for (i, b in count(), bl) {
                lst[r * lw + 1 + i] = uint(b)
                if (i > 0) {
                    short[r * lw + i] = uint(b)
                }
            }
            blocks_of |> emplace(bl)
        }
        var inscope want, ctl : array<float>
        want |> resize(rows * qd)
        ctl |> resize(rows * qd)
        for (r in range(rows)) {
            let cnt = gather_row_cnt(pos0, r, two)
            let sb = (two ? r % 2 : 0) * ncell   //! the row's stream's first cell in the planes
            var inscope cells <- qsa_list_cells(blocks_of[r], cnt, QSA_RATIO)
            for (leg in range(dense ? 1 : 2)) {   //! 0: the listed cells; 1: every cell, the sparse lists' control
                let n = leg == 0 ? length(cells) : cnt
                var inscope kk <- [for (k in range(n * kvdim)); kf[(sb + (leg == 0 ? cells[k / kvdim] : k / kvdim)) * kvdim + k % kvdim]]
                var inscope vv <- [for (k in range(n * kvdim)); vf[(sb + (leg == 0 ? cells[k / kvdim] : k / kvdim)) * kvdim + k % kvdim]]
                for (h in range(nheads)) {
                    if (leg == 0) {
                        attn_row_oracle(q, r * qstride + h * hs, kk, 0, vv, 0, kvdim, h, hs, kvmul, n, scale, want, r * qd + h * hs)
                    } else {
                        attn_row_oracle(q, r * qstride + h * hs, kk, 0, vv, 0, kvdim, h, hs, kvmul, n, scale, ctl, r * qd + h * hs)
                    }
                }
            }
        }
        if (gated) {
            var inscope gate <- attn_gate_row(rows * qd)
            gate_rows(ctl, gate)
        }
        let bk = blocks ? (mc |> row_in(kb, shift)) : (mc |> row_in(kh, shift))
        let bv = blocks ? (mc |> row_in(vb, shift)) : (mc |> row_in(vh, shift))
        var inscope qlead <- [for (_ in range(lead_rows * qstride)); NAN_SENTINEL]
        qlead |> push_from(q)
        let bq = gated ? (mc |> in_(gated_batch(t, tag, q, rows, qstride, qd, hs, qd, want))) : (mc |> in_(qlead))
        let bq_tile = lead_rows > 0 ? (mc |> in_(q)) : bq   //! the tile form's queries from their first row
        let qoff = uint64(lead_rows * qstride * 4)
        let yoff = uint64(lead_rows * qd * 4)
        let bl = mc |> in_plain(lst)
        let bls = mc |> in_plain(short)
        let tp = int(attn_tile_pieces(int64(ncell)))
        let bpart = mc |> out_words(rows * nheads * parts * pieces * 132, -1000.0)
        let bpart2 = mc |> out_words(rows * nheads * parts * tp * 132, -1000.0)
        let bpart3 = mc |> out_words(rows * nheads * parts * pieces * 132, -1000.0)
        let by = mc |> out_words((lead_rows + rows) * qd, -1000.0)
        let by2 = mc |> out_words(rows * qd, -1000.0)
        let by3 = mc |> out_words(rows * qd, -1000.0)
        var inscope rows_at <- [RouteAt(cnt = 1l)]
        for (r in range(rows)) {
            let at = uint64(2 * lead + (two ? r % 2 : 0) * ncell * (blocks ? rowb : 2 * kvdim))
            rows_at |> push(RouteAt(koff = at, voff = at, cap = int64(far ? FAR_CAP : 0), cnt = int64(gather_row_cnt(pos0, r, two))))
        }
        var inscope routes <- route_table(rows_at)
        let brt = mc |> in_plain(routes)
        let rtoff = ROUTE_ROW_BYTES
        let bsink = mc |> in_(plane_of(nheads * parts, 0.0))
        let qs = gated ? 2 * qd : qstride
        var ga = SqAttnTileArgs(lay = far ? uint(FAR_LAY) : 0u, layr = 0ul, kstride = uint(blocks ? kvdim / 32 : kvdim), nheads = uint(nheads), kv_mul = uint(kvmul), hs = uint(hs),
            scale = scale, qstride = uint(qs), qhs = gated ? uint(2 * hs) : 0u, gated = gated ? 1u : 0u, np = uint(pieces), lw = uint(lw),
            ratio = uint(QSA_RATIO))
        var kac = SqAttnCombDArgs(nchmax = uint(pieces), nheads = uint(nheads * parts), hs = uint(D_HS), hass = 0u, hdiv = uint(parts))
        let bqh = mc |> out_words(int(attn_gather_q_halves(int64(rows), int64(kvh), int64(hs))), float16(NAN_SENTINEL))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let (k, v, qb, p, rt, qt) = (mc.buf[bk], mc.buf[bv], mc.buf[bq], mc.buf[bpart], mc.buf[brt], mc.buf[bqh])
            stamp_run(sgq, pso_q) {
                invoke(sgq.enc, enc, qb, qoff, qt, ga, int64(nheads), int64(rows))
            }
            if (blocks) {
                stamp_run(sgb, pso_g) {
                    invoke(sgb.enc, enc, k, v, qb, p, rt, rtoff, ga, qt, mc.buf[bl], k, v, int64(pieces), int64(kvh), int64(rows))
                }
            } else {
                stamp_run(sg, pso_g) {
                    invoke(sg.enc, enc, k, v, qb, p, rt, rtoff, ga, qt, mc.buf[bl], int64(pieces), int64(kvh), int64(rows))
                }
            }
            stamp_run(sc, pso_c) {
                invoke(sc.enc, enc, p, mc.buf[by], yoff, rt, rtoff, kac, mc.buf[bsink], int64(nheads * parts), int64(rows))
            }
            if (dense) {
                let (p2, p3) = (mc.buf[bpart2], mc.buf[bpart3])
                stamp_run(sg, pso_g) {
                    invoke(sg.enc, enc, k, v, qb, p3, rt, rtoff, ga, qt, mc.buf[bls], int64(pieces), int64(kvh), int64(rows))
                }
                stamp_run(sc, pso_c) {
                    invoke(sc.enc, enc, p3, mc.buf[by3], 0ul, rt, rtoff, kac, mc.buf[bsink], int64(nheads * parts), int64(rows))
                }
                var kat = SqAttnTileArgs(lay = 0u, layr = 0ul, kstride = uint(kvdim), nheads = uint(nheads), kv_mul = uint(kvmul), hs = uint(hs),
                    scale = scale, qstride = uint(qs), keys = uint(ncell), rows = uint(rows), qhs = ga.qhs, gated = ga.gated, np = uint(tp))
                var kat_c = kac
                kat_c.nchmax = uint(tp)
                stamp_run(stp, pso_t) {
                    invoke(stp.enc, enc, k, v, mc.buf[bq_tile], p2, rt, rtoff, kat, int64(tp), int64(kvh) * attn_tile_pack_chunks(int64(rows), int64(kvmul)))
                }
                stamp_run(sc, pso_c) {
                    invoke(sc.enc, enc, p2, mc.buf[by2], 0ul, rt, rtoff, kat_c, mc.buf[bsink], int64(nheads * parts), int64(rows))
                }
            }
        }
        return if (!ran)
        //! `by`'s rows behind its sentinel lead: the lead's own rows the fill they were given
        var inscope wantl <- [for (_ in range(lead_rows * qd)); -1000.0]
        wantl |> push_from(want)
        if (dense) {
            var inscope tile <- buf_download(mc.buf[by2], rows * qd, type<float>)
            var inscope tilel <- [for (_ in range(lead_rows * qd)); -1000.0]
            tilel |> push_from(tile)
            check_buf(t, tag, mc.buf[by], tilel, BAR_ATTN, Shape(row_width = qd, head_width = hs))
            check_buf(t, "{tag} cpu", mc.buf[by], wantl, BAR_ATTN, Shape(row_width = qd, head_width = hs))
            var inscope got3 <- buf_download(mc.buf[by3], rows * qd, type<float>)
            check_exceeds(t, "{tag}: the lists one block short against the tile form (the compare's control)", got3, tile, BAR_ATTN)
        } else {
            check_buf(t, tag, mc.buf[by], wantl, BAR_ATTN, Shape(row_width = qd, head_width = hs))
            var inscope got <- buf_download(mc.buf[by], (lead_rows + rows) * qd, type<float>)
            var inscope ctll <- [for (_ in range(lead_rows * qd)); -1000.0]
            ctll |> push_from(ctl)
            check_exceeds(t, "{tag}: the attention over every cell (the pick list's control)", got, ctll, BAR_ATTN)
        }
    }
}

[test(description = "The Metal QSA indexer's rope table holds a power of two of rows from 4096: asking 100 rows builds it once, the next 3996 asks one row deeper each build nothing, row 4097 builds once more at 8192 and row 8192 nothing; a row's cos and sin are the same bits in the 4096-row and the 8192-row table; another rope of the same rows builds again")]
def test_metal_qsa_rope_tab_growth(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        t |> equal(qsa_rope_tab_rows(1l), 4096l, "the first table holds 4096 rows")
        t |> equal(qsa_rope_tab_rows(4096l), 4096l, "... which serve row 4096")
        t |> equal(qsa_rope_tab_rows(4097l), 8192l, "a row past them doubles the table")
        t |> equal(qsa_rope_tab_rows(120578l), 131072l, "120578 rows ride 131072")
        with_metal_decode_gate(t) $(var _queue : MetalCommandQueue?) {
            var m = Model()
            m.config.head_size = 64l
            m.config.rope_dim = 0l
            m.config.rope_freq_base = 10000.0
            m.config.rope_freq_scale = 1.0
            let b0 = metal_qsa_rope_tab_builds()
            var tab = metal_qsa_rope_tab(m, 100l)
            t |> equal(tab.crow, 32l, "a head of 64 rotates 32 pairs")
            t |> equal(metal_qsa_rope_tab_builds() - b0, 1l, "the first ask builds the table")
            var first : array<float>
            unsafe {
                let pc = reinterpret<float?>(metal_buffer_contents(tab.bcos))
                let ps = reinterpret<float?>(metal_buffer_contents(tab.bsin))
                for (i in range64(4096l * 32l)) {
                    first |> push(pc[i])
                    first |> push(ps[i])
                }
            }
            for (rows in range64(101l, 4097l)) {
                tab = metal_qsa_rope_tab(m, rows)
            }
            t |> equal(metal_qsa_rope_tab_builds() - b0, 1l, "rows up to 4096 asked one deeper at a time build nothing")
            tab = metal_qsa_rope_tab(m, 4097l)
            t |> equal(metal_qsa_rope_tab_builds() - b0, 2l, "row 4097 builds the table again")
            tab = metal_qsa_rope_tab(m, 8192l)
            t |> equal(metal_qsa_rope_tab_builds() - b0, 2l, "... at 8192 rows, which row 8192 finds built")
            var differ = 0
            unsafe {
                let pc = reinterpret<float?>(metal_buffer_contents(tab.bcos))
                let ps = reinterpret<float?>(metal_buffer_contents(tab.bsin))
                for (i in range64(4096l * 32l)) {
                    differ += (pc[i] != first[i * 2l] || ps[i] != first[i * 2l + 1l]) ? 1 : 0
                }
            }
            t |> equal(differ, 0, "a row's cos and sin are the same bits in the longer table")
            m.config.rope_freq_base = 1000000.0
            tab = metal_qsa_rope_tab(m, 100l)
            t |> equal(metal_qsa_rope_tab_builds() - b0, 3l, "another rope builds its own table")
        }
    } else {
        t |> skip("das_metal is not built on this platform")
    }
}

[test(description = "The Metal attention over QSA pick lists, joined by the tile form's combine: every block listed matches the packed tile stamp within 2e-3 (a list one block short outside it), and eight hashed blocks with their rows' unfinished blocks - none, and three cells - match a CPU attention over exactly those cells (every cell outside it), at 24 q heads over two K/V heads of 256 gated and not, 16 over two of 256 and 8 over two of 128, one and five rows, one piece and several, a piece count leaving pieces empty, and the queries and combined rows at a byte offset past NaN query rows and sentinel rows, the sentinel rows left as they were")]
def test_metal_qsa_gather_kernels(t : T?) {
    t |> run("the gather attention over pick lists == the tile form, and the CPU attention over the listed cells") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_gate(t) $(var dev : MetalDevice?; var queue : MetalCommandQueue?) {
                qsa_gather_gate(t, dev, queue, 2, 12, 256, 130, 1, 1, true)
                qsa_gather_gate(t, dev, queue, 2, 12, 256, 126, 5, 3, true, true)
                qsa_gather_gate(t, dev, queue, 2, 4, 128, 126, 5, 2, true)
                qsa_gather_gate(t, dev, queue, 2, 12, 256, 195, 1, 1, false)          //! a count of 196: no unfinished block
                qsa_gather_gate(t, dev, queue, 2, 12, 256, 195, 5, 4, false)          //! counts 196 .. 200: tails of 0 to 3 cells
                qsa_gather_gate(t, dev, queue, 2, 12, 256, 195, 5, 6, false, true)    //! 35 keys at most, three tiles: pieces 3 to 5 empty
                qsa_gather_gate(t, dev, queue, 2, 8, 256, 198, 1, 3, false)           //! a count of 199: three tail cells
                qsa_gather_gate(t, dev, queue, 2, 8, 256, 195, 5, 1, false, true)
                qsa_gather_gate(t, dev, queue, 2, 4, 128, 195, 5, 4, false)
                qsa_gather_gate(t, dev, queue, 2, 8, 256, 195, 5, 4, false, false, 3)   //! the window's chunk: queries and rows at an offset
                qsa_gather_gate(t, dev, queue, 2, 12, 256, 126, 5, 3, true, false, 2)
                qsa_gather_gate(t, dev, queue, 2, 12, 256, 195, 6, 4, false, false, 0, true)   //! two streams' rows in turn: planes and depths their own
                qsa_gather_gate(t, dev, queue, 2, 4, 128, 195, 5, 4, false, true, 0, true)
                for (codec in ["q8", "tq4", "nv4"]) {   //! the pick-list stamps over a block codec's region, at both heads
                    qsa_gather_gate(t, dev, queue, 2, 12, 256, 195, 5, 4, false, codec = codec)
                    qsa_gather_gate(t, dev, queue, 2, 8, 256, 195, 5, 4, false, false, 3, codec = codec)
                    qsa_gather_gate(t, dev, queue, 2, 4, 128, 195, 5, 4, false, true, 0, true, codec = codec)
                }
                for (codec in ["f16", "q8", "tq4", "nv4"]) {
                    qsa_gather_gate(t, dev, queue, 2, 12, 256, 195, 5, 4, false, codec = codec, far = true)
                }
            }
        } else {
            t |> skip("das_metal is not built on this platform; QSA gather attention checks skipped")
        }
    }
}
