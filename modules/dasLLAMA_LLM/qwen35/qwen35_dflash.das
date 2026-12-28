options gen2
options _dasllama_internal = true

module qwen35_dflash shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gguf
require dasllama/dasllama_weight_file public
require qwen35/qwen35_file
require dasllama_llm/dasllama_llm
require daslib/fio
require math

//! A DFlash2 file mapped and read: the small model that drafts a block of tokens at once. Its rows are the token to feed and a mask
//! for each token to draft; they attend to each other and to what a few of the trunk's layers made of the last rows it read. The
//! token table and the output table are the trunk's. What each row gives is a list of candidates, and a walk over the lists picks
//! one a row by how it follows the one before. No device here

struct DflashShape {
    layers : int64
    dim : int64
    ffn : int64
    heads : int64
    kv_heads : int64
    head : int64                //! values a head
    vocab : int64
    eps : float
    theta : float
    rows : int64                //! ... of a pass: the token to feed, then a mask for each token to draft
    mask : int64                //! the token id of the rows to draft
    window : int64              //! the positions a row reaches back to, its own included
    causal : bool
    group : int64               //! the values of a row that share a factor of its mix with the row before
    rank : int64                //! the width of the selector's tables
    top : int64                 //! the candidates of a row
}

def q_dim(s : DflashShape) : int64 => s.heads * s.head
def kv_dim(s : DflashShape) : int64 => s.kv_heads * s.head

//! a row's factors for the mix with the row before: two sides of a sublayer, two rows, a factor a group
def mix_dim(s : DflashShape) : int64 => 4l * (s.dim / s.group)

//! a layer's tensors, each a place in `weights.planes`
struct DflashLayer {
    attn_norm : int
    ffn_norm : int
    q : int
    k : int
    v : int
    o : int
    q_norm : int
    k_norm : int
    attn_mix : int              //! a row's factors, and the ones every row has
    attn_base : int
    ffn_mix : int
    ffn_base : int
    gate : int
    up : int
    down : int
}

struct DflashFile {
    path : string
    why : string                //! why it does not draft; empty = everything below stands
    shape : DflashShape
    weights : WeightFile
    reads : array<int64>        //! the trunk's layers whose rows it reads
    join : int                  //! a row of each of them, side by side, into one
    join_norm : int
    out_norm : int
    select : int                //! a row into the selector's width
    before : int                //! the selector's tables: a token as the one before, and as the one that follows
    after : int
    layers : array<DflashLayer>
}

//! the values of a row of each of the trunk's layers it reads, side by side
def wide_dim(f : DflashFile) : int64 => long_length(f.reads) * f.shape.dim

//! which part of such a row trunk layer `l` is; -1 = none
def part_of(f : DflashFile; l : int64) : int64 => long_find_index(f.reads, l)

//! the settings the trunk's own file is opened under where a DFlash file drafts for it: one image of the trunk stands with it and without
def without_dflash(how : LlmSettings) : LlmSettings {
    var alone = how
    if (is_dflash(how.drafter)) {
        alone.drafter = ""
        alone.drafts = 0l
        alone.must_draft = false
    }
    return alone
}

def private read_dflash_shape(var f : DflashFile; m : GGUFMeta; bytes : array<uint8> | #) : string {
    let arch = gguf_str_or(m, bytes, "general.architecture", "")
    if (arch != "dflash") return "the file is a {arch}, not a dflash"
    for (key in ["block_count", "embedding_length", "feed_forward_length", "attention.head_count", "attention.head_count_kv", "attention.key_length", "block_size",
            "attention.sliding_window", "conv_kernel_size", "conv_group_size", "selector_rank", "selector_top_k"]) {
        if (!gguf_has(m, "dflash.{key}")) return "the file has no dflash.{key}"
        let n = gguf_int(m, bytes, "dflash.{key}")
        if (n < 1l) return "dflash.{key} is {n}"
    }
    let at = gguf_find_tensor(m, "selector_successor.weight")
    if (at < 0 || length(m.tensors[at].dims) < 2) return "the file has no selector_successor.weight"
    if (!gguf_is_array(m, "dflash.target_layers")) return "the file has no dflash.target_layers"
    let taps = gguf_int(m, bytes, "dflash.conv_kernel_size")
    if (taps != 2l) return "a mix of {taps} rows: 2 are served"
    f.shape = DflashShape(layers = gguf_int(m, bytes, "dflash.block_count"), dim = gguf_int(m, bytes, "dflash.embedding_length"),
        ffn = gguf_int(m, bytes, "dflash.feed_forward_length"), heads = gguf_int(m, bytes, "dflash.attention.head_count"),
        kv_heads = gguf_int(m, bytes, "dflash.attention.head_count_kv"), head = gguf_int(m, bytes, "dflash.attention.key_length"),
        vocab = m.tensors[at].dims[1], eps = gguf_f32_or(m, bytes, "dflash.attention.layer_norm_rms_epsilon", 1.0e-6),
        theta = gguf_f32_or(m, bytes, "dflash.rope.freq_base", 10000000.0), rows = gguf_int(m, bytes, "dflash.block_size"),
        mask = gguf_int_or(m, bytes, "tokenizer.ggml.mask_token_id", -1l), window = gguf_int(m, bytes, "dflash.attention.sliding_window"),
        causal = gguf_bool_or(m, bytes, "dflash.attention.causal", false), group = gguf_int(m, bytes, "dflash.conv_group_size"),
        rank = gguf_int(m, bytes, "dflash.selector_rank"), top = gguf_int(m, bytes, "dflash.selector_top_k"))
    f.reads <- [for (l in gguf_int_array(m, bytes, "dflash.target_layers")); l - 1l]      // the file counts a layer's output from one
    if (gguf_is_array(m, "dflash.attention.sliding_window_pattern")) {
        for (slides in gguf_int_array(m, bytes, "dflash.attention.sliding_window_pattern")) {
            if (slides == 0l) return "a layer that reaches back over the whole context: a window is served"
        }
    }
    let scaling = gguf_str_or(m, bytes, "dflash.rope.scaling.type", "none")
    return scaling != "none" ? "{scaling} rope scaling is not served" : ""
}

//! what keeps a file from drafting for `trunk`
def private refuse_for(f : DflashFile; trunk : Qwen35Shape) : string {
    let s & = unsafe(f.shape)
    if (s.dim != trunk.dim || s.vocab != trunk.vocab) return "it drafts for a model of {s.dim} values a row and {s.vocab} tokens, and this one has {trunk.dim} and {trunk.vocab}"
    if (s.rows < 2l) return "a block of {s.rows} rows"
    if (s.mask < 0l || s.mask >= s.vocab) return "no token stands for a row to draft"
    if (s.heads % s.kv_heads != 0l) return "{s.heads} heads over {s.kv_heads}"
    if (s.dim % s.group != 0l) return "groups of {s.group} in a row of {s.dim}"
    if (empty(f.reads)) return "it reads none of the model's layers"
    var last = -1l
    for (l in f.reads) {
        if (l <= last || l >= trunk.layers) return "it reads layer {l + 1l} of a model of {trunk.layers}"
        last = l
    }
    return ""
}

def private read_dflash_layer(var f : DflashFile; var r : PlaneReader; l : int64) : DflashLayer {
    let s = f.shape
    let b = "blk.{l}."
    var y : DflashLayer   // nolint:STYLE013 - a plane's place is the order it is read in: a constructor's argument order is undefined
    y.attn_norm = plane(f.weights, r, "{b}attn_norm.weight", 1l, s.dim, true)
    y.ffn_norm = plane(f.weights, r, "{b}ffn_norm.weight", 1l, s.dim, true)
    y.q = plane(f.weights, r, "{b}attn_q.weight", q_dim(s), s.dim)
    y.k = plane(f.weights, r, "{b}attn_k.weight", kv_dim(s), s.dim)
    y.v = plane(f.weights, r, "{b}attn_v.weight", kv_dim(s), s.dim)
    y.o = plane(f.weights, r, "{b}attn_output.weight", s.dim, q_dim(s))
    y.q_norm = plane(f.weights, r, "{b}attn_q_norm.weight", 1l, s.head, true)
    y.k_norm = plane(f.weights, r, "{b}attn_k_norm.weight", 1l, s.head, true)
    y.attn_mix = plane(f.weights, r, "{b}attn_conv_proj.weight", mix_dim(s), s.dim)
    y.attn_base = plane(f.weights, r, "{b}attn_conv_base", 4l, s.dim, true)
    y.ffn_mix = plane(f.weights, r, "{b}ffn_conv_proj.weight", mix_dim(s), s.dim)
    y.ffn_base = plane(f.weights, r, "{b}ffn_conv_base", 4l, s.dim, true)
    y.gate = plane(f.weights, r, "{b}ffn_gate.weight", s.ffn, s.dim)
    y.up = plane(f.weights, r, "{b}ffn_up.weight", s.ffn, s.dim)
    y.down = plane(f.weights, r, "{b}ffn_down.weight", s.dim, s.ffn)
    return y
}

//! one of the selector's tables: its rows are looked up, never multiplied
def private read_book(var f : DflashFile; var r : PlaneReader; name : string) : int {
    let at = plane(f.weights, r, name, f.shape.vocab, f.shape.rank)
    if (empty(r.why)) {
        f.weights.planes[at].book = true
    }
    return at
}

//! the file mapped and read; `why` names what keeps it from drafting for `trunk`
def open_dflash(path : string; trunk : Qwen35Shape) : DflashFile {
    var f = DflashFile(path = clone_string(path))
    f.why = read_weights(f.weights, path, "") $(var r, head) {
        r.why = read_dflash_shape(f, r.meta, head)
        if (empty(r.why)) {
            r.why = refuse_for(f, trunk)
        }
        if (empty(r.why)) {
            let s = f.shape
            f.join = plane(f.weights, r, "fc.weight", s.dim, wide_dim(f))
            f.join_norm = plane(f.weights, r, "enc.output_norm.weight", 1l, s.dim, true)
            f.layers |> reserve(s.layers)
            for (l in range64(s.layers)) {
                f.layers |> push(read_dflash_layer(f, r, l))
            }
            f.out_norm = plane(f.weights, r, "output_norm.weight", 1l, s.dim, true)
            f.select = plane(f.weights, r, "selector_hidden.weight", s.rank, s.dim)
            f.before = read_book(f, r, "selector_predecessor.weight")
            f.after = read_book(f, r, "selector_successor.weight")
            refuse_leftovers(r) $(_name) => false
        }
    }
    if (!empty(f.why)) {
        f.why = "{base_name(path)}: {f.why}"
    }
    return <- f
}

//! The rows a stream's ring was given, `lo .. to`. A row's place is its position in the window's length, so a row written takes the place of
//! the one a window before it: `go_on` and `first_seen` cut the span to the rows that stand
struct DflashSeen {
    lo : int64
    to : int64
}

//! the stream goes on from row `pos`: the rows past it are void, and they took the places of some ahead of it; ahead of a gap nothing is read
def go_on(var seen : DflashSeen; pos, window : int64) {
    let stands = max(seen.lo, seen.to - window)
    seen.lo = pos > seen.to ? pos : min(stands, pos)
    seen.to = pos
}

//! ... of a ring that is copied to go on from row `pos`
def seen_from(seen : DflashSeen; pos, window : int64) : DflashSeen {
    var at = seen
    go_on(at, pos, window)
    return at
}

//! the first position a block of `rows` rows from `pos` on attends to
def first_seen(seen : DflashSeen; s : DflashShape; pos : int64) : int64 {
    let kept = max(seen.lo, pos + s.rows - s.window)
    return min(kept, pos)
}

//! ... and how many of a prefill pass's rows, its last ones, a ring is to have: the drafter reaches back a window from the prompt's end
def rows_in_reach(s : DflashShape; prompt, pos, rows : int64) : int64 => clamp(pos + rows - (prompt - s.window), 0l, rows)

//! the bytes of one position in a stream's ring, its keys and its values as halves, and those of a ring on a card
def dflash_ring_row_bytes(s : DflashShape) : int64 => s.layers * kv_dim(s) * 4l
def dflash_ring_bytes(s : DflashShape) : uint64 => uint64(s.window * dflash_ring_row_bytes(s))

let DFLASH_HALF_SCALE = 1.0 / 16.0      //! what a window's rows are multiplied by to fit in halves; the norm past the join undoes it

//! how fast each pair of a head turns
def dflash_turns(s : DflashShape) : array<float> {
    let half = s.head / 2l
    return <- [for (i in range64(half)); pow(s.theta, -float(i) / float(half))]
}

//! the tokens a round drafts: as many as the settings say, or as the block has rows behind the token fed
def drafts_of(s : DflashShape; how : LlmSettings) : int64 => min(how.drafts < 0l ? s.rows : how.drafts, s.rows - 1l)

//! rows of a pass that follow each other in one stream
struct DflashRows {
    slot : int64
    rows : int64
    pos : int64
    row0 : int64                //! the first one's place among the rows on their way into the rings
    from : int64                //! ... and among all rows of the pass
}

def rows_of(runs : array<DflashRows>) : int64 {
    var rows = 0l
    for (r in runs) {
        rows += r.rows
    }
    return rows
}

//! each stream's `seen` goes on past its run, which stands in its ring now
def mark_kept(var seen : array<DflashSeen>; runs : array<DflashRows>; window : int64) {
    for (r in runs) {
        go_on(seen[r.slot], r.pos, window)
        seen[r.slot].to = r.pos + r.rows
    }
}
