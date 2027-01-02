options gen2
options _dasllama_internal = true

module _made_dflash shared public

require dastest/testing_boost public
require dasllama/dasllama_gguf
require dasllama/dasllama_kqformat
require dasllama/dasllama_kqformat
require qwen35/qwen35_dflash
require daslib/fio
require strings

// A block drafter's file made up for a model: each token it drafts is the one the model's last rows call for most, taken all together,
// so a reply that says one thing over and over has its drafts stand and any other few. Or one whose every weight is hashed.

struct private MadePlane {
    name : string
    n : int64               //!< the values of a row
    rows : int64
    floats : bool           //!< F32, `value` but where `put_plane` says otherwise; else `kind`
    value : float
    ones_at : int64 = -1l   //!< Q8_0: row r has a one at `ones_at` + r; -1 = all zeros
    seed : uint             //!< other than 0: the values are hashed from it
    kind : int = GGML_TYPE_Q8_0     //!< ... in this format, or in Q4_0 or Q4_K
}

//! what a made file has other than a good one
struct MadeWrong {
    key : string            //!< this key ...
    said : int64            //!< ... says this
    without : string        //!< no tensor of this name
    more : string           //!< and one of this name
    in_q4 : string          //!< the one of this name in Q4_0
    also : string           //!< "scaling" = a rope of its own, "whole" = a layer that reaches back past the window
}

def private layer_planes(s : DflashShape; l : int64) : array<MadePlane> {
    let d = s.dim
    let b = "blk.{l}."
    return <- [MadePlane(name = "{b}attn_q.weight", n = d, rows = q_dim(s)), MadePlane(name = "{b}attn_k.weight", n = d, rows = kv_dim(s)),
        MadePlane(name = "{b}attn_v.weight", n = d, rows = kv_dim(s), ones_at = 0l), MadePlane(name = "{b}attn_output.weight", n = q_dim(s), rows = d, ones_at = 0l),
        MadePlane(name = "{b}ffn_gate.weight", n = d, rows = s.ffn), MadePlane(name = "{b}ffn_up.weight", n = d, rows = s.ffn), MadePlane(name = "{b}ffn_down.weight", n = s.ffn, rows = d),
        MadePlane(name = "{b}attn_norm.weight", n = d, rows = 1l, floats = true, value = 1.0), MadePlane(name = "{b}ffn_norm.weight", n = d, rows = 1l, floats = true, value = 1.0),
        MadePlane(name = "{b}attn_q_norm.weight", n = s.head, rows = 1l, floats = true, value = 1.0),
        MadePlane(name = "{b}attn_k_norm.weight", n = s.head, rows = 1l, floats = true, value = 1.0),
        MadePlane(name = "{b}attn_conv_proj.weight", n = d, rows = mix_dim(s)), MadePlane(name = "{b}ffn_conv_proj.weight", n = d, rows = mix_dim(s)),
        MadePlane(name = "{b}attn_conv_base", n = d, rows = 4l, floats = true, value = 1.0), MadePlane(name = "{b}ffn_conv_base", n = d, rows = 4l, floats = true, value = 1.0)]
}

//! a layer's weights hand a row's values on as they are, and every key weighs the same; its join copies layer number `copied` of the `reads` it reads and drops the rest; `hashed` = every weight is a number of its own, two planes' in Q4_0 or,
//! where the rank is 256, both tables' in Q4_K
def private made_planes(s : DflashShape; reads, copied : int64; hashed : bool) : array<MadePlane> {
    let d = s.dim
    var all <- [MadePlane(name = "fc.weight", n = reads * d, rows = d, ones_at = copied * d),
        MadePlane(name = "enc.output_norm.weight", n = d, rows = 1l, floats = true, value = 64.0),
        MadePlane(name = "output_norm.weight", n = d, rows = 1l, floats = true, value = 1.0),
        MadePlane(name = "selector_hidden.weight", n = d, rows = s.rank),
        MadePlane(name = "selector_predecessor.weight", n = s.rank, rows = s.vocab),
        MadePlane(name = "selector_successor.weight", n = s.rank, rows = s.vocab)]
    for (l in range64(s.layers)) {
        all |> push_from(layer_planes(s, l))
    }
    if (hashed) {
        for (p, i in all, count(1)) {
            p.seed = uint(i)
            if (s.rank != 256l && (p.name == "blk.0.attn_q.weight" || p.name == "blk.0.ffn_gate.weight")) {
                p.kind = GGML_TYPE_Q4_0
            } elif (s.rank == 256l && starts_with(p.name, "selector_") && p.name != "selector_hidden.weight") {      // a row is a whole block
                p.kind = GGML_TYPE_Q4_K
            }
        }
    }
    return <- all
}

def private kind_of(p : MadePlane) : int => p.floats ? GGML_TYPE_F32 : p.kind
def private bytes_of(p : MadePlane) : int64 => (ggml_type_bytes(kind_of(p), p.n * p.rows) + 31l) / 32l * 32l

def private hash_of(seed : uint; i : int64) : uint {
    var h = (uint(i) + seed * 0x9e3779b9u) * 0x85ebca6bu
    h ^= h >> 15u
    h *= 0xc2b2ae35u
    return h ^ (h >> 13u)
}

//! floats from 0.5 to 1.5, or blocks of 32 under one scale: a row of 1024 such weights makes values about as large as those it reads
def private put_hashed(var b : array<uint8>; at : int64; p : MadePlane) {
    if (p.floats) {
        unsafe {
            var f = addr<float?>(b[at])
            for (i in range64(p.n * p.rows)) {
                f[i] = 0.5 + float(hash_of(p.seed, i) & 0xffffu) / 65536.0
            }
        }
        return
    }
    if (p.kind == GGML_TYPE_Q4_K) {
        for (i in range64(p.n * p.rows / 256l * 144l)) {
            let k = i % 144l            // two halves, 1/512 and 1/64, then the scales and the weights
            b[at + i] = k == 1l ? 0x18u8 : k == 3l ? 0x24u8 : k < 4l ? 0u8 : uint8(hash_of(p.seed, i) >> 24u)
        }
        return
    }
    let bytes = p.kind == GGML_TYPE_Q4_0 ? 16l : 32l
    let scale = p.kind == GGML_TYPE_Q4_0 ? 0x20u8 : starts_with(p.name, "selector_") ? 0x1cu8 : 0x10u8     // 1/128, 1/256 and 1/2048 as halves
    for (i in range64(p.n * p.rows / 32l * bytes)) {
        let from = at + i / bytes * (bytes + 2l)
        b[from + 1l] = scale
        b[from + 2l + i % bytes] = uint8(hash_of(p.seed, i) >> 24u)
    }
}

def private put_plane(var b : array<uint8>; at : int64; p : MadePlane; norm : array<float>) {
    if (p.seed != 0u) {
        put_hashed(b, at, p)
        return
    }
    unsafe {
        if (p.floats) {
            var f = addr<float?>(b[at])
            for (i in range64(p.n * p.rows)) {
                f[i] = p.name == "output_norm.weight" ? norm[i] : find(p.name, "conv_base") >= 0 && i / p.n % 2l == 1l ? 0.0 : p.value   // no part of the row before
            }
        } elif (p.ones_at >= 0l) {
            for (r in range64(p.rows)) {
                let one = r * p.n + p.ones_at + r
                let bytes = at + one / 32l * 34l        // a scale of 1.0 as a half, then 32 bytes
                b[bytes + 1l] = 0x3cu8
                b[bytes + 2l + one % 32l] = 1u8
            }
        }
    }
}

//! the shape that fits a model of `dim` values a row (1024: eight heads of 128) and `vocab` tokens
def made_shape(dim, vocab : int64; window : int64 = 256l) : DflashShape =>
    DflashShape(layers = 1l, dim = dim, ffn = 256l, heads = dim / 128l, kv_heads = dim / 128l, head = 128l, vocab = vocab, eps = 1.0e-6, theta = 10000.0, rows = 8l,
        mask = 3l, window = window, group = 64l, rank = 64l, top = 4l)

//! ... written to `path`, over the trunk's layers `reads`, whose own last norm is `norm`; with none given every weight is hashed. `copied` = the index in `reads` of the layer the drafter goes by, -1 = the last
def write_dflash(t : T?; path : string; s : DflashShape; reads : array<int64>; norm : array<float>; wrong : MadeWrong = MadeWrong(); copied : int64 = -1l) {
    var inscope planes <- made_planes(s, long_length(reads), copied < 0l ? long_length(reads) - 1l : copied, empty(norm))
    if (!empty(wrong.without)) {
        planes |> erase_if($(p) => p.name == wrong.without)
    }
    if (!empty(wrong.more)) {
        planes |> push(MadePlane(name = wrong.more, n = 32l, rows = 1l, floats = true))
    }
    for (p in planes) {
        p.kind = p.name == wrong.in_q4 ? GGML_TYPE_Q4_0 : p.kind
    }
    var inscope @exact_size b : array<uint8>
    gguf_header(b, uint64(long_length(planes)), empty(wrong.also) ? 17ul : 18ul)
    gguf_kv_str(b, "general.architecture", "dflash")
    for (name, v in ["block_count", "embedding_length", "feed_forward_length", "attention.head_count", "attention.head_count_kv", "attention.key_length", "block_size",
            "attention.sliding_window", "conv_kernel_size", "conv_group_size", "selector_rank", "selector_top_k"],
            [s.layers, s.dim, s.ffn, s.heads, s.kv_heads, s.head, s.rows, s.window, 2l, s.group, s.rank, s.top]) {
        gguf_kv_u32(b, "dflash.{name}", uint64(name == wrong.key ? wrong.said : v))
    }
    gguf_kv_f32_bits(b, "dflash.attention.layer_norm_rms_epsilon", 0x358637BDul)
    gguf_kv_f32_bits(b, "dflash.rope.freq_base", 0x461C4000ul)
    gguf_kv_u32(b, "tokenizer.ggml.mask_token_id", uint64(wrong.key == "mask" ? wrong.said : s.mask))
    gguf_kv_i32_array(b, "dflash.target_layers", [for (l in reads); int(l + 1l)])
    if (wrong.also == "scaling") {
        gguf_kv_str(b, "dflash.rope.scaling.type", "yarn")
    } elif (wrong.also == "whole") {
        gguf_kv_i32_array(b, "dflash.attention.sliding_window_pattern", [0])
    }
    var end = 0l
    for (p in planes) {
        gguf_tensor_info(b, p.name, p.rows == 1l ? [uint64(p.n)] : [uint64(p.n), uint64(p.rows)], kind_of(p), uint64(end))
        end += bytes_of(p)
    }
    gguf_pad_data(b)
    var at = long_length(b)
    b |> reserve(at + end)
    b |> resize(at + end)
    for (p in planes) {
        put_plane(b, at, p, norm)
        at += bytes_of(p)
    }
    fopen(path, "wb") $(f) {
        t |> equal(long_fwrite(f, b), long_length(b), "wrote the drafter")
    }
}
