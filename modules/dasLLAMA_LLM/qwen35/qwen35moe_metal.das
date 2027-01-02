options gen2
options _dasllama_internal = true
options _metal_manual_dispatch = true   // its own pipelines and buffers: it holds none of the engine's `g_pso_*` slots

module qwen35moe_metal shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_chat_template
require dasllama/dasllama_box_runtime   // nolint:STYLE030,LINT019 - [init]-only: the box's file of raced tensor kernels, which the profile reads
require dasllama/dasllama_common   // the box profile
require dasllama/dasllama_env   // g_env_metal
require dasllama/dasllama_gpu_kernels_common   // GkClsSelArgs
require dasllama/dasllama_gpu_tier   // the layout of a landing
require dasllama/dasllama_kqformat
require dasllama/dasllama_kv_codec   // tq4_fill_signs
require dasllama/dasllama_kv_dtype
require dasllama/dasllama_metal_common   // the route rows
require dasllama/dasllama_metal_kernels   // the deltanet groups
require dasllama/dasllama_metal_memory
require dasllama/dasllama_metal_mul
require dasllama/dasllama_metal_routed
require dasllama/dasllama_metal_weight_image
require dasllama/dasllama_prefix   // ContextFile
require dasllama/dasllama_sampler
require dasllama_llm/dasllama_context_file
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require dasllama_llm/dasllama_slots
require qwen35/qwen35_dflash_metal
require qwen35/qwen35_file
require qwen35/qwen35_tower_metal
require daslib/cmp
require daslib/fio
require daslib/linq
require daslib/math_boost   // round_up
require daslib/strings_boost
require math

//! Qwen3.5 with routed experts on a Metal box, with a matrix unit or without: the dense model's driver but for the feed-forward, where each
//! row goes through the few experts its router picks and through a shared one (`dasllama_metal_routed`). The weights are the mapped pages of the
//! image baked from the file; every stream's K/V rows, deltanet states and checkpoints, and every scratch byte, are allocated at load. A prompt goes in windows,
//! several streams side by side; a decode call steps up to `METAL_STEP_ROWS` streams through the layers together. A stream's state
//! stands after its last row alone, so a prompt takes up another's rows only where a state was left: there, or at a checkpoint.

let private IMAGE = ImageKind(family = "qwen35moe", home = "metal", version = 1ul)     //!< the version goes up with the order the file's planes are taken in
let private WINDOW = 4096l              //! the rows of one prefill pass
let private SEGMENTS = METAL_STEP_ROWS  //! the streams of one
let private SURE_TO_FIT = 8l            //! ... whose partial sums the scratch has room for at once, however many keys they have
let private LAYERS_A_COMMIT = 4l        //! the GPU starts on a pass's first layers while the rest is encoded
let private HEAD = 256l                 //! the one width of an attention head this family has
let private HALVES = HEAD / 128l        //! the attention's partial sums are kept in heads of 128
let private DRAFTS = 3l                 //! the tokens a round drafts for a stream off the file's head, where the settings do not say
let private LONE_DRAFTS = 3l            //! ... and at most, for one stream alone, where each row of a round costs near a step
let private WORTH = 0.15                //! a draft that stands less often than this costs a round more than it gives
let private BLOCK_WORTH = 0.02          //! ... where a block of them costs the same however many are asked for
let private ROUND_ROWS = 2l * ROWS_A_PASS //! the rows of a round of three streams or four that a block drafter drafts for: the head's drafts come one pass each, and more of them give nothing
let private OPENER = 16l               //! the last tokens of a prompt its next turn may write otherwise: the reply's opener
let private RACED_KEYS = 256l           //! the keys a raced step's rows read

//! one stream's rows in a prefill pass
struct private Segment {
    slot : int64
    row0 : int64
    rows : int64
    start : int64                       //! the position of its first row
    route : int64                       //! its first row's route, where its keys are under `tile_keys`
    ends : bool                         //! its last row ends the prompt: that row's logits are the answer
    save : int64 = -1l                  //! the checkpoint to leave after its last row
    marks : range                       //! the checkpoints to leave between its rows: these of the driver's `marks`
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
    experts : MetalExperts
    head_norms : MetalSpan              //! the queries' and the keys' in one binding, each `q_norm` and `k_norm` values in
    q_norm : uint
    k_norm : uint
    conv : MetalSpan
    out_norm : MetalSpan
    decay : MetalSpan
    decay_bias : MetalSpan
    decay_at : uint64                   //! bytes to the decay gates in a row of the two, and to the write gates
    write_at : uint64
    kind : int                          //! its place in `Qwen35MoeMetal.kinds`
}

//! the formats a layer's weights are stored in; a file has a few such sets, and a pass one plan for each
struct private LayerFormats {
    deltanet : bool
    f32_gates : bool                    //! `v` is not quantized
    q : KqFmt
    k : KqFmt
    v : KqFmt
    o : KqFmt
    experts : RoutedFormats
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
    parts : MetalSpan                   //! the partial sums of segments whose attention goes at once, one behind the other
    part_bytes : uint64                 //! ... and their room: any one segment's fit
    qkv : MetalSpan                     //! a deltanet's rows, then the same past their convolution
    conv : MulX
    z : MetalSpan
    gates : MetalSpan
    att : MulX                          //! what the output weights read
    routed : RoutedRoom
    out : MetalSpan
    // the drafting head's, where it is run
    head_cosines : MetalSpan            //! of the position before each row's
    head_sines : MetalSpan
    tokens : MetalSpan                  //! `HeadSpans`'
    befores : MetalSpan
    pairs : MulX
}

//! the scratch of a decode step or a round, `step_rows` rows each
struct private StepSpans {
    x : MetalSpan
    normed : MulX
    qkv : MetalSpan
    z : MetalSpan
    gates : MetalSpan
    parts : MetalSpan
    queries : MetalSpan         //! a round's queries as the all-queries attention reads them
    att : MulX
    routed : RoutedRoom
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
    head_cosines : MetalSpan            //! the position before each row's: the drafting head's rows
    head_sines : MetalSpan
    head_route : MetalSpan
}

//! a decode step the GPU has
struct private Flight {
    desk : int64
    slots : array<int64>                        //! a row each
    at : array<int64>                           //! the position each row is fed at
    @do_not_delete cbs : array<MetalCommandBuffer?>
}

//! One stream of a round: the token it feeds and the drafts behind it are the pass's rows from `row0` on
struct private Drafting {
    ask : int64                         //! its place in the call
    slot : int64
    at : int64                          //! the position its token is fed at
    n : int64                           //! the tokens drafted
    row0 : int64
    from : Draws
}

//! A round's scratch, room for `step_rows` rows (a tape's for `round_rows`): each stream's next token and the ones drafted behind it. The head drafts a token
//! for every stream at a time: its ids and its rows of the tables lie draft by draft, a stream's rows one behind the trunk's
struct private HeadSpans {
    tok : MetalSpan                     //! each stream's token fed, then its drafts as the GPU finds them; behind all the rows, how sure a block drafter is of each
    kept : MetalSpan                    //! a count for each stream: its token fed and the drafts that are worth their experts
    line : MetalSpan                    //! the same ids draft by draft: every stream's token, then every one's first draft
    cosines : MetalSpan
    sines : MetalSpan
    route : MetalSpan
    owes : MetalSpan                    //! what of the round before it is still to be folded into each stream's states
    fold_groups : MetalSpan             //! ... where that is done with no round behind it
    fold_owes : MetalSpan
    tokens : MetalSpan                  //! the rows of the tokens, normed
    befores : MetalSpan                 //! the trunk's rows one before them, normed
    pairs : MulX                        //! the two side by side
    x : MetalSpan
    normed : MulX
    logits : MetalSpan                  //! a draft's
    tapes : MetalSpan[2]                //! what each row of a round did to every deltanet's state: a round reads one and writes the other
}

//! A stream's rows of the last round that were kept: every deltanet's state stands ahead of them until they are folded into it
struct private Owed {
    slot : int64 = -1l
    rows : int64
    row0 : int64                        //! where its rows of the round begin on the tape
    laid : int64                        //! ... and how many they are
    carry : MetalSpan                   //! the trunk's row of the last one kept, normed
}

//! the plans of the multiplies the drafting head has beside its layer's
struct private HeadPlans {
    join : array<MulPlan>
    kv : array<MulPlan>
}

//! the plans of one layer's multiplies over a pass's rows
struct private LayerPlans {
    qkv : array<MulPlan>                //! an attention layer's q, k and v; a deltanet's, its gate, and its two small gates unless they are F32
    out : array<MulPlan>
    routed : RoutedPlans
}

//! the widest row the fused kernels read
def private widest(s : Qwen35Shape) : int64 => max(s.dim, max(q_dim(s), value_dim(s)))

//! the width of a layer's output weights' rows
def private out_width(s : Qwen35Shape; deltanet : bool) : int64 => deltanet ? value_dim(s) : q_dim(s)

def private routed_shape(s : Qwen35Shape) : RoutedShape =>
    RoutedShape(experts = s.experts, picked = s.picked, dim = s.dim, hidden = s.expert_ffn, shared_hidden = s.ffn)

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
        routed <- routed_plans(routed_shape(s), f.experts, rows, decode, box))
    if (!f.f32_gates) {
        p.qkv |> emplace(invoke(pick, f.v, f.deltanet ? gate_rows(s) : kv_dim(s), s.dim, true))
    }
    return <- p
}

def private head_plans(s : Qwen35Shape; join : KqFmt; f : LayerFormats; rows : int64; decode : bool; box : BoxPicks) : HeadPlans {
    return <- HeadPlans(join <- [pick_mul(mul_ask(join, s.dim, 2l * s.dim, rows, decode, false), box)],
        kv <- [pick_mul(mul_ask(f.k, kv_dim(s), s.dim, rows, decode), box), pick_mul(mul_ask(f.v, kv_dim(s), s.dim, rows, decode), box)])
}

let private KEEP_INSIDE = 4l            //! the checkpoints a call leaves on the way through a stream's rows
let private GROUPS = SEGMENTS * (2l + 2l * KEEP_INSIDE)     //! a window's: its segments, the rows ahead of each checkpoint, and the pieces those cut the segments in
let private GROUP_BYTES = 48ul          //! a group's words as the deltanet kernels read them
let private OWES_BYTES = 16ul           //! ... and those of what it is still owed

def private lay_window(var b : MetalBump; s : Qwen35Shape; ctx : int64; headed : bool; var tower : Qwen35TowerMetal?; kv : KVDtype; back : AttnSplitBackEnd; plain_downs : bool) : WindowSpans {
    let tile_keys = attn_flash_step(back)
    var w : WindowSpans   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
    w.tok = take(b, uint64(WINDOW) * 4ul)
    w.cosines = take_floats(b, WINDOW, s.rope / 2l)
    w.sines = take_floats(b, WINDOW, s.rope / 2l)
    w.route = take(b, uint64(SEGMENTS * tile_keys) * ROUTE_ROW_BYTES)
    w.groups = take(b, uint64(GROUPS) * GROUP_BYTES)
    w.x = take_floats(b, WINDOW, s.dim)
    if (headed && tower != null) {      // a picture's rows are the head's to read past the layers
        w.tokens = take_floats(b, WINDOW, s.dim)
    }
    if (tower != null) {                // a picture is made into rows before anything of a window's stands but these
        let own = b.at
        tower.lay_scratch(b)
        b.at = own
    }
    w.normed = take_rows(b, WINDOW, s.dim, false)
    w.out = take_floats(b, WINDOW, s.dim)
    if (headed) {
        w.head_cosines = take_floats(b, WINDOW, s.rope / 2l)
        w.head_sines = take_floats(b, WINDOW, s.rope / 2l)
    }
    // the feed-forward's planes, and past the output weights' own rows an attention's and a deltanet's, never stand together
    let fork = b.at
    w.routed = lay_routed(b, routed_shape(s), WINDOW, true, plain_downs)
    b.at = fork
    w.att = take_rows(b, WINDOW, max(q_dim(s), value_dim(s)), false)
    let sorts = b.at
    w.packed = take_floats(b, WINDOW, 2l * q_dim(s))
    w.q = take_floats(b, WINDOW, q_dim(s))
    w.q_half = take(b, uint64(WINDOW * q_dim(s)) * 2ul)
    w.q_gate = take_floats(b, WINDOW, q_dim(s))
    w.k = take_floats(b, WINDOW, kv_dim(s))
    w.v = take_floats(b, WINDOW, kv_dim(s))
    w.part_bytes = max(attn_flash_split_bytes_all(back, kv, s.head, s.heads, WINDOW, ctx, SURE_TO_FIT),
        uint64(SURE_TO_FIT * attn_d_part_floats(tile_keys, s.heads, s.head, 1l)) * 4ul) + uint64(SURE_TO_FIT) * 256ul
    w.parts = take(b, w.part_bytes)
    b.at = sorts
    w.qkv = take_floats(b, WINDOW, conv_dim(s))
    w.conv = take_rows(b, WINDOW, conv_dim(s), false)
    w.z = take_floats(b, WINDOW, value_dim(s))
    w.gates = take_floats(b, WINDOW, gate_rows(s))
    if (headed) {       // the head's rows are the window's last, and none of the layers' planes stands any more
        b.at = fork
        if (tower == null) {
            w.tokens = take_floats(b, WINDOW, s.dim)
        }
        w.befores = take_floats(b, WINDOW + 1l, s.dim)
        w.pairs = take_rows(b, WINDOW, 2l * s.dim, false)
    }
    b.at = b.top
    return w
}

//! the values a deltanet's tape has of a row: its projected row, its keys, what it changed the state by, its decays
def private tape_floats(s : Qwen35Shape) : int64 => conv_dim(s) + s.key_heads * s.state + value_dim(s) + s.value_heads

//! room for `n` rows, the drafts' logits for `team`, a tape's for `round_rows`
def private lay_head(var b : MetalBump; s : Qwen35Shape; n, team, round_rows, deltanets : int64; headed : bool) : HeadSpans {
    var w : HeadSpans   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
    w.tok = take(b, uint64(2l * n) * 4ul)
    w.kept = take(b, uint64(TEAM) * 4ul)
    w.line = take(b, uint64(n + TEAM) * 4ul)
    w.cosines = take_floats(b, n + TEAM, s.rope / 2l)
    w.sines = take_floats(b, n + TEAM, s.rope / 2l)
    w.route = take(b, uint64(n + TEAM) * ROUTE_ROW_BYTES)
    w.owes = take(b, uint64(n) * OWES_BYTES)
    w.fold_groups = take(b, uint64(n) * GROUP_BYTES)
    w.fold_owes = take(b, uint64(n) * OWES_BYTES)
    if (headed) {
        w.tokens = take_floats(b, n, s.dim)
        w.befores = take_floats(b, n, s.dim)
        w.pairs = take_rows(b, n, 2l * s.dim, true)
        w.x = take_floats(b, n, s.dim)
        w.normed = take_rows(b, n, s.dim, true)
        w.logits = take_floats(b, team, s.vocab)
    }
    for (tape in w.tapes) {
        tape = take_floats(b, deltanets * round_rows, tape_floats(s))
    }
    return w
}

//! the key pieces the all-queries attention cuts `keys` keys into for `rows` rows of one stream
def private all_queries_pieces(s : Qwen35Shape; rows, keys : int64) : int64 =>
    attn_step_pieces(keys, metal_attn_all_tgs(), s.kv_heads * attn_all_rgroups(rows, s.heads / s.kv_heads))

//! the most values the partial sums take: a step's of `n` streams, a row each, or one stream's drafts, a round of up to `round_rows`
def private step_parts(s : Qwen35Shape; n, round_rows : int64) : int64 {
    var most = max(attn_d_part_floats(n, s.heads, s.head, attn_d_groups(1l << 40l)), attn_d_part_floats(1l, s.heads, s.head, attn_tile_pieces(1l << 30l)))
    for (rows in range64(2l, max(round_rows + 1l, 2l))) {
        most = max(most, attn_d_part_floats(rows, s.heads, s.head, attn_tile_far_pieces(rows, 1l, s.heads, s.kv_heads, HEAD, 1l << 30l, true)))
        most = max(most, attn_d_part_floats(rows, s.heads, s.head, all_queries_pieces(s, rows, 1l << 30l)))
    }
    return most
}

//! `n` rows of a step, and what a round of up to `round_rows` of them takes beside; 0 = no rounds
def private lay_step(var b : MetalBump; s : Qwen35Shape; n, round_rows : int64) : StepSpans {
    let wide = max(q_dim(s), value_dim(s))
    var w : StepSpans   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
    w.x = take_floats(b, n, s.dim)
    w.normed = take_rows(b, n, s.dim, true)
    w.qkv = take_floats(b, n, max(2l * (q_dim(s) + kv_dim(s)), conv_dim(s)))
    w.z = take_floats(b, n, wide)
    w.gates = take_floats(b, n, gate_rows(s))
    w.parts = take_floats(b, 1l, step_parts(s, n, round_rows))
    if (round_rows > 0l) {
        w.queries = take(b, uint64(attn_all_q_halves(round_rows, s.kv_heads, s.heads / s.kv_heads)) * 2ul)
    }
    w.att = take_rows(b, n, wide, true)
    w.routed = lay_routed(b, routed_shape(s), n, false)
    w.out = take_floats(b, n, s.dim)
    w.slice_max = take_floats(b, n, ARGMAX_SLICES)
    w.slice_id = take_floats(b, n, ARGMAX_SLICES)
    return w
}

def private lay_desk(var b : MetalBump; s : Qwen35Shape; n : int64; headed : bool) : Desk {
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
    if (headed) {
        w.head_cosines = take_floats(b, n, s.rope / 2l)
        w.head_sines = take_floats(b, n, s.rope / 2l)
        w.head_route = take(b, uint64(n) * ROUTE_ROW_BYTES)
    }
    return w
}

//! What a stream costs, in bytes: a slot is its K plane, its V plane, its two states and its checkpoints, in that order. A state
//! is every deltanet's matrices as halves, then the last rows their convolutions reach back to as floats, then, for a drafting
//! head, the trunk's last row, normed. A block drafter's rows lie last
struct private SlotSizes {
    layers : int64                      //! the layers of a K plane: the attentions, then the drafting head's
    row : uint64                        //! one row of K, or of V, of one layer
    plane : uint64
    matrices : uint64
    carry : uint64                      //! bytes to a state's last row
    state : uint64
    ring : uint64
    slot : uint64
}

def private slot_sizes(f : Qwen35File; kv : KVDtype; ctx, checkpoints : int64; headed : bool; ring : uint64) : SlotSizes {
    let s = f.shape
    let deltanets = uint64(layers_of(f, true))
    let layers = layers_of(f, false) + (headed ? 1l : 0l)
    let row = row_bytes(s, kv)
    let plane = uint64(layers) * uint64(ctx) * row
    let matrices = (deltanets * uint64(state_floats(s)) * 2ul + 255ul) & ~255ul
    let carry = (matrices + deltanets * uint64(history_floats(s)) * 4ul + 255ul) & ~255ul
    let state = carry + (headed ? uint64(s.dim) * 4ul + 255ul & ~255ul : 0ul)
    return SlotSizes(layers = layers, row = row, plane = plane, matrices = matrices, carry = carry, state = state, ring = ring, slot = 2ul * plane + uint64(2l + checkpoints) * state + ring)
}

let private ARGMAX_SLICES = 64l

class Qwen35MoeMetal : LlmModel {
    file : Qwen35File = Qwen35File()
    shape : Qwen35Shape
    k : MetalKit = MetalKit()
    plan : MemPlan
    sizes : SlotSizes
    kept_as : KVDtype = KVDtype.f16             //! what the K/V rows are, the extra cache's too
    turned : bool                               //! they are tq4's, turned by its rotation: Q is turned with them, and an attention's rows back
    signs : MetalSpan                           //! ... whose signs these are
    kernels : RowKernels
    tiles : TileKernel                          //! the attention of a prefill window's rows over many keys
    said : Qwen35Text?
    book : SlotBook = SlotBook()
    live : array<int64>                         //! which of a slot's two states stands after its last row: a step reads one and writes the other
    weights : MetalWeights
    @do_not_delete arena : MetalBuffer?         //! the slots, `sizes.slot` bytes each
    @do_not_delete scratch : MetalBuffer?
    layers : array<LayerSpans>
    kinds : array<LayerFormats>
    moe : RoutedShape
    halves : bool                               //! two rows are multiplied as halves, where their format has the kernel
    fused : uint                                //! the counts of rows at which a pass of the trunk runs on the fused kernels, a bit each (`settle_fused`)
    head_fused : uint                           //! ... and a draft
    table_in : MetalPlane                       //! the token table, and the head: one plane where the file ties them
    table_out : MetalPlane
    out_norm : MetalSpan
    drafts : int64                              //! the most tokens a round drafts for a stream, whoever drafts them; 0 = no rounds
    depths : array<DraftDepth>                  //! ... in each slot's next round
    worth : float                               //! `DraftDepth`'s
    team_most : int64 = TEAM                    //! the most streams that draft together
    likely : int64                              //! the lowest token ids a draft is picked from
    block_drafter : Qwen35DflashMetal?          //! the DFlash file's; null = none, and the file's drafting head drafts where there is one
    tower : Qwen35TowerMetal?                   //! what makes a picture into rows; null = the model takes none
    shown : int64                               //! the first prompt entry of the picture whose rows `tower.rows` has; 0 = none
    head : int64 = -1l                          //! the drafting head's layer in `layers`, past the trunk's; -1 = it is not run
    join : MetalPlane                           //! ... and its own weights: `Qwen35Head`'s
    token_norm : MetalSpan
    row_norm : MetalSpan
    head_norm : MetalSpan
    owed : array<Owed>                          //! a stream of the last round each
    tape : int64                                //! the tape that round wrote
    w : WindowSpans
    d : StepSpans
    h : HeadSpans
    desks : Desk[2]
    seat : Desk                                 //! the desk of the step being encoded
    ahead : Flight                              //! the step sent before anyone asked for it; no buffers = none
    steps_ahead : int64                         //! the steps sent ahead that were then asked for
    muls : MetalSpan                            //! the multiplies' own scratch
    box : BoxPicks = BoxPicks()
    cosines : array<float>                      //! the rope's rows, a position each
    sines : array<float>
    segs : array<Segment>
    marks : array<Mark>                 //! the checkpoints left on the way through their rows
    turns : array<int64>                //! a scan's launches over a window: the pieces of each, one a segment
    all_queries : bool                          //! this GPU runs the attention that reads a round's keys once for all its queries
    all_queries_floor : int64                   //! ... and the fewest rows of a round that go through it (`attn_all_floor`)
    step_rows : int64 = ROWS_A_PASS             //! the most rows of a step, and the room of a round's (`step_room`)
    round_rows : int64 = ROWS_A_PASS            //! the most rows of a round
    round_streams : int64                            //! the rows being encoded are a round's of so many streams, a stream's one behind another; 0 = a step's
    unsure : float                              //! a stream that drafts alone leaves its drafts out once the product of their confidences is under this; 0 = it reads them all
    rows_kept : MetalSpan                       //! how many of the rows being encoded go through their experts, a count the GPU reads; no buffer = all
    gpu : MetalPass
    @do_not_delete enc : MetalComputeEncoder?   //! the open pass's

    def override const info : LlmInfo =>
        LlmInfo(family = "qwen35", home = "metal", ctx = plan.ctx, max_streams = plan.streams, prefill_cap = WINDOW, prefill_joint = true, cuts_media = true, picks_top = true, keeps_unclosed = true, shares_filed = true,
            speculates = drafts > 0l, dim = shape.dim, chunk = WINDOW, chunk_idle = WINDOW, keep_inside = KEEP_INSIDE)
    def override const text : LlmText const? => said
    def override const stats : LlmStats => LlmStats(kv_bytes = int64(plan.streams_bytes + plan.extra_bytes), cache_pages = held_pages(book.extra), on_card = true, steps_ahead = steps_ahead,
        kept = "{kept_as} rows and f16 states, every stream's context and {plan.checkpoints} checkpoints, and {plan.extra_tokens} tokens and {plan.extra_checkpoints} states of extra cache set aside")
    def override const cached_len(prompt : array<int64>) : int64 => best_opening(book, prompt).rows
    def override const cache_list : array<CachedPrompt> => <- kept_prompts(book)
    def override cache_clear : CacheDropped => drop_kept(book)
    def const picture_most : int64 => tower == null ? 0l : min(tower.cap, plan.ctx / 2l)
    def override const picture_grid(width, height : int64) : int2 => qwen35_tower::picture_grid(width, height, picture_most())
    def override const encode_us(id : int64) : int64 => book.slots[held(book, id)].encode_us

    // ===== streams =====

    def override begin(var ask : StreamAsk) : BeginAnswer {
        let had = empty(ask.spans) || ask.no_cache ? 0l : best_opening(book, ask.prompt).rows
        let taken = admit_pictures(ask.spans, picture_most(), had)
        return taken if (taken.state != BeginState.ok)
        var inscope s <- begin_stream(book, ask)
        if (s.answer.state == BeginState.ok) {
            drop_cached_pixels(book.slots[s.slot].ask.spans, s.from.rows)
            take_opening(s)
        }
        return s.answer
    }

    //! What the slot had goes to the extra cache, then the opening's rows and the state after them into the slot; an empty opening
    //! starts from nothing. The copies are sent, not waited for: what reads them is sent behind them
    def take_opening(s : Start) {
        settle_owed()
        if (!empty(s.away.rows) || !empty(s.away.states)) {
            put_away_slot(s)
        }
        if (s.from.rows == 0l) {
            land(gpu.sent)
            unsafe {
                memset8(reinterpret<void?>(host_at(MetalSpan(buf = arena, off = state_at(s.slot, live[s.slot])))), 0u8, int(sizes.state))
            }
            if (block_drafter != null) {
                block_drafter.seen[s.slot] = DflashSeen()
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
        if (block_drafter != null) {
            copy_ring(ring_place(plan, s.from.slot, s.from.save), s.slot, s.from.rows)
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
            if (block_drafter != null) {
                copy_ring(s.slot, ring_place(plan, -1l, m.place), m.at)
            }
        }
        send_pass(gpu)
    }

    //! the block drafter's rows for whoever goes on from row `at`; `from` and `to` are places (`ring_place`)
    def copy_ring(from, to, at : int64) {
        let has = seen_from(block_drafter.seen[from], at, block_drafter.shape.window)
        block_drafter.seen[to] = has
        if (from != to && has.lo < has.to) {
            copy_row(enc, k, ring_of(from), ring_of(to), int64(sizes.ring / 4ul))
        }
    }

    //! `rows` rows of every attention layer from one slot to another; slot -1 is the extra cache, laid out as a slot of its own context
    def copy_rows(from, from_row, to, to_row, rows : int64) {
        let whole = MetalSpan(buf = arena)
        for (nth in range64(2l * sizes.layers)) {
            copy_row(enc, k, whole + row_at(from, nth, from_row), whole + row_at(to, nth, to_row), rows * int64(sizes.row / 4ul))
        }
    }

    //! row `row` of a slot's plane `nth`: the layers' keys, then their values
    def const row_at(slot, nth, row : int64) : uint64 =>
        (slot < 0l ? plan.streams_bytes : k_at(slot, 0l)) + uint64(nth * (slot < 0l ? plan.extra_tokens : plan.ctx) + row) * sizes.row

    def override end(id : int64; how : StreamEnd) : void {
        end_stream(book, id, how)
    }

    def override drop_all : void {
        drop_ahead()
        end_all(book)
    }

    // ===== a finished conversation in a file =====

    def context_cut : ContextCut => ContextCut(mark = context_weights_mark(host_at(out_norm), shape.dim) ^ int64(hash("qwen35 metal")),
        drafter = block_drafter != null ? context_weights_mark(host_at(block_drafter.join_norm), shape.dim) : head >= 0l ? context_weights_mark(host_at(row_norm), shape.dim) : 0l,
        kept_as = kept_as, planes = 2l * sizes.layers, row_bytes = int64(sizes.row), state_bytes = int64(sizes.state),
        ring_row_bytes = block_drafter == null ? 0l : block_drafter->ring_row_bytes(), ring_rows = block_drafter == null ? 0l : block_drafter.shape.window)

    //! where a conversation of slot `slot` lies, in the order a file has it; the GPU is done with it
    def each_part(slot : int64; kept : KeptContext; blk : block<(at : MetalSpan; bytes : int64) : void>) {
        let whole = MetalSpan(buf = arena)
        for (nth in range64(2l * sizes.layers)) {
            invoke(blk, whole + row_at(slot, nth, 0l), long_length(kept.rows) * int64(sizes.row))
        }
        if (kept.ring_lo < kept.ring_to) {
            block_drafter->each_kept(ring_of(slot), kept.ring_lo, kept.ring_to, blk)
        }
        for (s in kept.states) {
            invoke(blk, whole + state_of(slot, s.save), int64(sizes.state))
        }
    }

    //! The drafting head's rows of a conversation's last token are none of its own, for want of the token after it: an earlier conversation's
    //! may lie there, or what a round made of a neighbour's token. No file is to have them, and the next turn writes them
    def clear_last_head_rows(slot, rows : int64) {
        return if (head < 0l)
        for (nth in [sizes.layers - 1l, 2l * sizes.layers - 1l]) {
            unsafe(memset8(host_at(MetalSpan(buf = arena) + row_at(slot, nth, rows - 1l)), 0u8, int(sizes.row)))
        }
    }

    def override context_save(path : string) : ContextFile {
        drop_ahead()
        settle_owed()
        land(gpu.sent)
        let slot = kept_last(book)
        if (slot < 0l) return <- ContextFile(why = "no finished conversation is kept")
        var inscope kept <- kept_context(book, slot)
        if (block_drafter != null) {
            let has = seen_from(block_drafter.seen[slot], long_length(kept.rows), block_drafter.shape.window)      // the last round left the rows of refused drafts too
            kept.ring_lo = has.lo
            kept.ring_to = has.to
        }
        clear_last_head_rows(slot, long_length(kept.rows))
        let cut = context_cut()
        var out = ContextFile(tokens = long_length(kept.rows))
        fopen(path, "wb") $(f) {
            if (f == null) {
                out.why = "'{path}' does not open for writing"
                return
            }
            out.bytes = write_context_header(f, cut, kept)
            each_part(slot, kept) $(at, bytes) {
                out.bytes += write_bytes(f, host_at(at), bytes)
            }
            if (out.bytes != context_bytes(cut, kept)) {
                out.why = "'{path}' took {out.bytes} of {context_bytes(cut, kept)} bytes: the disk is full, or the write failed"
            }
        }
        return <- out
    }

    def override context_restore(path : string) : ContextFile {
        drop_ahead()
        var out = ContextFile()
        fopen(path, "rb") $(f) {
            if (f == null) {
                out.why = "'{path}' does not open"
                return
            }
            var inscope kept : KeptContext
            out.why = read_context_header(f, path, context_cut(), plan.ctx, shape.vocab, kept)
            return if (!empty(out.why))
            out.tokens = long_length(kept.rows)
            out.bytes = int64(stat(path).size)
            kept.states |> resize(min(long_length(kept.states), plan.checkpoints + 1l))
            var inscope s <- make_room(book)
            out.why = s.answer.why
            return if (!empty(out.why))
            take_opening(s)
            land(gpu.sent)
            var left = 0l
            each_part(s.slot, kept) $(at, bytes) {
                left += bytes - read_bytes(f, host_at(at), bytes)
            }
            if (left != 0l) {
                out.why = "'{path}' does not read to its end"
                return
            }
            if (block_drafter != null) {
                block_drafter.seen[s.slot] = DflashSeen(lo = kept.ring_lo, to = kept.ring_to)
            }
            put_back(book, s.slot, kept)
        }
        return <- out
    }

    // ===== a pass =====

    //! the step sent ahead is over and nobody takes its answer: what it wrote lies past every slot's rows, and in the state that is not live
    def drop_ahead {
        land(ahead.cbs)
    }

    //! slot `slot`'s K plane of attention layer `nth`; its V plane is `sizes.plane` past it
    def const k_at(slot, nth : int64) : uint64 => uint64(slot) * sizes.slot + uint64(nth) * uint64(plan.ctx) * sizes.row

    //! state `i` of slot `slot`: the two a step goes between, then the checkpoints. Slot -1 is the extra cache: its places alone
    def const state_at(slot, i : int64) : uint64 =>
        (slot < 0l ? row_at(-1l, 2l * sizes.layers, 0l) : uint64(slot) * sizes.slot + 2ul * sizes.plane) + uint64(i) * sizes.state

    //! a slot's checkpoint, or the state after its last row (-1)
    def const state_of(slot, save : int64) : uint64 => state_at(slot, save < 0l ? live[slot] : 2l + save)

    //! the trunk's last row ahead of state `i` of a slot, normed: what the drafting head joins to the token after it
    def carry_at(slot, i : int64) : MetalSpan => MetalSpan(buf = arena, off = state_at(slot, i) + sizes.carry)

    //! the block drafter's rows of a slot, or, past the slots, beside a state of the extra cache
    def ring_of(slot : int64) : MetalSpan => MetalSpan(buf = arena,
        off = slot < plan.streams ? uint64(slot + 1l) * sizes.slot - sizes.ring : state_at(-1l, plan.extra_checkpoints) + uint64(slot - plan.streams) * sizes.ring)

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

    //! rows `row ..` of a pass are rows `pos ..` of slot `slot`
    def rope_into(cos_to, sin_to : MetalSpan; row, slot, pos, rows : int64) {
        let half = shape.rope / 2l
        let spans & = unsafe(book.slots[slot].ask.spans)
        var c = unsafe(host_at(cos_to) + (row - pos) * half)
        var s = unsafe(host_at(sin_to) + (row - pos) * half)
        each_run(spans, pos, rows) $(span, at, n) {
            unsafe {
                if (span < 0l) {
                    let place = text_place(spans, at)
                    memcpy(c + at * half, addr(cosines[place * half]), n * half * 4l)
                    memcpy(s + at * half, addr(sines[place * half]), n * half * 4l)
                } else {
                    let place = text_place(spans, spans[span].at)
                    for (i in range64(at, at + n)) {
                        picture_rope(c + i * half, s + i * half, addr(cosines[0]), addr(sines[0]), half, half, place, spans[span].grid, i - spans[span].at)
                    }
                }
            }
        }
    }

    //! `rows` rows normed; y may be x
    def norm_rows(x, norm, y : MetalSpan; rows : int64) {
        use_kernel(enc, k, "MetalRmsNorm_metal_rmsnorm")
        bind_norm(x, norm, y)
        go(enc, norm_threads(shape.dim), rows, 1l)
    }

    def add_norm(x, add, norm, y : MetalSpan; rows : int64) {
        use_kernel(enc, k, "metal_add_rms")
        bind(enc, 0, (x, add, norm, y, GkAddRmsArgs(dim = uint(shape.dim), add_on = 1u, eps = shape.eps, ascale = 1.0)))
        go(enc, norm_threads(shape.dim), rows, 1l)
    }

    //! a pass's plans, one set a kind of layer
    def pass_plans(rows : int64; decode, att_free : bool) : array<LayerPlans> =>
        <- [for (f in kinds); layer_plans(shape, f, rows, decode, att_free && !turned, box)]

    def multiply(plans : array<MulPlan>; sites : array<MulSite>; n : int64; x : MulX) {
        encode_muls(enc, k, plans, sites, n, x, muls)
        fence(enc)
    }

    // ===== prefill =====

    def override prefill(asks : array<PrefillAsk>) : void {
        drop_ahead()
        settle_owed()
        seat = desks[0]
        segs |> clear()
        marks |> clear()
        var used = 0l
        for (a in asks) {
            let slot = held(book, a.id)
            var st & = unsafe(book.slots[slot])
            var left = a.rows
            while (left > 0l) {
                let n = min(left, WINDOW - used)
                let start = long_length(st.rows)
                let mark0 = length(marks)
                let save = feed_prompt(st, n, a.keep_at, marks)
                segs |> push(Segment(slot = slot, row0 = used, rows = n, start = start, route = long_length(segs) * tile_keys(), ends = start + n == long_length(st.ask.prompt), save = save, marks = range(mark0, length(marks))))
                left -= n
                used += n
                if (used == WINDOW || long_length(segs) == SEGMENTS) {
                    window(used)
                    segs |> clear()
                    marks |> clear()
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
        lay_pictures()
        var inscope texts <- window_texts(rows, mp)
        var toks = unsafe(reinterpret<uint?>(host_at(w.tok)))
        lay_groups()
        for (g in segs) {
            let prompt & = unsafe(book.slots[g.slot].ask.prompt)
            for (j in range64(g.rows)) {
                unsafe(toks[g.row0 + j]) = uint(prompt[g.start + j])
            }
            rope_into(w.cosines, w.sines, g.row0, g.slot, g.start, g.rows)
            if (head >= 0l) {
                rope_into(w.head_cosines, w.head_sines, g.row0, g.slot, max(g.start - 1l, 0l), 1l)
                rope_into(w.head_cosines, w.head_sines, g.row0 + 1l, g.slot, g.start, g.rows - 1l) if (g.rows > 1l)
            }
            if (g.start + g.rows < tile_keys()) {
                for (j in range64(g.rows)) {
                    route_into(w.route, g.route + j, g.slot, g.start + j + 1l)
                }
            }
        }
        for (i in range64(rows, mp)) {
            unsafe(toks[i]) = 0u
        }
        var inscope runs <- start_runs()
        var inscope plans <- pass_plans(rows, false, false)
        enc = open_pass(gpu, k)
        embed_texts(texts, w.x)
        fence(enc)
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
            window_take(l, runs)
            if (l % LAYERS_A_COMMIT == LAYERS_A_COMMIT - 1l) {
                send_pass(gpu)
                enc = open_pass(gpu, k)
            }
        }
        let last = shape.layers - 1l
        window_qkv(last, mp, rows, plans[layers[last].kind])
        if (head < 0l && (empty(runs) || part_of(block_drafter.file, last) < 0l)) {
            window_last()
        } else {
            window_attend(last, segs)
            window_gate(mp)
            window_rest(last, mp, plans[layers[last].kind])
            window_take(last, runs)
            window_ends()
        }
        if (head >= 0l) {
            window_head(mp, rows, texts)
        }
        if (!empty(runs)) {
            block_drafter.keep_window(enc, runs)
        }
        window_saves()
        await_pass(gpu)
        var row = 0l
        for (g in segs) {
            if (g.ends) {
                keep_logits(book.slots[g.slot], seat.logits, row++)
            }
        }
    }

    //! A window's groups: its segments, the rows ahead of each checkpoint left on the way, then turn by turn the pieces those cut the segments
    //! in, each from the state the one before it left
    def lay_groups {
        var nth = 0l
        for (g in segs) {
            group_into(w.groups, nth++, g.row0, g.rows, g.slot, live[g.slot], live[g.slot])
        }
        for (g in segs) {
            for (i in g.marks) {
                group_into(w.groups, nth++, g.row0, marks[i].row, g.slot, live[g.slot], 2l + marks[i].save)
            }
        }
        turns |> clear()
        for (turn in range(int(KEEP_INSIDE) + 1)) {
            let first = nth
            for (g in segs) {
                let i = g.marks.x + turn
                continue if (i > g.marks.y)
                let from = turn == 0 ? 0l : marks[i - 1].row
                let to = i == g.marks.y ? g.rows : marks[i].row
                group_into(w.groups, nth++, g.row0 + from, to - from, g.slot, turn == 0 ? live[g.slot] : 2l + marks[i - 1].save, i == g.marks.y ? live[g.slot] : 2l + marks[i].save)
            }
            break if (nth == first)
            turns |> push(nth - first)
        }
    }

    //! the pictures of a window made into its rows, which stand in `w.x` when this returns
    def lay_pictures {
        for (g in segs) {
            each_run(book.slots[g.slot].ask.spans, g.start, g.rows) $(span, at, n) {
                if (span >= 0l) {
                    lay_picture(book.slots[g.slot], span, at, n, g.row0 + at - g.start)
                }
            }
        }
    }

    //! the rows of a window that are no picture's, the ones past its last included
    def window_texts(rows, mp : int64) : array<range64> {
        var texts : array<range64>
        for (g in segs) {
            each_run(book.slots[g.slot].ask.spans, g.start, g.rows) $(span, at, n) {
                let row = g.row0 + at - g.start
                texts |> push(range64(row, row + n)) if (span < 0l)
            }
        }
        texts |> push(range64(rows, mp)) if (mp > rows)
        return <- texts
    }

    //! rows `at .. at + n` of a prompt, a picture's, into rows `row ..` of the window
    def lay_picture(var st : Slot; span, at, n, row : int64) {
        var s & = unsafe(st.ask.spans[span])
        if (shown != st.ask.prompt[s.at]) {
            let t0 = ref_time_ticks()
            tower.encode(gpu, s.picture, s.grid)
            st.encode_us += get_time_nsec(t0) / 1000l
            shown = st.ask.prompt[s.at]
        }
        enc = open_pass(gpu, k)
        copy_row(enc, k, row_of(tower.rows, at - s.at), row_of(w.x, row), n * shape.dim)
        if (head >= 0l) {
            copy_row(enc, k, row_of(tower.rows, at - s.at), row_of(w.tokens, row), n * shape.dim)
        }
        await_pass(gpu)     // the next picture's rows take the place of these
        if (at + n == s.at + s.n) {
            delete s.picture
        }
    }

    def embed_texts(texts : array<range64>; to : MetalSpan) {
        for (t in texts) {
            encode_table_rows(enc, k, table_in, w.tok + uint64(t.x) * 4ul, row_of(to, t.x), shape.dim, t.y - t.x)
        }
    }

    //! the runs of this pass a block drafter keeps, one at the most a segment: each stream's `seen` goes on to its segment, and the runs' rope rows are written
    def start_runs : array<DflashRun> {
        var runs : array<DflashRun>
        return <- runs if (block_drafter == null)
        for (g in segs) {
            go_on(block_drafter.seen[g.slot], g.start, block_drafter.shape.window)      // with no run too: rows the slot has of another conversation are void
            let rows = rows_in_reach(block_drafter.shape, long_length(book.slots[g.slot].ask.prompt), g.start, g.rows)
            if (rows > 0l) {
                let skip = g.rows - rows
                runs |> push(DflashRun(slot = g.slot, ring = ring_of(g.slot), row0 = g.row0 + skip, rows = rows, pos = g.start + skip))
                block_drafter.rope_into(g.row0 + skip, g.start + skip, rows, false)
            }
        }
        return <- runs
    }

    //! ... past layer `l`, where the drafter reads it
    def window_take(l : int64; runs : array<DflashRun>) {
        return if (empty(runs))
        let part = part_of(block_drafter.file, l)
        return if (part < 0l)
        for (r in runs) {
            block_drafter.take_layer(enc, part, row_of(w.x, r.row0), r.row0, r.rows, true)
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
            store_window_kv(y, g.slot, g.row0, g.start, g.rows, w.cosines, w.sines)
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
        if (turned) {
            use_kernel(enc, k, "metal_fwht_sign")
            bind(enc, 0, (w.q, w.q, signs, uint(HEAD), uint(qd)))
            go(enc, HEAD, shape.heads, 1l, mp)
            fence(enc)
            encode_halves(enc, k, w.q, w.q_half, mp * qd, 1.0 / sqrt(float(HEAD)))
            fence(enc)
        }
    }

    //! `rows` attention rows at `at`, sums of turned V rows, turned back; under their gates where `gates` has them past each query, `stride` floats a row
    def turn_back(at, gates : MetalSpan; stride, rows : int64) {
        use_kernel(enc, k, "metal_fwht_unsign")
        bind(enc, 0, (at, signs, uint(HEAD), uint(q_dim(shape)), gates, uint(stride)))
        go(enc, HEAD, shape.heads, 1l, rows)
        fence(enc)
    }

    //! rows `row0 ..` of a window's K and V, K normed and roped, into slot `slot`'s planes from position `pos` on
    def store_window_kv(y : LayerSpans; slot, row0, pos, rows : int64; cos_at, sin_at : MetalSpan) {
        let at = MetalSpan(buf = arena, off = k_at(slot, y.nth))
        use_kernel(enc, k, kernels.window_store)
        bind(enc, 0, (w.k, w.v, cos_at, sin_at, y.head_norms + uint64(y.k_norm) * 4ul,
            PfKvStoreArgs(hs = uint(HEAD), kvd = uint(kv_dim(shape)), half = uint(shape.rope / 2l), neox = 1u, norm = 1u, eps = shape.eps, row0 = uint(row0), pos0 = uint(pos)),
            at, at + sizes.plane))
        if (kernels.stores_bind_twice) {
            bind(enc, 8, (at, at + sizes.plane))
        }
        if (turned) {
            bind(enc, 10, signs)
        }
        go(enc, HEAD, 2l * shape.kv_heads, 1l, rows)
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
            split = split ? 1u : 0u, sslice = uint(y.nth * state_floats(s)), cslice = uint(y.nth * history_floats(s)),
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
            if (decode && metal_rows_apart(y.q.fmt, rows) && all(sites) $(o) => o.w.fmt == y.q.fmt) {
                rows_apart(enc, k, x.f32, shape.dim, sites, rows)
                fence(enc)
                return
            }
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
        let to_next = deltanet_args(l, rows, true)
        if (!empty(marks)) {
            deltanet_history(l, to_next, w.qkv, w.groups + uint64(groups) * GROUP_BYTES, long_length(marks))
            fence(enc)      // the next launch writes over the rows this one reads
        }
        deltanet_history(l, ka, w.qkv, w.groups, groups)
        use_kernel(enc, k, "MetalDnL2NormHX_metal_dn_l2norm")
        bind(enc, 0, (w.conv.f32, ka, w.conv.half))
        go(enc, 256l, 2l * shape.key_heads, 8l, rows)
        fence(enc)
        var first = groups + long_length(marks)
        for (pieces in turns) {
            use_kernel(enc, k, "MetalDnScanHSt16_metal_dn_scan")
            bind(enc, 0, (w.conv.half, whole, w.gates + y.write_at, w.gates + y.decay_at, y.decay, y.decay_bias, w.att.f32, whole,
                w.groups + uint64(first) * GROUP_BYTES, to_next, whole))
            go(enc, 64l, shape.state, 16l, shape.value_heads, pieces)
            fence(enc)
            first += pieces
        }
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
        var first = 0l
        while (first < long_length(at)) {
            first = attend_together(l, at, first)
        }
        if (turned) {
            let last = at[long_length(at) - 1l]
            turn_back(w.att.f32 + uint64(at[0].row0 * q_dim(shape)) * 4ul, w.q, 0l, last.row0 + last.rows - at[0].row0)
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
                routed_attention(l, w.q + uint64(g.row0 * q_dim(shape)) * 4ul, q_dim(shape), part, w.route + uint64(g.route) * ROUTE_ROW_BYTES, g.rows, 1l, false)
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
        return past
    }

    def bind_merge(part, out, route : MetalSpan; pieces : int64) {
        bind(enc, 0, (part, out, route,
            SqAttnCombDArgs(nchmax = uint(pieces), nheads = uint(shape.heads * HALVES), hs = uint(HEAD / HALVES), hdiv = uint(HALVES))))
        bind(enc, 20, w.cosines)
    }

    //! attention `nth`'s place in a stream's plane as the kernels that go by routes take it, for each row of the context: values, or bytes of blocks
    def const lay_of(nth : int64) : uint => uint(nth * kv_side_off(kept_as, kv_dim(shape)))

    //! `rows` roped Q rows, each over the keys its route names, into partial sums of `slices` a head; `packed` = each head's gate
    //! lies past its query, and is applied, or where the rows are turned left to `turn_back`
    def routed_attention(l : int64; q : MetalSpan; stride : int64; part, route : MetalSpan; rows, slices : int64; packed : bool) {
        let whole = MetalSpan(buf = arena)
        let args = SqAttnDArgs(lay = lay_of(layers[l].nth), kstride = uint(kv_row_units(kept_as, kv_dim(shape))), nheads = uint(shape.heads), kv_mul = uint(shape.heads / shape.kv_heads),
            hs = uint(HEAD), scale = 1.0 / sqrt(float(HEAD)), qstride = uint(stride), nsgs = uint(slices), qhs = packed ? uint(2l * HEAD) : 0u,
            gated = packed && !turned ? 1u : 0u)
        use_kernel(enc, k, kernels.walk)
        if (kv_block_codec(kept_as)) {          // each plane as halves and as bytes
            bind(enc, 0, (whole, whole, whole, whole, q, part, route, args))
        } else {
            bind(enc, 0, (whole, whole, q, part, route, args))
        }
        go(enc, 64l, shape.heads, 1l, slices, rows)
    }

    //! the fewest keys the tiled attention walks: a shorter stream's rows go one by one, as a decode step's do
    def const tile_keys : int64 => attn_flash_step(tiles.back)

    def split_of(g : Segment) : AttnFlashSplitPlan =>
        attn_flash_split_plan(tiles.back, kept_as, shape.head, shape.heads, g.rows, g.start + g.rows, 0l)

    //! ... in tiles of rows by keys: into the rows where one piece takes the keys, else into partial sums
    def tiled_attention(l : int64; g : Segment; part : MetalSpan) {
        let qd = q_dim(shape)
        let sp = split_of(g)
        let nk = uint(g.start + g.rows)
        let ka = AttnArgs(qd = uint(qd), kv_dim = uint(kv_dim(shape)), head_size = uint(shape.head), kv_mul = uint(shape.heads / shape.kv_heads),
            npos = nk, np32 = (nk + 31u) / 32u * 32u, scale = 1.0 / sqrt(float(shape.head)), qoff = uint(g.start), qrows = uint(g.rows))
        let at = MetalSpan(buf = arena, off = k_at(g.slot, layers[l].nth))
        use_kernel(enc, k, tiles.entry)
        bind(enc, 0, (w.q_half + uint64(g.row0 * qd) * 2ul, at, at + sizes.plane,
            sp.nsplit == 1l ? w.att.f32 + uint64(g.row0 * qd) * 4ul : part,
            attn_flash_split_args(ka, uint(sp.split_keys), uint(sp.nsplit))))
        if (kv_block_codec(kept_as)) {
            bind(enc, tiles.bytes_at, (at, at + sizes.plane))
        }
        metal_dispatch_threadgroups(enc, uint3(uint(sp.tiles), uint(shape.heads), uint(sp.nsplit)), uint3(tiles.threads, 1u, 1u))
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
        encode_routed_window(enc, k, moe, y.experts, plans.routed, w.normed, plans.routed.rows, w.routed, box, muls, w.out)
        add_norm_half(w.x, w.out, norm_after(l), w.normed, mp)
    }

    //! the norm a row goes through past layer `l`
    def norm_after(l : int64) : MetalSpan => l == head ? head_norm : l + 1l < shape.layers ? layers[l + 1l].attn_norm : out_norm

    //! the rows that end a prompt, past every layer, as a decode step's rows to score
    def window_ends {
        var rows = 0l
        for (g in segs) {
            if (g.ends) {
                copy_row(enc, k, row_of(w.x, g.row0 + g.rows - 1l), row_of(d.x, rows), shape.dim)
                rows++
            }
        }
        return if (rows == 0l)
        fence(enc)
        if (!fuses(rows)) {
            step_norm(out_norm, rows)
        }
        step_head(rows, out_norm, shape.vocab, fuses(rows))
    }

    //! The drafting head's K/V rows for a window, each from a token and the trunk's row before it: the first of a segment's from
    //! the row its stream's state has, which is then the segment's last
    def window_head(mp, rows : int64; texts : array<range64>) {
        let y & = unsafe(layers[head])
        embed_texts(texts, w.tokens)
        norm_rows(w.normed.f32, row_norm, row_of(w.befores, 1l), rows)
        fence(enc)
        norm_rows(w.tokens, token_norm, w.tokens, mp)
        for (g in segs) {
            norm_rows(carry_at(g.slot, live[g.slot]), row_norm, row_of(w.befores, g.row0), 1l)
        }
        fence(enc)
        for (g in segs) {
            copy_row(enc, k, row_of(w.normed.f32, g.row0 + g.rows - 1l), carry_at(g.slot, live[g.slot]), shape.dim)
            for (i in g.marks) {
                copy_row(enc, k, row_of(w.normed.f32, g.row0 + marks[i].row - 1l), carry_at(g.slot, 2l + marks[i].save), shape.dim)
            }
        }
        var inscope plans <- head_plans(shape, join.fmt, kinds[y.kind], rows, false, box)
        pair_up(plans.join, w.tokens, w.befores, w.pairs, w.x, mp)
        use_kernel(enc, k, "MetalRmsNormHX_metal_rmsnorm")
        bind_norm(w.x, y.attn_norm, w.normed.f32)
        bind(enc, 5, w.normed.half)
        go(enc, 256l, mp, 1l)
        fence(enc)
        let kvd = kv_dim(shape)
        var inscope sites <- [mul_site(y.k, kvd, w.k, kvd), mul_site(y.v, kvd, w.v, kvd)]
        multiply(plans.kv, sites, shape.dim, w.normed)
        for (g in segs) {
            let skip = g.start == 0l ? 1l : 0l      // nothing is before a stream's first row
            if (g.rows > skip) {
                store_window_kv(y, g.slot, g.row0 + skip, g.start + skip - 1l, g.rows - skip, w.head_cosines, w.head_sines)
            }
        }
    }

    //! `rows` rows of the drafting head's input, a token's and the one before it side by side and multiplied into one
    def pair_up(plans : array<MulPlan>; tokens, befores : MetalSpan; pairs : MulX; to : MetalSpan; rows : int64) {
        use_kernel(enc, k, "metal_cat2")
        bind(enc, 0, (pairs.f32, tokens, befores, cat2_args(shape.dim, rows)))
        go(enc, 64l, rows * shape.dim, 64l)
        fence(enc)
        if (plans[0].convert) {
            encode_convert(enc, k, plans[0], rows, 2l * shape.dim, pairs)
            fence(enc)
        }
        var inscope site <- [mul_site(join, shape.dim, to, shape.dim)]
        multiply(plans, site, 2l * shape.dim, pairs)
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
        if (fuses(rows)) {
            step_rest_fused(l, rows)
        } else {
            var inscope plans <- pass_plans(rows, true, false)
            step_rest(l, rows, plans[layers[l].kind])
        }
        step_head(rows, out_norm, shape.vocab, fuses(rows))
    }

    // ===== decode =====

    def override decode(asks : array<DecodeAsk>; var out : array<DecodeAnswer>) : void {
        delete out
        out <- [for (a in asks); DecodeAnswer(id = a.id)]
        var inscope fed : array<int64>      // the asks of the pass being gathered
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
                    step_or_round(asks, fed, out)
                    fed |> clear()
                }
            }
        }
        if (!empty(fed)) {
            step_or_round(asks, fed, out)
        }
    }

    def step_or_round(asks : array<DecodeAsk>; fed : array<int64>; var out : array<DecodeAnswer>) {
        var inscope team <- drafting(asks, fed)
        if (empty(team)) {
            step(asks, fed, long_length(asks) <= step_rows, out)
        } else {
            round(asks, team, out)
        }
    }

    def keep_logits(var st : Slot; from : MetalSpan; row : int64) {
        unsafe {
            memcpy(addr(st.s.logits[0]), host_at(from) + row * shape.vocab, shape.vocab * 4l)
        }
    }

    //! the token row `r` of a pass gives its stream: the GPU's pick, a draw of the row's largest logits, or one of the whole row
    def row_says(var st : Slot; from : Draws; r : int64; picks : uint const?; top : SelLanding; logits : MetalSpan; var ans : DecodeAnswer) {
        if (from.best) {
            ans.toks |> push(int64(unsafe(picks[r])))
        } elif (!from.top || !answer_top(st, top, r, ans)) {
            keep_logits(st, logits, r)
            answer(st, ans)
        }
    }

    def step(asks : array<DecodeAsk>; fed : array<int64>; whole : bool; var out : array<DecodeAnswer>) {
        settle_owed()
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
            live[slot] ^= 1l
            feed_token(st, asks[i].feed)
            row_says(st, draws_from(st, true), int64(r), picks, top, desks[now.desk].logits, out[i])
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
        var inscope runs : array<DflashRun>
        if (block_drafter != null) {
            block_drafter.next_turn()
        }
        var f = Flight(desk = desk)
        f.slots := slots
        f.at |> reserve(rows)
        seat = desks[desk]
        for (slot, r in slots, count()) {
            var st & = unsafe(book.slots[slot])
            let at = long_length(st.rows) + past
            f.at |> push(at)
            if (block_drafter != null) {
                block_drafter.rope_into(int64(r), at, 1l, true)
                runs |> push(DflashRun(slot = slot, ring = ring_of(slot), row0 = int64(r), rows = 1l, pos = at))
            }
            rope_into(seat.cosines, seat.sines, int64(r), slot, at, 1l)
            route_into(seat.route, int64(r), slot, at + 1l)
            if (head >= 0l) {
                rope_into(seat.head_cosines, seat.head_sines, int64(r), slot, max(at - 1l, 0l), 1l)
                route_into(seat.head_route, int64(r), slot, max(at, 1l))
            }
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
        if (head >= 0l) {
            for (slot, r in slots, count()) {
                norm_rows(carry_at(slot, live[slot] ^ past), row_norm, row_of(h.befores, int64(r)), 1l)
            }
            head_rows(toks, rows, seat.head_cosines, seat.head_sines, seat.head_route)
        }
        trunk(toks, rows, keys)
        if (head >= 0l) {
            for (slot, r in slots, count()) {
                norm_rows(row_of(d.x, int64(r)), out_norm, carry_at(slot, live[slot] ^ past ^ 1l), 1l)
            }
        }
        step_head(rows, out_norm, shape.vocab, fuses(rows))
        if (draws.best) {
            step_pick(rows, shape.vocab)
        }
        if (draws.top) {
            step_top(rows)
        }
        if (draws.top && alone) {
            step_draw(slots)
        }
        send_pass(gpu)
        f.cbs <- gpu.sent
        keep_seen(runs, rows)
        return <- f
    }

    //! The trunk's rows of a step or a round into the block drafter's rings: sent behind what the host waits for, not waited for
    def keep_seen(runs : array<DflashRun>; rows : int64) {
        return if (empty(runs))
        enc = open_pass(gpu, k)
        block_drafter.keep_step(enc, runs, rows)
        send_pass(gpu)
    }

    //! the rows of a step past layer `l`, where the block drafter reads it
    def step_take(l, rows : int64) {
        let part = block_drafter == null ? -1l : part_of(block_drafter.file, l)
        if (part >= 0l) {
            block_drafter.take_layer(enc, part, d.x, 0l, rows, false)
        }
    }

    //! row `r` of rows as wide as the model
    def const row_of(rows : MetalSpan; r : int64) : MetalSpan => rows + uint64(r * shape.dim) * 4ul

    //! so many rows of a pass go by the fused kernels
    def const fuses(rows : int64) : bool => (fused & row_bit(rows)) != 0u

    //! the rows of a raced step, a stream's each or, where there are fewer streams, one stream's in a round: over `RACED_KEYS` keys. No stream has a
    //! conversation yet, and one that begins puts away what they leave
    def lay_raced(rows : int64) {
        seat = desks[0]
        let keys = min(RACED_KEYS, plan.ctx)
        for (r in range64(rows)) {
            unsafe {
                reinterpret<uint?>(host_at(seat.tok))[r] = uint((r + 1l) * 1000l % shape.vocab)
            }
            let slot = round_streams == 0l ? r : 0l
            let at = round_streams == 0l ? keys - 1l : keys - rows + r
            rope_into(seat.cosines, seat.sines, r, slot, at, 1l)
            route_into(seat.route, r, slot, at + 1l)
            if (round_streams == 0l) {
                group_into(seat.groups, r, r, 1l, slot, 0l, 1l)
            }
        }
        if (round_streams != 0l) {
            group_into(seat.groups, 0l, 0l, rows, 0l, 0l, 1l)
            owes_into(h.owes, 0l, Owed(), 0l)
        }
    }

    //! ... sent, by the fused kernels (`by_fused`) or separate ones
    def raced_step(rows : int64; by_fused : bool) {
        round_streams = rows > plan.streams ? 1l : 0l
        lay_raced(rows)
        enc = open_pass(gpu, k)
        fused = by_fused ? row_bit(rows) : 0u
        trunk(seat.tok, rows, min(RACED_KEYS, plan.ctx))
        step_head(rows, out_norm, shape.vocab, by_fused)
        send_pass(gpu)
        round_streams = 0l
    }

    //! the rows fed from `toks` through every layer, the longest of them over `keys` keys
    def trunk(toks : MetalSpan; rows, keys : int64) {
        encode_embed(toks, d.x, rows)
        if (fuses(rows)) {
            for (l in range64(shape.layers)) {
                if (layers[l].deltanet) {
                    step_deltanet_fused(l, rows)
                } else {
                    step_attention_fused(l, rows, keys)
                }
                step_rest_fused(l, rows)
                step_take(l, rows)
                step_cut(l)
            }
            return
        }
        var inscope plans <- pass_plans(rows, true, true)
        step_norm(layers[0].attn_norm, rows)
        for (l in range64(shape.layers)) {
            if (layers[l].deltanet) {
                step_deltanet(l, rows, plans[layers[l].kind])
            } else {
                step_attention(l, rows, keys, plans[layers[l].kind])
            }
            step_rest(l, rows, plans[layers[l].kind])
            step_take(l, rows)
            step_cut(l)
        }
    }

    def step_cut(l : int64) {
        if (l == 0l) {   // the GPU starts on the first layer while the rest is encoded
            send_pass(gpu)
            enc = open_pass(gpu, k)
        }
    }

    //! rows' norms and up to three multiplies of them, a dispatch a format
    def fat_norm(x, norm : MetalSpan; n, rows : int64; sites : array<MulSite>) {
        for (f in metal_formats()) {
            var inscope mine <- [for (o in sites); mul_site(o.w, o.d, o.y, o.stride); where o.w.fmt == f]
            if (!empty(mine)) {
                fused_norm(enc, k, x, norm, n, shape.eps, mine, rows)
            }
        }
        fence(enc)
    }

    def step_norm(norm : MetalSpan; rows : int64) {
        norm_into(d.x, norm, d.normed, rows)
    }

    //! `rows` rows normed, in the forms so many are multiplied in
    def norm_into(x, norm : MetalSpan; to : MulX; rows : int64) {
        if (rows <= 2l) {
            use_kernel(enc, k, halves ? "MetalRmsNormHX_metal_rmsnorm" : "MetalRmsNorm_metal_rmsnorm")
            bind_norm(x, norm, to.f32)
            if (halves) {
                bind(enc, 5, to.half)
            }
        } else {
            use_kernel(enc, k, "MetalRmsNormHXT_metal_rmsnorm")
            bind_norm(x, norm, to.f32)
            bind(enc, 5, (to.half, to.grouped, to.sums))
        }
        go(enc, norm_threads(shape.dim), rows, 1l)
        fence(enc)
    }

    def step_deltanet_fused(l, rows : int64) {
        let y & = unsafe(layers[l])
        var inscope sites <- [mul_site(y.q, conv_dim(shape), d.qkv, conv_dim(shape)), mul_site(y.k, value_dim(shape), d.z, value_dim(shape))]
        if (kinds[y.kind].f32_gates) {
            step_norm(y.attn_norm, rows)
            multiply_f32(y.v.w, gate_rows(shape), d.normed.f32, d.gates, rows, true)
        } else {
            sites |> push(mul_site(y.v, gate_rows(shape), d.gates, gate_rows(shape)))
        }
        fat_norm(d.x, y.attn_norm, shape.dim, rows, sites)
        step_state(l, rows)
    }

    def step_deltanet(l, rows : int64; plans : LayerPlans) {
        deltanet_multiply(l, rows, plans, d.normed, d.qkv, d.z, d.gates, true)
        step_state(l, rows)
    }

    //! a row of each stream through deltanet `l`: from the state its group names into the other, the gated row into `d.att`
    def step_state(l, rows : int64) {
        if (round_streams > 0l) {
            fold(l, rows, round_streams, seat.groups, h.owes)
            return
        }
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

    def step_attention_fused(l, rows, keys : int64) {
        var inscope sites <- qkv_sites(l)
        fat_norm(d.x, layers[l].attn_norm, shape.dim, rows, sites)
        step_attend(l, rows, keys)
    }

    def step_attention(l, rows, keys : int64; plans : LayerPlans) {
        var inscope sites <- qkv_sites(l)
        multiply(plans.qkv, sites, shape.dim, d.normed)
        step_attend(l, rows, keys)
    }

    //! one stream's rows over many keys, into partial sums of `pieces` a head: `all` of a K/V head's queries over one reading of
    //! its keys, else eight a reading
    def far_attention(l, stride, rows, keys, pieces : int64; all : bool) {
        let whole = MetalSpan(buf = arena)
        let kv_mul = shape.heads / shape.kv_heads
        let ka = SqAttnTileArgs(lay = lay_of(layers[l].nth), kstride = uint(kv_row_units(kept_as, kv_dim(shape))), nheads = uint(shape.heads), kv_mul = uint(kv_mul), hs = uint(HEAD),
            scale = 1.0 / sqrt(float(HEAD)), qstride = uint(stride), keys = uint(keys), rows = uint(rows), qhs = uint(2l * HEAD), gated = turned ? 0u : 1u, np = uint(pieces))
        if (all) {
            let groups = attn_all_rgroups(rows, kv_mul)
            use_kernel(enc, k, "metal_sq_attn_all_q")
            bind(enc, 0, (d.qkv, d.queries, ka))
            go(enc, HEAD, shape.heads, 1l, groups * attn_all_rows_tg(kv_mul))
            fence(enc)
            use_kernel(enc, k, kernels.shared_walk)
            bind(enc, 0, (whole, whole, d.qkv, d.parts, seat.route, ka, d.queries))
            if (kv_block_codec(kept_as)) {
                bind(enc, 8, (whole, whole))
            }
            go(enc, HEAD, pieces, 1l, shape.kv_heads, groups)
        } else {
            use_kernel(enc, k, "metal_sq_attn_tile_pk")
            bind(enc, 0, (whole, whole, d.qkv, d.parts, seat.route, ka))
            go(enc, 128l, pieces, 1l, shape.kv_heads * attn_tile_pack_chunks(rows, kv_mul))
        }
    }

    //! `rows` rows of `d.qkv` normed and roped, `heads` heads' Q and their gates ahead of K and V in each: K and V into their streams' planes
    def rope_rows_in(y : LayerSpans; heads, rows : int64; cos_at, sin_at, route : MetalSpan) {
        if (kv_block_codec(kept_as)) {
            rope_blocks_in(y, heads, rows, cos_at, sin_at, route)
            return
        }
        let qd = uint(2l * heads * HEAD)
        let kvd = uint(kv_dim(shape))
        let row = qd + 2u * kvd
        let whole = MetalSpan(buf = arena)
        use_kernel(enc, k, kernels.step_store)
        bind(enc, 0, (d.qkv, d.qkv, whole, whole, cos_at, y.head_norms, sin_at, cos_at, route))
        bind(enc, 10, (d.qkv,
            GkQknRopeArgs(qd = qd, kvd = kvd, hs = uint(HEAD), half = uint(shape.rope / 2l), neox = 1u, nh = uint(heads),
            layerbase = lay_of(y.nth), qwoff = y.q_norm, kwoff = y.k_norm, eps = shape.eps, qstride = uint(2l * HEAD), kvrow = row,
            qrow = row, cosrow = uint(shape.rope / 2l))))
        go(enc, HEAD / 2l, heads + 2l * shape.kv_heads, 1l, rows)
        fence(enc)
    }

    //! ... where the planes are blocks: the norm goes first, by a launch of its own
    def rope_blocks_in(y : LayerSpans; heads, rows : int64; cos_at, sin_at, route : MetalSpan) {
        let qd = heads * HEAD
        let row = uint(2l * (qd + kv_dim(shape)))
        let whole = MetalSpan(buf = arena)
        use_kernel(enc, k, "metal_qk_norm")
        bind(enc, 0, (d.qkv, d.qkv, y.head_norms,
            GkQkRmsArgs(hs = uint(HEAD), nh = uint(heads), nkvh = uint(shape.kv_heads), qstride = row, kstride = row, kbase = uint(2l * qd), qwoff = y.q_norm, kwoff = y.k_norm,
            eps = shape.eps, qhs = uint(2l * HEAD))))
        go(enc, HEAD, heads + shape.kv_heads, 1l, rows)
        fence(enc)
        let keys = d.qkv + uint64(qd) * 4ul         // the stores look for K past the queries alone, and the gates lie there too
        let lay = lay_of(y.nth)
        use_kernel(enc, k, kernels.step_store)
        if (turned) {
            // it tells the K rows from the Q rows by how many Q heads there are: where the caller has none, it turns as many of nobody's
            let bare = heads == 0l
            let first = bare ? shape.kv_heads : heads
            bind(enc, 0, (keys, whole, whole, whole, whole, cos_at, sin_at, signs, route))
            bind(enc, 9, (cos_at, RopeStoreBTq4Args(lay = lay, qd = uint(qd), head_size = uint(HEAD), nheads = uint(first), kv_mul = uint(first / shape.kv_heads), qstride = row, neox = 1u,
                rot = uint(shape.rope), qhs = bare ? 0u : uint(2l * HEAD), qrow = bare ? uint(kv_dim(shape)) : row), bare ? d.z : d.qkv))
            go(enc, HEAD, first + 2l * shape.kv_heads, 1l, rows)
        } else {
            let args = RopeStoreBQ8Args(lay = lay, nblk = uint(kv_row_units(kept_as, kv_dim(shape))), qd = uint(qd), head_size = uint(HEAD), npairs_q = uint(qd / 2l), qstride = row, neox = 1u,
                rot = uint(shape.rope), qhs = uint(2l * HEAD), qrow = row)
            if (kernels.stores_bind_twice) {
                bind(enc, 0, (keys, whole, whole, whole, whole, cos_at, sin_at, route, cos_at))
                bind(enc, 9, (args, d.qkv))
            } else {
                bind(enc, 0, (keys, whole, whole, cos_at, sin_at, route, cos_at, args, d.qkv))
            }
            go(enc, 64l, q8_store_threads(qd, kv_dim(shape)), 64l, rows)
        }
        fence(enc)
    }

    //! the step's Q, K and V rows normed and roped, the K and V rows into their streams' planes, and Q's attention over all of them
    def step_attend(l, rows, keys : int64) {
        let y & = unsafe(layers[l])
        rope_rows_in(y, shape.heads, rows, seat.cosines, seat.sines, seat.route)
        let all = all_queries && round_streams == 1l && rows >= all_queries_floor && keys >= ATTN_TILE_FAR
        let by_eights = !all && kept_as == KVDtype.f16      // the kernel that takes eight queries at a time reads halves
        let tiled = all ? all_queries_pieces(shape, rows, keys) : by_eights ? attn_tile_far_pieces(rows, round_streams == 0l ? rows : round_streams, shape.heads, shape.kv_heads, HEAD, keys, true) : 0l
        let pieces = tiled > 0l ? tiled : attn_d_groups(keys)
        if (tiled > 0l) {
            far_attention(l, 2l * (q_dim(shape) + kv_dim(shape)), rows, keys, pieces, all)
        } else {
            routed_attention(l, d.qkv, 2l * (q_dim(shape) + kv_dim(shape)), d.parts, seat.route, rows, pieces, true)
        }
        fence(enc)
        let grouped = rows > 2l && !turned
        use_kernel(enc, k, grouped ? "metal_sq_attn_comb_d_xt" : "metal_sq_attn_comb_d")
        bind_merge(d.parts, d.att.f32, seat.route, pieces)
        if (grouped) {
            bind(enc, 14, (d.att.grouped, d.att.sums))
        }
        go(enc, 128l, shape.heads * HALVES, 1l, rows)
        fence(enc)
        if (turned) {
            turn_back(d.att.f32, d.qkv, 2l * (q_dim(shape) + kv_dim(shape)), rows)
        }
    }

    //! rows past their attention: the output multiply adds into x, and the experts' kernels norm x themselves and add to it too
    def step_rest_fused(l, rows : int64) {
        let y & = unsafe(layers[l])
        fused_add(enc, k, d.att.f32, d.x, out_width(shape, y.deltanet), mul_site(y.o, shape.dim, d.x, shape.dim), rows)
        fence(enc)
        encode_routed_fused(enc, k, moe, y.experts, d.x, y.ffn_norm, d.normed.f32, shape.eps, rows, d.routed)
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
        encode_routed_rows(enc, k, moe, y.experts, plans.routed, d.normed, rows, d.routed, muls, d.out, routed_keeps(moe, kinds[y.kind].experts, rows) ? rows_kept + 0ul : MetalSpan())
        step_add_norm(norm_after(l), rows)
    }

    //! the rows' logits, of the `ids` lowest token ids; `by_fused` = it norms `d.x` under `norm` on the way, else the rows are in `d.normed`
    def step_head(rows : int64; norm : MetalSpan; ids : int64; by_fused : bool) {
        var inscope site <- [mul_site(table_out, ids, seat.logits, ids)]
        if (by_fused) {
            fat_norm(d.x, norm, shape.dim, rows, site)
        } else {
            var inscope head_plan <- [pick_mul(mul_ask(table_out.fmt, ids, shape.dim, rows, true), box)]
            multiply(head_plan, site, shape.dim, d.normed)
        }
    }

    // ===== rounds: the streams' next tokens drafted, by the file's head or a block drafter, and scored together =====

    //! the most tokens to draft behind the one this ask feeds; 0 = one token is all it takes
    def drafts_for(ask : DecodeAsk) : int64 {
        let slot = held(book, ask.id)
        let st & = unsafe(book.slots[slot])
        let rows = long_length(st.rows)
        return 0l if (rows == 0l || st.s.constrain != null)     // a constraint may take a draft and nothing after it: the draft is fed by then
        return clamp(min(ask.max_tokens, plan.ctx - rows) - 1l, 0l, depths[slot].next)
    }

    //! The streams of these asks with a draft each in turn for as long as the pass has a row free, those with the most ahead;
    //! empty = they take a plain step
    def drafting(asks : array<DecodeAsk>; fed : array<int64>) : array<Drafting> {
        var team : array<Drafting>
        let streams = long_length(fed)
        return <- team if (drafts == 0l || streams > team_most)
        team <- [for (i in fed); Drafting(ask = i, slot = held(book, asks[i].id))]
        var left = (streams > 2l ? round_rows : ROWS_A_PASS) - streams
        for (nth in range64(1l, drafts + 1l)) {
            for (g in team) {
                if (left > 0l && drafts_for(asks[g.ask]) >= nth) {
                    g.n++
                    left--
                }
            }
        }
        sort(team) <| cmp_by(-_.n, _.ask)
        if (team[0].n == 0l) {
            team |> clear()
        }
        var row0 = 0l
        for (g in team) {
            g.at = long_length(book.slots[g.slot].rows)
            g.row0 = row0
            row0 += g.n + 1l
        }
        return <- team
    }

    def round(asks : array<DecodeAsk>; var team : array<Drafting>; var out : array<DecodeAnswer>) {
        drop_ahead()
        settle_all_but(team)
        for (g in team) {
            let st & = unsafe(book.slots[g.slot])
            g.from = draws_from(st, true)
            if (g.from.top && g.n > 0l && !penalties_off(st.ask.sampler)) {   // what a draft's own row is penalized for is not known yet
                g.from = Draws.row
            }
        }
        var waited <- send_round(asks, team)
        land_step(waited)
        for (o in owed) {
            live[o.slot] ^= 1l
        }
        owed |> clear()
        tape = 1l - tape
        let top = sel_landing_at(host_at(seat.top), step_rows, rows_of(team))
        let sure = leaves_out(team) ? int64(*unsafe(reinterpret<uint const?>(host_at(h.kept)))) - 1l : drafts
        for (g in team) {
            var st & = unsafe(book.slots[g.slot])
            var ans & = unsafe(out[g.ask])
            feed_token(st, asks[g.ask].feed)
            ans.drafted = min(g.n, sure)
            ans.accepted = take_round(st, g, ans.drafted, top, ans)
            learn(depths[g.slot], ans.drafted, ans.accepted, drafts)
            owed |> emplace(Owed(slot = g.slot, rows = 1l + ans.accepted, row0 = g.row0, laid = g.n + 1l, carry = row_of(d.normed.f32, g.row0 + ans.accepted)))
        }
    }

    //! the drafts of this round that the drafter is not sure of are left out
    def const leaves_out(team : array<Drafting>) : bool => unsure > 0.0 && block_drafter != null && length(team) == 1 && team[0].n > 1l

    def const rows_of(team : array<Drafting>) : int64 => team[length(team) - 1].row0 + team[length(team) - 1].n + 1l

    //! The drafts, each off the one before it, then the trunk over every stream's token and drafts, then the head's own rows for the
    //! drafts again, now off the trunk's rows. A block drafter's come of one pass, and the trunk's rows go to their rings instead.
    //! What is to be waited for is returned
    def send_round(asks : array<DecodeAsk>; team : array<Drafting>) : array<MetalCommandBuffer?> {
        let rows = rows_of(team)
        var keys = 0l
        var draws : Draws
        seat = desks[0]
        for (g, i in team, count()) {
            keys = max(keys, g.at + g.n + 1l)
            let from = g.from
            draws |= from
            lay_drafting(g, int64(i))
        }
        enc = open_pass(gpu, k)
        if (head >= 0l) {
            draft_all(asks, team)
        } else {
            draft_blocks(asks, team)
        }
        seat = desks[0]
        round_streams = long_length(team)
        rows_kept = leaves_out(team) ? h.kept + 0ul : MetalSpan()
        trunk(h.tok, rows, keys)
        rows_kept = MetalSpan()
        round_streams = 0l
        if (head >= 0l && fuses(rows)) {
            norm_rows(d.x, out_norm, d.normed.f32, rows)        // the head reads them normed, and no kernel of the trunk left them so
            fence(enc)
        }
        step_head(rows, out_norm, shape.vocab, fuses(rows))
        if (draws.best) {
            step_pick(rows, shape.vocab)
        }
        if (draws.top) {
            step_top(rows)
        }
        if (head >= 0l) {       // a stream's first row here follows another's last: it goes where that one's next round writes
            norm_rows(d.normed.f32, row_norm, h.befores, rows - 1l)
            head_rows(h.tok + 4ul, rows - 1l, seat.cosines, seat.sines, seat.route)
        }
        send_pass(gpu)
        var cbs <- gpu.sent
        if (block_drafter != null) {
            var inscope runs <- [for (g in team); DflashRun(slot = g.slot, ring = ring_of(g.slot), row0 = g.row0, rows = g.n + 1l, pos = g.at)]
            keep_seen(runs, rows)
        }
        return <- cbs
    }

    //! what the trunk's rows of stream `nth` of a round are read by, on the seat
    def lay_drafting(g : Drafting; nth : int64) {
        rope_into(seat.cosines, seat.sines, g.row0, g.slot, g.at, g.n + 1l)
        for (r in range64(g.n + 1l)) {
            route_into(seat.route, g.row0 + r, g.slot, g.at + r + 1l)
            if (g.from.top) {
                ask_top(book.slots[g.slot], unsafe(reinterpret<void?>(host_at(seat.top_asks))), g.row0 + r)
            }
        }
        group_into(seat.groups, nth, g.row0, g.n + 1l, g.slot, live[g.slot], live[g.slot] ^ 1l)
        let o = owed_at(g.slot)
        owes_into(h.owes, nth, o < 0 ? Owed() : owed[o], g.row0)
    }

    def draft_blocks(asks : array<DecodeAsk>; team : array<Drafting>) {
        block_drafter.next_turn()
        var inscope blocks : array<BlockAsk>
        blocks |> reserve(length(team))
        for (g in team) {
            let to = h.tok + uint64(g.row0) * 4ul
            block_drafter.rope_into(g.row0, g.at, g.n + 1l, true)
            *unsafe(reinterpret<uint?>(host_at(to))) = uint(asks[g.ask].feed)
            if (g.n > 0l) {
                blocks |> push(BlockAsk(slot = g.slot, ring = ring_of(g.slot), feed = asks[g.ask].feed, pos = g.at, n = g.n, to = to + 0ul,
                    kept = leaves_out(team) ? h.kept + 0ul : MetalSpan(), sure = uint(step_rows)))
            }
        }
        block_drafter.draft(enc, blocks, table_in, table_out)
        send_pass(gpu)
        enc = open_pass(gpu, k)
    }

    //! The drafting head's drafts, one for every stream at a time, the GPU at work on the first while the rest are encoded. A stream
    //! that drafts nothing takes the first with the others: its row of the head's is what a later draft reads
    def draft_all(asks : array<DecodeAsk>; team : array<Drafting>) {
        let line = length(team) == 1 ? h.tok : h.line       // one stream's lie as the trunk reads them
        var ids = unsafe(reinterpret<uint?>(host_at(line)))
        var toks = unsafe(reinterpret<uint?>(host_at(h.tok)))
        var row = 0l
        for (g, i in team, count()) {
            unsafe {
                ids[i] = uint(asks[g.ask].feed)
                toks[g.row0] = uint(asks[g.ask].feed)
            }
        }
        for (nth in range64(team[0].n)) {
            for (g in team) {
                if (nth == 0l || g.n > nth) {
                    rope_into(h.cosines, h.sines, row, g.slot, max(g.at - 1l + nth, 0l), 1l)
                    route_into(h.route, row, g.slot, max(g.at + nth, 1l))
                    row++
                }
            }
        }
        var from = 0l                   // the ids this draft follows, and its rows of the tables
        var to = long_length(team)
        row = 0l
        for (nth in range64(team[0].n)) {
            var streams = 0l
            for (g in team) {
                streams += nth == 0l || g.n > nth ? 1l : 0l
            }
            draft(team, nth, streams, row, line + uint64(from) * 4ul, line + uint64(to) * 4ul)
            if (length(team) > 1) {
                for (i in range64(streams)) {
                    if (team[i].n > nth) {
                        copy_row(enc, k, line + uint64(to + i) * 4ul, h.tok + uint64(team[i].row0 + nth + 1l) * 4ul, 1l)
                    }
                }
                fence(enc)
            }
            if (nth == 0l) {
                send_pass(gpu)
                enc = open_pass(gpu, k)
            }
            from = to
            to += streams
            row += streams
        }
    }

    //! the tokens a stream's rows of a round give, each as a step of its own would, up to the first that is not the draft behind it, `n` drafts at most;
    //! how many were
    def take_round(var st : Slot; g : Drafting; n : int64; top : SelLanding; var ans : DecodeAnswer) : int64 {
        let toks = unsafe(reinterpret<uint?>(host_at(h.tok)))
        let picks = unsafe(reinterpret<uint?>(host_at(seat.pick)))
        var ended = false
        for (r in range64(n + 1l)) {
            row_says(st, g.from, g.row0 + r, picks, top, seat.logits, ans)
            return r if (long_length(ans.toks) <= r || r == n || ended)
            let tok = ans.toks[r]
            return r if (tok != int64(unsafe(toks[g.row0 + r + 1l])))
            ended = has_value(st.ask.stop_ids, tok)     // what is said past a stop stays unfed
            feed_token(st, tok)
            st.s.recent |> push(tok)        // nolint:PERF006 - a few at most, onto a reply's worth
        }
        return n
    }

    //! a slot's place in `owed`; -1 = it is owed nothing
    def const owed_at(slot : int64) : int {
        for (o, i in owed, count()) {
            return i if (o.slot == slot)
        }
        return -1
    }

    //! ... of slot `slot` as it stands
    def carry_of(slot : int64) : MetalSpan {
        let o = owed_at(slot)
        return o < 0 ? carry_at(slot, live[slot]) : owed[o].carry + 0ul
    }

    def const rope_row(rows : MetalSpan; r : int64) : MetalSpan => rows + uint64(r * (shape.rope / 2l)) * 4ul

    //! the rows the drafting head's layer starts from, into `to`: each of `toks` joined to the row of `h.befores` it follows
    def head_input(toks : MetalSpan; rows : int64; plans : HeadPlans; to : MetalSpan) {
        encode_table_rows(enc, k, table_in, toks, h.tokens, shape.dim, rows)
        fence(enc)
        norm_rows(h.tokens, token_norm, h.tokens, rows)
        fence(enc)
        pair_up(plans.join, h.tokens, h.befores, h.pairs, to, rows)
    }

    //! draft `nth` of a round for its first `streams` streams, their rows of the tables from `row` on: from the ids at `toks`, each
    //! behind the row before it, into those at `to`
    def draft(team : array<Drafting>; nth, streams, row : int64; toks, to : MetalSpan) {
        seat.cosines = rope_row(h.cosines, row)
        seat.sines = rope_row(h.sines, row)
        seat.route = h.route + uint64(row) * ROUTE_ROW_BYTES
        seat.logits = h.logits
        seat.pick = to + 0ul
        if (nth == 0l) {
            for (i in range64(streams)) {
                norm_rows(carry_of(team[i].slot), row_norm, row_of(h.befores, i), 1l)
            }
        } else {
            norm_rows(d.normed.f32, row_norm, h.befores, streams)
        }
        var inscope plans <- head_plans(shape, join.fmt, kinds[layers[head].kind], streams, true, box)
        head_input(toks, streams, plans, d.x)
        var keys = 0l
        for (i in range64(streams)) {
            keys = max(keys, team[i].at + nth)
        }
        let by_fused = (head_fused & row_bit(streams)) != 0u
        if (by_fused) {
            step_attention_fused(head, streams, keys)
            step_rest_fused(head, streams)
            norm_rows(d.x, head_norm, d.normed.f32, streams)
        } else {
            var inscope own <- layer_plans(shape, kinds[layers[head].kind], streams, true, !turned, box)
            step_norm(layers[head].attn_norm, streams)
            step_attention(head, streams, keys, own)
            step_rest(head, streams, own)
        }
        step_head(streams, head_norm, likely, by_fused)
        step_pick(streams, likely)
    }

    //! The drafting head's K/V rows of `toks`, `h.befores` being the trunk's rows before each, normed: what its next draft reads
    def head_rows(toks : MetalSpan; rows : int64; cos_at, sin_at, route : MetalSpan) {
        let y & = unsafe(layers[head])
        let kvd = kv_dim(shape)
        var inscope plans <- head_plans(shape, join.fmt, kinds[y.kind], rows, true, box)
        head_input(toks, rows, plans, h.x)
        norm_into(h.x, y.attn_norm, h.normed, rows)
        var inscope sites <- [mul_site(y.k, kvd, d.qkv, 2l * kvd), mul_site(y.v, kvd, d.qkv + uint64(kvd) * 4ul, 2l * kvd)]
        multiply(plans.kv, sites, shape.dim, h.normed)
        rope_rows_in(y, 0l, rows, cos_at, sin_at, route)
    }

    //! what group `nth` is owed of the last round's tape; its own rows lie from row `now` of this round's on
    def owes_into(to : MetalSpan; nth : int64; was : Owed; now : int64) {
        unsafe {
            reinterpret<uint4?>(host_at(to))[nth] = uint4(uint(was.rows), uint(was.row0 * tape_floats(shape)), uint(was.laid), uint(now * tape_floats(shape)))
        }
    }

    //! Deltanet `l` over the rows of `streams` groups, ahead of them the last round's that `owes` names, off its tape: the state
    //! past those goes to where the group says, what the rows themselves do to it to the other tape alone
    def fold(l, rows, streams : int64; groups, owes : MetalSpan) {
        let y & = unsafe(layers[l])
        let whole = MetalSpan(buf = arena)
        let ka = deltanet_args(l, rows, rows > 0l)
        let own = uint64(y.nth * round_rows * tape_floats(shape)) * 4ul
        use_kernel(enc, k, "MetalDnRowsFoldSt16_metal_dn_rows_fold")
        bind(enc, 0, (d.qkv, whole, y.conv, whole, d.gates + y.write_at, d.gates + y.decay_at, y.decay, y.decay_bias, d.att.f32, whole,
            groups, ka, whole, d.z, y.out_norm))
        bind(enc, 15, (d.qkv, h.tapes[tape] + own, h.tapes[1l - tape] + own, owes))
        go(enc, 4l * shape.state, shape.value_heads, 1l, streams)
        fence(enc)
    }

    def settle_owed {
        let nobody : array<Drafting>
        settle_all_but(nobody)
    }

    //! The last round's rows folded into the states of its streams, all but those of the round about to be sent, which folds its own:
    //! ahead of anything else that reads them, or writes a step's scratch. Sent, not waited for
    def settle_all_but(but : array<Drafting>) {
        var n = 0l
        for (o in owed) {
            continue if (any(but) $(g) => g.slot == o.slot)
            group_into(h.fold_groups, n, 0l, 0l, o.slot, live[o.slot], live[o.slot])
            owes_into(h.fold_owes, n, o, 0l)
            n++
        }
        return if (n == 0l)
        enc = open_pass(gpu, k)
        for (y, l in layers, count()) {
            if (y.deltanet) {
                fold(int64(l), 0l, n, h.fold_groups, h.fold_owes)
            }
        }
        var inscope left : array<Owed>
        for (o in owed) {
            if (any(but) $(g) => g.slot == o.slot) {
                left |> push(o)
            } elif (head >= 0l) {
                copy_row(enc, k, o.carry, carry_at(o.slot, live[o.slot]), shape.dim)
            }
        }
        owed <- left
        send_pass(gpu)
    }

    def step_pick(rows, ids : int64) {
        use_kernel(enc, k, "metal_argmax_slices")
        bind(enc, 0, (seat.logits, d.slice_max, d.slice_id, uint(ids)))
        go(enc, 1024l, ARGMAX_SLICES, 1l, rows)
        fence(enc)
        use_kernel(enc, k, "metal_argmax_merge")
        bind(enc, 0, (d.slice_max, d.slice_id, seat.pick))
        go(enc, 64l, rows, 1l)
        fence(enc)
    }

    //! a plane (`SEL_PLANE_*`) of what the kernel that picks the largest logits leaves
    def const top_plane(k : int64) : MetalSpan => seat.top + uint64(cls_sel_plane_off(k, step_rows))

    //! the largest logits of each row, for the host to draw from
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
        unsafe {
            delete block_drafter
            delete tower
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

//! the kernels that put rows into a cache and read them there
struct private RowKernels {
    window_store : string
    step_store : string
    walk : string               //! each row over the keys its route names
    shared_walk : string        //! a round's rows over one reading of their stream's keys
    stores_bind_twice : bool    //! the stores take each plane as halves and as bytes
}

def private row_kernels(kv : KVDtype) : RowKernels {
    if (kv == KVDtype.q8_0) return RowKernels(window_store = "MetalPfKvStoreQ8_metal_pf_kv_store", step_store = "metal_rope_store_b_q8",
        walk = "MetalSqAttnDWQ8_metal_sq_attn_d", shared_walk = "metal_sq_attn_all_q8", stores_bind_twice = true)
    if (kv == KVDtype.tq4) return RowKernels(window_store = "MetalPfKvStoreTq4_metal_pf_kv_store", step_store = "metal_rope_store_b_tq4",
        walk = "MetalSqAttnDWTq4_metal_sq_attn_d", shared_walk = "metal_sq_attn_all_tq4", stores_bind_twice = true)
    if (kv == KVDtype.nvfp4) return RowKernels(window_store = "MetalPfKvStoreNv4_metal_pf_kv_store", step_store = "metal_rope_store_b_nv4",
        walk = "MetalSqAttnDWNv4_metal_sq_attn_d", shared_walk = "metal_sq_attn_all_nv4")
    return RowKernels(window_store = "MetalPfKvStoreF16_metal_pf_kv_store", step_store = "metal_qkn_rope_b16",
        walk = "MetalSqAttnDWF16_metal_sq_attn_d", shared_walk = "metal_sq_attn_all")
}

def private add_row_kernels(var k : MetalKit; kv : KVDtype) {
    if (kv == KVDtype.q8_0) {
        race_stems(kit_add, k, MetalPfKvStoreQ8_metal_pf_kv_store_msl)
        race_stems(kit_add, k, metal_rope_store_b_q8_msl)
        race_stems(kit_add, k, MetalSqAttnDWQ8_metal_sq_attn_d_msl)
    } elif (kv == KVDtype.tq4) {
        race_stems(kit_add, k, MetalPfKvStoreTq4_metal_pf_kv_store_msl)
        race_stems(kit_add, k, metal_rope_store_b_tq4_msl)
        race_stems(kit_add, k, MetalSqAttnDWTq4_metal_sq_attn_d_msl)
        race_stems(kit_add, k, metal_fwht_sign_msl)
        race_stems(kit_add, k, metal_fwht_unsign_msl)
    } elif (kv == KVDtype.nvfp4) {
        race_stems(kit_add, k, MetalPfKvStoreNv4_metal_pf_kv_store_msl)
        race_stems(kit_add, k, metal_rope_store_b_nv4_msl)
        race_stems(kit_add, k, MetalSqAttnDWNv4_metal_sq_attn_d_msl)
    } else {
        race_stems(kit_add, k, MetalPfKvStoreF16_metal_pf_kv_store_msl)
        race_stems(kit_add, k, metal_qkn_rope_b16_msl)
        race_stems(kit_add, k, MetalSqAttnDWF16_metal_sq_attn_d_msl)
        race_stems(kit_add, k, metal_sq_attn_tile_pk_msl)
    }
    if (kv_block_codec(kv)) {
        race_stems(kit_add, k, metal_qk_norm_msl)
    }
}

//! the kernel of a window's rows over many keys, and how it is called
struct private TileKernel {
    back : AttnSplitBackEnd
    entry : string
    threads : uint
    bytes_at : int              //! the slot from which it takes the two planes as bytes too; 0 = it reads halves alone
}

def private take_tiles(var k : MetalKit; back : AttnSplitBackEnd; threads : uint; bytes_at : int; source, entry : string; fastmath : bool; tgmem : uint64) : TileKernel {
    kit_add(k, source, entry, fastmath, tgmem)
    return TileKernel(back = back, entry = entry, threads = threads, bytes_at = bytes_at)
}

//! the attention of a window's rows over a cache kept as `kv`, by the box's race of its two back ends
def private add_tile_kernel(var k : MetalKit; kv : KVDtype) : TileKernel {
    let back = attn_back_end(k, kv, HEAD)
    if (back == AttnSplitBackEnd.simdgroup) {
        if (kv == KVDtype.q8_0) return race_stems(take_tiles, k, back, 128u, 5, metal_attn_flash_sg_q8256_msl)
        if (kv == KVDtype.tq4) return race_stems(take_tiles, k, back, 128u, 5, metal_attn_flash_sg_tq4256_msl)
        if (kv == KVDtype.nvfp4) return race_stems(take_tiles, k, back, 128u, 5, metal_attn_flash_sg_nv4256_msl)
        return race_stems(take_tiles, k, back, 128u, 0, metal_attn_flash_sg256_msl)
    }
    if (kv == KVDtype.q8_0) return race_stems(take_tiles, k, back, 256u, 6, metal_attn_flash_q8256_msl)
    if (kv == KVDtype.tq4) return race_stems(take_tiles, k, back, 256u, 6, metal_attn_flash_tq4256_msl)
    if (kv == KVDtype.nvfp4) return race_stems(take_tiles, k, back, 256u, 6, metal_attn_flash_nv4256_msl)
    return race_stems(take_tiles, k, back, 128u, 0, metal_attn_flash_split256_msl)
}

//! the walk of a round's rows over one reading of the keys; false = this GPU does not run it, or not over such rows
def private add_shared_walk(var k : MetalKit; kv : KVDtype) : bool {
    return false if (!kit_add_all_queries(k))
    if (kv == KVDtype.q8_0) {
        race_stems(kit_add, k, metal_sq_attn_all_q8_msl)
    } elif (kv == KVDtype.tq4) {
        race_stems(kit_add, k, metal_sq_attn_all_tq4_msl)
    } elif (kv == KVDtype.nvfp4) {
        race_stems(kit_add, k, metal_sq_attn_all_nv4_msl)
    }
    let built = empty(k.err)
    k.err = ""
    return built
}

//! the trunk's layers, then the drafting head's
def private each_layer(f : Qwen35File; blk : block<(y : Qwen35Layer) : void>) {
    for (y in f.layers) {
        invoke(blk, y)
    }
    if (f.shape.drafts) {
        invoke(blk, f.drafter.layer)
    }
}

def private expert_formats(f : Qwen35File; y : Qwen35Layer) : RoutedFormats {
    let p & = unsafe(f.weights.planes)
    return RoutedFormats(gate = p[y.expert_gate].fmt, up = p[y.expert_up].fmt, down = p[y.expert_down].fmt,
        shared_gate = p[y.gate].fmt, shared_up = p[y.up].fmt, shared_down = p[y.down].fmt)
}

//! the formats of the experts' weights
def private experts_in(f : Qwen35File) : array<KqFmt> {
    var inscope seen : table<KqFmt>
    each_layer(f) $(y) {
        let of = expert_formats(f, y)
        for (x in [of.gate, of.up, of.down]) {
            seen |> insert(x)
        }
    }
    return <- [for (x in keys(seen)); x]
}

//! the formats of the weights every row is multiplied by: no expert's
def private plain_formats(f : Qwen35File) : array<KqFmt> {
    var inscope experts : table<int>
    each_layer(f) $(y) {
        for (at in [y.expert_gate, y.expert_up, y.expert_down]) {
            experts |> insert(at)
        }
    }
    var inscope seen : table<KqFmt>
    for (p, i in f.weights.planes, count()) {
        if (!p.norm && !p.wide && !key_exists(experts, i)) {
            seen |> insert(p.fmt)
        }
    }
    return <- [for (x in metal_formats()); x; where key_exists(seen, x)]
}

def private add_kernels(var k : MetalKit; var box : BoxPicks; f : Qwen35File; rounds : bool) {
    for (x in plain_formats(f)) {
        kit_add_format(k, x)
    }
    let s = routed_shape(f.shape)
    each_layer(f) $(y) {
        kit_add_routed(k, s, expert_formats(f, y), box)
    }
    race_stems(kit_add, k, MetalRmsNormHX_metal_rmsnorm_msl)
    race_stems(kit_add, k, MetalRmsNormHXT_metal_rmsnorm_msl)
    race_stems(kit_add, k, MetalRmsNorm_metal_rmsnorm_msl)
    race_stems(kit_add, k, metal_pf_qkn_rope_hx_msl)
    race_stems(kit_add, k, metal_attn_flash_comb_msl)
    race_stems(kit_add, k, metal_add_rms_msl)
    race_stems(kit_add, k, metal_add_rms_hx_msl)
    race_stems(kit_add, k, metal_add_rms_hxt_msl)
    race_stems(kit_add, k, MetalAdd_metal_ew2_msl)
    race_stems(kit_add, k, metal_sq_attn_comb_d_msl)
    race_stems(kit_add, k, metal_sq_attn_comb_d_xt_msl)
    race_stems(kit_add, k, metal_argmax_slices_msl)
    race_stems(kit_add, k, metal_argmax_merge_msl)
    race_stems(kit_add, k, metal_cls_select_msl)
    race_stems(kit_add, k, metal_sel_draw_msl)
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
    if (f.shape.drafts) {
        race_stems(kit_add, k, metal_cat2_msl)
    }
    if (rounds) {
        race_stems(kit_add, k, MetalDnRowsFoldSt16_metal_dn_rows_fold_msl)
    }
}

def private refuse_experts(f : Qwen35File; y : Qwen35Layer; moe : RoutedShape) : string {
    if (y.expert_gate_scales >= 0 || y.expert_up_scales >= 0 || y.expert_down_scales >= 0) return "experts with a factor each: no Metal kernel multiplies by one"
    if (moe.experts % WIDE != 0l) return "{moe.experts} experts a layer: only whole {WIDE}s are served"     // the shared gate's row lies behind the router's own
    return refuse_routed(moe, expert_formats(f, y))
}

//! what this driver's kernels lack for a file it can read, whatever the GPU
def refuse_qwen35moe_metal(f : Qwen35File) : string {
    let s & = unsafe(f.shape)
    if (s.head != HEAD) return "a head of {s.head} values: {HEAD} is served"
    if (s.heads % s.kv_heads != 0l) return "{s.heads} heads over {s.kv_heads}"
    if (s.state != 128l) return "deltanet states {s.state} wide: 128 is served"
    if (s.taps < 2l || s.taps > 8l || s.value_heads % s.key_heads != 0l) return "deltanets of {s.taps} taps and {s.value_heads} heads over {s.key_heads}"
    if (f.layers[s.layers - 1l].deltanet) return "a last layer that is a deltanet"
    for (y in f.layers) {
        if (y.deltanet && any(f32_values(f.weights, y.decay)) $(a) => a > 0.0) return "a deltanet whose state grows: it is kept in half floats"
        if (y.later_scale != 1.0) return "a deltanet's gate has a scale of its own beside it, which this home's planes have no place for"
    }
    var why = ""
    let moe = routed_shape(s)
    each_layer(f) $(y) {
        why = empty(why) ? refuse_experts(f, y, moe) : why
    }
    if (!empty(why)) return why
    return refuse_planes(f.weights)
}

//! what keeps this driver from serving a file; behind it the box's races are in place, which `box_picks` reads
def private refuse_file(f : Qwen35File; how : LlmSettings) : string {
    apply_box_profile_runtime()
    return empty(f.why) ? refuse_headless(f, without_dflash(how)) : f.why
}

def private lay_weights(var m : Qwen35MoeMetal) : string {
    let why = map_weights(m.weights, m.k.dev, m.file.weights)
    return why if (!empty(why))
    m.table_in = plane_at(m.weights, m.file.embed)
    m.table_out = plane_at(m.weights, m.file.head)
    m.out_norm = norm_at(m.weights, m.file.out_norm)
    m.layers |> reserve(length(m.file.layers) + 1)
    for (l in m.file.layers) {
        lay_layer(m, l)
    }
    if (m.block_drafter != null) {
        let from = length(m.weights.planes)
        let other = map_weights(m.weights, m.k.dev, m.block_drafter.file.weights)
        return other if (!empty(other))
        m.block_drafter.lay_weights(m.weights, from, m.table_out.fmt)
    }
    if (m.tower != null) {
        let from = length(m.weights.planes)
        let other = map_weights(m.weights, m.k.dev, m.tower.file.weights)
        return other if (!empty(other))
        m.tower.lay_weights(m.weights, from)
    }
    if (m.block_drafter == null && m.drafts > 0l) {
        let own & = unsafe(m.file.drafter)
        m.head = long_length(m.layers)
        lay_layer(m, own.layer)
        m.join = plane_at(m.weights, own.join)
        m.token_norm = norm_at(m.weights, own.token_norm)
        m.row_norm = norm_at(m.weights, own.row_norm)
        m.head_norm = norm_at(m.weights, own.out_norm)
    }
    let formats <- plain_formats(m.file)
    m.halves = any(formats) $(f) => reads_halves(f, mul_has(f), m.box)
    m.unsure = unsure_of(m)
    if (m.block_drafter != null) {
        m.block_drafter.least = m.unsure
    }
    return ""
}

//! The most rows the fused kernels take through each of these layers and by the table of ids behind them. Where the experts have none the rest goes
//! without too: beside experts that run apart it is slower
def private fused_by(m : Qwen35MoeMetal; layers : range64) : int64 {
    return 0l if (widest(m.shape) > KQ_FAT_MAX_N)
    var most = metal_fused_rows(m.table_out.fmt)
    for (l in layers) {
        let y & = unsafe(m.kinds[m.layers[l].kind])
        most = min(most, routed_fused_rows(m.moe, y.experts))
        for (f in formats_of(y)) {
            most = min(most, metal_fused_rows(f))
        }
    }
    return most
}

//! the formats of a layer's multiplies but for its feed-forward's
def private formats_of(y : LayerFormats) : array<KqFmt> {
    var all <- [y.q, y.k, y.o]
    if (!y.f32_gates) {
        all |> push(y.v)
    }
    return <- all
}

def private experts_at(var m : Qwen35MoeMetal; l : Qwen35Layer) : MetalExperts {
    let router = plane_at(m.weights, l.router).w
    let behind = plane_at(m.weights, l.shared_gate).w
    verify(router.buf == behind.buf && router.off + uint64(m.shape.experts * m.shape.dim) * 2ul == behind.off, "the shared gate's row lies behind the router's")
    return MetalExperts(router = router + 0ul, gate = plane_at(m.weights, l.expert_gate), up = plane_at(m.weights, l.expert_up), down = plane_at(m.weights, l.expert_down),
        shared_gate = plane_at(m.weights, l.gate), shared_up = plane_at(m.weights, l.up), shared_down = plane_at(m.weights, l.down))
}

def private lay_layer(var m : Qwen35MoeMetal; l : Qwen35Layer) {
    let write_half = uint64(m.shape.value_heads) * 4ul
    var y = LayerSpans(deltanet = l.deltanet, nth = l.nth, attn_norm = norm_at(m.weights, l.attn_norm), ffn_norm = norm_at(m.weights, l.ffn_norm), q = plane_at(m.weights, l.q),
        k = plane_at(m.weights, l.k), v = plane_at(m.weights, l.v), o = plane_at(m.weights, l.o), experts = experts_at(m, l))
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

def private same(a, b : RoutedFormats) : bool =>
    (a.gate == b.gate && a.up == b.up && a.down == b.down && a.shared_gate == b.shared_gate && a.shared_up == b.shared_up && a.shared_down == b.shared_down)

def private kind_of(var m : Qwen35MoeMetal; y : LayerSpans; f32_gates : bool) : int {
    for (f, i in m.kinds, count()) {
        return i if (f.deltanet == y.deltanet && f.f32_gates == f32_gates && f.q == y.q.fmt && f.k == y.k.fmt && f.v == y.v.fmt && f.o == y.o.fmt && same(f.experts, routed_formats(y.experts)))
    }
    m.kinds |> push(LayerFormats(deltanet = y.deltanet, f32_gates = f32_gates, q = y.q.fmt, k = y.k.fmt, v = y.v.fmt, o = y.o.fmt, experts = routed_formats(y.experts)))
    return length(m.kinds) - 1
}

//! the scratch's bytes, or the spans themselves once `b` has a buffer
def private lay_scratch(var m : Qwen35MoeMetal; var b : MetalBump; ctx : int64; muls : uint64) {
    let headed = m.head >= 0l
    if (m.turned) {
        m.signs = take_floats(b, 1l, HEAD)
    }
    m.w = lay_window(b, m.shape, ctx, headed, m.tower, m.kept_as, m.tiles.back, any(m.kinds) $(y) => plain_downs(y.experts, m.box))
    m.d = lay_step(b, m.shape, m.step_rows, m.drafts > 0l ? m.round_rows : 0l)
    if (m.drafts > 0l) {
        m.h = lay_head(b, m.shape, m.step_rows, step_room(TEAM, m.box), m.round_rows, layers_of(m.file, true), headed)
    }
    for (desk in m.desks) {
        desk = lay_desk(b, m.shape, m.step_rows, headed)
    }
    m.muls = take(b, muls)
    if (m.block_drafter != null) {
        m.block_drafter.lay_scratch(b, WINDOW, m.step_rows)
        m.block_drafter.muls = m.muls
    }
    if (m.tower != null) {
        m.tower.rows = take_floats(b, m.tower.most_patches() / (BLOCK * BLOCK), m.shape.dim)
        m.tower.muls = m.muls
    }
}

def private settle(var m : Qwen35MoeMetal; how : LlmSettings) : string {
    var why = ""
    let headed = m.head >= 0l
    let ring = m.block_drafter == null ? 0ul : m.block_drafter.ring_bytes()
    if (m.block_drafter != null && (mem_ask(how).streams == AUTO || how.streams > 2l) && rows_read_once(m, ROUND_ROWS)) {
        m.round_rows = ROUND_ROWS
    }
    m.step_rows = step_room(max(m.round_rows, how.streams), m.box)
    let muls = mul_scratch_most(m, why)
    if (!empty(why)) return why
    var count = MetalBump()
    lay_scratch(m, count, m.shape.max_ctx, muls)
    let room = metal_device_recommended_max_working_set_size(m.k.dev)
    let one = slot_sizes(m.file, m.kept_as, 1l, 0l, headed, ring)
    let fixed = m.weights.bytes + count.top
    m.plan = plan_memory(
        MemCosts(max_ctx = m.shape.max_ctx, token = 2ul * one.plane, stream = 2ul * one.state + ring, checkpoint = one.state, beside = ring, gpu_fixed = fixed,
            host_token = uint64(m.shape.rope) * 4ul),
        mem_ask(how),
        MemBox(gpu = min(room, metal_max_buffer_length(m.k.dev) + fixed), host = room, one_memory = true))
    if (!empty(m.plan.why)) return m.plan.why
    m.sizes = slot_sizes(m.file, m.kept_as, m.plan.ctx, m.plan.checkpoints, headed, ring)
    m.arena = metal_new_buffer(m.k.dev, m.plan.streams_bytes + m.plan.extra_bytes)
    m.scratch = metal_new_buffer(m.k.dev, count.top)
    if (m.arena == null || m.scratch == null) return "the GPU refused {m.plan.streams_bytes + m.plan.extra_bytes + count.top} bytes for the streams and the extra cache"
    var b = MetalBump(buf = m.scratch)
    lay_scratch(m, b, m.plan.ctx, muls)
    if (m.turned) {
        var inscope signs : array<float>
        tq4_fill_signs(signs, HEAD)
        unsafe {
            memcpy(host_at(m.signs), addr(signs[0]), HEAD * 4l)
        }
    }
    return ""
}

//! every shape of pass there is over the weights, a decode step's of `step_rows` rows at most: `blk` gets a pass's plans, a group
//! of multiplies at a time, and what they multiply
def private each_plans(m : Qwen35MoeMetal; step_rows : int64; blk : block<(plans : array<MulPlan>; what : string) : void>) {
    for (rows in range64(1l, WINDOW + 1l)) {
        each_layer_plan(m, rows, false, blk)
    }
    for (rows in range64(1l, step_rows + 1l)) {
        each_decode_plan(m, rows, blk)
    }
}

def private each_layer_plan(m : Qwen35MoeMetal; rows : int64; decode : bool; blk : block<(plans : array<MulPlan>; what : string) : void>) {
    let s & = unsafe(m.shape)
    for (f in m.kinds) {
        var inscope p <- layer_plans(s, f, rows, decode, decode && !m.turned, m.box)
        for (group in [unsafe(addr(p.qkv)), unsafe(addr(p.out)), unsafe(addr(p.routed.first)), unsafe(addr(p.routed.last))]) {
            invoke(blk, *group, "a layer's rows")
        }
    }
    if (m.head >= 0l) {
        var inscope p <- head_plans(s, m.join.fmt, m.kinds[m.layers[m.head].kind], rows, decode, m.box)
        invoke(blk, p.join, "the drafting head's rows")
        invoke(blk, p.kv, "the drafting head's rows")
    }
}

//! a decode pass's of `rows` rows
def private each_decode_plan(m : Qwen35MoeMetal; rows : int64; blk : block<(plans : array<MulPlan>; what : string) : void>) {
    let s & = unsafe(m.shape)
    each_layer_plan(m, rows, true, blk)
    var inscope scored <- [pick_mul(mul_ask(m.table_out.fmt, s.vocab, s.dim, rows, true), m.box)]
    invoke(blk, scored, "the vocabulary")
    if (rows <= TEAM && m.head >= 0l) {
        var inscope drafted <- [pick_mul(mul_ask(m.table_out.fmt, m.likely, s.dim, rows, true), m.box)]
        invoke(blk, drafted, "the vocabulary of a draft")
    }
}

//! a round of so many rows reads the weights once, the trunk's and the block drafter's
def private rows_read_once(m : Qwen35MoeMetal; rows : int64) : bool {
    var once = m.block_drafter.rows_read_once(m.table_out.fmt, rows)
    each_decode_plan(m, rows) $(plans, _what) {
        once &&= read_once(plans)
    }
    return once
}

//! the most scratch any pass's multiplies take, and whether every pass has a kernel for each
def private mul_scratch_most(m : Qwen35MoeMetal; var why : string&) : uint64 {
    var most = 0ul
    let s & = unsafe(m.shape)
    each_plans(m, m.step_rows) $(plans, what) {
        if (empty(why) && !muls_served(plans)) {
            why = "no kernel multiplies {what}: {s.dim}, {s.ffn}, {q_dim(s)}, {kv_dim(s)}, {conv_dim(s)}, {value_dim(s)}, {s.vocab}"
        }
        most = max(most, muls_scratch(plans))
    }
    if (m.block_drafter != null) {
        m.block_drafter.each_plans(m.table_out.fmt, m.step_rows) $(plans) {
            if (empty(why) && !muls_served(plans)) {
                why = "no kernel multiplies the block drafter's rows"
            }
            most = max(most, muls_scratch(plans))
        }
    }
    if (m.tower != null) {
        m.tower.each_plans() $(plans) {
            if (empty(why) && !muls_served(plans)) {
                why = m.box.half_tiles ? "no kernel multiplies the tower's rows" : "this model's pictures cannot be read here: {refuse_halves(m.box)}"
            }
            most = max(most, muls_scratch(plans))
        }
    }
    return most
}

//! what this model goes the slow way for, a line each: a kernel its weights' format has none of
def private slow_paths(m : Qwen35MoeMetal) : array<string> {
    var inscope gaps : table<KqFmt; MulHas>
    let together = min(m.plan.streams, m.team_most)
    let a_step = min(m.plan.streams, m.step_rows)
    let a_round = min(together * (m.drafts + 1l), m.round_rows)
    each_plans(m, max(a_step, a_round)) $(plans, _what) {
        note_missing(gaps, plans)
    }
    var out <- missing_lines(plain_formats(m.file), gaps)
    if (m.block_drafter != null && together > 2l && m.round_rows < ROUND_ROWS) {
        out |> push("{ROUND_ROWS} rows take more than one reading of some weights here: {together} streams that draft share {m.round_rows}")
    }
    if (m.drafts > 0l && m.team_most < TEAM) {
        out |> push("with these weights this GPU takes nearly as long to check several drafted tokens as to decode them one by one: only a chat that decodes alone has drafts, {m.drafts} at a time at most, unless the settings say how many (the server's --mtp-depth)")
    }
    if (m.drafts > 0l && !m.all_queries) {
        let why = g_env_metal.attn_all > 0 ? "not for this GPU" : "off by DASLLAMA_METAL_ATTN_ALL=0"
        out |> push("the attention that reads a round's keys once is {why}: from {ATTN_TILE_FAR} keys on, a round reads them again for every eight queries")
    }
    if (m.kept_as != KVDtype.f16 && m.plan.ctx > ATTN_TILE_FAR) {
        out |> push("no kernel reads {m.kept_as} rows eight queries at a time: from {ATTN_TILE_FAR} keys on, a step's rows walk them one by one")
    }
    if (m.block_drafter != null) {
        out |> push_from(m.block_drafter.slow_paths(m.table_out.fmt, m.round_rows))
    }
    if (!empty(m.file.headless)) {
        out |> push("nothing is drafted: {m.file.headless}")
    }
    if (any(m.kinds) $(y) => y.experts.shared_gate != y.experts.shared_up) {
        out |> push("the shared expert's gate and up weights are of two formats: a step runs the separate kernels")
    }
    if (m.block_drafter != null && m.unsure > 0.0 && any(m.kinds) $(y) => !routed_keeps(m.moe, y.experts, 2l)) {
        out |> push("no kernel leaves these experts out for the drafts the drafter is not sure of: every draft goes through its own")
    }
    if (widest(m.shape) > KQ_FAT_MAX_N) {
        out |> push("rows of {widest(m.shape)} values, past the fused kernels' {KQ_FAT_MAX_N}: one stream's step runs the separate kernels")
    }
    var inscope said : table<string>
    for (y in m.kinds) {
        for (line in routed_slow_paths(routed_shape(m.shape), y.experts)) {
            said |> insert(line)
        }
    }
    for (line in keys(said)) {
        out |> push(line)
    }
    return <- out
}

//! which kernels the trunk's passes of a row or two go by, and the drafting head's with them: as this box raced them on the model itself
def private settle_steps(var m : Qwen35MoeMetal) {
    let round = min(m.drafts + 1l, m.plan.ctx)      // its rows each stand at a position of their own
    let widest_pass = max(m.plan.streams, round)
    let most = min(fused_by(m, range64(m.shape.layers)), widest_pass)
    let model = "qwen35moe_{join(formats_of(m.file.weights), "_")}_{m.shape.dim}x{m.shape.layers}"
    m.fused = settle_fused(m.gpu, model, most, $(rows; fused) => m->raced_step(rows, fused))
    m.head_fused = m.head < 0l ? 0u : m.fused & (row_bit(fused_by(m, range64(m.head, m.head + 1l)) + 1l) - 1u)
}

//! the DFlash file the settings name, in place of the model's own drafting head; "" with none too
def private open_block_drafter(var m : Qwen35MoeMetal; how : LlmSettings) : string {
    var inscope f <- open_dflash_metal(how, m.shape)
    return f.why if (!empty(f.why) || empty(f.path))
    var why = refuse_join(f, m.box)
    if (empty(why)) {
        settle_step_tiles(m.box, formats_of(f.weights))
        why = serve_dflash(f)
    }
    return why if (!empty(why))
    m.drafts = drafts_of(f.shape, how)
    m.worth = BLOCK_WORTH
    m.block_drafter = new Qwen35DflashMetal(shape = f.shape, k = unsafe(addr(m.k)), box = m.box, likely = m.likely)
    m.block_drafter.file <- f
    return ""
}

//! how much is drafted where the settings do not say and each row of a round costs near a step: the plain step of several streams gives more there
def private draft_less(var m : Qwen35MoeMetal; how : LlmSettings) {
    if (how.drafts < 0l && any(plain_formats(m.file)) $(f) => !rows_share(f, mul_has(f), m.box)) {
        m.drafts = min(m.drafts, LONE_DRAFTS)
        m.team_most = 1l
    }
}

let private UNSURE = 0.25               //! `Qwen35MoeMetal.unsure` where the setting names none and there are experts to leave out

//! `Qwen35MoeMetal.unsure`: DASLLAMA_DFLASH_CONFIDENCE where it is set, under 0 = no draft is left out; else `UNSURE` where the kernels can leave experts out
def private unsure_of(m : Qwen35MoeMetal) : float {
    let asked = g_env_engine.dflash_confidence
    return max(asked, 0.0) if (asked != 0.0)
    let skips = any(m.kinds) $(y) => routed_keeps(m.moe, y.experts, 2l)
    return skips ? UNSURE : 0.0
}

//! the tower of the file the settings name; "" with none too
def private open_tower(var m : Qwen35MoeMetal; how : LlmSettings) : string {
    var inscope f <- open_tower_metal(how, m.shape)
    return f.why if (!empty(f.why) || empty(f.path))
    let why = serve_tower(f)
    return why if (!empty(why))
    m.tower = new Qwen35TowerMetal(shape = f.shape, cap = cap_of(how), k = unsafe(addr(m.k)), box = m.box)
    m.tower.file <- f
    return ""
}

//! the file at `path`, one with routed experts, served from this box's GPU; null = `why` says what keeps it from it
def load_qwen35moe_metal(path : string; how : LlmSettings; var why : string&) : Qwen35MoeMetal? {
    var file <- open_file(path, how, true)
    why = refuse_file(file, how)
    var m = new Qwen35MoeMetal(shape = file.shape, moe = routed_shape(file.shape), kept_as = kept_as(how), turned = kept_as(how) == KVDtype.tq4, kernels = row_kernels(kept_as(how)))
    m.drafts = file.shape.drafts ? min(how.drafts < 0l ? DRAFTS : how.drafts, ROWS_A_PASS - 1l) : 0l
    m.worth = WORTH
    m.likely = min(round_up(draft_ids(m.shape), 256l), m.shape.vocab)
    m.file <- file
    if (empty(why)) {
        m.k <- make_kit()
        settle_expert_races(m.k.dev, m.k.queue, experts_in(m.file))
        m.box = box_picks(m.k)
        settle_step_tiles(m.box, plain_formats(m.file))
        why = m.k.err
    }
    if (empty(why)) {
        why = open_block_drafter(*m, how)
    }
    if (empty(why)) {
        draft_less(*m, how)
        why = open_tower(*m, how)
    }
    if (empty(why) && needs_image(m.file.weights)) {
        why = serve_image(m.file.weights, path, image_of(m.file))
    }
    if (empty(why) && m.file.shape.drafts && (m.drafts == 0l || m.block_drafter != null)) {
        drop_head(m.file)
    }
    if (empty(why)) {
        add_kernels(m.k, m.box, m.file, m.drafts > 0l)
        add_row_kernels(m.k, m.kept_as)
        m.tiles = add_tile_kernel(m.k, m.kept_as)
        if (m.block_drafter != null) {
            add_row_kernels(m.k, KVDtype.f16)           // what a drafter keeps of its own is in halves, whatever the model's cache is
            add_dflash_kernels(m.k, m.block_drafter.file)
        }
        if (m.tower != null) {
            add_tower_kernels(m.k, m.tower.file)
        }
        m.all_queries = (m.drafts > 0l && g_env_metal.attn_all > 0 && attn_all_layer_ok(HEAD, m.shape.heads / m.shape.kv_heads, 0u, 0u)
            && add_shared_walk(m.k, m.kept_as))
        if (m.all_queries) {
            m.all_queries_floor = attn_all_floor(m.k.dev, m.k.queue, m.kept_as)
        }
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
        log_slow_path("qwen35moe on metal", what)
    }
    m.gpu.wired = wire_buffers(m.k.dev, m.weights, m.arena, m.scratch)
    rope_rows(m.file, m.plan.ctx, m.cosines, m.sines)
    m.said = new Qwen35Text()
    m.said.said = unsafe(addr(m.file.words))
    m.book <- make_slots(m.plan, m.shape.vocab, false, OPENER)
    m.live |> resize(m.plan.streams)
    m.depths <- [for (_ in range64(m.plan.streams)); DraftDepth(worth = m.worth, next = m.drafts)]
    m.segs |> reserve(SEGMENTS)
    m.marks |> reserve(SEGMENTS * KEEP_INSIDE)
    m.turns |> reserve(KEEP_INSIDE + 1l)
    if (m.block_drafter != null) {
        m.block_drafter.seen |> resize(m.plan.streams + m.plan.extra_checkpoints)
    }
    settle_steps(*m)
    return m
}

def private open_file(path : string; how : LlmSettings; words : bool) : Qwen35File =>
    <- open_routed_to_draft(path, without_dflash(how), words) $(f) => refuse_qwen35moe_metal(f)

def private image_of(f : Qwen35File) : ImageKind {
    var kind = IMAGE
    kind.beside = f.beside
    return kind
}

def refuses_qwen35moe_metal(path : string; how : LlmSettings) : string {
    var inscope file <- open_file(path, how, false)
    let why = refuse_file(file, how)
    return why if (!empty(why))
    var inscope drafter <- open_dflash_metal(how, file.shape)
    return drafter.why if (!empty(drafter.why))
    var inscope tower <- open_tower_metal(how, file.shape)
    return tower.why
}

//! the images still to bake, or the model's where all of them stand; "" = the file is refused
def qwen35moe_metal_image(path : string; how : LlmSettings) : string {
    var inscope file <- open_file(path, how, false)
    return "" if (!empty(file.why))
    var inscope drafter <- open_dflash_metal(how, file.shape)
    var inscope tower <- open_tower_metal(how, file.shape)
    let own = image_path(path, image_of(file))
    var missing : array<string>
    if (!image_ready(file.weights, path, image_of(file))) {
        missing |> push(own)
    }
    if (empty(drafter.why) && !dflash_image_ready(drafter)) {
        missing |> push(dflash_image(drafter))
    }
    if (empty(tower.why) && !tower_image_ready(tower)) {
        missing |> push(tower_image(tower))
    }
    return empty(missing) ? own : join(missing, ", ")
}

def qwen35moe_metal_image_ready(path : string; how : LlmSettings) : bool {
    var inscope file <- open_file(path, how, false)
    return false if (!empty(file.why) || !image_ready(file.weights, path, image_of(file)))
    var inscope drafter <- open_dflash_metal(how, file.shape)
    var inscope tower <- open_tower_metal(how, file.shape)
    return empty(drafter.why) && dflash_image_ready(drafter) && empty(tower.why) && tower_image_ready(tower)
}

def bake_qwen35moe_metal(path : string; how : LlmSettings) : string {
    var inscope file <- open_file(path, how, false)
    let why = refuse_file(file, how)
    return why if (!empty(why))
    var inscope drafter <- open_dflash_metal(how, file.shape)
    return drafter.why if (!empty(drafter.why))
    var inscope tower <- open_tower_metal(how, file.shape)
    return tower.why if (!empty(tower.why))
    if (!image_ready(file.weights, path, image_of(file))) {
        let failed = bake_image(file.weights, path, image_of(file))
        return failed if (!empty(failed))
    }
    let failed = bake_dflash(drafter)
    return empty(failed) ? bake_tower(tower) : failed
}
