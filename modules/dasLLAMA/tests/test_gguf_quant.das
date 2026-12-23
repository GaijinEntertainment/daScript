options gen2
options stack = 524288   // the load cell runs the engine's loader, which takes the program roots' budget
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require dasllama/dasllama_convert  // the codec layer under test — direct require pins the new module API
require dasllama/dasllama_gguf
require dasllama/dasllama_layout   // q8_gather_rows - the row-major gather the device split equals
require dasllama/dasllama_common    // dequant_kq_plane_sb - the plane dequant the f32 fallback must match
require dasllama/dasllama_load   // load_model_ - the load's decline of an unread tensor type
require dasllama/dasllama_gpu_tier   // with_cpu_home_: the decline cells' loads are the CPU home's
require dasllama/dasllama_image   // the home mint a q8 load runs through (its [init] registers it)
require dasllama/dasllama_tower   // tower_read_gemm_q8: the q8 lane's read of a Q8_0 GEMM as stored
require dasllama/dasllama_arch_llama   // the llama arch the demotion cells' synthetic files declare
require dasllama/dasllama_arch_phi3   // the phi3 arch: its fused slices
require dasllama/dasllama_env   // g_env_engine.prefetch: the read-ahead's knob
require dasllama/dasllama_par   // set_single_thread_: the walk's single-thread leg
require dasllama/dasllama_math   // select_matmul_backend_for_load_, kernel_backend_has_kq - the backend a load picks and whether it repacks a K-quant region
require daslib/fio
require math
require strings
require daslib/enum_trait
require _gguf_writer   // gguf_header, gguf_tensor_info, gguf_pad_data: the synthetic file's bytes
require _compares   // mismatch_exact: the exact byte compare
require _model_form

// Byte-level GGUF quant-format gates on a synthetic in-memory file: the dequant arm must match an
// independently hand-rolled reference, and the exact-transcode rails must be bit-exact against
// the dequant. Token-level gates on real files live in test_parity.das.

// Q5_0 fixture: 3 blocks x 32 elems, 22 bytes each (fp16 d, 4B high bits, 16B split-half nibbles).
// d bit patterns with exact float values; qh covers none/all/mixed high bits; qs is a pseudo-ramp.
let Q5_D_BITS <- fixed_array(0x3C00, 0xB800, 0x3400)
let Q5_D_VALS <- fixed_array(1.0, -0.5, 0.25)
let Q5_QH <- fixed_array(0x00000000, 0xFFFFFFFF, 0x5A5A3CC3)

def private q5_qs_byte(blk, j : int) : uint => uint((j * 7 + blk * 13) & 255)

// Independent reference: lane k of block blk (Q5_0 dequant semantics — the high bit of
// lane k is bit k of qh; the nibble is split-half packed).
def private q5_ref(blk, k : int) : float {
    let nib = k < 16 ? int(q5_qs_byte(blk, k)) & 15 : int(q5_qs_byte(blk, k - 16)) >> 4
    let hi = (int(Q5_QH[blk] >> uint(k)) & 1) << 4
    return float((nib | hi) - 16) * Q5_D_VALS[blk]
}

// Minimal single-tensor GGUF: v3 header, 0 KVs, one 1-D tensor "t" of `gtype`, data at alignment 32.
def private synth_gguf(gtype : int; n_elem : int64; data : array<uint8>) : array<uint8> {
    var b : array<uint8>
    gguf_header(b, 1ul, 0ul)
    gguf_tensor_info(b, "t", [uint64(n_elem)], gtype, 0ul)
    gguf_pad_data(b)
    b |> push_from(data)
    return <- b
}

def private synth_q5_0_bytes : array<uint8> {
    var data : array<uint8>
    data |> reserve(3 * 22)
    for (blk in range(3)) {
        gguf_put_le(data, uint64(Q5_D_BITS[blk]), 2)   // fp16 d
        gguf_put_le(data, uint64(Q5_QH[blk]), 4)       // 32 high bits
        for (j in range(16)) {
            data |> push(uint8(q5_qs_byte(blk, j)))
        }
    }
    return <- data
}

[test(description = "`ggml_type_bytes` returns the ggml block sizes for K, i-quant, Q8_0 and F16 types and 0 for an unknown type, `ggml_type_name` the upstream spelling, and every KqFmt names its ggml type and block bytes")]
def test_gguf_type_sizes(t : T?) {
    t |> run("ggml_type_bytes follows the ggml block sizes and ggml_type_name the upstream spelling") @(t : T?) {
        t |> equal(144l, ggml_type_bytes(GGML_TYPE_Q4_K, 256l))
        t |> equal(210l, ggml_type_bytes(GGML_TYPE_Q6_K, 256l))
        t |> equal(136l, ggml_type_bytes(GGML_TYPE_IQ4_XS, 256l))
        t |> equal(110l, ggml_type_bytes(GGML_TYPE_IQ3_S, 256l))
        t |> equal(82l, ggml_type_bytes(GGML_TYPE_IQ2_S, 256l))
        t |> equal(34l, ggml_type_bytes(GGML_TYPE_Q8_0, 32l))
        t |> equal(18l, ggml_type_bytes(GGML_TYPE_IQ4_NL, 32l))
        t |> equal(2048l, ggml_type_bytes(GGML_TYPE_F16, 1024l))
        t |> equal(0l, ggml_type_bytes(99, 256l))
        t |> equal("IQ4_XS", ggml_type_name(GGML_TYPE_IQ4_XS))
        t |> equal("Q8_0", ggml_type_name(GGML_TYPE_Q8_0))
        t |> equal("type 99", ggml_type_name(99))
    }
    t |> run("every kq format names its ggml type, and kq_disk_bytes is that type's block bytes") @(tt : T?) {
        tt |> equal(GGML_TYPE_Q4_K, kq_ggml_type(KqFmt.k4))
        tt |> equal(GGML_TYPE_IQ2_XXS, kq_ggml_type(KqFmt.iq2xxs))
        tt |> equal(GGML_TYPE_Q8_0, kq_ggml_type(KqFmt.q8))
        tt |> equal(144l, kq_disk_bytes(KqFmt.k4, 256l))
        tt |> equal(34l, kq_disk_bytes(KqFmt.q8, 32l))
        tt |> equal(18l, kq_disk_bytes(KqFmt.iq4nl, 32l))
        for (f in type<KqFmt>) {
            tt |> success(kq_ggml_type(f) >= 0, "{f} names a ggml type")
            tt |> success(kq_disk_bytes(f, 256l) > 0l, "{f} has block bytes")
        }
    }
}

//! the panic text of a load of `bytes` written as a file of its own
def private load_panic(bytes : array<uint8>; name : string) : string {
    own_load("asserts on the load itself - its refusal: a synthetic GGUF written to scratch")
    let path = path_join(test_temp_dir(), name)
    fopen(path, "wb") $(f) {
        fwrite(f, bytes)
    }
    return panic_text() ${
        with_cpu_home_() {   //! the subject is the gguf reader's decline: the load is the CPU home's, asked by name
            var m <- load_model_(path, QuantMode.q8)
            delete m
        }
    }
}

[test(description = "Loading a synthetic GGUF whose tensor is Q4_1 panics naming the tensor and its disk type, while the same file at Q8_0 passes the type check and stops later on missing metadata")]
def test_gguf_load_declines_unread_types(t : T?) {
    t |> run("the load declines a file carrying a tensor of a type the reader has no arm for, naming the tensor and the type") @(t : T?) {
        var q41 : array<uint8>
        q41 |> resize(20)   //! one Q4_1 block: an f16 d and m, 16 nibble bytes
        let gg <- synth_gguf(GGML_TYPE_Q4_1, 32l, q41)
        let why = load_panic(gg, "q4_1.gguf")
        t |> success(find(why, "tensor 't' is Q4_1 on disk") >= 0, "the load names the tensor and its type: {why}")
        var q8 : array<uint8>
        q8 |> resize(34)
        let served <- synth_gguf(GGML_TYPE_Q8_0, 32l, q8)
        let past = load_panic(served, "q8_0.gguf")
        t |> success(!empty(past) && find(past, "on disk") < 0, "the control: the same file at Q8_0 reads past the type check and stops on its missing metadata: {past}")
    }
}

//! the demotions a plan-load of a synthetic one-layer `arch` model records - `dim` wide, a 512-wide FFN, its matrices
//! Q8_0 but those `types` retypes - its file removed after
def private plan_demotions(arch : string; dim : int64; types : table<string; int>) : array<MintDemotion> {
    own_load("plan-loads a synthetic file: the load's demotion records are the subject, no model form")
    let path = path_join(test_temp_dir(), "dasllama_demote_{arch}_{dim}.gguf")
    var inscope ts <- tiny_model_tensors(dim, 512l, 64l, arch == "phi3")
    for (x in ts) {
        x.gtype = types?[x.name] ?? x.gtype
    }
    var empty_set : array<MintDemotion>
    return <- empty_set if (!write_tiny_gguf(path, arch, dim, 512l, 64l, ts))
    let prior_backend = kernel_backend_seat()   //! the load picks a backend: later cells read the one they found
    var mt = Model()
    var jobs : array<FillJob>
    load_gguf_streaming(path, QuantMode.q8, mt, jobs) $ [unused_argument(gm, gb)] (gm : GGUFMeta; gb : array<uint8>) => true
    restore_kernel_backend(prior_backend)
    delete jobs
    fill_plan_begin()   //! an empty plan in its place: the plane totals the load left would size the later cells' direct fills
    fill_plan_take(jobs)
    delete mt
    remove(path)
    return <- load_mint_demotions()
}

[test(description = "A plan-load records a tensor the native tier cannot serve as stored, once, with its disk type and its site's reason: a Q5_K row off the 256 lattice, a dense MXFP4 matrix with no native lane, and every K-quant tensor of a phi3 whose fused slices are off the lattice; Q4_K and Q8_0 rows on the lattice record none")]
def test_mint_demotion_records(t : T?) {
    t |> run("a clean file records no demotion (the control)") @(t : T?) {
        var inscope d <- plan_demotions("llama", 256l, {"blk.0.attn_q.weight" => GGML_TYPE_Q4_K})
        t |> equal(length(d), 0, "a Q4_K row on the lattice and Q8_0 everywhere else serve as stored")
    }
    t |> run("a row off its format's block size") @(t : T?) {
        var inscope d <- plan_demotions("llama", 320l, {"blk.0.attn_q.weight" => GGML_TYPE_Q5_K})
        t |> equal(length(d), 1, "the one Q5_K tensor alone")
        return if (length(d) != 1)
        t |> equal(d[0].tensor, "blk.0.attn_q.weight")
        t |> equal(d[0].disk_type, "Q5_K")
        t |> equal(d[0].reason, "a 320-wide row is no multiple of 256")
    }
    t |> run("a type with no native lane") @(t : T?) {
        var inscope d <- plan_demotions("llama", 256l, {"blk.0.attn_k.weight" => GGML_TYPE_MXFP4})
        t |> equal(length(d), 1, "the one dense MXFP4 tensor alone")
        return if (length(d) != 1)
        t |> equal(d[0].tensor, "blk.0.attn_k.weight")
        t |> equal(d[0].disk_type, "MXFP4")
        t |> equal(d[0].reason, "MXFP4 has no native lane on this tensor")
    }
    t |> run("a fused model off the lattice demotes every quantized tensor") @(t : T?) {
        var inscope d <- plan_demotions("phi3", 320l, {"blk.0.ffn_down.weight" => GGML_TYPE_Q4_K,
            "blk.0.attn_output.weight" => GGML_TYPE_Q4_0})
        t |> equal(length(d), 2, "the Q4_K and Q4_0 tensors, each once")
        for (x in d) {
            t |> success(find(x.reason, "every K-quant and per-32 tensor of the model serves as q8") >= 0,
                "{x.tensor} names the model-wide reason: {x.reason}")
        }
    }
}

[test(description = "On a synthetic two-group Q2_0 tensor the plane transcode lands a group at a group-aligned element offset and refuses one inside a 64-weight group, the offset form refuses a quant or scale offset off the group stride, and the f32 reader refuses a slice that starts inside a group, each refusal naming the tensor")]
def test_gguf_grouped_offsets_refuse(t : T?) {
    let f = KqFmt.q20
    let d = kq_desc(f)
    let ge = kq_group_elems(f)
    var data : array<uint8>
    data |> resize(2l * d.disk_bytes)
    let gg <- synth_gguf(d.ggml_type, 2l * ge, data)
    var m <- parse_gguf_meta(gg)
    var kq, ks : array<uint8>
    kq |> resize(4l * d.sgroup * d.qsb)
    ks |> resize(4l * d.ssb)
    let aligned = panic_text() ${
        gguf_transcode_kq(m, gg, "t", f, kq, ks, ge, ge)
    }
    t |> equal(aligned, "", "the control: one group lands at a group-aligned element offset")
    let inside = panic_text() ${
        gguf_transcode_kq(m, gg, "t", f, kq, ks, d.elems, ge)
    }
    t |> success(find(inside, "tensor 't'") >= 0 && find(inside, "not group-aligned") >= 0,
        "an element offset inside a group is refused by name: {inside}")
    let quant_off = panic_text() ${
        gguf_transcode_kq_at(m, gg, "t", f, kq, ks, d.qsb, 0l, ge)
    }
    t |> success(find(quant_off, "tensor 't'") >= 0 && find(quant_off, "group stride") >= 0,
        "a quant offset off the group stride is refused by name: {quant_off}")
    let scale_off = panic_text() ${
        gguf_transcode_kq_at(m, gg, "t", f, kq, ks, 0l, 1l, ge)
    }
    t |> success(find(scale_off, "tensor 't'") >= 0 && find(scale_off, "group stride") >= 0,
        "a scale offset off the scale unit is refused by name: {scale_off}")
    let on_stride = panic_text() ${
        gguf_transcode_kq_at(m, gg, "t", f, kq, ks, d.qsb * d.sgroup, d.ssb, ge)
    }
    t |> equal(on_stride, "", "the control: the offset form lands a group on the stride")
    var deq : array<float>
    deq |> resize(2l * ge)
    let slice = panic_text() ${
        gguf_read_tensor_f32(m, gg, "t", deq, 0l, ge, d.elems)
    }
    t |> success(find(slice, "tensor 't'") >= 0 && find(slice, "group-aligned") >= 0,
        "an f32 read that starts inside a group is refused by name: {slice}")
    let whole = panic_text() ${
        gguf_read_tensor_f32(m, gg, "t", deq, 0l, ge, ge)
    }
    t |> equal(whole, "", "the control: the f32 reader takes the second group")
    delete m
}

[test(description = "On a synthetic 3-block Q5_0 tensor the f32 reader matches a hand-rolled ggml reference exactly, the Q8 transcode keeps d verbatim and reproduces every value bit for bit, and a src_off slice lands the full run's bytes")]
def test_gguf_q5_0(t : T?) {
    // The dequant arm (gguf_read_tensor_f32) must match the hand-rolled reference exactly.
    t |> run("q5_0 dequant matches ggml reference") @(t : T?) {
        let gg <- synth_gguf(6, 96l, synth_q5_0_bytes())   // GGML_TYPE_Q5_0
        var m <- parse_gguf_meta(gg)
        var deq : array<float>
        deq |> resize(96)
        gguf_read_tensor_f32(m, gg, "t", deq, 0l, 96l)
        for (i in range(96)) {
            t |> success(deq[i] == q5_ref(i / 32, i % 32), "dequant lane must match reference")
        }
        delete m
    }
    // The Q8 transcode is exact by construction: scale = d verbatim, int8 = q - 16, so
    // float(q) * s reproduces every dequant value bit-for-bit.
    t |> run("q5_0 -> q8 transcode is bit-exact") @(t : T?) {
        let gg <- synth_gguf(6, 96l, synth_q5_0_bytes())
        var m <- parse_gguf_meta(gg)
        var q : array<int8>
        var s : array<float>
        q |> resize(96)
        s |> resize(3)
        gguf_transcode_q5_0_to_q8(m, gg, "t", q, s, 0l, 0l, 96l)
        for (blk in range(3)) {
            t |> success(s[blk] == Q5_D_VALS[blk], "scale must be d verbatim")
        }
        for (i in range(96)) {
            t |> success(float(q[i]) * s[i / 32] == q5_ref(i / 32, i % 32), "q8 form must be bit-exact")
        }
        delete m
    }
    // The src_off slice path (fused-tensor splits) must land the same bytes as the full run.
    t |> run("q5_0 transcode src_off slice matches full run") @(t : T?) {
        let gg <- synth_gguf(6, 96l, synth_q5_0_bytes())
        var m <- parse_gguf_meta(gg)
        var q : array<int8>
        var s : array<float>
        q |> resize(96)
        s |> resize(3)
        gguf_transcode_q5_0_to_q8(m, gg, "t", q, s, 0l, 0l, 96l)
        var q2 : array<int8>
        var s2 : array<float>
        q2 |> resize(32)
        s2 |> resize(1)
        gguf_transcode_q5_0_to_q8(m, gg, "t", q2, s2, 0l, 0l, 32l, 32l)
        t |> success(s2[0] == s[1], "sliced scale matches")
        for (i in range(32)) {
            t |> success(q2[i] == q[32 + i], "sliced quants match")
        }
        delete m
    }
}

//! five Q8_0 blocks: a halfword scale with an exact float value, then 32 quant bytes that differ by block and lane
let Q8_SPLIT_D_BITS <- fixed_array(0x3C00, 0xB800, 0x3400, 0x4500, 0x0400)

def private synth_q8_0_bytes : array<uint8> {
    var data : array<uint8>
    data |> reserve(5 * 34)
    for (blk in range(5)) {
        gguf_put_le(data, uint64(Q8_SPLIT_D_BITS[blk]), 2)
        for (j in range(32)) {
            data |> push(uint8((j * 11 + blk * 37 + 5) & 255))
        }
    }
    return <- data
}

[test(description = "On a synthetic 5-block Q8_0 tensor whose blocks reach -128 the f32-scale q8 lane read (`tower_read_gemm_q8`) keeps the file's quants and widened scales as stored, where dequantizing and requantizing them (the control) moves blocks; `gguf_q8_0_at` names the tensor's first block byte in the mapping and its element count, and (-1, 0) for a missing tensor")]
def test_tower_read_gemm_q8_stored(t : T?) {
    let data <- synth_q8_0_bytes()
    let gg <- synth_gguf(GGML_TYPE_Q8_0, 160l, data)
    var m <- parse_gguf_meta(gg)
    let at = gguf_q8_0_at(m, "t")
    t |> equal(at.n, 160l, "the tensor's element count")
    t |> equal(mismatch_exact(gg, data, int(at.at), 0, length(data)), 0, "the first block's byte is the tensor's data in the mapping")
    t |> equal(gguf_q8_0_at(m, "missing").at, -1l, "a missing tensor has no block")
    var q : array<int8>
    var s : array<float>
    q |> resize(160)
    s |> resize(5)
    var @scratch wscratch : array<float>
    tower_read_gemm_q8(m, gg, "t", q, s, wscratch, 0l, 160l, "test")
    var bad = 0
    for (blk in range(5)) {
        bad += s[blk] == f16_to_f32(Q8_SPLIT_D_BITS[blk]) ? 0 : 1
        for (j in range(32)) {
            bad += uint8(q[blk * 32 + j]) == data[blk * 34 + 2 + j] ? 0 : 1
        }
    }
    t |> equal(bad, 0, "every block's quants and scale are the file's")
    var f : array<float>
    f |> resize(160)
    gguf_read_tensor_f32(m, gg, "t", f, 0l, 160l)
    var rq : array<int8>
    var rs : array<float>
    rq |> resize(160)
    rs |> resize(5)
    quantize_q8_0_into(f, 160l, rq, rs, 0l, 0l)
    var moved = 0
    for (i in range(160)) {
        moved += rq[i] == q[i] ? 0 : 1
    }
    t |> success(moved > 0, "the control - the dequantized blocks requantize to other quants ({moved} moved)")
}

[test(description = "On a synthetic 40-block Q8_0 tensor (40 rows of 32) the laid q8 read (`tower_read_gemm_q8_laid`) under the load's repacking backend writes the bytes of a plain read repacked in place, at its offset alone, and without `rep` the plain read's; the control - the backend's interleave differs from the row-major read. On a load backend that lays row-major the repacked half skips by name", timeout = 600)]
def test_tower_read_gemm_q8_laid(t : T?) {
    var data <- synth_q8_0_bytes()
    for (_ in range(7)) {   //! 40 rows: two full row groups of the widest interleave (16 rows) and a tail
        data |> push_from(synth_q8_0_bytes())
    }
    let gg <- synth_gguf(GGML_TYPE_Q8_0, 1280l, data)
    var m <- parse_gguf_meta(gg)
    var @scratch wscratch : array<float>
    var ref_q, laid_q, flat_q : array<int8>
    var ref_s, laid_s, flat_s : array<float>
    ref_q |> resize(1312)
    laid_q |> resize(1312)
    for (i in range(1312)) {
        ref_q[i] = int8(i % 7 - 3)
        laid_q[i] = ref_q[i]
    }
    ref_s |> resize(41)
    laid_s |> resize(41)
    tower_read_gemm_q8(m, gg, "t", ref_q, ref_s, wscratch, 32l, 1280l, "test")
    flat_q := ref_q
    flat_s := ref_s
    var plain_q : array<int8>
    var plain_s : array<float>
    plain_q |> resize(1312)
    plain_s |> resize(41)
    tower_read_gemm_q8_laid(m, gg, "t", plain_q, plain_s, wscratch, 32l, 32l, 1280l, false, "test")
    var unlaid = 0
    for (i in range(32, 1312)) {
        unlaid += plain_q[i] == flat_q[i] ? 0 : 1
    }
    t |> equal(unlaid, 0, "without `rep` the laid read is the plain read")
    if (!select_matmul_backend_for_load_()) {
        t |> skip("this box's load backend lays q8 planes row-major: the repacked laid read has no case here")
        return
    }
    repack_q8q8_weight(ref_q, ref_s, 32l, 32l, 40l)
    tower_read_gemm_q8_laid(m, gg, "t", laid_q, laid_s, wscratch, 32l, 32l, 1280l, true, "test")
    var differ = 0
    var moved = 0
    for (i in range(1312)) {
        differ += laid_q[i] == ref_q[i] ? 0 : 1
        moved += flat_q[i] == ref_q[i] ? 0 : 1
    }
    for (i in range(41)) {
        differ += laid_s[i] == ref_s[i] ? 0 : 1
    }
    t |> equal(differ, 0, "the laid read equals the plain read repacked in place, the bytes before its offset untouched")
    t |> success(moved > 0, "the control - the interleave moves {moved} quants off the row-major read")
}

[test(description = "A synthetic F16 tensor [2][3] laid by `tower_put_halves` at [3][4] past an offset lands its halfwords as stored on the padded pitch, zero halfwords in the pad column and the pad row, and leaves the bytes before its offset alone; the control - the prefill differs from every byte it writes", timeout = 600)]
def test_tower_put_halves(t : T?) {
    let halves <- [uint16(0x3c00), uint16(0xfc00), uint16(0x0001), uint16(0x7e01), uint16(0x8000), uint16(0x4248)]
    var data : array<uint8>
    for (h in halves) {
        gguf_put_le(data, uint64(h), 2)
    }
    let gg <- synth_gguf(GGML_TYPE_F16, 6l, data)
    var m <- parse_gguf_meta(gg)
    var w : array<uint16>
    w |> resize(14)
    for (i in range(14)) {
        w[i] = uint16(0xaaaa)
    }
    tower_put_halves(m, gg, "t", w, 2l, 2l, 3l, 3l, 4l, false)
    let want <- [uint16(0xaaaa), uint16(0xaaaa), uint16(0x3c00), uint16(0xfc00), uint16(0x0001), uint16(0), uint16(0x7e01), uint16(0x8000),
                 uint16(0x4248), uint16(0), uint16(0), uint16(0), uint16(0), uint16(0)]
    var bad = 0
    for (i in range(14)) {
        bad += w[i] == want[i] ? 0 : 1
    }
    t |> equal(bad, 0, "the halfwords as stored on the padded pitch, the pad zero, the head untouched")
    var same = 0
    for (i in range(2, 14)) {
        same += want[i] == uint16(0xaaaa) ? 1 : 0
    }
    t |> equal(same, 0, "the control - no written halfword equals the prefill")
}

[test(description = "On a synthetic 5-block Q8_0 tensor the device split lands each block's 32 quant bytes and its two scale bytes as the file holds them, equals the row-major gather of the transcoded planes byte for byte, a sub-range from an element offset lands the same blocks, and the raw block view hands a sub-range's 34-byte blocks unchanged")]
def test_gguf_q8_0_split(t : T?) {
    let data <- synth_q8_0_bytes()
    let gg <- synth_gguf(GGML_TYPE_Q8_0, 160l, data)
    var m <- parse_gguf_meta(gg)
    var wq, ws : array<uint8>
    wq |> resize(160)
    ws |> resize(10)
    gguf_split_q8_0(m, gg, "t", wq, ws, 0l, 0l, 160l)
    var bad = 0
    for (blk in range(5)) {
        bad += mismatch_exact(ws, data, blk * 2, blk * 34, 2) + mismatch_exact(wq, data, blk * 32, blk * 34 + 2, 32)
    }
    t |> equal(bad, 0, "every block's scale and quant bytes are the file's")
    var q : array<int8>
    var s : array<float>
    q |> resize(160)
    s |> resize(5)
    gguf_transcode_q8_0(m, gg, "t", q, s, 0l, 0l, 160l)
    var gq, gs : array<uint8>
    gq |> resize(160)
    gs |> resize(10)
    unsafe {
        q8_gather_rows(addr<int8 const?>(q[0]), null, addr<float const?>(s[0]), 32l, 5l, 5l, gq, gs)
    }
    t |> equal(mismatch_exact(wq, gq) + mismatch_exact(ws, gs), 0, "the split is the transcoded planes' row-major gather, byte for byte")
    var pq, ps : array<uint8>
    pq |> resize(96)
    ps |> resize(6)
    gguf_split_q8_0(m, gg, "t", pq, ps, 32l, 1l, 64l, 64l)
    t |> equal(mismatch_exact(pq, wq, 32, 64, 64) + mismatch_exact(ps, ws, 2, 4, 4), 0, "blocks 2 and 3 land at the destination's block 1")
    var raw_bad = -1
    gguf_q8_0_blocks(m, gg, "t", 64l, 64l) $(p, nbytes) {
        raw_bad = nbytes == 68ul ? 0 : 1
        unsafe {
            raw_bad += memcmp(p, addr<void?>(data[2 * 34]), 68) != 0 ? 1 : 0
        }
    }
    t |> equal(raw_bad, 0, "the raw view hands blocks 2 and 3 as the file holds them, 34 bytes a block")
    delete m
}

// Deterministic pseudo-weights with a per-sub-block scale ladder (1x..8x across the 8 sub-blocks
// of a superblock), so a packing regression in the 6-bit split-nibble scale strip shows up as ONE
// band blowing up rather than a slightly worse whole-tensor average.
def private k5_src(sb, i : int64) : float {
    let amp = 0.001 * float(i / 32l + 1l)
    return amp * float(int((i * 37l + sb * 11l) % 31l) - 15)
}

def private sub_rel(x, y : array<float>; off : int64) : float {
    var se = 0.0
    var sx = 0.0
    for (l in range64(32l)) {
        let d = y[off + l] - x[off + l]
        se += d * d
        sx += x[off + l] * x[off + l]
    }
    return sx == 0.0 ? 0.0 : sqrt(se / 32.0) / sqrt(sx / 32.0)
}

// one format's encode -> plane dequant round trip over `nsb` scale-laddered superblocks: the worst sub-block's relative rmse
def private kq_roundtrip_worst(fmt : KqFmt; nsb : int64; zero : bool) : float {
    let n = nsb * KQ_SB_ELEMS
    var inscope x, y : array<float>
    x |> resize(n)
    y |> resize(n)
    if (!zero) {
        for (sb in range64(nsb)) {
            for (i in range64(KQ_SB_ELEMS)) {
                x[sb * KQ_SB_ELEMS + i] = k5_src(sb, i)
            }
        }
    }
    let desc = kq_desc(fmt)
    var inscope kq, ks : array<uint8>
    kq |> resize(nsb * desc.qsb)
    ks |> resize(nsb * desc.ssb)
    quantize_kq_plane(fmt, x, n, kq, ks, 0l)
    var worst = 0.0   // a NaN sub-block reads as the worst there is, never as no reading
    for (sb in range64(nsb)) {
        dequant_kq_plane_sb(fmt, kq, ks, sb, false, y, sb * KQ_SB_ELEMS)
        for (j in range64(KQ_SB_ELEMS / KQ_B32_ELEMS)) {
            worst = max(worst, nan_wide_diff(sub_rel(x, y, sb * KQ_SB_ELEMS + j * KQ_B32_ELEMS), 0.0))
        }
    }
    if (zero) {
        for (v in y) {
            worst = max(worst, nan_wide_diff(v, 0.0))
        }
    }
    return worst
}

[test(description = "The Q4_K and Q6_K encoders round-trip a scale-laddered input through the plane dequant with every 32-element sub-block's relative rmse under the format's budget, the 4-bit format reading further off than the 5- and 6-bit ones, and encode an all-zero superblock to exact zeros")]
def test_kq_encoders(t : T?) {
    t |> run("each format's round trip sits inside its bit budget, the 4-bit one the widest") @(t : T?) {
        let k4 = kq_roundtrip_worst(KqFmt.k4, 8l, false)
        let k5 = kq_roundtrip_worst(KqFmt.k5, 8l, false)
        let k6 = kq_roundtrip_worst(KqFmt.k6, 8l, false)
        to_log(LOG_INFO, "kq encode round trip, worst sub-block rel-rmse: k4 {k4}, k5 {k5}, k6 {k6}\n")
        t |> success(k4 < 0.12, "Q4_K worst sub-block rel-rmse {k4} must stay under 0.12")
        t |> success(k5 < 0.15, "Q5_K worst sub-block rel-rmse {k5} must stay under 0.15")
        // a scale-only 6-bit step over a uniform block reads 1 / (32 sqrt 12) of its peak, 0.0156 of its rms
        t |> success(k6 < 0.03, "Q6_K worst sub-block rel-rmse {k6} must stay under 0.03")
        t |> success(k4 > 2.0 * k5 && k4 > 2.0 * k6, "four bits read at least twice as far off: k4 {k4} against k5 {k5} and k6 {k6}")
    }
    t |> run("an all-zero superblock encodes to exact zeros in every format") @(t : T?) {
        for (fmt in [KqFmt.k4, KqFmt.k5, KqFmt.k6]) {
            t |> equal(kq_roundtrip_worst(fmt, 1l, true), 0.0, "{fmt}")
        }
    }
    t |> run("a format the engine does not mint is refused by name, with planes that would take it") @(t : T?) {
        var inscope x : array<float>
        x |> resize(KQ_SB_ELEMS)
        let desc = kq_desc(KqFmt.iq4xs)
        var inscope kq, ks : array<uint8>
        kq |> resize(desc.qsb)
        ks |> resize(desc.ssb)
        let why = panic_text() {
            quantize_kq_plane(KqFmt.iq4xs, x, KQ_SB_ELEMS, kq, ks, 0l)
        }
        t |> success(find(why, "Q4_K, Q5_K and Q6_K are the formats the engine mints") >= 0, "an IQ4_XS encode is refused before a plane is touched, naming the formats that mint: '{why}'")
        let ragged = panic_text() {
            quantize_kq_plane(KqFmt.k4, x, KQ_SB_ELEMS - 1l, kq, ks, 0l)
        }
        t |> success(find(ragged, "is not a multiple of") >= 0, "a count off the superblock is refused by name: '{ragged}'")
    }
    t |> run("a NaN weight reads as the worst round trip there is") @(t : T?) {
        t |> success(nan_wide_diff(sqrt(-1.0), 0.0) > 1.0e30, "the gate's reading of a NaN sub-block is past every bar")
    }
}

[test(description = "The Q5_K encoder round-trips a scale-laddered input with every 32-element sub-block under 0.15 relative rmse and the 4-byte scale tail zeroed, and encodes an all-zero superblock to exact zeros")]
def test_q5k_encoder(t : T?) {
    let nsb = 8l
    let n = nsb * 256l
    // The ceiling is a regression gate, not a spec: measured rel-rmse is ~0.036 on synthetic
    // gaussian and ~0.031 on GLM-4.5-Air's real ffn_down. A mis-packed scale strip lands near 1.0.
    t |> run("q5_k encode round-trip stays within the 5-bit budget") @(t : T?) {
        var x, y : array<float>
        x |> resize(n)
        y |> resize(n)
        for (sb in range64(nsb)) {
            for (i in range64(256l)) {
                x[sb * 256l + i] = k5_src(sb, i)
            }
        }
        var kq, ks : array<uint8>
        kq |> resize(nsb * 160l)
        ks |> resize(nsb * 20l)
        quantize_kq_plane(KqFmt.k5, x, n, kq, ks, 0l)
        for (sb in range64(nsb)) {
            dequant_k5_plane_superblock(kq, sb * 160l, ks, sb * 20l, y, sb * 256l)
        }
        for (sb in range64(nsb)) {
            for (j in range64(8l)) {
                let rel = sub_rel(x, y, sb * 256l + j * 32l)
                t |> success(rel < 0.15, "superblock {sb} sub-block {j} rel-rmse {rel} must stay under 0.15")
            }
            // the repack + GPU upload read the 20B scale block whole; the 4B tail must stay zeroed
            for (b in range64(16l, 20l)) {
                t |> equal(int(ks[sb * 20l + b]), 0)
            }
        }
        delete x
        delete y
        delete kq
        delete ks
    }
    // All-zero input takes the d == 0 early-out; it must still emit a well-formed, zeroed block.
    t |> run("q5_k encode handles an all-zero superblock") @(t : T?) {
        var x, y : array<float>
        x |> resize(256l)
        y |> resize(256l)
        var kq, ks : array<uint8>
        kq |> resize(160l)
        ks |> resize(20l)
        quantize_kq_plane(KqFmt.k5, x, 256l, kq, ks, 0l)
        dequant_k5_plane_superblock(kq, 0l, ks, 0l, y, 0l)
        for (i in range64(256l)) {
            t |> equal(y[i], 0.0)
        }
        delete x
        delete y
        delete kq
        delete ks
    }
}

let private TILE_COLS = 256l   //! a row one Q4_K superblock
let private TILE_NK = 2l       //! k-head groups
let private TILE_NVPK = 2l     //! v-heads a group
let private TILE_HV = 4l       //! rows a v-head: two v-heads fill one eight-row repack group, so a region spans the slices

//! `jobs` filled onto the Q4_K plane of a q8-mode model: the bytes the fill appends, then the scale plane it leaves
def private fill_k4_plane(m : GGUFMeta; gg : array<uint8>; jobs : array<FillJob>; regs : array<StreamReg>; n : int64;
                          var got_q : array<uint8>; var got_s : array<uint8>) {
    var md = Model()
    md.quant = QuantMode.q8
    md.kq[int(KqFmt.k4)].s |> resize(kq_sbytes(KqFmt.k4, n / kq_elems(KqFmt.k4)))
    fill_stream_plane(m, gg, md, stream_field_of(md, KqFmt.k4), jobs, regs) $(p : void?; nb : uint64) {
        let at = long_length(got_q)
        got_q |> resize(at + int64(nb))
        unsafe {
            memcpy(addr<void?>(got_q[at]), p, int64(nb))
        }
    }
    got_s := md.kq[int(KqFmt.k4)].s
    delete md
}

[test(description = "The tile jobs of a tensor whose row slices land permuted fill the plane and scale bytes one whole job over the same rows in landed order fills, a repack region spanning the slices included")]
def test_stream_tile_unit(t : T?) {
    let rows = TILE_NK * TILE_NVPK * TILE_HV
    let n = rows * TILE_COLS
    let chunk = TILE_HV * ggml_type_bytes(GGML_TYPE_Q4_K, TILE_COLS)
    let grouped <- synth_sb_bytes(ggml_type_bytes(GGML_TYPE_Q4_K, n) / 2l, 41)
    var tiled : array<uint8>
    tiled |> resize(long_length(grouped))
    var jobs : array<FillJob>
    jobs |> reserve(TILE_NK * TILE_NVPK)
    for (g in range64(TILE_NK)) {
        for (j in range64(TILE_NVPK)) {
            let vg = g * TILE_NVPK + j
            let vt = j * TILE_NK + g
            for (b in range64(chunk)) {
                tiled[vt * chunk + b] = grouped[vg * chunk + b]
            }
            jobs |> push(FillJob(name = "t", woff = vt * TILE_HV * TILE_COLS, n = TILE_HV * TILE_COLS, src_off = vg * TILE_HV * TILE_COLS,
                fmt = KqFmt.k4, kdim = TILE_COLS, tile = true))
        }
    }
    let gg <- synth_gguf(GGML_TYPE_Q4_K, n, grouped)
    let gt <- synth_gguf(GGML_TYPE_Q4_K, n, tiled)
    var mg <- parse_gguf_meta(gg)
    var mt <- parse_gguf_meta(gt)
    var regs : array<StreamReg>
    if (select_matmul_backend_for_load_() && kernel_backend_has_kq()) {   //! the load's own pick: a backend that repacks a K-quant region
        regs |> push(StreamReg(off = 0l, n = TILE_COLS, d = rows, fmt = kq_stream_code(KqFmt.k4)))
    }
    let whole <- [FillJob(name = "t", woff = 0l, n = n, fmt = KqFmt.k4, kdim = TILE_COLS)]
    var got_q, got_s, want_q, want_s : array<uint8>
    fill_k4_plane(mg, gg, jobs, regs, n, got_q, got_s)
    fill_k4_plane(mt, gt, whole, regs, n, want_q, want_s)
    t |> equal(long_length(want_q), (n / kq_elems(KqFmt.k4)) * kq_qsb(KqFmt.k4), "the whole job fills the plane's bytes")
    t |> equal(mismatch_exact(got_q, want_q), 0, "the tile jobs' quant plane is the whole job's")
    t |> equal(mismatch_exact(got_s, want_s), 0, "... and so is the scale plane")
    delete mg
    delete mt
}

[test(description = "A grouped out plane's job requantizes the tensor with each row's input columns moved from grouped to tiled v-head order: the q8 plane and its block scales equal a hand permute of the f32 rows quantized")]
def test_stream_grouped_out_job(t : T?) {
    let hv = 2l
    let din = TILE_NK * TILE_NVPK * hv
    let dim = 8l
    let n = din * dim
    var raw : array<uint8>
    raw |> resize(n * 4l)
    var perm : array<float>
    perm |> resize(n)
    for (r in range64(dim)) {
        for (g in range64(TILE_NK)) {
            for (j in range64(TILE_NVPK)) {
                for (x in range64(hv)) {
                    let src = r * din + (g * TILE_NVPK + j) * hv + x
                    let v = float(src % 23l) * 0.125 - float(src % 7l)
                    *unsafe(addr<float?>(raw[src * 4l])) = v
                    perm[r * din + (j * TILE_NK + g) * hv + x] = v
                }
            }
        }
    }
    let gg <- synth_gguf(GGML_TYPE_F32, n, raw)
    var m <- parse_gguf_meta(gg)
    var want_q : array<int8>
    var want_s : array<float>
    want_q |> resize(n)
    want_s |> resize(n / 32l)
    quantize_q8_0_into(perm, n, want_q, want_s, 0l, 0l)
    var md = Model()
    md.quant = QuantMode.q8
    md.qscales |> resize(n / 32l)
    let jobs <- [FillJob(name = "t", woff = 0l, n = n, fmt = KqFmt.q8, kdim = din, perm_nk = TILE_NK, perm_hv = hv)]
    let none : array<StreamReg>
    var got_q : array<int8>
    fill_stream_plane(m, gg, md, "qblob", jobs, none) $(p : void?; nb : uint64) {
        let at = long_length(got_q)
        got_q |> resize(at + int64(nb))
        unsafe {
            memcpy(addr<void?>(got_q[at]), p, int64(nb))
        }
    }
    t |> equal(mismatch_exact(got_q, want_q), 0, "the job's q8 plane is the permuted rows quantized")
    var bad = 0
    for (i in range64(n / 32l)) {
        if (empty(md.qscales16)) {
            bad += md.qscales[i] == want_s[i] ? 0 : 1
        } else {
            bad += uint(md.qscales16[i]) == f32_to_f16(want_s[i]) ? 0 : 1
        }
    }
    t |> equal(bad, 0, "... and its block scales are theirs")
    t |> success(!stream_run_q8_on_disk(m, jobs, [0]), "the permuted plane never takes a file-order split")
    delete m
    delete md
}

//! two Q8_0 blocks whose scales are a plain halfword and a NaN carrying a payload bit an f32 round trip quiets
let private HALF_SCALE_BITS <- fixed_array(0x3C00, 0x7D01)

//! `jobs` filled onto the q8 plane of a model that serves halfword scales: the quant bytes appended, the model kept for its planes
def private fill_q8_halves(m : GGUFMeta; gg : array<uint8>; jobs : array<FillJob>; n : int64; var md : Model) : array<int8> {
    md.quant = QuantMode.q8
    md.wscale_f16 = true
    md.qscales16 |> resize(n / 32l)
    let none : array<StreamReg>
    var got_q : array<int8>
    fill_stream_plane(m, gg, md, "qblob", jobs, none) $(p : void?; nb : uint64) {
        let at = long_length(got_q)
        got_q |> resize(at + int64(nb))
        unsafe {
            memcpy(addr<void?>(got_q[at]), p, int64(nb))
        }
    }
    return <- got_q
}

[test(description = "A streamed q8 job on a model serving halfword scales lands a Q8_0 block's scale as the file's halfword, a NaN payload included, and a requantized block's as its f32 scale rounded once to f16, with no f32 scale plane allocated")]
def test_stream_q8_halfword_scales(t : T?) {
    var data : array<uint8>
    data |> reserve(2 * 34)
    for (blk in range(2)) {
        gguf_put_le(data, uint64(HALF_SCALE_BITS[blk]), 2)
        for (j in range(32)) {
            data |> push(uint8((j * 7 + blk * 29 + 3) & 255))
        }
    }
    let gg <- synth_gguf(GGML_TYPE_Q8_0, 64l, data)
    var m <- parse_gguf_meta(gg)
    var md = Model()
    let got_q <- fill_q8_halves(m, gg, [FillJob(name = "t", woff = 0l, n = 64l, fmt = KqFmt.q8, kdim = 32l)], 64l, md)
    var bad = 0
    for (blk in range(2)) {
        bad += uint(md.qscales16[blk]) == HALF_SCALE_BITS[blk] ? 0 : 1
        for (j in range(32)) {
            bad += uint8(got_q[blk * 32 + j]) == data[blk * 34 + 2 + j] ? 0 : 1
        }
    }
    t |> equal(bad, 0, "each block's quants and halfword are the file's")
    t |> success(empty(md.qscales), "no f32 scale plane exists")
    delete m
    delete md
    let n = 96l
    var raw : array<uint8>
    raw |> resize(n * 4l)
    var vals : array<float>
    vals |> reserve(n)
    for (i in range64(n)) {
        let v = float(i % 19l) * 0.3125 - float(i % 5l) * 1.7
        vals |> push(v)
        *unsafe(addr<float?>(raw[i * 4l])) = v
    }
    let gf <- synth_gguf(GGML_TYPE_F32, n, raw)
    var mf <- parse_gguf_meta(gf)
    var want_q : array<int8>
    var want_s : array<float>
    want_q |> resize(n)
    want_s |> resize(n / 32l)
    quantize_q8_0_into(vals, n, want_q, want_s, 0l, 0l)
    var mr = Model()
    let rq <- fill_q8_halves(mf, gf, [FillJob(name = "t", woff = 0l, n = n, fmt = KqFmt.q8, kdim = 32l)], n, mr)
    t |> equal(mismatch_exact(rq, want_q), 0, "the requantized job's quants are the f32 rows quantized")
    var sbad = 0
    for (i in range64(n / 32l)) {
        sbad += uint(mr.qscales16[i]) == f32_to_f16(want_s[i]) ? 0 : 1
    }
    t |> equal(sbad, 0, "... and each block's halfword is its f32 scale rounded once")
    t |> success(empty(mr.qscales), "... with no f32 scale plane")
    delete mf
    delete mr
}

// the superblock disk types the native tier reads: the f32 fallback decodes every one of them,
// value for value the way the native load does (transcode, then plane dequant). Random bytes
// are valid input for all nine (grid indices, sign bits and scale nibbles have no invalid values).
def private synth_sb_bytes(sbb : int64; seed : int) : array<uint8> {
    var b : array<uint8>
    b |> reserve(sbb * 2l)
    var x = uint(seed) * 2654435761u + 12345u
    for (_i in range64(sbb * 2l)) {
        x = x * 1664525u + 1013904223u
        b |> push(uint8((x >> 24u) & 0xFFu))
    }
    return <- b
}

[test(description = "For each of nine superblock K-quant and i-quant types over random bytes, `gguf_read_tensor_f32` equals the native transcode-then-dequant value for value, a NaN pair counting as agreement")]
def test_gguf_f32_reader_superblock_types(t : T?) {
    t |> run("gguf_read_tensor_f32 decodes every superblock i-quant / K-quant the native tier reads") <| @(t : T?) {
        let types <- [GGML_TYPE_IQ4_XS, GGML_TYPE_Q3_K, GGML_TYPE_IQ3_S, GGML_TYPE_IQ3_XXS, GGML_TYPE_IQ4_NL,
                      GGML_TYPE_Q2_K, GGML_TYPE_IQ2_S, GGML_TYPE_IQ2_XS, GGML_TYPE_IQ2_XXS]
        var ti = 0
        for (gtype in types) {
            let sbb = ggml_type_bytes(gtype, 256l)
            t |> success(sbb > 0l, "type {gtype} has a disk stride")
            let fmt = gguf_kq_fmt_of_type(gtype)
            var inscope data <- synth_sb_bytes(sbb, 7 + ti)
            var inscope gg <- synth_gguf(gtype, 512l, data)
            var m <- parse_gguf_meta(gg)
            var inscope deq : array<float>
            deq |> resize(512)
            gguf_read_tensor_f32(m, gg, "t", deq, 0l, 512l)
            // the oracle: the native two-step over the same bytes
            var inscope kq, ks : array<uint8>
            kq |> resize(int(kq_qsb(fmt)))
            ks |> resize(int(kq_ssb(fmt)))
            var inscope want : array<float>
            want |> resize(512)
            let base = long_length(gg) - sbb * 2l
            for (blk in range64(2l)) {
                kq_transcode_superblock(fmt, gg, base + blk * sbb, kq, 0l, ks, 0l)
                dequant_kq_plane_sb(fmt, kq, ks, 0l, false, want, blk * 256l)
            }
            var bad = 0
            for (i in range(512)) {
                // random f16 scale bits can be NaN on both sides - a NaN pair is agreement
                if (deq[i] != want[i] && !(deq[i] != deq[i] && want[i] != want[i])) {
                    bad++
                }
            }
            t |> equal(bad, 0, "type {gtype}: reader == transcode+dequant ({bad} of 512 differ)")
            delete m
            delete deq
            delete want
            delete kq
            delete ks
            ti++
        }
    }
}

[test(description = "For Q4_K, Q5_K and Q6_K over random disk superblocks, `kq_planes_to_disk` over the transcoded planes gives the disk bytes back exactly, a changed plane byte changing them; planes short of whole superblocks and a format the engine does not encode are refused by name")]
def test_kq_planes_back_to_disk(t : T?) {
    t |> run("planes back to disk is the transcode's inverse") @(t : T?) {
        for (fmt in [KqFmt.k4, KqFmt.k5, KqFmt.k6]) {
            let sbb = kq_desc(fmt).disk_bytes
            let qsb = kq_qsb(fmt)
            let ssb = kq_ssb(fmt)
            var inscope disk <- synth_sb_bytes(sbb, 31 + int(fmt))
            var inscope kq, ks : array<uint8>
            kq |> resize(2l * qsb)
            ks |> resize(2l * ssb)
            for (blk in range64(2l)) {
                kq_transcode_superblock(fmt, disk, blk * sbb, kq, blk * qsb, ks, blk * ssb)
            }
            var inscope back : array<uint8>
            kq_planes_to_disk(fmt, kq, ks, 512l, back)
            t |> equal(long_length(back), 2l * sbb, "{fmt}: two superblocks of disk bytes")
            t |> equal(mismatch_exact(back, disk), 0, "{fmt}: the planes written back are the disk bytes they came from")
            kq[qsb + 1l] = uint8(int(kq[qsb + 1l]) ^ 0x40)
            var inscope moved : array<uint8>
            kq_planes_to_disk(fmt, kq, ks, 512l, moved)
            t |> success(mismatch_exact(moved, disk) > 0, "{fmt} control: a changed plane byte changes the disk bytes")
        }
    }
    t |> run("planes that are not whole superblocks, and a format with no encoder, are refused") @(t : T?) {
        var inscope kq, ks, out : array<uint8>
        kq |> resize(kq_qsb(KqFmt.q40) + kq_qsb(KqFmt.k4))
        ks |> resize(kq_ssb(KqFmt.q40) + kq_ssb(KqFmt.k4))
        var why = panic_text() {
            kq_planes_to_disk(KqFmt.k4, kq, ks, 300l, out)
        }
        t |> success(why |> find("300 weights of k4 are not whole superblocks") >= 0, "300 weights are refused: {why}")
        why = panic_text() {
            kq_planes_to_disk(KqFmt.q40, kq, ks, 256l, out)
        }
        t |> success(why |> find("the engine writes the formats it encodes") >= 0, "a format with no encoder is refused: {why}")
    }
}

//! byte `i` of the release cell's tensors: a pattern, so a tensor read back from the file is told from zeros
def private pattern_byte(i : int64) : uint8 => uint8((i * 7l + 3l) & 255l)

//! a gguf of `names`' tensors in order - each a `gtypes` tensor of `cols` x `rows` elements - every tensor's data the bytes
//! `pattern_byte` gives from 0
def private synth_gguf_patterned(names : array<string>; gtypes : array<int>; cols, rows : array<int64>) : array<uint8> {
    var b : array<uint8>
    gguf_header(b, uint64(long_length(names)), 0ul)
    var off = 0l
    for (name, gtype, c, r in names, gtypes, cols, rows) {
        gguf_tensor_info(b, name, [uint64(c), uint64(r)], gtype, uint64(off))
        off += ggml_type_bytes(gtype, c * r)
    }
    gguf_pad_data(b)
    for (gtype, c, r in gtypes, cols, rows) {
        let n = ggml_type_bytes(gtype, c * r)
        let at = long_length(b)
        b |> resize(at + n)
        for (i in range64(n)) {
            b[at + i] = pattern_byte(i)
        }
    }
    return <- b
}

let private RELEASE_ROWS = 65536l   //! rows of the cell's tensors: every tensor whole pages at a 64 KiB page and a whole 32-byte tensor alignment
let private RELEASE_COLS = MLX_GROUP   //! a row an affine group: the triplet's scale and bias tensors hold one pair a row

[test(description = "On an armed gguf file mapping a tensor's pages go when a read of a tensor outside the last read's begins and read back the same bytes; a second read of one tensor, the three nested views of an affine triplet, an unarmed mapping, the source-release lever off and a disarmed mapping release nothing")]
def test_gguf_source_release(t : T?) {
    t |> run("a tensor's pages leave an armed file mapping as the next tensor's read begins, and read back from the file") @(t : T?) {
        let n = RELEASE_COLS * RELEASE_ROWS
        let gg <- synth_gguf_patterned(["t", "u", "w.weight", "w.scales", "w.biases"],
            [GGML_TYPE_Q8_0, GGML_TYPE_Q8_0, GGML_TYPE_MLX8, GGML_TYPE_F16, GGML_TYPE_F16],
            [RELEASE_COLS, RELEASE_COLS, RELEASE_COLS, 1l, 1l], [RELEASE_ROWS, RELEASE_ROWS, RELEASE_ROWS, RELEASE_ROWS, RELEASE_ROWS])
        var data <- [for (i in range64(ggml_type_bytes(GGML_TYPE_Q8_0, n))); pattern_byte(i)]
        for (bytes in [long_length(data), ggml_type_bytes(GGML_TYPE_MLX8, n), ggml_type_bytes(GGML_TYPE_F16, RELEASE_ROWS)]) {
            t |> equal(bytes % 65536l, 0l, "a tensor of {bytes} bytes is whole pages at any page size in use")
        }
        let path = path_join(test_temp_dir(), "source_release.gguf")
        fopen(path, "wb") $(f) {
            fwrite(f, gg)
        }
        let lever = source_release_pin()
        set_source_release(true)
        let f = fopen(path, "rb")
        t |> success(f != null, "the synthetic gguf opens")
        fmap(f) $(var bytes : array<uint8>#) {
            var inscope m <- parse_gguf_meta(bytes)
            var got : array<uint8>
            let r0 = gguf_tensors_released()
            gguf_read_tensor_raw(m, bytes, "t", got)
            gguf_read_tensor_raw(m, bytes, "u", got)
            t |> equal(gguf_tensors_released(), r0, "a mapping nobody armed releases nothing")
            t |> equal(mismatch_exact(got, data), 0, "... and reads the tensor's bytes")
            let base = unsafe(addr<void?>(bytes[0]))
            gguf_release_arm(base)
            gguf_read_tensor_raw(m, bytes, "t", got)
            gguf_read_tensor_raw(m, bytes, "t", got)
            t |> equal(gguf_tensors_released(), r0, "two reads of one tensor release nothing: its pages stay while the load reads it")
            gguf_read_tensor_raw(m, bytes, "u", got)
            t |> equal(gguf_tensors_released(), r0 + 1l, "the next tensor's read lets the last tensor's pages go")
            gguf_read_tensor_raw(m, bytes, "t", got)
            t |> equal(mismatch_exact(got, data), 0, "the released pages read back from the file, byte for byte")
            t |> equal(gguf_tensors_released(), r0 + 2l, "... and that read lets the other tensor's go")
            var q, s : array<uint8>
            let slice_rows = 64l   //! the rows the cell transcodes: the views hold their whole tensors whatever the slice
            q |> resize(slice_rows * RELEASE_COLS)
            s |> resize(slice_rows * MLX_PAIR_BYTES)
            gguf_transcode_mlx(m, bytes, "w.weight", KqFmt.mlx8, q, s, 0l, slice_rows * RELEASE_COLS, 0l)
            t |> equal(gguf_tensors_released(), r0 + 3l, "the triplet's read lets the tensor before it go, and its nested scale and bias views release none of the three")
            t |> equal(int(q[5]), int(pattern_byte(5l)), "the codes read are the file's: the view nested inside did not release them unread")
            gguf_transcode_mlx(m, bytes, "w.weight", KqFmt.mlx8, q, s, 0l, slice_rows * RELEASE_COLS, slice_rows * RELEASE_COLS)
            t |> equal(gguf_tensors_released(), r0 + 3l, "a second slice of the triplet releases nothing")
            gguf_read_tensor_raw(m, bytes, "u", got)
            t |> equal(gguf_tensors_released(), r0 + 6l, "the next tensor's read lets the triplet's three tensors go together")
            delete q
            delete s
            set_source_release(false)
            gguf_read_tensor_raw(m, bytes, "t", got)
            t |> equal(gguf_tensors_released(), r0 + 6l, "with the lever off an armed mapping releases nothing")
            set_source_release(true)
            gguf_release_disarm(base)
            gguf_read_tensor_raw(m, bytes, "u", got)
            gguf_read_tensor_raw(m, bytes, "t", got)
            t |> equal(gguf_tensors_released(), r0 + 6l, "a disarmed mapping releases nothing")
            t |> equal(mismatch_exact(got, data), 0, "... and still reads the tensor's bytes")
            delete got
        }
        fclose(f)
        restore_source_release(lever)
        delete data
    }
}

//! a walk of `order` over a job queue, then a read outside it and a walk of no order; `x` is held as it starts
def private read_ahead_walk_counts(t : T?; m : GGUFMeta; bytes : array<uint8>#; order : array<int>; data : array<uint8>) {
    var got : array<uint8>
    var none : array<int>
    let j0 = gguf_read_ahead_jobs()
    let single = get_single_thread_()
    set_single_thread_(true)
    gguf_with_read_ahead(order) $ {
        gguf_read_tensor_raw(m, bytes, "t", got)
    }
    set_single_thread_(single)
    t |> equal(gguf_read_ahead_jobs(), j0, "in single-thread mode a walk asks no job")
    gguf_read_tensor_raw(m, bytes, "x", got)   // the walk below enters `t` afresh: `x` is held
    let r0 = gguf_tensors_released()
    let rj0 = gguf_release_jobs()
    gguf_with_read_ahead(order) $ {
        gguf_read_tensor_raw(m, bytes, "t", got)
        t |> equal(gguf_read_ahead_jobs(), j0 + 1l, "entering the order's first tensor asks a job to read the second")
        t |> equal(gguf_tensors_released(), r0 + 1l, "... and the tensor held before it is let go, counted as it is asked")
        t |> equal(gguf_release_jobs(), rj0 + 1l, "... by a job")
        t |> equal(mismatch_exact(got, data), 0, "... and the tensor reads its bytes")
        gguf_read_tensor_raw(m, bytes, "t", got)
        t |> equal(gguf_read_ahead_jobs(), j0 + 1l, "a second read of the tensor in flight asks nothing")
        gguf_read_tensor_raw(m, bytes, "u", got)
        t |> equal(gguf_read_ahead_jobs(), j0 + 2l, "the second tensor asks a job to read the third")
        t |> equal(mismatch_exact(got, data), 0, "a tensor a job read ahead reads its bytes")
        gguf_read_tensor_raw(m, bytes, "x", got)
        t |> equal(gguf_read_ahead_jobs(), j0 + 2l, "a tensor outside the order asks no job")
        gguf_read_tensor_raw(m, bytes, "v", got)
        t |> equal(gguf_read_ahead_jobs(), j0 + 2l, "the order's last tensor has none after it to read")
        gguf_read_tensor_raw(m, bytes, "t", got)
        t |> equal(gguf_read_ahead_jobs(), j0 + 2l, "a tensor the walk is past asks no job")
        t |> equal(mismatch_exact(got, data), 0, "a tensor whose pages a job let go reads back from the file, byte for byte")
        t |> equal(gguf_tensors_released(), r0 + 5l, "every entry of a new tensor let the held one go")
        t |> equal(gguf_release_jobs(), rj0 + 5l, "... each by a job")
    }
    gguf_read_tensor_raw(m, bytes, "u", got)
    t |> equal(gguf_read_ahead_jobs(), j0 + 2l, "a read outside a walk asks no job")
    t |> equal(gguf_tensors_released(), r0 + 6l, "... and lets the held tensor go")
    t |> equal(gguf_release_jobs(), rj0 + 5l, "... on its own thread: no job")
    gguf_with_read_ahead(none) $ {
        gguf_read_tensor_raw(m, bytes, "t", got)
    }
    t |> equal(gguf_read_ahead_jobs(), j0 + 2l, "a walk with an empty order asks no job")
    delete got
    delete none
}

//! the two raw streams against the source clock, each over a tensor of `nbytes` no read holds
def private read_ahead_streams(t : T?; m : GGUFMeta; bytes : array<uint8>#; quiet, ahead : int; nbytes : int64) {
    let read0 = gguf_source_clock().read_bytes
    gguf_stream_tensor_raw_no_read_ahead(m, bytes, quiet) $(p : void?; nb : uint64) {
        t |> success(p != null && int64(nb) == nbytes, "the stream with no read-ahead hands its sink the tensor")
    }
    t |> equal(gguf_source_clock().read_bytes, read0, "... and reads none of it ahead")
    gguf_stream_tensor_raw(m, bytes, ahead) $(p : void?; nb : uint64) {
        t |> success(p != null && int64(nb) == nbytes, "the raw stream hands its sink the tensor")
    }
    t |> equal(gguf_source_clock().read_bytes, read0 + nbytes, "... read ahead whole (the control)")
}

//! a walk of `order` that panics, then a read outside any walk
def private read_ahead_dead_walk(t : T?; m : GGUFMeta; bytes : array<uint8>#; order : array<int>) {
    var got : array<uint8>
    var panicked = false
    try {
        gguf_with_read_ahead(order) $ {
            panic("a walk that fails")
        }
    } recover {
        panicked = true
    }
    t |> success(panicked, "a walk's panic reaches its caller")
    let j0 = gguf_read_ahead_jobs()
    gguf_read_tensor_raw(m, bytes, "t", got)
    t |> equal(gguf_read_ahead_jobs(), j0, "the dead walk's wait group and order are gone: the next read asks no job")
    delete got
}

[test(description = "Under `gguf_with_read_ahead` on an armed file mapping, entering a tensor of the walk's order asks a job to read the next one and a job to let the held tensor's pages go, counted as asked; a stream with no read-ahead reads none of its tensor ahead; a walk that panics leaves the next read no job; a second read of the tensor in flight, the order's last tensor, a tensor outside the order, one the walk is past, an empty order, a read outside any walk, a walk with no job queue and one in single-thread mode ask no job, and every tensor reads back its bytes")]
def test_gguf_read_ahead_walk(t : T?) {
    if (!g_env_engine.prefetch) {
        t |> skip("DASLLAMA_PREFETCH=0: a walk asks no read-ahead job")
        return
    }
    let n = RELEASE_COLS * RELEASE_ROWS
    let gg <- synth_gguf_patterned(["t", "u", "v", "x"],
        [GGML_TYPE_Q8_0, GGML_TYPE_Q8_0, GGML_TYPE_Q8_0, GGML_TYPE_Q8_0],
        [RELEASE_COLS, RELEASE_COLS, RELEASE_COLS, RELEASE_COLS], [RELEASE_ROWS, RELEASE_ROWS, RELEASE_ROWS, RELEASE_ROWS])
    var data <- [for (i in range64(ggml_type_bytes(GGML_TYPE_Q8_0, n))); pattern_byte(i)]
    let path = path_join(test_temp_dir(), "read_ahead_walk.gguf")
    fopen(path, "wb") $(f) {
        fwrite(f, gg)
    }
    let lever = source_release_pin()
    set_source_release(true)
    let f = fopen(path, "rb")
    t |> success(f != null, "the synthetic gguf opens")
    fmap(f) $(var bytes : array<uint8>#) {
        var inscope m <- parse_gguf_meta(bytes)
        let base = unsafe(addr<void?>(bytes[0]))
        gguf_release_arm(base)
        var order <- [gguf_find_tensor(m, "t"), gguf_find_tensor(m, "u"), gguf_find_tensor(m, "v")]
        var got : array<uint8>
        let j0 = gguf_read_ahead_jobs()
        t |> success(!is_job_que_available(), "the inline leg needs a que-less process")
        gguf_with_read_ahead(order) $ {
            gguf_read_tensor_raw(m, bytes, "t", got)
        }
        t |> equal(gguf_read_ahead_jobs(), j0, "with no job queue a walk asks no job")
        gguf_read_tensor_raw(m, bytes, "x", got)   // the walk below enters `t` afresh: `x` is held
        with_dasllama_jobque_() {
            read_ahead_walk_counts(t, m, bytes, order, data)
            read_ahead_streams(t, m, bytes, order[1], order[2], long_length(data))
            read_ahead_dead_walk(t, m, bytes, order)
        }
        gguf_release_disarm(base)
        delete got
        delete order
    }
    fclose(f)
    restore_source_release(lever)
    delete data
}

[test(description = "A streamed token table whose f16 form is past TABLE_WHOLE_JOB_BYTES is cut into jobs of TABLE_PIECE_ROWS rows and one under it, one of a piece's rows or fewer, or one with no row width stays whole; a repack region reads inside its job, outside it, or crossing an edge on either side")]
def test_stream_job_shapes(t : T?) {
    let panel = int64(TABLE_WHOLE_JOB_BYTES) / 2l
    t |> equal(table_job_elems(262144l * 2560l, 2560l), TABLE_PIECE_ROWS * 2560l, "a 262144-row table of 2560-wide rows: a job is a piece of rows")
    t |> equal(table_job_elems(262144l * 64l, 64l), 262144l * 64l, "a table under the whole-job size stays one job, past a piece's rows or not")
    t |> success(262144l * 64l <= panel && 262144l * 2560l > panel, "control: the two tables sit either side of the whole-job size ({panel} elements)")
    t |> equal(table_job_elems(TABLE_PIECE_ROWS * 4096l, 4096l), TABLE_PIECE_ROWS * 4096l, "a table of exactly a piece's rows is one job")
    t |> equal(table_job_elems(262144l * 2560l, 0l), 262144l * 2560l, "no row width resolved: the table whole")
    t |> equal(stream_region_in_job(100l, 50l, 100l, 200l), StreamRegionFit.inside, "a region from the job's first element")
    t |> equal(stream_region_in_job(250l, 50l, 100l, 200l), StreamRegionFit.inside, "... and one ending on its last")
    t |> equal(stream_region_in_job(50l, 50l, 100l, 200l), StreamRegionFit.outside, "a region ending where the job starts is another job's")
    t |> equal(stream_region_in_job(300l, 50l, 100l, 200l), StreamRegionFit.outside, "... as is one starting where it ends")
    t |> equal(stream_region_in_job(280l, 50l, 100l, 200l), StreamRegionFit.crosses, "a region running past the job's end crosses it")
    t |> equal(stream_region_in_job(80l, 50l, 100l, 200l), StreamRegionFit.crosses, "... and so does one starting before the job")
    t |> equal(stream_region_in_job(50l, 400l, 100l, 200l), StreamRegionFit.crosses, "... and one holding the whole job")
}

// Q8_0 round-trip properties. fp scaling isn't bit-exact, so we assert bounds, not values.

[test(description = "Q8_0 round trip: a constant block recovers, a zero block stays zero with scale 0, error stays within half a step at scale 1, and a ramp and a ragged 40-element tail clear 30 dB SNR")]
def test_quant(t : T?) {
    // A constant block recovers (near-)exactly: amax=|c|, every q hits +-127, dq == c.
    t |> run("constant block round-trips") @(t : T?) {
        var src : array<float>
        src |> resize(32)
        for (i in range(32)) {
            src[i] = 3.0
        }
        let qt <- quantize_q8_0(src, 32l)
        var deq : array<float>
        deq |> resize(32)
        dequantize_q8_0(qt, deq)
        for (i in range(32)) {
            t |> success(abs(deq[i] - 3.0) < 1.0e-4, "constant must round-trip")
        }
    }
    // An all-zero block stays zero (the d==0 guard must not divide by zero).
    t |> run("zero block stays zero") @(t : T?) {
        var src : array<float>
        src |> resize(32)
        let qt <- quantize_q8_0(src, 32l)
        t |> equal(qt.scales[0], 0.0)
        var deq : array<float>
        deq |> resize(32)
        dequantize_q8_0(qt, deq)
        for (i in range(32)) {
            t |> equal(deq[i], 0.0)
        }
    }
    // With amax=127 the scale is exactly 1, so per-element error is |round(w)-w| <= 0.5,
    // and the max-magnitude element comes back exactly (it sets the scale).
    t |> run("error bounded by half a step") @(t : T?) {
        let src <- [127.0, 0.4, -0.4, 1.6, -1.6, 2.5, -2.5, 10.3,
                    -10.3, 50.7, -50.7, 3.0, -3.0, 99.9, -99.9, 0.1,
                    -0.1, 7.7, -7.7, 64.0, -64.0, 0.49, -0.49, 31.5,
                    -31.5, 12.0, -12.0, 88.0, -88.0, 5.5, -5.5, 2.0]
        let qt <- quantize_q8_0(src, 32l)
        var deq : array<float>
        deq |> resize(32)
        dequantize_q8_0(qt, deq)
        let d = qt.scales[0]
        t |> success(abs(d - 1.0) < 1.0e-4, "amax=127 => scale 1")
        t |> success(abs(deq[0] - 127.0) < 1.0e-3, "max element recovers exactly")
        for (i in range(32)) {
            t |> success(abs(deq[i] - src[i]) <= 0.5 + 1.0e-4, "error within half a step")
        }
    }
    // quant_error_stats over a multi-block ramp: bounded max error, healthy SNR.
    t |> run("error stats on a ramp") @(t : T?) {
        let n = 96l
        var src : array<float>
        src |> resize(n)
        for (i in range64(n)) {
            src[i] = float(i) * 0.25 - 12.0  // -12 .. +11.75 across 3 blocks
        }
        let qt <- quantize_q8_0(src, n)
        var deq : array<float>
        deq |> resize(n)
        dequantize_q8_0(qt, deq)
        let st = quant_error_stats(src, deq, n)
        t |> success(st.max_abs_err < 0.2lf, "ramp max error stays small")
        t |> success(st.snr_db > 30.0lf, "Q8 SNR should clear 30 dB")
    }
    // A short final block (n not a multiple of 32) is quantized too.
    t |> run("partial final block") @(t : T?) {
        let n = 40l  // one full block + a 8-wide tail
        var src : array<float>
        src |> resize(n)
        for (i in range64(n)) {
            src[i] = float(i) + 1.0
        }
        let qt <- quantize_q8_0(src, n)
        t |> equal(long_length(qt.scales), 2l)
        var deq : array<float>
        deq |> resize(n)
        dequantize_q8_0(qt, deq)
        let st = quant_error_stats(src, deq, n)
        t |> success(st.snr_db > 30.0lf, "tail block still quantizes well")
    }
}

// The *_into variants quantize directly into a pre-allocated, offset slice — the path the
// memory-honest loader uses. They must produce byte-identical quants/scales to the alloc versions
// (writing at the given offsets), so a loaded model is the same whether built tensor-at-a-time or not.

[test(description = "`quantize_q8_0_into` writing at a non-zero offset produces quants and scales identical to the allocating `quantize_q8_0`")]
def test_quant_into(t : T?) {
    // Q8: quantize_q8_0_into at a non-zero offset must match quantize_q8_0 element-for-element.
    t |> run("quantize_q8_0_into matches alloc version at offset") @(t : T?) {
        let n = 96l  // 3 blocks
        var src : array<float>
        src |> resize(n)
        for (i in range64(n)) {
            src[i] = float(i) * 0.37 - 15.0  // arbitrary multi-block signal
        }
        let qoff = 64l  // 2-block lead-in, exercises the offset arithmetic
        let soff = qoff / 32l
        let ref <- quantize_q8_0(src, n)
        var q : array<int8>
        q |> resize(qoff + n)
        var s : array<float>
        s |> resize(soff + n / 32l)
        quantize_q8_0_into(src, n, q, s, qoff, soff)
        for (i in range64(n)) {
            t |> equal(int(q[qoff + i]), int(ref.q[i]))
        }
        for (b in range64(n / 32l)) {
            t |> equal(s[soff + b], ref.scales[b])
        }
    }
}

[test(description = "A tensor parses to the axes its file names, a trailing unit axis among them, and `gguf_is_matrix` takes a matrix written with four axes and refuses a wrong width, a vector and a real third axis")]
def test_gguf_unit_axes(t : T?) {
    var bytes : array<uint8>
    gguf_header(bytes, 3ul, 0ul)
    gguf_tensor_info(bytes, "table", [4ul, 3ul, 1ul, 1ul], GGML_TYPE_F32, 0ul)
    gguf_tensor_info(bytes, "conv", [3ul, 5ul, 1ul], GGML_TYPE_F32, 64ul)
    gguf_tensor_info(bytes, "norm", [4ul], GGML_TYPE_F32, 128ul)
    gguf_pad_data(bytes)
    var inscope m <- parse_gguf_meta(bytes)
    t |> equal(length(m.tensors), 3)
    return if (length(m.tensors) != 3)
    t |> success(gguf_is_matrix(m.tensors[0].dims, 4l), "a matrix padded to four axes is a matrix")
    t |> success(!gguf_is_matrix(m.tensors[0].dims, 3l), "a width off the first axis is refused")
    t |> equal(length(m.tensors[1].dims), 3, "a conv of one output channel keeps its channel axis")
    t |> equal(m.tensors[1].dims[2], 1l)
    t |> success(!gguf_is_matrix(m.tensors[2].dims, 4l), "a vector is no matrix")
    t |> success(!gguf_is_matrix([4l, 3l, 2l], 4l), "a third axis past one is refused")
}
