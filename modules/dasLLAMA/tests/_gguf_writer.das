// The synthetic file writers the fixtures share, over the loader's own GGUF record writers: a retyped copy of a
// carrier, a safetensors file, and the half-precision words a synthetic scale plane or safetensors tensor holds.
// Root-free: a model-free file may require it.

options gen2
options _dasllama_internal = true

module _gguf_writer shared public

require strings   // peek_data: a string's bytes
require math   // min / max: the retyped copy's offsets
require dastest/testing_boost   // panic_text, test_temp_dir: the retyped copy's refusal
require daslib/fio   // fopen / fwrite: the synthetic file
require daslib/strings_boost   // repeat: the safetensors header pad
require daslib/f16_cvt   // f32_to_f16: the F16 half
require dasllama/dasllama_gguf public   // the loader's own writers: gguf_put_le / gguf_put_str, the header, key and tensor-info records
require dasllama/dasllama_math_gen   // bf16_bits: the BF16 half, round-to-nearest-even

//! a safetensors file of `tensors` (name, dtype, shape, bytes) at `path`; `data_mod4` >= 0 pads the header so the
//! data starts at that residue modulo 4, -1 writes the header unpadded
def write_safetensors(path : string; tensors : array<tuple<name : string; dtype : string; shape : string; data : array<uint8>>>; data_mod4 : int = -1) : bool {
    var data : array<uint8>
    let body = build_string() $(var wr) {
        write(wr, "\{")
        for (t, i in tensors, count()) {
            let b = length(data)
            data |> push_from(t.data)
            write(wr, "{i > 0 ? "," : ""}\"{t.name}\":\{\"dtype\":\"{t.dtype}\",\"shape\":{t.shape},\"data_offsets\":[{b},{length(data)}]\}")
        }
        write(wr, "\}")
    }
    let hdr = data_mod4 < 0 ? body : body + repeat(" ", (data_mod4 - (8 + length(body)) % 4 + 4) % 4)
    var bytes : array<uint8>
    gguf_put_le(bytes, uint64(long_length(hdr)), 8)
    peek_data(hdr) $(d) {
        for (c in d) {
            bytes |> push(c)
        }
    }
    bytes |> push_from(data)
    var ok = false
    fopen(path, "wb") $(f) {
        if (f != null) {
            fwrite(f, bytes)
            ok = true
        }
    }
    return ok
}

//! `v`'s values as the bytes a little-endian file holds: an integer array's values, a float array's bit patterns
def le_bytes(v : array<auto(TT)>) : array<uint8> {
    var b : array<uint8>
    let n = length(v) * typeinfo sizeof(type<TT>)
    b |> resize(n)
    if (n > 0) {
        unsafe {
            memcpy(addr(b[0]), addr(v[0]), n)
        }
    }
    return <- b
}

//! `v` as a half word: BF16 (`bf16`) or F16, each rounded to nearest even
def half_bits(v : float; bf16 : bool) : uint => bf16 ? uint(bf16_bits(v)) : f32_to_f16(v)

//! a copy of the GGUF at `src` written to `dst` with the tensors `retype` names retyped, every weight byte zero and every
//! offset recomputed - a loader's refusals read the tensors' types alone, so a carrier no quantize tool mints stands in for one
[cold_path]
def gguf_retyped_copy(src, dst : string; retype : table<string; int>) {
    var inscope no_bytes : array<tuple<key : string; at : int; v : int>>
    gguf_retyped_copy(src, dst, retype, no_bytes)
}

//! ... with `kv_bytes` written over the header: byte `v` at offset `at` of key `key`'s value
[cold_path]
def gguf_retyped_copy(src, dst : string; retype : table<string; int>; kv_bytes : array<tuple<key : string; at : int; v : int>>) {
    var inscope no_names : table<string; string>
    gguf_edited_copy(src, dst, kv_bytes, no_names) $ [unused_argument(dims)] (ti : GGUFTensorInfo; var gtype : int&; var dims : array<uint64>) {
        gtype = retype?[ti.name] ?? ti.ggml_type
    }
}

//! the tensor `old_name` in the head `out`, whose tensor table starts at `table_off`, renamed `new_name` - a name of the same length
def private gguf_head_rename(var out : array<uint8>; table_off : int64; old_name, new_name : string) {
    if (length(old_name) != length(new_name)) {
        panic("'{old_name}' renamed '{new_name}': a rename keeps the name's length")
    }
    var key : array<uint8>
    gguf_put_str(key, old_name)
    let n = long_length(key)
    for (at in range64(table_off, long_length(out) - n)) {
        var hit = true
        for (k in range64(n)) {
            if (out[at + k] != key[k]) {
                hit = false
                break
            }
        }
        if (hit) {
            peek_data(new_name) $(d) {
                for (c, k in d, count()) {
                    out[at + 8l + int64(k)] = c
                }
            }
            delete key
            return
        }
    }
    panic("the carrier names no tensor '{old_name}'")
}

//! a copy of the GGUF at `src` written to `dst` with each tensor's type and dims as `edit` leaves them (it is handed the
//! source's), the tensors `renames` maps renamed, `kv_bytes` written over the header, every weight byte zero and every offset
//! recomputed
[cold_path]
def gguf_edited_copy(src, dst : string; kv_bytes : array<tuple<key : string; at : int; v : int>>; renames : table<string; string>;
                     edit : block<(ti : GGUFTensorInfo; var gtype : int&; var dims : array<uint64>) : void>) {
    var out : array<uint8>
    var zeros = 0l
    let f = fopen(src, "rb")
    fmap(f) $(var bytes : array<uint8>#) {
        var inscope m <- parse_gguf_meta(bytes)
        var inscope none : array<uint8>
        zeros = gguf_rewritten_head(m, bytes, 0, none, out) $(ti : GGUFTensorInfo; var gtype : int&; var dims : array<uint64>; var nbytes : int64&) {
            invoke(edit, ti, gtype, dims)
            var n = 1l
            for (d in dims) {
                n *= int64(d)
            }
            nbytes = ggml_type_bytes(gtype, n)
        }
        for (kb in kv_bytes) {   // the head keeps the source's key records at the source's own offsets
            if (!key_exists(m.kv, kb.key)) {
                panic("the carrier holds no key '{kb.key}'")
            }
            out[(m.kv?[kb.key] ?? default<GGUFKVLoc>).data_off + int64(kb.at)] = uint8(kb.v)
        }
        for (old_name, new_name in keys(renames), values(renames)) {
            gguf_head_rename(out, m.tensors_off, old_name, new_name)
        }
    }
    fclose(f)
    let w = fopen(dst, "wb")
    fwrite(w, out)
    var chunk : array<uint8>
    chunk |> resize(1048576)
    while (zeros > 0l) {   // every tensor's zero bytes, each padded to the alignment
        let n = min(zeros, long_length(chunk))
        if (n < long_length(chunk)) {
            chunk |> resize(n)
        }
        fwrite(w, chunk)
        zeros -= n
    }
    fclose(w)
    delete chunk
    delete out
}

//! the refusal `stage` raises over the carrier at `src` with `retype` applied (`gguf_retyped_copy`, the copy named `name`) - "" where it staged
[cold_path]
def gguf_retyped_refusal(src, name : string; retype : table<string; int>; stage : block<(path : string) : void>) : string {
    let dst = path_join(test_temp_dir(), "{name}.gguf")
    gguf_retyped_copy(src, dst, retype)
    let why = panic_text() $ {
        invoke(stage, dst)
    }
    remove(dst)
    return why
}

//! `v`'s half words (`half_bits`), two little-endian bytes each
def half_bytes(v : array<float>; bf16 : bool) : array<uint8> {
    var b : array<uint8>
    for (x in v) {
        gguf_put_le(b, uint64(half_bits(x, bf16)), 2)
    }
    return <- b
}

//! one tensor of a synthetic one-layer model: its name, its dims (`d1` 0 for a vector) and its disk type
struct TinyTensor {
    name : string
    d0 : uint64
    d1 : uint64
    gtype : int = GGML_TYPE_F32
}

//! the tensors of a one-layer model `dim` wide with an `ff`-wide FFN and a tied `vocab`-token table, every matrix Q8_0:
//! llama's split projections, or (`fused`) phi3's attn_qkv and gate-up
def tiny_model_tensors(dim, ff, vocab : int64; fused : bool) : array<TinyTensor> {
    let w = uint64(dim)
    let f = uint64(ff)
    var ts <- [TinyTensor(name = "token_embd.weight", d0 = w, d1 = uint64(vocab), gtype = GGML_TYPE_Q8_0),
        TinyTensor(name = "output_norm.weight", d0 = w), TinyTensor(name = "blk.0.attn_norm.weight", d0 = w)]
    var inscope mats <- (fused ? [("blk.0.attn_qkv.weight", w, 3ul * w), ("blk.0.attn_output.weight", w, w),
            ("blk.0.ffn_up.weight", w, 2ul * f), ("blk.0.ffn_down.weight", f, w)]
        : [("blk.0.attn_q.weight", w, w), ("blk.0.attn_k.weight", w, w), ("blk.0.attn_v.weight", w, w),
            ("blk.0.attn_output.weight", w, w), ("blk.0.ffn_gate.weight", w, f), ("blk.0.ffn_up.weight", w, f),
            ("blk.0.ffn_down.weight", f, w)])
    ts |> reserve(length(ts) + length(mats) + 1)
    for (mt in mats) {
        ts |> push(TinyTensor(name = mt._0, d0 = mt._1, d1 = mt._2, gtype = GGML_TYPE_Q8_0))
        if (mt._0 == "blk.0.attn_output.weight") {
            ts |> push(TinyTensor(name = "blk.0.ffn_norm.weight", d0 = w))
        }
    }
    return <- ts
}

//! a GGUF f32-array key record of `n` zeros, appended to `b`: its key, the array head and the values
def gguf_kv_f32_zeros(var b : array<uint8>; key : string; n : int64) {
    gguf_put_str(b, key)
    gguf_put_le(b, 9ul, 4)
    gguf_put_le(b, 6ul, 4)
    gguf_put_le(b, uint64(n), 8)
    for (_i in range64(n)) {
        gguf_put_le(b, 0ul, 4)
    }
}

//! the data of a Q8_0 tensor of `n` weights: a block's halfword scale, then its 32 quants off a ramp
def private tiny_q8_data(n, seed : int64) : array<uint8> {
    var d : array<uint8>
    d |> reserve(n / 32l * 34l)
    for (blk in range64(n / 32l)) {
        d |> push(0x00u8)
        d |> push(0x2cu8)
        for (k in range64(32l)) {
            d |> push(uint8(((blk * 37l + k * 11l + seed) & 63l) - 32l))
        }
    }
    return <- d
}

//! a one-layer `arch` model of `tensors` - `dim` wide, heads of 64, an `ff`-wide FFN, a `vocab`-token SentencePiece
//! vocabulary - written to `path`: Q8_0 tensors off a ramp, F32 ones of 1.0, any other type zero bytes. False where the
//! write failed
def write_tiny_gguf(path, arch : string; dim, ff, vocab : int64; tensors : array<TinyTensor>) : bool {
    var b : array<uint8>
    gguf_header(b, uint64(long_length(tensors)), 15ul)
    gguf_kv_str(b, "general.architecture", arch)
    gguf_kv_u32(b, "{arch}.block_count", 1ul)
    gguf_kv_u32(b, "{arch}.context_length", 128ul)
    gguf_kv_u32(b, "{arch}.embedding_length", uint64(dim))
    gguf_kv_u32(b, "{arch}.feed_forward_length", uint64(ff))
    gguf_kv_u32(b, "{arch}.attention.head_count", uint64(dim / 64l))
    gguf_kv_u32(b, "{arch}.attention.head_count_kv", uint64(dim / 64l))
    gguf_kv_u32(b, "{arch}.rope.dimension_count", 64ul)
    gguf_kv_f32_bits(b, "{arch}.attention.layer_norm_rms_epsilon", 0x3727C5ACul)   //! 1e-5 as f32 bits
    gguf_kv_f32_bits(b, "{arch}.rope.freq_base", 0x461C4000ul)   //! 1e4 as f32 bits
    gguf_kv_str(b, "tokenizer.ggml.model", "llama")
    var inscope pieces <- [for (i in range64(vocab)); i == 0l ? "<unk>" : i == 1l ? "<s>" : i == 2l ? "</s>" : "t{i}"]
    gguf_kv_str_array(b, "tokenizer.ggml.tokens", pieces)
    gguf_kv_f32_zeros(b, "tokenizer.ggml.scores", vocab)
    gguf_kv_u32(b, "tokenizer.ggml.bos_token_id", 1ul)
    gguf_kv_u32(b, "tokenizer.ggml.eos_token_id", 2ul)
    var off = 0ul
    for (ts in tensors) {
        var inscope dims <- ts.d1 == 0ul ? [ts.d0] : [ts.d0, ts.d1]
        gguf_tensor_info(b, ts.name, dims, ts.gtype, off)
        off += uint64(ggml_type_bytes(ts.gtype, int64(ts.d0 * max(ts.d1, 1ul))))
    }
    gguf_pad_data(b)
    for (ts, i in tensors, count()) {
        let n = int64(ts.d0 * max(ts.d1, 1ul))
        if (ts.gtype == GGML_TYPE_Q8_0) {
            var inscope d <- tiny_q8_data(n, int64(i))
            b |> push_from(d)
        } elif (ts.gtype == GGML_TYPE_F32) {
            for (_k in range64(n)) {
                gguf_put_le(b, 0x3F800000ul, 4)   //! 1.0 as f32 bits
            }
        } else {
            b |> resize(long_length(b) + ggml_type_bytes(ts.gtype, n))
        }
    }
    var ok = false
    fopen(path, "wb") $(f) {
        if (f != null) {
            fwrite(f, b)
            ok = true
        }
    }
    delete b
    return ok
}
