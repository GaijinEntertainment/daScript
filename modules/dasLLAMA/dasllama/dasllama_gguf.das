options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_gguf shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_mint_only public
require dasllama/dasllama_lever
require daslib/array_boost
require strings
require math                        // sqrt/abs/clamp — the Q5_K encoder's per-sub-block fit
require daslib/fio                  // shard-path expansion + mapping (split GGUF)
require daslib/strings_boost        // trim_suffix / pad_left (split shard names)
require daslib/strings_convert     // try_to_int (validating shard-index parse)
require dasllama/dasllama_env       // g_env_engine.mtp_head — the split NextN head sidecar override
require daslib/f16_cvt public  // f16_to_f32 / f32_to_f16 (re-export: whisper/vad/parakeet/audio callers)
require dasllama/dasllama_convert public   // the pure codec layer (readers/dequants/transcodes/encoder) — split out 2026-07-29
require dasllama/dasllama_par       // maybe_parallel_for (+ its emitted dispatch counters) — the transcode hot loops thread when a jobque is up
require dasllama/dasllama_math      // e8m0_half — the MXFP4 scale decode

// Generic GGUF (v2/v3) reader: parses the header, typed key-value metadata, and the
// tensor-info table out of an mmap'd byte buffer, then exposes typed getters. Knows nothing
// about transformers — the semantic mapping (tensor names -> weight blob) lives in
// dasllama_transformer.
//
// File layout (little-endian): "GGUF" magic, u32 version, i64 n_tensors, i64 n_kv,
// then n_kv {key:str, type:i32, [arr_type:i32, count:i64], value...} pairs,
// then n_tensors {name:str, n_dims:u32, dims:i64[], ggml_type:i32, offset:u64},
// then padding to alignment (only if n_tensors>0), then the tensor data blob.

// GGUF value type tags
let private GT_U8 = 0
let private GT_I8 = 1
let private GT_U16 = 2
let private GT_I16 = 3
let private GT_U32 = 4
let private GT_I32 = 5
let private GT_F32 = 6
let private GT_BOOL = 7
let private GT_STRING = 8
let private GT_ARRAY = 9
let private GT_U64 = 10
let private GT_I64 = 11
let private GT_F64 = 12

//! Bytes `n` elements of a ggml type take on disk (block bytes x blocks); 0 for a type the loader
//! does not know, so a census sums what it can and names the rest.
def ggml_type_bytes(gt : int; n : int64) : int64 {   // nolint:STYLE037 - one arm per ggml type, the honest shape
    if (gt == GGML_TYPE_F32) return n * 4l
    if (gt == GGML_TYPE_F16 || gt == GGML_TYPE_BF16) return n * 2l
    if (gt == GGML_TYPE_Q4_0 || gt == GGML_TYPE_IQ4_NL) return n / 32l * 18l
    if (gt == GGML_TYPE_Q5_0) return n / 32l * 22l
    if (gt == GGML_TYPE_Q5_1) return n / 32l * 24l
    if (gt == GGML_TYPE_Q8_0) return n / 32l * 34l
    if (gt == GGML_TYPE_MXFP4) return n / 32l * 17l
    if (gt == GGML_TYPE_NVFP4) return n / 64l * 36l
    if (gt == GGML_TYPE_Q2_0) return n / 64l * 18l
    if (gt == GGML_TYPE_F8_E4M3) return n
    if (gt == GGML_TYPE_Q1_0) return n / 128l * 18l
    if (gt == GGML_TYPE_Q2_K) return n / 256l * 84l
    if (gt == GGML_TYPE_TQ2_0) return n / 256l * 66l
    if (gt == GGML_TYPE_TQ1_0) return n / 256l * 54l
    if (gt == GGML_TYPE_Q3_K || gt == GGML_TYPE_IQ3_S) return n / 256l * 110l
    if (gt == GGML_TYPE_Q4_K) return n / 256l * 144l
    if (gt == GGML_TYPE_Q5_K) return n / 256l * 176l
    if (gt == GGML_TYPE_Q6_K) return n / 256l * 210l
    if (gt == GGML_TYPE_IQ2_XXS) return n / 256l * 66l
    if (gt == GGML_TYPE_IQ1_S) return n / 256l * 50l
    if (gt == GGML_TYPE_IQ1_M) return n / 256l * 56l
    if (gt == GGML_TYPE_IQ2_XS) return n / 256l * 74l
    if (gt == GGML_TYPE_IQ2_S) return n / 256l * 82l
    if (gt == GGML_TYPE_IQ3_XXS) return n / 256l * 98l
    if (gt == GGML_TYPE_IQ4_XS) return n / 256l * 136l
    if (gt == GGML_TYPE_NGRAM_A4G32) return n / 32l * NGRAM_A4G32_BLOCK
    if (gt == GGML_TYPE_FP4_CODES) return n / FP4_BYTE_CODES
    if (gt == GGML_TYPE_A4G32_CODES) return n / 2l
    return n * mlx_affine_bits(gt) / 8l
}

//! the bytes a tensor of ggml type `ttype` takes in a whisper-style bin: f32, f16, or Q8_0 blocks
def ggml_bin_tensor_bytes(ttype : int; n_elem : int64) : int64 {
    if (ttype != GGML_TYPE_F32 && ttype != GGML_TYPE_F16 && ttype != GGML_TYPE_Q8_0) {
        panic("dasLLAMA: ggml bin tensor type {ttype} - f32, f16 and q8_0 tensors load")
    }
    return ggml_type_bytes(ttype, n_elem)
}

//! Bytes `n` weights of a kq format take on disk (the ggml block sizes, so a 32-block format
//! answers per 32) - what a device plane is measured against; q8 counts its Q8_0 blocks.
def kq_disk_bytes(f : KqFmt; n : int64) : int64 => ggml_type_bytes(kq_ggml_type(f), n)

let private GGML_TYPE_NAMES <- {
    GGML_TYPE_F32 => "F32", GGML_TYPE_F16 => "F16", GGML_TYPE_BF16 => "BF16",
    GGML_TYPE_Q4_0 => "Q4_0", GGML_TYPE_Q5_0 => "Q5_0", GGML_TYPE_Q5_1 => "Q5_1", GGML_TYPE_Q8_0 => "Q8_0", GGML_TYPE_MXFP4 => "MXFP4", GGML_TYPE_NVFP4 => "NVFP4",
    GGML_TYPE_Q2_0 => "Q2_0", GGML_TYPE_Q1_0 => "Q1_0", GGML_TYPE_F8_E4M3 => "F8_E4M3",
    GGML_TYPE_Q2_K => "Q2_K", GGML_TYPE_Q3_K => "Q3_K", GGML_TYPE_Q4_K => "Q4_K", GGML_TYPE_Q5_K => "Q5_K", GGML_TYPE_Q6_K => "Q6_K",
    GGML_TYPE_IQ2_XXS => "IQ2_XXS", GGML_TYPE_IQ2_XS => "IQ2_XS", GGML_TYPE_IQ2_S => "IQ2_S",
    GGML_TYPE_IQ3_XXS => "IQ3_XXS", GGML_TYPE_IQ3_S => "IQ3_S", GGML_TYPE_IQ4_NL => "IQ4_NL", GGML_TYPE_IQ4_XS => "IQ4_XS",
    GGML_TYPE_Q4_1 => "Q4_1", GGML_TYPE_IQ1_S => "IQ1_S", GGML_TYPE_IQ1_M => "IQ1_M", GGML_TYPE_TQ1_0 => "TQ1_0", GGML_TYPE_TQ2_0 => "TQ2_0",
    GGML_TYPE_MLX4 => "affine4 (F16 scales)", GGML_TYPE_MLX8 => "affine8 (F16 scales)",
    GGML_TYPE_MLX4B => "affine4 (BF16 scales)", GGML_TYPE_MLX8B => "affine8 (BF16 scales)", GGML_TYPE_MLX6B => "affine6 (BF16 scales)",
    GGML_TYPE_NGRAM_A4G32 => "affine4 group-32 row shards (BF16 scales)",
    GGML_TYPE_FP4_CODES => "NVFP4 (codes and block scales apart)",
    GGML_TYPE_A4G32_CODES => "affine4 group-32 (codes, scales and biases apart)"
}

//! a float disk type (F32, F16, BF16, a folder's F8_E4M3): a tensor of it is no quantized member's own plane
def ggml_float_type(gt : int) : bool => gt == GGML_TYPE_F32 || gt == GGML_TYPE_F16 || gt == GGML_TYPE_BF16 || gt == GGML_TYPE_F8_E4M3

//! The ggml type's upstream spelling for logs ("Q4_K", "IQ3_S"); "type N" for one the loader does not know.
def ggml_type_name(gt : int) : string => GGML_TYPE_NAMES?[gt] ?? "type {gt}"

//! the served type nearest an unread one: Q4_1's (d, m) per-32 plane is Q5_1's shape at one bit less
let private NEAREST_SERVED_TYPE <- {
    GGML_TYPE_Q4_1 => "Q5_1"
}

//! One panic before any plane is read for a tensor type the reader has no arm for, naming the served type to requantize to
def gguf_decline_unread_types(m : GGUFMeta) {
    let bad = find_index_if(m.tensors) $(ti) => ggml_type_bytes(ti.ggml_type, ti.n_elem) == 0l
    if (bad >= 0) {
        let gt = m.tensors[bad].ggml_type
        panic("dasLLAMA: tensor '{m.tensors[bad].name}' is {ggml_type_name(gt)} on disk - the GGUF reader carries no arm for that type; requantize it to {NEAREST_SERVED_TYPE?[gt] ?? "a served type (Q8_0)"} (llama-quantize --tensor-type)")
    }
}

// MXFP4 e2m1 magnitudes DOUBLED (nibble -> ±{0,.5,1,1.5,2,3,4,6}×2, OCP MX spec); the E8M0
// block scale below is halved to compensate.
let private MXFP4_KVALUES = fixed_array(0.0, 1.0, 2.0, 3.0, 4.0, 6.0, 8.0, 12.0,
                                        0.0, -1.0, -2.0, -3.0, -4.0, -6.0, -8.0, -12.0)


def private rd_i64(b : array<uint8> | #; o : int64) : int64 => int64(rd_u64(b, o))

// Read a length-prefixed string (u64 length + raw bytes), advancing the cursor.
def private rd_str(b : array<uint8> | #; var o : int64&) : string {
    let n = rd_i64(b, o)
    o += 8l
    var s = ""
    unsafe {
        s = string(temp_array(addr<uint8?>(b[o]), n, type<uint8>))
    }
    o += n
    return s
}

// ===== metadata model =====

//! Location of one KV value within the byte buffer (the value bytes are read lazily by getters).
struct GGUFKVLoc {
    gtype : int
    arr_type : int   // element type when gtype == array
    count : int64    // array element count (1 for scalars)
    data_off : int64 // byte offset of the value payload
}

//! One tensor's descriptor: name, type, element count, and offset within the data blob.
struct GGUFTensorInfo {
    name : string
    ggml_type : int
    offset : int64   // relative to the tensor data blob start (of the shard holding it)
    n_elem : int64
    dims : array<int64>
    shard : int      // which shard's data blob holds this tensor (0 for single-file models)
}

//! Parsed GGUF metadata: version, alignment, KV table, tensor list, tensor-data offset.
//! Multi-part (split) models fill shard_* (one entry per mapped shard); empty for single-file.
struct GGUFMeta {
    version : uint
    alignment : int64
    data_offset : int64
    tensors_off : int64                        //! where the tensor table starts: the byte past the last KV record
    kv : table<string; GGUFKVLoc>
    tensors : array<GGUFTensorInfo>
    @do_not_delete shard_base : array<void?>   // borrowed mapped base per shard (owned by gguf_map_shards)
    shard_size : array<int64>
    shard_data_off : array<int64>              // per-shard data-blob offset (each shard pads independently)
    nextn_sidecar : int64                      // nextn_predict_layers carried by a head shard (0 = the trunk's own KVs rule)
    hf_snapshot : bool                         //! synthesized from a safetensors snapshot: its KVs and synthetic tensors live in the last shard
    hf_rope_halves : bool                      //! the checkpoint's q/k rows pair rotary dims i and i + head/2 (the converter's un-permuted order)
    permutes : table<string; GGUFRowPermute>   //! the planes whose stored row order is not the order the loader reads (`gguf_transcode_mlx` reads it)
    ngram_path : string                        //! the file holding an `GGML_TYPE_NGRAM_A4G32` n-gram table, which the model maps for its life
    ngram_shard_rows : int64                   //! that table's rows a shard
    runs : table<string; array<int>>           //! a tensor stored as other tensors of this meta end to end: its name to their indices
    fp4_block_scales : table<int; int>         //! a `GGML_TYPE_FP4_CODES` tensor's index to its F8_E4M3 block-scale tensor's
    fp8_scales : table<int; float>             //! an F8_E4M3 weight tensor's index to the one factor over its values
}

//! a plane whose stored rows the loader reads in another order: logical row `r` reads stored row `rows[r]` where `r` is
//! below `length(rows)` (later rows keep their place), and in every row the `seg_cols`-wide column segment `s` reads
//! stored segment `segs[s]`
struct GGUFRowPermute {
    rows : array<int64>
    seg_cols : int64
    segs : array<int64>
}

//! the low `nbytes` bytes of `v` appended to `b`, little-endian - a GGUF writer's scalar field
def gguf_put_le(var b : array<uint8>; v : uint64; nbytes : int) {
    let at = length(b)
    b |> resize(at + nbytes)
    for (i in range(nbytes)) {
        b[at + i] = uint8((v >> uint64(i * 8)) & 0xFFul)
    }
}

//! `s` appended to `b` as a GGUF string: its u64 byte length, then its bytes
def gguf_put_str(var b : array<uint8>; s : string) {
    gguf_put_le(b, uint64(long_length(s)), 8)
    peek_data(s) $(d) {
        for (c in d) {
            b |> push(c)
        }
    }
}

//! the GGUF v3 header - the magic, the version, `n_tensors` and `n_kv` - appended to `b`
def gguf_header(var b : array<uint8>; n_tensors, n_kv : uint64) {
    gguf_put_le(b, 0x46554747ul, 4)
    gguf_put_le(b, 3ul, 4)
    gguf_put_le(b, n_tensors, 8)
    gguf_put_le(b, n_kv, 8)
}

// a key record's head: the key and its value type, and for an array its element type and count
def private gguf_kv_head(var b : array<uint8>; key : string; gtype : int; arr_type : int = 0; count : int64 = 0l) {
    gguf_put_str(b, key)
    gguf_put_le(b, uint64(gtype), 4)
    if (gtype == GT_ARRAY) {
        gguf_put_le(b, uint64(arr_type), 4)
        gguf_put_le(b, uint64(count), 8)
    }
}

// the values of a string array, and of an i32 array from any integer elements: what a key record and a synthesized key both hold
def private gguf_put_strs(var b : array<uint8>; v : array<string>) {
    for (s in v) {
        gguf_put_str(b, s)
    }
}

def private gguf_put_i32s(var b : array<uint8>; v : array<auto(TT)>) {
    for (x in v) {
        gguf_put_le(b, uint64(x) & 0xFFFFFFFFul, 4)
    }
}

//! one GGUF key with a u32 value, appended to `b`
def gguf_kv_u32(var b : array<uint8>; key : string; v : uint64) {
    gguf_kv_head(b, key, GT_U32)
    gguf_put_le(b, v, 4)
}

//! one GGUF key with a bool value, appended to `b`
def gguf_kv_bool(var b : array<uint8>; key : string; v : bool) {
    gguf_kv_head(b, key, GT_BOOL)
    gguf_put_le(b, v ? 1ul : 0ul, 1)
}

//! one GGUF key with an f32 value given as its bits, appended to `b`
def gguf_kv_f32_bits(var b : array<uint8>; key : string; bits : uint64) {
    gguf_kv_head(b, key, GT_F32)
    gguf_put_le(b, bits, 4)
}

//! one GGUF key with a string value, appended to `b`
def gguf_kv_str(var b : array<uint8>; key, v : string) {
    gguf_kv_head(b, key, GT_STRING)
    gguf_put_str(b, v)
}

//! one GGUF key with a string-array value, appended to `b`
def gguf_kv_str_array(var b : array<uint8>; key : string; v : array<string>) {
    gguf_kv_head(b, key, GT_ARRAY, GT_STRING, long_length(v))
    gguf_put_strs(b, v)
}

//! one GGUF key with an i32-array value, appended to `b`
def gguf_kv_i32_array(var b : array<uint8>; key : string; v : array<int>) {
    gguf_kv_head(b, key, GT_ARRAY, GT_I32, long_length(v))
    gguf_put_i32s(b, v)
}

//! one GGUF key with an f32-array value, appended to `b`
def gguf_kv_f32_array(var b : array<uint8>; key : string; v : array<float>) {
    gguf_kv_head(b, key, GT_ARRAY, GT_F32, long_length(v))
    for (x in v) {
        gguf_put_le(b, uint64(unsafe(reinterpret<uint>(x))), 4)
    }
}

//! one GGUF tensor info appended to `b`: its name, its dims, its type and its offset in the data
def gguf_tensor_info(var b : array<uint8>; name : string; dims : array<uint64>; gtype : int; off : uint64) {
    gguf_put_str(b, name)
    gguf_put_le(b, uint64(long_length(dims)), 4)
    for (dv in dims) {
        gguf_put_le(b, dv, 8)
    }
    gguf_put_le(b, uint64(gtype), 4)
    gguf_put_le(b, off, 8)
}

//! `b` zero-padded to the GGUF data alignment, 32 bytes
def gguf_pad_data(var b : array<uint8>) {
    while (long_length(b) % 32l != 0l) {
        b |> push(0u8)
    }
}

//! The head of a GGUF rewritten from the one `m` parses over `bytes`, appended to `head` and padded to the alignment: the source's
//! key records, the `extra_kv` records `extra` holds, and the tensor table with each tensor's type, dims and byte count as `form`
//! leaves them (it is handed the source's) and every offset recomputed. Answers the data's byte count, each tensor padded.
def gguf_rewritten_head(m : GGUFMeta; bytes : array<uint8> | #; extra_kv : int; extra : array<uint8>; var head : array<uint8>;
                        form : block<(ti : GGUFTensorInfo; var gtype : int&; var dims : array<uint64>; var nbytes : int64&) : void>) : int64 {
    gguf_header(head, uint64(long_length(m.tensors)), uint64(length(m.kv) + extra_kv))
    let kv_bytes = m.tensors_off - GGUF_FIXED_HEADER_BYTES
    if (kv_bytes > 0l) {
        unsafe {
            head |> push_from(temp_array(addr<uint8?>(bytes[GGUF_FIXED_HEADER_BYTES]), kv_bytes, type<uint8>))
        }
    }
    head |> push_from(extra)
    var off = 0l
    for (ti in m.tensors) {
        var gtype = ti.ggml_type
        var nbytes = ggml_type_bytes(ti.ggml_type, ti.n_elem)
        var inscope dims <- [for (d in ti.dims); uint64(d)]
        invoke(form, ti, gtype, dims, nbytes)
        gguf_tensor_info(head, ti.name, dims, gtype, uint64(off))
        off = (off + nbytes + m.alignment - 1l) / m.alignment * m.alignment
    }
    while (long_length(head) % m.alignment != 0l) {
        head |> push(0u8)
    }
    return off
}

//! a KV entry whose value bytes `put` appends to `buf` - the KV table a synthesized meta reads through its getters
def private gguf_kv_put(var m : GGUFMeta; var buf : array<uint8>; key : string; loc : GGUFKVLoc; put : block<(var b : array<uint8>) : void>) {
    var at = loc
    at.data_off = long_length(buf)
    invoke(put, buf)
    m.kv |> insert(key, at)
}

def gguf_kv_put_int(var m : GGUFMeta; var buf : array<uint8>; key : string; v : int64) {
    gguf_kv_put(m, buf, key, GGUFKVLoc(gtype = GT_I64, count = 1l)) $(var b) {
        gguf_put_le(b, uint64(v), 8)
    }
}

def gguf_kv_put_bool(var m : GGUFMeta; var buf : array<uint8>; key : string; v : bool) {
    gguf_kv_put(m, buf, key, GGUFKVLoc(gtype = GT_BOOL, count = 1l)) $(var b) {
        b |> push(v ? 1u8 : 0u8)
    }
}

def gguf_kv_put_f32(var m : GGUFMeta; var buf : array<uint8>; key : string; v : float) {
    gguf_kv_put(m, buf, key, GGUFKVLoc(gtype = GT_F32, count = 1l)) $(var b) {
        gguf_put_le(b, uint64(unsafe(reinterpret<uint>(v))), 4)
    }
}

def gguf_kv_put_str(var m : GGUFMeta; var buf : array<uint8>; key : string; v : string) {
    gguf_kv_put(m, buf, key, GGUFKVLoc(gtype = GT_STRING, count = 1l)) $(var b) {
        gguf_put_str(b, v)
    }
}

def gguf_kv_put_str_array(var m : GGUFMeta; var buf : array<uint8>; key : string; v : array<string>) {
    gguf_kv_put(m, buf, key, GGUFKVLoc(gtype = GT_ARRAY, arr_type = GT_STRING, count = long_length(v))) $(var b) {
        gguf_put_strs(b, v)
    }
}

def gguf_kv_put_i32_array(var m : GGUFMeta; var buf : array<uint8>; key : string; v : array<int64>) {
    gguf_kv_put(m, buf, key, GGUFKVLoc(gtype = GT_ARRAY, arr_type = GT_I32, count = long_length(v))) $(var b) {
        gguf_put_i32s(b, v)
    }
}

def gguf_kv_put_i64_array(var m : GGUFMeta; var buf : array<uint8>; key : string; v : array<int64>) {
    gguf_kv_put(m, buf, key, GGUFKVLoc(gtype = GT_ARRAY, arr_type = GT_I64, count = long_length(v))) $(var b) {
        for (x in v) {
            gguf_put_le(b, uint64(x), 8)
        }
    }
}

//! an f32 tensor whose values a synthesized meta carries in its own shard `shard` (its bytes appended to `buf`, 4-aligned)
def gguf_synth_tensor_f32(var m : GGUFMeta; var buf : array<uint8>; shard : int; name : string; dims : array<int64>; v : array<float>) {
    while ((long_length(buf) & 3l) != 0l) {
        buf |> push(0u8)
    }
    let at = long_length(buf)
    var ti = GGUFTensorInfo(name = name, ggml_type = GGML_TYPE_F32, offset = at, n_elem = long_length(v), shard = shard)
    ti.dims := dims
    if (!empty(v)) {
        let bytes = long_length(v) * 4l
        buf |> ensure_capacity(at + bytes)
        buf |> resize_no_init(at + bytes)
        unsafe {
            memcpy(addr(buf[at]), addr(v[0]), bytes)
        }
    }
    m.tensors |> emplace(ti)
}

def private gguf_scalar_size(gtype : int) : int64 {
    if (gtype == GT_U8 || gtype == GT_I8 || gtype == GT_BOOL) {
        return 1l
    }
    if (gtype == GT_U16 || gtype == GT_I16) {
        return 2l
    }
    if (gtype == GT_U32 || gtype == GT_I32 || gtype == GT_F32) {
        return 4l
    }
    if (gtype == GT_U64 || gtype == GT_I64 || gtype == GT_F64) {
        return 8l
    }
    return 0l  // string is length-prefixed, handled by the caller
}

// Walk past an array value, returning the offset just after it.
def private skip_array(b : array<uint8> | #; off : int64; arr_type : int; count : int64) : int64 {
    if (arr_type == GT_STRING) {
        var o = off
        for (_i in range64(count)) {
            let slen = rd_i64(b, o)
            o += 8l + slen
        }
        return o
    }
    return off + count * gguf_scalar_size(arr_type)
}

let GGUF_FIXED_HEADER_BYTES = 24l   // magic, version, tensor count, kv count: what parse_gguf_meta reads before any table

def gguf_magic_ok(bytes : array<uint8> | #) : bool =>
    long_length(bytes) >= 4l && int(bytes[0]) == 'G' && int(bytes[1]) == 'G' && int(bytes[2]) == 'U' && int(bytes[3]) == 'F'

//! the bytes start with a GGUF's whole fixed header
def gguf_has_header(bytes : array<uint8> | #) : bool => long_length(bytes) >= GGUF_FIXED_HEADER_BYTES && gguf_magic_ok(bytes)

//! Parse the GGUF header, KV metadata, and tensor-info table out of `bytes`.
def parse_gguf_meta(bytes : array<uint8> | #) : GGUFMeta {
    var m : GGUFMeta
    if (!gguf_magic_ok(bytes)) {
        panic("gguf: bad magic (not a GGUF file)")
    }
    m.version = rd_u32(bytes, 4l)
    let n_tensors = rd_i64(bytes, 8l)
    let n_kv = rd_i64(bytes, 16l)
    m.alignment = 32l
    var off = 24l
    // key-value metadata
    for (_i in range64(n_kv)) {
        let key = rd_str(bytes, off)
        let gtype = rd_i32(bytes, off)
        off += 4l
        var loc : GGUFKVLoc
        loc.gtype = gtype
        loc.count = 1l
        if (gtype == GT_ARRAY) {
            loc.arr_type = rd_i32(bytes, off)
            off += 4l
            loc.count = rd_i64(bytes, off)
            off += 8l
            loc.data_off = off
            off = skip_array(bytes, off, loc.arr_type, loc.count)
        } elif (gtype == GT_STRING) {
            loc.data_off = off
            let slen = rd_i64(bytes, off)
            off += 8l + slen
        } else {
            loc.data_off = off
            off += gguf_scalar_size(gtype)
        }
        m.kv |> insert(key, loc)
    }
    if (key_exists(m.kv, "general.alignment")) {
        let alip = m.kv?["general.alignment"] ?? default<GGUFKVLoc>
        m.alignment = rd_i64(bytes, alip.data_off)
    }
    // tensor info table
    m.tensors_off = off
    m.tensors |> reserve(int(n_tensors))
    for (_i in range64(n_tensors)) {
        var ti : GGUFTensorInfo
        ti.name = rd_str(bytes, off)
        let nd = rd_u32(bytes, off)
        off += 4l
        ti.n_elem = 1l
        ti.dims |> reserve(int(nd))
        for (_d in range(int(nd))) {
            let dv = rd_i64(bytes, off)
            off += 8l
            ti.dims |> push(dv)
            ti.n_elem *= dv
        }
        ti.ggml_type = rd_i32(bytes, off)
        off += 4l
        ti.offset = rd_i64(bytes, off)
        off += 8l
        m.tensors |> emplace(ti)
    }
    // tensor data starts here, padded to alignment only when the file has tensors
    m.data_offset = off
    if (n_tensors > 0l) {
        m.data_offset = ((off + m.alignment - 1l) / m.alignment) * m.alignment
    }
    return <- m
}

// ===== multi-part (split) GGUF support =====

//! a tensor's bytes in a mapping: `at` its offset, `bytes` its size
struct private GgufSpan {
    at : int64
    bytes : int64
}

//! a source FILE mapping whose pages a tensor's reads let go: its base, the tensors of the read in flight - one, or the
//! several a nested read holds open together - whose pages stay until a read of a tensor outside them begins, and the views
//! open on it
struct private GgufRelease {
    base : uint64
    held : array<GgufSpan>
    depth : int
}

var private g_gguf_release : array<GgufRelease>

var private g_gguf_tensors_released = 0l   //! the tensors whose pages left the process, since it began
var private g_gguf_read_ahead_ns = 0l      //! the nanoseconds the source's read-aheads took, since the process began
var private g_gguf_read_ahead_bytes = 0l   //! the bytes those read-aheads asked for
var private g_gguf_release_ns = 0l

//! whether a tensor read off an armed mapping lets the last tensor's pages go: the lever (`set_source_release`), else `DASLLAMA_SOURCE_RELEASE`
[lever]
def source_release() : bool => g_env_engine.source_release

//! the tensors whose pages a later tensor's read let go, since the process began
def gguf_tensors_released() : int64 => g_gguf_tensors_released

//! the source mapping's clock since the process began: the read-aheads' nanoseconds and bytes, the page releases' nanoseconds
def gguf_source_clock() : tuple<read_ns : int64; read_bytes : int64; release_ns : int64>
    => (read_ns = g_gguf_read_ahead_ns, read_bytes = g_gguf_read_ahead_bytes, release_ns = g_gguf_release_ns)

//! The mapping at `base` is a file's, held by the caller for a load: a tensor read off it lets the pages of the tensor read
//! before it go (`DASLLAMA_SOURCE_RELEASE`). A gguf held in heap memory never arms - the OS call discards such pages.
def gguf_release_arm(base : void?) {
    gguf_release_disarm(base)   //! a row a load left at this base without disarming it is another mapping's
    var row = GgufRelease(base = intptr(base))
    g_gguf_release |> emplace(row)
}

//! a load's file mapping opens: armed for the tensor-by-tensor release or, the release off, read ahead whole. Returns the
//! base `gguf_release_disarm` takes; an empty file arms nothing and the parse names it
def gguf_source_begin(bytes : array<uint8> | #) : void? {
    return null if (empty(bytes))
    let base = unsafe(addr<void?>(bytes[0]))
    gguf_release_arm(base)
    if (!source_release()) {
        to_log(LOG_INFO, "dasLLAMA: the gguf's pages stay resident until its mapping closes (DASLLAMA_SOURCE_RELEASE=0, or set_source_release(false) in process; unset lets each tensor's go as the next is read)\n")
    }
    if (g_env_engine.prefetch && !source_release() && unsafe(prefetch_map(base, uint64(long_length(bytes))))) {
        to_log(LOG_INFO, "dasLLAMA: source prefetch armed ({long_length(bytes) >> 20l} MB)\n")
    }
    return base
}

//! the mapping at `base` is about to close: its reads release nothing more
def gguf_release_disarm(base : void?) {
    let at = gguf_release_slot(base)
    if (at >= 0) {
        delete g_gguf_release[at].held
        g_gguf_release |> erase(at)
    }
}

def private gguf_release_slot(base : void?) : int => g_gguf_release |> find_index_if($(r) => r.base == intptr(base))

//! a read of tensor `ti` begins in the armed mapping at `base`: a tensor outside those the last read held lets theirs go
//! where no view is open, is read ahead unless `read_ahead` is false, and joins the held. Returns the mapping's row for
//! `gguf_tensor_leave`, -1 unarmed
[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#gguf-source-release")]
def private gguf_tensor_enter(m : GGUFMeta; base : void?; tbase : int64; ti : int; read_ahead : bool = true) : int {
    let slot = source_release() ? gguf_release_slot(base) : -1
    return -1 if (slot < 0)
    let outermost = g_gguf_release[slot].depth == 0
    g_gguf_release[slot].depth++
    return slot if (g_gguf_release[slot].held |> find_index_if($(h) => h.at == tbase) >= 0)
    if (outermost) {
        let t_release = ref_time_ticks()
        if (g_gguf_ahead_wg != null) {
            gguf_release_by_jobs(base, slot)
        } else {
            for (h in g_gguf_release[slot].held) {
                unsafe {
                    if (h.bytes > 0l && release_map(reinterpret<void?>(reinterpret<uint8?>(base) + h.at), uint64(h.bytes))) {
                        g_gguf_tensors_released++
                    }
                }
            }
        }
        g_gguf_release_ns += get_time_nsec(t_release)
        g_gguf_release[slot].held |> clear()
    }
    let nbytes = ggml_type_bytes(m.tensors[ti].ggml_type, m.tensors[ti].n_elem)
    g_gguf_release[slot].held |> push(GgufSpan(at = tbase, bytes = nbytes))
    if (read_ahead && g_env_engine.prefetch && nbytes > 0l) {
        let t_read = ref_time_ticks()
        unsafe {
            prefetch_map(reinterpret<void?>(reinterpret<uint8?>(base) + tbase), uint64(nbytes))
        }
        g_gguf_read_ahead_ns += get_time_nsec(t_read)
        g_gguf_read_ahead_bytes += nbytes
        gguf_read_ahead_next(m, base, ti)
    }
    return slot
}

var private g_gguf_ahead_order : array<int>      //! the tensors a walk enters, in its order (`gguf_with_read_ahead`)
var private g_gguf_ahead_cursor = 0            //! the first of them the walk has not entered
var private g_gguf_ahead_wg : JobStatus?   //! the walk's wait group, its read-ahead jobs' join; null outside such a walk
var private g_gguf_ahead_jobs = 0l
var private g_gguf_release_jobs = 0l

//! the tensors a read-ahead walk's jobs were asked to read ahead, since the process began
def gguf_read_ahead_jobs() : int64 => g_gguf_ahead_jobs

//! the held tensors a read-ahead walk's jobs were asked to let go, since the process began
def gguf_release_jobs() : int64 => g_gguf_release_jobs

//! whether a `map_range_job` may be asked: a job queue is up and single-thread mode is off
def map_jobs_on() : bool => is_job_que_available() && !get_single_thread_()

//! a job reads the mapped range at `p` ahead - or, with `release`, lets its pages go - and reports to `wg`
[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#gguf-source-release")]
def map_range_job(var wg : JobStatus?; p : void?; nbytes : int64; release : bool = false) {
    wg |> append(1)
    unsafe {
        new_job(@ {
            if (release) {
                unsafe(release_map(p, uint64(nbytes)))
            } else {
                unsafe(prefetch_map(p, uint64(nbytes)))
            }
            wg |> notify_and_release
        })
    }
    flush_jobque_batch()
}

[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#gguf-source-release")]
def gguf_with_read_ahead(order : array<int>; walk : block<() : void>) {
    if (empty(order) || !map_jobs_on()) {
        invoke(walk)
        return
    }
    g_gguf_ahead_order := order
    g_gguf_ahead_cursor = 0
    with_wait_group() $(wg) {
        g_gguf_ahead_wg = wg
        with_put_back($ {
            g_gguf_ahead_wg |> join
            g_gguf_ahead_wg = null
            delete g_gguf_ahead_order
        }) {
            invoke(walk)
        }
    }
}

[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#gguf-source-release")]
def private gguf_release_by_jobs(base : void?; slot : int) {
    for (h in g_gguf_release[slot].held) {
        continue if (h.bytes <= 0l)
        unsafe {
            map_range_job(g_gguf_ahead_wg, reinterpret<void?>(reinterpret<uint8?>(base) + h.at), h.bytes, true)
        }
        g_gguf_tensors_released++
        g_gguf_release_jobs++
    }
}

[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#gguf-source-release")]
def private gguf_read_ahead_next(m : GGUFMeta; base : void?; ti : int) {
    return if (g_gguf_ahead_wg == null)
    var at = -1
    for (k in range(g_gguf_ahead_cursor, length(g_gguf_ahead_order))) {
        if (g_gguf_ahead_order[k] == ti) {
            at = k
            break
        }
    }
    return if (at < 0)
    g_gguf_ahead_cursor = at + 1
    return if (at + 1 >= length(g_gguf_ahead_order))
    let nti = g_gguf_ahead_order[at + 1]
    let sharded = !empty(m.shard_base)
    let nbase = sharded ? m.shard_base[m.tensors[nti].shard] : base
    let noff = (sharded ? m.shard_data_off[m.tensors[nti].shard] : m.data_offset) + m.tensors[nti].offset
    let nbytes = ggml_type_bytes(m.tensors[nti].ggml_type, m.tensors[nti].n_elem)
    return if (nbytes <= 0l)
    unsafe {
        map_range_job(g_gguf_ahead_wg, reinterpret<void?>(reinterpret<uint8?>(nbase) + noff), nbytes)
    }
    g_gguf_ahead_jobs++
}

//! the view `gguf_tensor_enter` opened on the mapping at `base` closes: the row is looked up again, a read inside the view
//! having armed or disarmed another mapping
def private gguf_tensor_leave(base : void?; entered : int) {
    return if (entered < 0)
    let slot = gguf_release_slot(base)
    if (slot >= 0 && g_gguf_release[slot].depth > 0) {
        g_gguf_release[slot].depth--
    }
}

// Invoke blk with the byte view holding tensor ti plus the tensor's data base offset within that
// view. Single-file metas resolve within the caller's bytes; sharded metas resolve the tensor's
// own mapped shard. The one choke point every tensor-data reader goes through.
def private with_tensor_view(m : GGUFMeta; srcbytes : array<uint8> | #; ti : int; blk : block<(bytes : array<uint8>; tbase : int64) : void>) {
    with_tensor_view_as(m, srcbytes, ti, true, blk)
}

//! `read_ahead` false: the caller reads the tensor ahead itself
def private with_tensor_view_as(m : GGUFMeta; srcbytes : array<uint8> | #; ti : int; read_ahead : bool;
                                blk : block<(bytes : array<uint8>; tbase : int64) : void>) {
    if (!empty(m.runs) && key_exists(m.runs, m.tensors[ti].name)) {
        panic("gguf: tensor '{m.tensors[ti].name}' is stored as runs of other tensors - its reader takes it a run at a time")
    }
    if (empty(m.shard_base)) {
        let tbase = m.data_offset + m.tensors[ti].offset
        unsafe {
            let base = addr<void?>(srcbytes[0])
            let entered = gguf_tensor_enter(m, base, tbase, ti, read_ahead)
            invoke(blk, temp_array(addr<uint8?>(srcbytes[0]), long_length(srcbytes), type<uint8>), tbase)
            gguf_tensor_leave(base, entered)
        }
        return
    }
    let sh = m.tensors[ti].shard
    let tbase = m.shard_data_off[sh] + m.tensors[ti].offset
    let entered = gguf_tensor_enter(m, m.shard_base[sh], tbase, ti, read_ahead)
    unsafe {
        invoke(blk, temp_array(reinterpret<uint8?>(m.shard_base[sh]), m.shard_size[sh], type<uint8>), tbase)
    }
    gguf_tensor_leave(m.shard_base[sh], entered)
}

//! the tensors whose bytes, end to end, are tensor `name`'s (`GGUFMeta.runs`); empty where it is stored whole
def gguf_runs_of(m : GGUFMeta; name : string) : array<int> {
    var runs : array<int>
    if (!empty(m.runs)) {
        get(m.runs, name) $(r) {
            runs := r
        }
    }
    return <- runs
}

//! tensor `ti`'s runs, or `ti` alone where it is stored whole
def private gguf_runs_or_self(m : GGUFMeta; ti : int) : array<int> {
    var runs <- gguf_runs_of(m, m.tensors[ti].name)
    if (empty(runs)) {
        runs |> push(ti)
    }
    return <- runs
}

//! a run's share of the element slice [src_off, +n) of the tensor its runs make up
struct private GgufRunSlice {
    run : int
    run_off : int64     //!< the share's first element, counted in the run
    count : int64
    slice_off : int64   //!< ... and counted in the slice
}

def private gguf_run_slices(m : GGUFMeta; runs : array<int>; src_off, n : int64) : array<GgufRunSlice> {
    var out : array<GgufRunSlice>
    var run_start = 0l
    for (run in runs) {
        let rn = m.tensors[run].n_elem
        let lo = max(src_off, run_start)
        let hi = min(src_off + n, run_start + rn)
        if (lo < hi) {
            out |> push(GgufRunSlice(run = run, run_off = lo - run_start, count = hi - lo, slice_off = lo - src_off))
        }
        run_start += rn
    }
    return <- out
}

//! the in-process override of DASLLAMA_MTP_HEAD - for a trunk/head pair the adjacency rule cannot name
var private g_mtp_head_override = ""
var private g_mtp_head_override_set = false

def public set_mtp_head_path(path : string) {
    g_mtp_head_override = path
    g_mtp_head_override_set = true
    if (!empty(path)) {
        to_log(LOG_INFO, "dasLLAMA: MTP head pinned to {path} (set_mtp_head_path)\n")
    }
}

def public clear_mtp_head_path() {
    g_mtp_head_override = ""
    g_mtp_head_override_set = false
}

//! the pinned head path and whether one is pinned at all (an empty pin turns the environment's `DASLLAMA_MTP_HEAD` off)
def public mtp_head_path_pin() : tuple<set : bool; path : string> => (set = g_mtp_head_override_set, path = g_mtp_head_override)

//! the head pin put back as `mtp_head_path_pin` read it
def public restore_mtp_head_path(found : tuple<set : bool; path : string>) {
    if (found.set) {
        set_mtp_head_path(found.path)
    } else {
        clear_mtp_head_path()
    }
}

//! `blk`, and what it returns, under the head pin `path` (an empty one: no pin, the environment's off), the pin it
//! found put back however `blk` leaves, a panic included
def public with_mtp_head_path(path : string; blk : block<() : auto(TT)>) : TT {
    let found = mtp_head_path_pin()
    set_mtp_head_path(path)
    static_if (typeinfo is_void(type<TT>)) {
        with_put_back($ {
            restore_mtp_head_path(found)
        }) {
            invoke(blk)
        }
    } else {
        var res <- default<TT>
        with_put_back($ {
            restore_mtp_head_path(found)
        }) {
            res <- invoke(blk)   // nolint:PERF030 - fresh default-constructed target, single move
        }
        return <- res
    }
}

//! the stem before the trailing quant token, `-Q<digit>` or `-IQ<digit>` ("...-it-Q4_K_M" and "...-it-UD-IQ3_XXS" -> "...-it" and
//! "...-it-UD"); no token = the whole stem - the sidecar rules' key, the split head's and the assistant drafter's alike
def quant_stem(stem : string) : string {
    var cut = -1
    peek_data(stem) $(d : array<uint8> const#) {
        let n = length(d)
        for (i in range(n)) {
            continue if (int(d[i]) != '-')
            let q = i + 1 < n && int(d[i + 1]) == 'I' ? i + 2 : i + 1
            if (q + 1 < n && int(d[q]) == 'Q' && int(d[q + 1]) >= '0' && int(d[q + 1]) <= '9') {
                cut = i
            }
        }
    }
    return cut < 0 ? stem : slice(stem, 0, cut)
}

//! whether a load takes a NextN/MTP draft head: the lever (`set_nextn_head_`), else `DASLLAMA_NEXTN`
[lever]
def nextn_head_() : bool => g_env_engine.nextn

//! the ways to ask a load with no NextN head, as a refusal names them
let NEXTN_OFF_ASK = "DASLLAMA_NEXTN=0, set_nextn_head(false), the server's mtp = 0"

var private g_head_off_said : table<string>   //! the split heads a head-off load has announced leaving out, each said once

//! The split NextN/MTP head that rides `path`'s shard walk: "" under a load that takes no head (`nextn_head_`) - the head
//! it would have taken announced once - else the found head, else "".
def mtp_head_sidecar(path : string) : string {
    let side = mtp_head_found(path)
    if (!empty(side) && !nextn_head_()) {
        if (!key_exists(g_head_off_said, side)) {
            g_head_off_said |> insert(side)
            to_log(LOG_INFO, "dasLLAMA: the split NextN draft head {base_name(side)} is left out of the load ({NEXTN_OFF_ASK}): the trunk serves plain decode\n")
        }
        return ""
    }
    return side
}

//! Whether the GGUF at `path` has a NextN head a load could take or leave out: its own (`<arch>.nextn_predict_layers` above
//! 0) or a split head found beside it (`mtp_head_found`). True where the header does not read - a source this peek cannot
//! judge keeps whatever ask it was given - so false says the file is known to carry none.
def file_has_nextn_head_(path : string) : bool {
    return true if (!empty(mtp_head_found(path)))
    var own = 0l
    let read = gguf_header_read(path) $(m; bytes) {
        let arch = gguf_str_or(m, bytes, "general.architecture", "")
        own = gguf_int_or(m, bytes, "{arch}.nextn_predict_layers", 0l)
    }
    return !read || own > 0l
}

//! the split head beside `path`: the override / `DASLLAMA_MTP_HEAD`, else beside the trunk `mtp-<trunk basename>`, then
//! `mtp-<stem>-Q8_0.gguf` for the quant stem with and without `-UD`, else "". An assistant drafter is never a head - its
//! weights ride their own lane.
def private mtp_head_found(path : string) : string {
    let name = base_name(path)
    if (name |> starts_with("mtp-")) {   // a head loaded on its own never recurses onto itself
        return ""
    }
    let over = g_mtp_head_override_set ? g_mtp_head_override : g_env_engine.mtp_head
    if (!empty(over)) {
        if (!g_mtp_head_override_set) {
            to_log(LOG_INFO, "dasLLAMA: MTP head pinned to {over} (DASLLAMA_MTP_HEAD)\n")
        }
        return head_file_or_empty(over)
    }
    let dir = dir_name(path)
    let exact = head_file_or_empty(path_join(dir, "mtp-{name}"))
    return exact if (!empty(exact))
    let stem = quant_stem(trim_suffix(name, ".gguf"))
    for (head in [stem, trim_suffix(stem, "-UD")]) {
        let side = head_file_or_empty(path_join(dir, "mtp-{head}-Q8_0.gguf"))
        return side if (!empty(side))
    }
    return ""
}

def private head_file_or_empty(side : string) : string =>
    fexist(side) && !gguf_is_assistant(side) ? side : ""

//! the n-gram table a conversion wrote as a file of its own, `ple-<trunk basename>` beside the trunk; "" where there is none
def ple_table_sidecar(path : string) : string {
    let name = base_name(path)
    return "" if (name |> starts_with("ple-") || name |> starts_with("mtp-"))
    let side = path_join(dir_name(path), "ple-{name}")
    return fexist(side) ? side : ""
}

//! Expand a model path into its shard list: a GGUF split name ("<prefix>-00001-of-00003.gguf") yields
//! every sibling (any index normalizes), anything else [path]; a split n-gram table follows, a split NextN head rides LAST. A
//! missing sibling panics (a partial split must not run), or yields [] with `missing_ok` (presence gates).
def gguf_shard_paths(path : string; missing_ok : bool = false) : array<string> {
    var res <- gguf_split_paths(path, missing_ok)
    if (!empty(res)) {
        let ple = ple_table_sidecar(path)
        if (!empty(ple)) {
            res |> push(ple)
        }
        let side = mtp_head_sidecar(path)
        if (!empty(side)) {
            res |> push(side)   // the head is the LAST shard: first-match lookups keep the trunk's tables
        }
    }
    return <- res
}

let MODEL_TIER_CEILING_BYTES = 6ul * 1024ul * 1024ul * 1024ul   //! a model whose files total more is large-tier: 6 GiB splits the 5 GB carriers from the 7.7 GB ones

//! Why a test leaves the model at `path` alone, "" when it may load it: the file or a sibling shard is missing, or
//! its shards total over `ceiling` and the run is not a `full` one (DASLLAMA_PARITY_FULL=1).
def model_tier_skip_reason(path : string; full : bool; ceiling : uint64 = MODEL_TIER_CEILING_BYTES) : string {
    return "{base_name(path)} not present" if (!stat(path).is_valid)
    var inscope shards <- gguf_shard_paths(path, [missing_ok = true])
    return "{base_name(path)} split is incomplete (missing sibling shard)" if (empty(shards))
    var total = 0ul
    for (shard in shards) {
        total += stat(shard).size
    }
    return "" if (full || total <= ceiling)
    return "{base_name(path)} is large-tier ({int64(total / (1024ul * 1024ul * 1024ul))} GB) - set DASLLAMA_PARITY_FULL=1 to run"
}

//! A header-only read of the GGUF at `path`, of a split model its first part: the metadata and mapped bytes, handed to `blk`.
//! A missing file, a directory (a safetensors snapshot), a file that is no GGUF or is cut short of its own metadata never reaches
//! `blk`; a panic in the parse or in `blk` is recovered, so the read never panics. False when `blk` did not run to its end.
def gguf_header_read(path : string; blk : block<(m : GGUFMeta; bytes : array<uint8>#) : void>) : bool {
    return false if (stat(path).is_dir)
    var done = false
    fopen(gguf_head_part(path), "rb") $(f) {
        return if (f == null)
        fmap(f) $(var bytes : array<uint8>#) {
            return if (!gguf_has_header(bytes))
            try {
                var inscope m <- parse_gguf_meta(bytes)
                invoke(blk, m, bytes)
                done = true
            } recover {
                done = false
            }
        }
    }
    return done
}

//! The string key `key` of the GGUF at `path`, read off its header alone: "" where the file carries no such key or
//! ``gguf_header_read`` cannot read it.
def gguf_file_str(path, key : string) : string {
    var v = ""
    let read = gguf_header_read(path) $(m; bytes) {
        v = gguf_str_or(m, bytes, key, "")
    }
    return read ? v : ""
}

//! The integer key `key` of the GGUF at `path`, any width widened, read off its header alone: `dflt` where the file
//! carries no such key, the key is not an integer, or ``gguf_header_read`` cannot read it.
def gguf_file_int(path, key : string; dflt : int64) : int64 {
    var v = dflt
    let read = gguf_header_read(path) $(m; bytes) {
        v = gguf_int_or(m, bytes, key, dflt)
    }
    return read ? v : dflt
}

//! `general.architecture` of the GGUF at `path` ("" when ``gguf_header_read`` cannot read it)
def gguf_file_arch(path : string) : string => gguf_file_str(path, "general.architecture")

//! An assistant drafter (arch `<family>-assistant`: gemma4-assistant) is its own tiny model over the
//! target's K/V, never a shard of the trunk - the shard walk leaves it to the drafter loader.
def gguf_is_assistant(path : string) : bool => gguf_file_arch(path) |> ends_with("-assistant")

//! the files a model is in, as the name of any one of them counts them, and the first of those that is not there
struct GgufParts {
    paths : array<string>
    missing : string            //! "" = every part of a split model is there; the path of a model in one file is not looked at
}

//! "<prefix>-NNNNN-of-NNNNN.gguf" is a split model's part, any other path a model in one file. No split head rides the list
//! (`gguf_shard_paths` adds it)
def gguf_parts(path : string) : GgufParts {
    var all : GgufParts
    let name = base_name(path)
    let stem_part = trim_suffix(name, ".gguf")
    let sl = length(stem_part)
    // tail shape: "-NNNNN-of-NNNNN" = 15 chars, with at least 1 prefix char before it
    let tail = name == stem_part || sl < 16 ? "" : slice(stem_part, sl - 15)
    let split = !empty(tail) && slice(tail, 0, 1) == "-" && slice(tail, 6, 10) == "-of-"
    let idx = split ? (try_to_int(slice(tail, 1, 6)) ?? 0) : 0
    let cnt = split ? (try_to_int(slice(tail, 10, 15)) ?? 0) : 0
    if (idx < 1 || idx > cnt) {
        all.paths |> push(path)
        return <- all
    }
    let prefix = slice(stem_part, 0, sl - 15)
    let dir = dir_name(path)
    let cnt5 = pad_left("{cnt}", 5, '0')
    all.paths |> reserve(cnt)
    for (i in range(1, cnt + 1)) {
        let i5 = pad_left("{i}", 5, '0')
        let part = path_join(dir, "{prefix}-{i5}-of-{cnt5}.gguf")
        all.paths |> push(part)
        if (empty(all.missing) && !fexist(part)) {
            all.missing = part
        }
    }
    return <- all
}

//! the file that has the header of the model `path` is of: the first part of a split one, whichever part `path` is
def gguf_head_part(path : string) : string {
    var inscope all <- gguf_parts(path)
    return all.paths[0]
}

//! [[gguf_parts]] of a model that is all there; a missing part panics, or yields [] with `missing_ok`
def gguf_split_paths(path : string; missing_ok : bool) : array<string> {
    var all <- gguf_parts(path)
    if (!empty(all.missing)) {
        if (missing_ok) return <- array<string>()
        panic("gguf: split model '{base_name(path)}' is missing shard '{all.missing}'")
    }
    return <- all.paths
}

//! Map every shard and invoke blk once with ALL mappings alive (bases/sizes gain one entry per
//! shard, in order). The mappings die when blk returns — nothing derived from them may escape.
def gguf_map_shards(paths : array<string>; idx : int; var bases : array<void?>; var sizes : array<int64>; blk : block<() : void>) {
    if (idx >= length(paths)) {
        invoke(blk)
        return
    }
    fopen(paths[idx], "rb") $(f) {
        if (f == null) {
            panic("gguf: cannot open shard '{paths[idx]}'")
        }
        fmap(f) $(var bytes : array<uint8>#) {
            let base = unsafe(addr<void?>(bytes[0]))
            bases |> push(base)
            sizes |> push(long_length(bytes))
            gguf_release_arm(base)
            gguf_map_shards(paths, idx + 1, bases, sizes, blk)
            gguf_release_disarm(base)
        }
    }
}

def private parse_gguf_shard(base : void?; size : int64) : GGUFMeta {
    unsafe {
        return <- parse_gguf_meta(temp_array(reinterpret<uint8?>(base), size, type<uint8>))
    }
}

//! Parse a mapped shard set into one unified meta: shard 0 carries the model KVs (config, vocab,
//! chat template — the GGUF split convention), tensor directories merge across all shards with
//! each tensor stamped with its shard. Tensor reads then resolve through the shard_* arrays.
def parse_gguf_meta_shards(bases : array<void?>; sizes : array<int64>) : GGUFMeta {
    var m <- parse_gguf_shard(bases[0], sizes[0])
    m.shard_base := bases
    m.shard_size := sizes
    m.shard_data_off |> reserve(length(bases))
    m.shard_data_off |> push(m.data_offset)
    for (k in range(1, length(bases))) {
        var mk <- parse_gguf_shard(bases[k], sizes[k])
        m.shard_data_off |> push(mk.data_offset)
        m.tensors |> reserve(length(m.tensors) + length(mk.tensors))
        for (i in range(length(mk.tensors))) {
            mk.tensors[i].shard = k
            m.tensors |> emplace(mk.tensors[i])
        }
        // a head shard carries the nextn count the trunk file dropped (a split conversion writes the
        // trunk without the head, the head as its own file); shard-0 KVs otherwise rule, so promote it only when absent or 0 there
        unsafe {
            let shard_view = temp_array(reinterpret<uint8?>(bases[k]), sizes[k], type<uint8>)
            let arch = gguf_has(mk, "general.architecture") ? gguf_str(mk, shard_view, "general.architecture") : ""
            let key = "{arch}.nextn_predict_layers"
            let trunk_view = temp_array(reinterpret<uint8?>(bases[0]), sizes[0], type<uint8>)
            if (!empty(arch) && gguf_has(mk, key) && gguf_int_or(m, trunk_view, key, 0l) == 0l) {
                m.nextn_sidecar = gguf_int(mk, shard_view, key)
            }
        }
        delete mk
    }
    return <- m
}

// ===== typed getters (call inside the mmap block — they read from `bytes`) =====

//! True if `key` is present in the metadata.
def gguf_has(m : GGUFMeta; key : string) : bool => key_exists(m.kv, key)

//! `gguf_int` where the key is present, `dflt` where the file omits it - the one spelling of has-then-read.
def gguf_int_or(m : GGUFMeta; bytes : array<uint8> | #; key : string; dflt : int64) : int64 => key_exists(m.kv, key) ? gguf_int(m, bytes, key) : dflt

//! the same has-then-read for a float, a bool stored as an integer, and a string
def gguf_f32_or(m : GGUFMeta; bytes : array<uint8> | #; key : string; dflt : float) : float => key_exists(m.kv, key) ? gguf_f32(m, bytes, key) : dflt

def gguf_bool_or(m : GGUFMeta; bytes : array<uint8> | #; key : string; dflt : bool) : bool => key_exists(m.kv, key) ? gguf_int(m, bytes, key) != 0l : dflt

def gguf_str_or(m : GGUFMeta; bytes : array<uint8> | #; key : string; dflt : string) : string => key_exists(m.kv, key) ? gguf_str(m, bytes, key) : dflt

//! where `key`'s value sits; a file without the key panics naming it
def private gguf_loc(m : GGUFMeta; key : string) : GGUFKVLoc {
    if (!key_exists(m.kv, key)) {
        panic("gguf: missing key '{key}'")
    }
    return m.kv?[key] ?? default<GGUFKVLoc>
}

let private GT_ANY = -1     //! `gguf_array_loc`'s element type for an array of any

//! where the array `key` sits, its elements of type `arr_type`; a value that is no such array panics as not `what`
def private gguf_array_loc(m : GGUFMeta; key : string; arr_type : int; what : string) : GGUFKVLoc {
    let loc = gguf_loc(m, key)
    if (loc.gtype != GT_ARRAY || (arr_type != GT_ANY && loc.arr_type != arr_type)) {
        panic("gguf: key '{key}' is not {what}")
    }
    return loc
}

//! Read an integer-typed value (any width / signedness) widened to int64.
def gguf_int(m : GGUFMeta; bytes : array<uint8> | #; key : string) : int64 {
    let loc = gguf_loc(m, key)
    let o = loc.data_off
    let t = loc.gtype
    if (t == GT_U8 || t == GT_I8 || t == GT_BOOL) {
        return int64(bytes[o])
    }
    if (t == GT_U16) {
        return int64(rd_u16(bytes, o))
    }
    if (t == GT_U32) {
        return int64(rd_u32(bytes, o))
    }
    if (t == GT_I32) {
        return int64(rd_i32(bytes, o))
    }
    if (t == GT_U64 || t == GT_I64) {
        return rd_i64(bytes, o)
    }
    panic("gguf: key '{key}' is not an integer (type {t})")
}

//! Read a float32 value (also accepts the rare f64-typed key, narrowed).
def gguf_f32(m : GGUFMeta; bytes : array<uint8> | #; key : string) : float {
    let loc = gguf_loc(m, key)
    if (loc.gtype == GT_F32) {
        return rd_f32(bytes, loc.data_off)
    }
    if (loc.gtype == GT_F64) {
        return float(unsafe(reinterpret<double>(rd_u64(bytes, loc.data_off))))
    }
    panic("gguf: key '{key}' is not a float (type {loc.gtype})")
}

//! Read a string value.
def gguf_str(m : GGUFMeta; bytes : array<uint8> | #; key : string) : string {
    let loc = gguf_loc(m, key)
    if (loc.gtype != GT_STRING) {
        panic("gguf: key '{key}' is not a string (type {loc.gtype})")
    }
    var o = loc.data_off
    return rd_str(bytes, o)
}

//! Read a string array (e.g. tokenizer.upstream.tokens).
def gguf_str_array(m : GGUFMeta; bytes : array<uint8> | #; key : string) : array<string> {
    let loc = gguf_array_loc(m, key, GT_STRING, "a string array")
    var out : array<string>
    out |> reserve(int(loc.count))
    var o = loc.data_off
    for (_i in range64(loc.count)) {
        out |> push(rd_str(bytes, o))
    }
    return <- out
}

//! A string array read with no string made: every element's bytes end to end, in the array's order.
struct GGUFStrBlob {
    bytes : array<uint8>
    at : array<int>   //! element `i` is bytes[at[i] .. at[i + 1]): one entry more than the elements
}

//! Read a string array as one byte blob and its element starts (`GGUFStrBlob`).
def gguf_str_array_blob(m : GGUFMeta; bytes : array<uint8> | #; key : string) : GGUFStrBlob {
    let loc = gguf_array_loc(m, key, GT_STRING, "a string array")
    var total = 0l
    var o = loc.data_off
    for (_i in range64(loc.count)) {
        let n = rd_i64(bytes, o)
        if (n < 0l || o + 8l + n > long_length(bytes)) {
            panic("gguf: key '{key}' holds a string that runs past the file")
        }
        total += n
        o += 8l + n
    }
    if (loc.count >= int64(INT_MAX) || total > int64(INT_MAX)) {
        panic("gguf: key '{key}' holds {loc.count} strings of {total} bytes, past what one blob indexes")
    }
    var out = GGUFStrBlob()
    out.bytes |> reserve(total)
    out.bytes |> resize(total)
    out.at |> reserve(loc.count + 1l)
    o = loc.data_off
    var w = 0l
    for (_i in range64(loc.count)) {
        let n = rd_i64(bytes, o)
        o += 8l
        out.at |> push(int(w))
        if (n > 0l) {
            unsafe {
                memcpy(addr(out.bytes[w]), addr(bytes[o]), n)
            }
        }
        w += n
        o += n
    }
    out.at |> push(int(w))
    return <- out
}

//! Read a float32 array (e.g. tokenizer.upstream.scores).
def gguf_f32_array(m : GGUFMeta; bytes : array<uint8> | #; key : string) : array<float> {
    let loc = gguf_array_loc(m, key, GT_F32, "a float32 array")
    var out : array<float>
    out |> resize(loc.count)
    var o = loc.data_off
    for (i in range64(loc.count)) {
        out[i] = rd_f32(bytes, o)
        o += 4l
    }
    return <- out
}

//! Read an int32 array (e.g. tokenizer.upstream.token_type), widened to int64.
def gguf_i32_array(m : GGUFMeta; bytes : array<uint8> | #; key : string) : array<int64> {
    let loc = gguf_array_loc(m, key, GT_I32, "an int32 array")
    var out : array<int64>
    out |> resize(loc.count)
    var o = loc.data_off
    for (i in range64(loc.count)) {
        out[i] = int64(rd_i32(bytes, o))
        o += 4l
    }
    return <- out
}

//! True if `key` is present AND holds an array-typed value (some keys are scalar-or-array,
//! e.g. gemma4's per-layer attention.head_count_kv / sliding_window_pattern).
def gguf_is_array(m : GGUFMeta; key : string) : bool {
    if (!key_exists(m.kv, key)) {
        return false
    }
    return (m.kv?[key] ?? default<GGUFKVLoc>).gtype == GT_ARRAY
}

//! Read an integer array of any element width (u8/i8/bool/u16/i16/u32/i32/u64/i64), widened to
//! int64. gemma4 stores sliding_window_pattern as bool[] and head_count_kv as i32[].
def gguf_int_array(m : GGUFMeta; bytes : array<uint8> | #; key : string) : array<int64> {
    let loc = gguf_array_loc(m, key, GT_ANY, "an array")
    let et = loc.arr_type
    var out : array<int64>
    out |> resize(loc.count)
    var o = loc.data_off
    for (i in range64(loc.count)) {
        if (et == GT_U8 || et == GT_BOOL) {
            out[i] = int64(bytes[o])
            o++
        } elif (et == GT_I8) {
            let v = int(bytes[o])
            out[i] = int64(v < 128 ? v : v - 256)
            o++
        } elif (et == GT_U16) {
            out[i] = int64(rd_u16(bytes, o))
            o += 2l
        } elif (et == GT_I16) {
            let v = int(rd_u16(bytes, o))
            out[i] = int64(v < 32768 ? v : v - 65536)
            o += 2l
        } elif (et == GT_U32) {
            out[i] = int64(rd_u32(bytes, o))
            o += 4l
        } elif (et == GT_I32) {
            out[i] = int64(rd_i32(bytes, o))
            o += 4l
        } elif (et == GT_U64 || et == GT_I64) {
            out[i] = rd_i64(bytes, o)
            o += 8l
        } else {
            panic("gguf: key '{key}' element type {et} is not an integer")
        }
    }
    return <- out
}

//! Panic by name unless tensor ``name`` exists with exactly ``want`` elements — the loaders'
//! shape gate; ``who`` prefixes the message ("dasLLAMA gemma4v").
def gguf_expect_elems(m : GGUFMeta; name : string; want : int64; who : string) {
    let ti = gguf_find_tensor(m, name)
    if (ti < 0) {
        panic("{who}: mmproj is missing tensor '{name}'")
    }
    let n = m.tensors[ti].n_elem
    if (n != want) {
        panic("{who}: tensor '{name}' has {n} elements, expected {want}")
    }
}

//! Take ``size`` elements off one of two layout cursors — ``alt`` when ``use_alt``, ``o``
//! otherwise — and return the offset taken: the per-GEMM plane pick at layout time (a bf16
//! tensor rides the halfword cursor, a q8 one the quant cursor, an f32 one the blob cursor).
def take_cursor(use_alt : bool; var o : int64&; var alt : int64&; size : int64) : int64 {
    if (use_alt) {
        let at = alt
        alt += size
        return at
    }
    let at = o
    o += size
    return at
}

//! The tensor's index, or a panic naming the family that needed it.
def gguf_need_tensor(m : GGUFMeta; name, who : string) : int {
    let ti = gguf_find_tensor(m, name)
    if (ti < 0) {
        panic("dasLLAMA {who}: tensor '{name}' missing from the model")
    }
    return ti
}

//! A whole tensor as f32, whatever its on-disk type.
def gguf_read_f32_arr(m : GGUFMeta; bytes : array<uint8> | #; name, who : string) : array<float> {
    let ti = gguf_need_tensor(m, name, who)
    var inscope @exact_size a : array<float>
    a |> reserve_resize(m.tensors[ti].n_elem)
    gguf_read_tensor_f32(m, bytes, name, a, 0l, m.tensors[ti].n_elem)
    return <- a
}

//! Index of tensor `name` in m.tensors, or -1 if absent.
def gguf_find_tensor(m : GGUFMeta; name : string) : int {
    for (i in range(length(m.tensors))) {
        if (m.tensors[i].name == name) {
            return i
        }
    }
    return -1
}

//! True for a matrix of `width` columns, whichever tool wrote the file: llama-quantize pads every shape with unit axes to
//! four. The parsed shape keeps them - in a conv of one output channel the trailing 1 is the channel count.
def gguf_is_matrix(dims : array<int64>; width : int64) : bool {
    return false if (length(dims) < 2 || dims[0] != width)
    for (axis in range(2, length(dims))) {
        return false if (dims[axis] != 1l)
    }
    return true
}

// Job count for a parallel transcode/dequant over `blocks` blocks of `disk_sb` bytes: ~1MB of
// source per job, capped, 1 (inline) without a jobque.
def private transcode_jobs(blocks, disk_sb : int64) : int {
    if (!is_job_que_available()) {
        return 1
    }
    return int(clamp(blocks * disk_sb / 1048576l, 1l, 64l))
}

//! `align` is the block the slice must tile - 256 for the superblock formats, 32 for the per-32 ones.
def private kq_transcode_check(m : GGUFMeta; name : string; want_type : int; type_name : string; src_off, expect_n : int64; align : int64 = 256l) : int {
    let ti = gguf_find_tensor(m, name)
    if (ti < 0) {
        panic("gguf: tensor '{name}' not found")
    }
    if (m.tensors[ti].ggml_type != want_type) {
        panic("gguf: tensor '{name}' is not {type_name} (type {m.tensors[ti].ggml_type})")
    }
    kq_slice_check(m, ti, type_name, src_off, expect_n, align)
    return ti
}

//! tensor `ti`'s slice [src_off, +expect_n) tiles whole `align`-element blocks inside the tensor
def private kq_slice_check(m : GGUFMeta; ti : int; type_name : string; src_off, expect_n, align : int64) {
    let name = m.tensors[ti].name
    if (src_off % align != 0l || expect_n % align != 0l) {
        panic("gguf: tensor '{name}' {type_name} slice [{src_off}, +{expect_n}) is not block-aligned ({align})")
    }
    if (src_off + expect_n > m.tensors[ti].n_elem) {
        panic("gguf: tensor '{name}' slice [{src_off}, {src_off + expect_n}) exceeds {m.tensors[ti].n_elem} elems")
    }
}

//! the name of weight tensor `name`'s per-tensor scale companion (an NVFP4 plane's one f32 the whole tensor shares)
def gguf_scale_name(name : string) : string => "{trim_suffix(name, ".weight")}.scale"


//! Transcode tensor `name`'s [src_off, +expect_n) slice, whole disk blocks of `fmt`, into its planes at block-boundary offset `eloff`
def gguf_transcode_kq(m : GGUFMeta; srcbytes : array<uint8> | #; name : string; fmt : KqFmt; var kq : array<uint8>; var ks : array<uint8>; eloff, expect_n : int64; src_off : int64 = 0l) {
    let fi = gguf_find_tensor(m, name)
    if (fi >= 0 && m.tensors[fi].ggml_type == GGML_TYPE_FP4_CODES) {
        gguf_transcode_fp4(m, srcbytes, fi, kq, ks, eloff, expect_n, src_off)
        return
    }
    if (fi >= 0 && m.tensors[fi].ggml_type == GGML_TYPE_A4G32_CODES) {
        gguf_transcode_a4g32(m, srcbytes, fi, kq, ks, eloff, expect_n, src_off)
        return
    }
    if (kq_mlx_affine(fmt)) {
        gguf_transcode_mlx(m, srcbytes, name, fmt, kq, ks, eloff, expect_n, src_off)
        return
    }
    let d = kq_desc(fmt)
    let ge = kq_group_elems(fmt)
    let ti = kq_transcode_check(m, name, d.ggml_type, ggml_type_name(d.ggml_type), src_off, expect_n, ge)
    let ng = expect_n / ge
    if (ng <= 0l) {
        return
    }
    if (eloff % ge != 0l) {
        panic("gguf: tensor '{name}' {fmt} plane offset {eloff} is not group-aligned ({ge})")
    }
    let blk0 = eloff / d.elems
    transcode_kq_units(m, srcbytes, name, fmt, ti, kq, ks, blk0 * d.qsb, kq_soff(fmt, blk0), ng, src_off)
}

//! `lossy` scales and biases of a stack went into a half that does not hold them (`q51_from_affine4`)
[arch(at="../ARCHITECTURE_ENGINE_FORMATS_MLX.md#mlx-head-file")]
def note_q51_rounding(lossy : int64; moved : float) {
    if (lossy > 0l) {
        to_log(LOG_WARNING, "dasLLAMA safetensors: {lossy} group scales and biases of the draft head's expert stacks do not fit a half and were rounded to one - a weight moves by {moved} at most\n")
    }
}

//! the share `sl` of a `GGML_TYPE_A4G32_CODES` tensor, whole 32-groups, at `places`; returns what `q51_from_affine4` does
[mint_only(description = "this converts a folder's 4-bit affine codes in 32-groups into q51's planes")]
def private a4g32_slice(m : GGUFMeta; srcbytes : array<uint8> | #; sl : GgufRunSlice; var places : Q51Places) : tuple<lossy : int64; moved : float> {
    let t & = unsafe(m.tensors[sl.run])
    let stem = trim_suffix(t.name, ".weight")
    let si = gguf_find_tensor(m, "{stem}.scales")
    let bi = gguf_find_tensor(m, "{stem}.biases")
    if (si < 0 || bi < 0 || sl.run_off % KQ_B32_ELEMS != 0l || sl.count % KQ_B32_ELEMS != 0l) {
        panic("gguf: tensor '{t.name}' is no whole 32-groups of affine codes with their scales and biases")
    }
    let group = sl.run_off / KQ_B32_ELEMS
    let bf = m.tensors[si].ggml_type == GGML_TYPE_BF16
    var got : tuple<lossy : int64; moved : float>
    with_tensor_view(m, srcbytes, sl.run) $(wbytes, wbase) {
        with_tensor_view(m, srcbytes, si) $(sbytes, sbase) {
            with_tensor_view(m, srcbytes, bi) $(bbytes, bbase) {
                unsafe {
                    got = q51_from_affine4(places, addr<uint8 const?>(wbytes[wbase + group * 16l]), addr<uint8 const?>(sbytes[sbase + group * 2l]),
                        addr<uint8 const?>(bbytes[bbase + group * 2l]), sl.count / KQ_B32_ELEMS, bf)
                }
            }
        }
    }
    return got
}

//! 32-groups [src_off, +expect_n) of affine codes tensor `ti`, or of its runs, into q51's planes at element `eloff`
[arch(at="../ARCHITECTURE_ENGINE_FORMATS_MLX.md#mlx-head-file"), mint_only(root = true, description = "this converts a folder's 4-bit affine codes in 32-groups into q51's planes")]
def private gguf_transcode_a4g32(m : GGUFMeta; srcbytes : array<uint8> | #; ti : int; var kq : array<uint8>; var ks : array<uint8>; eloff, expect_n, src_off : int64) {
    let name = m.tensors[ti].name
    let d = kq_desc(KqFmt.q51)
    kq_slice_check(m, ti, ggml_type_name(GGML_TYPE_A4G32_CODES), src_off, expect_n, KQ_B32_ELEMS)
    if (eloff % KQ_B32_ELEMS != 0l) {
        panic("gguf: tensor '{name}' q51 plane offset {eloff} is not block-aligned")
    }
    let qoff = eloff / KQ_B32_ELEMS * d.qsb
    let soff = kq_soff(KqFmt.q51, eloff / KQ_B32_ELEMS)
    guard_dst(name, "quant plane", qoff, expect_n / KQ_B32_ELEMS * d.qsb, long_length(kq))
    guard_dst(name, "scale plane", soff, expect_n / KQ_B32_ELEMS * d.ssb, long_length(ks))
    var lossy = 0l
    var moved = 0.0
    var inscope runs <- gguf_runs_or_self(m, ti)
    var inscope slices <- gguf_run_slices(m, runs, src_off, expect_n)
    for (sl in slices) {
        let at = sl.slice_off / KQ_B32_ELEMS
        var codes = unsafe(addr(kq[qoff + at * d.qsb]))
        let got = a4g32_slice(m, srcbytes, sl, Q51Places(scales = unsafe(addr(ks[soff + at * d.ssb])), nibbles = codes, fifths = unsafe(codes + 16l), scale_step = d.ssb, code_step = d.qsb))
        lossy += got.lossy
        moved = max(moved, got.moved)
    }
    note_q51_rounding(lossy, moved)
}

//! superblocks [sb0, +nsb) of codes tensor `ti` under its block scales `si` into the nv4 planes at `kqp` / `ksp`
def private fp4_codes_units(m : GGUFMeta; srcbytes : array<uint8> | #; ti, si : int; var kqp, ksp : uint8?; sb0, nsb : int64) {
    with_tensor_view(m, srcbytes, ti) $(cbytes, cbase) {
        with_tensor_view(m, srcbytes, si) $(sbytes, sbase) {
            unsafe {
                let cp = addr<uint8 const?>(cbytes[cbase + sb0 * FP4_SB_CODES])
                let sp = addr<uint8 const?>(sbytes[sbase + sb0 * FP4_SB_SCALES])
                maybe_parallel_for(0, int(nsb), transcode_jobs(nsb, NV4_DISK_SB)) $(rb, re) {
                    unsafe {
                        var disk : uint8[int(NV4_DISK_SB)]
                        for (k in range64(int64(rb), int64(re))) {
                            fp4_disk_superblock(cp + k * FP4_SB_CODES, sp + k * FP4_SB_SCALES, addr(disk[0]))
                            kq_transcode_units(KqFmt.nv4, addr(disk[0]), kqp + k * NV4_QSB, ksp + k * NV4_SSB, 0l, 1l, NV4_DISK_SB, NV4_QSB, NV4_SSB)
                        }
                    }
                }
            }
        }
    }
}

[arch(at="../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-codes-apart")]
def private gguf_transcode_fp4(m : GGUFMeta; srcbytes : array<uint8> | #; ti : int; var kq : array<uint8>; var ks : array<uint8>; eloff, expect_n, src_off : int64) {
    let name = m.tensors[ti].name
    kq_slice_check(m, ti, ggml_type_name(GGML_TYPE_FP4_CODES), src_off, expect_n, KQ_SB_ELEMS)
    if (eloff % KQ_SB_ELEMS != 0l) {
        panic("gguf: tensor '{name}' nv4 plane offset {eloff} is not superblock-aligned")
    }
    let sb0 = eloff / KQ_SB_ELEMS
    let qoff = sb0 * NV4_QSB
    let soff = kq_soff(KqFmt.nv4, sb0)
    guard_dst(name, "quant plane", qoff, expect_n / KQ_SB_ELEMS * NV4_QSB, long_length(kq))
    guard_dst(name, "scale plane", soff, expect_n / KQ_SB_ELEMS * NV4_SSB, long_length(ks))
    var inscope runs <- gguf_runs_or_self(m, ti)
    var inscope slices <- gguf_run_slices(m, runs, src_off, expect_n)
    for (sl in slices) {
        let si = m.fp4_block_scales?[sl.run] ?? -1
        if (si < 0 || sl.run_off % KQ_SB_ELEMS != 0l || sl.count % KQ_SB_ELEMS != 0l) {
            panic("gguf: tensor '{m.tensors[sl.run].name}' (of '{name}') is no whole superblocks of FP4 codes under block scales")
        }
        let dst_sb = sl.slice_off / KQ_SB_ELEMS
        unsafe {
            fp4_codes_units(m, srcbytes, sl.run, si, addr(kq[qoff + dst_sb * NV4_QSB]), addr(ks[soff + dst_sb * NV4_SSB]),
                sl.run_off / KQ_SB_ELEMS, sl.count / KQ_SB_ELEMS)
        }
    }
}

//! superblocks [src_off, +expect_n) of FP4 codes tensor `ti` (its view `codes` at `cbase`) as f32, each through its disk blocks
def private fp4_codes_f32(m : GGUFMeta; srcbytes : array<uint8> | #; ti : int; codes : array<uint8> | #; cbase : int64;
                          var dst : array<float>; dst_off, expect_n, src_off : int64) {
    let si = m.fp4_block_scales?[ti] ?? -1
    if (si < 0 || src_off % KQ_SB_ELEMS != 0l || expect_n % KQ_SB_ELEMS != 0l) {
        panic("gguf: tensor '{m.tensors[ti].name}' FP4 slice [{src_off}, +{expect_n}) is no whole superblocks under its block scales")
    }
    with_tensor_view(m, srcbytes, si) $(sbytes, sbase) {
        unsafe {
            var disk : uint8[int(NV4_DISK_SB)]
            for (k in range64(expect_n / KQ_SB_ELEMS)) {
                let sb = src_off / KQ_SB_ELEMS + k
                fp4_disk_superblock(addr<uint8 const?>(codes[cbase + sb * FP4_SB_CODES]), addr<uint8 const?>(sbytes[sbase + sb * FP4_SB_SCALES]), addr(disk[0]))
                nvfp4_blocks_f32(addr<uint8 const?>(disk[0]), addr(dst[dst_off + k * KQ_SB_ELEMS]), KQ_SB_ELEMS / NV4_BLOCK_ELEMS)
            }
        }
    }
}

//! the whole rows [src_off, +expect_n) of affine tensor `name` (its codes, `.scales` and `.biases`) into the format's planes
//! at element `eloff`: each row's code bytes verbatim, its (scale, bias) halves interleaved a pair a 64-group; a plane the meta
//! permutes (`GGUFRowPermute`) reads each logical row - and each column segment of it - off its stored place
[arch(at="../ARCHITECTURE_ENGINE_FORMATS_MLX.md#mlx-affine-planes")]
def gguf_transcode_mlx(m : GGUFMeta; srcbytes : array<uint8> | #; name : string; fmt : KqFmt; var kq : array<uint8>; var ks : array<uint8>; eloff, expect_n, src_off : int64) {
    let d = kq_desc(fmt)
    let ti = gguf_find_tensor(m, name)
    let base = ends_with(name, ".weight") ? slice(name, 0, length(name) - length(".weight")) : name
    let si = gguf_find_tensor(m, "{base}.scales")
    let bi = gguf_find_tensor(m, "{base}.biases")
    if (ti < 0 || si < 0 || bi < 0 || m.tensors[ti].ggml_type != d.ggml_type) {
        panic("gguf: '{name}' is no {fmt} triplet (codes, .scales, .biases) of this meta")
    }
    let cols = m.tensors[ti].dims[0]
    if (cols % MLX_GROUP != 0l || src_off % cols != 0l || expect_n % cols != 0l || eloff % MLX_GROUP != 0l
            || src_off + expect_n > m.tensors[ti].n_elem) {
        panic("gguf: affine '{name}' slice [{src_off}, +{expect_n}) at plane element {eloff} is not whole {cols}-wide rows of the tensor at a group-aligned plane offset")
    }
    let rows = expect_n / cols
    let row0 = src_off / cols
    let qrow = cols / KQ_B32_ELEMS * d.qsb
    let groups = cols / MLX_GROUP
    let qoff = eloff / KQ_B32_ELEMS * d.qsb
    let soff = eloff / KQ_B32_ELEMS * d.ssb
    guard_dst(name, "quant plane", qoff, rows * qrow, long_length(kq))
    guard_dst(name, "scale plane", soff, rows * groups * MLX_PAIR_BYTES, long_length(ks))
    var inscope pm <- gguf_permute_of(m, name, cols, MLX_GROUP)
    let seg = pm.seg
    let nseg = cols / seg
    let segq = seg / KQ_B32_ELEMS * d.qsb
    let segg = seg / MLX_GROUP
    let nprows = long_length(pm.rows)
    let prp = nprows > 0l ? unsafe(addr<int64 const?>(pm.rows[0])) : null
    let psp = seg != cols ? unsafe(addr<int64 const?>(pm.segs[0])) : null
    with_tensor_view(m, srcbytes, ti) $(wbytes, wbase) {
        with_tensor_view(m, srcbytes, si) $(sbytes, sbase) {
            with_tensor_view(m, srcbytes, bi) $(bbytes, bbase) {
                unsafe {
                    let wp = addr<uint8 const?>(wbytes[wbase])
                    let sp = addr<uint8 const?>(sbytes[sbase])
                    let bp = addr<uint8 const?>(bbytes[bbase])
                    var kqp = addr(kq[qoff])
                    var ksp = addr(ks[soff])
                    maybe_parallel_for(0, int(rows), transcode_jobs(rows, qrow)) $(rb, re) {
                        unsafe {
                            for (r in range64(int64(rb), int64(re))) {
                                let lr = row0 + r
                                let sr = lr < nprows ? prp[lr] : lr
                                for (s in range64(nseg)) {
                                    let ss = psp != null ? psp[s] : s
                                    memcpy(kqp + r * qrow + s * segq, wp + sr * qrow + ss * segq, segq)
                                    var pd = ksp + (r * groups + s * segg) * MLX_PAIR_BYTES
                                    let gs = (sr * groups + ss * segg) * 2l
                                    for (g in range64(segg)) {
                                        pd[g * MLX_PAIR_BYTES] = sp[gs + g * 2l]
                                        pd[g * MLX_PAIR_BYTES + 1l] = sp[gs + g * 2l + 1l]
                                        pd[g * MLX_PAIR_BYTES + 2l] = bp[gs + g * 2l]
                                        pd[g * MLX_PAIR_BYTES + 3l] = bp[gs + g * 2l + 1l]
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

//! `gguf_transcode_kq` into the planes at BYTE offsets `qoff` / `soff` - the form a plane that holds several formats takes,
//! where one element offset cannot address both planes.
def gguf_transcode_kq_at(m : GGUFMeta; srcbytes : array<uint8> | #; name : string; fmt : KqFmt; var kq : array<uint8>; var ks : array<uint8>; qoff, soff, expect_n : int64) {
    let d = kq_desc(fmt)
    let ti = kq_transcode_check(m, name, d.ggml_type, ggml_type_name(d.ggml_type), 0l, expect_n, kq_group_elems(fmt))
    let ng = expect_n / kq_group_elems(fmt)
    if (ng <= 0l) {
        return
    }
    if (qoff % (d.qsb * d.sgroup) != 0l || soff % d.ssb != 0l) {
        panic("gguf: tensor '{name}' {fmt} plane offsets {qoff} / {soff} are not on the format's group stride ({d.qsb * d.sgroup} / {d.ssb})")
    }
    transcode_kq_units(m, srcbytes, name, fmt, ti, kq, ks, qoff, soff, ng, 0l)
}

//! the `ng` disk blocks of tensor `ti` from element `src_off` - each one scale group: `sgroup` stride units under one scale
//! unit - into the planes at byte offsets `qoff` / `soff`, threaded over blocks
def private transcode_kq_units(m : GGUFMeta; srcbytes : array<uint8> | #; name : string; fmt : KqFmt; ti : int; var kq : array<uint8>; var ks : array<uint8>; qoff, soff, ng, src_off : int64) {
    let d = kq_desc(fmt)
    let disk = d.disk_bytes
    let qgb = d.qsb * d.sgroup
    let ssb = d.ssb
    guard_dst(name, "quant plane", qoff, ng * qgb, long_length(kq))
    guard_dst(name, "scale plane", soff, ng * ssb, long_length(ks))
    with_tensor_view(m, srcbytes, ti) $(bytes, tbase) {
        unsafe {
            let srcp = addr<uint8 const?>(bytes[tbase + (src_off / kq_group_elems(fmt)) * disk])
            var kqp = addr(kq[qoff])
            var ksp = addr(ks[soff])
            maybe_parallel_for(0, int(ng), transcode_jobs(ng, disk)) $(rb, re) {
                kq_transcode_units(fmt, srcp, kqp, ksp, int64(rb), int64(re), disk, qgb, ssb)
            }
        }
    }
}

//! The kq format tag of a superblock i-quant / Q2_K / Q3_K GGML type (q8 = not one of them).
def gguf_kq_fmt_of_type(gtype : int) : KqFmt {   // nolint:STYLE037 - one arm per ggml type, the honest shape
    if (gtype == GGML_TYPE_IQ4_XS) return KqFmt.iq4xs
    if (gtype == GGML_TYPE_Q3_K) return KqFmt.k3
    if (gtype == GGML_TYPE_IQ3_S) return KqFmt.iq3s
    if (gtype == GGML_TYPE_IQ3_XXS) return KqFmt.iq3xxs
    if (gtype == GGML_TYPE_IQ4_NL) return KqFmt.iq4nl
    if (gtype == GGML_TYPE_Q2_K) return KqFmt.k2
    if (gtype == GGML_TYPE_IQ2_S) return KqFmt.iq2s
    if (gtype == GGML_TYPE_IQ2_XS) return KqFmt.iq2xs
    if (gtype == GGML_TYPE_IQ2_XXS) return KqFmt.iq2xxs
    if (gtype == GGML_TYPE_NVFP4 || gtype == GGML_TYPE_FP4_CODES) return KqFmt.nv4
    if (gtype == GGML_TYPE_A4G32_CODES) return KqFmt.q51
    if (gtype == GGML_TYPE_TQ2_0) return KqFmt.tq2
    if (gtype == GGML_TYPE_TQ1_0) return KqFmt.tq1
    if (gtype == GGML_TYPE_MLX4) return KqFmt.mlx4
    if (gtype == GGML_TYPE_MLX8) return KqFmt.mlx8
    if (gtype == GGML_TYPE_MLX4B) return KqFmt.mlx4b
    if (gtype == GGML_TYPE_MLX8B) return KqFmt.mlx8b
    if (gtype == GGML_TYPE_MLX6B) return KqFmt.mlx6b
    if (gtype == GGML_TYPE_Q2_0) return KqFmt.q20
    if (gtype == GGML_TYPE_Q1_0) return KqFmt.q10
    if (gtype == GGML_TYPE_IQ1_S) return KqFmt.iq1s
    if (gtype == GGML_TYPE_IQ1_M) return KqFmt.iq1m
    return KqFmt.q8
}

//! tensor `name`'s row permute over its `cols`-wide rows (`GGUFRowPermute`); empty lists and `seg` = `cols` where it has none
struct private GgufPermute {
    rows : array<int64>
    segs : array<int64>
    seg : int64
}

//! `group`: the elements a column segment must tile in whole
def private gguf_permute_of(m : GGUFMeta; name : string; cols, group : int64) : GgufPermute {
    var out = GgufPermute(seg = cols)
    get(m.permutes, name) $(p) {
        out.rows := p.rows
        out.segs := p.segs
        out.seg = p.seg_cols > 0l ? p.seg_cols : cols
    }
    if (cols % out.seg != 0l || out.seg % group != 0l || (out.seg != cols && long_length(out.segs) != cols / out.seg)) {
        panic("gguf: '{name}' column segment {out.seg} does not tile its {cols}-wide rows in whole groups of {group}")
    }
    return <- out
}

//! elements [src_off, +n) of a float tensor's bytes (`bytes` from `base`, type `gtype`) as f32 at dst[dst_off..); `scale`: of an F8_E4M3 one's values
def private gguf_floats_f32(bytes : array<uint8> | #; base : int64; gtype : int; var dst : array<float>; dst_off, n, src_off : int64; scale : float) {
    if (gtype == GGML_TYPE_F32) {
        unsafe {   // raw copy, threaded in u64 words (+ one odd-float tail)
            let sp = addr<uint64 const?>(bytes[base + src_off * 4l])
            var dp = addr<uint64?>(dst[dst_off])
            let nw = n / 2l
            maybe_parallel_for(0, int(nw), transcode_jobs(n, 4l)) $(rb, re) {
                unsafe {
                    for (i in range64(int64(rb), int64(re))) {
                        dp[i] = sp[i]
                    }
                }
            }
            if (n % 2l != 0l) {
                let spf = addr<float const?>(bytes[base + src_off * 4l])
                var dpf = addr(dst[dst_off])
                dpf[n - 1l] = spf[n - 1l]
            }
        }
    } elif (gtype == GGML_TYPE_F16) {
        unsafe {   // threaded 32-aligned chunks through the tuned cvt kernel (+ scalar tail)
            let sp = addr<uint16 const?>(bytes[base + src_off * 2l])
            var dp = addr(dst[dst_off])
            let ng = n / 32l
            maybe_parallel_for(0, int(ng), transcode_jobs(n, 2l)) $(rb, re) {
                unsafe {
                    cvt_f16_to_f32(dp + int64(rb) * 32l, sp + int64(rb) * 32l, (int64(re) - int64(rb)) * 32l)
                }
            }
            for (i in range64(ng * 32l, n)) {
                dp[i] = f16_to_f32(uint(sp[i]))
            }
        }
    } elif (gtype == GGML_TYPE_F8_E4M3) {
        unsafe {
            let sp = addr<uint8 const?>(bytes[base + src_off])
            var dp = addr(dst[dst_off])
            maybe_parallel_for(0, int((n + 4095l) / 4096l), transcode_jobs(n, 1l)) $(rb, re) {
                unsafe {
                    for (i in range64(int64(rb) * 4096l, min(int64(re) * 4096l, n))) {
                        dp[i] = f8_e4m3_f32(uint(sp[i])) * scale
                    }
                }
            }
        }
    } else {
        unsafe {
            widen_bf16(addr(dst[dst_off]), addr<uint16 const?>(bytes[base + src_off * 2l]), n)
        }
    }
}

//! float tensor `ti`'s whole rows [src_off, +expect_n) as f32 in its `GGUFRowPermute` order - the reorder `gguf_transcode_mlx` gives a triplet
def private gguf_read_f32_permuted(m : GGUFMeta; srcbytes : array<uint8> | #; ti : int; var dst : array<float>; dst_off, expect_n, src_off : int64) {
    let name = m.tensors[ti].name
    let cols = m.tensors[ti].dims[0]
    if (src_off % cols != 0l || expect_n % cols != 0l) {
        panic("gguf: float '{name}' slice [{src_off}, +{expect_n}) is not whole {cols}-wide rows")
    }
    var inscope pm <- gguf_permute_of(m, name, cols, 1l)
    guard_dst(name, "f32 dst", dst_off, expect_n, long_length(dst))
    let nprows = long_length(pm.rows)
    let scale = m.fp8_scales?[ti] ?? 1.0
    with_tensor_view(m, srcbytes, ti) $(bytes, base) {
        for (r in range64(expect_n / cols)) {
            let lr = src_off / cols + r
            let sr = lr < nprows ? pm.rows[lr] : lr
            for (sg in range64(cols / pm.seg)) {
                let ss = pm.seg != cols ? pm.segs[sg] : sg
                gguf_floats_f32(bytes, base, m.tensors[ti].ggml_type, dst, dst_off + r * cols + sg * pm.seg, pm.seg, sr * cols + ss * pm.seg, scale)
            }
        }
    }
}

//! Decode tensor `name` into dst[dst_off ..] as fp32 from any on-disk type the native tier reads.
//! Panics if the tensor is missing, its element count differs, or its type has no decoder here.
def gguf_read_tensor_f32(m : GGUFMeta; srcbytes : array<uint8> | #; name : string; var dst : array<float>; dst_off, expect_n : int64; src_off : int64 = 0l) {   // nolint:STYLE038 — one arm per on-disk upstream type; each arm is a self-contained decode kernel
    let ti = gguf_find_tensor(m, name)
    if (ti < 0) {
        panic("gguf: tensor '{name}' not found")
    }
    let nelem = m.tensors[ti].n_elem
    // src_off (element offset into the tensor) reads a sub-range — used to split fused qkv / gate_up
    // tensors (Phi3). For quantized types it must be 32-aligned so it lands on a block boundary
    // (256-aligned for the K-quant superblock types — those arms check).
    if (src_off + expect_n > nelem) {
        panic("gguf: tensor '{name}' slice [{src_off}, {src_off + expect_n}) exceeds {nelem} elems")
    }
    var inscope runs <- gguf_runs_of(m, name)
    if (!empty(runs)) {
        var inscope slices <- gguf_run_slices(m, runs, src_off, expect_n)
        for (sl in slices) {
            gguf_read_tensor_f32(m, srcbytes, m.tensors[sl.run].name, dst, dst_off + sl.slice_off, sl.count, sl.run_off)
        }
        return
    }
    let gtype = m.tensors[ti].ggml_type
    if (key_exists(m.permutes, name)) {
        if (!ggml_float_type(gtype)) {
            panic("gguf: tensor '{name}' ({ggml_type_name(gtype)}) is stored in another row order (a snapshot's grouped heads) - the loader reorders an affine triplet in its transcode and a float plane in its f32 read, no other type")
        }
        gguf_read_f32_permuted(m, srcbytes, ti, dst, dst_off, expect_n, src_off)
        return
    }
    guard_dst(name, "f32 dst", dst_off, expect_n, long_length(dst))
    with_tensor_view(m, srcbytes, ti) $(bytes, base) {   // nolint:STYLE037 — the upstream-type ladder; the arms share only the borrowed view
    if (ggml_float_type(gtype)) {
        gguf_floats_f32(bytes, base, gtype, dst, dst_off, expect_n, src_off, m.fp8_scales?[ti] ?? 1.0)
    } elif (gtype == GGML_TYPE_Q8_0) {
        // block of 32: fp16 scale d (2 bytes) + 32 int8 quants; x[i] = q[i] * d
        let nb = expect_n / 32l
        var bo = base + (src_off / 32l) * 34l
        for (blk in range64(nb)) {
            let d = f16_to_f32(rd_u16(bytes, bo))
            bo += 2l
            for (k in range64(32l)) {
                let u = int(bytes[bo + k])
                let q = u < 128 ? u : u - 256
                dst[dst_off + blk * 32l + k] = float(q) * d
            }
            bo += 32l
        }
    } elif (gtype == GGML_TYPE_Q4_0) {
        // block of 32: fp16 scale d (2 bytes) + 16 bytes (split-half nibbles); x = (nibble - 8) * d
        let nb = expect_n / 32l
        var bo = base + (src_off / 32l) * 18l
        for (blk in range64(nb)) {
            let d = f16_to_f32(rd_u16(bytes, bo))
            bo += 2l
            for (k in range64(16l)) {
                let b = int(bytes[bo + k])
                dst[dst_off + blk * 32l + k] = float((b & 15) - 8) * d
                dst[dst_off + blk * 32l + k + 16l] = float((b >> 4) - 8) * d
            }
            bo += 16l
        }
    } elif (gtype == GGML_TYPE_NVFP4) {
        if (src_off % NV4_BLOCK_ELEMS != 0l || expect_n % NV4_BLOCK_ELEMS != 0l) {
            panic("gguf: tensor '{name}' NVFP4 slice [{src_off}, +{expect_n}) is not block-aligned")
        }
        unsafe {
            nvfp4_blocks_f32(addr<uint8 const?>(bytes[base + src_off / NV4_BLOCK_ELEMS * NV4_BLOCK_BYTES]), addr(dst[dst_off]), expect_n / NV4_BLOCK_ELEMS)
        }
    } elif (gtype == GGML_TYPE_FP4_CODES) {
        fp4_codes_f32(m, srcbytes, ti, bytes, base, dst, dst_off, expect_n, src_off)
    } elif (gtype == GGML_TYPE_Q5_0) {
        // block of 32: fp16 scale d (2 bytes) + 4 bytes of high bits + 16 bytes (split-half
        // nibbles); x = ((nibble | high_bit << 4) - 16) * d
        if (src_off % 32l != 0l || expect_n % 32l != 0l) {
            panic("gguf: tensor '{name}' Q5_0 slice [{src_off}, +{expect_n}) is not block-aligned")
        }
        let nb = expect_n / 32l
        var bo = base + (src_off / 32l) * 22l
        for (blk in range64(nb)) {
            let d = f16_to_f32(rd_u16(bytes, bo))
            let qh = rd_u32(bytes, bo + 2l)
            bo += 6l
            for (k in range64(16l)) {
                let b = int(bytes[bo + k])
                let h0 = (int(qh >> uint(k)) & 1) << 4
                let h1 = (int(qh >> uint(k + 16l)) & 1) << 4
                dst[dst_off + blk * 32l + k] = float(((b & 15) | h0) - 16) * d
                dst[dst_off + blk * 32l + k + 16l] = float(((b >> 4) | h1) - 16) * d
            }
            bo += 16l
        }
    } elif (gtype == GGML_TYPE_Q5_1) {
        // block of 32: fp16 d + fp16 min m (4 bytes) + 4 bytes of high bits + 16 bytes (split-half
        // nibbles); x = (nibble | high_bit << 4) * d + m — the min carries the offset, q is unsigned
        if (src_off % 32l != 0l || expect_n % 32l != 0l) {
            panic("gguf: tensor '{name}' Q5_1 slice [{src_off}, +{expect_n}) is not block-aligned")
        }
        let nb = expect_n / 32l
        var bo = base + (src_off / 32l) * 24l
        for (blk in range64(nb)) {
            let d = f16_to_f32(rd_u16(bytes, bo))
            let mn = f16_to_f32(rd_u16(bytes, bo + 2l))
            let qh = rd_u32(bytes, bo + 4l)
            bo += 8l
            for (k in range64(16l)) {
                let b = int(bytes[bo + k])
                let h0 = (int(qh >> uint(k)) & 1) << 4
                let h1 = (int(qh >> uint(k + 16l)) & 1) << 4
                dst[dst_off + blk * 32l + k] = float((b & 15) | h0) * d + mn
                dst[dst_off + blk * 32l + k + 16l] = float((b >> 4) | h1) * d + mn
            }
            bo += 16l
        }
    } elif (gtype == GGML_TYPE_Q4_K || gtype == GGML_TYPE_Q5_K || gtype == GGML_TYPE_Q6_K) {
        if (src_off % 256l != 0l || expect_n % 256l != 0l) {
            panic("gguf: tensor '{name}' K-quant slice [{src_off}, +{expect_n}) is not superblock-aligned")
        }
        // threaded superblock dequant: each worker gets a temp view over ITS chunk of the disk
        // slice + dst and drives the exact per-superblock helper — bit-identical to the serial loop
        let sbb = gtype == GGML_TYPE_Q4_K ? 144l : (gtype == GGML_TYPE_Q5_K ? 176l : 210l)
        let nb = expect_n / 256l
        if (nb > 0l) {
            unsafe {
                let sp = addr<uint8 const?>(bytes[base + (src_off / 256l) * sbb])
                var dp = addr(dst[dst_off])
                maybe_parallel_for(0, int(nb), transcode_jobs(nb, sbb)) $(rb, re) {
                    unsafe {
                        for (blk in range64(int64(rb), int64(re))) {
                            if (sbb == 144l) {
                                dequant_q4k_superblock_p(sp, blk * sbb, dp, blk * 256l)
                            } elif (sbb == 176l) {
                                dequant_q5k_superblock_p(sp, blk * sbb, dp, blk * 256l)
                            } else {
                                dequant_q6k_superblock_p(sp, blk * sbb, dp, blk * 256l)
                            }
                        }
                    }
                }
            }
        }
    } elif (gtype == GGML_TYPE_IQ4_NL
            && (src_off % KQ_SB_ELEMS != 0l || expect_n % KQ_SB_ELEMS != 0l)) {
        // a slice off the superblock lattice: the per-32 iq4nl32 form's two steps a 32-block, value for value
        if (src_off % KQ_B32_ELEMS != 0l || expect_n % KQ_B32_ELEMS != 0l) {
            panic("gguf: tensor '{name}' IQ4_NL slice [{src_off}, +{expect_n}) is not 32-block-aligned")
        }
        let bb = kq_desc(KqFmt.iq4nl32).disk_bytes
        let blk0 = src_off / KQ_B32_ELEMS
        var kq, ks : array<uint8>
        kq |> resize(int(IQ4NL32_QB))
        ks |> resize(int(IQ4NL32_SB))
        for (blk in range64(expect_n / KQ_B32_ELEMS)) {
            unsafe {
                let src = addr<uint8 const?>(bytes[base + (blk0 + blk) * bb])
                kq_transcode_p(src, addr(kq[0]), addr(ks[0]), KqTag_iq4nl32())
            }
            dequant_iq4nl32_plane_block(kq, 0l, ks, 0l, dst, dst_off + blk * KQ_B32_ELEMS)
        }
        delete kq
        delete ks
    } elif (mlx_affine_bits(gtype) > 0l) {
        //! whole affine rows: the member's own transcode into scratch planes, then its block dequant
        let fmt = gguf_kq_fmt_of_type(gtype)
        let nb = expect_n / KQ_B32_ELEMS
        var @exact_size kq : array<uint8>
        var @exact_size ks : array<uint8>
        kq |> reserve_resize(nb * kq_qsb(fmt))
        ks |> reserve_resize(kq_sbytes(fmt, nb))
        gguf_transcode_mlx(m, srcbytes, name, fmt, kq, ks, 0l, expect_n, src_off)
        for (bi in range64(nb)) {
            dequant_b32_plane_block(fmt, kq, ks, bi, dst, dst_off + bi * KQ_B32_ELEMS)
        }
        delete kq
        delete ks
    } elif (kq_sgroup(gguf_kq_fmt_of_type(gtype)) > 1l) {
        // a grouped per-32 member: each disk block through one-group scratch planes, the native load's two steps value for value
        let fmt = gguf_kq_fmt_of_type(gtype)
        let ge = kq_group_elems(fmt)
        if (src_off % ge != 0l || expect_n % ge != 0l) {
            panic("gguf: tensor '{name}' {ggml_type_name(gtype)} slice [{src_off}, +{expect_n}) is not {ge}-weight group-aligned")
        }
        let gb = kq_desc(fmt).disk_bytes
        let sg = kq_sgroup(fmt)
        var @exact_size kq : array<uint8>
        var @exact_size ks : array<uint8>
        kq |> reserve_resize(sg * kq_qsb(fmt))
        ks |> reserve_resize(kq_sbytes(fmt, sg))
        for (g in range64(expect_n / ge)) {
            kq_transcode_superblock(fmt, bytes, base + (src_off / ge + g) * gb, kq, 0l, ks, 0l)
            for (j in range64(sg)) {
                dequant_b32_plane_block(fmt, kq, ks, j, dst, dst_off + g * ge + j * KQ_B32_ELEMS)
            }
        }
        delete kq
        delete ks
    } elif (gguf_kq_fmt_of_type(gtype) != KqFmt.q8) {
        // transcode one superblock into scratch planes + its plane dequant: the native load's own two steps, value for value
        if (src_off % 256l != 0l || expect_n % 256l != 0l) {
            panic("gguf: tensor '{name}' superblock slice [{src_off}, +{expect_n}) is not superblock-aligned")
        }
        let sbb = ggml_type_bytes(gtype, 256l)
        let fmt = gguf_kq_fmt_of_type(gtype)
        var kq, ks : array<uint8>
        kq |> resize(int(kq_qsb(fmt)))
        ks |> resize(int(kq_ssb(fmt)))
        let nb = expect_n / 256l
        for (blk in range64(nb)) {
            let bo = base + (src_off / 256l
+ blk) * sbb
            kq_transcode_superblock(fmt, bytes, bo, kq, 0l, ks, 0l)
            dequant_kq_plane_sb(fmt, kq, ks, 0l, false, dst, dst_off + blk * 256l)
        }
        delete kq
        delete ks
    } elif (gtype == GGML_TYPE_MXFP4) {
        // block of 32: 1 E8M0 scale byte + 16 nibble bytes (low nibbles = elems 0..15, high = 16..31);
        // x = e2m1[nibble] * scale — both sides carry the ×2/÷2 on-disk convention (see MXFP4_KVALUES)
        let nb = expect_n / 32l
        var bo = base + (src_off / 32l) * 17l
        for (blk in range64(nb)) {
            let d = e8m0_half(uint(bytes[bo]))
            bo++
            for (k in range64(16l)) {
                let b = int(bytes[bo + k])
                dst[dst_off + blk * 32l + k] = MXFP4_KVALUES[b & 15] * d
                dst[dst_off + blk * 32l + k + 16l] = MXFP4_KVALUES[b >> 4] * d
            }
            bo += 16l
        }
    } else {
        panic("gguf: tensor '{name}' type {gtype} not supported (have F32/F16/BF16/Q8_0/Q4_0/Q5_0/Q5_1/Q4_K/Q5_K/Q6_K/MXFP4)")
    }
    }
}

//! Copy a BF16 tensor's raw halfwords into dst[dst_off..] — no fp32 expand (read kernels widen
//! in-loop by the exact bit shift). Requires the tensor to be BF16 on disk (check gguf_tensor_type).
def gguf_transcode_bf16(m : GGUFMeta; srcbytes : array<uint8> | #; name : string; var dst : array<uint16>; dst_off, expect_n : int64) {
    let ti = kq_transcode_check(m, name, GGML_TYPE_BF16, "BF16", 0l, expect_n, 1l)
    if (expect_n != m.tensors[ti].n_elem) {
        panic("gguf: tensor '{name}' has {m.tensors[ti].n_elem} elems, expected {expect_n}")
    }
    with_tensor_view(m, srcbytes, ti) $(bytes, base) {
        unsafe {
            let src = temp_array(addr<uint16?>(bytes[base]), expect_n, type<uint16>)
            for (i in range64(expect_n)) {
                dst[dst_off + i] = src[i]
            }
        }
    }
}

//! the first `rows` rows of tensor `name` (rows of `n`, any type `gguf_read_tensor_f32` decodes) as f16 halves into `dst` from
//! element `at`, saturated at the half range, read a row band at a time so no f32 copy of the whole tensor is held; a tensor
//! short of the rows panics by name
[mint_only(description = "this converts the first rows of a tensor of any decodable type into f16 halves")]
def gguf_read_tensor_f16_rows_into(m : GGUFMeta; srcbytes : array<uint8> | #; name : string; rows, n : int64; var dst : array<uint16>; at : int64) {
    let ti = gguf_find_tensor(m, name)
    let have = ti < 0 ? -1l : m.tensors[ti].n_elem
    if (have < rows * n) {
        panic("gguf: tensor '{name}' holds {have} elements (-1: absent), short of [{rows} x {n}] - its f16 rows cannot be read")
    }
    let band = clamp((1l << 20l) / max(n, 1l), 1l, max(rows, 1l))
    var scratch : array<float>
    scratch |> reserve_resize(band * n)
    var r0 = 0l
    while (r0 < rows) {
        let nr = min(band, rows - r0)
        gguf_read_tensor_f32(m, srcbytes, name, scratch, 0l, nr * n, r0 * n)
        unsafe {
            cvt_f32_to_f16_sat(addr(dst[at + r0 * n]), addr<float const?>(scratch[0]), nr * n)
        }
        r0 += nr
    }
    delete scratch
}

//! tensor `name` ([rows x n] exactly) as f16 halves (`gguf_read_tensor_f16_rows_into`)
[mint_only(description = "this converts a tensor of any decodable type into f16 halves")]
def gguf_read_tensor_f16_rows(m : GGUFMeta; srcbytes : array<uint8> | #; name : string; rows, n : int64) : array<uint16> {
    let ti = gguf_find_tensor(m, name)
    let have = ti < 0 ? -1l : m.tensors[ti].n_elem
    if (have != rows * n) {
        panic("gguf: tensor '{name}' holds {have} elements (-1: absent), not [{rows} x {n}] - its f16 rows cannot be read")
    }
    var out : array<uint16>
    out |> reserve_resize(rows * n)
    gguf_read_tensor_f16_rows_into(m, srcbytes, name, rows, n, out, 0l)
    return <- out
}

//! tensor `ti`'s bytes handed to `sink` straight off the mapping (the right shard's), never copied: a streamed save's raw plane
def gguf_stream_tensor_raw(m : GGUFMeta; srcbytes : array<uint8> | #; ti : int; sink : block<(p : void?; nbytes : uint64) : void>) {
    gguf_stream_tensor(m, srcbytes, ti, true, sink)
}

//! `gguf_stream_tensor_raw` of a tensor its sink reads ahead as it takes it
[arch(at="../ARCHITECTURE_ENGINE_MEMORY.md#gguf-source-release")]
def gguf_stream_tensor_raw_no_read_ahead(m : GGUFMeta; srcbytes : array<uint8> | #; ti : int; sink : block<(p : void?; nbytes : uint64) : void>) {
    gguf_stream_tensor(m, srcbytes, ti, false, sink)
}

def private gguf_stream_tensor(m : GGUFMeta; srcbytes : array<uint8> | #; ti : int; read_ahead : bool;
                               sink : block<(p : void?; nbytes : uint64) : void>) {
    var inscope runs <- gguf_runs_or_self(m, ti)
    for (run in runs) {
        let nbytes = ggml_type_bytes(m.tensors[run].ggml_type, m.tensors[run].n_elem)
        with_tensor_view_as(m, srcbytes, run, read_ahead) $(bytes, base) {
            unsafe {
                invoke(sink, reinterpret<void?>(addr<uint8 const?>(bytes[base])), uint64(nbytes))
            }
        }
    }
}

//! Copy tensor `name`'s bytes VERBATIM into dst (resized to the tensor's disk size) - the gather-only tables
//! that stay in their block form (qwen4exp's n-gram hash table: rows too narrow for a superblock plane)
def gguf_read_tensor_raw(m : GGUFMeta; srcbytes : array<uint8> | #; name : string; var dst : array<uint8>) : int64 {
    let ti = gguf_find_tensor(m, name)
    if (ti < 0) {
        panic("gguf: tensor '{name}' not found")
    }
    let nbytes = ggml_type_bytes(m.tensors[ti].ggml_type, m.tensors[ti].n_elem)
    dst |> reserve_resize(nbytes)
    var at = 0l
    gguf_stream_tensor(m, srcbytes, ti, true) $(p, n) {
        let rbytes = int64(n)
        if (at + rbytes > nbytes) {
            panic("gguf: the runs of tensor '{name}' hold more than its {nbytes} bytes")
        }
        unsafe {
            let sp = reinterpret<uint8 const?>(p)
            var dp = addr(dst[at])
            let blk = 1l << 24l
            let nblk = int((rbytes + blk - 1l) / blk)
            maybe_parallel_for(0, nblk, transcode_jobs(rbytes, 1l)) $(rb, re) {
                unsafe {
                    for (b in range(rb, re)) {
                        let o = int64(b) * blk
                        memcpy(reinterpret<void?>(dp + o), reinterpret<void const?>(sp + o), min(blk, rbytes - o))
                    }
                }
            }
        }
        at += rbytes
    }
    return nbytes
}

//! The on-disk upstream type of tensor `name` (GGML_TYPE_*), or -1 if the tensor is absent. Lets a
//! caller pick the direct-transcode path when the disk type already matches the target precision.
def gguf_tensor_type(m : GGUFMeta; name : string) : int {
    let ti = gguf_find_tensor(m, name)
    return ti < 0 ? -1 : m.tensors[ti].ggml_type
}

//! tensor `name`'s first Q8_0 block as a byte offset into a single-file mapping, and its element count; (-1, 0) where the
//! tensor is absent, another type, or in a shard
def gguf_q8_0_at(m : GGUFMeta; name : string) : tuple<at : int64; n : int64> {
    let ti = gguf_find_tensor(m, name)
    return (at = -1l, n = 0l) if (ti < 0 || !empty(m.shard_base) || m.tensors[ti].ggml_type != GGML_TYPE_Q8_0)
    return (at = m.data_offset + m.tensors[ti].offset, n = m.tensors[ti].n_elem)
}

//! a q8 block's scale off its file halfword `h` into an f32 scale plane: widened
def q8_scale_store(var p : float?; h : uint) {
    unsafe(p[0]) = f16_to_f32(h)
}

//! a q8 block's scale off its file halfword `h` into a binary16 scale plane: the file's bits
def q8_scale_store(var p : uint16?; h : uint) {
    unsafe(p[0]) = uint16(h)
}

//! Transcode a Q8_0 tensor straight from disk into our Q8 layout — no fp32 round-trip. int8 quants
//! copy verbatim to qdst[qoff..]; per-block fp16 scale lands in sdst[soff..] (soff = qoff/32), widened to
//! f32 or as the file's halfword (`q8_scale_store`). Requires the tensor to be Q8_0 on disk.
[mint_only(description = "this converts a Q8_0 tensor's file blocks into the engine's quant and scale planes")]
def gguf_transcode_q8_0(m : GGUFMeta; srcbytes : array<uint8> | #; name : string; var qdst : array<int8>; var sdst : array<auto(ST)>; qoff, soff, expect_n : int64; src_off : int64 = 0l) {
    // src_off (32-aligned element offset) transcodes a sub-range — preserves the original Q8 blocks
    // when splitting a fused tensor (Phi3 attn_qkv / gate_up), so there's no lossy fp32 requantize
    let ti = kq_transcode_check(m, name, GGML_TYPE_Q8_0, "Q8_0", src_off, expect_n, 32l)
    let nb = expect_n / 32l
    if (nb <= 0l) {
        return
    }
    guard_dst(name, "q8 quant", qoff, nb * 32l, long_length(qdst))
    guard_dst(name, "q8 scale", soff, nb, long_length(sdst))
    with_tensor_view(m, srcbytes, ti) $(bytes, tbase) {
        let base = tbase + (src_off / 32l) * 34l
        unsafe {
            q8_0_blocks_split(addr<uint8 const?>(bytes[base]), nb, addr(qdst[qoff]), addr(sdst[soff]))
        }
    }
}

//! `nb` Q8_0 blocks as a file holds them at `srcp` (34 bytes: a halfword scale, 32 quants) split into the quants at `qdp` and
//! the scales at `sdp`, widened or as the file's halfword (`q8_scale_store`); blocks are disjoint, bit-exact at any lane count
[mint_only(description = "this converts Q8_0 file blocks into separate quant and scale planes")]
def q8_0_blocks_split(srcp : uint8 const?; nb : int64; var qdp : int8?; var sdp : auto(ST)?) {
    let njobs = is_job_que_available() ? int(clamp(nb / 32768l, 1l, 64l)) : 1
    maybe_parallel_for(0, int(nb), njobs) $(rb, re) {
        unsafe {
            for (blk in range64(int64(rb), int64(re))) {
                let bo = blk * 34l
                q8_scale_store(sdp + blk, uint(srcp[bo]) | (uint(srcp[bo + 1l]) << 8u))
                let s64 = reinterpret<uint64 const?>(srcp + bo + 2l)
                var d64 = reinterpret<uint64?>(qdp + blk * 32l)
                d64[0] = s64[0]
                d64[1] = s64[1]
                d64[2] = s64[2]
                d64[3] = s64[3]
            }
        }
    }
}

//! `n` elements of a ggml bin's Q8_0 tensor at byte `off` split as stored (`q8_0_blocks_split`) into `qdst[qoff..]` and
//! `sdst[soff..]`: the bin's own blocks, no value decoded
[mint_only(description = "this converts a ggml bin's Q8_0 blocks into separate quant and scale planes")]
def ggml_bin_split_q8_0(b : array<uint8> | #; off, n : int64; var qdst : array<int8>; var sdst : array<auto(ST)>; qoff, soff : int64) {
    let nb = n / 32l
    return if (nb == 0l)
    if (n % 32l != 0l || off < 0l || off + nb * 34l > long_length(b) || qoff < 0l || qoff + n > long_length(qdst)
            || soff < 0l || soff + nb > long_length(sdst)) {
        panic("ggml_bin_split_q8_0: {n} elements at byte {off} of {long_length(b)}, into quants {qoff} of {long_length(qdst)} and scales {soff} of {long_length(sdst)}")
    }
    unsafe {
        q8_0_blocks_split(addr<uint8 const?>(b[off]), nb, addr(qdst[qoff]), addr(sdst[soff]))
    }
}

//! `expect_n` elements of the Q8_0 tensor `name` from element `src_off` handed to `blk` as the file holds them: 34-byte blocks,
//! a halfword scale then 32 quants - the Metal blob's own form, served with no copy through a temp
def gguf_q8_0_blocks(m : GGUFMeta; srcbytes : array<uint8> | #; name : string; expect_n : int64; src_off : int64;
                     blk : block<(p : void?; nbytes : uint64) : void>) {
    let ti = kq_transcode_check(m, name, GGML_TYPE_Q8_0, "Q8_0", src_off, expect_n, 32l)
    with_tensor_view(m, srcbytes, ti) $(bytes, tbase) {
        unsafe {
            invoke(blk, addr<void?>(bytes[tbase + (src_off / 32l) * 34l]), uint64((expect_n / 32l) * 34l))
        }
    }
}

//! `expect_n` elements of the Q8_0 tensor `name` from element `src_off`, split into the plane pair a discrete home's q8
//! kernels read: a block's 32 quant bytes at `q[qoff + 32 * blk]`, its halfword scale's two bytes as the file holds them at
//! `s[2 * (sblk + blk)]`. No value is decoded: the image holds the file's own bits
[mint_only(description = "this converts a Q8_0 tensor's file blocks into a discrete home's quant and halfword scale planes")]
def gguf_split_q8_0(m : GGUFMeta; srcbytes : array<uint8> | #; name : string; var q : array<uint8>; var s : array<uint8>;
                    qoff, sblk, expect_n : int64; src_off : int64 = 0l) {
    let ti = kq_transcode_check(m, name, GGML_TYPE_Q8_0, "Q8_0", src_off, expect_n, 32l)
    let nb = expect_n / 32l
    return if (nb <= 0l)
    guard_dst(name, "q8 quant", qoff, nb * 32l, long_length(q))
    guard_dst(name, "q8 scale", sblk * 2l, nb * 2l, long_length(s))
    with_tensor_view(m, srcbytes, ti) $(bytes, tbase) {
        let base = tbase + (src_off / 32l) * 34l
        unsafe {
            let srcp = addr<uint8 const?>(bytes[base])
            var qdp = addr(q[qoff])
            var sdp = addr(s[sblk * 2l])
            let njobs = is_job_que_available() ? int(clamp(nb / 32768l, 1l, 64l)) : 1
            maybe_parallel_for(0, int(nb), njobs) $(rb, re) {
                unsafe {
                    for (blk in range64(int64(rb), int64(re))) {
                        let bo = blk * 34l
                        sdp[blk * 2l] = srcp[bo]
                        sdp[blk * 2l + 1l] = srcp[bo + 1l]
                        let s64 = reinterpret<uint64 const?>(srcp + bo + 2l)
                        var d64 = reinterpret<uint64?>(qdp + blk * 32l)
                        d64[0] = s64[0]
                        d64[1] = s64[1]
                        d64[2] = s64[2]
                        d64[3] = s64[3]
                    }
                }
            }
        }
    }
}

//! Transcode a Q5_0 tensor straight from disk into our Q8 layout — exact, no fp32 round-trip: a
//! Q5_0 block is 32 5-bit ints q in [0,32) times one fp16 scale, so int8 = q - 16 with the same
//! scale is a bit-exact Q8 representation. qoff is the weight-element offset, soff = qoff / 32.
def gguf_transcode_q5_0_to_q8(m : GGUFMeta; srcbytes : array<uint8> | #; name : string; var qdst : array<int8>; var sdst : array<auto(ST)>; qoff, soff, expect_n : int64; src_off : int64 = 0l) {
    let ti = kq_transcode_check(m, name, GGML_TYPE_Q5_0, "Q5_0", src_off, expect_n, 32l)
    let nb = expect_n / 32l
    if (nb <= 0l) {
        return
    }
    guard_dst(name, "q8 quant", qoff, nb * 32l, long_length(qdst))
    guard_dst(name, "q8 scale", soff, nb, long_length(sdst))
    // threaded like the Q8_0 transcode: blocks are disjoint — bit-exact at any lane count
    with_tensor_view(m, srcbytes, ti) $(bytes, tbase) {
        let base = tbase + (src_off / 32l) * 22l
        unsafe {
            let srcp = addr<uint8 const?>(bytes[base])
            var qdp = addr(qdst[qoff])
            var sdp = addr(sdst[soff])
            let njobs = is_job_que_available() ? int(clamp(nb / 32768l, 1l, 64l)) : 1
            maybe_parallel_for(0, int(nb), njobs) $(rb, re) {
                unsafe {
                    for (blk in range64(int64(rb), int64(re))) {
                        let bo = blk * 22l
                        q8_scale_store(sdp + blk, uint(srcp[bo]) | (uint(srcp[bo + 1l]) << 8u))
                        let qh = uint(srcp[bo + 2l]) | (uint(srcp[bo + 3l]) << 8u) | (uint(srcp[bo + 4l]) << 16u) | (uint(srcp[bo + 5l]) << 24u)
                        for (k in range64(16l)) {
                            let b = int(srcp[bo + 6l + k])
                            let h0 = (int(qh >> uint(k)) & 1) << 4
                            let h1 = (int(qh >> uint(k + 16l)) & 1) << 4
                            qdp[blk * 32l + k] = int8(((b & 15) | h0) - 16)
                            qdp[blk * 32l + k + 16l] = int8(((b >> 4) | h1) - 16)
                        }
                    }
                }
            }
        }
    }
}

//! Transcode an MXFP4 tensor straight from disk into split native planes — RAW bits, no dequant
//! round-trip: 16 packed-nibble bytes/32-block verbatim to ndst[noff_bytes..] (=offset/2), 1 RAW
//! E8M0 scale byte to edst[eoff..] (=offset/32). Exact vs the old dequant->requantize-to-Q8 path.
def gguf_transcode_mx4(m : GGUFMeta; srcbytes : array<uint8> | #; name : string; var ndst : array<uint8>; var edst : array<uint8>; noff_bytes, eoff, expect_n : int64; src_off : int64 = 0l) {
    let ti = kq_transcode_check(m, name, GGML_TYPE_MXFP4, "MXFP4", src_off, expect_n, 32l)
    let nb = expect_n / 32l
    with_tensor_view(m, srcbytes, ti) $(bytes, tbase) {
        var bo = tbase + (src_off / 32l) * 17l
        for (blk in range64(nb)) {
            edst[eoff + blk] = bytes[bo]
            bo++
            for (j in range64(16l)) {
                ndst[noff_bytes + blk * 16l + j] = bytes[bo + j]
            }
            bo += 16l
        }
    }
}
