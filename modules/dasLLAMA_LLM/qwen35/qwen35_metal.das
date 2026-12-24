options gen2
options _dasllama_internal = true
options _metal_manual_dispatch = true   // its own pipelines and buffers: it holds none of the engine's `g_pso_*` slots

module qwen35_metal shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_chat_template
require dasllama/dasllama_common   // the box profile
require dasllama/dasllama_gpu_kernels_common   // GkClsSelArgs
require dasllama/dasllama_gpu_tier   // the layout of a landing
require dasllama/dasllama_kqformat
require dasllama/dasllama_kv_dtype
require dasllama/dasllama_metal_common   // the route rows
require dasllama/dasllama_metal_kernels   // the deltanet groups
require dasllama/dasllama_metal_memory
require dasllama/dasllama_metal_mul
require dasllama/dasllama_metal_weight_image
require dasllama/dasllama_sampler
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require dasllama_llm/dasllama_slots
require qwen35/qwen35_file
require daslib/linq
require math

//! Qwen3.5 on a Metal box with a matrix unit. The weights are the mapped pages of the file, or of the image baked from it; every
//! stream's K/V rows, deltanet states and checkpoints, and every scratch byte, are allocated at load. A prompt goes in windows,
//! several streams side by side; a decode call steps up to `ROWS_A_PASS` streams through the layers together. A stream's state
//! stands after its last row alone, so a prompt takes up another's rows only where a state was left: there, or at a checkpoint.

let private IMAGE = ImageKind(family = "qwen35", home = "metal", version = 1ul)     //!< the version goes up with the order the file's planes are taken in
let private WINDOW = 4096l              //! the rows of one prefill pass
let private SEGMENTS = 8l               //! the streams of one
let private LAYERS_A_COMMIT = 4l        //! the GPU starts on a pass's first layers while the rest is encoded
let private TILE_KEYS = 16l             //! the fewest keys the tiled attention walks: a shorter stream's rows go one by one, as a decode step's do
let private HEAD = 256l                 //! the one width of an attention head this family has
let private HALVES = HEAD / 128l        //! the attention's partial sums are kept in heads of 128
let private OPENER = 16l               //! the last tokens of a prompt its next turn may write otherwise: the reply's opener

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
    top_asks : MetalSpan                //! what each row asks of the kernel that picks its largest logits
    rng : MetalSpan                     //! the random state each of them is drawn with
    logits : MetalSpan
    top : MetalSpan                     //! the largest of them, the packed planes of a landing
    pick : MetalSpan                    //! the tokens the GPU found
}

//! a decode step the GPU has
struct private Flight {
    desk : int64
    slots : array<int64>                        //! a row each
    at : array<int64>                           //! the position each row is fed at
    @do_not_delete cbs : array<MetalCommandBuffer?>
}

//! the plans of one layer's multiplies over a pass's rows
struct private LayerPlans {
    qkv : array<MulPlan>                //! an attention layer's q, k and v; a deltanet's, its gate, and its two small gates unless they are F32
    out : array<MulPlan>
    gate_up : array<MulPlan>
    down : array<MulPlan>
}

//! the threads that norm a step's row of `n` values
def private norm_threads(n : int64) : int64 => n > ADD_RMS_MAX_DIM ? 1024l : 256l

//! the widest row the fused kernels read
def private widest(s : Qwen35Shape) : int64 => max(s.dim, max(q_dim(s), value_dim(s)))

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

//! the most scratch any pass's multiplies take, and whether every pass has a kernel for each
def private mul_scratch_most(s : Qwen35Shape; kinds : array<LayerFormats>; head : KqFmt; box : BoxPicks; var why : string&) : uint64 {
    var most = 0ul
    for (f in kinds) {
        for (decode in [false, true]) {
            for (rows in range64(1l, (decode ? ROWS_A_PASS : WINDOW) + 1l)) {
                var inscope p <- layer_plans(s, f, rows, decode, decode, box)
                if (!muls_served(p.qkv) || !muls_served(p.out) || !muls_served(p.gate_up) || !muls_served(p.down)) {
                    why = "no kernel multiplies this model's widths: {s.dim}, {s.ffn}, {q_dim(s)}, {kv_dim(s)}, {conv_dim(s)}, {value_dim(s)}"
                    return 0ul
                }
                most = max(most, max(max(muls_scratch(p.qkv), muls_scratch(p.out)), max(muls_scratch(p.gate_up), muls_scratch(p.down))))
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

def private lay_window(var b : MetalBump; s : Qwen35Shape; ctx : int64) : WindowSpans {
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

def private lay_step(var b : MetalBump; s : Qwen35Shape) : StepSpans {
    let n = ROWS_A_PASS
    let wide = max(q_dim(s), value_dim(s))
    var w : StepSpans   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
    w.x = take_floats(b, n, s.dim)
    w.normed = take_rows(b, n, s.dim, true)
    w.qkv = take_floats(b, n, max(2l * (q_dim(s) + kv_dim(s)), conv_dim(s)))
    w.z = take_floats(b, n, wide)
    w.gates = take_floats(b, n, gate_rows(s))
    w.parts = take_floats(b, 1l, max(attn_d_part_floats(n, s.heads, s.head, attn_d_groups(1l << 40l)), attn_d_part_floats(1l, s.heads, s.head, attn_tile_pieces(1l << 30l))))
    w.att = take_rows(b, n, wide, true)
    w.gate = take_rows(b, n, s.ffn, true)
    w.up = take_floats(b, n, s.ffn)
    w.out = take_floats(b, n, s.dim)
    w.slice_max = take_floats(b, n, ARGMAX_SLICES)
    w.slice_id = take_floats(b, n, ARGMAX_SLICES)
    return w
}

def private lay_desk(var b : MetalBump; s : Qwen35Shape) : Desk {
    let n = ROWS_A_PASS
    var w : Desk   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
    w.tok = take(b, uint64(n) * 4ul)
    w.cosines = take_floats(b, n, s.rope / 2l)
    w.sines = take_floats(b, n, s.rope / 2l)
    w.route = take(b, uint64(n) * ROUTE_ROW_BYTES)
    w.groups = take(b, uint64(n) * GROUP_BYTES)
    w.top_asks = take_floats(b, n, SEL_WORDS)
    w.rng = take_floats(b, n, 4l)
    w.logits = take_floats(b, n, s.vocab)
    w.top = take(b, uint64(cls_sel_plane_off(SEL_PLANES, n)))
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

def private slot_sizes(f : Qwen35File; ctx, checkpoints : int64) : SlotSizes {
    let s = f.shape
    let deltanets = uint64(layers_of(f, true))
    let plane = uint64(layers_of(f, false)) * uint64(ctx) * uint64(kv_dim(s)) * 2ul
    let matrices = (deltanets * uint64(value_dim(s)) * uint64(s.state) * 2ul + 255ul) & ~255ul
    let state = (matrices + deltanets * uint64(conv_dim(s)) * uint64(s.taps - 1l) * 4ul + 255ul) & ~255ul
    return SlotSizes(plane = plane, matrices = matrices, state = state, slot = 2ul * plane + uint64(2l + checkpoints) * state)
}

let private ARGMAX_SLICES = 64l

class Qwen35Metal : LlmModel {
    file : Qwen35File = Qwen35File()
    shape : Qwen35Shape
    k : MetalKit
    plan : MemPlan
    sizes : SlotSizes
    said : Qwen35Text?
    book : SlotBook = SlotBook()
    live : array<int64>                         //! which of a slot's two states stands after its last row: a step reads one and writes the other
    weights : MetalWeights
    @do_not_delete arena : MetalBuffer?         //! the slots, `sizes.slot` bytes each
    @do_not_delete scratch : MetalBuffer?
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
    steps_ahead : int64                         //! the steps sent ahead that were then asked for
    muls : MetalSpan                            //! the multiplies' own scratch
    box : BoxPicks = BoxPicks()
    cosines : array<float>                      //! the rope's rows, a position each
    sines : array<float>
    segs : array<Segment>
    gpu : MetalPass
    @do_not_delete enc : MetalComputeEncoder?   //! the open pass's

    def override const info : LlmInfo =>
        LlmInfo(family = "qwen35", home = "metal", ctx = plan.ctx, max_streams = plan.streams, prefill_cap = WINDOW, prefill_joint = true, picks_top = true, keeps_unclosed = true, shares_filed = true,
            dim = shape.dim, chunk = WINDOW, chunk_idle = WINDOW)
    def override const text : LlmText const? => said
    def override const stats : LlmStats => LlmStats(kv_bytes = int64(plan.streams_bytes + plan.extra_bytes), cache_pages = held_pages(book.extra), on_card = true, steps_ahead = steps_ahead,
        kept = "f16 rows and states, every stream's context and {plan.checkpoints} checkpoints, and {plan.extra_tokens} tokens and {plan.extra_checkpoints} states of extra cache set aside")
    def override const cached_len(prompt : array<int64>) : int64 => best_opening(book, prompt).rows
    def override const cache_list : array<CachedPrompt> => <- kept_prompts(book)
    def override cache_clear : CacheDropped => drop_kept(book)

    // ===== streams =====

    def override begin(var ask : StreamAsk) : BeginAnswer {
        return BeginAnswer(state = BeginState.refused, why = "this model takes no image or audio") if (!empty(ask.spans))
        var inscope s <- begin_stream(book, ask)
        if (s.answer.state == BeginState.ok) {
            take_opening(s)
        }
        return s.answer
    }

    //! What the slot had goes to the extra cache, then the opening's rows and the state after them into the slot; an empty opening
    //! starts from nothing. The copies are sent, not waited for: what reads them is sent behind them
    def take_opening(s : Start) {
        if (!empty(s.away.rows) || !empty(s.away.states)) {
            put_away_slot(s)
        }
        if (s.from.rows == 0l) {
            land(gpu.sent)
            unsafe {
                memset8(reinterpret<void?>(host_at(MetalSpan(buf = arena, off = state_at(s.slot, live[s.slot])))), 0u8, int(sizes.state))
            }
            return
        }
        let in_place = s.slot == s.from.slot
        return if (in_place && s.from.save < 0l)
        let whole = MetalSpan(buf = arena)
        let stands = whole + (s.from.slot < 0l ? state_at(-1l, s.from.save) : state_of(s.from.slot, s.from.save))
        enc = open_pass(gpu, k)
        for (r in s.back) {
            copy_rows(-1l, r.cache_row, s.slot, r.slot_row, r.rows)
        }
        if (s.from.slot >= 0l && !in_place) {
            copy_rows(s.from.slot, 0l, s.slot, 0l, s.from.rows)
        }
        if (s.save >= 0l) {
            copy_row(enc, k, stands, whole + state_of(s.slot, s.save), int64(sizes.state / 4ul))
        }
        copy_row(enc, k, stands, whole + state_of(s.slot, -1l), int64(sizes.state / 4ul))
        send_pass(gpu)
    }

    def put_away_slot(s : Start) {
        let whole = MetalSpan(buf = arena)
        enc = open_pass(gpu, k)
        for (r in s.away.rows) {
            copy_rows(s.slot, r.slot_row, -1l, r.cache_row, r.rows)
        }
        for (m in s.away.states) {
            copy_row(enc, k, whole + state_of(s.slot, m.save), whole + state_at(-1l, m.place), int64(sizes.state / 4ul))
        }
        send_pass(gpu)
    }

    //! `rows` rows of every attention layer from one slot to another; slot -1 is the extra cache, laid out as a slot of its own context
    def copy_rows(from, from_row, to, to_row, rows : int64) {
        let whole = MetalSpan(buf = arena)
        for (nth in range64(2l * layers_of(file, false))) {
            copy_row(enc, k, whole + row_at(from, nth, from_row), whole + row_at(to, nth, to_row), rows * kv_dim(shape) / 2l)
        }
    }

    //! row `row` of a slot's plane `nth`: the attention layers' keys, then their values
    def const row_at(slot, nth, row : int64) : uint64 =>
        (slot < 0l ? plan.streams_bytes : k_at(slot, 0l)) + uint64(nth * (slot < 0l ? plan.extra_tokens : plan.ctx) + row) * uint64(kv_dim(shape)) * 2ul

    def override end(id : int64; how : StreamEnd) : void {
        end_stream(book, id, how)
    }

    def override drop_all : void {
        drop_ahead()
        end_all(book)
    }

    // ===== a pass =====

    //! the step sent ahead is over and nobody takes its answer: what it wrote lies past every slot's rows, and in the state that is not live
    def drop_ahead {
        land(ahead.cbs)
    }

    //! slot `slot`'s K plane of attention layer `nth`; its V plane is `sizes.plane` past it
    def const k_at(slot, nth : int64) : uint64 => uint64(slot) * sizes.slot + uint64(nth) * uint64(plan.ctx) * uint64(kv_dim(shape)) * 2ul

    //! state `i` of slot `slot`: the two a step goes between, then the checkpoints. Slot -1 is the extra cache: its places alone
    def const state_at(slot, i : int64) : uint64 =>
        (slot < 0l ? row_at(-1l, 2l * layers_of(file, false), 0l) : uint64(slot) * sizes.slot + 2ul * sizes.plane) + uint64(i) * sizes.state

    //! a slot's checkpoint, or the state after its last row (-1)
    def const state_of(slot, save : int64) : uint64 => state_at(slot, save < 0l ? live[slot] : 2l + save)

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
        bind(enc, 0, (x, add, norm, y, GkAddRmsArgs(dim = uint(shape.dim), add_on = 1u, eps = shape.eps, ascale = 1.0)))
        go(enc, norm_threads(shape.dim), rows, 1l)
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
        seat = desks[0]
        segs |> clear()
        var used = 0l
        for (a in asks) {
            let slot = held(book, a.id)
            var st & = unsafe(book.slots[slot])
            var left = a.rows
            while (left > 0l) {
                let n = min(left, WINDOW - used)
                let start = long_length(st.rows)
                let save = feed_prompt(st, n, a.keep_at)
                segs |> push(Segment(slot = slot, row0 = used, rows = n, start = start, route = long_length(segs) * TILE_KEYS, ends = start + n == long_length(st.ask.prompt), save = save))
                left -= n
                used += n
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
            group_into(w.groups, int64(i), g.row0, g.rows, g.slot, live[g.slot], live[g.slot])
            let prompt & = unsafe(book.slots[g.slot].ask.prompt)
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
        enc = open_pass(gpu, k)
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
                send_pass(gpu)
                enc = open_pass(gpu, k)
            }
        }
        window_qkv(shape.layers - 1l, mp, rows, plans[layers[shape.layers - 1l].kind])
        window_last()
        window_saves()
        await_pass(gpu)
        var row = 0l
        for (g in segs) {
            if (g.ends) {
                keep_logits(book.slots[g.slot], seat.logits, row++)
            }
        }
    }

    def encode_embed(tok, x : MetalSpan; rows : int64) {
        encode_table_rows(enc, k, table_in, tok, x, shape.dim, rows)
        fence(enc)
    }

    def bind_norm(x, norm, y : MetalSpan) {
        bind(enc, 0, (x, norm, y, uint(shape.dim), shape.eps))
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
            bind(enc, 0, (w.k, w.v, w.cosines, w.sines, y.head_norms + uint64(y.k_norm) * 4ul,
                PfKvStoreArgs(hs = uint(HEAD), kvd = uint(kvd), half = uint(shape.rope / 2l), neox = 1u, norm = 1u, eps = shape.eps, row0 = uint(g.row0), pos0 = uint(g.start)),
                at, at + sizes.plane))
            go(enc, HEAD, 2l * shape.kv_heads, 1l, g.rows)
        }
        use_kernel(enc, k, "metal_dn_deint")
        bind(enc, 0, (w.packed, w.q, w.q_gate, DnDeintArgs(hs = uint(HEAD), qd = uint(qd), qs = uint(qd))))
        go(enc, 256l, qd, 256l, mp)
        fence(enc)
        use_kernel(enc, k, "metal_pf_qkn_rope_hx")
        for (i in range(4)) {
            bind(enc, i, w.q)
        }
        bind(enc, 4, (w.cosines, y.head_norms + uint64(y.q_norm) * 4ul, w.sines, w.cosines))
        bind(enc, 9, (w.q_half, w.q,
            GkQknRopeArgs(hs = uint(HEAD), half = uint(shape.rope / 2l), neox = 1u, nh = uint(shape.heads), eps = shape.eps, win = 1u,
            qrow = uint(qd), cosrow = uint(shape.rope / 2l), nreal = uint(rows), hscale = 1.0 / sqrt(float(HEAD)))))
        go(enc, HEAD / 2l, shape.heads, 1l, mp)
        fence(enc)
    }

    //! the attention's rows under their gates, as halves beside
    def window_gate(mp : int64) {
        use_kernel(enc, k, "MetalSigmulHX_metal_ew2")
        bind(enc, 0, (w.att.f32, w.q_gate, uint(mp * q_dim(shape))))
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
        bind(enc, 0, (weights, x, y))
        if (decode) {
            bind(enc, 4, (x, moe_router_args(d, shape.dim, rows)))
            go(enc, 256l, d, 1l, rows)
        } else {
            bind(enc, 3, (uint(shape.dim), uint(d)))
            go(enc, 128l, rows, 32l, d / 64l)
        }
    }

    //! the last rows of each group for the convolutions of the rows to come
    def deltanet_history(l : int64; ka : DnArgs; qkv, at : MetalSpan; groups : int64) {
        let whole = MetalSpan(buf = arena)
        use_kernel(enc, k, "metal_dn_conv_hist")
        bind(enc, 0, (qkv, whole, whole, at, ka, whole))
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
        bind(enc, 0, (w.qkv, whole, y.conv, w.conv.f32, w.groups, ka, w.conv.half))
        go(enc, 256l, conv_dim(shape), 256l, longest, groups)
        use_kernel(enc, k, "metal_dn_prep")
        bind(enc, 0, (w.gates + y.write_at, w.gates + y.decay_at, y.decay, y.decay_bias, ka))
        go(enc, 64l, rows * shape.value_heads, 64l)
        fence(enc)
        deltanet_history(l, ka, w.qkv, w.groups, groups)
        use_kernel(enc, k, "MetalDnL2NormHX_metal_dn_l2norm")
        bind(enc, 0, (w.conv.f32, ka, w.conv.half))
        go(enc, 256l, 2l * shape.key_heads, 8l, rows)
        fence(enc)
        use_kernel(enc, k, "MetalDnScanHSt16_metal_dn_scan")
        bind(enc, 0, (w.conv.half, whole, w.gates + y.write_at, w.gates + y.decay_at, y.decay, y.decay_bias, w.att.f32, whole, w.groups, ka,
            whole))
        go(enc, 64l, shape.state, 16l, shape.value_heads, groups)
        fence(enc)
        use_kernel(enc, k, "MetalDnGateHX_metal_dn_gate")
        bind(enc, 0, (w.z, w.att.f32, y.out_norm, w.att.half, GkDnGateArgs(nvh = ka.nvh, di = ka.di, ds = ka.ds, eps = shape.eps)))
        go(enc, 256l, shape.value_heads, 8l, rows)
        fence(enc)
    }

    //! the states the segments leave as checkpoints
    def window_saves {
        let whole = MetalSpan(buf = arena)
        fence(enc)
        for (g in segs) {
            if (g.save >= 0l) {
                copy_row(enc, k, whole + state_at(g.slot, live[g.slot]), whole + state_at(g.slot, 2l + g.save), int64(sizes.state / 4ul))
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
        bind(enc, 0, (part, out, route,
            SqAttnCombDArgs(nchmax = uint(pieces), nheads = uint(shape.heads * HALVES), hs = uint(HEAD / HALVES), hdiv = uint(HALVES))))
        bind(enc, 20, w.cosines)
    }

    //! `rows` roped Q rows, each over the keys its route names, into partial sums of `slices` a head; `packed` = each head's gate
    //! lies past its query, and is applied
    def routed_attention(l : int64; q : MetalSpan; stride : int64; part, route : MetalSpan; rows, slices : int64; packed : bool) {
        let whole = MetalSpan(buf = arena)
        let kvd = uint(kv_dim(shape))
        use_kernel(enc, k, "MetalSqAttnDWF16_metal_sq_attn_d")
        bind(enc, 0, (whole, whole, q, part, route,
            SqAttnDArgs(lay = uint(layers[l].nth) * kvd, kstride = kvd, nheads = uint(shape.heads), kv_mul = uint(shape.heads / shape.kv_heads),
            hs = uint(HEAD), scale = 1.0 / sqrt(float(HEAD)), qstride = uint(stride), nsgs = uint(slices), qhs = packed ? uint(2l * HEAD) : 0u,
            gated = packed ? 1u : 0u)))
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
        bind(enc, 0, (w.q_half + uint64(g.row0 * qd) * 2ul, at, at + sizes.plane,
            sp.nsplit == 1l ? w.att.f32 + uint64(g.row0 * qd) * 4ul : part,
            attn_flash_split_args(ka, uint(sp.split_keys), uint(sp.nsplit))))
        metal_dispatch_threadgroups(enc, uint3(uint(sp.tiles), uint(shape.heads), uint(sp.nsplit)), uint3(128u, 1u, 1u))
    }

    def add_norm_half(x, add, norm : MetalSpan; to : MulX; rows : int64; threads : int64 = 256l) {
        use_kernel(enc, k, "metal_add_rms_hx")
        bind(enc, 0, (x, add, norm, to.f32))
        bind(enc, 12, (to.half, GkAddRmsArgs(dim = uint(shape.dim), add_on = 1u, eps = shape.eps, ascale = 1.0)))
        go(enc, threads, rows, 1l)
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
        bind(enc, 0, (w.gate.f32, w.up, uint(mp * shape.ffn)))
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
            copy_row(enc, k, w.att.f32 + uint64(g.row0 * q_dim(shape)) * 4ul, d.att.f32 + uint64(int64(i) * q_dim(shape)) * 4ul, q_dim(shape))
            copy_row(enc, k, w.q_gate + uint64(g.row0 * q_dim(shape)) * 4ul, d.z + uint64(int64(i) * q_dim(shape)) * 4ul, q_dim(shape))
            copy_row(enc, k, w.x + uint64(g.row0 * shape.dim) * 4ul, d.x + uint64(int64(i) * shape.dim) * 4ul, shape.dim)
        }
        fence(enc)
        let rows = long_length(lasts)
        use_kernel(enc, k, "MetalSigmul_metal_ew2")
        bind(enc, 0, (d.att.f32, d.z, uint(rows * q_dim(shape))))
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

    // ===== decode =====

    def override decode(asks : array<DecodeAsk>; var out : array<DecodeAnswer>) : void {
        delete out
        out <- [for (a in asks); DecodeAnswer(id = a.id)]
        var inscope fed : array<int64>      // the asks of the step being gathered
        for (a, i in asks, count()) {
            var st & = unsafe(book.slots[held(book, a.id)])
            if (a.feed < 0l) {
                answer(st, out[i])
            } elif (long_length(st.rows) >= plan.ctx) {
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

    def keep_logits(var st : Slot; from : MetalSpan; row : int64) {
        unsafe {
            memcpy(addr(st.s.logits[0]), host_at(from) + row * shape.vocab, shape.vocab * 4l)
        }
    }

    def step(asks : array<DecodeAsk>; fed : array<int64>; whole : bool; var out : array<DecodeAnswer>) {
        var inscope slots <- [for (i in fed); held(book, asks[i].id)]
        var inscope now <- take_step(asks, fed, slots)
        if (whole && can_go_ahead(slots)) {
            ahead <- send_step(slots, 1l - now.desk, desks[now.desk].pick, 1l)
        }
        land(now.cbs)
        let picks = unsafe(reinterpret<uint?>(host_at(desks[now.desk].pick)))
        let top = sel_landing_at(host_at(desks[now.desk].top), ROWS_A_PASS, long_length(fed))
        for (i, slot, r in fed, slots, count()) {
            var st & = unsafe(book.slots[slot])
            live[slot] ^= 1l
            feed_token(st, asks[i].feed)
            let from = draws_from(st, true)
            if (from.best) {
                out[i].toks |> push(int64(unsafe(picks[r])))
            } elif (!from.top || !answer_top(st, top, int64(r), out[i])) {
                keep_logits(st, desks[now.desk].logits, int64(r))
                answer(st, out[i])
            }
        }
    }

    //! the step of these asks: the one sent ahead where it is that one, else sent now
    def take_step(asks : array<DecodeAsk>; fed, slots : array<int64>) : Flight {
        if (foreseen(asks, fed, slots)) {
            steps_ahead++
            return <- ahead
        }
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
            return false if (slot != was || long_length(book.slots[slot].rows) != at || asks[i].feed != int64(unsafe(picks[r])))
        }
        return true
    }

    //! the next step needs nothing from the host: the GPU finds every token, and every stream has a row left
    def can_go_ahead(slots : array<int64>) : bool {
        for (slot in slots) {
            let st & = unsafe(book.slots[slot])
            return false if (!found_alone(st, draws_from(st, true)) || long_length(st.rows) + 1l >= plan.ctx)
        }
        return true
    }

    //! sends a step of `slots`, a row each fed from `toks`, `past` positions beyond what each stream has
    def send_step(slots : array<int64>; desk : int64; toks : MetalSpan; past : int64) : Flight {
        let rows = long_length(slots)
        var keys = 0l
        var draws : Draws
        var alone = true
        var f = Flight(desk = desk)
        f.slots := slots
        f.at |> reserve(rows)
        seat = desks[desk]
        for (slot, r in slots, count()) {
            var st & = unsafe(book.slots[slot])
            let at = long_length(st.rows) + past
            f.at |> push(at)
            rope_into(seat.cosines, seat.sines, int64(r), at, 1l)
            route_into(seat.route, int64(r), slot, at + 1l)
            group_into(seat.groups, int64(r), int64(r), 1l, slot, live[slot] ^ past, live[slot] ^ past ^ 1l)
            keys = max(keys, at + 1l)
            let from = draws_from(st, true)
            if (from.top) {
                ask_top(st, unsafe(reinterpret<void?>(host_at(seat.top_asks))), int64(r))
                unsafe {
                    reinterpret<int4?>(host_at(seat.rng))[r] = rng_after(st, past)
                }
            }
            draws |= from
            alone &&= found_alone(st, from)
        }
        enc = open_pass(gpu, k)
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
        if (draws.best) {
            step_pick(rows)
        }
        if (draws.top) {
            step_top(rows)
        }
        if (draws.top && alone) {
            step_draw(slots)
        }
        send_pass(gpu)
        f.cbs <- gpu.sent
        return <- f
    }

    def step_cut(l : int64) {
        if (l == 0l) {   // the GPU starts on the first layer while the rest is encoded
            send_pass(gpu)
            enc = open_pass(gpu, k)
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
            bind(enc, 5, (d.normed.half, d.normed.grouped, d.normed.sums))
        }
        go(enc, norm_threads(shape.dim), rows, 1l)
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
        bind(enc, 0, (d.qkv, whole, y.conv, whole, d.gates + y.write_at, d.gates + y.decay_at, y.decay, y.decay_bias, d.att.f32, whole,
            seat.groups, ka, whole, d.z, y.out_norm))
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

    //! one stream's row over many keys, eight of a K/V head's queries a tile, into partial sums of `pieces` a head
    def far_attention(l, stride, keys, pieces : int64) {
        let whole = MetalSpan(buf = arena)
        let kvd = uint(kv_dim(shape))
        let kv_mul = shape.heads / shape.kv_heads
        use_kernel(enc, k, "metal_sq_attn_tile_pk")
        bind(enc, 0, (whole, whole, d.qkv, d.parts, seat.route,
            SqAttnTileArgs(lay = uint(layers[l].nth) * kvd, kstride = kvd, nheads = uint(shape.heads), kv_mul = uint(kv_mul), hs = uint(HEAD),
            scale = 1.0 / sqrt(float(HEAD)), qstride = uint(stride), keys = uint(keys), rows = 1u, qhs = uint(2l * HEAD), gated = 1u, np = uint(pieces))))
        go(enc, 128l, pieces, 1l, shape.kv_heads * attn_tile_pack_chunks(1l, kv_mul))
    }

    //! the step's Q, K and V rows normed and roped, the K and V rows into their streams' planes, and Q's attention over all of them
    def step_attend(l, rows, keys : int64) {
        let y & = unsafe(layers[l])
        let qd = 2l * q_dim(shape)
        let kvd = kv_dim(shape)
        let row = qd + 2l * kvd
        let whole = MetalSpan(buf = arena)
        use_kernel(enc, k, "metal_qkn_rope_b16")
        bind(enc, 0, (d.qkv, d.qkv, whole, whole, seat.cosines, y.head_norms, seat.sines, seat.cosines, seat.route))
        bind(enc, 10, (d.qkv,
            GkQknRopeArgs(qd = uint(qd), kvd = uint(kvd), hs = uint(HEAD), half = uint(shape.rope / 2l), neox = 1u, nh = uint(shape.heads),
            layerbase = uint(y.nth * kvd), qwoff = y.q_norm, kwoff = y.k_norm, eps = shape.eps, qstride = uint(2l * HEAD), kvrow = uint(row),
            qrow = uint(row), cosrow = uint(shape.rope / 2l))))
        go(enc, HEAD / 2l, shape.heads + 2l * shape.kv_heads, 1l, rows)
        fence(enc)
        let tiled = attn_tile_far_pieces(rows, rows, shape.heads, shape.kv_heads, HEAD, keys, true)
        let pieces = tiled > 0l ? tiled : attn_d_groups(keys)
        if (tiled > 0l) {
            far_attention(l, row, keys, pieces)
        } else {
            routed_attention(l, d.qkv, row, d.parts, seat.route, rows, pieces, true)
        }
        fence(enc)
        let grouped = rows > 2l
        use_kernel(enc, k, grouped ? "metal_sq_attn_comb_d_xt" : "metal_sq_attn_comb_d")
        bind_merge(d.parts, d.att.f32, seat.route, pieces)
        if (grouped) {
            bind(enc, 14, (d.att.grouped, d.att.sums))
        }
        go(enc, 128l, shape.heads * HALVES, 1l, rows)
        fence(enc)
    }

    def add_into_x(rows : int64) {
        use_kernel(enc, k, "MetalAdd_metal_ew2")
        bind(enc, 0, (d.x, d.out, uint(rows * shape.dim), 1.0))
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
            add_norm_half(d.x, d.out, norm, d.normed, rows, norm_threads(shape.dim))
            return
        }
        if (rows <= 2l) {
            add_norm(d.x, d.out, norm, d.normed.f32, rows)
        } else {
            use_kernel(enc, k, "metal_add_rms_hxt")
            bind(enc, 0, (d.x, d.out, norm, d.normed.f32))
            bind(enc, 12, d.normed.half)
            bind(enc, 14, (d.normed.grouped, d.normed.sums,
                GkAddRmsArgs(dim = uint(shape.dim), add_on = 1u, eps = shape.eps, ascale = 1.0)))
            go(enc, norm_threads(shape.dim), rows, 1l)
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
        bind(enc, 0, (d.gate.f32, d.up, uint(rows * shape.ffn)))
        if (rows > 2l || halves) {
            bind(enc, 4, d.gate.half)
        }
        if (rows > 2l) {
            bind(enc, 8, (uint(shape.ffn), d.gate.grouped, d.gate.sums))
        }
        go(enc, 64l, rows * shape.ffn, 64l)
        fence(enc)
        var inscope down_site <- [mul_site(y.down, shape.dim, d.out, shape.dim)]
        multiply(plans.down, down_site, shape.ffn, d.gate)
        step_add_norm(l + 1l < shape.layers ? layers[l + 1l].attn_norm : out_norm, rows)
    }

    //! the rows' logits; they come normed from their last layer, a fused row aside
    def step_head(rows : int64) {
        var inscope site <- [mul_site(table_out, shape.vocab, seat.logits, shape.vocab)]
        if (rows == 1l && fused) {
            fat_norm(d.x, out_norm, shape.dim, site)
        } else {
            var inscope head_plan <- [pick_mul(mul_ask(table_out.fmt, shape.vocab, shape.dim, rows, true), box)]
            multiply(head_plan, site, shape.dim, d.normed)
        }
    }

    def step_pick(rows : int64) {
        use_kernel(enc, k, "metal_argmax_slices")
        bind(enc, 0, (seat.logits, d.slice_max, d.slice_id, uint(shape.vocab)))
        go(enc, 1024l, ARGMAX_SLICES, 1l, rows)
        fence(enc)
        use_kernel(enc, k, "metal_argmax_merge")
        bind(enc, 0, (d.slice_max, d.slice_id, seat.pick))
        go(enc, 64l, rows, 1l)
        fence(enc)
    }

    //! the largest logits of each row, for the host to draw from
    //! a plane (`SEL_PLANE_*`) of what the kernel that picks the largest logits leaves
    def const top_plane(k : int64) : MetalSpan => seat.top + uint64(cls_sel_plane_off(k, ROWS_A_PASS))

    def step_top(rows : int64) {
        use_kernel(enc, k, "metal_cls_select")
        bind(enc, 0, (seat.logits, seat.top_asks, top_plane(SEL_PLANE_HDR), top_plane(SEL_PLANE_IDS),
            top_plane(SEL_PLANE_VALS), top_plane(SEL_PLANE_REC), GkClsSelArgs(vocab = uint(shape.vocab))))
        go(enc, 1024l, rows, 1l)
        fence(enc)
    }

    //! the draw the host is about to make from them, so that the next step can go ahead of it
    def step_draw(slots : array<int64>) {
        use_kernel(enc, k, "metal_sel_draw")
        for (slot, r in slots, count()) {
            let how & = unsafe(book.slots[slot].ask.sampler)
            if (!sampler_is_argmax(how)) {
                bind(enc, 0, (top_plane(SEL_PLANE_HDR), top_plane(SEL_PLANE_IDS),
                    top_plane(SEL_PLANE_VALS), seat.rng + uint64(r) * 16ul, seat.pick + uint64(r) * 4ul,
                    MetalSelDrawArgs(row = uint(r), top_k = uint(how.top_k), temp = how.temp, top_p = how.top_p, min_p = how.min_p)))
                go(enc, 1024l, 1l, 1l)
            }
        }
        fence(enc)
    }

    def finalize {
        drop_ahead()
        delete gpu
        delete weights
        if (arena != null) {
            metal_release(arena)
        }
        if (scratch != null) {
            metal_release(scratch)
        }
        delete k
        delete file
        delete book
        delete live
        delete layers
        delete kinds
        delete cosines
        delete sines
        delete segs
        unsafe {
            delete said
        }
    }
}

def private add_kernels(var k : MetalKit; f : Qwen35File) {
    for (x in formats_of(f.weights)) {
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
    race_stems(kit_add, k, metal_cls_select_msl)
    race_stems(kit_add, k, metal_sel_draw_msl)
    race_stems(kit_add, k, metal_attn_flash_split256_msl)
    race_stems(kit_add, k, metal_qkn_rope_b16_msl)
    race_stems(kit_add, k, MetalSqAttnDWF16_metal_sq_attn_d_msl)
    race_stems(kit_add, k, metal_sq_attn_tile_pk_msl)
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

//! what this driver's kernels lack for a file it can read, whatever the GPU
def refuse_qwen35_metal(f : Qwen35File) : string {
    let s & = unsafe(f.shape)
    if (s.head != HEAD) return "a head of {s.head} values: {HEAD} is served"
    if (s.heads % s.kv_heads != 0l) return "{s.heads} heads over {s.kv_heads}"
    if (s.state != 128l) return "deltanet states {s.state} wide: 128 is served"
    if (s.taps < 2l || s.taps > 8l || s.value_heads % s.key_heads != 0l) return "deltanets of {s.taps} taps and {s.value_heads} heads over {s.key_heads}"
    if (f.layers[s.layers - 1l].deltanet) return "a last layer that is a deltanet"
    for (y in f.layers) {
        if (y.deltanet && any(f32_values(f.weights, y.decay)) $(a) => a > 0.0) return "a deltanet whose state grows: it is kept in half floats"
        if (y.later_scale != 1.0) return "a deltanet's gate has a scale of its own beside it, which this home's planes have no place for"
        if (!y.deltanet && f.weights.planes[y.q_norm].shard != f.weights.planes[y.k_norm].shard) return "a layer's two head norms in two files"
    }
    return refuse_planes(f.weights)
}

//! what keeps this driver from serving a file on this box
def private refuse_file(f : Qwen35File) : string {
    if (!empty(f.why)) return f.why
    apply_box_profile_runtime()
    return box_has_matrix_unit() ? refuse_qwen35_metal(f) : "this GPU has no matrix unit"
}

def private lay_weights(var m : Qwen35Metal) : string {
    let why = map_weights(m.weights, m.k.dev, m.file.weights)
    return why if (!empty(why))
    m.table_in = plane_at(m.weights, m.file.embed)
    m.table_out = plane_at(m.weights, m.file.head)
    m.out_norm = norm_at(m.weights, m.file.out_norm)
    m.layers |> reserve(length(m.file.layers))
    let write_half = uint64(m.shape.value_heads) * 4ul
    for (l in m.file.layers) {
        var y = LayerSpans(deltanet = l.deltanet, nth = l.nth, attn_norm = norm_at(m.weights, l.attn_norm), ffn_norm = norm_at(m.weights, l.ffn_norm), q = plane_at(m.weights, l.q),
            k = plane_at(m.weights, l.k), v = plane_at(m.weights, l.v), o = plane_at(m.weights, l.o), gate = plane_at(m.weights, l.gate), up = plane_at(m.weights, l.up), down = plane_at(m.weights, l.down))
        if (l.deltanet) {
            y.conv = norm_at(m.weights, l.conv)
            y.out_norm = norm_at(m.weights, l.out_norm)
            y.decay = norm_at(m.weights, l.decay)
            y.decay_bias = norm_at(m.weights, l.decay_bias)
            y.decay_at = l.decay_first ? 0ul : write_half
            y.write_at = l.decay_first ? write_half : 0ul
        } else {
            let q = m.file.weights.planes[l.q_norm].off
            let k = m.file.weights.planes[l.k_norm].off
            y.head_norms = norm_at(m.weights, q < k ? l.q_norm : l.k_norm)
            y.q_norm = uint((q - min(q, k)) / 4ul)
            y.k_norm = uint((k - min(q, k)) / 4ul)
        }
        y.kind = kind_of(m, y, m.file.weights.planes[l.v].norm)
        m.layers |> push(y)
    }
    let formats <- formats_of(m.file.weights)
    m.halves = any(formats) $(f) => mul_has(f).two_half
    m.fused = all(formats) $(f) => metal_fuses(f)
    m.fused &&= all(m.kinds) $(y) => y.gate == y.up
    m.fused &&= widest(m.shape) <= KQ_FAT_MAX_N
    return ""
}

def private kind_of(var m : Qwen35Metal; y : LayerSpans; f32_gates : bool) : int {
    for (f, i in m.kinds, count()) {
        return i if (f.deltanet == y.deltanet && f.f32_gates == f32_gates && f.q == y.q.fmt && f.k == y.k.fmt && f.v == y.v.fmt && f.o == y.o.fmt && f.gate == y.gate.fmt && f.up == y.up.fmt && f.down == y.down.fmt)
    }
    m.kinds |> push(LayerFormats(deltanet = y.deltanet, f32_gates = f32_gates, q = y.q.fmt, k = y.k.fmt, v = y.v.fmt, o = y.o.fmt, gate = y.gate.fmt, up = y.up.fmt, down = y.down.fmt))
    return length(m.kinds) - 1
}

//! the scratch's bytes, or the spans themselves once `b` has a buffer
def private lay_scratch(var m : Qwen35Metal; var b : MetalBump; ctx : int64; muls : uint64) {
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
    var count = MetalBump()
    lay_scratch(m, count, m.shape.max_ctx, muls)
    let room = metal_device_recommended_max_working_set_size(m.k.dev)
    let one = slot_sizes(m.file, 1l, 0l)
    let fixed = file_bytes(m.file.weights) + count.top
    m.plan = plan_memory(
        MemCosts(max_ctx = m.shape.max_ctx, token = 2ul * one.plane, stream = 2ul * one.state, checkpoint = one.state, gpu_fixed = fixed,
            host_fixed = uint64(m.shape.max_ctx * m.shape.rope) * 4ul),
        MemAsk(ctx = how.ctx > 0l ? how.ctx : AUTO, streams = how.streams > 0l ? how.streams : AUTO, checkpoints = how.checkpoints,
            extra_tokens = how.extra_tokens, extra_checkpoints = how.extra_checkpoints),
        MemBox(gpu = min(room, metal_max_buffer_length(m.k.dev) + fixed), host = room, one_memory = true))
    if (!empty(m.plan.why)) return m.plan.why
    m.sizes = slot_sizes(m.file, m.plan.ctx, m.plan.checkpoints)
    m.arena = metal_new_buffer(m.k.dev, m.plan.streams_bytes + m.plan.extra_bytes)
    m.scratch = metal_new_buffer(m.k.dev, count.top)
    if (m.arena == null || m.scratch == null) return "the GPU refused {m.plan.streams_bytes + m.plan.extra_bytes + count.top} bytes for the streams and the extra cache"
    var b = MetalBump(buf = m.scratch)
    lay_scratch(m, b, m.plan.ctx, muls)
    return ""
}

//! what this model goes the slow way for, a line each: a kernel its weights' format has none of
def private slow_paths(m : Qwen35Metal) : array<string> {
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
    var out <- missing_lines(formats_of(m.file.weights), gaps)
    if (any(m.kinds) $(y) => y.gate != y.up) {
        out |> push("a layer's gate and up weights are of two formats: one stream's step runs the separate kernels")
    }
    if (widest(m.shape) > KQ_FAT_MAX_N) {
        out |> push("rows of {widest(m.shape)} values, past the fused kernels' {KQ_FAT_MAX_N}: one stream's step runs the separate kernels")
    }
    return <- out
}

//! the file at `path` served from this box's GPU; null = `why` says what keeps it from it
def load_qwen35_metal(path : string; how : LlmSettings; var why : string&) : Qwen35Metal? {
    var file <- open_qwen35(path)
    why = refuse_file(file)
    var m = new Qwen35Metal(shape = file.shape, box = box_picks())
    m.file <- file
    if (empty(why) && needs_image(m.file.weights)) {
        why = serve_image(m.file.weights, path, IMAGE)
    }
    if (empty(why)) {
        m.k <- make_kit()
        add_kernels(m.k, m.file)
        why = m.k.err
    }
    if (empty(why)) {
        why = lay_weights(*m)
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
    m.gpu.wired = wire_buffers(m.k.dev, m.weights, m.arena, m.scratch)
    rope_rows(m.file, m.plan.ctx, m.cosines, m.sines)
    m.said = new Qwen35Text()
    m.said.said = unsafe(addr(m.file.words))
    m.book <- make_slots(m.plan, m.shape.vocab, false, OPENER)
    m.live |> resize(m.plan.streams)
    return m
}

def refuses_qwen35_metal(path : string) : string {
    var inscope file <- open_qwen35(path, false)
    return refuse_file(file)
}

//! "" for a file of Q8_0 alone, which is read where it is mapped
def qwen35_metal_image(path : string) : string {
    var inscope file <- open_qwen35(path, false)
    return empty(file.why) && needs_image(file.weights) ? image_path(path, IMAGE) : ""
}

def qwen35_metal_image_ready(path : string) : bool {
    var inscope file <- open_qwen35(path, false)
    return empty(file.why) && (!needs_image(file.weights) || image_stands(file.weights, path, IMAGE))
}

def bake_qwen35_metal(path : string) : string {
    var inscope file <- open_qwen35(path, false)
    let why = refuse_file(file)
    return why if (!empty(why))
    return needs_image(file.weights) ? bake_image(file.weights, path, IMAGE) : ""
}
