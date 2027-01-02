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
let MADE_EXPERTS = 8l       // of a routed file, and those a row goes through
let MADE_PICKED = 2l
let MADE_EXPERT_FFN = 64l   // the shared one's is DIM
let LEFT_OUT = -1l          // a key's value that keeps the key out of the file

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

//! the same layers with routed experts behind the feed-forward, whose planes are the shared expert's
def made_routed(kind : int = GGML_TYPE_Q8_0; experts : int64 = MADE_EXPERTS) : array<MadeTensor> {
    var all <- made_tensors()
    add_experts(all, [0, 1], kind, experts)
    return <- all
}

//! a drafting head behind two layers: a layer like the file's `like`, and what joins a token to the row before it
def made_head(like : string = "blk.1.") : array<MadeTensor> {
    var head <- [for (x in made_tensors()); clone_to_move(x); where x.name |> starts_with(like)]
    for (x in head) {
        x.name = "blk.2.{x.name |> slice(6)}"
    }
    head |> reserve(length(head) + 4)
    for (name in ["enorm", "hnorm", "shared_head_norm"]) {
        head |> emplace(MadeTensor(name = "blk.2.nextn.{name}.weight", dims <- [DIM], kind = GGML_TYPE_F32))
    }
    head |> emplace(MadeTensor(name = "blk.2.nextn.eh_proj.weight", dims <- [2l * DIM, DIM], kind = GGML_TYPE_Q8_0))
    place(head)
    return <- head
}

//! routed experts behind the feed-forward of `layers`, whose own planes become the shared expert's
def add_experts(var all : array<MadeTensor>; layers : array<int>; kind : int = GGML_TYPE_Q8_0; experts : int64 = MADE_EXPERTS) {
    for (x in all) {
        x.name = find(x.name, ".ffn_") >= 0 && find(x.name, "ffn_norm") < 0 ? x.name |> replace(".weight", "_shexp.weight") : x.name
    }
    let f32 = GGML_TYPE_F32
    all |> reserve(length(all) + 5 * length(layers))
    for (l in layers) {
        for (name, n, d, k in ["ffn_gate_inp", "ffn_gate_inp_shexp", "ffn_gate_exps", "ffn_up_exps", "ffn_down_exps"], [DIM, DIM, DIM, DIM, MADE_EXPERT_FFN],
                [experts, 1l, MADE_EXPERT_FFN, MADE_EXPERT_FFN, DIM], [f32, f32, kind, kind, kind]) {
            let flat = d == 1l && l == 0           // one dimension, as published files have it; two in the other layers: the reader takes both
            all |> emplace(MadeTensor(name = "blk.{l}.{name}.weight", dims <- flat ? [n] : k == f32 ? [n, d] : [n, d, experts], kind = k))
        }
    }
    place(all)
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
           scaling : string = "none"; arch : string = ARCH_DENSE) : Qwen35File {
    write_made(t, path, all, cut, drafts, rope, key, said, scaling, arch)
    return <- open_qwen35(path, false, false, "", false, arch)
}

//! `key` says `said`, in place of what these tensors have where they have it; `words` = with a tokenizer, so that a driver loads it
def write_made(t : T?; path : string; all : array<MadeTensor>; cut : int64 = 0l; drafts : int64 = 0l; rope : int64 = 8l; key : string = ""; said : int64 = 0l;
               scaling : string = "none"; arch : string = ARCH_DENSE; words : bool = false) {
    var inscope b : array<uint8>
    let headed = drafts > 0l || key == "nextn_predict_layers"       // a file with no head does not name the key
    var names <- ["block_count", "embedding_length", "attention.head_count", "attention.head_count_kv", "attention.key_length", "context_length",
        "rope.dimension_count", "ssm.conv_kernel", "ssm.state_size", "ssm.group_count", "ssm.time_step_rank", "ssm.inner_size"]
    var values <- [2l + drafts, DIM, 1l, 1l, DIM, 64l, rope, TAPS, MADE_STATE, HEADS, HEADS, HEADS * MADE_STATE]
    if (headed) {
        names |> push("nextn_predict_layers")
        values |> push(drafts)
    }
    if (arch == ARCH_ROUTED) {
        names |> push_from(["expert_count", "expert_used_count", "expert_feed_forward_length", "expert_shared_feed_forward_length"])
        let experts = all[find_index_if(all) $(x) => x.name |> ends_with("ffn_gate_exps.weight")].dims[2]
        values |> push_from([experts, min(MADE_PICKED, experts), MADE_EXPERT_FFN, DIM])
    } else {
        names |> push("feed_forward_length")
        values |> push(DIM)
    }
    if (!empty(key) && !has_value(names, key)) {
        names |> push(key)
        values |> push(said)
    }
    let left_out = !empty(key) && said == LEFT_OUT
    gguf_header(b, uint64(long_length(all)), uint64(long_length(names) + (left_out ? 1l : 2l) + (words ? 5l : 0l)))
    gguf_kv_str(b, "general.architecture", arch)
    gguf_kv_str(b, "{arch}.rope.scaling.type", scaling)
    for (name, v in names, values) {
        continue if (name == key && left_out)
        if (name == "expert_weights_scale") {
            gguf_kv_f32_bits(b, "{arch}.{name}", uint64(unsafe(reinterpret<uint>(float(v)))))
            continue
        }
        gguf_kv_u32(b, "{arch}.{name}", uint64(name == key ? said : v))
    }
    if (words) {
        var inscope pieces <- [for (i in range64(DIM)); i == 0l ? "<unk>" : i == 1l ? "<s>" : i == 2l ? "</s>" : "t{i}"]
        gguf_kv_str(b, "tokenizer.ggml.model", "llama")
        gguf_kv_str_array(b, "tokenizer.ggml.tokens", pieces)
        gguf_kv_f32_array(b, "tokenizer.ggml.scores", [for (_i in range64(DIM)); 0.0])
        gguf_kv_u32(b, "tokenizer.ggml.bos_token_id", 1ul)
        gguf_kv_u32(b, "tokenizer.ggml.eos_token_id", 2ul)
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
