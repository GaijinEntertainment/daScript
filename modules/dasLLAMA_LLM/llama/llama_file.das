options gen2
options _dasllama_internal = true

module llama_file shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_chat_template
require dasllama/dasllama_gguf
require dasllama/dasllama_kqformat
require dasllama/dasllama_rope
require dasllama/dasllama_tokenizer
require daslib/array_boost   // nolint:STYLE030 - temp_array, a generic the rule does not count
require daslib/fio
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

//! a tensor's bytes in what is mapped: the file's own, or an image baked from it
struct FilePlane {
    norm : bool                 //! f32 values; false = weights of format `fmt`
    fmt : KqFmt
    values : int64
    shard : int
    off : uint64
    scales : uint64             //! an image alone keeps them apart
}

//! a layer's tensors, each a place in `LlamaFile.planes`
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

struct MappedShard {
    @do_not_delete base : void?
    bytes : uint64
}

struct LlamaFile {
    why : string                //! why it is not served; empty = everything below stands
    shape : LlamaShape
    shards : array<MappedShard>
    planes : array<FilePlane>
    embed : int
    head : int                  //! the token table itself where the file ties them
    out_norm : int
    layers : array<LlamaLayer>
    rope_factors : array<float> //! empty = none
    words : ModelText = ModelText()
}

def unmap(var f : LlamaFile) {
    for (s in f.shards) {
        unsafe(fmap_close(s.base, s.bytes))
    }
    f.shards |> clear()
}

def finalize(var f : LlamaFile) {
    unmap(f)
    delete f.shards
    delete f.planes
    delete f.layers
    delete f.rope_factors
    delete f.words
}

def file_bytes(f : LlamaFile) : uint64 {
    var n = 0ul
    for (s in f.shards) {
        n += s.bytes
    }
    return n
}

struct private Reader {
    meta : GGUFMeta
    taken : table<string>
    why : string
}

//! tensor `t` lies whole in the shard it is mapped from; the counts are the file's own and may be anything
def private lies_in_shard(f : LlamaFile; m : GGUFMeta; t : GGUFTensorInfo) : bool {
    let all = int64(f.shards[t.shard].bytes)
    var values = 1l
    for (d in t.dims) {
        return false if (d < 1l || d > all * 8l / values)     // no format stores a value in under a bit
        values *= d
    }
    let off = m.shard_data_off[t.shard] + t.offset
    return t.offset >= 0l && off >= 0l && off <= all && ggml_type_bytes(t.ggml_type, values) <= all - off
}

def private plane(var f : LlamaFile; var r : Reader; name : string; d, n : int64; norm : bool = false) : int {
    let i = gguf_find_tensor(r.meta, name)
    if (i < 0) {
        r.why = empty(r.why) ? "the file has no {name}" : r.why
        return 0
    }
    r.taken |> insert(name)
    let t & = unsafe(r.meta.tensors[i])
    var fmt : KqFmt
    if (t.n_elem != d * n || t.dims[0] != n) {
        r.why = empty(r.why) ? "{name} is not {n} by {d}" : r.why
    } elif (norm ? t.ggml_type != GGML_TYPE_F32 : !kq_fmt_of_disk(t.ggml_type, fmt)) {
        r.why = empty(r.why) ? "{name} is stored as {ggml_type_name(t.ggml_type)}, and this family reads {norm ? "F32" : "quantized weights"} there" : r.why
    } elif (!lies_in_shard(f, r.meta, t)) {
        r.why = empty(r.why) ? "the file is cut short: {name} runs past its end" : r.why
    }
    f.planes |> push(FilePlane(norm = norm, fmt = fmt, values = d * n, shard = t.shard, off = uint64(r.meta.shard_data_off[t.shard] + t.offset)))
    return length(f.planes) - 1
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

def private read_rope_factors(var f : LlamaFile; var r : Reader; bytes : array<uint8> | #) {
    let at = gguf_find_tensor(r.meta, "rope_freqs.weight")
    return if (at < 0)
    let t & = unsafe(r.meta.tensors[at])
    let n = f.shape.head / 2l
    if (t.ggml_type != GGML_TYPE_F32 || t.n_elem != n) {
        r.why = "rope_freqs.weight is not {n} F32 values"
    } elif (!lies_in_shard(f, r.meta, t)) {
        r.why = "the file is cut short: rope_freqs.weight runs past its end"
    } else {
        f.rope_factors |> resize(n)
        gguf_read_tensor_f32(r.meta, bytes, "rope_freqs.weight", f.rope_factors, 0l, n)
    }
}

def private read_planes(var f : LlamaFile; var r : Reader) {
    let s = f.shape
    f.embed = plane(f, r, "token_embd.weight", s.vocab, s.dim)
    f.head = gguf_find_tensor(r.meta, "output.weight") < 0 ? f.embed : plane(f, r, "output.weight", s.vocab, s.dim)
    f.out_norm = plane(f, r, "output_norm.weight", 1l, s.dim, true)
    f.layers |> reserve(s.layers)
    for (l in range64(s.layers)) {
        let b = "blk.{l}."
        f.layers |> push(LlamaLayer(
            attn_norm = plane(f, r, "{b}attn_norm.weight", 1l, s.dim, true),
            ffn_norm = plane(f, r, "{b}ffn_norm.weight", 1l, s.dim, true),
            q = plane(f, r, "{b}attn_q.weight", q_dim(s), s.dim),
            k = plane(f, r, "{b}attn_k.weight", kv_dim(s), s.dim),
            v = plane(f, r, "{b}attn_v.weight", kv_dim(s), s.dim),
            o = plane(f, r, "{b}attn_output.weight", s.dim, q_dim(s)),
            gate = plane(f, r, "{b}ffn_gate.weight", s.ffn, s.dim),
            up = plane(f, r, "{b}ffn_up.weight", s.ffn, s.dim),
            down = plane(f, r, "{b}ffn_down.weight", s.dim, s.ffn)))
    }
    for (t in r.meta.tensors) {
        if (empty(r.why) && t.name != "rope_freqs.weight" && !key_exists(r.taken, t.name)) {
            r.why = "the file has a tensor this family does not run: {t.name}"
        }
    }
}

//! the file mapped and read; `why` names what keeps it from being served. `words` = its tokenizer too
def open_llama(path : string; words : bool = true) : LlamaFile {
    var f = LlamaFile()
    let paths <- gguf_shard_paths(path)
    var inscope bases : array<void?>
    var inscope sizes : array<int64>
    f.shards |> reserve(length(paths))
    bases |> reserve(length(paths))
    sizes |> reserve(length(paths))
    for (p in paths) {
        var bytes = 0ul
        var base = unsafe(fmap_open(p, unsafe(addr(bytes))))
        if (base == null) {
            f.why = "cannot map {p}"
            return <- f
        }
        f.shards |> push(MappedShard(base = base, bytes = bytes))
        bases |> push(base)
        sizes |> push(int64(bytes))
    }
    var inscope r = Reader(meta <- parse_gguf_meta_shards(bases, sizes))
    unsafe {
        let head = temp_array(reinterpret<uint8?>(bases[0]), sizes[0], type<uint8>)
        f.shape = read_shape(r.meta, head, r.why)
        if (empty(r.why)) {
            read_planes(f, r)
        }
        if (empty(r.why)) {
            read_rope_factors(f, r, head)
        }
        if (empty(r.why)) {
            f.words = ModelText(arch = clone_string("llama"), chat_template_str = clone_string(gguf_str_or(r.meta, head, "tokenizer.chat_template", "")))
        }
    }
    f.why = clone_string(r.why)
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
