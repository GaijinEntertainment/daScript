options gen2
options _dasllama_internal = true

module qwen35_card shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gpu_kernels_common   // GkQknRopeArgs
require dasllama/dasllama_gpu_kernels_discrete   // TOK_META_BYTES
require dasllama/dasllama_gpu_math   // DN_MAX_DCONV
require dasllama/dasllama_gpu_planes
require dasllama/dasllama_gpu_tier   // the layout of a landing
require dasllama/dasllama_kv_dtype
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require dasllama_llm/dasllama_slots   // Draws
require qwen35/qwen35_dflash
require qwen35/qwen35_file
require qwen35/qwen35_tower   // a picture's rows in a prompt
require daslib/cmp
require daslib/fio
require daslib/linq
require daslib/math_boost   // round_up
require math

//! What the family's drivers for a card with memory of its own hold alike: the sizes of a pass, what a stream keeps and where a
//! deltanet's numbers lie, the plan, and what a file must be. No card is asked and nothing is launched.

let WINDOW = 1024l              //!< the rows of one prefill pass
let SEGMENTS = 8l               //!< the streams of one
let KEEP_INSIDE = 4l            //!< the checkpoints each of them leaves inside it
let STEP_ROWS = 16l             //!< the rows of one decode step; a round on CUDA has up to `PASS_ROWS` there
let HEAD = 256l                 //!< the one width of an attention head this family has
let STATE = 128l                //!< ... and of a deltanet's
let private DRAFTS = 3l         //!< the tokens a round drafts, where the settings do not say
let private DRAFTS_MOST = 7l    //!< ... and at most
let private LEAST_ODDS = 0.15   //!< a block drafter's drafts less likely than this to stand together are not scored
let OPENER = 16l                //!< the last tokens of a prompt its next turn may write otherwise: the reply's opener

//! one stream's rows in a prefill pass
struct Segment {
    slot : int64
    row0 : int64
    rows : int64
    start : int64                       //!< the position of its first row
    ends : bool                         //!< its last row ends the prompt: that row's logits are the answer
    save : int64 = -1l                  //!< the checkpoint to leave after its last row
    marks : range                       //!< the checkpoints to leave between its rows: these of the driver's `marks`
}

//! the pieces a head's keys are walked in by a step, each by a workgroup of its own
struct KeyPieces {
    count : int64
    tile : bool                         //!< by the prompt's kernel: one row over many keys, or a round's rows of a stream together
}

let TEAM = 4l                   //!< the most streams that draft together, but for CUDA's `WIDE_TEAM`: more take a plain step

//! a stream of a round: the token it feeds and the drafts behind it, scored in the rows from `row0` on
struct Drafting {
    ask : int64                         //!< its place in the call
    slot : int64
    at : int64                          //!< the position its token is fed at
    feed : int64
    n : int64                           //!< the tokens drafted
    row0 : int64
    kept : int64                        //!< its rows that stand
    guess_at : int64                    //!< its place in what a block drafter leaves for the host
    from : Draws
}

//! The streams of the asks `fed` names, each with as many tokens to draft as its reply, its context of `ctx` and its `depths` have room for,
//! shared out over `rows` rows, `drafts` at most. Empty = none has a use for one
def team_of(book : SlotBook; depths : array<DraftDepth>; ctx : int64; asks : array<DecodeAsk>; fed : array<int64>; rows, drafts : int64) : array<Drafting> {
    var team <- [for (i in fed); Drafting(ask = i, slot = held(book, asks[i].id), feed = asks[i].feed)]
    for (g in team) {
        let st & = unsafe(book.slots[g.slot])
        g.at = long_length(st.rows)
        if (g.at > 0l && st.s.constrain == null) {      // a constraint may take a draft and nothing after it: the draft is fed by then
            g.n = clamp(min(asks[g.ask].max_tokens, ctx - g.at) - 1l, 0l, depths[g.slot].next)
        }
    }
    share(team, rows, drafts)
    if (team[0].n == 0l) {
        team |> clear()
    }
    return <- team
}

//! The drafts the streams of a round wish for cut to its `rows` rows, one each in turn, `drafts` at most. Those with the most go first
def share(var team : array<Drafting>; rows, drafts : int64) {
    var left = rows - long_length(team)
    for (nth in range64(1l, drafts + 1l)) {
        for (g in team) {
            if (g.n >= nth && left > 0l) {
                left--
            } elif (g.n >= nth) {
                g.n = nth - 1l
            }
        }
    }
    sort(team) <| cmp_by(-_.n, _.ask)
    var row0 = 0l
    for (g in team) {
        g.row0 = row0
        row0 += g.n + 1l
    }
}

def rows_of(team : array<Drafting>) : int64 => team[length(team) - 1].row0 + team[length(team) - 1].n + 1l

//! the rows of the stream that has the most in a round
def most_rows(team : array<Drafting>) : int64 {
    var most = 0l
    for (g in team) {
        most = max(most, g.n + 1l)
    }
    return most
}

//! A head's drafts, one for every stream at a time: `blk` gets which, the first of the head's rows it takes and how many they are. A
//! stream that drafts nothing takes the first with the others: its row of the head's is what a later draft reads
def each_draft(team : array<Drafting>; blk : block<(nth, row, streams : int64) : void>) {
    var row = 0l
    for (nth in range64(team[0].n)) {
        var streams = 0l
        for (g in team) {
            streams += nth == 0l || g.n > nth ? 1l : 0l
        }
        invoke(blk, nth, row, streams)
        row += streams
    }
}

//! what tells one shape of step from another: a step of a shape is recorded once
def step_key(run : MulRun; draws : Draws; pieces : KeyPieces) : int64 =>
    ((run.rows * 1024l + pieces.count) * 2l + (pieces.tile ? 1l : 0l)) * 8l + int64(uint(draws))

//! ... and one shape of round: its drafts walk their keys as `one` says, the rows that score them as `all` does
def round_key(run : MulRun; draws : Draws; one, all : KeyPieces) : int64 => step_key(run, draws, all) * 2048l + one.count * 2l + (one.tile ? 1l : 0l)

//! the most tokens drafted at once for a file of this shape, 0 = there is no drafting
def drafts_of(s : Qwen35Shape; how : LlmSettings) : int64 => s.drafts ? min(how.drafts < 0l ? DRAFTS : how.drafts, DRAFTS_MOST) : 0l

let TOK_WORDS = TOK_META_BYTES / 4l     //!< the words that place a step's row

//! What the host hands a step: a row's place, its token, its rope, then what a row drawn from its largest logits asks for; in words.
//! A window's rows are handed over in the same memory. `rows` = the most of one decode pass
def top_asks_word(s : Qwen35Shape; rows : int64 = STEP_ROWS) : int64 => rows * (TOK_WORDS + 1l + s.rope)
def desk_in_bytes(s : Qwen35Shape; rows : int64 = STEP_ROWS) : int64 => max(WINDOW * (1l + s.rope), top_asks_word(s, rows) + rows * SEL_WORDS) * 4l

//! ... and what a step hands back: each row's best token, its logits, then its largest ones (`SelLanding`, four planes); in bytes
def top_byte(s : Qwen35Shape; plane : int64; rows : int64 = STEP_ROWS) : int64 => rows * (1l + s.vocab) * 4l + cls_sel_plane_off(plane, rows)
def desk_out_bytes(s : Qwen35Shape; rows : int64 = STEP_ROWS) : int64 => top_byte(s, SEL_PLANES, rows)

//! the floats of an attention's partial sums: a step's rows in up to `DA_NSPLIT_MAX` pieces each, or `tile_pieces` in all off the prompt's kernel
def part_floats(s : Qwen35Shape; tile_pieces : int64; rows : int64 = STEP_ROWS) : int64 => s.heads * max(DA_NSPLIT_MAX * rows, tile_pieces) * (HEAD + 2l)

//! the bytes of a token's K and V rows in one attention as halves, which a cache of blocks unpacks one stream's of at a time; 0 = the cache is halves
def shadow_token_bytes(s : Qwen35Shape; kv : KVDtype) : uint64 => kv_block_codec(kv) ? 2ul * row_bytes(s, KVDtype.f16) : 0ul

//! a deltanet's state in halves
def layer_state_bytes(s : Qwen35Shape) : uint64 => uint64(state_floats(s)) * 2ul

//! ... every deltanet's of one place, and their two images of the rows a convolution reaches back to
def state_bytes(s : Qwen35Shape; f : Qwen35File) : uint64 => uint64(layers_of(f, true)) * layer_state_bytes(s)
def history_bytes(s : Qwen35Shape; f : Qwen35File) : uint64 => uint64(layers_of(f, true)) * 2ul * uint64(history_floats(s)) * 4ul

let private MOST_VALUE_HEADS = 64l
let GATE_ROWS = 2l * WINDOW                                             //!< the rows a pass's gates have room for: a window's, or a round's of every deltanet
let DECAY_AT = 0u                                                       //!< its decay gates, a row of them a row
let WRITE_AT = uint(GATE_ROWS * MOST_VALUE_HEADS)                       //!< ... and its write gates
let private NUMBERS_AT = 2l * GATE_ROWS * MOST_VALUE_HEADS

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
    uint(history_start(s, f) + ((place * layers_of(f, true) + nth) * 2l + which) * history_floats(s))

//! where checkpoint `i` of `marks`, one of segment `g`, goes
def mark_place(p : MemPlan; g : Segment; marks : array<Mark>; i : int) : int64 => state_place(p, g.slot, marks[i].save)

//! `rows` rows of a window from row `row0` on kept for a next convolution, in the image that starts at float `to`: the last of them and, where they are few, the end of the
//! image at float `was`
def tail_args(s : Qwen35Shape; rows, row0 : int64; was, to : uint) : DnTailArgs =>
    DnTailArgs(cd = uint(conv_dim(s)), taps = uint(s.taps - 1l), row0 = uint(row0 + max(rows - s.taps + 1l, 0l)), hist_off = to, old_rows = uint(max(s.taps - 1l - rows, 0l)), old_off = was)

//! how the prompt's attention kernel takes `rows` rows of a step, `row` floats from one to the next, over the keys in `count` pieces
def tile_args(s : Qwen35Shape; rows, row, count : int64) : FaArgs =>
    FaArgs(rows = uint(rows), qd = uint(q_dim(s)), kvd = uint(kv_dim(s)), kv_mul = uint(s.heads / s.kv_heads), scale = 1.0 / sqrt(float(HEAD)), qstride = uint(row),
        qhs = uint(2l * HEAD), nsplit = uint(count))

//! how an attention's Q and K rows are normed and roped, `qrow` and `kvrow` floats from a row to the next
def rope_args(s : Qwen35Shape; q_norm, k_norm : uint; kvrow, qrow : int64) : GkQknRopeArgs =>
    GkQknRopeArgs(qd = uint(2l * q_dim(s)), kvd = uint(kv_dim(s)), hs = uint(HEAD), half = uint(s.rope / 2l), neox = 1u, nh = uint(s.heads), qwoff = q_norm, kwoff = k_norm,
        eps = s.eps, qstride = uint(2l * HEAD), rowwg = uint(s.heads + s.kv_heads), kvrow = uint(kvrow), qrow = uint(qrow), cosrow = uint(s.rope))

//! ... of the keys alone, `kvrow` floats from a row to the next
def key_rope_args(s : Qwen35Shape; q_norm, k_norm : uint; kvrow : int64) : GkQknRopeArgs {
    var pc = rope_args(s, q_norm, k_norm, kvrow, kvrow)
    pc.nh = 0u
    pc.rowwg = uint(s.kv_heads)
    return pc
}

//! a tq4 store's numbers: the K and V rows, and `nqh` heads a row of the Q rows, `qrow` floats from one to the next, each head's gate past it
def turn_args(s : Qwen35Shape; nqh : uint; qrow : int64; pos0 : int64 = 0l) : KvTqStoreArgs =>
    KvTqStoreArgs(kvd = uint(kv_dim(s)), hs = uint(HEAD), pos0 = uint(pos0), nqh = nqh, nkh = uint(s.kv_heads), qrow = uint(qrow), qstride = uint(2l * HEAD), inv_sqrt_hs = 1.0 / sqrt(float(HEAD)))

//! ... and those that turn its attention's rows back
def unturn_args(s : Qwen35Shape; qrow : int64) : KvTqUnrotArgs =>
    KvTqUnrotArgs(hs = uint(HEAD), nh = uint(s.heads), orow = uint(q_dim(s)), qrow = uint(qrow), qstride = uint(2l * HEAD), inv_sqrt_hs = 1.0 / sqrt(float(HEAD)))

//! the layers that keep K/V rows, the drafting head's among them where it drafts
def attentions_of(f : Qwen35File; headed : bool) : int64 => layers_of(f, false) + (headed ? 1l : 0l)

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

//! what keeps a card's driver from running a block drafter it can read
def refuse_dflash_card(f : DflashFile; home : string; unit : int64 = 1l) : string {
    let s & = unsafe(f.shape)
    if (s.head > int64(GK_DFLASH_HS) || s.head % 4l != 0l) return "a head of {s.head} values: multiples of 4 up to {int(GK_DFLASH_HS)} are served"
    if (s.rows > STEP_ROWS) return "a block of {s.rows} rows: up to {STEP_ROWS} are served"
    if (s.window < s.rows || s.window + s.rows > int64(GK_DFLASH_ATTN_KEYS)) return "a window of {s.window} positions and a block of {s.rows} rows: a window no shorter than its block, and up to {int(GK_DFLASH_ATTN_KEYS)} keys in both, are served"
    if (s.top > int64(GK_DFLASH_SEL_K) || !kq_walk_fits(s.rank, s.top)) return "a selector of {s.top} candidates and {s.rank} values: up to {GK_DFLASH_SEL_K} candidates and {KQ_WALK_PRODS} values in them all are served"
    for (book in [f.before, f.after]) {
        let blocks = kq_elems(f.weights.planes[book].fmt)
        if (s.rank % blocks != 0l) return "a selector's table in rows of {s.rank} values: whole blocks of {blocks} are served"
    }
    return refuse_dev_planes(f.weights, home, unit)
}

//! the DFlash file the settings name, for `trunk`; `why` = what keeps it from drafting there. With none named, or no drafts wanted, `path` is empty
def open_dflash_card(how : LlmSettings; trunk : Qwen35Shape; home : string; unit : int64 = 1l) : DflashFile {
    var f : DflashFile
    return <- f if (how.drafts == 0l || !is_dflash(how.drafter))
    f <- open_dflash(how.drafter, trunk)
    if (empty(f.why)) {
        let why = refuse_dflash_card(f, home, unit)
        f.why = empty(why) ? "" : "{base_name(how.drafter)}: {why}"
    }
    return <- f
}

//! why a file of `open_to_draft` cannot be served as the settings ask; "" = it can
def refuse_opened(f : Qwen35File; how : LlmSettings) : string => empty(f.why) ? refuse_headless(f, without_dflash(how)) : f.why

//! `bytes` of weights on a card with `room` for a model; "" = there may be room for the streams beside them
def refuse_weights(bytes, room : uint64) : string =>
    bytes < room ? "" : "the weights take {int64(bytes >> 20ul)} MB, and the card has {int64(room >> 20ul)} MB to give"

//! ... asked ahead of the bake, which writes as many to the disk, with the `beside` bytes of a tower and a block drafter; `blocks` = there
//! is one, which drafts in the head's place
def refuse_unbaked(var f : Qwen35File; how : LlmSettings; blocks : bool; beside, slab, room : uint64) : string {
    if (f.shape.drafts && (blocks || drafts_of(f.shape, how) == 0l)) {
        drop_head(f)
    }
    return refuse_weights(dev_image_bytes(f.weights, slab) + beside, room)
}

//! The rows of a prefill pass a block drafter keeps: one run a segment at the most, packed one after another on their way into the rings.
//! Each stream's `seen` goes on to its segment
def runs_to_keep(segs : array<Segment>; book : SlotBook; var seen : array<DflashSeen>; s : DflashShape) : array<DflashRows> {
    var runs : array<DflashRows>
    runs |> reserve(length(segs))
    var row = 0l
    for (g in segs) {
        go_on(seen[g.slot], g.start, s.window)      // even where no row is kept: the ring's rows of an earlier conversation count no more
        let rows = rows_in_reach(s, long_length(book.slots[g.slot].ask.prompt), g.start, g.rows)
        if (rows > 0l) {
            let skip = g.rows - rows
            runs |> push(DflashRows(slot = g.slot, row0 = row, rows = rows, pos = g.start + skip, from = g.row0 + skip))
            row += rows
        }
    }
    return <- runs
}

//! How many of a block drafter's `n` drafts a round scores: always the first, then each next one while the product of `sure`, the
//! drafter's own word on each, is at least `LEAST_ODDS`
def drafts_to_score(sure : float[int(STEP_ROWS)]; n : int64) : int64 {
    var odds = sure[0]
    for (r in range64(1l, n)) {
        odds *= sure[r]
        return r if (odds < LEAST_ODDS)
    }
    return n
}

//! the plan of a card with `free` bytes ahead of the weights, `fixed` of them the weights, the scratch and the numbers. A file `headed`,
//! drafting by its own head, has rows for it as for an attention, and a place the model's last row; a block drafter has a `ring` of so
//! many bytes a stream, and beside each state of the extra cache. `round_states` more states are what a round reads; a card that `unpacks`
//! has one stream's rows of an attention as halves beside a cache of blocks; one that loads keys `fragment` rows at a time has contexts of
//! whole fragments, since past a slot's end lie the next one's rows
def plan_card(f : Qwen35File; how : LlmSettings; free, fixed : uint64; headed : bool = false; ring : uint64 = 0ul; round_states : int64 = 0l; unpacks : bool = false;
              fragment : int64 = 1l) : MemPlan {
    let s & = unsafe(f.shape)
    let most = s.max_ctx / fragment * fragment
    var ask = mem_ask(how)
    let typed = ask.ctx != AUTO && ask.ctx <= s.max_ctx
    ask.ctx = typed ? min(round_up(ask.ctx, fragment), most) : ask.ctx
    let stands = state_bytes(s, f) + history_bytes(s, f)
    let place = stands + (headed ? uint64(s.dim) * 4ul : 0ul)
    let host_free = available_memory()      // 0 = the system does not say; a quarter stays the system's and the other programs'
    var plan = plan_memory(
        MemCosts(max_ctx = ask.ctx > most ? s.max_ctx : most, token = 2ul * uint64(attentions_of(f, headed)) * row_bytes(s, kept_as(how)), gpu_token = unpacks ? shadow_token_bytes(s, kept_as(how)) : 0ul, stream = place + ring, checkpoint = place, beside = ring, gpu_fixed = fixed + uint64(round_states) * stands),
        ask,
        MemBox(gpu = free, host = host_free == 0ul ? 0xFFFFFFFFFFFFFFFFul : host_free / 4ul * 3ul, spared = true))
    // a step's kernel counts the streams' states in 32 bits, and one that keeps rows for the next convolution all places' rows
    let places = uint64(own_places(plan) + round_states)
    if (empty(plan.why) && max(uint64(plan.streams) * state_bytes(s, f) / 2ul, uint64(history_start(s, f)) + places * history_bytes(s, f) / 4ul) >> 32ul != 0ul) {
        plan.why = "{places} states are more than a step's kernel reaches"
    }
    return plan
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

//! the rope's rows of rows `at .. at + rows` of a prompt, its pictures' own among them, to `to`; `cossin` is `rope_table`'s
def prompt_rope(var to : float?; cossin : array<float>; rope : int64; spans : array<MediaSpan>; at, rows : int64) {
    let half = rope / 2l
    each_run(spans, at, rows) $(span, row, n) {
        unsafe {
            var into = to + (row - at) * rope
            if (span < 0l) {
                memcpy(into, addr(cossin[text_place(spans, row) * rope]), n * rope * 4l)
                return
            }
            let place = text_place(spans, spans[span].at)
            for (i in range64(n)) {
                picture_rope(into + i * rope, into + i * rope + half, addr(cossin[0]), addr(cossin[half]), rope, half, place, spans[span].grid, row + i - spans[span].at)
            }
        }
    }
}
