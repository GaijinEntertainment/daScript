options gen2
options _dasllama_internal = true

module _made_llama shared public

require dastest/testing_boost public
require dasllama/dasllama_gguf
require llama/llama_file public
require daslib/fio
require math

// A one-layer Llama's file made up of zero weights, and what can be wrong with it, one thing at a time.

let DIM = 32l
let ROPE = 8l               // DIM / two heads / 2

//! what the made file says of itself
struct MadeKeys {
    arch : string = "llama"
    heads : int64 = 2l
    kv_heads : int64 = 2l
    head : int64 = 0l               //!< 0 = the key is left out
    rope : int64 = 0l               //!< the same
    scaling : string                //!< the same
    without : string                //!< a key left out
}

struct MadeTensor {
    name : string
    dims : array<int64>
    kind : int
    off : int64
    values : array<float>           //!< of an F32 one; none = zeros
}

//! a one-layer Llama of zero weights, its rope factors last
def made_tensors : array<MadeTensor> {
    var all : array<MadeTensor>
    var at = 0l
    let square = fixed_array("attn_q", "attn_k", "attn_v", "attn_output", "ffn_gate", "ffn_up", "ffn_down")
    var names <- [for (s in square); "blk.0.{s}.weight"]
    names |> push("token_embd.weight")
    all |> reserve(12)
    for (n in names) {
        all |> emplace(MadeTensor(name = n, dims <- [DIM, DIM], kind = GGML_TYPE_Q8_0, off = at))
        at += (ggml_type_bytes(GGML_TYPE_Q8_0, DIM * DIM) + 31l) / 32l * 32l
    }
    for (n in ["blk.0.attn_norm.weight", "blk.0.ffn_norm.weight", "output_norm.weight"]) {
        all |> emplace(MadeTensor(name = n, dims <- [DIM], kind = GGML_TYPE_F32, off = at))
        at += DIM * 4l
    }
    all |> emplace(MadeTensor(name = "rope_freqs.weight", dims <- [ROPE], kind = GGML_TYPE_F32, off = at))
    return <- all
}

//! the file these tensors make, `cut` bytes short
def write_file(t : T?; path : string; all : array<MadeTensor>; keys : MadeKeys; cut : int64 = 0l) {
    var inscope kv : array<uint8>
    var n = 1ul
    gguf_kv_str(kv, "general.architecture", keys.arch)
    for (key, v in ["block_count", "embedding_length", "feed_forward_length", "attention.head_count", "attention.head_count_kv", "context_length",
            "attention.key_length", "rope.dimension_count"], [1l, DIM, DIM, keys.heads, keys.kv_heads, 64l, keys.head, keys.rope]) {
        continue if (v == 0l || key == keys.without)
        gguf_kv_u32(kv, "llama.{key}", uint64(v))
        n++
    }
    if (!empty(keys.scaling)) {
        gguf_kv_str(kv, "llama.rope.scaling.type", keys.scaling)
        n++
    }
    var inscope b : array<uint8>
    gguf_header(b, uint64(long_length(all)), n)
    b |> push_from(kv)
    var end = 0l
    for (x in all) {
        var inscope dims <- [for (d in x.dims); uint64(d)]
        gguf_tensor_info(b, x.name, dims, x.kind, uint64(x.off))
        var values = 1l
        for (d in x.dims) {
            values *= d
        }
        end = x.off >= 0l && x.off < 1000000l ? max(end, x.off + ggml_type_bytes(x.kind, values)) : end
    }
    gguf_pad_data(b)
    let data = long_length(b)
    b |> resize(data + end - cut)
    for (x in all) {
        if (!empty(x.values)) {
            unsafe {
                memcpy(addr(b[data + x.off]), addr(x.values[0]), long_length(x.values) * 4l)
            }
        }
    }
    fopen(path, "wb") $(f) {
        t |> equal(long_fwrite(f, b), long_length(b), "wrote the file")
    }
}
