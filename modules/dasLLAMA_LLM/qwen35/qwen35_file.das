options gen2
options _dasllama_internal = true

module qwen35_file shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_chat_template
require dasllama/dasllama_gguf
require dasllama/dasllama_kqformat
require dasllama/dasllama_rope
require dasllama/dasllama_tokenizer
require daslib/array_boost   // nolint:STYLE030 - temp_array, a generic the rule does not count
require daslib/fio
require daslib/strings_boost
require math

//! A Qwen3.5 file mapped and read: its shape, where each weight plane lies and its words. No device here; every home of the
//! family starts from this. Most of its layers are deltanets, which carry a state from token to token in place of K/V rows.

struct Qwen35Shape {
    layers : int64
    dim : int64
    ffn : int64
    heads : int64
    kv_heads : int64
    head : int64                //! values a head
    vocab : int64
    max_ctx : int64
    rope : int64                //! the values of a head the rope turns; the rest pass
    eps : float
    theta : float
    // a deltanet layer
    state : int64               //! its state is `state` x `state` a value head
    value_heads : int64
    key_heads : int64           //! the value heads take turns on them
    taps : int64                //! the rows its convolution reads, the present one included
    drafts : bool               //! the file has a drafting head, which this family leaves out
}

def q_dim(s : Qwen35Shape) : int64 => s.heads * s.head
def kv_dim(s : Qwen35Shape) : int64 => s.kv_heads * s.head
def value_dim(s : Qwen35Shape) : int64 => s.value_heads * s.state
def conv_dim(s : Qwen35Shape) : int64 => 2l * s.key_heads * s.state + value_dim(s)     //!< a row's queries, keys and values

//! the rows the decay and write gates' weights are multiplied as. The kernels take 64 at a time: the rows past the two gates'
//! are whatever the file has there, and nobody reads what they come to
def gate_rows(s : Qwen35Shape) : int64 => (2l * s.value_heads + 63l) / 64l * 64l

//! a tensor's bytes in what is mapped: the file's own, or an image baked from it
struct FilePlane {
    norm : bool                 //! f32 values; false = weights of format `fmt`
    fmt : KqFmt
    values : int64
    shard : int
    off : uint64
    scales : uint64             //! an image alone keeps them apart
}

//! a layer's tensors, each a place in `Qwen35File.planes`
struct Qwen35Layer {
    deltanet : bool
    decay_first : bool          //! of the two gates' weights in `v`
    nth : int64                 //! its place among the layers of its sort
    attn_norm : int
    ffn_norm : int
    q : int                     //! a head's query, then its output gate; a deltanet's queries, keys and values
    k : int                     //! a deltanet's output gate
    v : int                     //! a deltanet's decay and write gates
    o : int
    q_norm : int                //! an attention layer's alone
    k_norm : int
    conv : int                  //! a deltanet's alone, from here on
    out_norm : int
    decay : int
    decay_bias : int
    gate : int
    up : int
    down : int
}

struct MappedShard {
    @do_not_delete base : void?
    bytes : uint64
}

struct Qwen35File {
    why : string                //! why it is not served; empty = everything below stands
    shape : Qwen35Shape
    shards : array<MappedShard>
    planes : array<FilePlane>
    embed : int
    head : int                  //! the token table itself where the file ties them
    out_norm : int
    layers : array<Qwen35Layer>
    words : ModelText = ModelText()
}

def unmap(var f : Qwen35File) {
    for (s in f.shards) {
        unsafe(fmap_close(s.base, s.bytes))
    }
    f.shards |> clear()
}

def finalize(var f : Qwen35File) {
    unmap(f)
    delete f.shards
    delete f.planes
    delete f.layers
    delete f.words
}

def file_bytes(f : Qwen35File) : uint64 {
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
def private lies_in_shard(f : Qwen35File; m : GGUFMeta; t : GGUFTensorInfo) : bool {
    let all = int64(f.shards[t.shard].bytes)
    var values = 1l
    for (d in t.dims) {
        return false if (d < 1l || d > all * 8l / values)     // no format stores a value in under a bit
        values *= d
    }
    let off = m.shard_data_off[t.shard] + t.offset
    return t.offset >= 0l && off >= 0l && off <= all && ggml_type_bytes(t.ggml_type, values) <= all - off
}

def private plane(var f : Qwen35File; var r : Reader; name : string; d, n : int64; norm : bool = false) : int {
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

//! the weights of a deltanet's decay and write gates as one plane of `gate_rows`: every converter writes the two side by side
def private gates_plane(var f : Qwen35File; var r : Reader; layer : string; var decay_first : bool&) : int {
    let s = f.shape
    let decay = gguf_find_tensor(r.meta, "{layer}ssm_alpha.weight")
    let write = gguf_find_tensor(r.meta, "{layer}ssm_beta.weight")
    let norm = decay >= 0 && r.meta.tensors[decay].ggml_type == GGML_TYPE_F32
    let at = plane(f, r, "{layer}ssm_alpha.weight", s.value_heads, s.dim, norm)
    let to = plane(f, r, "{layer}ssm_beta.weight", s.value_heads, s.dim, norm)
    return 0 if (!empty(r.why))
    let a = f.planes[at]
    let b = f.planes[to]
    let one = uint64(ggml_type_bytes(r.meta.tensors[decay].ggml_type, a.values))
    decay_first = a.off < b.off
    if (a.shard != b.shard || r.meta.tensors[decay].ggml_type != r.meta.tensors[write].ggml_type || a.off + one != b.off && b.off + one != a.off) {
        r.why = "{layer}ssm_alpha.weight and {layer}ssm_beta.weight do not lie side by side in one format"
        return 0
    }
    f.planes |> pop()
    var both & = unsafe(f.planes[at])
    both.off = min(a.off, b.off)
    both.values = gate_rows(s) * s.dim
    if (both.off + uint64(ggml_type_bytes(r.meta.tensors[decay].ggml_type, both.values)) > f.shards[both.shard].bytes) {
        r.why = "the file ends too soon after {layer}ssm_beta.weight"
    }
    return at
}

def private read_shape(m : GGUFMeta; bytes : array<uint8> | #; var why : string&) : Qwen35Shape {
    let arch = gguf_str_or(m, bytes, "general.architecture", "")
    if (arch != "qwen35") {
        why = "the file is a {arch}, not a qwen35"
        return Qwen35Shape()
    }
    for (key in ["block_count", "embedding_length", "feed_forward_length", "attention.head_count", "attention.head_count_kv", "attention.key_length",
            "context_length", "rope.dimension_count", "ssm.conv_kernel", "ssm.state_size", "ssm.group_count", "ssm.time_step_rank", "ssm.inner_size"]) {
        if (!gguf_has(m, "qwen35.{key}")) {
            why = "the file has no qwen35.{key}"
            return Qwen35Shape()
        }
        let n = gguf_int(m, bytes, "qwen35.{key}")
        if (n < 1l) {
            why = "qwen35.{key} is {n}"
            return Qwen35Shape()
        }
    }
    let at = gguf_find_tensor(m, "token_embd.weight")
    if (at < 0 || length(m.tensors[at].dims) < 2) {
        why = "the file has no token table"
        return Qwen35Shape()
    }
    let drafts = gguf_int_or(m, bytes, "qwen35.nextn_predict_layers", 0l)
    let s = Qwen35Shape(layers = gguf_int(m, bytes, "qwen35.block_count") - drafts, dim = gguf_int(m, bytes, "qwen35.embedding_length"),
        ffn = gguf_int(m, bytes, "qwen35.feed_forward_length"), heads = gguf_int(m, bytes, "qwen35.attention.head_count"),
        kv_heads = gguf_int(m, bytes, "qwen35.attention.head_count_kv"), head = gguf_int(m, bytes, "qwen35.attention.key_length"),
        vocab = m.tensors[at].dims[1], max_ctx = gguf_int(m, bytes, "qwen35.context_length"), rope = gguf_int(m, bytes, "qwen35.rope.dimension_count"),
        eps = gguf_f32_or(m, bytes, "qwen35.attention.layer_norm_rms_epsilon", 1.0e-6), theta = gguf_f32_or(m, bytes, "qwen35.rope.freq_base", 10000000.0),
        state = gguf_int(m, bytes, "qwen35.ssm.state_size"), value_heads = gguf_int(m, bytes, "qwen35.ssm.time_step_rank"),
        key_heads = gguf_int(m, bytes, "qwen35.ssm.group_count"), taps = gguf_int(m, bytes, "qwen35.ssm.conv_kernel"), drafts = drafts > 0l)
    if (drafts < 0l || s.layers < 1l) {
        why = "{drafts} of the file's {s.layers + drafts} layers are for drafting"
    } elif (value_dim(s) != gguf_int(m, bytes, "qwen35.ssm.inner_size")) {
        why = "{s.value_heads} value heads of {s.state} do not make the file's inner size"
    } elif (gguf_str_or(m, bytes, "qwen35.rope.scaling.type", "none") != "none") {
        why = "{gguf_str_or(m, bytes, "qwen35.rope.scaling.type", "none")} rope scaling is not served"
    }
    return s
}

def private read_layer(var f : Qwen35File; var r : Reader; l : int64) : Qwen35Layer {
    let s = f.shape
    let b = "blk.{l}."
    var y = Qwen35Layer(deltanet = gguf_find_tensor(r.meta, "{b}attn_qkv.weight") >= 0)
    for (was in f.layers) {
        y.nth += was.deltanet == y.deltanet ? 1l : 0l
    }
    y.attn_norm = plane(f, r, "{b}attn_norm.weight", 1l, s.dim, true)
    y.ffn_norm = plane(f, r, "{b}post_attention_norm.weight", 1l, s.dim, true)
    if (y.deltanet) {
        y.q = plane(f, r, "{b}attn_qkv.weight", conv_dim(s), s.dim)
        y.k = plane(f, r, "{b}attn_gate.weight", value_dim(s), s.dim)
        y.v = gates_plane(f, r, b, y.decay_first)
        y.o = plane(f, r, "{b}ssm_out.weight", s.dim, value_dim(s))
        y.conv = plane(f, r, "{b}ssm_conv1d.weight", conv_dim(s), s.taps, true)
        y.out_norm = plane(f, r, "{b}ssm_norm.weight", 1l, s.state, true)
        y.decay = plane(f, r, "{b}ssm_a", 1l, s.value_heads, true)
        y.decay_bias = plane(f, r, "{b}ssm_dt.bias", 1l, s.value_heads, true)
    } else {
        y.q = plane(f, r, "{b}attn_q.weight", 2l * q_dim(s), s.dim)
        y.k = plane(f, r, "{b}attn_k.weight", kv_dim(s), s.dim)
        y.v = plane(f, r, "{b}attn_v.weight", kv_dim(s), s.dim)
        y.o = plane(f, r, "{b}attn_output.weight", s.dim, q_dim(s))
        y.q_norm = plane(f, r, "{b}attn_q_norm.weight", 1l, s.head, true)
        y.k_norm = plane(f, r, "{b}attn_k_norm.weight", 1l, s.head, true)
    }
    y.gate = plane(f, r, "{b}ffn_gate.weight", s.ffn, s.dim)
    y.up = plane(f, r, "{b}ffn_up.weight", s.ffn, s.dim)
    y.down = plane(f, r, "{b}ffn_down.weight", s.dim, s.ffn)
    return y
}

def private read_planes(var f : Qwen35File; var r : Reader) {
    let s = f.shape
    f.embed = plane(f, r, "token_embd.weight", s.vocab, s.dim)
    f.head = gguf_find_tensor(r.meta, "output.weight") < 0 ? f.embed : plane(f, r, "output.weight", s.vocab, s.dim)
    f.out_norm = plane(f, r, "output_norm.weight", 1l, s.dim, true)
    f.layers |> reserve(s.layers)
    for (l in range64(s.layers)) {
        f.layers |> push(read_layer(f, r, l))
    }
    let drafting = "blk.{s.layers}."
    for (t in r.meta.tensors) {
        if (empty(r.why) && !(s.drafts && t.name |> starts_with(drafting)) && !key_exists(r.taken, t.name)) {
            r.why = "the file has a tensor this family does not run: {t.name}"
        }
    }
}

//! the values of an F32 plane, where they are mapped
def f32_values(f : Qwen35File; plane : int) : array<float> {
    let p = f.planes[plane]
    var out : array<float>
    out |> resize(p.values)
    unsafe {
        memcpy(addr(out[0]), reinterpret<uint8 const?>(f.shards[p.shard].base) + int64(p.off), p.values * 4l)
    }
    return <- out
}

//! the file mapped and read; `why` names what keeps it from being served. `words` = its tokenizer too
def open_qwen35(path : string; words : bool = true) : Qwen35File {
    var f = Qwen35File()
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
            f.words = ModelText(arch = clone_string("qwen35"), chat_template_str = clone_string(gguf_str_or(r.meta, head, "tokenizer.chat_template", "")))
        }
    }
    f.why = clone_string(r.why)
    if (empty(f.why) && words) {
        f.words.tok <- load_tokenizer_auto(path)
    }
    return <- f
}

//! the rope's rows for positions 0 .. `ctx`: `rope / 2` cosines and sines each
def rope_rows(f : Qwen35File; ctx : int64; var cosines, sines : array<float>) {
    let at <- [for (p in range64(ctx)); p]
    var inscope plain : array<float>
    build_rope_tabs_rows(cosines, sines, f.shape.theta, 1.0, 1.0, plain, false, at, ctx, f.shape.rope)
}
