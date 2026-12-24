options gen2
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_gguf
require llama/llama_file
require ?das_metal llama/llama_metal
require daslib/fio
require math
require strings

let private DIM = 32l
let private ROPE = 8l               // DIM / two heads / 2

//! what the made file says of itself
struct private MadeKeys {
    arch : string = "llama"
    heads : int64 = 2l
    kv_heads : int64 = 2l
    head : int64 = 0l               //!< 0 = the key is left out
    rope : int64 = 0l               //!< the same
    scaling : string                //!< the same
    without : string                //!< a key left out
}

struct private MadeTensor {
    name : string
    dims : array<int64>
    kind : int
    off : int64
    values : array<float>           //!< of an F32 one; none = zeros
}

//! a one-layer Llama of zero weights, its rope factors last
def private made_tensors : array<MadeTensor> {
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
def private write_file(t : T?; path : string; all : array<MadeTensor>; keys : MadeKeys; cut : int64 = 0l) {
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

//! what `open_llama` says of it
def private opened(t : T?; path : string; all : array<MadeTensor>; cut : int64 = 0l; keys : MadeKeys = MadeKeys()) : string {
    write_file(t, path, all, keys, cut)
    var inscope f <- open_llama(path, false)
    return clone_string(f.why)
}

[test(description = "A Llama file with a tensor past the end of what is mapped is refused naming the tensor, and the whole file is not")]
def test_llama_file_cut_short(t : T?) {
    var err = ""
    let dir_ = create_temp_directory("llama_file", err)
    t |> equal(err, "")
    let path = path_join(dir_, "made_llama.gguf")
    var inscope all <- made_tensors()
    t |> equal(opened(t, path, all), "", "control: the whole file")
    t |> success(find(opened(t, path, all, 1l), "rope_freqs.weight runs past") >= 0, "a byte short: the last tensor")
    t |> success(find(opened(t, path, all, ROPE * 4l + 1l), "output_norm.weight runs past") >= 0, "short of the tensor before it")
    for (off in [1000000l, -64l, 9223372036854775800l]) {
        var inscope moved := all
        moved[0].off = off
        t |> success(find(opened(t, path, moved), "blk.0.attn_q.weight runs past") >= 0, "a tensor at {off}")
    }
    var inscope short := all
    short[length(short) - 1].dims[0] = ROPE / 2l
    t |> success(find(opened(t, path, short), "rope_freqs.weight is not") >= 0, "rope factors of another head")
    rmdir_rec(dir_)
}

[test(description = "The rope's rows turn by each frequency over its factor where the file has factors, and by the frequency alone where it has none")]
def test_llama_file_rope(t : T?) {
    let path = path_join(test_temp_dir(), "made_rope.gguf")
    var inscope all <- made_tensors()
    let factors <- [1.0, 1.0, 1.5, 2.0, 4.0, 8.0, 16.0, 32.0]
    all[length(all) - 1].values := factors
    for (scaled in [true, false]) {
        if (!scaled) {
            all |> pop()
        }
        write_file(t, path, all, MadeKeys(scaling = scaled ? "llama3" : ""))
        var inscope f <- open_llama(path, false)
        t |> equal(f.why, "")
        var inscope cosines, sines : array<float>
        rope_rows(f, 64l, cosines, sines)
        var worst = 0.0
        for (at in [1l, 60l]) {
            for (j in range64(ROPE)) {
                let angle = double(at) / (pow(10000.0lf, double(j) / double(ROPE)) * (scaled ? double(factors[j]) : 1.0lf))
                worst = max(worst, max(abs(cosines[at * ROPE + j] - float(cos(angle))), abs(sines[at * ROPE + j] - float(sin(angle)))))
            }
        }
        t |> success(worst < 1.0e-4, "{scaled ? "with" : "without"} factors: off by {worst}")
        unmap(f.weights)
    }
}

[test(description = "A file of another architecture, without a key, with a rope or a tensor nobody runs, or with heads no kernel takes is refused for that")]
def test_llama_file_refused(t : T?) {
    let path = path_join(test_temp_dir(), "made_refused.gguf")
    var inscope all <- made_tensors()
    var inscope plain := all
    plain |> pop()
    for (keys, want in [MadeKeys(arch = "phi3"), MadeKeys(without = "block_count"), MadeKeys(scaling = "linear"), MadeKeys(rope = 8l)],
            ["the file is a phi3, not a llama", "the file has no llama.block_count", "linear rope scaling is not served", "a rope over part of a head"]) {
        let why = opened(t, path, plain, 0l, keys)
        t |> success(find(why, want) >= 0, "'{why}', '{want}' expected")
    }
    var inscope biased := plain
    biased |> emplace(MadeTensor(name = "blk.0.attn_q.bias", dims <- [DIM], kind = GGML_TYPE_F32, off = plain[length(plain) - 1].off + DIM * 4l))
    t |> success(find(opened(t, path, biased), "does not run: blk.0.attn_q.bias") >= 0)
    static_if (typeinfo builtin_module_exists(das_metal)) {
        write_file(t, path, plain, MadeKeys())
        var inscope f <- open_llama(path, false)
        t |> equal(refuse_llama_metal(f), "a head of 16 values: 64 and 128 are served")
        unmap(f.weights)
    }
}
