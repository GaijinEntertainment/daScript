options gen2
options _dasllama_internal = true
options _metal_manual_dispatch = true   // its own pipelines and buffers: it holds none of the engine's `g_pso_*` slots

module llama_metal shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_chat_template
require dasllama/dasllama_box_runtime   // nolint:STYLE030,LINT019 - [init]-only: the box's file of raced tensor kernels, which the profile reads
require dasllama/dasllama_common   // the box profile
require dasllama/dasllama_gpu_kernels_common   // GkClsSelArgs
require dasllama/dasllama_gpu_knee   // refuse_draft_rows
require dasllama/dasllama_gpu_tier   // the layout of a landing
require dasllama/dasllama_kqformat
require dasllama/dasllama_kv_dtype
require dasllama/dasllama_metal_common   // the route rows
require dasllama/dasllama_metal_memory
require dasllama/dasllama_metal_mul
require dasllama/dasllama_metal_weight_image
require dasllama/dasllama_sampler
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require dasllama_llm/dasllama_slots
require llama/llama_file
require daslib/linq
require math

//! Llama on a Metal box with a matrix unit. The weights are the mapped pages of the file, or of the image baked from it; the streams' K/V rows and every
//! scratch byte are allocated at load. A prompt goes in windows, several streams side by side; a decode call steps up to
//! `METAL_STEP_ROWS` streams through the layers together.

let private IMAGE = ImageKind(family = "llama", home = "metal", version = 1ul)     //!< the version goes up with the order the file's planes are taken in
let private WINDOW = 4096l              //! the rows of one prefill pass
let private SEGMENTS = METAL_STEP_ROWS  //! the streams of one
let private SURE_TO_FIT = 8l            //! ... whose partial sums the scratch has room for at once, however many keys they have
let private LAYERS_A_COMMIT = 4l        //! the GPU starts on a pass's first layers while the rest is encoded
let private OPENER = 8l                //! the last tokens of a prompt its next turn may write otherwise: the reply's opener

//! one stream's rows in a prefill pass
struct private Segment {
    slot : int64
    row0 : int64
    rows : int64
    start : int64                       //! the position of its first row
    route : int64                       //! its first row's route, where its keys are under `tile_keys`
    ends : bool                         //! its last row ends the prompt: that row's logits are the answer
}

struct private LayerSpans {
    attn_norm : MetalSpan
    ffn_norm : MetalSpan
    q : MetalPlane
    k : MetalPlane
    v : MetalPlane
    o : MetalPlane
    gate : MetalPlane
    up : MetalPlane
    down : MetalPlane
    kind : int                          //! its place in `LlamaMetal.kinds`
}

//! the formats a layer's weights are stored in; a file has a few such sets, and a pass one plan for each
struct private LayerFormats {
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
    x : MetalSpan
    normed : MulX
    q : MetalSpan
    q_half : MetalSpan
    k : MetalSpan
    v : MetalSpan
    parts : MetalSpan                   //! the partial sums of segments whose attention goes at once, one behind the other
    part_bytes : uint64                 //! ... and their room: any one segment's fit
    att : MulX
    gate : MulX
    up : MetalSpan
    out : MetalSpan
}

//! a decode step's scratch, `step_rows` rows each
struct private StepSpans {
    x : MetalSpan
    normed : MulX
    qkv : MetalSpan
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
    qkv : array<MulPlan>
    out : array<MulPlan>
    gate_up : array<MulPlan>
    down : array<MulPlan>
}

//! the widest row the fused kernels read
def private widest(s : LlamaShape) : int64 => max(s.dim, q_dim(s))

def private layer_plans(s : LlamaShape; f : LayerFormats; rows : int64; decode, att_free : bool; box : BoxPicks) : LayerPlans {
    let pick = @capture(= rows, = decode, = box)(fmt : KqFmt; d, n : int64; free : bool) : MulPlan {
        return <- pick_mul(mul_ask(fmt, d, n, rows, decode, free), box)
    }
    // a step's attention writes f32 rows and the eight-row table, no halves
    let free = att_free && !(decode && invoke(pick, f.o, s.dim, q_dim(s), true).x == XForm.half)
    return <- LayerPlans(
        qkv <- [invoke(pick, f.q, q_dim(s), s.dim, true), invoke(pick, f.k, kv_dim(s), s.dim, true), invoke(pick, f.v, kv_dim(s), s.dim, true)],
        out <- [invoke(pick, f.o, s.dim, q_dim(s), free)],
        gate_up <- [invoke(pick, f.gate, s.ffn, s.dim, true), invoke(pick, f.up, s.ffn, s.dim, true)],
        down <- [invoke(pick, f.down, s.dim, s.ffn, true)])
}

//! the most scratch any pass's multiplies take, and whether every pass has a kernel for each
def private mul_scratch_most(s : LlamaShape; kinds : array<LayerFormats>; head : KqFmt; step_rows : int64; box : BoxPicks; var why : string&) : uint64 {
    var most = 0ul
    for (f in kinds) {
        for (decode in [false, true]) {
            for (rows in range64(1l, (decode ? step_rows : WINDOW) + 1l)) {
                var inscope p <- layer_plans(s, f, rows, decode, decode, box)
                if (!muls_served(p.qkv) || !muls_served(p.out) || !muls_served(p.gate_up) || !muls_served(p.down)) {
                    why = "no kernel multiplies this model's widths: {s.dim}, {s.ffn}, {q_dim(s)}, {kv_dim(s)}"
                    return 0ul
                }
                most = max(most, max(max(muls_scratch(p.qkv), muls_scratch(p.out)), max(muls_scratch(p.gate_up), muls_scratch(p.down))))
            }
        }
    }
    for (rows in range64(1l, step_rows + 1l)) {
        let last <- pick_mul(mul_ask(head, s.vocab, s.dim, rows, true), box)
        if (empty(last.parts)) {
            why = "no kernel multiplies a vocabulary of {s.vocab}"
        }
        most = max(most, mul_scratch(last))
    }
    return most
}

def private lay_window(var b : MetalBump; s : LlamaShape; ctx : int64; back : AttnSplitBackEnd) : WindowSpans {
    let tile_keys = attn_flash_step(back)
    var w : WindowSpans   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
    w.tok = take(b, uint64(WINDOW) * 4ul)
    w.cosines = take_floats(b, WINDOW, s.head / 2l)
    w.sines = take_floats(b, WINDOW, s.head / 2l)
    w.route = take(b, uint64(SEGMENTS * tile_keys) * ROUTE_ROW_BYTES)
    w.x = take_floats(b, WINDOW, s.dim)
    w.normed = take_rows(b, WINDOW, s.dim, false)
    w.out = take_floats(b, WINDOW, s.dim)
    // the attention's planes and the feed-forward's never stand together
    let fork = b.at
    w.q = take_floats(b, WINDOW, q_dim(s))
    w.q_half = take(b, uint64(WINDOW * q_dim(s)) * 2ul)
    w.k = take_floats(b, WINDOW, kv_dim(s))
    w.v = take_floats(b, WINDOW, kv_dim(s))
    w.part_bytes = max(attn_flash_split_bytes_all(back, KVDtype.f16, s.head, s.heads, WINDOW, ctx, SURE_TO_FIT),
        uint64(SURE_TO_FIT * attn_d_part_floats(tile_keys, s.heads, s.head, 1l)) * 4ul) + uint64(SURE_TO_FIT) * 256ul
    w.parts = take(b, w.part_bytes)
    w.att = take_rows(b, WINDOW, q_dim(s), false)
    b.at = fork
    w.gate = take_rows(b, WINDOW, s.ffn, false)
    w.up = take_floats(b, WINDOW, s.ffn)
    b.at = b.top
    return w
}

def private lay_step(var b : MetalBump; s : LlamaShape; n : int64) : StepSpans {
    var w : StepSpans   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
    w.x = take_floats(b, n, s.dim)
    w.normed = take_rows(b, n, s.dim, true)
    w.qkv = take_floats(b, n, q_dim(s) + 2l * kv_dim(s))
    let tiled = attn_tile_layer_ok(s.head, s.heads / s.kv_heads, 0u, 0u) ? attn_tile_pieces(1l << 30l) : 0l
    w.parts = take_floats(b, 1l, attn_d_part_floats(n, s.heads, s.head, max(attn_d_groups(1l << 40l), tiled)))
    w.att = take_rows(b, n, q_dim(s), true)
    w.gate = take_rows(b, n, s.ffn, true)
    w.up = take_floats(b, n, s.ffn)
    w.out = take_floats(b, n, s.dim)
    w.slice_max = take_floats(b, n, ARGMAX_SLICES)
    w.slice_id = take_floats(b, n, ARGMAX_SLICES)
    return w
}

def private lay_desk(var b : MetalBump; s : LlamaShape; n : int64) : Desk {
    var w : Desk   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
    w.tok = take(b, uint64(n) * 4ul)
    w.cosines = take_floats(b, n, s.head / 2l)
    w.sines = take_floats(b, n, s.head / 2l)
    w.route = take(b, uint64(n) * ROUTE_ROW_BYTES)
    w.top_asks = take_floats(b, n, SEL_WORDS)
    w.rng = take_floats(b, n, 4l)
    w.logits = take_floats(b, n, s.vocab)
    w.top = take(b, uint64(cls_sel_plane_off(SEL_PLANES, n)))
    w.pick = take_floats(b, n, 1l)
    return w
}

let private ARGMAX_SLICES = 64l

class LlamaText : LlmText {
    @do_not_delete said : ModelText const?      //! the file's
    def override const words : ModelText const? => said
}

class LlamaMetal : LlmModel {
    file : LlamaFile = LlamaFile()
    shape : LlamaShape
    k : MetalKit = MetalKit()
    plan : MemPlan
    said : LlamaText?
    book : SlotBook = SlotBook()
    weights : MetalWeights
    @do_not_delete arena : MetalBuffer?         //! a stream's K plane, then its V plane, stream after stream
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
    step_rows : int64 = ROWS_A_PASS             //! the rows a step has room for (`step_room`)
    box : BoxPicks = BoxPicks()
    back : AttnSplitBackEnd                 //! whose kernel a window's attention runs, by the box's race of the two
    cosines : array<float>                      //! the rope's rows, a position each
    sines : array<float>
    segs : array<Segment>
    gpu : MetalPass
    @do_not_delete enc : MetalComputeEncoder?   //! the open pass's

    def override const info : LlmInfo =>
        LlmInfo(family = "llama", home = "metal", ctx = plan.ctx, max_streams = plan.streams, prefill_cap = WINDOW, prefill_joint = true, picks_top = true, keeps_unclosed = true,
            dim = shape.dim, chunk = WINDOW, chunk_idle = WINDOW)
    def override const text : LlmText const? => said
    def override const stats : LlmStats => LlmStats(kv_bytes = int64(plan.streams_bytes + plan.extra_bytes), cache_pages = held_pages(book.extra), on_card = true, steps_ahead = steps_ahead,
        kept = "f16 rows, every stream's context and {plan.extra_tokens} tokens of extra cache set aside")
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

    //! what the slot had goes to the extra cache, then the opening into the slot. Sent, not waited for: what reads the rows is
    //! sent behind it
    def take_opening(s : Start) {
        let copied = s.from.slot >= 0l && s.from.slot != s.slot
        return if (empty(s.away.rows) && empty(s.back) && !copied)
        enc = open_pass(gpu, k)
        for (r in s.away.rows) {
            copy_rows(s.slot, r.slot_row, -1l, r.cache_row, r.rows)
        }
        fence(enc)
        for (r in s.back) {
            copy_rows(-1l, r.cache_row, s.slot, r.slot_row, r.rows)
        }
        if (copied) {
            copy_rows(s.from.slot, 0l, s.slot, 0l, s.from.rows)
        }
        send_pass(gpu)
    }

    //! `rows` rows of every layer from one slot to another; slot -1 is the extra cache, laid out as a slot of its own context
    def copy_rows(from, from_row, to, to_row, rows : int64) {
        let whole = MetalSpan(buf = arena)
        for (nth in range64(2l * shape.layers)) {
            copy_row(enc, k, whole + row_at(from, nth, from_row), whole + row_at(to, nth, to_row), rows * kv_dim(shape) / 2l)
        }
    }

    //! row `row` of a slot's plane `nth`: the layers' keys, then their values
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

    //! the step sent ahead is over and nobody takes its answer: what it wrote lies past every slot's rows
    def drop_ahead {
        land(ahead.cbs)
    }

    //! stream `slot`'s K plane of layer `l`; its V plane is `plane_bytes` past it
    def const k_at(slot, l : int64) : uint64 => uint64(slot) * 2ul * plane_bytes() + uint64(l) * uint64(plan.ctx) * uint64(kv_dim(shape)) * 2ul

    def const plane_bytes : uint64 => uint64(shape.layers) * uint64(plan.ctx) * uint64(kv_dim(shape)) * 2ul

    //! row `row` of the routes at `to` reads the first `keys` rows of stream `slot`
    def route_into(to : MetalSpan; row, slot, keys : int64) {
        route_row_put(unsafe(reinterpret<uint64?>(host_at(to))), row, k_at(slot, 0l), k_at(slot, 0l) + plane_bytes(), plan.ctx, keys)
    }

    def rope_into(cos_to, sin_to : MetalSpan; row, pos, rows : int64) {
        let half = shape.head / 2l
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
                feed_prompt(st, n, a.keep_at)
                segs |> push(Segment(slot = slot, row0 = used, rows = n, start = start, route = long_length(segs) * tile_keys(), ends = start + n == long_length(st.ask.prompt)))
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
        for (g in segs) {
            let prompt & = unsafe(book.slots[g.slot].ask.prompt)
            for (i in range64(g.rows)) {
                unsafe(toks[g.row0 + i]) = uint(prompt[g.start + i])
            }
            rope_into(w.cosines, w.sines, g.row0, g.start, g.rows)
            if (g.start + g.rows < tile_keys()) {
                for (i in range64(g.rows)) {
                    route_into(w.route, g.route + i, g.slot, g.start + i + 1l)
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
            window_qkv(l, mp, rows, plans[layers[l].kind])
            window_attend(l, segs)
            window_rest(l, mp, plans[layers[l].kind])
            if (l % LAYERS_A_COMMIT == LAYERS_A_COMMIT - 1l) {
                send_pass(gpu)
                enc = open_pass(gpu, k)
            }
        }
        window_qkv(shape.layers - 1l, mp, rows, plans[layers[shape.layers - 1l].kind])
        window_last()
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

    //! layer `l`'s Q, K and V rows, Q roped into halves, K roped into its streams' planes beside V
    def window_qkv(l, mp, rows : int64; plans : LayerPlans) {
        let y & = unsafe(layers[l])
        let qd = q_dim(shape)
        let kvd = kv_dim(shape)
        let hs = shape.head
        var inscope sites <- [mul_site(y.q, qd, w.q, qd), mul_site(y.k, kvd, w.k, kvd),
            mul_site(y.v, kvd, w.v, kvd)]
        multiply(plans.qkv, sites, shape.dim, w.normed)
        use_kernel(enc, k, "metal_pf_qkn_rope_hx")
        for (i in range(4)) {
            bind(enc, i, w.q)
        }
        bind(enc, 4, (w.cosines, w.cosines, w.sines, w.cosines))
        bind(enc, 9, (w.q_half, w.q,
            GkQknRopeArgs(hs = uint(hs), half = uint(hs / 2l), nh = uint(shape.heads), eps = shape.eps, win = 1u, qrow = uint(qd),
            cosrow = uint(hs / 2l), nreal = uint(rows), skipnorm = 1u, hscale = 1.0 / sqrt(float(hs)))))
        go(enc, hs / 2l, shape.heads, 1l, mp)
        for (g in segs) {
            let at = MetalSpan(buf = arena, off = k_at(g.slot, l))
            use_kernel(enc, k, "MetalPfKvStoreF16_metal_pf_kv_store")
            bind(enc, 0, (w.k, w.v, w.cosines, w.sines, w.cosines,
                PfKvStoreArgs(hs = uint(hs), kvd = uint(kvd), half = uint(hs / 2l), row0 = uint(g.row0), pos0 = uint(g.start)), at,
                at + plane_bytes()))
            go(enc, hs, 2l * shape.kv_heads, 1l, g.rows)
        }
        fence(enc)
    }

    //! each segment's rows over the keys their stream has, into `w.att`
    def window_attend(l : int64; at : array<Segment>) {
        var first = 0l
        while (first < long_length(at)) {
            first = attend_together(l, at, first)
        }
    }

    //! the bytes a segment's partial sums take of the scratch: none where one piece takes its keys
    def partial_bytes(g : Segment) : uint64 {
        let bytes = (g.start + g.rows < tile_keys() ? uint64(attn_d_part_floats(g.rows, shape.heads, shape.head, 1l)) * 4ul
            : split_of(g).nsplit > 1l ? split_of(g).part_bytes : 0ul)
        return scratch_aligned(bytes)
    }

    //! ... of the segments from `first` on, as many as the partial sums' room takes at once; the first one left
    def attend_together(l : int64; at : array<Segment>; first : int64) : int64 {
        var past = first
        var used = 0ul
        while (past < long_length(at) && used + partial_bytes(at[past]) <= w.part_bytes) {
            let g & = unsafe(at[past])
            let part = w.parts + used
            if (g.start + g.rows < tile_keys()) {
                routed_attention(l, w.q + uint64(g.row0 * q_dim(shape)) * 4ul, q_dim(shape), part, w.route + uint64(g.route) * ROUTE_ROW_BYTES, g.rows, 1l)
            } else {
                tiled_attention(l, g, part)
            }
            used += partial_bytes(g)
            past++
        }
        verify(past > first, "a stream's partial sums outgrow their room")
        fence(enc)
        used = 0ul
        for (i in range64(first, past)) {
            let g & = unsafe(at[i])
            let part = w.parts + used
            used += partial_bytes(g)
            let rows_at = w.att.f32 + uint64(g.row0 * q_dim(shape)) * 4ul
            if (g.start + g.rows < tile_keys()) {
                use_kernel(enc, k, "metal_sq_attn_comb_d")
                bind_merge(part, rows_at, w.route + uint64(g.route) * ROUTE_ROW_BYTES, 1l)
                go(enc, 128l, shape.heads, 1l, g.rows)
            } else {
                let sp = split_of(g)
                if (sp.nsplit > 1l) {
                    use_kernel(enc, k, "metal_attn_flash_comb")
                    bind_merge(part, rows_at, w.route, sp.nsplit)
                    go(enc, 128l, shape.heads, 1l, g.rows)
                }
            }
        }
        fence(enc)
        return past
    }

    def bind_merge(part, out, route : MetalSpan; pieces : int64) {
        bind(enc, 0, (part, out, route,
            SqAttnCombDArgs(nchmax = uint(pieces), nheads = uint(shape.heads), hs = uint(shape.head), hdiv = 1u)))
        bind(enc, 20, w.cosines)
    }

    //! `rows` roped Q rows, each over the keys its route names, into partial sums of `slices` a head
    def routed_attention(l : int64; q : MetalSpan; stride : int64; part, route : MetalSpan; rows, slices : int64) {
        let whole = MetalSpan(buf = arena)
        let kvd = uint(kv_dim(shape))
        use_kernel(enc, k, "MetalSqAttnDF16_metal_sq_attn_d")
        bind(enc, 0, (whole, whole, q, part, route,
            SqAttnDArgs(lay = uint(l) * kvd, kstride = kvd, nheads = uint(shape.heads), kv_mul = uint(shape.heads / shape.kv_heads),
            hs = uint(shape.head), scale = 1.0 / sqrt(float(shape.head)), qstride = uint(stride), nsgs = uint(slices))))
        go(enc, 128l, shape.heads, 1l, (slices + 3l) / 4l, rows)
    }

    //! the fewest keys the tiled attention walks: a shorter stream's rows go one by one, as a decode step's do
    def const tile_keys : int64 => attn_flash_step(back)

    def split_of(g : Segment) : AttnFlashSplitPlan =>
        attn_flash_split_plan(back, KVDtype.f16, shape.head, shape.heads, g.rows, g.start + g.rows, 0l)

    //! ... in tiles of rows by keys: into the rows where one piece takes the keys, else into partial sums
    def tiled_attention(l : int64; g : Segment; part : MetalSpan) {
        let qd = q_dim(shape)
        let sp = split_of(g)
        let nk = uint(g.start + g.rows)
        let ka = AttnArgs(qd = uint(qd), kv_dim = uint(kv_dim(shape)), head_size = uint(shape.head), kv_mul = uint(shape.heads / shape.kv_heads),
            npos = nk, np32 = (nk + 31u) / 32u * 32u, scale = 1.0 / sqrt(float(shape.head)), qoff = uint(g.start), qrows = uint(g.rows))
        let at = MetalSpan(buf = arena, off = k_at(g.slot, l))
        let unit = back == AttnSplitBackEnd.matrix_unit
        use_kernel(enc, k, "metal_attn_flash_{unit ? "split" : "sg"}{shape.head}")
        bind(enc, 0, (w.q_half + uint64(g.row0 * qd) * 2ul, at, at + plane_bytes(),
            sp.nsplit == 1l ? w.att.f32 + uint64(g.row0 * qd) * 4ul : part,
            attn_flash_split_args(ka, uint(sp.split_keys), uint(sp.nsplit))))
        metal_dispatch_threadgroups(enc, uint3(uint(sp.tiles), uint(shape.heads), uint(sp.nsplit)), uint3(unit ? 64u : 128u, 1u, 1u))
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
            encode_convert(enc, k, plans.out[0], mp, q_dim(shape), w.att)
            fence(enc)
        }
        var inscope out_site <- [mul_site(y.o, shape.dim, w.out, shape.dim)]
        multiply(plans.out, out_site, q_dim(shape), w.att)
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

    //! the last layer, on the rows that end a prompt alone: they finish as a decode step's rows do
    def window_last {
        var inscope lasts <- [for (g in segs); Segment(slot = g.slot, row0 = g.row0 + g.rows - 1l, rows = 1l, start = g.start + g.rows - 1l, route = g.route + g.rows - 1l); where g.ends]
        return if (empty(lasts))
        let l = shape.layers - 1l
        window_attend(l, lasts)
        for (g, i in lasts, count()) {
            copy_row(enc, k, w.att.f32 + uint64(g.row0 * q_dim(shape)) * 4ul, d.att.f32 + uint64(int64(i) * q_dim(shape)) * 4ul, q_dim(shape))
            copy_row(enc, k, w.x + uint64(g.row0 * shape.dim) * 4ul, d.x + uint64(int64(i) * shape.dim) * 4ul, shape.dim)
        }
        fence(enc)
        let rows = long_length(lasts)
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
                if (long_length(fed) == step_rows) {
                    step(asks, fed, long_length(asks) <= step_rows, out)
                    fed |> clear()
                }
            }
        }
        if (!empty(fed)) {
            step(asks, fed, long_length(asks) <= step_rows, out)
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
        land_step(now.cbs)
        let picks = unsafe(reinterpret<uint?>(host_at(desks[now.desk].pick)))
        let top = sel_landing_at(host_at(desks[now.desk].top), step_rows, long_length(fed))
        for (i, slot, r in fed, slots, count()) {
            var st & = unsafe(book.slots[slot])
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
                step_attention_one(l, keys)
                step_rest_one(l)
                step_cut(l)
            }
        } else {
            var inscope plans <- pass_plans(rows, true, true)
            step_first_norm(rows)
            for (l in range64(shape.layers)) {
                step_attention(l, rows, keys, plans[layers[l].kind])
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
        if (rows <= 2l) {
            use_kernel(enc, k, halves ? "MetalRmsNormHX_metal_rmsnorm" : "MetalRmsNorm_metal_rmsnorm")
            bind_norm(d.x, layers[0].attn_norm, d.normed.f32)
            if (halves) {
                bind(enc, 5, d.normed.half)
            }
        } else {
            use_kernel(enc, k, "MetalRmsNormHXT_metal_rmsnorm")
            bind_norm(d.x, layers[0].attn_norm, d.normed.f32)
            bind(enc, 5, (d.normed.half, d.normed.grouped, d.normed.sums))
        }
        go(enc, norm_threads(shape.dim), rows, 1l)
        fence(enc)
    }

    def qkv_sites(l : int64) : array<MulSite> {
        let y & = unsafe(layers[l])
        let qd = q_dim(shape)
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

    //! the step's rows over many keys, eight of a K/V head's queries a tile, into partial sums of `pieces` a head
    def far_attention(l, stride, rows, keys, pieces : int64) {
        let whole = MetalSpan(buf = arena)
        let kvd = uint(kv_dim(shape))
        use_kernel(enc, k, "metal_sq_attn_tile")
        bind(enc, 0, (whole, whole, d.qkv, d.parts, seat.route,
            SqAttnTileArgs(lay = uint(l) * kvd, kstride = kvd, nheads = uint(shape.heads), kv_mul = uint(shape.heads / shape.kv_heads), hs = uint(shape.head),
            scale = 1.0 / sqrt(float(shape.head)), qstride = uint(stride), keys = uint(keys), rows = uint(rows), np = uint(pieces))))
        go(enc, 128l, pieces, 1l, shape.heads / 8l, rows)
    }

    //! the step's Q, K and V rows roped, the K and V rows into their streams' planes, and Q's attention over all of them
    def step_attend(l, rows, keys : int64) {
        let qd = q_dim(shape)
        let kvd = kv_dim(shape)
        let hs = shape.head
        let row = qd + 2l * kvd
        let whole = MetalSpan(buf = arena)
        use_kernel(enc, k, "MetalRopeStoreBF16_metal_rope_store_b")
        for (i in range(3)) {
            bind(enc, i, d.qkv)
        }
        bind(enc, 3, (whole, whole, seat.cosines, seat.cosines, seat.sines, seat.route,
            gk_rope_kv_args(qd, kvd, hs, qd / 2l, (qd + kvd) / 2l, false, false, hs, 0l, 0l, rows, row, row, hs / 2l, l * kvd, 0l, 0ul)))
        go(enc, 64l, (qd + kvd) / 2l, 64l, rows)
        fence(enc)
        let tiled = attn_tile_far_pieces(rows, rows, shape.heads, shape.kv_heads, hs, keys)
        let pieces = tiled > 0l ? tiled : attn_d_groups(keys)
        if (tiled > 0l) {
            far_attention(l, row, rows, keys, pieces)
        } else {
            routed_attention(l, d.qkv, row, d.parts, seat.route, rows, pieces)
        }
        fence(enc)
        let grouped = rows > 2l
        use_kernel(enc, k, grouped ? "metal_sq_attn_comb_d_xt" : "metal_sq_attn_comb_d")
        bind_merge(d.parts, d.att.f32, seat.route, pieces)
        if (grouped) {
            bind(enc, 14, (d.att.grouped, d.att.sums))
        }
        go(enc, 128l, shape.heads, 1l, rows)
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
        let qd = q_dim(shape)
        fused_add(enc, k, d.att.f32, d.x, qd, mul_site(y.o, shape.dim, d.x, shape.dim))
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
            encode_convert(enc, k, plans.out[0], rows, q_dim(shape), d.att)
            fence(enc)
        }
        var inscope out_site <- [mul_site(y.o, shape.dim, d.out, shape.dim)]
        multiply(plans.out, out_site, q_dim(shape), d.att)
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
    def const top_plane(k : int64) : MetalSpan => seat.top + uint64(cls_sel_plane_off(k, step_rows))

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

def private add_kernels(var k : MetalKit; f : LlamaFile; back : AttnSplitBackEnd) {
    for (x in formats_of(f.weights)) {
        kit_add_format(k, x)
    }
    race_stems(kit_add, k, MetalRmsNormHX_metal_rmsnorm_msl)
    race_stems(kit_add, k, MetalRmsNormHXT_metal_rmsnorm_msl)
    race_stems(kit_add, k, MetalRmsNorm_metal_rmsnorm_msl)
    race_stems(kit_add, k, metal_pf_qkn_rope_hx_msl)
    race_stems(kit_add, k, MetalPfKvStoreF16_metal_pf_kv_store_msl)
    if (back == AttnSplitBackEnd.matrix_unit) {
        race_stems(kit_add, k, metal_attn_flash_split64_msl)
        race_stems(kit_add, k, metal_attn_flash_split128_msl)
    } else {
        race_stems(kit_add, k, metal_attn_flash_sg64_msl)
        race_stems(kit_add, k, metal_attn_flash_sg128_msl)
    }
    race_stems(kit_add, k, metal_attn_flash_comb_msl)
    race_stems(kit_add, k, metal_add_rms_msl)
    race_stems(kit_add, k, metal_add_rms_hx_msl)
    race_stems(kit_add, k, metal_add_rms_hxt_msl)
    race_stems(kit_add, k, MetalAdd_metal_ew2_msl)
    race_stems(kit_add, k, MetalSwiglu_metal_ew2_msl)
    race_stems(kit_add, k, MetalSwigluHX_metal_ew2_msl)
    race_stems(kit_add, k, MetalSwigluHXT_metal_ew2_msl)
    race_stems(kit_add, k, MetalRopeStoreBF16_metal_rope_store_b_msl)
    race_stems(kit_add, k, MetalSqAttnDF16_metal_sq_attn_d_msl)
    race_stems(kit_add, k, metal_sq_attn_tile_msl)
    race_stems(kit_add, k, metal_sq_attn_comb_d_msl)
    race_stems(kit_add, k, metal_sq_attn_comb_d_xt_msl)
    race_stems(kit_add, k, metal_argmax_slices_msl)
    race_stems(kit_add, k, metal_argmax_merge_msl)
    race_stems(kit_add, k, metal_cls_select_msl)
    race_stems(kit_add, k, metal_sel_draw_msl)
}

//! what this driver's kernels lack for a file it can read, whatever the GPU
def refuse_llama_metal(f : LlamaFile) : string {
    let s & = unsafe(f.shape)
    if (s.head != 64l && s.head != 128l) return "a head of {s.head} values: 64 and 128 are served"
    if (s.heads % s.kv_heads != 0l) return "{s.heads} heads over {s.kv_heads}"
    return refuse_planes(f.weights)
}

//! what keeps this driver from serving a file on this box
def private refuse_file(f : LlamaFile) : string {
    if (!empty(f.why)) return f.why
    apply_box_profile_runtime()
    return box_has_matrix_unit() ? refuse_llama_metal(f) : "this GPU has no matrix unit"
}

def private lay_weights(var m : LlamaMetal) : string {
    let why = map_weights(m.weights, m.k.dev, m.file.weights)
    return why if (!empty(why))
    m.table_in = plane_at(m.weights, m.file.embed)
    m.table_out = plane_at(m.weights, m.file.head)
    m.out_norm = norm_at(m.weights, m.file.out_norm)
    m.layers |> reserve(length(m.file.layers))
    for (l in m.file.layers) {
        var y = LayerSpans(attn_norm = norm_at(m.weights, l.attn_norm), ffn_norm = norm_at(m.weights, l.ffn_norm), q = plane_at(m.weights, l.q), k = plane_at(m.weights, l.k),
            v = plane_at(m.weights, l.v), o = plane_at(m.weights, l.o), gate = plane_at(m.weights, l.gate), up = plane_at(m.weights, l.up), down = plane_at(m.weights, l.down))
        y.kind = kind_of(m, y)
        m.layers |> push(y)
    }
    let formats <- formats_of(m.file.weights)
    m.halves = any(formats) $(f) => reads_halves(f, mul_has(f), m.box)
    m.fused = all(formats) $(f) => metal_fuses(f)
    m.fused &&= all(m.kinds) $(y) => y.gate == y.up
    m.fused &&= widest(m.shape) <= KQ_FAT_MAX_N
    return ""
}

def private kind_of(var m : LlamaMetal; y : LayerSpans) : int {
    for (f, i in m.kinds, count()) {
        return i if (f.q == y.q.fmt && f.k == y.k.fmt && f.v == y.v.fmt && f.o == y.o.fmt && f.gate == y.gate.fmt && f.up == y.up.fmt && f.down == y.down.fmt)
    }
    m.kinds |> push(LayerFormats(q = y.q.fmt, k = y.k.fmt, v = y.v.fmt, o = y.o.fmt, gate = y.gate.fmt, up = y.up.fmt, down = y.down.fmt))
    return length(m.kinds) - 1
}

//! the scratch's bytes, or the spans themselves once `b` has a buffer
def private lay_scratch(var m : LlamaMetal; var b : MetalBump; ctx : int64; muls : uint64) {
    m.w = lay_window(b, m.shape, ctx, m.back)
    m.d = lay_step(b, m.shape, m.step_rows)
    for (desk in m.desks) {
        desk = lay_desk(b, m.shape, m.step_rows)
    }
    m.muls = take(b, muls)
}

def private settle(var m : LlamaMetal; how : LlmSettings) : string {
    var why = ""
    m.step_rows = step_room(streams_of(mem_ask(how)), m.box)
    let muls = mul_scratch_most(m.shape, m.kinds, m.table_out.fmt, m.step_rows, m.box, why)
    if (!empty(why)) return why
    var count = MetalBump()
    lay_scratch(m, count, m.shape.max_ctx, muls)
    let room = metal_device_recommended_max_working_set_size(m.k.dev)
    let row = uint64(m.shape.layers) * uint64(kv_dim(m.shape)) * 4ul
    let fixed = file_bytes(m.file.weights) + count.top
    m.plan = plan_memory(
        MemCosts(max_ctx = m.shape.max_ctx, token = row, gpu_fixed = fixed, host_token = uint64(m.shape.head) * 4ul),
        mem_ask(how),
        MemBox(gpu = min(room, metal_max_buffer_length(m.k.dev) + fixed), host = room, one_memory = true))
    if (!empty(m.plan.why)) return m.plan.why
    m.arena = metal_new_buffer(m.k.dev, m.plan.streams_bytes + m.plan.extra_bytes)
    m.scratch = metal_new_buffer(m.k.dev, count.top)
    if (m.arena == null || m.scratch == null) return "the GPU refused {m.plan.streams_bytes + m.plan.extra_bytes + count.top} bytes for the streams and the extra cache"
    var b = MetalBump(buf = m.scratch)
    lay_scratch(m, b, m.plan.ctx, muls)
    return ""
}

//! what this model goes the slow way for, a line each: a kernel its weights' format has none of
def private slow_paths(m : LlamaMetal) : array<string> {
    var inscope gaps : table<KqFmt; MulHas>
    for (f in m.kinds) {
        for (decode in [false, true]) {
            for (rows in range64(1l, (decode ? min(m.plan.streams, m.step_rows) : WINDOW) + 1l)) {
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
def load_llama_metal(path : string; how : LlmSettings; var why : string&) : LlamaMetal? {
    var file <- open_llama(path)
    why = refuse_file(file)
    var m = new LlamaMetal(shape = file.shape)
    m.file <- file
    if (empty(why) && needs_image(m.file.weights)) {
        why = serve_image(m.file.weights, path, IMAGE)
    }
    if (empty(why)) {
        m.k <- make_kit()
        m.box = box_picks(m.k)
        settle_step_tiles(m.box, formats_of(m.file.weights))
        m.back = attn_back_end(m.k, KVDtype.f16, m.shape.head)
        add_kernels(m.k, m.file, m.back)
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
        log_slow_path("llama on metal", what)
    }
    m.gpu.wired = wire_buffers(m.k.dev, m.weights, m.arena, m.scratch)
    rope_rows(m.file, m.plan.ctx, m.cosines, m.sines)
    m.said = new LlamaText()
    m.said.said = unsafe(addr(m.file.words))
    m.book <- make_slots(m.plan, m.shape.vocab, true, OPENER)
    return m
}

class LlamaFamily : LlmFamily {
    def override name : string => "llama"
    def override takes_by_default(path : string) : bool => false

    def override refuses(path : string; how : LlmSettings) : string {
        let why = refuse_settings(how)
        return why if (!empty(why))
        var inscope file <- open_llama(path, false)
        return refuse_file(file)
    }

    //! "" for a file of Q8_0 alone, which is read where it is mapped
    def override image_name(path : string; how : LlmSettings) : string {
        var inscope file <- open_llama(path, false)
        return empty(file.why) && needs_image(file.weights) ? image_path(path, IMAGE) : ""
    }

    def override image_ready(path : string; how : LlmSettings) : bool {
        var inscope file <- open_llama(path, false)
        return empty(file.why) && image_ready(file.weights, path, IMAGE)
    }

    def override bake(path : string; how : LlmSettings) : string {
        var inscope file <- open_llama(path, false)
        let why = refuse_file(file)
        return why if (!empty(why))
        return needs_image(file.weights) ? bake_image(file.weights, path, IMAGE) : ""
    }

    def override load(path : string; how : LlmSettings; var why : string&) : LlmModel? {
        why = refuse_settings(how)
        return null if (!empty(why))
        return load_llama_metal(path, how, why)
    }
}

def private refuse_settings(how : LlmSettings) : string {
    let unread = refuse_draft_rows()
    return unread if (!empty(unread))
    return "the llama family is served on metal, not on {how.home}" if (how.home != "metal")
    return "the llama family has no mode '{how.mode}'" if (!empty(how.mode))
    return "the llama family takes no pictures" if (!empty(how.tower))
    return "the llama family keeps its cache as f16, not as {how.kv}" if (how.kv != KVDtype.automatic && how.kv != KVDtype.f16)
    return empty(how.drafter) && !how.must_draft ? "" : "the llama family drafts nothing"
}

[init]
def private register_llama {
    register_llm_family(new LlamaFamily())
}
