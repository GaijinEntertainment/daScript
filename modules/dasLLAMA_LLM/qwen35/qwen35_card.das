options gen2
options _dasllama_internal = true

module qwen35_card shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gpu_kernels_common   // GkQknRopeArgs
require dasllama/dasllama_gpu_kernels_discrete   // TOK_META_BYTES
require dasllama/dasllama_gpu_math   // DN_MAX_DCONV
require dasllama/dasllama_gpu_planes
require dasllama/dasllama_gpu_tier   // the layout of a landing
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require dasllama_llm/dasllama_slots   // Draws
require qwen35/qwen35_file
require daslib/linq
require daslib/math_boost   // round_up
require math

//! What the family's drivers for a card with memory of its own hold alike: the sizes of a pass, what a stream keeps and where a
//! deltanet's numbers lie, the plan, and what a file must be. No card is asked and nothing is launched.

let WINDOW = 1024l              //!< the rows of one prefill pass
let SEGMENTS = 8l               //!< the streams of one
let STEP_ROWS = 16l             //!< ... and of one decode pass
let HEAD = 256l                 //!< the one width of an attention head this family has
let STATE = 128l                //!< ... and of a deltanet's
let OPENER = 16l                //!< the last tokens of a prompt its next turn may write otherwise: the reply's opener

//! one stream's rows in a prefill pass
struct Segment {
    slot : int64
    row0 : int64
    rows : int64
    start : int64                       //!< the position of its first row
    ends : bool                         //!< its last row ends the prompt: that row's logits are the answer
    save : int64 = -1l                  //!< the checkpoint to leave after its last row
}

//! the pieces a head's keys are walked in by a step, each by a workgroup of its own
struct KeyPieces {
    count : int64
    tile : bool                         //!< by the prompt's kernel, on one row over many keys
}

//! what tells one shape of step from another: a step of a shape is recorded once
def step_key(run : MulRun; draws : Draws; pieces : KeyPieces) : int64 =>
    ((run.rows * 1024l + pieces.count) * 2l + (pieces.tile ? 1l : 0l)) * 8l + int64(uint(draws))

let TOK_WORDS = TOK_META_BYTES / 4l     //!< the words that place a step's row

//! What the host hands a step: a row's place, its token, its rope, then what a row drawn from its largest logits asks for; in words.
//! A window's rows are handed over in the same memory
def top_asks_word(s : Qwen35Shape) : int64 => STEP_ROWS * (TOK_WORDS + 1l + s.rope)
def desk_in_bytes(s : Qwen35Shape) : int64 => max(WINDOW * (1l + s.rope), top_asks_word(s) + STEP_ROWS * SEL_WORDS) * 4l

//! ... and what a step hands back: each row's best token, its logits, then its largest ones (`SelLanding`, four planes); in bytes
def top_byte(s : Qwen35Shape; plane : int64) : int64 => STEP_ROWS * (1l + s.vocab) * 4l + cls_sel_plane_off(plane, STEP_ROWS)
def desk_out_bytes(s : Qwen35Shape) : int64 => top_byte(s, SEL_PLANES)

//! the floats of an attention's partial sums, a step's rows in up to `DA_NSPLIT_MAX` pieces each, or one row in up to `tile_pieces`
def part_floats(s : Qwen35Shape; tile_pieces : int64) : int64 => s.heads * max(DA_NSPLIT_MAX * STEP_ROWS, tile_pieces) * (HEAD + 2l)

//! a row of keys, or of values, in halves
def row_bytes(s : Qwen35Shape) : uint64 => uint64(kv_dim(s)) * 2ul

//! a deltanet's state in halves
def layer_state_bytes(s : Qwen35Shape) : uint64 => uint64(value_dim(s)) * uint64(STATE) * 2ul

//! ... every deltanet's of one place, and their two images of the rows a convolution reaches back to
def state_bytes(s : Qwen35Shape; f : Qwen35File) : uint64 => uint64(layers_of(f, true)) * layer_state_bytes(s)
def history_bytes(s : Qwen35Shape; f : Qwen35File) : uint64 => uint64(layers_of(f, true)) * 2ul * uint64(conv_dim(s) * (s.taps - 1l)) * 4ul

let private MOST_VALUE_HEADS = 64l
let DECAY_AT = 0u                                                       //!< a pass's decay gates, a row of them a row
let WRITE_AT = uint((WINDOW + WINDOW_PAD) * MOST_VALUE_HEADS)           //!< ... and its write gates
let private NUMBERS_AT = 2l * (WINDOW + WINDOW_PAD) * MOST_VALUE_HEADS

//! where a deltanet's own numbers lie
struct DeltaNumbers {
    taps : uint
    out_norm : uint
    decay : uint
    bias : uint
}

def private numbers_each(s : Qwen35Shape) : int64 => conv_dim(s) * s.taps + STATE + 2l * s.value_heads

def delta_numbers(s : Qwen35Shape; nth : int64) : DeltaNumbers {
    let taps = NUMBERS_AT + nth * numbers_each(s)
    let out_norm = taps + conv_dim(s) * s.taps      // nolint:LINT021 - summed in 64 bits, then narrowed for the kernels
    return DeltaNumbers(taps = uint(taps), out_norm = uint(out_norm), decay = uint(out_norm + STATE), bias = uint(out_norm + STATE + s.value_heads))
}

def history_start(s : Qwen35Shape; f : Qwen35File) : int64 => round_up(NUMBERS_AT + layers_of(f, true) * numbers_each(s), 64l)

//! the float image `which` of the rows deltanet `nth` of a place keeps for its next convolution starts at
def history_float(s : Qwen35Shape; f : Qwen35File; place, nth, which : int64) : uint =>
    uint(history_start(s, f) + ((place * layers_of(f, true) + nth) * 2l + which) * conv_dim(s) * (s.taps - 1l))

//! the places a state stands in: the slots' own, their checkpoints, the extra cache's
def state_places(p : MemPlan) : int64 => p.streams * (1l + p.checkpoints) + p.extra_checkpoints

//! the place of a slot's checkpoint, or of its own state (-1); slot -1 is the extra cache: its states alone
def state_place(p : MemPlan; slot, save : int64) : int64 {
    return p.streams * (1l + p.checkpoints) + save if (slot < 0l)
    return save < 0l ? slot : p.streams + slot * p.checkpoints + save
}

//! how an attention's Q and K rows are normed and roped, `qrow` and `kvrow` floats from a row to the next
def rope_args(s : Qwen35Shape; q_norm, k_norm : uint; kvrow, qrow : int64) : GkQknRopeArgs =>
    GkQknRopeArgs(qd = uint(2l * q_dim(s)), kvd = uint(kv_dim(s)), hs = uint(HEAD), half = uint(s.rope / 2l), neox = 1u, nh = uint(s.heads), qwoff = q_norm, kwoff = k_norm,
        eps = s.eps, qstride = uint(2l * HEAD), rowwg = uint(s.heads + s.kv_heads), kvrow = uint(kvrow), qrow = uint(qrow), cosrow = uint(s.rope))

//! what keeps a card's driver from serving a file it can read
def refuse_qwen35_card(f : Qwen35File; home : string; unit : int64 = 1l) : string {
    if (!empty(f.why)) return f.why
    let s & = unsafe(f.shape)
    if (s.head != HEAD) return "a head of {s.head} values: {HEAD} is served"
    if (s.heads % s.kv_heads != 0l) return "{s.heads} heads over {s.kv_heads}"
    if (s.state != STATE) return "deltanet states {s.state} wide: {STATE} is served"
    if (s.taps < 2l || s.taps > DN_MAX_DCONV || s.value_heads % s.key_heads != 0l || s.value_heads > MOST_VALUE_HEADS) return "deltanets of {s.taps} taps and {s.value_heads} heads over {s.key_heads}"
    if (f.layers[s.layers - 1l].deltanet) return "a last layer that is a deltanet"
    for (y in f.layers) {
        if (y.deltanet && any(f32_values(f.weights, y.decay)) $(a) => a > 0.0) return "a deltanet whose state grows: it is kept in half floats"
        if (!y.deltanet && f.weights.planes[y.q_norm].shard != f.weights.planes[y.k_norm].shard) return "a layer's two head norms in two files"
    }
    return refuse_dev_planes(f.weights, home, unit)
}

//! the plan of a card with `free` bytes ahead of the weights, `fixed` of them the weights, the scratch and the numbers
def plan_card(f : Qwen35File; how : LlmSettings; free, fixed : uint64) : MemPlan {
    let s & = unsafe(f.shape)
    let place = state_bytes(s, f) + history_bytes(s, f)
    var plan = plan_memory(
        MemCosts(max_ctx = s.max_ctx, token = 2ul * uint64(layers_of(f, false)) * row_bytes(s), stream = place, checkpoint = place, gpu_fixed = fixed),
        MemAsk(ctx = how.ctx > 0l ? how.ctx : AUTO, streams = how.streams > 0l ? how.streams : AUTO, checkpoints = how.checkpoints,
            extra_tokens = how.extra_tokens, extra_checkpoints = how.extra_checkpoints),
        MemBox(gpu = free, host = free, spared = true))
    // a step's kernel counts the streams' states, and the rows ahead of them, in 32 bits
    let streams = uint64(plan.streams)
    if (empty(plan.why) && max(streams * state_bytes(s, f) / 2ul, uint64(history_start(s, f)) + streams * history_bytes(s, f) / 4ul) >> 32ul != 0ul) {
        plan.why = "the states of {plan.streams} streams are more than a step's kernel reaches"
    }
    return plan
}

//! the file at `path`, its deltanets' two gates apart
def open_split(path : string; words : bool) : Qwen35File {
    var f <- open_qwen35(path, words)
    if (empty(f.why)) {
        split_gates(f)
    }
    return <- f
}

//! the rope's rows: a position's cosines, then its sines
def rope_table(f : Qwen35File; ctx : int64) : array<float> {
    var inscope cosines, sines : array<float>
    rope_rows(f, ctx, cosines, sines)
    let half = f.shape.rope / 2l
    var out : array<float>
    out |> resize(ctx * f.shape.rope)
    for (p in range64(ctx)) {
        for (i in range64(half)) {
            out[p * f.shape.rope + i] = cosines[p * half + i]
            out[p * f.shape.rope + half + i] = sines[p * half + i]
        }
    }
    return <- out
}
