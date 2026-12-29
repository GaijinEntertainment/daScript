options gen2
options _dasllama_internal = true

module _made_qwen35 shared public

require dastest/testing_boost public
require dasllama/dasllama_gguf
require dasllama/dasllama_kqformat
require dasllama/dasllama_weight_file
require qwen35/qwen35_file public
require daslib/fio
require math
require strings

// A small Qwen3.5's file made up of zero weights - a deltanet and an attention layer - and what a card's kernels lack of it, one thing at a time.

let DIM = 32l
let HEADS = 16l             // of a deltanet, values and keys alike; an attention layer has one
let MADE_STATE = 32l
let TAPS = 4l

struct MadeTensor {
    name : string
    dims : array<int64>
    kind : int
    off : int64
    value : float               //!< the first of it; all else is zeros
}

//! the numbers of a file's shape that a card has no kernel for; 0 leaves one as it is
struct private Wrong {
    head, heads, kv_heads, state, taps, key_heads, value_heads : int64
}

//! a deltanet and an attention layer of zero weights, the deltanet's two gates side by side in `gates` format, `last` the later one
def made_tensors(gates : int = GGML_TYPE_Q8_0; last : string = "ssm_beta") : array<MadeTensor> {
    var all : array<MadeTensor>
    all |> reserve(32)
    let wide = HEADS * MADE_STATE
    let first = last == "ssm_beta" ? "ssm_alpha" : "ssm_beta"
    let q8 = GGML_TYPE_Q8_0
    let f32 = GGML_TYPE_F32
    for (name, n, d, kind in ["blk.0.{first}.weight", "blk.0.{last}.weight", "blk.0.attn_qkv.weight", "blk.0.attn_gate.weight", "blk.0.ssm_out.weight",
            "blk.0.ssm_conv1d.weight", "blk.0.ssm_norm.weight", "blk.0.ssm_a", "blk.0.ssm_dt.bias",
            "blk.1.attn_q.weight", "blk.1.attn_k.weight", "blk.1.attn_v.weight", "blk.1.attn_output.weight", "blk.1.attn_q_norm.weight", "blk.1.attn_k_norm.weight",
            "token_embd.weight", "output_norm.weight"],
            [DIM, DIM, DIM, DIM, wide, TAPS, MADE_STATE, HEADS, HEADS, DIM, DIM, DIM, DIM, DIM, DIM, DIM, DIM],
            [HEADS, HEADS, 3l * wide, wide, DIM, 3l * wide, 1l, 1l, 1l, 2l * DIM, DIM, DIM, DIM, 1l, 1l, DIM, 1l],
            [gates, gates, q8, q8, q8, f32, f32, f32, f32, q8, q8, q8, q8, f32, f32, q8, f32]) {
        all |> emplace(MadeTensor(name = name, dims <- d == 1l ? [n] : [n, d], kind = kind))
    }
    for (l in range(2)) {
        for (name in ["attn_norm", "post_attention_norm"]) {
            all |> emplace(MadeTensor(name = "blk.{l}.{name}.weight", dims <- [DIM], kind = f32))
        }
        for (name in ["ffn_gate", "ffn_up", "ffn_down"]) {
            all |> emplace(MadeTensor(name = "blk.{l}.{name}.weight", dims <- [DIM, DIM], kind = q8))
        }
    }
    place(all)
    return <- all
}

def private bytes_of(x : MadeTensor) : int64 {
    var n = 1l
    for (d in x.dims) {
        n *= d
    }
    return ggml_type_bytes(x.kind, n)
}

//! each tensor behind the one before it; what they come to
def place(var all : array<MadeTensor>) : int64 {
    var at = 0l
    for (x in all) {
        x.off = at
        at += (bytes_of(x) + 31l) / 32l * 32l
    }
    return at
}

//! the file these tensors make, `cut` bytes short, opened
def opened(t : T?; path : string; all : array<MadeTensor>; cut : int64 = 0l; drafts : int64 = 0l; rope : int64 = 8l; key : string = ""; said : int64 = 0l;
           scaling : string = "none") : Qwen35File {
    write_made(t, path, all, cut, drafts, rope, key, said, scaling)
    return <- open_qwen35(path, false)
}

def write_made(t : T?; path : string; all : array<MadeTensor>; cut : int64 = 0l; drafts : int64 = 0l; rope : int64 = 8l; key : string = ""; said : int64 = 0l;
               scaling : string = "none") {
    var inscope b : array<uint8>
    let headed = drafts > 0l || key == "nextn_predict_layers"       // a file with no head does not name the key
    gguf_header(b, uint64(long_length(all)), headed ? 16ul : 15ul)
    gguf_kv_str(b, "general.architecture", "qwen35")
    gguf_kv_str(b, "qwen35.rope.scaling.type", scaling)
    for (name, v in ["block_count", "embedding_length", "feed_forward_length", "attention.head_count", "attention.head_count_kv", "attention.key_length",
            "context_length", "rope.dimension_count", "ssm.conv_kernel", "ssm.state_size", "ssm.group_count", "ssm.time_step_rank", "ssm.inner_size",
            "nextn_predict_layers"], [2l + drafts, DIM, DIM, 1l, 1l, DIM, 64l, rope, TAPS, MADE_STATE, HEADS, HEADS, HEADS * MADE_STATE, drafts]) {
        if (headed || name != "nextn_predict_layers") {
            gguf_kv_u32(b, "qwen35.{name}", uint64(name == key ? said : v))
        }
    }
    var end = 0l
    for (x in all) {
        var inscope dims <- [for (d in x.dims); uint64(d)]
        gguf_tensor_info(b, x.name, dims, x.kind, uint64(x.off))
        end = max(end, x.off + bytes_of(x))
    }
    gguf_pad_data(b)
    let data = long_length(b)
    b |> resize(data + end - cut)
    for (x in all) {
        if (x.value != 0.0) {
            unsafe {
                memcpy(addr(b[data + x.off]), addr(x.value), 4l)
            }
        }
    }
    fopen(path, "wb") $(f) {
        t |> equal(long_fwrite(f, b), long_length(b), "wrote the file")
    }
}

def with_a_made_path(t : T?; body : block<(path : string) : void>) {
    var err = ""
    let dir_ = create_temp_directory("qwen35_file", err)
    t |> equal(err, "")
    body |> invoke(path_join(dir_, "made_qwen35.gguf"))
    rmdir_rec(dir_)
}

//! what a home's kernels lack, one thing at a time, in the words of `refuses`
def refused_by(t : T?; metal : bool; refuses : lambda<(f : Qwen35File) : string>) {
    with_a_made_path(t) $(path) {
        var inscope all <- made_tensors()
        var inscope f <- opened(t, path, all)
        f.shape.head = 256l
        f.shape.state = 128l
        let fine = invoke(refuses, f)       // Metal has no kernel for the made file's rows of 32: the last thing it asks
        t |> success(metal ? find(fine, "no Metal kernel multiplies") >= 0 : empty(fine), "the control: '{fine}'")
        let s = f.shape
        for (say, wrong in ["a head of 128 values", "3 heads over 2", "deltanet states 64 wide", "deltanets of 1 taps", "16 heads over 5", "128 heads over 16"],
                [Wrong(head = 128l), Wrong(heads = 3l, kv_heads = 2l), Wrong(state = 64l), Wrong(taps = 1l), Wrong(key_heads = 5l), Wrong(value_heads = 128l)]) {
            continue if (metal && wrong.value_heads > 0l)        // its scratch grows with them
            f.shape.head = wrong.head > 0l ? wrong.head : s.head
            f.shape.heads = wrong.heads > 0l ? wrong.heads : s.heads
            f.shape.kv_heads = wrong.kv_heads > 0l ? wrong.kv_heads : s.kv_heads
            f.shape.state = wrong.state > 0l ? wrong.state : s.state
            f.shape.taps = wrong.taps > 0l ? wrong.taps : s.taps
            f.shape.key_heads = wrong.key_heads > 0l ? wrong.key_heads : s.key_heads
            f.shape.value_heads = wrong.value_heads > 0l ? wrong.value_heads : s.value_heads
            t |> success(find(invoke(refuses, f), say) >= 0, "{say}: '{invoke(refuses, f)}'")
            f.shape = s
        }
        f.layers[1].deltanet = true
        t |> success(find(invoke(refuses, f), "a last layer") >= 0)
        f.layers[1].deltanet = false
        f.weights.planes[f.layers[1].k_norm].shard++
        t |> success(find(invoke(refuses, f), "in two files") >= 0)
        f.weights.planes[f.layers[1].k_norm].shard--
        f.layers[0].later_scale = 0.5
        let scaled = invoke(refuses, f)
        t |> success(metal ? find(scaled, "gate has a scale of its own") >= 0 : empty(scaled), "a gate's own scale: '{scaled}'")
        f.layers[0].later_scale = 1.0
        f.weights.planes[metal ? f.embed : f.layers[1].up].fmt = KqFmt.mx4       // Metal's asking ends at the table, its first plane, for its rows of 32
        t |> success(find(invoke(refuses, f), metal ? "no Metal kernels multiply" : "no home kernels") >= 0)
        unmap(f.weights)
        for (x in all) {
            x.value = x.name == "blk.0.ssm_a" ? 0.5 : x.value
        }
        var inscope grows <- opened(t, path, all)
        grows.shape.head = 256l
        grows.shape.state = 128l
        t |> success(find(invoke(refuses, grows), "a deltanet whose state grows") >= 0)
        unmap(grows.weights)
    }
}
