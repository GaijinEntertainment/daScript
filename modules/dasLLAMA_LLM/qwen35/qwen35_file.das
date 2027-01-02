options gen2
options _dasllama_internal = true

module qwen35_file shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_chat_template
require dasllama/dasllama_gguf
require dasllama/dasllama_gpu_knee
require dasllama/dasllama_rope
require dasllama/dasllama_safetensors   // hf_snapshot
require dasllama/dasllama_tokenizer
require dasllama/dasllama_weight_file public
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require daslib/fio
require daslib/strings_boost
require math

//! A Qwen3.5 file mapped and read: its shape, where each weight plane lies and its words. No device here; every home of the
//! family starts from this. Most of its layers are deltanets, which carry a state from token to token in place of K/V rows. A dense
//! file and one with routed experts differ in their feed-forward alone, and in the architecture they name: a call that opens one refuses the other.

struct Qwen35Shape {
    layers : int64
    dim : int64
    ffn : int64                 //! with routed experts, of the shared one, which every row goes through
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
    drafts : bool               //! the file has a drafting head
    experts : int64             //! a layer; 0 = the file is dense
    picked : int64              //! ... that a row goes through
    expert_ffn : int64
}

def q_dim(s : Qwen35Shape) : int64 => s.heads * s.head
def kv_dim(s : Qwen35Shape) : int64 => s.kv_heads * s.head
//! a row of keys, or of values, as the cache has it
def row_bytes(s : Qwen35Shape; kv : KVDtype) : uint64 => uint64(kv_row_bytes(kv, kv_dim(s)))
//! what a home keeps its K/V rows as: `unasked` where the settings leave it to the home
def kept_as(how : LlmSettings; unasked : KVDtype = KVDtype.f16) : KVDtype => how.kv == KVDtype.automatic ? unasked : how.kv
def value_dim(s : Qwen35Shape) : int64 => s.value_heads * s.state
def conv_dim(s : Qwen35Shape) : int64 => 2l * s.key_heads * s.state + value_dim(s)     //!< a row's queries, keys and values

//! the rows the decay and write gates' weights are multiplied as. The kernels take 64 at a time: the rows past the two gates'
//! are whatever the file has there, and nobody reads what they come to
def gate_rows(s : Qwen35Shape) : int64 => (2l * s.value_heads + 63l) / 64l * 64l

let ARCH_DENSE = "qwen35"
let ARCH_ROUTED = "qwen35moe"

//! a layer's tensors, each a place in `weights.planes`
struct Qwen35Layer {
    deltanet : bool
    decay_first : bool          //! of the two gates' weights in `v`
    later_scale : float = 1.0   //! the later gate's own factor: `v` has the first one's
    later : int                 //! the later gate, once `split_gates` made it a plane
    nth : int64                 //! its place among the layers of its sort
    attn_norm : int
    ffn_norm : int
    q : int                     //! a head's query, then its output gate; a deltanet's queries, keys and values
    k : int                     //! a deltanet's output gate
    v : int                     //! a deltanet's decay and write gates, in the order the file has them
    o : int
    q_norm : int                //! an attention layer's alone
    k_norm : int
    conv : int                  //! a deltanet's alone, from here on
    out_norm : int
    decay : int
    decay_bias : int
    gate : int                  //! the feed-forward's three; with routed experts the shared one's
    up : int
    down : int
    router : int                //! a row an expert, from here on where there are any
    shared_gate : int           //! the row that says how much of the shared expert goes in
    expert_gate : int           //! every expert's rows, one expert after another
    expert_up : int
    expert_down : int
    expert_gate_scales : int = -1       //! a factor an expert, where the file has them
    expert_up_scales : int = -1
    expert_down_scales : int = -1
}

//! The drafting head: from a token and what the trunk made of the row before it, the row a layer of its own takes on. What
//! comes out, normed, is the next draft's row before it, and the token table's to score
struct Qwen35Head {
    layer : Qwen35Layer = Qwen35Layer()     //! an attention
    token_norm : int
    row_norm : int
    join : int                  //! two rows side by side into one
    out_norm : int
}

struct Qwen35File {
    why : string                //! why it is not served; empty = everything below stands
    shape : Qwen35Shape
    weights : WeightFile
    embed : int
    head : int                  //! the token table itself where the file ties them
    out_norm : int
    layers : array<Qwen35Layer>
    drafter : Qwen35Head = Qwen35Head()     //! where it was asked for and `shape.drafts`
    beside : string             //! the file its drafting head lies in, "" = the model's own
    headless : string           //! why a drafting head there is was left out, "" = it was not
    words : ModelText = ModelText()
}

//! planes `a` and `b` lie side by side in the file, and as many bytes as `values` take from the first of them on are there
def private one_run(f : WeightFile; a, b : FilePlane; values : int64) : bool {
    let one = disk_bytes(a, a.values)
    return a.shard == b.shard && (a.off + one == b.off || b.off + one == a.off) && min(a.off, b.off) + disk_bytes(a, values) <= f.shards[a.shard].bytes
}

//! the weights of a deltanet's decay and write gates as one plane of `gate_rows`: a folder's are put side by side by the bake, and a GGUF's, where they
//! do not lie so with the plane's bytes behind them, by a copy
def private read_gates(var f : Qwen35File; var r : PlaneReader; layer : string; var y : Qwen35Layer) {
    let s = f.shape
    let decay = gguf_find_tensor(r.meta, "{layer}ssm_alpha.weight")
    let write = gguf_find_tensor(r.meta, "{layer}ssm_beta.weight")
    let folder = r.meta.hf_snapshot
    let norm = decay >= 0 && r.meta.tensors[decay].ggml_type == GGML_TYPE_F32 && !folder
    let at = plane(f.weights, r, "{layer}ssm_alpha.weight", s.value_heads, s.dim, norm)
    let to = plane(f.weights, r, "{layer}ssm_beta.weight", s.value_heads, s.dim, norm)
    return if (!empty(r.why))
    if (r.meta.tensors[decay].ggml_type != r.meta.tensors[write].ggml_type) {
        r.why = "{layer}ssm_alpha.weight and {layer}ssm_beta.weight are not in one format"
        return
    }
    let values = gate_rows(s) * s.dim
    if (!folder && !one_run(f.weights, f.weights.planes[at], f.weights.planes[to], values)) {
        bring_together(f.weights, at, to, values)
    }
    let a = f.weights.planes[at]
    let b = f.weights.planes[to]
    y.v = at
    y.decay_first = a.off < b.off
    y.later_scale = y.decay_first ? b.scale : a.scale
    if (folder) {
        y.decay_first = true
        y.later_scale = b.scale
        join_rows(f.weights, at, to, values)
        return
    }
    f.weights.planes |> pop()
    var both & = unsafe(f.weights.planes[at])
    both.off = min(a.off, b.off)
    both.scale = y.decay_first ? a.scale : b.scale
    both.values = values
}

//! for a home that bakes the two gates apart: quantized ones become a plane each, F32 ones stay the one run their kernels read
def split_gates(var f : Qwen35File) {
    let values = f.shape.value_heads * f.shape.dim
    for (y in f.layers) {
        continue if (!y.deltanet)
        var first & = unsafe(f.weights.planes[y.v])
        first.values = first.norm ? 2l * values : values
        continue if (first.norm)
        var later = first
        if (first.tensor >= 0) {        // a folder's
            later.tensor = first.after
            later.after = -1
            first.after = -1
        }
        later.off += disk_bytes(first, values)
        later.scale = y.later_scale
        y.later = length(f.weights.planes)
        f.weights.planes |> push(later)
    }
}

//! what a file says of its router that the drivers do otherwise: they pick by a softmax, and what a row's picks weigh sums to one
def private refuse_routing(m : GGUFMeta; bytes : array<uint8> | #) : string {
    let gating = gguf_int_or(m, bytes, "{ARCH_ROUTED}.expert_gating_func", 1l)
    return "a router of gating function {gating}: only a softmax, 1, is served" if (gating != 1l)
    return "a router whose picks' weights stay as they are: only ones made to sum to one are served" if (gguf_int_or(m, bytes, "{ARCH_ROUTED}.expert_weights_norm", 1l) == 0l)
    let scale = gguf_f32_or(m, bytes, "{ARCH_ROUTED}.expert_weights_scale", 1.0)
    return scale == 0.0 || scale == 1.0 ? "" : "a router whose picks' weights are multiplied by {scale}: only ones as they are are served"
}

//! `arch` = what the file has to be, and what its keys are named after
def private read_shape(m : GGUFMeta; bytes : array<uint8> | #; arch : string; var why : string&) : Qwen35Shape {
    let named = gguf_str_or(m, bytes, "general.architecture", "")
    if (named != arch) {
        why = "the file is a {named}, not a {arch}"
        return Qwen35Shape()
    }
    var keys <- ["block_count", "embedding_length", "attention.head_count", "attention.head_count_kv", "attention.key_length", "context_length",
        "rope.dimension_count", "ssm.conv_kernel", "ssm.state_size", "ssm.group_count", "ssm.time_step_rank", "ssm.inner_size"]
    let routed = arch == ARCH_ROUTED
    let ffn_key = routed ? "expert_shared_feed_forward_length" : "feed_forward_length"
    keys |> push(ffn_key)
    if (routed) {
        keys |> push_from(["expert_count", "expert_used_count", "expert_feed_forward_length"])
    }
    for (key in keys) {
        if (!gguf_has(m, "{arch}.{key}")) {
            why = "the file has no {arch}.{key}"
            return Qwen35Shape()
        }
        let n = gguf_int(m, bytes, "{arch}.{key}")
        if (n < 1l) {
            why = "{arch}.{key} is {n}"
            return Qwen35Shape()
        }
    }
    let at = gguf_find_tensor(m, "token_embd.weight")
    if (at < 0 || length(m.tensors[at].dims) < 2) {
        why = "the file has no token table"
        return Qwen35Shape()
    }
    let drafts = gguf_int_or(m, bytes, "{arch}.nextn_predict_layers", 0l)     // a head in a file of its own is none of these layers
    var s = Qwen35Shape(layers = gguf_int(m, bytes, "{arch}.block_count") - drafts, dim = gguf_int(m, bytes, "{arch}.embedding_length"),
        ffn = gguf_int(m, bytes, "{arch}.{ffn_key}"), heads = gguf_int(m, bytes, "{arch}.attention.head_count"),
        kv_heads = gguf_int(m, bytes, "{arch}.attention.head_count_kv"), head = gguf_int(m, bytes, "{arch}.attention.key_length"),
        vocab = m.tensors[at].dims[1], max_ctx = gguf_int(m, bytes, "{arch}.context_length"), rope = gguf_int(m, bytes, "{arch}.rope.dimension_count"),
        eps = gguf_f32_or(m, bytes, "{arch}.attention.layer_norm_rms_epsilon", 1.0e-6), theta = gguf_f32_or(m, bytes, "{arch}.rope.freq_base", 10000000.0),
        state = gguf_int(m, bytes, "{arch}.ssm.state_size"), value_heads = gguf_int(m, bytes, "{arch}.ssm.time_step_rank"),
        key_heads = gguf_int(m, bytes, "{arch}.ssm.group_count"), taps = gguf_int(m, bytes, "{arch}.ssm.conv_kernel"), drafts = drafts + m.nextn_sidecar > 0l)
    if (routed) {
        s.experts = gguf_int(m, bytes, "{arch}.expert_count")
        s.picked = gguf_int(m, bytes, "{arch}.expert_used_count")
        s.expert_ffn = gguf_int(m, bytes, "{arch}.expert_feed_forward_length")
        why = refuse_routing(m, bytes)
    }
    let scaling = gguf_str_or(m, bytes, "{arch}.rope.scaling.type", "none")
    if (!empty(why)) {
        return s
    }
    if (drafts < 0l || s.layers < 1l) {
        why = "{drafts} of the file's {s.layers + drafts} layers are for drafting"
    } elif (value_dim(s) != gguf_int(m, bytes, "{arch}.ssm.inner_size")) {
        why = "{s.value_heads} value heads of {s.state} do not make the file's inner size"
    } elif (s.rope > s.head || s.rope % 2l != 0l) {
        why = "a rope over {s.rope} of a head's {s.head} values"
    } elif (scaling != "none") {
        why = "{scaling} rope scaling is not served"
    } elif (s.picked > s.experts) {
        why = "a row goes to {s.picked} of {s.experts} experts"
    }
    return s
}

def private read_layer(var f : Qwen35File; var r : PlaneReader; l : int64) : Qwen35Layer {
    let s = f.shape
    let b = "blk.{l}."
    var y = Qwen35Layer(deltanet = gguf_find_tensor(r.meta, "{b}attn_qkv.weight") >= 0)
    for (was in f.layers) {
        y.nth += was.deltanet == y.deltanet ? 1l : 0l
    }
    y.attn_norm = plane(f.weights, r, "{b}attn_norm.weight", 1l, s.dim, true)
    y.ffn_norm = plane(f.weights, r, "{b}post_attention_norm.weight", 1l, s.dim, true)
    if (y.deltanet) {
        y.q = plane(f.weights, r, "{b}attn_qkv.weight", conv_dim(s), s.dim)
        y.k = plane(f.weights, r, "{b}attn_gate.weight", value_dim(s), s.dim)
        read_gates(f, r, b, y)
        y.o = plane(f.weights, r, "{b}ssm_out.weight", s.dim, value_dim(s))
        y.conv = plane(f.weights, r, "{b}ssm_conv1d.weight", conv_dim(s), s.taps, true)
        y.out_norm = plane(f.weights, r, "{b}ssm_norm.weight", 1l, s.state, true)
        y.decay = plane(f.weights, r, "{b}ssm_a", 1l, s.value_heads, true)
        y.decay_bias = plane(f.weights, r, "{b}ssm_dt.bias", 1l, s.value_heads, true)
    } else {
        y.q = plane(f.weights, r, "{b}attn_q.weight", 2l * q_dim(s), s.dim)
        y.k = plane(f.weights, r, "{b}attn_k.weight", kv_dim(s), s.dim)
        y.v = plane(f.weights, r, "{b}attn_v.weight", kv_dim(s), s.dim)
        y.o = plane(f.weights, r, "{b}attn_output.weight", s.dim, q_dim(s))
        y.q_norm = plane(f.weights, r, "{b}attn_q_norm.weight", 1l, s.head, true)
        y.k_norm = plane(f.weights, r, "{b}attn_k_norm.weight", 1l, s.head, true)
        if (empty(r.why) && f.weights.planes[y.q_norm].shard != f.weights.planes[y.k_norm].shard) {
            bring_together(f.weights, y.q_norm, y.k_norm, 2l * s.head)
        }
    }
    let suffix = s.experts > 0l ? "_shexp" : ""
    y.gate = plane(f.weights, r, "{b}ffn_gate{suffix}.weight", s.ffn, s.dim)
    y.up = plane(f.weights, r, "{b}ffn_up{suffix}.weight", s.ffn, s.dim)
    y.down = plane(f.weights, r, "{b}ffn_down{suffix}.weight", s.dim, s.ffn)
    if (s.experts > 0l) {
        y.router = exact_plane(f.weights, r, "{b}ffn_gate_inp.weight", s.experts, s.dim)
        y.shared_gate = exact_plane(f.weights, r, "{b}ffn_gate_inp_shexp.weight", 1l, s.dim)
        y.expert_gate = plane(f.weights, r, "{b}ffn_gate_exps.weight", s.experts * s.expert_ffn, s.dim, false, s.experts)
        y.expert_up = plane(f.weights, r, "{b}ffn_up_exps.weight", s.experts * s.expert_ffn, s.dim, false, s.experts)
        y.expert_down = plane(f.weights, r, "{b}ffn_down_exps.weight", s.experts * s.dim, s.expert_ffn, false, s.experts)
        y.expert_gate_scales = part_scales(f.weights, r, y.expert_gate, "{b}ffn_gate_exps.weight", s.experts)
        y.expert_up_scales = part_scales(f.weights, r, y.expert_up, "{b}ffn_up_exps.weight", s.experts)
        y.expert_down_scales = part_scales(f.weights, r, y.expert_down, "{b}ffn_down_exps.weight", s.experts)
    }
    return y
}

def private read_head(var f : Qwen35File; var r : PlaneReader) {
    let s = f.shape
    let b = "blk.{s.layers}."
    f.weights.apart = long_length(f.weights.planes)
    f.drafter.layer = read_layer(f, r, s.layers)
    f.drafter.token_norm = plane(f.weights, r, "{b}nextn.enorm.weight", 1l, s.dim, true)
    f.drafter.row_norm = plane(f.weights, r, "{b}nextn.hnorm.weight", 1l, s.dim, true)
    f.drafter.join = plane(f.weights, r, "{b}nextn.eh_proj.weight", s.dim, 2l * s.dim)
    f.drafter.out_norm = plane(f.weights, r, "{b}nextn.shared_head_norm.weight", 1l, s.dim, true)
    if (f.drafter.layer.deltanet) {
        refuse(r, "the drafting head's layer is a deltanet")
    }
}

//! leaves the drafting head out of a file that was read with it
def drop_head(var f : Qwen35File) {
    f.weights.planes |> resize(f.weights.apart)
    f.shape.drafts = false
}

//! `own` = the model's shards: past them lies the drafting head's file; `split` = its deltanets' two gates apart. The head's planes come last
def private read_planes(var f : Qwen35File; var r : PlaneReader; head, split : bool; own : int) {
    let s = f.shape
    let words_at = gguf_find_tensor(r.meta, "output.weight")
    let tied = words_at < 0 || r.meta.tensors[words_at].shard >= own     // the table there is the head's file's copy, not this model's
    f.embed = plane(f.weights, r, "token_embd.weight", s.vocab, s.dim)
    f.head = tied ? f.embed : plane(f.weights, r, "output.weight", s.vocab, s.dim)
    f.out_norm = plane(f.weights, r, "output_norm.weight", 1l, s.dim, true)
    f.layers |> reserve(s.layers)
    for (l in range64(s.layers)) {
        f.layers |> push(read_layer(f, r, l))
    }
    if (empty(r.why) && layers_of(f, true) == 0l) {
        r.why = "the file has no deltanet layer"
    }
    if (split && empty(r.why)) {
        split_gates(f)
    }
    if (head && s.drafts) {
        read_head(f, r)
    }
    let drafting = "blk.{s.layers}."
    refuse_leftovers(r) $(name) => (s.drafts && !head && name |> starts_with(drafting)) || (tied && name == "output.weight")
}

//! the file mapped and read; `why` names what keeps it from being served. `words` = its tokenizer too; `drafter` = its drafting head, off
//! the file `beside` where that names one; `split` = its deltanets' two gates apart; `arch` = the architecture it has to name
def open_qwen35(path : string; words : bool = true; drafter : bool = false; beside : string = ""; split : bool = false; arch : string = ARCH_DENSE) : Qwen35File {
    var f = Qwen35File(beside = clone_string(beside))
    f.why = read_weights(f.weights, path, beside) $(var r, head) {
        f.shape = read_shape(r.meta, head, arch, r.why)
        if (!empty(beside) && r.meta.nextn_sidecar != 1l) {
            refuse(r, gguf_int_or(r.meta, head, "{arch}.nextn_predict_layers", 0l) > 0l ? "the file has a drafting head of its own" : "{base_name(beside)} has no drafting head")
        }
        if (empty(r.why)) {
            read_planes(f, r, drafter, split, length(f.weights.shards) - (empty(beside) ? 0 : 1))
        }
        if (empty(r.why)) {
            f.words = ModelText(arch = clone_string(arch), chat_template_str = clone_string(gguf_str_or(r.meta, head, "tokenizer.chat_template", "")))
        }
    }
    if (empty(f.why) && words) {
        f.words.tok <- load_tokenizer_auto(path)
    }
    return <- f
}

//! ... of a file with routed experts
def open_qwen35moe(path : string; words : bool = true; drafter : bool = false; beside : string = ""; split : bool = false) : Qwen35File =>
    open_qwen35(path, words, drafter, beside, split, ARCH_ROUTED)

//! the file at `path`, its deltanets' two gates apart
def open_split(path : string; words : bool) : Qwen35File => open_qwen35(path, words, false, "", true)

//! ... with routed experts
def open_split_moe(path : string; words : bool) : Qwen35File => open_qwen35moe(path, words, false, "", true)

//! a dense Qwen3.5 or later: the routed ones name another architecture
def is_qwen35(path : string) : bool => weights_arch(path) == ARCH_DENSE

//! ... one with routed experts
def is_qwen35moe(path : string) : bool => weights_arch(path) == ARCH_ROUTED

//! a small model that drafts a block of tokens at once, in a file of its own: no drafting head
def is_dflash(path : string) : bool => !empty(path) && weights_arch(path) == "dflash"

//! The file with its drafting head, its own or one beside it, for a driver that drafts; `why` = what `refuse` says of it, "" = nothing.
//! A head the driver cannot run keeps the file from being served only where it is asked for
def open_to_draft(path : string; how : LlmSettings; words, split : bool; refuse : block<(f : Qwen35File) : string>) : Qwen35File =>
    open_drafting(path, how, words, split, ARCH_DENSE, refuse)

//! ... of a model with routed experts
def open_routed_to_draft(path : string; how : LlmSettings; words : bool; refuse : block<(f : Qwen35File) : string>) : Qwen35File =>
    open_drafting(path, how, words, false, ARCH_ROUTED, refuse)

def private open_drafting(path : string; how : LlmSettings; words, split : bool; arch : string; refuse : block<(f : Qwen35File) : string>) : Qwen35File {
    var f <- open_qwen35(path, words, true, head_beside(path, how), split, arch)
    f.why = empty(f.why) ? invoke(refuse, f) : f.why
    if (empty(f.why) || how.must_draft || (how.drafts != 0l && !empty(how.drafter))) return <- f
    var plain <- open_qwen35(path, words, false, "", split, arch)
    plain.shape.drafts = false
    plain.why = empty(plain.why) ? invoke(refuse, plain) : plain.why
    plain.headless = how.drafts == 0l ? "" : clone_string(f.why)
    unmap(f.weights)
    return <- plain
}

//! the drafting head that lies in a file of its own: the settings' drafter where that is one, else the one published beside a `path` that
//! has none. With no drafts wanted too: one image of the model stands for both
def private head_beside(path : string; how : LlmSettings) : string {
    return how.drafter if (!empty(how.drafter) && !is_dflash(how.drafter))
    return "" if (hf_snapshot(path))
    let first = gguf_head_part(path)
    return gguf_file_int(first, "{gguf_file_arch(first)}.nextn_predict_layers", 0l) > 0l ? "" : mtp_head_sidecar(first)
}

let private DRAFT_IDS = 98304l

//! The token ids a draft is picked from, the lowest: a vocabulary lists its tokens by how common they are, and reading the whole output
//! table for each draft costs more than the rare ones past these bring. `DASLLAMA_DRAFT_ROWS` names another count
def draft_ids(s : Qwen35Shape) : int64 => draft_rows_of(draft_rows_asked(), DRAFT_IDS, s.vocab)

//! "" = the file has a drafting head, or none is demanded
def refuse_headless(f : Qwen35File; how : LlmSettings) : string =>
    how.must_draft && !f.shape.drafts ? "the file has no drafting head, and there is none beside it" : ""

//! the places of the slots' own states and their checkpoints
def own_places(p : MemPlan) : int64 => p.streams * (1l + p.checkpoints)

//! ... and with them the extra cache's
def state_places(p : MemPlan) : int64 => own_places(p) + p.extra_checkpoints

//! the place of a slot's checkpoint, or of its own state (-1); slot -1 is the extra cache: its states alone
def state_place(p : MemPlan; slot, save : int64) : int64 {
    return own_places(p) + save if (slot < 0l)
    return save < 0l ? slot : p.streams + slot * p.checkpoints + save
}

//! the place of a block drafter's rows: a slot's own, or, slot -1, those kept beside state `save` of the extra cache
def ring_place(p : MemPlan; slot, save : int64) : int64 => slot < 0l ? p.streams + save : slot

//! row `row` of a slot where every slot's rows stand one after another, `ctx` each, and the extra cache's, slot -1, past them
def slot_row(p : MemPlan; slot, row : int64) : int64 => (slot < 0l ? p.streams : slot) * p.ctx + row

//! the values of a deltanet's state, and of the rows its convolution reaches back to
def state_floats(s : Qwen35Shape) : int64 => value_dim(s) * s.state
def history_floats(s : Qwen35Shape) : int64 => conv_dim(s) * (s.taps - 1l)

//! the rope's rows for positions 0 .. `ctx`: `rope / 2` cosines and sines each
def rope_rows(f : Qwen35File; ctx : int64; var cosines, sines : array<float>) {
    let at <- [for (p in range64(ctx)); p]
    var inscope plain : array<float>
    build_rope_tabs_rows(cosines, sines, f.shape.theta, 1.0, 1.0, plain, false, at, ctx, f.shape.rope)
}

def layers_of(f : Qwen35File; deltanet : bool) : int64 {
    var n = 0l
    for (y in f.layers) {
        n += y.deltanet == deltanet ? 1l : 0l
    }
    return n
}

//! the file's words, as the server asks a model for them
class Qwen35Text : LlmText {
    @do_not_delete said : ModelText const?      //!< the file's
    def override const words : ModelText const? => said
}
