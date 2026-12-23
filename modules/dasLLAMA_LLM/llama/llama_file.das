options gen2
options _dasllama_internal = true

module llama_file shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_chat_template
require dasllama/dasllama_gguf
require dasllama/dasllama_rope
require dasllama/dasllama_tokenizer
require dasllama/dasllama_weight_file public
require daslib/strings_boost

//! A Llama file mapped and read: its shape, where each weight plane lies, its rope factors and its words. No device here;
//! every home of the family starts from this.

struct LlamaShape {
    layers : int64
    dim : int64
    ffn : int64
    heads : int64
    kv_heads : int64
    head : int64                //! values a head
    vocab : int64
    max_ctx : int64
    eps : float
    theta : float
}

def q_dim(s : LlamaShape) : int64 => s.heads * s.head
def kv_dim(s : LlamaShape) : int64 => s.kv_heads * s.head

//! a layer's tensors, each a place in `weights.planes`
struct LlamaLayer {
    attn_norm : int
    ffn_norm : int
    q : int
    k : int
    v : int
    o : int
    gate : int
    up : int
    down : int
}

struct LlamaFile {
    why : string                //! why it is not served; empty = everything below stands
    shape : LlamaShape
    weights : WeightFile
    embed : int
    head : int                  //! the token table itself where the file ties them
    out_norm : int
    layers : array<LlamaLayer>
    rope_factors : array<float> //! empty = none
    words : ModelText = ModelText()
}

def private read_shape(m : GGUFMeta; bytes : array<uint8> | #; var why : string&) : LlamaShape {
    let arch = gguf_str_or(m, bytes, "general.architecture", "")
    if (arch != "llama") {
        why = "the file is a {arch}, not a llama"
        return LlamaShape()
    }
    for (key in ["llama.block_count", "llama.embedding_length", "llama.feed_forward_length", "llama.attention.head_count", "llama.context_length"]) {
        if (!gguf_has(m, key)) {
            why = "the file has no {key}"
            return LlamaShape()
        }
    }
    let heads = gguf_int(m, bytes, "llama.attention.head_count")
    let dim = gguf_int(m, bytes, "llama.embedding_length")
    let at = gguf_find_tensor(m, "token_embd.weight")
    if (heads < 1l || dim < 1l || at < 0 || length(m.tensors[at].dims) < 2) {
        why = "the file has no token table"
        return LlamaShape()
    }
    let head = gguf_int_or(m, bytes, "llama.attention.key_length", dim / heads)
    let rope = gguf_str_or(m, bytes, "llama.rope.scaling.type", "none")
    if (rope != "none" && gguf_find_tensor(m, "rope_freqs.weight") < 0) {
        why = "{rope} rope scaling is not served"
    } elif (gguf_int_or(m, bytes, "llama.rope.dimension_count", head) != head) {
        why = "a rope over part of a head is not served"
    }
    return LlamaShape(layers = gguf_int(m, bytes, "llama.block_count"), dim = dim, ffn = gguf_int(m, bytes, "llama.feed_forward_length"),
        heads = heads, kv_heads = gguf_int_or(m, bytes, "llama.attention.head_count_kv", heads), head = head,
        vocab = m.tensors[at].dims[1], max_ctx = gguf_int(m, bytes, "llama.context_length"),
        eps = gguf_f32_or(m, bytes, "llama.attention.layer_norm_rms_epsilon", 1.0e-5), theta = gguf_f32_or(m, bytes, "llama.rope.freq_base", 10000.0))
}

def private read_rope_factors(var f : LlamaFile; var r : PlaneReader) {
    return if (gguf_find_tensor(r.meta, "rope_freqs.weight") < 0)
    let at = plane(f.weights, r, "rope_freqs.weight", 1l, f.shape.head / 2l, true)
    if (empty(r.why)) {
        f.rope_factors <- f32_values(f.weights, at)
    }
}

def private read_planes(var f : LlamaFile; var r : PlaneReader) {
    let s = f.shape
    f.embed = plane(f.weights, r, "token_embd.weight", s.vocab, s.dim)
    f.head = gguf_find_tensor(r.meta, "output.weight") < 0 ? f.embed : plane(f.weights, r, "output.weight", s.vocab, s.dim)
    f.out_norm = plane(f.weights, r, "output_norm.weight", 1l, s.dim, true)
    f.layers |> reserve(s.layers)
    for (l in range64(s.layers)) {
        let b = "blk.{l}."
        f.layers |> push(LlamaLayer(
            attn_norm = plane(f.weights, r, "{b}attn_norm.weight", 1l, s.dim, true),
            ffn_norm = plane(f.weights, r, "{b}ffn_norm.weight", 1l, s.dim, true),
            q = plane(f.weights, r, "{b}attn_q.weight", q_dim(s), s.dim),
            k = plane(f.weights, r, "{b}attn_k.weight", kv_dim(s), s.dim),
            v = plane(f.weights, r, "{b}attn_v.weight", kv_dim(s), s.dim),
            o = plane(f.weights, r, "{b}attn_output.weight", s.dim, q_dim(s)),
            gate = plane(f.weights, r, "{b}ffn_gate.weight", s.ffn, s.dim),
            up = plane(f.weights, r, "{b}ffn_up.weight", s.ffn, s.dim),
            down = plane(f.weights, r, "{b}ffn_down.weight", s.dim, s.ffn)))
    }
    read_rope_factors(f, r)
    refuse_leftovers(r) $(_name) => false
}

//! the file mapped and read; `why` names what keeps it from being served. `words` = its tokenizer too
def open_llama(path : string; words : bool = true) : LlamaFile {
    var f = LlamaFile()
    f.why = read_gguf(f.weights, path) $(var r, head) {
        f.shape = read_shape(r.meta, head, r.why)
        if (empty(r.why)) {
            read_planes(f, r)
        }
        if (empty(r.why)) {
            f.words = ModelText(arch = clone_string("llama"), chat_template_str = clone_string(gguf_str_or(r.meta, head, "tokenizer.chat_template", "")))
        }
    }
    if (empty(f.why) && words) {
        f.words.tok <- load_tokenizer_auto(path)
    }
    return <- f
}

//! the rope's rows for positions 0 .. `ctx`: `head / 2` cosines and sines each
def rope_rows(f : LlamaFile; ctx : int64; var cosines, sines : array<float>) {
    let at <- [for (p in range64(ctx)); p]
    build_rope_tabs_rows(cosines, sines, f.shape.theta, 1.0, 1.0, f.rope_factors, !empty(f.rope_factors), at, ctx, f.shape.head)
}
