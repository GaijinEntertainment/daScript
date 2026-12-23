options gen2
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_gguf
require llama/llama_file
require daslib/fio
require strings

let private DIM = 32l
let private ROPE = 8l               // DIM / two heads / 2

struct private MadeTensor {
    name : string
    dims : array<int64>
    kind : int
    off : int64
}

def private put(var b : array<uint8>; v : uint64; n : int) {
    b |> reserve(length(b) + n)
    for (i in range(n)) {
        b |> push(uint8(uint(v >> uint64(8 * i)) & 255u))
    }
}

def private put(var b : array<uint8>; s : string) {
    put(b, uint64(long_length(s)), 8)
    b |> reserve(length(b) + length(s))
    for (c in s) {
        b |> push(uint8(c))
    }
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

//! what `open_llama` says of the file these tensors make, `cut` bytes short
def private opened(t : T?; path : string; all : array<MadeTensor>; cut : int64 = 0l) : string {
    var inscope b : array<uint8>
    put(b, 0x46554747ul, 4)
    put(b, 3ul, 4)
    put(b, uint64(long_length(all)), 8)
    put(b, 6ul, 8)
    put(b, "general.architecture")
    put(b, 8ul, 4)
    put(b, "llama")
    for (key, v in ["block_count", "embedding_length", "feed_forward_length", "attention.head_count", "context_length"], [1l, DIM, DIM, 2l, 64l]) {
        put(b, "llama.{key}")
        put(b, 4ul, 4)
        put(b, uint64(v), 4)
    }
    for (x in all) {
        put(b, x.name)
        put(b, uint64(long_length(x.dims)), 4)
        for (d in x.dims) {
            put(b, uint64(d), 8)
        }
        put(b, uint64(x.kind), 4)
        put(b, uint64(x.off), 8)
    }
    b |> resize((long_length(b) + 31l) / 32l * 32l + 8l * 1088l + 3l * DIM * 4l + ROPE * 4l - cut)
    fopen(path, "wb") $(f) {
        t |> equal(long_fwrite(f, b), long_length(b), "wrote the file")
    }
    var inscope f <- open_llama(path, false)
    return f.why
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
