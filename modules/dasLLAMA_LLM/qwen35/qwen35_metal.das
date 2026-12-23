options gen2
options _dasllama_internal = true
options _metal_manual_dispatch = true   // its own pipelines and buffers: it holds none of the engine's `g_pso_*` slots

module qwen35_metal shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_chat_template
require dasllama/dasllama_common   // the box profile
require dasllama/dasllama_env   // g_env_metal: how long idle weights stay wired
require dasllama/dasllama_kqformat
require dasllama/dasllama_kv_dtype
require dasllama/dasllama_metal_common   // the route rows
require dasllama/dasllama_metal_kernels   // the deltanet groups
require dasllama/dasllama_metal_mul
require dasllama/dasllama_sampler
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require qwen35/qwen35_file
require qwen35/qwen35_metal_image
require daslib/linq
require daslib/random
require math

//! Qwen3.5 on a Metal box with a matrix unit. The weights are the mapped pages of the file, or of the image baked from it; every
//! stream's K/V rows, deltanet states and checkpoints, and every scratch byte, are allocated at load. A prompt goes in windows,
//! several streams side by side; a decode call steps up to `ROWS_A_PASS` streams through the layers together. A stream's state
//! stands after its last row alone, so a prompt takes up another's rows only where a state was left: there, or at a checkpoint.

let private WINDOW = 2048l              //! the rows of one prefill pass
let private SEGMENTS = 8l               //! the streams of one
let private LAYERS_A_COMMIT = 4l        //! the GPU starts on a pass's first layers while the rest is encoded
let private MAX_DIM = 4096l             //! the widest row the norm kernels' threadgroups hold
let private TILE_KEYS = 16l             //! the fewest keys the tiled attention walks: a shorter stream's rows go one by one, as a decode step's do
let private LEAST_OPENING = 16l         //! the fewest rows worth taking over from another stream
let private HEAD = 256l                 //! the one width of an attention head this family has
let private HALVES = HEAD / 128l        //! the attention's partial sums are kept in heads of 128
let private TURN_SLACK = 16l            //! the last tokens of a prompt its next turn may write otherwise: the reply's opener

//! a state left on the way, in the slot's place `Checkpoint`'s own
struct private Checkpoint {
    at : int64                          //! the rows it stands after; 0 = the place is free
    opening : bool                      //! other requests open with those rows
}

//! a stream's slot. Its rows outlive the stream, for the prompts that open with the same tokens
struct private Stream {
    id : int64 = -1l                    //! -1 = the slot is free
    ask : StreamAsk = StreamAsk()
    fed : int64                         //! rows in place
    rows : array<int64>                 //! the token of each, the free slot's too
    asked : int64                       //! the length of the last prompt
    live : int64                        //! which of the slot's two states stands after `fed` rows: a step reads one and writes the other
    saves : array<Checkpoint>
    head : string                       //! its first words
    used : int64                        //! when its last stream began or ended, counted in both; 0 = nothing is kept
    born : int64                        //! ref_time_ticks of the end that kept the rows
    hits : int64
    last_hit : int64
    s : SamplerState = SamplerState()
}

//! rows of slot `slot` a prompt opens with
struct private Opening {
    slot : int64 = -1l
    rows : int64
    save : int64 = -1l                  //! the checkpoint that stands there; -1 = the slot's own state does
}

def private same_opening(a, b : array<int64>) : int64 {
    var n = 0l
    for (x, y in a, b) {
        break if (x != y)
        n++
    }
    return n
}

//! one stream's rows in a prefill pass
struct private Segment {
    slot : int64
    row0 : int64
    rows : int64
    start : int64                       //! the position of its first row
    route : int64                       //! its first row's route, where its keys are under `TILE_KEYS`
    ends : bool                         //! its last row ends the prompt: that row's logits are the answer
    save : int64 = -1l                  //! the checkpoint to leave after its last row
}

struct private LayerSpans {
    deltanet : bool
    nth : int64
    attn_norm : MetalSpan
    ffn_norm : MetalSpan
    q : MetalPlane                      //! the names are `Qwen35Layer`'s
    k : MetalPlane
    v : MetalPlane
    o : MetalPlane
    gate : MetalPlane
    up : MetalPlane
    down : MetalPlane
    head_norms : MetalSpan              //! the queries' and the keys' in one binding, each `q_norm` and `k_norm` values in
    q_norm : uint
    k_norm : uint
    conv : MetalSpan
    out_norm : MetalSpan
    decay : MetalSpan
    decay_bias : MetalSpan
    decay_at : uint64                   //! bytes to the decay gates in a row of the two, and to the write gates
    write_at : uint64
    kind : int                          //! its place in `Qwen35Metal.kinds`
}

//! the formats a layer's weights are stored in; a file has a few such sets, and a pass one plan for each
struct private LayerFormats {
    deltanet : bool
    f32_gates : bool                    //! `v` is not quantized
    q : KqFmt
    k : KqFmt
    v : KqFmt
    o : KqFmt
    gate : KqFmt
    up : KqFmt
    down : KqFmt
}

//! a prefill pass's scratch, `WINDOW` rows each
struct private WindowSpans {
    tok : MetalSpan
    cosines : MetalSpan
    sines : MetalSpan
    route : MetalSpan
    groups : MetalSpan                  //! a segment each, as the deltanet kernels read them
    x : MetalSpan
    normed : MulX
    packed : MetalSpan                  //! a head's query, then its gate
    q : MetalSpan
    q_half : MetalSpan
    q_gate : MetalSpan
    k : MetalSpan
    v : MetalSpan
    parts : MetalSpan                   //! `SEGMENTS` pieces of `part_bytes`
    part_bytes : uint64
    qkv : MetalSpan                     //! a deltanet's rows, then the same past their convolution
    conv : MulX
    z : MetalSpan
    gates : MetalSpan
    att : MulX                          //! what the output weights read
    gate : MulX
    up : MetalSpan
    out : MetalSpan
}

//! a decode step's scratch, `ROWS_A_PASS` rows each
struct private StepSpans {
    x : MetalSpan
    normed : MulX
    qkv : MetalSpan
    z : MetalSpan
    gates : MetalSpan
    parts : MetalSpan
    att : MulX
    gate : MulX
    up : MetalSpan
    out : MetalSpan
    logits : MetalSpan
    slice_max : MetalSpan
    slice_id : MetalSpan
}

//! what the host and a step hand each other. Two of them: a step is sent while the one ahead of it is still on the GPU
struct private Desk {
    tok : MetalSpan
    cosines : MetalSpan
    sines : MetalSpan
    route : MetalSpan
    groups : MetalSpan
    pick : MetalSpan
}

//! a decode step the GPU has
struct private Flight {
    desk : int64
    slots : array<int64>                        //! a row each
    at : array<int64>                           //! the position each row is fed at
    @do_not_delete cbs : array<MetalCommandBuffer?>
}

//! hands out 256-byte lines of one buffer; with no buffer it only counts
struct private Bump {
    @do_not_delete buf : MetalBuffer?
    at : uint64
    top : uint64
}

def private take(var b : Bump; bytes : uint64) : MetalSpan {
    var s = MetalSpan(buf = b.buf, off = b.at)
    b.at += bytes + 255ul & ~255ul
    b.top = max(b.top, b.at)
    return s
}

def private take_floats(var b : Bump; rows, n : int64) : MetalSpan => take(b, uint64(rows) * uint64(n) * 4ul)

def private take_rows(var b : Bump; rows, n : int64; grouped : bool) : MulX {
    var f32 = take_floats(b, rows, n)
    var half = take(b, uint64(rows) * uint64(n) * 2ul)
    return MulX(f32 = f32, half = half) if (!grouped)
    var tab = take(b, uint64(rows) * uint64(n) * 2ul)
    return MulX(f32 = f32, half = half, grouped = tab, sums = take_floats(b, 1l, n))
}

//! the plans of one layer's multiplies over a pass's rows
struct private LayerPlans {
    qkv : array<MulPlan>                //! an attention layer's q, k and v; a deltanet's, its gate, and its two small gates unless they are F32
    out : array<MulPlan>
    gate_up : array<MulPlan>
    down : array<MulPlan>
}

//! the width of a layer's output weights' rows
def private out_width(s : Qwen35Shape; deltanet : bool) : int64 => deltanet ? value_dim(s) : q_dim(s)

def private layer_plans(s : Qwen35Shape; f : LayerFormats; rows : int64; decode, att_free : bool; box : BoxPicks) : LayerPlans {
    let pick = @capture(= rows, = decode, = box)(fmt : KqFmt; d, n : int64; free : bool) : MulPlan {
        return <- pick_mul(mul_ask(fmt, d, n, rows, decode, free), box)
    }
    let wide = out_width(s, f.deltanet)
    // a window writes halves beside its rows; a step's attention the eight-row table and no halves, its deltanet neither
    let free = !decode || (att_free && !f.deltanet && invoke(pick, f.o, s.dim, wide, true).x != XForm.half)
    var p <- LayerPlans(
        qkv <- [invoke(pick, f.q, f.deltanet ? conv_dim(s) : 2l * q_dim(s), s.dim, true), invoke(pick, f.k, f.deltanet ? value_dim(s) : kv_dim(s), s.dim, true)],
        out <- [invoke(pick, f.o, s.dim, wide, free)],
        gate_up <- [invoke(pick, f.gate, s.ffn, s.dim, true), invoke(pick, f.up, s.ffn, s.dim, true)],
        down <- [invoke(pick, f.down, s.dim, s.ffn, true)])
    if (!f.f32_gates) {
        p.qkv |> emplace(invoke(pick, f.v, f.deltanet ? gate_rows(s) : kv_dim(s), s.dim, true))
    }
    return <- p
}

def private group_scratch(plans : array<MulPlan>) : uint64 {
    var n = 0ul
    for (p in plans) {
        n += mul_scratch(p)
    }
    return n
}

def private group_served(plans : array<MulPlan>) : bool {
    for (p in plans) {
        return false if (empty(p.parts))
    }
    return true
}

//! the most scratch any pass's multiplies take, and whether every pass has a kernel for each
def private mul_scratch_most(s : Qwen35Shape; kinds : array<LayerFormats>; head : KqFmt; box : BoxPicks; var why : string&) : uint64 {
    var most = 0ul
    for (f in kinds) {
        for (decode in [false, true]) {
            for (rows in range64(1l, (decode ? ROWS_A_PASS : WINDOW) + 1l)) {
                var inscope p <- layer_plans(s, f, rows, decode, decode, box)
                if (!group_served(p.qkv) || !group_served(p.out) || !group_served(p.gate_up) || !group_served(p.down)) {
                    why = "no kernel multiplies this model's widths: {s.dim}, {s.ffn}, {q_dim(s)}, {kv_dim(s)}, {conv_dim(s)}, {value_dim(s)}"
                    return 0ul
                }
                most = max(most, max(max(group_scratch(p.qkv), group_scratch(p.out)), max(group_scratch(p.gate_up), group_scratch(p.down))))
            }
        }
    }
    for (rows in range64(1l, ROWS_A_PASS + 1l)) {
        let last <- pick_mul(mul_ask(head, s.vocab, s.dim, rows, true), box)
        if (empty(last.parts)) {
            why = "no kernel multiplies a vocabulary of {s.vocab}"
        }
        most = max(most, mul_scratch(last))
    }
    return most
}

let private GROUP_BYTES = 48ul          //! a group's words as the deltanet kernels read them

def private lay_window(var b : Bump; s : Qwen35Shape; ctx : int64) : WindowSpans {
    var w : WindowSpans   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
    w.tok = take(b, uint64(WINDOW) * 4ul)
    w.cosines = take_floats(b, WINDOW, s.rope / 2l)
    w.sines = take_floats(b, WINDOW, s.rope / 2l)
    w.route = take(b, uint64(SEGMENTS * TILE_KEYS) * ROUTE_ROW_BYTES)
    w.groups = take(b, uint64(SEGMENTS) * GROUP_BYTES)
    w.x = take_floats(b, WINDOW, s.dim)
    w.normed = take_rows(b, WINDOW, s.dim, false)
    w.out = take_floats(b, WINDOW, s.dim)
    // the feed-forward's planes, and past the output weights' own rows an attention's and a deltanet's, never stand together
    let fork = b.at
    w.gate = take_rows(b, WINDOW, s.ffn, false)
    w.up = take_floats(b, WINDOW, s.ffn)
    b.at = fork
    w.att = take_rows(b, WINDOW, max(q_dim(s), value_dim(s)), false)
    let sorts = b.at
    w.packed = take_floats(b, WINDOW, 2l * q_dim(s))
    w.q = take_floats(b, WINDOW, q_dim(s))
    w.q_half = take(b, uint64(WINDOW * q_dim(s)) * 2ul)
    w.q_gate = take_floats(b, WINDOW, q_dim(s))
    w.k = take_floats(b, WINDOW, kv_dim(s))
    w.v = take_floats(b, WINDOW, kv_dim(s))
    w.part_bytes = max(attn_flash_split_bytes_max(AttnSplitBackEnd.matrix_unit, KVDtype.f16, s.head, s.heads, WINDOW, ctx),
        uint64(attn_d_part_floats(TILE_KEYS, s.heads, s.head, 1l)) * 4ul) + 255ul & ~255ul
    w.parts = take(b, w.part_bytes * uint64(SEGMENTS))
    b.at = sorts
    w.qkv = take_floats(b, WINDOW, conv_dim(s))
    w.conv = take_rows(b, WINDOW, conv_dim(s), false)
    w.z = take_floats(b, WINDOW, value_dim(s))
    w.gates = take_floats(b, WINDOW, gate_rows(s))
    b.at = b.top
    return w
}

def private lay_step(var b : Bump; s : Qwen35Shape) : StepSpans {
    let n = ROWS_A_PASS
    let wide = max(q_dim(s), value_dim(s))
    var w : StepSpans   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
    w.x = take_floats(b, n, s.dim)
    w.normed = take_rows(b, n, s.dim, true)
    w.qkv = take_floats(b, n, max(2l * (q_dim(s) + kv_dim(s)), conv_dim(s)))
    w.z = take_floats(b, n, wide)
    w.gates = take_floats(b, n, gate_rows(s))
    w.parts = take_floats(b, 1l, attn_d_part_floats(n, s.heads, s.head, attn_d_groups(1l << 40l)))
    w.att = take_rows(b, n, wide, true)
    w.gate = take_rows(b, n, s.ffn, true)
    w.up = take_floats(b, n, s.ffn)
    w.out = take_floats(b, n, s.dim)
    w.logits = take_floats(b, n, s.vocab)
    w.slice_max = take_floats(b, n, ARGMAX_SLICES)
    w.slice_id = take_floats(b, n, ARGMAX_SLICES)
    return w
}

def private lay_desk(var b : Bump; s : Qwen35Shape) : Desk {
    let n = ROWS_A_PASS
    var w : Desk   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
    w.tok = take(b, uint64(n) * 4ul)
    w.cosines = take_floats(b, n, s.rope / 2l)
    w.sines = take_floats(b, n, s.rope / 2l)
    w.route = take(b, uint64(n) * ROUTE_ROW_BYTES)
    w.groups = take(b, uint64(n) * GROUP_BYTES)
    w.pick = take_floats(b, n, 1l)
    return w
}

//! What a stream costs, in bytes: a slot is its K plane, its V plane, its two states and its checkpoints, in that order. A state
//! is every deltanet's matrices as halves, then the last rows their convolutions reach back to as floats
struct private SlotSizes {
    plane : uint64
    matrices : uint64
    state : uint64
    slot : uint64
}

def private layers_of(f : Qwen35File; deltanet : bool) : int64 => long_length([for (y in f.layers); y.nth; where y.deltanet == deltanet])

def private slot_sizes(f : Qwen35File; ctx, checkpoints : int64) : SlotSizes {
    let s = f.shape
    let deltanets = uint64(layers_of(f, true))
    let plane = uint64(layers_of(f, false)) * uint64(ctx) * uint64(kv_dim(s)) * 2ul
    let matrices = (deltanets * uint64(value_dim(s)) * uint64(s.state) * 2ul + 255ul) & ~255ul
    let state = (matrices + deltanets * uint64(conv_dim(s)) * uint64(s.taps - 1l) * 4ul + 255ul) & ~255ul
    return SlotSizes(plane = plane, matrices = matrices, state = state, slot = 2ul * plane + uint64(2l + checkpoints) * state)
}

let private ARGMAX_SLICES = 64l

class Qwen35Text : LlmText {
    @do_not_delete said : ModelText const?      //! the file's
    def override const words : ModelText const? => said
}

class Qwen35Metal : LlmModel {
    file : Qwen35File = Qwen35File()
    shape : Qwen35Shape
    k : MetalKit
    plan : MemPlan
    sizes : SlotSizes
    said : Qwen35Text?
    streams : array<Stream>
    @do_not_delete weights : array<MetalBuffer?>
    @do_not_delete arena : MetalBuffer?         //! the slots, `sizes.slot` bytes each
    @do_not_delete scratch : MetalBuffer?
    @do_not_delete wired : MetalResidencySet?
    layers : array<LayerSpans>
    kinds : array<LayerFormats>
    halves : bool                               //! two rows are multiplied as halves, where their format has the kernel
    fused : bool                                //! a single row's step runs on the fused kernels: every format of the file has them
    table_in : MetalPlane                       //! the token table, and the head: one plane where the file ties them
    table_out : MetalPlane
    out_norm : MetalSpan
    w : WindowSpans
    d : StepSpans
    desks : Desk[2]
    seat : Desk                                 //! the desk of the step being encoded
    ahead : Flight                              //! the step sent before anyone asked for it; no buffers = none
    muls : MetalSpan                            //! the multiplies' own scratch
    box : BoxPicks = BoxPicks()
    cosines : array<float>                      //! the rope's rows, a position each
    sines : array<float>
    segs : array<Segment>
    clock : int64                               //! begins and ends so far
    @do_not_delete cb : MetalCommandBuffer?     //! the pass being encoded
    @do_not_delete enc : MetalComputeEncoder?
    @do_not_delete sent : array<MetalCommandBuffer?>

    def override const info : LlmInfo =>
        LlmInfo(family = "qwen35", home = "metal", ctx = plan.ctx, max_streams = plan.streams, prefill_cap = WINDOW, prefill_joint = true, keeps_unclosed = true, shares_filed = true,
            dim = shape.dim, chunk = WINDOW, chunk_idle = WINDOW)
    def override const text : LlmText const? => said
    def override const stats : LlmStats => LlmStats(kv_bytes = int64(plan.streams_bytes), on_card = true, kept = "f16 rows and states, every stream's context and {plan.checkpoints} checkpoints set aside")
    def override const cached_len(prompt : array<int64>) : int64 => best_opening(prompt).rows
    def override const cache_list : array<CachedPrompt> =>
        <- [for (st in streams); CachedPrompt(tokens = long_length(st.rows), hits = st.hits, born_at = st.born, last_hit_at = st.last_hit, preview = st.head);
            where st.id < 0l && !empty(st.rows)]
    def override cache_clear : CacheDropped {
        var gone = CacheDropped()
        for (st in streams) {
            if (st.id < 0l && !empty(st.rows)) {
                gone.parked++
                gone.checkpoints += checkpoints_of(st)
                forget(st)
            }
        }
        return gone
    }

    // ===== streams =====

    def const slot_of(id : int64) : int64 {
        for (st, i in streams, count()) {
            return int64(i) if (st.id == id)
        }
        return -1l
    }

    def const held(id : int64) : int64 {
        let at = slot_of(id)
        if (at < 0l) {
            panic("qwen35: stream {id} was never begun")
        }
        return at
    }

    def override begin(var ask : StreamAsk) : BeginAnswer {
        let n = long_length(ask.prompt)
        return BeginAnswer(state = BeginState.refused, why = "a {n}-token prompt does not fit a context of {plan.ctx}") if (n >= plan.ctx)
        return BeginAnswer(state = BeginState.refused, why = "an empty prompt") if (n == 0l)
        return BeginAnswer(state = BeginState.refused, why = "this model takes no image or audio") if (!empty(ask.spans))
        let from = ask.no_cache ? Opening() : best_opening(ask.prompt)
        let at = slot_for(from)
        return BeginAnswer(state = BeginState.wait) if (at < 0l)
        if (from.rows > 0l) {
            streams[from.slot].hits++
            streams[from.slot].last_hit = ref_time_ticks()
        }
        take_opening(from, at)
        var st & = unsafe(streams[at])
        st.rows |> resize(from.rows)
        for (row, tok in st.rows, ask.prompt) {
            row = tok
        }
        st.id = ask.id
        st.fed = from.rows
        st.asked = n
        st.used = ++clock
        st.s.rng = random_seed(ask.seed != 0 ? ask.seed : 1234)
        st.s.recent |> clear()
        st.s.constrain = ask.constraint
        st.s.constrain_dead = false
        st.ask <- ask
        return BeginAnswer(state = BeginState.ok, cached = from.rows, keeps = st.ask.no_cache ? 0l : plan.checkpoints)
    }

    //! the most rows of this prompt a state stands after in any slot, a free slot's ahead of a stream's; the last token is always
    //! left to feed
    def const best_opening(prompt : array<int64>) : Opening {
        var best = Opening()
        for (st, i in streams, count()) {
            continue if (st.id >= 0l && st.ask.no_cache)
            let same = min(same_opening(st.rows, prompt), long_length(prompt) - 1l)
            for (j in range64(-1l, long_length(st.saves))) {
                let n = j < 0l ? long_length(st.rows) : st.saves[j].at
                if (n <= same && n >= LEAST_OPENING && (n > best.rows || (n == best.rows && st.id < 0l && streams[best.slot].id >= 0l))) {
                    best = Opening(slot = int64(i), rows = n, save = j)
                }
            }
        }
        return best
    }

    //! The free slot a stream takes, -1 = none. The next turn of a slot's own conversation - it opens with that slot's whole
    //! prompt - goes on in place; any other prompt takes the slot unused the longest, and copies its opening there
    def const slot_for(from : Opening) : int64 {
        if (from.rows > 0l && streams[from.slot].id < 0l && from.rows + TURN_SLACK >= streams[from.slot].asked) return from.slot
        var at = -1l
        for (st, i in streams, count()) {
            if (st.id < 0l && (at < 0l || st.used < streams[at].used)) {
                at = int64(i)
            }
        }
        return at
    }

    //! Slot `at` with the rows of `from` and the state after them; an empty opening starts from nothing. The copies are sent, not
    //! waited for: what reads them is sent behind them
    def take_opening(from : Opening; at : int64) {
        var st & = unsafe(streams[at])
        if (from.rows == 0l) {
            drop_saves(st, 0l)
            if (!empty(sent)) {
                land(sent)
            }
            unsafe {
                memset8(reinterpret<void?>(host_at(MetalSpan(buf = arena, off = state_at(at, st.live)))), 0u8, int(sizes.state))
            }
            return
        }
        let whole = MetalSpan(buf = arena)
        let stands = whole + state_at(from.slot, from.save < 0l ? streams[from.slot].live : 2l + from.save)
        if (at == from.slot) {
            drop_saves(st, from.rows)
            return if (from.save < 0l)
            open_pass()
        } else {
            drop_saves(st, 0l)
            open_pass()
            for (l in range64(layers_of(file, false))) {
                for (plane in [0ul, sizes.plane]) {
                    copy_row(whole + (k_at(from.slot, l) + plane), whole + (k_at(at, l) + plane), from.rows * kv_dim(shape) / 2l)
                }
            }
            if (!empty(st.saves)) {
                st.saves[0] = Checkpoint(at = from.rows, opening = true)
                copy_row(stands, whole + state_at(at, 2l), int64(sizes.state / 4ul))
            }
        }
        copy_row(stands, whole + state_at(at, st.live), int64(sizes.state / 4ul))
        send_pass()
    }

    //! no checkpoint of `st` past `rows` rows stands any more
    def drop_saves(var st : Stream; rows : int64) {
        for (c in st.saves) {
            if (c.at > rows) {
                c.at = 0l
            }
        }
    }

    def const checkpoints_of(st : Stream) : int64 {
        var n = 0l
        for (c in st.saves) {
            n += c.at > 0l ? 1l : 0l
        }
        return n
    }

    //! The place a checkpoint after row `keep.at` takes: a free one, or the one that is least missed - a conversation's own ahead of
    //! an opening other requests share, the shorter first
    def place_save(var st : Stream; keep : KeepAt) : int64 {
        var at = 0l
        for (c, i in st.saves, count()) {
            let old & = unsafe(st.saves[at])
            if (c.at == 0l ? old.at != 0l : (old.at != 0l && (c.opening != old.opening ? old.opening : c.at < old.at))) {
                at = int64(i)
            }
        }
        st.saves[at] = Checkpoint(at = keep.at, opening = keep.opening)
        return at
    }

    def override end(id : int64; how : StreamEnd) : void {
        let at = held(id)
        var st & = unsafe(streams[at])
        if (how.keep) {
            st.used = ++clock
            st.born = ref_time_ticks()
            st.hits = 0l
            st.last_hit = 0l
            st.head = clone_string(how.head)
        } else {
            forget(st)
        }
        free_slot(at)
    }

    def forget(var st : Stream) {
        st.rows |> clear()
        drop_saves(st, 0l)
        st.used = 0l
        st.asked = 0l
    }

    def override drop_all : void {
        drop_ahead()
        for (i in range64(plan.streams)) {
            forget(streams[i])
            free_slot(i)
        }
    }

    def free_slot(at : int64) {
        var st & = unsafe(streams[at])
        st.id = -1l
        st.s.constrain = null
        delete st.ask
    }

    // ===== a pass =====

    def open_pass {
        cb = metal_new_command_buffer(k.queue)
        enc = metal_new_compute_encoder_concurrent(cb)
        if (wired != null && g_env_metal.heartbeat_s > 0) {
            metal_residency_set_heartbeat(wired, g_env_metal.heartbeat_s)
        }
    }

    def send_pass {
        metal_end_encoding(enc)
        metal_release(enc)
        metal_commit(cb)
        sent |> push(cb)
        cb = null
        enc = null
    }

    def await_pass {
        send_pass()
        land(sent)
    }

    //! waits the buffers of one pass out
    def land(var cbs : array<MetalCommandBuffer?>) {
        metal_wait_until_completed(cbs[length(cbs) - 1])
        var err = ""
        for (c in cbs) {
            if (metal_command_buffer_failed(c) && empty(err)) {
                err = metal_command_buffer_error(c)
            }
            metal_release(c)
        }
        cbs |> clear()
        if (!empty(err)) {
            panic("qwen35: the GPU failed a pass: {err}")
        }
    }

    //! the step sent ahead is over and nobody takes its answer: what it wrote lies past every slot's rows, and in the state that is not live
    def drop_ahead {
        if (!empty(ahead.cbs)) {
            land(ahead.cbs)
        }
    }

    //! slot `slot`'s K plane of attention layer `nth`; its V plane is `sizes.plane` past it
    def const k_at(slot, nth : int64) : uint64 => uint64(slot) * sizes.slot + uint64(nth) * uint64(plan.ctx) * uint64(kv_dim(shape)) * 2ul

    //! state `i` of slot `slot`: the two a step goes between, then the checkpoints
    def const state_at(slot, i : int64) : uint64 => uint64(slot) * sizes.slot + 2ul * sizes.plane + uint64(i) * sizes.state

    //! rows `row0 ..` of a pass are slot `slot`'s, which start from its state `was` and leave state `to`
    def group_into(into : MetalSpan; group, row0, rows, slot, was, to : int64) {
        let words = dn_group_words(2ul, row0, rows, state_at(slot, was), state_at(slot, to), state_at(slot, was) + sizes.matrices, state_at(slot, to) + sizes.matrices)
        unsafe {
            memcpy(reinterpret<uint8?>(host_at(into)) + group * int64(GROUP_BYTES), addr(words[0]), int64(GROUP_BYTES))
        }
    }

    //! row `row` of the routes at `to` reads the first `keys` rows of stream `slot`
    def route_into(to : MetalSpan; row, slot, keys : int64) {
        route_row_put(unsafe(reinterpret<uint64?>(host_at(to))), row, k_at(slot, 0l), k_at(slot, 0l) + sizes.plane, plan.ctx, keys)
    }

    def rope_into(cos_to, sin_to : MetalSpan; row, pos, rows : int64) {
        let half = shape.rope / 2l
        unsafe {
            memcpy(host_at(cos_to) + row * half, addr(cosines[pos * half]), rows * half * 4l)
            memcpy(host_at(sin_to) + row * half, addr(sines[pos * half]), rows * half * 4l)
        }
    }

    def add_norm(x, add, norm, y : MetalSpan; rows : int64) {
        use_kernel(enc, k, "metal_add_rms")
        bind(enc, 0, x)
        bind(enc, 1, add)
        bind(enc, 2, norm)
        bind(enc, 3, y)
        bind_value(enc, 4, GkAddRmsArgs(dim = uint(shape.dim), add_on = 1u, eps = shape.eps, ascale = 1.0))
        go(enc, 256l, rows, 1l)
    }

    //! a pass's plans, one set a kind of layer
    def pass_plans(rows : int64; decode, att_free : bool) : array<LayerPlans> =>
        <- [for (f in kinds); layer_plans(shape, f, rows, decode, att_free, box)]

    def multiply(plans : array<MulPlan>; sites : array<MulSite>; n : int64; x : MulX) {
        encode_muls(enc, k, plans, sites, n, x, muls)
        fence(enc)
    }

    // ===== prefill =====

    def override prefill(asks : array<PrefillAsk>) : void {
        drop_ahead()
        segs |> clear()
        var used = 0l
        for (a in asks) {
            let slot = held(a.id)
            var left = a.rows
            while (left > 0l) {
                var st & = unsafe(streams[slot])
                let n = min(left, WINDOW - used)
                var g = Segment(slot = slot, row0 = used, rows = n, start = st.fed, route = long_length(segs) * TILE_KEYS, ends = st.fed + n == long_length(st.ask.prompt))
                st.rows |> resize(st.fed + n)
                for (i in range64(st.fed, st.fed + n)) {
                    st.rows[i] = st.ask.prompt[i]
                }
                st.fed += n
                left -= n
                used += n
                for (keep in a.keep_at) {
                    if (keep.at == st.fed && !empty(st.saves)) {
                        g.save = place_save(st, keep)
                    }
                }
                segs |> push(g)
                if (used == WINDOW || long_length(segs) == SEGMENTS) {
                    window(used)
                    segs |> clear()
                    used = 0l
                }
            }
        }
        if (used > 0l) {
            window(used)
        }
    }

    def window(rows : int64) {
        let mp = (rows + 31l) / 32l * 32l
        var toks = unsafe(reinterpret<uint?>(host_at(w.tok)))
        for (g, i in segs, count()) {
            group_into(w.groups, int64(i), g.row0, g.rows, g.slot, streams[g.slot].live, streams[g.slot].live)
            let prompt & = unsafe(streams[g.slot].ask.prompt)
            for (j in range64(g.rows)) {
                unsafe(toks[g.row0 + j]) = uint(prompt[g.start + j])
            }
            rope_into(w.cosines, w.sines, g.row0, g.start, g.rows)
            if (g.start + g.rows < TILE_KEYS) {
                for (j in range64(g.rows)) {
                    route_into(w.route, g.route + j, g.slot, g.start + j + 1l)
                }
            }
        }
        for (i in range64(rows, mp)) {
            unsafe(toks[i]) = 0u
        }
        var inscope plans <- pass_plans(rows, false, false)
        open_pass()
        encode_embed(w.tok, w.x, mp)
        use_kernel(enc, k, "MetalRmsNormHX_metal_rmsnorm")
        bind_norm(w.x, layers[0].attn_norm, w.normed.f32)
        bind(enc, 5, w.normed.half)
        go(enc, 256l, mp, 1l)
        fence(enc)
        for (l in range64(shape.layers - 1l)) {
            if (layers[l].deltanet) {
                window_deltanet(l, mp, rows, plans[layers[l].kind])
            } else {
                window_qkv(l, mp, rows, plans[layers[l].kind])
                window_attend(l, segs)
                window_gate(mp)
            }
            window_rest(l, mp, plans[layers[l].kind])
            if (l % LAYERS_A_COMMIT == LAYERS_A_COMMIT - 1l) {
                send_pass()
                open_pass()
            }
        }
        window_qkv(shape.layers - 1l, mp, rows, plans[layers[shape.layers - 1l].kind])
        window_last()
        window_saves()
        await_pass()
        var row = 0l
        for (g in segs) {
            if (g.ends) {
                keep_logits(streams[g.slot], row++)
            }
        }
    }

    def encode_embed(tok, x : MetalSpan; rows : int64) {
        encode_table_rows(enc, k, table_in, tok, x, shape.dim, rows)
        fence(enc)
    }

    def bind_norm(x, norm, y : MetalSpan) {
        bind(enc, 0, x)
        bind(enc, 1, norm)
        bind(enc, 2, y)
        bind_value(enc, 3, uint(shape.dim))
        bind_value(enc, 4, shape.eps)
    }

    //! layer `l`'s Q, K and V rows, Q normed and roped into halves, K into its streams' planes beside V
    def window_qkv(l, mp, rows : int64; plans : LayerPlans) {
        let y & = unsafe(layers[l])
        let qd = q_dim(shape)
        let kvd = kv_dim(shape)
        var inscope sites <- [mul_site(y.q, 2l * qd, w.packed, 2l * qd), mul_site(y.k, kvd, w.k, kvd),
            mul_site(y.v, kvd, w.v, kvd)]
        multiply(plans.qkv, sites, shape.dim, w.normed)
        for (g in segs) {
            let at = MetalSpan(buf = arena, off = k_at(g.slot, y.nth))
            use_kernel(enc, k, "MetalPfKvStoreF16_metal_pf_kv_store")
            bind(enc, 0, w.k)
            bind(enc, 1, w.v)
            bind(enc, 2, w.cosines)
            bind(enc, 3, w.sines)
            bind(enc, 4, y.head_norms + uint64(y.k_norm) * 4ul)
            bind_value(enc, 5, PfKvStoreArgs(hs = uint(HEAD), kvd = uint(kvd), half = uint(shape.rope / 2l), neox = 1u, norm = 1u, eps = shape.eps,
                row0 = uint(g.row0), pos0 = uint(g.start)))
            bind(enc, 6, at)
            bind(enc, 7, at + sizes.plane)
            go(enc, HEAD, 2l * shape.kv_heads, 1l, g.rows)
        }
        use_kernel(enc, k, "metal_dn_deint")
        bind(enc, 0, w.packed)
        bind(enc, 1, w.q)
        bind(enc, 2, w.q_gate)
        bind_value(enc, 3, DnDeintArgs(hs = uint(HEAD), qd = uint(qd), qs = uint(qd)))
        go(enc, 256l, qd, 256l, mp)
        fence(enc)
        use_kernel(enc, k, "metal_pf_qkn_rope_hx")
        for (i in range(4)) {
            bind(enc, i, w.q)
        }
        bind(enc, 4, w.cosines)
        bind(enc, 5, y.head_norms + uint64(y.q_norm) * 4ul)
        bind(enc, 6, w.sines)
        bind(enc, 7, w.cosines)
        bind(enc, 9, w.q_half)
        bind(enc, 10, w.q)
        bind_value(enc, 11, GkQknRopeArgs(hs = uint(HEAD), half = uint(shape.rope / 2l), neox = 1u, nh = uint(shape.heads), eps = shape.eps, win = 1u,
            qrow = uint(qd), cosrow = uint(shape.rope / 2l), nreal = uint(rows), hscale = 1.0 / sqrt(float(HEAD))))
        go(enc, HEAD / 2l, shape.heads, 1l, mp)
        fence(enc)
    }

    //! the attention's rows under their gates, as halves beside
    def window_gate(mp : int64) {
        use_kernel(enc, k, "MetalSigmulHX_metal_ew2")
        bind(enc, 0, w.att.f32)
        bind(enc, 1, w.q_gate)
        bind_value(enc, 2, uint(mp * q_dim(shape)))
        bind(enc, 4, w.att.half)
        go(enc, 64l, mp * q_dim(shape), 64l)
        fence(enc)
    }

    def const deltanet_args(l, rows : int64; split : bool) : DnArgs {
        let s = shape
        let y & = unsafe(layers[l])
        return DnArgs(cd = uint(conv_dim(s)), dconv = uint(s.taps), npos = uint(rows), kd = uint(s.key_heads * s.state), ds = uint(s.state),
            nvh = uint(s.value_heads), nkh = uint(s.key_heads), di = uint(value_dim(s)), eps = s.eps, qscale = 1.0 / sqrt(float(s.state)),
            split = split ? 1u : 0u, sslice = uint(y.nth * value_dim(s) * s.state), cslice = uint(y.nth * (s.taps - 1l) * conv_dim(s)),
            bstr = uint(gate_rows(s)))
    }

    //! a deltanet's rows, its output gate and its two small gates off the normed rows
    def deltanet_multiply(l, rows : int64; plans : LayerPlans; x : MulX; qkv, z, gates : MetalSpan; decode : bool) {
        let y & = unsafe(layers[l])
        var inscope sites <- [mul_site(y.q, conv_dim(shape), qkv, conv_dim(shape)), mul_site(y.k, value_dim(shape), z, value_dim(shape))]
        if (kinds[y.kind].f32_gates) {
            multiply_f32(y.v.w, gate_rows(shape), x.f32, gates, rows, decode)
        } else {
            sites |> push(mul_site(y.v, gate_rows(shape), gates, gate_rows(shape)))
        }
        multiply(plans.qkv, sites, shape.dim, x)
    }

    //! `rows` rows by `d` rows of F32 weights
    def multiply_f32(weights : MetalSpan; d : int64; x, y : MetalSpan; rows : int64; decode : bool) {
        use_kernel(enc, k, decode ? "metal_moe_router" : "metal_f32_exact_mulmm")
        bind(enc, 0, weights)
        bind(enc, 1, x)
        bind(enc, 2, y)
        if (decode) {
            bind(enc, 4, x)
            bind_value(enc, 5, moe_router_args(d, shape.dim, rows))
            go(enc, 256l, d, 1l, rows)
        } else {
            bind_value(enc, 3, uint(shape.dim))
            bind_value(enc, 4, uint(d))
            go(enc, 128l, rows, 32l, d / 64l)
        }
    }

    //! the last rows of each group for the convolutions of the rows to come
    def deltanet_history(l : int64; ka : DnArgs; qkv, at : MetalSpan; groups : int64) {
        let whole = MetalSpan(buf = arena)
        use_kernel(enc, k, "metal_dn_conv_hist")
        bind(enc, 0, qkv)
        bind(enc, 1, whole)
        bind(enc, 2, whole)
        bind(enc, 3, at)
        bind_value(enc, 4, ka)
        bind(enc, 5, whole)
        go(enc, 256l, conv_dim(shape), 256l, groups)
    }

    //! deltanet `l` over a window: each segment's rows take its stream's state on from row to row, the gated rows go to `w.att`
    def window_deltanet(l, mp, rows : int64; plans : LayerPlans) {
        let y & = unsafe(layers[l])
        let ka = deltanet_args(l, rows, false)
        let whole = MetalSpan(buf = arena)
        let groups = long_length(segs)
        var longest = 0l
        for (g in segs) {
            longest = max(longest, g.rows)
        }
        deltanet_multiply(l, mp, plans, w.normed, w.qkv, w.z, w.gates, false)
        use_kernel(enc, k, "MetalDnConvHX_metal_dn_conv")
        bind(enc, 0, w.qkv)
        bind(enc, 1, whole)
        bind(enc, 2, y.conv)
        bind(enc, 3, w.conv.f32)
        bind(enc, 4, w.groups)
        bind_value(enc, 5, ka)
        bind(enc, 6, w.conv.half)
        go(enc, 256l, conv_dim(shape), 256l, longest, groups)
        use_kernel(enc, k, "metal_dn_prep")
        bind(enc, 0, w.gates + y.write_at)
        bind(enc, 1, w.gates + y.decay_at)
        bind(enc, 2, y.decay)
        bind(enc, 3, y.decay_bias)
        bind_value(enc, 4, ka)
        go(enc, 64l, rows * shape.value_heads, 64l)
        fence(enc)
        deltanet_history(l, ka, w.qkv, w.groups, groups)
        use_kernel(enc, k, "MetalDnL2NormHX_metal_dn_l2norm")
        bind(enc, 0, w.conv.f32)
        bind_value(enc, 1, ka)
        bind(enc, 2, w.conv.half)
        go(enc, 256l, 2l * shape.key_heads, 8l, rows)
        fence(enc)
        use_kernel(enc, k, "MetalDnScanHSt16_metal_dn_scan")
        bind(enc, 0, w.conv.half)
        bind(enc, 1, whole)
        bind(enc, 2, w.gates + y.write_at)
        bind(enc, 3, w.gates + y.decay_at)
        bind(enc, 4, y.decay)
        bind(enc, 5, y.decay_bias)
        bind(enc, 6, w.att.f32)
        bind(enc, 7, whole)
        bind(enc, 8, w.groups)
        bind_value(enc, 9, ka)
        bind(enc, 10, whole)
        go(enc, 64l, shape.state, 16l, shape.value_heads, groups)
        fence(enc)
        use_kernel(enc, k, "MetalDnGateHX_metal_dn_gate")
        bind(enc, 0, w.z)
        bind(enc, 1, w.att.f32)
        bind(enc, 2, y.out_norm)
        bind(enc, 3, w.att.half)
        bind_value(enc, 4, GkDnGateArgs(nvh = ka.nvh, di = ka.di, ds = ka.ds, eps = shape.eps))
        go(enc, 256l, shape.value_heads, 8l, rows)
        fence(enc)
    }

    //! the states the segments leave as checkpoints
    def window_saves {
        let whole = MetalSpan(buf = arena)
        fence(enc)
        for (g in segs) {
            if (g.save >= 0l) {
                copy_row(whole + state_at(g.slot, streams[g.slot].live), whole + state_at(g.slot, 2l + g.save), int64(sizes.state / 4ul))
            }
        }
    }

    //! each segment's rows over the keys their stream has, into `w.att`
    def window_attend(l : int64; at : array<Segment>) {
        for (g, i in at, count()) {
            let part = w.parts + uint64(i) * w.part_bytes
            if (g.start + g.rows < TILE_KEYS) {
                routed_attention(l, w.q + uint64(g.row0 * q_dim(shape)) * 4ul, q_dim(shape), part, w.route + uint64(g.route) * ROUTE_ROW_BYTES, g.rows, 1l, false)
            } else {
                tiled_attention(l, g, part)
            }
        }
        fence(enc)
        for (g, i in at, count()) {
            let part = w.parts + uint64(i) * w.part_bytes
            let rows_at = w.att.f32 + uint64(g.row0 * q_dim(shape)) * 4ul
            if (g.start + g.rows < TILE_KEYS) {
                use_kernel(enc, k, "metal_sq_attn_comb_d")
                bind_merge(part, rows_at, w.route + uint64(g.route) * ROUTE_ROW_BYTES, 1l)
                go(enc, 128l, shape.heads * HALVES, 1l, g.rows)
            } else {
                let sp = split_of(g)
                if (sp.nsplit > 1l) {
                    use_kernel(enc, k, "metal_attn_flash_comb")
                    bind_merge(part, rows_at, w.route, sp.nsplit)
                    go(enc, 128l, shape.heads * HALVES, 1l, g.rows)
                }
            }
        }
        fence(enc)
    }

    def bind_merge(part, out, route : MetalSpan; pieces : int64) {
        bind(enc, 0, part)
        bind(enc, 1, out)
        bind(enc, 2, route)
        bind_value(enc, 3, SqAttnCombDArgs(nchmax = uint(pieces), nheads = uint(shape.heads * HALVES), hs = uint(HEAD / HALVES), hdiv = uint(HALVES)))
        bind(enc, 20, w.cosines)
    }

    //! `rows` roped Q rows, each over the keys its route names, into partial sums of `slices` a head; `packed` = each head's gate
    //! lies past its query, and is applied
    def routed_attention(l : int64; q : MetalSpan; stride : int64; part, route : MetalSpan; rows, slices : int64; packed : bool) {
        let whole = MetalSpan(buf = arena)
        let kvd = uint(kv_dim(shape))
        use_kernel(enc, k, "MetalSqAttnDWF16_metal_sq_attn_d")
        bind(enc, 0, whole)
        bind(enc, 1, whole)
        bind(enc, 2, q)
        bind(enc, 3, part)
        bind(enc, 4, route)
        bind_value(enc, 5, SqAttnDArgs(lay = uint(layers[l].nth) * kvd, kstride = kvd, nheads = uint(shape.heads), kv_mul = uint(shape.heads / shape.kv_heads),
            hs = uint(HEAD), scale = 1.0 / sqrt(float(HEAD)), qstride = uint(stride), nsgs = uint(slices),
            qhs = packed ? uint(2l * HEAD) : 0u, gated = packed ? 1u : 0u))
        go(enc, 64l, shape.heads, 1l, slices, rows)
    }

    def split_of(g : Segment) : AttnFlashSplitPlan =>
        attn_flash_split_plan(AttnSplitBackEnd.matrix_unit, KVDtype.f16, shape.head, shape.heads, g.rows, g.start + g.rows, 0l)

    //! ... on the matrix unit: into the rows where one piece takes the keys, else into partial sums
    def tiled_attention(l : int64; g : Segment; part : MetalSpan) {
        let qd = q_dim(shape)
        let sp = split_of(g)
        let nk = uint(g.start + g.rows)
        let ka = AttnArgs(qd = uint(qd), kv_dim = uint(kv_dim(shape)), head_size = uint(shape.head), kv_mul = uint(shape.heads / shape.kv_heads),
            npos = nk, np32 = (nk + 31u) / 32u * 32u, scale = 1.0 / sqrt(float(shape.head)), qoff = uint(g.start), qrows = uint(g.rows))
        let at = MetalSpan(buf = arena, off = k_at(g.slot, layers[l].nth))
        use_kernel(enc, k, "metal_attn_flash_split256")
        bind(enc, 0, w.q_half + uint64(g.row0 * qd) * 2ul)
        bind(enc, 1, at)
        bind(enc, 2, at + sizes.plane)
        bind(enc, 3, sp.nsplit == 1l ? w.att.f32 + uint64(g.row0 * qd) * 4ul : part)
        bind_value(enc, 4, attn_flash_split_args(ka, uint(sp.split_keys), uint(sp.nsplit)))
        metal_dispatch_threadgroups(enc, uint3(uint(sp.tiles), uint(shape.heads), uint(sp.nsplit)), uint3(128u, 1u, 1u))
    }

    def add_norm_half(x, add, norm : MetalSpan; to : MulX; rows : int64) {
        use_kernel(enc, k, "metal_add_rms_hx")
        bind(enc, 0, x)
        bind(enc, 1, add)
        bind(enc, 2, norm)
        bind(enc, 3, to.f32)
        bind(enc, 12, to.half)
        bind_value(enc, 13, GkAddRmsArgs(dim = uint(shape.dim), add_on = 1u, eps = shape.eps, ascale = 1.0))
        go(enc, 256l, rows, 1l)
        fence(enc)
    }

    //! the rest of layer `l` past its attention, and the next layer's norm
    def window_rest(l, mp : int64; plans : LayerPlans) {
        let y & = unsafe(layers[l])
        if (plans.out[0].convert) {
            encode_convert(enc, k, plans.out[0], mp, out_width(shape, y.deltanet), w.att)
            fence(enc)
        }
        var inscope out_site <- [mul_site(y.o, shape.dim, w.out, shape.dim)]
        multiply(plans.out, out_site, out_width(shape, y.deltanet), w.att)
        add_norm_half(w.x, w.out, y.ffn_norm, w.normed, mp)
        var inscope gate_sites <- [mul_site(y.gate, shape.ffn, w.gate.f32, shape.ffn),
            mul_site(y.up, shape.ffn, w.up, shape.ffn)]
        multiply(plans.gate_up, gate_sites, shape.dim, w.normed)
        use_kernel(enc, k, "MetalSwigluHX_metal_ew2")
        bind(enc, 0, w.gate.f32)
        bind(enc, 1, w.up)
        bind_value(enc, 2, uint(mp * shape.ffn))
        bind(enc, 4, w.gate.half)
        go(enc, 64l, mp * shape.ffn, 64l)
        fence(enc)
        var inscope down_site <- [mul_site(y.down, shape.dim, w.out, shape.dim)]
        multiply(plans.down, down_site, shape.ffn, w.gate)
        add_norm_half(w.x, w.out, layers[l + 1l].attn_norm, w.normed, mp)
    }

    //! the last layer, an attention, on the rows that end a prompt alone: they finish as a decode step's rows do
    def window_last {
        var inscope lasts <- [for (g in segs); Segment(slot = g.slot, row0 = g.row0 + g.rows - 1l, rows = 1l, start = g.start + g.rows - 1l, route = g.route + g.rows - 1l); where g.ends]
        return if (empty(lasts))
        let l = shape.layers - 1l
        window_attend(l, lasts)
        for (g, i in lasts, count()) {
            copy_row(w.att.f32 + uint64(g.row0 * q_dim(shape)) * 4ul, d.att.f32 + uint64(int64(i) * q_dim(shape)) * 4ul, q_dim(shape))
            copy_row(w.q_gate + uint64(g.row0 * q_dim(shape)) * 4ul, d.z + uint64(int64(i) * q_dim(shape)) * 4ul, q_dim(shape))
            copy_row(w.x + uint64(g.row0 * shape.dim) * 4ul, d.x + uint64(int64(i) * shape.dim) * 4ul, shape.dim)
        }
        fence(enc)
        let rows = long_length(lasts)
        use_kernel(enc, k, "MetalSigmul_metal_ew2")
        bind(enc, 0, d.att.f32)
        bind(enc, 1, d.z)
        bind_value(enc, 2, uint(rows * q_dim(shape)))
        go(enc, 64l, rows * q_dim(shape), 64l)
        fence(enc)
        if (rows == 1l && fused) {
            step_rest_one(l)
        } else {
            var inscope plans <- pass_plans(rows, true, false)
            step_rest(l, rows, plans[layers[l].kind])
        }
        step_head(rows)
    }

    def copy_row(from, to : MetalSpan; n : int64) {
        use_kernel(enc, k, "metal_copy_row")
        bind(enc, 0, from)
        bind(enc, 1, to)
        bind_value(enc, 2, uint(n))
        go(enc, 256l, n, 256l)
    }

    // ===== decode =====

    def override decode(asks : array<DecodeAsk>; var out : array<DecodeAnswer>) : void {
        delete out
        out <- [for (a in asks); DecodeAnswer(id = a.id)]
        var inscope fed : array<int64>      // the asks of the step being gathered
        for (a, i in asks, count()) {
            var st & = unsafe(streams[held(a.id)])
            if (a.feed < 0l) {
                answer(st, out[i])
            } elif (st.fed >= plan.ctx) {
                out[i].why = "the context of {plan.ctx} tokens is full"
            } else {
                st.s.recent |> push(a.feed)
                fed |> push(int64(i))
                if (long_length(fed) == ROWS_A_PASS) {
                    step(asks, fed, long_length(asks) <= ROWS_A_PASS, out)
                    fed |> clear()
                }
            }
        }
        if (!empty(fed)) {
            step(asks, fed, long_length(asks) <= ROWS_A_PASS, out)
        }
    }

    def answer(var st : Stream; var ans : DecodeAnswer) {
        let tok = sample_next(st.s, st.ask.sampler)
        if (tok >= 0l) {
            ans.toks |> push(tok)
        }
    }

    def keep_logits(var st : Stream; row : int64) {
        unsafe {
            memcpy(addr(st.s.logits[0]), host_at(d.logits) + row * shape.vocab, shape.vocab * 4l)
        }
    }

    def step(asks : array<DecodeAsk>; fed : array<int64>; whole : bool; var out : array<DecodeAnswer>) {
        var inscope slots <- [for (i in fed); held(asks[i].id)]
        var inscope now <- take_step(asks, fed, slots)
        if (whole && can_go_ahead(slots)) {
            ahead <- send_step(slots, 1l - now.desk, desks[now.desk].pick, 1l)
        }
        land(now.cbs)
        let picks = unsafe(reinterpret<uint?>(host_at(desks[now.desk].pick)))
        for (i, slot, r in fed, slots, count()) {
            var st & = unsafe(streams[slot])
            st.fed++
            st.live ^= 1l
            st.rows |> push(asks[i].feed)
            if (picks_alone(st)) {
                out[i].toks |> push(int64(unsafe(picks[r])))
            } else {
                keep_logits(st, int64(r))
                answer(st, out[i])
            }
        }
    }

    //! the step of these asks: the one sent ahead where it is that one, else sent now
    def take_step(asks : array<DecodeAsk>; fed, slots : array<int64>) : Flight {
        if (foreseen(asks, fed, slots)) return <- ahead
        drop_ahead()
        seat = desks[0]
        unsafe {
            var toks = reinterpret<uint?>(host_at(seat.tok))
            for (i, r in fed, count()) {
                toks[r] = uint(asks[i].feed)
            }
        }
        return <- send_step(slots, 0l, seat.tok, 0l)
    }

    //! the step already sent is the one asked for: the same streams at the same positions, each fed its own pick
    def foreseen(asks : array<DecodeAsk>; fed, slots : array<int64>) : bool {
        return false if (empty(ahead.cbs) || long_length(slots) != long_length(ahead.slots))
        let picks = unsafe(reinterpret<uint?>(host_at(desks[1l - ahead.desk].pick)))
        for (i, slot, was, at, r in fed, slots, ahead.slots, ahead.at, count()) {
            return false if (slot != was || streams[slot].fed != at || asks[i].feed != int64(unsafe(picks[r])))
        }
        return true
    }

    //! the next step needs nothing from the host: the GPU picks every token, and every stream has a row left
    def can_go_ahead(slots : array<int64>) : bool {
        for (slot in slots) {
            let st & = unsafe(streams[slot])
            return false if (!picks_alone(st) || st.fed + 1l >= plan.ctx)
        }
        return true
    }

    //! sends a step of `slots`, a row each fed from `toks`, `past` positions beyond what each stream has
    def send_step(slots : array<int64>; desk : int64; toks : MetalSpan; past : int64) : Flight {
        let rows = long_length(slots)
        var keys = 0l
        var greedy = false
        var f = Flight(desk = desk)
        f.slots := slots
        f.at |> reserve(rows)
        seat = desks[desk]
        for (slot, r in slots, count()) {
            let st & = unsafe(streams[slot])
            let at = st.fed + past
            f.at |> push(at)
            rope_into(seat.cosines, seat.sines, int64(r), at, 1l)
            route_into(seat.route, int64(r), slot, at + 1l)
            group_into(seat.groups, int64(r), int64(r), 1l, slot, st.live ^ past, st.live ^ past ^ 1l)
            keys = max(keys, at + 1l)
            greedy ||= picks_alone(st)
        }
        open_pass()
        encode_embed(toks, d.x, rows)
        if (rows == 1l && fused) {
            for (l in range64(shape.layers)) {
                if (layers[l].deltanet) {
                    step_deltanet_one(l)
                } else {
                    step_attention_one(l, keys)
                }
                step_rest_one(l)
                step_cut(l)
            }
        } else {
            var inscope plans <- pass_plans(rows, true, true)
            step_first_norm(rows)
            for (l in range64(shape.layers)) {
                if (layers[l].deltanet) {
                    step_deltanet(l, rows, plans[layers[l].kind])
                } else {
                    step_attention(l, rows, keys, plans[layers[l].kind])
                }
                step_rest(l, rows, plans[layers[l].kind])
                step_cut(l)
            }
        }
        step_head(rows)
        if (greedy) {
            step_pick(rows)
        }
        send_pass()
        f.cbs <- sent
        return <- f
    }

    //! the GPU's own argmax is the stream's token
    def picks_alone(st : Stream) : bool => st.s.constrain == null && sampler_is_argmax(st.ask.sampler)

    def step_cut(l : int64) {
        if (l == 0l) {   // the GPU starts on the first layer while the rest is encoded
            send_pass()
            open_pass()
        }
    }

    //! a row's norm and up to three multiplies of it, a dispatch a format
    def fat_norm(x, norm : MetalSpan; n : int64; sites : array<MulSite>) {
        for (f in metal_formats()) {
            var inscope mine <- [for (o in sites); mul_site(o.w, o.d, o.y, o.stride); where o.w.fmt == f]
            if (!empty(mine)) {
                fused_norm(enc, k, x, norm, n, shape.eps, mine)
            }
        }
        fence(enc)
    }

    def step_first_norm(rows : int64) {
        step_norm(layers[0].attn_norm, rows)
    }

    def step_norm(norm : MetalSpan; rows : int64) {
        if (rows <= 2l) {
            use_kernel(enc, k, halves ? "MetalRmsNormHX_metal_rmsnorm" : "MetalRmsNorm_metal_rmsnorm")
            bind_norm(d.x, norm, d.normed.f32)
            if (halves) {
                bind(enc, 5, d.normed.half)
            }
        } else {
            use_kernel(enc, k, "MetalRmsNormHXT_metal_rmsnorm")
            bind_norm(d.x, norm, d.normed.f32)
            bind(enc, 5, d.normed.half)
            bind(enc, 6, d.normed.grouped)
            bind(enc, 7, d.normed.sums)
        }
        go(enc, 256l, rows, 1l)
        fence(enc)
    }

    def step_deltanet_one(l : int64) {
        let y & = unsafe(layers[l])
        var inscope sites <- [mul_site(y.q, conv_dim(shape), d.qkv, conv_dim(shape)), mul_site(y.k, value_dim(shape), d.z, value_dim(shape))]
        if (kinds[y.kind].f32_gates) {
            step_norm(y.attn_norm, 1l)
            multiply_f32(y.v.w, gate_rows(shape), d.normed.f32, d.gates, 1l, true)
        } else {
            sites |> push(mul_site(y.v, gate_rows(shape), d.gates, gate_rows(shape)))
        }
        fat_norm(d.x, y.attn_norm, shape.dim, sites)
        step_state(l, 1l)
    }

    def step_deltanet(l, rows : int64; plans : LayerPlans) {
        deltanet_multiply(l, rows, plans, d.normed, d.qkv, d.z, d.gates, true)
        step_state(l, rows)
    }

    //! a row of each stream through deltanet `l`: from the state its group names into the other, the gated row into `d.att`
    def step_state(l, rows : int64) {
        let y & = unsafe(layers[l])
        let ka = deltanet_args(l, rows, true)
        let whole = MetalSpan(buf = arena)
        use_kernel(enc, k, "MetalDnStepFusedSt16_metal_dn_step_fused")
        bind(enc, 0, d.qkv)
        bind(enc, 1, whole)
        bind(enc, 2, y.conv)
        bind(enc, 3, whole)
        bind(enc, 4, d.gates + y.write_at)
        bind(enc, 5, d.gates + y.decay_at)
        bind(enc, 6, y.decay)
        bind(enc, 7, y.decay_bias)
        bind(enc, 8, d.att.f32)
        bind(enc, 9, whole)
        bind(enc, 10, seat.groups)
        bind_value(enc, 11, ka)
        bind(enc, 12, whole)
        bind(enc, 13, d.z)
        bind(enc, 14, y.out_norm)
        go(enc, 4l * shape.state, shape.value_heads, 1l, rows)
        deltanet_history(l, ka, d.qkv, seat.groups, rows)
        fence(enc)
    }

    //! a step's attention row: each head's query and gate, then the keys, then the values
    def qkv_sites(l : int64) : array<MulSite> {
        let y & = unsafe(layers[l])
        let qd = 2l * q_dim(shape)
        let kvd = kv_dim(shape)
        let row = qd + 2l * kvd
        return <- [mul_site(y.q, qd, d.qkv, row), mul_site(y.k, kvd, d.qkv + uint64(qd) * 4ul, row),
            mul_site(y.v, kvd, d.qkv + uint64(qd + kvd) * 4ul, row)]
    }

    def step_attention_one(l, keys : int64) {
        var inscope sites <- qkv_sites(l)
        fat_norm(d.x, layers[l].attn_norm, shape.dim, sites)
        step_attend(l, 1l, keys)
    }

    def step_attention(l, rows, keys : int64; plans : LayerPlans) {
        var inscope sites <- qkv_sites(l)
        multiply(plans.qkv, sites, shape.dim, d.normed)
        step_attend(l, rows, keys)
    }

    //! the step's Q, K and V rows normed and roped, the K and V rows into their streams' planes, and Q's attention over all of them
    def step_attend(l, rows, keys : int64) {
        let y & = unsafe(layers[l])
        let qd = 2l * q_dim(shape)
        let kvd = kv_dim(shape)
        let row = qd + 2l * kvd
        let whole = MetalSpan(buf = arena)
        use_kernel(enc, k, "metal_qkn_rope_b16")
        bind(enc, 0, d.qkv)
        bind(enc, 1, d.qkv)
        bind(enc, 2, whole)
        bind(enc, 3, whole)
        bind(enc, 4, seat.cosines)
        bind(enc, 5, y.head_norms)
        bind(enc, 6, seat.sines)
        bind(enc, 7, seat.cosines)
        bind(enc, 8, seat.route)
        bind(enc, 10, d.qkv)
        bind_value(enc, 11, GkQknRopeArgs(qd = uint(qd), kvd = uint(kvd), hs = uint(HEAD), half = uint(shape.rope / 2l), neox = 1u, nh = uint(shape.heads),
            layerbase = uint(y.nth * kvd), qwoff = y.q_norm, kwoff = y.k_norm, eps = shape.eps, qstride = uint(2l * HEAD), kvrow = uint(row),
            qrow = uint(row), cosrow = uint(shape.rope / 2l)))
        go(enc, HEAD / 2l, shape.heads + 2l * shape.kv_heads, 1l, rows)
        fence(enc)
        let slices = attn_d_groups(keys)
        routed_attention(l, d.qkv, row, d.parts, seat.route, rows, slices, true)
        fence(enc)
        let grouped = rows > 2l
        use_kernel(enc, k, grouped ? "metal_sq_attn_comb_d_xt" : "metal_sq_attn_comb_d")
        bind_merge(d.parts, d.att.f32, seat.route, slices)
        if (grouped) {
            bind(enc, 14, d.att.grouped)
            bind(enc, 15, d.att.sums)
        }
        go(enc, 128l, shape.heads * HALVES, 1l, rows)
        fence(enc)
    }

    def add_into_x(rows : int64) {
        use_kernel(enc, k, "MetalAdd_metal_ew2")
        bind(enc, 0, d.x)
        bind(enc, 1, d.out)
        bind_value(enc, 2, uint(rows * shape.dim))
        bind_value(enc, 3, 1.0)
        go(enc, 64l, rows * shape.dim, 64l)
        fence(enc)
    }

    //! one row past its attention: the output multiply adds into x, the feed-forward's norm rides its gate and up
    def step_rest_one(l : int64) {
        let y & = unsafe(layers[l])
        fused_add(enc, k, d.att.f32, d.x, out_width(shape, y.deltanet), mul_site(y.o, shape.dim, d.x, shape.dim))
        fence(enc)
        fused_gate(enc, k, d.x, y.ffn_norm, d.normed.f32, shape.dim, shape.eps, y.gate, y.up, shape.ffn, d.gate.f32)
        fence(enc)
        var inscope down_plan <- [pick_mul(mul_ask(y.down.fmt, shape.dim, shape.ffn, 1l), box)]
        var inscope site <- [mul_site(y.down, shape.dim, d.out, shape.dim)]
        multiply(down_plan, site, shape.ffn, d.gate)
        add_into_x(1l)
    }

    //! x takes `d.out`, and its norm under `norm` goes to `d.normed` in the forms `rows` rows are multiplied in
    def step_add_norm(norm : MetalSpan; rows : int64) {
        if (rows <= 2l && halves) {
            add_norm_half(d.x, d.out, norm, d.normed, rows)
            return
        }
        if (rows <= 2l) {
            add_norm(d.x, d.out, norm, d.normed.f32, rows)
        } else {
            use_kernel(enc, k, "metal_add_rms_hxt")
            bind(enc, 0, d.x)
            bind(enc, 1, d.out)
            bind(enc, 2, norm)
            bind(enc, 3, d.normed.f32)
            bind(enc, 12, d.normed.half)
            bind(enc, 14, d.normed.grouped)
            bind(enc, 15, d.normed.sums)
            bind_value(enc, 16, GkAddRmsArgs(dim = uint(shape.dim), add_on = 1u, eps = shape.eps, ascale = 1.0))
            go(enc, 256l, rows, 1l)
        }
        fence(enc)
    }

    def step_rest(l, rows : int64; plans : LayerPlans) {
        let y & = unsafe(layers[l])
        if (plans.out[0].convert) {
            encode_convert(enc, k, plans.out[0], rows, out_width(shape, y.deltanet), d.att)
            fence(enc)
        }
        var inscope out_site <- [mul_site(y.o, shape.dim, d.out, shape.dim)]
        multiply(plans.out, out_site, out_width(shape, y.deltanet), d.att)
        step_add_norm(y.ffn_norm, rows)
        var inscope gate_sites <- [mul_site(y.gate, shape.ffn, d.gate.f32, shape.ffn),
            mul_site(y.up, shape.ffn, d.up, shape.ffn)]
        multiply(plans.gate_up, gate_sites, shape.dim, d.normed)
        use_kernel(enc, k, rows > 2l ? "MetalSwigluHXT_metal_ew2" : halves ? "MetalSwigluHX_metal_ew2" : "MetalSwiglu_metal_ew2")
        bind(enc, 0, d.gate.f32)
        bind(enc, 1, d.up)
        bind_value(enc, 2, uint(rows * shape.ffn))
        if (rows > 2l || halves) {
            bind(enc, 4, d.gate.half)
        }
        if (rows > 2l) {
            bind_value(enc, 8, uint(shape.ffn))
            bind(enc, 9, d.gate.grouped)
            bind(enc, 10, d.gate.sums)
        }
        go(enc, 64l, rows * shape.ffn, 64l)
        fence(enc)
        var inscope down_site <- [mul_site(y.down, shape.dim, d.out, shape.dim)]
        multiply(plans.down, down_site, shape.ffn, d.gate)
        step_add_norm(l + 1l < shape.layers ? layers[l + 1l].attn_norm : out_norm, rows)
    }

    //! the rows' logits; they come normed from their last layer, a fused row aside
    def step_head(rows : int64) {
        var inscope site <- [mul_site(table_out, shape.vocab, d.logits, shape.vocab)]
        if (rows == 1l && fused) {
            fat_norm(d.x, out_norm, shape.dim, site)
        } else {
            var inscope head_plan <- [pick_mul(mul_ask(table_out.fmt, shape.vocab, shape.dim, rows, true), box)]
            multiply(head_plan, site, shape.dim, d.normed)
        }
    }

    def step_pick(rows : int64) {
        use_kernel(enc, k, "metal_argmax_slices")
        bind(enc, 0, d.logits)
        bind(enc, 1, d.slice_max)
        bind(enc, 2, d.slice_id)
        bind_value(enc, 3, uint(shape.vocab))
        go(enc, 1024l, ARGMAX_SLICES, 1l, rows)
        fence(enc)
        use_kernel(enc, k, "metal_argmax_merge")
        bind(enc, 0, d.slice_max)
        bind(enc, 1, d.slice_id)
        bind(enc, 2, seat.pick)
        go(enc, 64l, rows, 1l)
        fence(enc)
    }

    def finalize {
        drop_ahead()
        if (!empty(sent)) {
            land(sent)
        }
        for (b in weights) {
            metal_release(b)
        }
        weights |> clear()
        if (wired != null) {
            metal_release(wired)
        }
        if (arena != null) {
            metal_release(arena)
        }
        if (scratch != null) {
            metal_release(scratch)
        }
        delete k
        delete file
        delete streams
        delete layers
        delete kinds
        delete cosines
        delete sines
        delete segs
        sent |> clear()
        unsafe {
            delete said
        }
    }
}

//! a span's bytes on the CPU side of the one memory
def private host_at(s : MetalSpan) : float? {
    unsafe {
        return reinterpret<float?>(reinterpret<uint8?>(metal_buffer_contents(s.buf)) + int64(s.off))
    }
}

def private formats_of(f : Qwen35File) : array<KqFmt> => <- [for (x in metal_formats()); x; where any(f.planes) $(p) => !p.norm && p.fmt == x]

def private add_kernels(var k : MetalKit; f : Qwen35File) {
    for (x in formats_of(f)) {
        kit_add_format(k, x)
    }
    race_stems(kit_add, k, MetalRmsNormHX_metal_rmsnorm_msl)
    race_stems(kit_add, k, MetalRmsNormHXT_metal_rmsnorm_msl)
    race_stems(kit_add, k, MetalRmsNorm_metal_rmsnorm_msl)
    race_stems(kit_add, k, metal_pf_qkn_rope_hx_msl)
    race_stems(kit_add, k, MetalPfKvStoreF16_metal_pf_kv_store_msl)
    race_stems(kit_add, k, metal_attn_flash_comb_msl)
    race_stems(kit_add, k, metal_add_rms_msl)
    race_stems(kit_add, k, metal_add_rms_hx_msl)
    race_stems(kit_add, k, metal_add_rms_hxt_msl)
    race_stems(kit_add, k, MetalAdd_metal_ew2_msl)
    race_stems(kit_add, k, MetalSwiglu_metal_ew2_msl)
    race_stems(kit_add, k, MetalSwigluHX_metal_ew2_msl)
    race_stems(kit_add, k, MetalSwigluHXT_metal_ew2_msl)
    race_stems(kit_add, k, metal_sq_attn_comb_d_msl)
    race_stems(kit_add, k, metal_sq_attn_comb_d_xt_msl)
    race_stems(kit_add, k, metal_argmax_slices_msl)
    race_stems(kit_add, k, metal_argmax_merge_msl)
    race_stems(kit_add, k, metal_copy_row_msl)
    race_stems(kit_add, k, metal_attn_flash_split256_msl)
    race_stems(kit_add, k, metal_qkn_rope_b16_msl)
    race_stems(kit_add, k, MetalSqAttnDWF16_metal_sq_attn_d_msl)
    race_stems(kit_add, k, metal_dn_deint_msl)
    race_stems(kit_add, k, MetalSigmul_metal_ew2_msl)
    race_stems(kit_add, k, MetalSigmulHX_metal_ew2_msl)
    race_stems(kit_add, k, MetalDnConvHX_metal_dn_conv_msl)
    race_stems(kit_add, k, metal_dn_conv_hist_msl)
    race_stems(kit_add, k, MetalDnL2NormHX_metal_dn_l2norm_msl)
    race_stems(kit_add, k, metal_dn_prep_msl)
    race_stems(kit_add, k, MetalDnScanHSt16_metal_dn_scan_msl)
    race_stems(kit_add, k, MetalDnGateHX_metal_dn_gate_msl)
    race_stems(kit_add, k, MetalDnStepFusedSt16_metal_dn_step_fused_msl)
    race_stems(kit_add, k, metal_f32_exact_mulmm_msl)
    race_stems(kit_add, k, metal_moe_router_msl)
}

//! what keeps this driver from serving a file it can read
def private refuse_file(f : Qwen35File) : string {
    if (!empty(f.why)) return f.why
    apply_box_profile_runtime()
    let s & = unsafe(f.shape)
    if (!box_has_matrix_unit()) return "this GPU has no matrix unit"
    if (s.head != HEAD) return "a head of {s.head} values: {HEAD} is served"
    if (s.dim > MAX_DIM || q_dim(s) > MAX_DIM) return "rows of {max(s.dim, q_dim(s))} values: up to {MAX_DIM} are served"
    if (s.heads % s.kv_heads != 0l) return "{s.heads} heads over {s.kv_heads}"
    if (s.state != 128l) return "deltanet states {s.state} wide: 128 is served"
    if (s.taps < 2l || s.taps > 8l || s.value_heads % s.key_heads != 0l) return "deltanets of {s.taps} taps and {s.value_heads} heads over {s.key_heads}"
    if (f.layers[s.layers - 1l].deltanet) return "a last layer that is a deltanet"
    for (y in f.layers) {
        if (y.deltanet && any(f32_values(f, y.decay)) $(a) => a > 0.0) return "a deltanet whose state grows: it is kept in half floats"
        if (!y.deltanet && f.planes[y.q_norm].shard != f.planes[y.k_norm].shard) return "a layer's two head norms in two files"
    }
    for (p in f.planes) {
        if (!p.norm && !metal_serves(p.fmt)) return "no Metal kernels multiply {format_name(p.fmt)} weights"
    }
    return ""
}

let private PAGE = 16384ul

def private map_weights(var m : Qwen35Metal) : string {
    m.weights |> reserve(length(m.file.shards))
    for (s in m.file.shards) {
        let bytes = (s.bytes + PAGE - 1ul) / PAGE * PAGE
        if (bytes > metal_max_buffer_length(m.k.dev)) return "a weight file of {s.bytes} bytes is past this GPU's largest buffer"
        var pages = unsafe(reinterpret<void?>(s.base))
        var buf = unsafe(metal_new_buffer_no_copy_untracked(m.k.dev, pages, bytes))
        if (buf == null) return "the GPU cannot map the weight file"
        m.weights |> push(buf)
    }
    m.table_in = plane_at(m, m.file.embed)
    m.table_out = plane_at(m, m.file.head)
    m.out_norm = norm_at(m, m.file.out_norm)
    m.layers |> reserve(length(m.file.layers))
    let write_half = uint64(m.shape.value_heads) * 4ul
    for (l in m.file.layers) {
        var y = LayerSpans(deltanet = l.deltanet, nth = l.nth, attn_norm = norm_at(m, l.attn_norm), ffn_norm = norm_at(m, l.ffn_norm), q = plane_at(m, l.q),
            k = plane_at(m, l.k), v = plane_at(m, l.v), o = plane_at(m, l.o), gate = plane_at(m, l.gate), up = plane_at(m, l.up), down = plane_at(m, l.down))
        if (l.deltanet) {
            y.conv = norm_at(m, l.conv)
            y.out_norm = norm_at(m, l.out_norm)
            y.decay = norm_at(m, l.decay)
            y.decay_bias = norm_at(m, l.decay_bias)
            y.decay_at = l.decay_first ? 0ul : write_half
            y.write_at = l.decay_first ? write_half : 0ul
        } else {
            let q = m.file.planes[l.q_norm].off
            let k = m.file.planes[l.k_norm].off
            y.head_norms = norm_at(m, q < k ? l.q_norm : l.k_norm)
            y.q_norm = uint((q - min(q, k)) / 4ul)
            y.k_norm = uint((k - min(q, k)) / 4ul)
        }
        y.kind = kind_of(m, y, m.file.planes[l.v].norm)
        m.layers |> push(y)
    }
    let formats <- formats_of(m.file)
    m.halves = any(formats) $(f) => mul_has(f).two_half
    m.fused = all(formats) $(f) => metal_fuses(f)
    m.fused &&= all(m.kinds) $(y) => y.gate == y.up
    return ""
}

def private kind_of(var m : Qwen35Metal; y : LayerSpans; f32_gates : bool) : int {
    for (f, i in m.kinds, count()) {
        return i if (f.deltanet == y.deltanet && f.f32_gates == f32_gates && f.q == y.q.fmt && f.k == y.k.fmt && f.v == y.v.fmt && f.o == y.o.fmt && f.gate == y.gate.fmt && f.up == y.up.fmt && f.down == y.down.fmt)
    }
    m.kinds |> push(LayerFormats(deltanet = y.deltanet, f32_gates = f32_gates, q = y.q.fmt, k = y.k.fmt, v = y.v.fmt, o = y.o.fmt, gate = y.gate.fmt, up = y.up.fmt, down = y.down.fmt))
    return length(m.kinds) - 1
}

def private norm_at(var m : Qwen35Metal; i : int) : MetalSpan {
    let p = m.file.planes[i]
    return MetalSpan(buf = m.weights[p.shard], off = p.off)
}

def private plane_at(var m : Qwen35Metal; i : int) : MetalPlane {
    let p = m.file.planes[i]
    var w = norm_at(m, i)
    return metal_plane(p.fmt, w, MetalSpan(buf = m.weights[p.shard], off = p.scales), p.values)
}

//! the scratch's bytes, or the spans themselves once `b` has a buffer
def private lay_scratch(var m : Qwen35Metal; var b : Bump; ctx : int64; muls : uint64) {
    m.w = lay_window(b, m.shape, ctx)
    m.d = lay_step(b, m.shape)
    for (desk in m.desks) {
        desk = lay_desk(b, m.shape)
    }
    m.muls = take(b, muls)
}

def private settle(var m : Qwen35Metal; how : LlmSettings) : string {
    var why = ""
    let muls = mul_scratch_most(m.shape, m.kinds, m.table_out.fmt, m.box, why)
    if (!empty(why)) return why
    var count = Bump()
    lay_scratch(m, count, m.shape.max_ctx, muls)
    let room = metal_device_recommended_max_working_set_size(m.k.dev)
    let one = slot_sizes(m.file, 1l, 0l)
    let fixed = file_bytes(m.file) + count.top
    m.plan = plan_memory(
        MemCosts(max_ctx = m.shape.max_ctx, token = 2ul * one.plane, stream = 2ul * one.state, checkpoint = one.state, gpu_fixed = fixed,
            host_fixed = uint64(m.shape.max_ctx * m.shape.rope) * 4ul),
        MemAsk(ctx = how.ctx > 0l ? how.ctx : AUTO, streams = how.streams > 0l ? how.streams : AUTO),
        MemBox(gpu = min(room, metal_max_buffer_length(m.k.dev) + fixed), host = room, one_memory = true))
    if (!empty(m.plan.why)) return m.plan.why
    m.sizes = slot_sizes(m.file, m.plan.ctx, m.plan.checkpoints)
    m.arena = metal_new_buffer(m.k.dev, m.plan.streams_bytes)
    m.scratch = metal_new_buffer(m.k.dev, count.top)
    if (m.arena == null || m.scratch == null) return "the GPU refused {m.plan.streams_bytes + count.top} bytes for the streams"
    var b = Bump(buf = m.scratch)
    lay_scratch(m, b, m.plan.ctx, muls)
    return ""
}

def private wire(var m : Qwen35Metal) {
    m.wired = metal_new_residency_set(m.k.dev)
    return if (m.wired == null)
    for (b in m.weights) {
        metal_residency_set_add_buffer(m.wired, b)
    }
    metal_residency_set_add_buffer(m.wired, m.arena)
    metal_residency_set_add_buffer(m.wired, m.scratch)
    metal_residency_set_commit(m.wired)
    metal_residency_set_request(m.wired)
}

//! the file at `path` served from this box's GPU; null = `why` says what keeps it from it
def private note_missing(var gaps : table<KqFmt; MulHas>; plans : array<MulPlan>) {
    for (p in plans) {
        if (uint(p.missing) != 0u) {
            gaps[p.fmt] = (gaps?[p.fmt] ?? MulHas()) | p.missing
        }
    }
}

//! what this model goes the slow way for, a line each: a kernel its weights' format has none of
def private slow_paths(m : Qwen35Metal) : array<string> {
    var out : array<string>
    var inscope gaps : table<KqFmt; MulHas>
    for (f in m.kinds) {
        for (decode in [false, true]) {
            for (rows in range64(1l, (decode ? min(m.plan.streams, ROWS_A_PASS) : WINDOW) + 1l)) {
                var inscope p <- layer_plans(m.shape, f, rows, decode, decode, m.box)
                for (group in [unsafe(addr(p.qkv)), unsafe(addr(p.out)), unsafe(addr(p.gate_up)), unsafe(addr(p.down))]) {
                    note_missing(gaps, *group)
                }
            }
        }
    }
    let formats <- formats_of(m.file)
    out |> reserve(length(formats) * 3 + 1)
    for (f in formats) {
        let name = format_name(f)
        for (why in missing_words(gaps?[f] ?? MulHas())) {
            out |> push("{name}: {why}")
        }
        if (!metal_fuses(f)) {
            out |> push("{name}: no fused kernels for one stream's step: every layer of it runs the separate ones")
        }
    }
    if (any(m.kinds) $(y) => y.gate != y.up) {
        out |> push("a layer's gate and up weights are of two formats: one stream's step runs the separate kernels")
    }
    return <- out
}

def load_qwen35_metal(path : string; how : LlmSettings; var why : string&) : Qwen35Metal? {
    var file <- open_qwen35(path)
    why = refuse_file(file)
    var m = new Qwen35Metal(shape = file.shape, box = box_picks())
    m.file <- file
    if (empty(why) && needs_image(m.file)) {
        why = serve_image(m.file, path)
    }
    if (empty(why)) {
        m.k <- make_kit()
        add_kernels(m.k, m.file)
        why = m.k.err
    }
    if (empty(why)) {
        why = map_weights(*m)
    }
    if (empty(why)) {
        why = settle(*m, how)
    }
    if (!empty(why)) {
        unsafe {
            delete m
        }
        return null
    }
    for (what in slow_paths(*m)) {
        log_slow_path("qwen35 on metal", what)
    }
    if (m.shape.drafts) {
        log_slow_path("qwen35 on metal", "the file's drafting head is left out: a stream gets one token a step")
    }
    wire(*m)
    rope_rows(m.file, m.plan.ctx, m.cosines, m.sines)
    m.said = new Qwen35Text()
    m.said.said = unsafe(addr(m.file.words))
    m.streams |> resize(m.plan.streams)
    for (st in m.streams) {
        st.id = -1l
        st.rows |> reserve(m.plan.ctx)
        st.saves |> resize(m.plan.checkpoints)
        st.s.logits |> resize(m.shape.vocab)
        st.s.sample_scratch |> resize(m.shape.vocab)
    }
    return m
}

class Qwen35Family : LlmFamily {
    def override name : string => "qwen35"

    def override refuses(path : string; how : LlmSettings) : string {
        let why = refuse_settings(how)
        return why if (!empty(why))
        var inscope file <- open_qwen35(path, false)
        return refuse_file(file)
    }

    //! "" for a file of Q8_0 alone, which is read where it is mapped
    def override image_name(path : string; how : LlmSettings) : string {
        var inscope file <- open_qwen35(path, false)
        return empty(file.why) && needs_image(file) ? qwen35_image_path(path) : ""
    }

    def override image_ready(path : string; how : LlmSettings) : bool {
        var inscope file <- open_qwen35(path, false)
        return empty(file.why) && (!needs_image(file) || image_stands(file, path))
    }

    def override bake(path : string; how : LlmSettings) : string {
        var inscope file <- open_qwen35(path, false)
        let why = refuse_file(file)
        return why if (!empty(why))
        return needs_image(file) ? bake_image(file, path) : ""
    }

    def override load(path : string; how : LlmSettings; var why : string&) : LlmModel? {
        why = refuse_settings(how)
        return null if (!empty(why))
        return load_qwen35_metal(path, how, why)
    }
}

def private refuse_settings(how : LlmSettings) : string {
    return "the qwen35 family is served on metal, not on {how.home}" if (how.home != "metal")
    return "the qwen35 family has no mode '{how.mode}'" if (!empty(how.mode))
    return empty(how.drafter) ? "" : "the qwen35 family takes no drafter"
}

[init]
def private register_qwen35 {
    register_llm_family(new Qwen35Family())
}
