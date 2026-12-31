options gen2
options _dasllama_internal = true

module qwen35_cuda shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_chat_template
require dasllama/dasllama_box_runtime   // nolint:STYLE030,LINT019 - [init]-only: the box's file of races, which the profile reads and a load keeps its own in
require dasllama/dasllama_common   // the box profile
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_mul
require dasllama/dasllama_cuda_weight_image
require dasllama/dasllama_gpu_knee   // the attention's raced split
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gpu_tier   // the layout of a landing
require dasllama/dasllama_kqformat
require dasllama/dasllama_kv_codec   // tq4_fill_signs
require dasllama/dasllama_kv_dtype
require dasllama/dasllama_prefix   // context_weights_mark
require dasllama/dasllama_sampler
require dasllama_llm/dasllama_context_file
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require dasllama_llm/dasllama_slots
require qwen35/qwen35_card
require qwen35/qwen35_dflash_cuda
require qwen35/qwen35_file
require qwen35/qwen35_tower_cuda
require daslib/fio
require daslib/strings_boost   // join
require math

//! Qwen3.5 on an NVIDIA card. Every weight, every stream's K/V rows, deltanet states and checkpoints, and every scratch byte is on
//! the card and allocated at load. Launches go to one queue and run in the order they are made, but for a round's deltanets, which have
//! one for each stream (`on_own_queues`). A prompt goes in windows, several streams side by side; a decode call steps up to `PASS_ROWS`
//! streams through the layers together, as one captured graph. A state is stepped where it lies, so a stream has one, and starts only
//! where a state was left: after its last row, or at a checkpoint. A few streams take rounds where the file has a drafting head, or a
//! DFlash file drafts in its place: tokens are drafted, then scored in one step that leaves the states as they were, and the rows up to
//! the last draft that stood are then scanned again into them.

let private IMAGE = ImageKind(family = "qwen35", home = "cuda", version = 1ul)  //!< the version goes up with the order the planes are taken in
let private WHOLE_KEYS = 512l           //! a step over fewer keys than these walks them in one piece a head
let private ROUND_PIECES_MOST = 64l     //! the pieces the prompt's kernel walks a round's keys in, a head
let private ROUND_ROWS = 8l             //! the rows a round scores for each of its streams, and for them all where it cannot be wide
let private PASS_ROWS = 4l * ROUND_ROWS //! the most rows of a decode pass: a wide round's, or a step's of more than `STEP_ROWS` streams
let private BLOCK_ROWS = 64l            //! the most rows of the blocks drafted side by side: a step's kernels take no more
let private WIDE_TEAM = 2l * TEAM       //! the most streams that draft together where rounds are wide
let private WORTH = 0.25                //! a draft that stands less often than this costs a round more than it gives

struct private LayerMuls {
    deltanet : bool
    nth : int64
    f32_gates : uint64                  //! the two gates' weights where the file has them as floats, one after the other; 0 = `gates` multiplies them
    ins : CudMul = CudMul()             //! an attention's q, k and v; a deltanet's rows, then its output gate
    gates : CudMul = CudMul()           //! a deltanet's decay and write gates
    out : CudMul = CudMul()
    gated : CudMul = CudMul()
    down : CudMul = CudMul()
    attn_norm : uint64
    ffn_norm : uint64
    head_norms : uint64                 //! the queries' and the keys' off one address, each `q_norm` and `k_norm` floats in
    q_norm : uint
    k_norm : uint
    decay_first : bool                  //! of the two gates in the file
    own : DeltaNumbers                  //! floats into `floats`
}

//! the scratch of a pass, of a window's rows or of a step's
struct private PassSpans {
    cossin : uint64
    x : uint64
    y : uint64
    normed : CudX = CudX()
    rows_in : uint64                    //! an attention's q, k and v; a deltanet's convolution's rows and its output gate
    keys : uint64                       //! a window's: its k rows, then its v rows; a step's, normed and roped, where the cache keeps blocks
    conv : uint64                       //! ... a deltanet's rows past their convolution; a round has every deltanet's at once, here and in `rows_in`
    chunks : uint64                     //! ... and what its scan knows of sixteen rows at once
    att : CudX = CudX()                 //! what the output weights read
    gate : uint64
    up : uint64
    hidden : CudX = CudX()
    pairs : CudX = CudX()               //! what the drafting head's layer starts from: a token's row and the model's before it, side by side
    head_cossin : uint64                //! ... and its rope: it stands a position behind the model's
}

//! what a step's launches read and leave beside the layers' rows
struct private StepSpans {
    tok : uint64
    parts : uint64                      //! the attention's partial sums, and past them its counters, which stand at zero between launches
    logits : uint64
    slice_max : uint64
    slice_id : uint64
    pick : uint64
    lasts : uint64                      //! the model's normed row before each of the step's rows, then those rows' own
    head_tok : uint64                   //! where the drafting head's rows stand
    ids : uint64                        //! a round's tokens where the head drafts them: the one fed, then its drafts
}

class Qwen35Cuda : LlmModel {
    file : Qwen35File = Qwen35File()
    shape : Qwen35Shape
    k : CudKit = CudKit()
    @do_not_delete s : void?
    plan : MemPlan
    said : Qwen35Text?
    book : SlotBook = SlotBook()
    layers : array<LayerMuls>           //! the model's, then the drafting head's own
    table_in : DevPlane
    table_out : CudMul = CudMul()
    out_norm : uint64
    drafts : int64                      //! the most tokens drafted at once, 0 = there is no drafting
    depths : array<DraftDepth>          //! ... in each slot's next round
    head : bool                         //! the file's own drafting head drafts them
    block_drafter : Qwen35DflashCuda?   //! ... or a DFlash file does; null = none
    tower : Qwen35TowerCuda?            //! what makes a picture into rows; null = the model takes none
    shown : int64                       //! the first prompt entry of the picture whose rows `tower.made` has; 0 = none
    seen : uint64                       //! a window's rows that are pictures', each where the window has it
    seen_at : array<range64>            //! ... which those are
    likely : CudMul = CudMul()          //! the rows of the output table a draft is picked from, the head's or a block drafter's: the lowest ids alone
    attentions : int64                  //! the layers with K/V rows, the head's among them where it drafts
    join : CudMul = CudMul()            //! the head's: a token's row and the model's before it into one
    head_kv : CudMul = CudMul()         //! ... its layer's keys and values alone
    token_norm : uint64
    row_norm : uint64
    head_norm : uint64
    weights : uint64
    kept_as : KVDtype = KVDtype.f16          //! what the K/V rows are kept as, the extra cache's too
    rows_at : uint64                    //! the K/V rows: a slot's K planes, its V planes, slot after slot
    shadow : uint64                     //! where they are blocks: one attention's rows of one stream as halves, K then V, for the prompt's kernel; 0 = it reads them where they lie
    signs : uint64                      //! ... and tq4's: the signs of its rotation
    states : uint64                     //! a place a state, in halves: the slots' own, their checkpoints, then the one a lone round reads
    lasts : uint64                      //! the model's last row, normed, for each slot and checkpoint: what the next draft is made from
    floats : uint64                     //! the deltanets' own numbers, a pass's two gates (in a round every deltanet's), then two images of the rows a convolution reaches back to for each place of `states`
    extra : uint64                      //! the extra cache, on the card or in main memory: its rows as a slot of its own context has them, then its states, each with all that goes with it (`extra_at`)
    extra_mem : CudMapped               //! ... the main memory
    scratch : uint64
    history_at : int64                  //! floats into `floats`
    image : array<int64>                //! which of its two images stands, a place each: a step reads one and writes the other
    w : PassSpans = PassSpans()
    d : PassSpans = PassSpans()
    e : StepSpans
    muls : uint64
    desk_in : CudMapped
    desk_out : CudMapped
    cossin : array<float>               //! the rope's rows, a position each: its cosines, then its sines
    segs : array<Segment>
    marks : array<Mark>                 //! the checkpoints left on the way through their rows
    ends_team : array<Drafting>         //! the streams whose short ends go as one step's rows, and the states each leaves
    ends_saves : array<tuple<slot : int64; save : int64>>
    steps : table<int64; void?>         //! the graphs captured of them
    rounds : table<int64; void?>
    sides : int                         //! the card's queues beside `s` that a round's streams go on; 0 on Windows, where they cost more than they save
    far_ok : bool                       //! there is a kernel for one row over many keys
    wide_steps : bool                   //! ... and for a step of `PASS_ROWS` rows of every format, where several streams may draft
    pass_rows : int64 = STEP_ROWS       //! the rows of a decode pass the scratch and the desk have room for, and the streams of a window
    pass_pieces : int64 = FA_DEC_SPLIT_MAX  //! ... and the pieces their keys are walked in, a head, all together
    round_room : int64 = STEP_ROWS      //! the rows of the window's scratch a round has for each deltanet

    def override const info : LlmInfo =>
        LlmInfo(family = "qwen35", home = "cuda", ctx = plan.ctx, max_streams = plan.streams, prefill_cap = WINDOW, prefill_joint = true, cuts_media = true, picks_top = true, keeps_unclosed = true, shares_filed = true,
            dim = shape.dim, chunk = WINDOW, chunk_idle = WINDOW, speculates = drafts > 0l, keep_inside = KEEP_INSIDE)
    def override const text : LlmText const? => said
    def override const stats : LlmStats => LlmStats(kv_bytes = int64(plan.streams_bytes + plan.extra_bytes), cache_pages = held_pages(book.extra), on_card = true,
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
        cud_bind()
        var inscope start <- begin_stream(book, ask)
        if (start.answer.state == BeginState.ok) {
            drop_cached_pixels(book.slots[start.slot].ask.spans, start.from.rows)
            take_opening(start)
        }
        return start.answer
    }

    //! What the slot had goes to the extra cache, then the opening's rows and the state after them into the slot; an empty opening
    //! starts from nothing. The copies are sent, not waited for: what reads them is sent behind them
    def take_opening(o : Start) {
        for (r in o.away.rows) {
            copy_rows(o.slot, r.slot_row, -1l, r.cache_row, r.rows)
        }
        for (m in o.away.states) {
            copy_state(state_place(plan, o.slot, m.save), state_place(plan, -1l, m.place))
            if (block_drafter != null) {
                copy_ring(o.slot, ring_place(plan, -1l, m.place), m.at)
            }
        }
        if (o.from.rows == 0l) {
            sent(cuda_memset_d8(states + uint64(o.slot) * state_bytes(shape, file), 0u8, state_bytes(shape, file), s))
            sent(cuda_memset_d8(history(o.slot), 0u8, history_bytes(shape, file), s))
            if (block_drafter != null) {
                block_drafter.seen[o.slot] = DflashSeen()
            }
            if (head) {
                sent(cuda_memset_d8(last_at(o.slot), 0u8, uint64(shape.dim) * 4ul, s))
            }
            return
        }
        let in_place = o.slot == o.from.slot
        return if (in_place && o.from.save < 0l)
        let stands = state_place(plan, o.from.slot, o.from.save)
        for (r in o.back) {
            copy_rows(-1l, r.cache_row, o.slot, r.slot_row, r.rows)
        }
        if (o.from.slot >= 0l && !in_place) {
            copy_rows(o.from.slot, 0l, o.slot, 0l, o.from.rows)
        }
        if (block_drafter != null) {
            copy_ring(ring_place(plan, o.from.slot, o.from.save), o.slot, o.from.rows)
        }
        if (o.save >= 0l) {
            copy_state(stands, state_place(plan, o.slot, o.save))
        }
        copy_state(stands, o.slot)
    }

    //! the block drafter's rows for whoever goes on from row `at`; `from` and `to` are places (`ring_place`)
    def copy_ring(from, to, at : int64) {
        let has = seen_from(block_drafter.seen[from], at, block_drafter.shape.window)
        block_drafter.seen[to] = has
        if (from != to && has.lo < has.to) {
            sent(cuda_memcpy_dtod(ring_at(to), ring_at(from), dflash_ring_bytes(block_drafter.shape), s))
        }
    }

    def const ring_at(place : int64) : uint64 =>
        place < plan.streams ? block_drafter.keys_at(place, 0l) : extra_at(place - plan.streams, extra_last_at() + (head ? uint64(shape.dim) * 4ul : 0ul))

    //! The places run: the slots' own states, their checkpoints, the extra cache's, the copy a lone round reads. `states` and `floats` have
    //! none of the extra cache's, so there the copy comes right after the checkpoints (`own_index`)
    def const own_places : int64 => own_places(plan)
    def const in_extra(place : int64) : bool => place >= own_places() && place < state_places(plan)
    def const own_index(place : int64) : int64 => min(place, own_places())

    //! byte `at` of state `nth` of the extra cache: the state, both images of its history, the model's last row, the drafter's ring
    def const extra_at(nth : int64; at : uint64) : uint64 => extra + uint64(plan.extra_tokens) * 2ul * uint64(attentions) * row_bytes(shape, kept_as) + uint64(nth) * extra_state_bytes() + at

    def const extra_last_at : uint64 => state_bytes(shape, file) + history_bytes(shape, file)
    def const extra_state_bytes : uint64 =>
        extra_last_at() + (head ? uint64(shape.dim) * 4ul : 0ul) + (block_drafter == null ? 0ul : dflash_ring_bytes(block_drafter.shape))

    def copy_state(from, to : int64) {
        sent(cuda_memcpy_dtod(state_at(to, 0l), state_at(from, 0l), state_bytes(shape, file), s))
        sent(cuda_memcpy_dtod(history(to), history(from), history_bytes(shape, file), s))
        image[to] = image[from]
        if (head) {
            copy_last(last_at(from), last_at(to))
        }
    }

    //! the state of `slot` to where a round reads it: a graph is captured with its addresses, and a round's are the same for every slot
    def lend_state(slot : int64) {
        let place = state_places(plan)
        sent(cuda_memcpy_dtod(state_at(place, 0l), state_at(slot, 0l), state_bytes(shape, file), s))
        // two images a deltanet, side by side: copied from the first one's standing image on, every deltanet's lands on image 0 there,
        // the one a round reads
        let was = history_float(shape, file, slot, 0l, image[slot])
        sent(cuda_memcpy_dtod(history(place), floats + uint64(was) * 4ul, history_bytes(shape, file) - uint64(image[slot] * history_floats(shape)) * 4ul, s))
    }

    //! the model's last row of a place; `step_last` = the one row `r` of a step or a round reads, then leaves
    def const last_at(place : int64) : uint64 => in_extra(place) ? extra_at(place - own_places(), extra_last_at()) : lasts + uint64(place * shape.dim) * 4ul
    def const step_last(r : int64) : uint64 => e.lasts + uint64(r * shape.dim) * 4ul

    def copy_last(from, to : uint64) {
        sent(cuda_memcpy_dtod(to, from, uint64(shape.dim) * 4ul, s))
    }

    //! `rows` rows of every attention layer from one slot to another; slot -1 is the extra cache, laid out as a slot of its own context
    def copy_rows(from, from_row, to, to_row, rows : int64) {
        for (nth in range64(2l * attentions)) {
            sent(cuda_memcpy_dtod(row_at(to, nth, to_row), row_at(from, nth, from_row), uint64(rows) * row_bytes(shape, kept_as), s))
        }
    }

    //! row `row` of a slot's plane `nth`: the attentions' keys, then their values
    def const row_at(slot, nth, row : int64) : uint64 =>
        (slot < 0l ? extra : rows_at + uint64(slot) * slot_bytes()) + uint64(nth * (slot < 0l ? plan.extra_tokens : plan.ctx) + row) * row_bytes(shape, kept_as)

    def const plane(i : int) : DevPlane => cud_plane_at(file.weights, weights, i)
    def const norm(i : int) : uint64 => cud_norm_at(file.weights, weights, i)

    def const slot_bytes : uint64 => 2ul * uint64(attentions) * uint64(plan.ctx) * row_bytes(shape, kept_as)
    //! where a slot's rows start, in what a step's kernels count them in: values, or blocks
    def const region_of(slot : int64) : uint64 => uint64(slot) * slot_bytes() / uint64(kv_unit_bytes(kept_as))

    def const history(place : int64) : uint64 =>
        in_extra(place) ? extra_at(place - own_places(), state_bytes(shape, file)) : floats + uint64(history_at) * 4ul + uint64(own_index(place)) * history_bytes(shape, file)

    def override end(id : int64; how : StreamEnd) : void {
        end_stream(book, id, how)
    }

    def override drop_all : void {
        end_all(book)
    }

    // ===== a layer =====

    //! the forms of its normed rows layer `l` reads
    def const forms_in(l : int64; run : MulRun) : CudForms {
        let y & = unsafe(layers[l])
        var forms = mul_forms(k, y.ins, run)
        if (y.f32_gates != 0ul) {
            forms |= run.step ? CudForms.floats : CudForms.half
        } elif (y.deltanet) {
            forms |= mul_forms(k, y.gates, run)
        }
        return forms
    }

    //! the rows of `p.att` through layer `l`'s output weights and its feed-forward, each onto x; x's norm under `norm` lands in `forms`
    def rest(l : int64; p : PassSpans; run : MulRun; norm : uint64; forms : CudForms) {
        let y & = unsafe(layers[l])
        run_mul_onto(s, k, y.out, run, p.att, p.y, p.x, y.ffn_norm, shape.eps, mul_forms(k, y.gated, run), p.normed, muls)
        let hidden = mul_forms(k, y.down, run)
        run_gated(s, k, y.gated, ACT_SILU, run, p.normed, p.gate, p.up, hidden, p.hidden, muls)
        run_mul_onto(s, k, y.down, run, p.hidden, p.y, p.x, norm, shape.eps, forms, p.normed, muls)
    }

    //! a deltanet's decay and write gates off its normed rows, into `floats`, `past` floats into each one's plane
    def gates(l : int64; p : PassSpans; run : MulRun; past : int64 = 0l) {
        let y & = unsafe(layers[l])
        let nvh = uint(shape.value_heads)
        let decay = int64(DECAY_AT) + past
        let write = int64(WRITE_AT) + past
        let first = uint(y.decay_first ? decay : write)
        let second = uint(y.decay_first ? write : decay)
        if (y.f32_gates == 0ul) {
            run_mul(s, k, y.gates, run, p.normed, [CudY(at = floats + uint64(decay) * 4ul, stride = shape.value_heads),
                CudY(at = floats + uint64(write) * 4ul, stride = shape.value_heads)], muls)
        } elif (run.step) {
            cud_router_enc_cols(false, s, fixed_array(y.f32_gates, p.normed.floats, floats, floats),
                GkRouterArgs(ne = 2u * nvh, dim = uint(shape.dim), obase = first, ne_split = nvh, obase_split = second, ncols = uint(run.rows)), 2l * shape.value_heads)
        } else {
            enc_dn_ba_cls(s, fixed_array(y.f32_gates, p.normed.half, floats),
                DnBaArgs(npos = uint(run.rows), dim = uint(shape.dim), nvh = nvh, xstride = uint(shape.dim), obase_b = first, obase_g = second, ostride = nvh),
                dn_ba_wgs(run.rows, shape.value_heads))
        }
    }

    // ===== a finished conversation in a file =====

    //! the bytes of a state's history in a file: of its two images the one that stands
    def const standing_bytes : int64 => layers_of(file, true) * history_floats(shape) * 4l

    def const context_cut : ContextCut => ContextCut(mark = context_weights_mark(f32_at(file.weights, file.out_norm), shape.dim) ^ int64(hash("qwen35 cuda")), kept_as = kept_as,
        drafter = block_drafter != null ? context_weights_mark(f32_at(block_drafter.file.weights, block_drafter.file.join_norm), shape.dim) : head ? context_weights_mark(f32_at(file.weights, file.drafter.row_norm), shape.dim) : 0l,
        planes = 2l * attentions, row_bytes = int64(row_bytes(shape, kept_as)), state_bytes = int64(state_bytes(shape, file)) + standing_bytes() + (head ? shape.dim * 4l : 0l),
        ring_row_bytes = block_drafter == null ? 0l : block_drafter->ring_row_bytes(), ring_rows = block_drafter == null ? 0l : block_drafter.shape.window)

    //! where a conversation of slot `slot` lies on the card, in the order a file has it
    def each_part(slot : int64; talk : KeptContext; blk : block<(at : uint64; bytes : int64) : void>) {
        for (nth in range64(2l * attentions)) {
            invoke(blk, row_at(slot, nth, 0l), long_length(talk.rows) * int64(row_bytes(shape, kept_as)))
        }
        if (talk.ring_lo < talk.ring_to) {
            block_drafter->each_kept(slot, talk.ring_lo, talk.ring_to, blk)
        }
        for (one in talk.states) {
            let place = state_place(plan, slot, one.save)
            invoke(blk, state_at(place, 0l), int64(state_bytes(shape, file)))
            for (nth in range64(layers_of(file, true))) {
                invoke(blk, floats + uint64(history_float(shape, file, place, nth, image[place])) * 4ul, history_floats(shape) * 4l)
            }
            if (head) {
                invoke(blk, last_at(place), shape.dim * 4l)
            }
        }
    }

    //! `bytes` bytes at `at` a desk's worth at a time
    def const each_piece(at : uint64; bytes : int64; blk : block<(piece : uint64; n : int64) : void>) {
        let most = desk_out_bytes(shape, pass_rows)
        for (nth in range64((bytes + most - 1l) / most)) {
            invoke(blk, at + uint64(nth * most), min(bytes - nth * most, most))
        }
    }

    //! The drafting head's rows of a conversation's last token are none of its own, for want of the token after it: an earlier conversation's
    //! may lie there, or what a round made of a neighbour's token. No file is to have them, and the next turn writes them
    def clear_last_head_rows(slot, rows : int64) {
        return if (!head)
        for (nth in [attentions - 1l, 2l * attentions - 1l]) {
            sent(cuda_memset_d8(row_at(slot, nth, rows - 1l), 0u8, row_bytes(shape, kept_as), s))
        }
    }

    def override context_save(path : string) : ContextFile {
        cud_bind()
        let slot = kept_last(book)
        if (slot < 0l) return <- ContextFile(why = "no finished conversation is kept")
        var inscope talk <- kept_context(book, slot)
        if (block_drafter != null) {
            let has = seen_from(block_drafter.seen[slot], long_length(talk.rows), block_drafter.shape.window)
            talk.ring_lo = has.lo
            talk.ring_to = has.to
        }
        clear_last_head_rows(slot, long_length(talk.rows))
        let cut = context_cut()
        var out = ContextFile(tokens = long_length(talk.rows))
        fopen(path, "wb") $(f) {
            if (f == null) {
                out.why = "'{path}' does not open for writing"
                return
            }
            out.bytes = write_context_header(f, cut, talk)
            each_part(slot, talk) $(at, bytes) {
                each_piece(at, bytes) $(piece, n) {
                    sent(cuda_memcpy_dtoh(desk_out.host, piece, uint64(n), s))
                    await_card()
                    out.bytes += write_bytes(f, desk_out.host, n)
                }
            }
            if (out.bytes != context_bytes(cut, talk)) {
                out.why = "'{path}' took {out.bytes} of {context_bytes(cut, talk)} bytes: the disk is full, or the write failed"
            }
        }
        return <- out
    }

    def override context_restore(path : string) : ContextFile {
        cud_bind()
        var out = ContextFile()
        fopen(path, "rb") $(f) {
            if (f == null) {
                out.why = "'{path}' does not open"
                return
            }
            var inscope talk : KeptContext
            out.why = read_context_header(f, path, context_cut(), plan.ctx, shape.vocab, talk)
            return if (!empty(out.why))
            out.tokens = long_length(talk.rows)
            out.bytes = int64(stat(path).size)
            talk.states |> resize(min(long_length(talk.states), plan.checkpoints + 1l))
            var inscope start <- make_room(book)
            out.why = start.answer.why
            return if (!empty(out.why))
            take_opening(start)
            var left = 0l
            each_part(start.slot, talk) $(at, bytes) {
                each_piece(at, bytes) $(piece, n) {
                    left += n - read_bytes(f, desk_out.host, n)
                    sent(cuda_memcpy_htod(piece, desk_out.host, uint64(n), s))
                    await_card()
                }
            }
            if (left != 0l) {
                out.why = "'{path}' does not read to its end"
                return
            }
            if (block_drafter != null) {
                block_drafter.seen[start.slot] = DflashSeen(lo = talk.ring_lo, to = talk.ring_to)
            }
            put_back(book, start.slot, talk)
        }
        return <- out
    }

    // ===== prefill =====

    def override prefill(asks : array<PrefillAsk>) : void {
        cud_bind()
        if (fits_a_step(asks)) {
            feed_rows(asks)
            return
        }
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
                segs |> push(Segment(slot = slot, row0 = used, rows = n, start = start, ends = start + n == long_length(st.ask.prompt), save = save, marks = range(mark0, length(marks))))
                left -= n
                used += n
                if (used == WINDOW || long_length(segs) == pass_rows) {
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

    //! The short end of a prompt goes as the rows of one decode step, which reads the weights once and no padding. Not where tokens are
    //! drafted, which reads a window's rows, nor over a picture, nor with a checkpoint inside
    def const fits_a_step(asks : array<PrefillAsk>) : bool {
        return false if (drafts > 0l || layers_of(file, true) * STEP_ROWS > WINDOW)
        var rows = 0l
        for (a in asks) {
            rows += a.rows
            return false if (rows > STEP_ROWS)
            let st & = unsafe(book.slots[held(book, a.id)])
            let start = long_length(st.rows)
            for (keep in a.keep_at) {
                return false if (keep.at > start && keep.at < start + a.rows)
            }
            for (i in range64(start, start + a.rows)) {
                return false if (st.ask.prompt[i] < 0l)
            }
        }
        return rows > 0l
    }

    def feed_rows(asks : array<PrefillAsk>) {
        ends_team |> clear()
        ends_saves |> clear()
        var rows, keys = 0l
        var ends = false
        for (a in asks) {
            continue if (a.rows == 0l)
            let slot = held(book, a.id)
            var st & = unsafe(book.slots[slot])
            let at = long_length(st.rows)
            let save = feed_prompt(st, a.rows, a.keep_at)
            if (save >= 0l) {
                ends_saves |> push((slot = slot, save = save))
            }
            for (r in range64(a.rows)) {
                row_in(rows + r, slot, at + r, st.rows[at + r])
            }
            ends_team |> push(Drafting(slot = slot, at = at, n = a.rows - 1l, row0 = rows, kept = a.rows))
            rows += a.rows
            keys = max(keys, at + a.rows)
            ends ||= at + a.rows == long_length(st.ask.prompt)
        }
        seen_at |> clear()
        let run = step_rows(rows)
        rows_from_desk(rows)
        trunk(desk_ids(), run, round_pieces(ends_team, keys), ends_team)
        if (ends) {
            step_head(run, Draws())
        }
        keep_round(ends_team)
        for (it in ends_saves) {
            copy_state(it.slot, state_place(plan, it.slot, it.save))
        }
        for (g in ends_team) {
            if (at_end(g)) {
                row_to_desk(g.row0 + g.n)
            }
        }
        await_card()
        for (g in ends_team) {
            if (at_end(g)) {
                keep_logits(book.slots[g.slot], g.row0 + g.n)
            }
        }
    }

    //! the rows of `g` were its stream's last of the prompt
    def const at_end(g : Drafting) : bool => long_length(book.slots[g.slot].rows) == long_length(book.slots[g.slot].ask.prompt)

    def window(rows : int64) {
        let run = window_rows(rows)
        lay_pictures()
        var toks = unsafe(reinterpret<uint?>(desk_in.host))
        for (g in segs) {
            let prompt & = unsafe(book.slots[g.slot].ask.prompt)
            for (j in range64(g.rows)) {
                unsafe(toks[g.row0 + j]) = uint(max(prompt[g.start + j], 0l))       // a picture's entry is no token: its row is laid over this one's
            }
            rope_into(WINDOW * 4l, g.row0, g.slot, g.start, g.rows)
            if (head) {
                let skip = first_of(g)
                rope_into(desk_in_bytes(shape, pass_rows), g.row0 + skip, g.slot, g.start + skip - 1l, g.rows - skip)
            }
        }
        sent(cuda_memcpy_dtod(w.cossin, desk_in.dev + uint64(WINDOW) * 4ul, uint64(rows * shape.rope) * 4ul, s))
        if (head) {
            sent(cuda_memcpy_dtod(w.head_cossin, desk_in.dev + uint64(desk_in_bytes(shape, pass_rows)), uint64(rows * shape.rope) * 4ul, s))
        }
        var inscope runs <- start_runs()
        let keeps = window_rows(rows_of(runs))
        table_rows(s, table_in, desk_in.dev, w.x, rows)
        lay_pictures_over(w.x)
        norm_rows(s, w.x, 0ul, layers[0].attn_norm, shape.dim, run, shape.eps, forms_in(0l, run), w.normed)
        let last = shape.layers - 1l
        for (l in range64(last)) {
            if (layers[l].deltanet) {
                window_deltanet(l, run)
            } else {
                window_attention(l, run)
            }
            rest(l, w, run, layers[l + 1l].attn_norm, forms_in(l + 1l, run))
            window_take(l, runs, keeps)
        }
        let whole = head || (!empty(runs) && part_of(block_drafter.file, last) >= 0l)
        if (whole) {                // the head, or a drafter that reads the last layer, takes every row of it, not only those that end a prompt
            window_attention(last, run)
            rest(last, w, run, out_norm, CudForms.floats)
            window_take(last, runs, keeps)
        } else {
            window_qkv(last, run)
        }
        if (head) {
            window_lasts(rows)
        }
        for (g in segs) {
            image[g.slot] ^= 1l
            for (i in g.marks) {
                image[mark_place(plan, g, marks, i)] = 0l
            }
            if (g.save >= 0l) {
                copy_state(g.slot, state_place(plan, g.slot, g.save))
            }
        }
        if (whole) {
            window_logits()
        } else {
            window_last(last)
        }
        if (head) {
            window_head_rows(run)
        }
        if (!empty(runs)) {
            block_drafter.keep(s, k, runs, keeps)
        }
        await_card()
        var row = 0l
        for (g in segs) {
            if (g.ends) {
                keep_logits(book.slots[g.slot], row++)
            }
        }
    }

    //! the rope of rows `at .. at + rows` of slot `slot` into rows `row ..` of the table at byte `table_at` of the desk
    def rope_into(table_at, row, slot, at, rows : int64) {
        unsafe {
            prompt_rope(reinterpret<float?>(reinterpret<uint8?>(desk_in.host) + table_at) + row * shape.rope, cossin, shape.rope, book.slots[slot].ask.spans, at, rows)
        }
    }

    //! the pictures of a window made into its rows, which stand in `seen` for its launches
    def lay_pictures {
        seen_at |> clear()
        for (g in segs) {
            each_run(book.slots[g.slot].ask.spans, g.start, g.rows) $(span, at, n) {
                if (span >= 0l) {
                    lay_picture(book.slots[g.slot], span, at, n, g.row0 + at - g.start)
                }
            }
        }
    }

    //! Rows `at .. at + n` of a prompt, a picture's, into rows `row ..` of `seen`, the picture encoded first unless `tower.made` has it
    def lay_picture(var st : Slot; span, at, n, row : int64) {
        var p & = unsafe(st.ask.spans[span])
        let bytes = uint64(shape.dim) * 4ul
        if (shown != st.ask.prompt[p.at]) {
            shown = 0l
            let t0 = ref_time_ticks()
            sent(tower->encode(s, tower.to_desk(p.picture, p.grid)))
            await_card()                    // the desk is the next picture's
            st.encode_us += get_time_nsec(t0) / 1000l
            shown = st.ask.prompt[p.at]
        }
        sent(cuda_memcpy_dtod(seen + uint64(row) * bytes, tower.made + uint64(at - p.at) * bytes, uint64(n) * bytes, s))
        seen_at |> push(range64(row, row + n))
        if (at + n == p.at + p.n) {
            delete p.picture
        }
    }

    //! a window's pictures over the rows its table gave them, at `to`
    def lay_pictures_over(to : uint64) {
        let bytes = uint64(shape.dim) * 4ul
        for (r in seen_at) {
            sent(cuda_memcpy_dtod(to + uint64(r.x) * bytes, seen + uint64(r.x) * bytes, uint64(r.y - r.x) * bytes, s))
        }
    }

    //! the rows of this pass a block drafter keeps
    def start_runs : array<DflashRows> {
        return <- array<DflashRows>() if (block_drafter == null)
        return <- runs_to_keep(segs, book, block_drafter.seen, block_drafter.shape)
    }

    //! ... past layer `l`, where the drafter reads it
    def window_take(l : int64; runs : array<DflashRows>; keeps : MulRun) {
        return if (empty(runs))
        let part = part_of(block_drafter.file, l)
        return if (part < 0l)
        for (r in runs) {
            block_drafter.take_layer(s, k, part, w.x + uint64(r.from * shape.dim) * 4ul, r.row0, r.rows, keeps)
        }
    }

    def window_attention(l : int64; run : MulRun) {
        window_qkv(l, run)
        let forms = mul_forms(k, layers[l].out, run)
        let half = forms == CudForms.half && kept_as != KVDtype.tq4      // whose rows are turned back as floats
        for (g in segs) {
            window_attend(l, g, half, half ? w.att.half + uint64(g.row0 * q_dim(shape)) * 2ul : w.att.floats + uint64(g.row0 * q_dim(shape)) * 4ul)
        }
        if (!half) {
            convert_rows(s, w.att, forms, q_dim(shape), run)
        }
    }

    //! the model's normed rows from `w.normed`: the one before each of the window's to `w.x`, each stream's last to its slot
    def window_lasts(rows : int64) {
        let bytes = uint64(shape.dim) * 4ul
        if (rows > 1l) {
            sent(cuda_memcpy_dtod(w.x + bytes, w.normed.floats, uint64(rows - 1l) * bytes, s))
        }
        for (g in segs) {
            sent(cuda_memcpy_dtod(w.x + uint64(g.row0) * bytes, last_at(g.slot), bytes, s))
            for (i in g.marks) {
                sent(cuda_memcpy_dtod(last_at(mark_place(plan, g, marks, i)), w.normed.floats + uint64(g.row0 + marks[i].row - 1l) * bytes, bytes, s))
            }
            sent(cuda_memcpy_dtod(last_at(g.slot), w.normed.floats + uint64(g.row0 + g.rows - 1l) * bytes, bytes, s))
        }
    }

    //! the logits of the rows that end a prompt, off `w.normed`
    def window_logits {
        let bytes = uint64(shape.dim) * 4ul
        var ends = 0l
        for (g in segs) {
            continue if (!g.ends)
            sent(cuda_memcpy_dtod(d.normed.floats + uint64(ends) * bytes, w.normed.floats + uint64(g.row0 + g.rows - 1l) * bytes, bytes, s))
            ends++
        }
        if (ends > 0l) {
            let run = step_rows(ends)
            convert_rows(s, d.normed, mul_forms(k, table_out, run), shape.dim, run)
            step_head(run, Draws.row)
        }
    }

    //! the drafting head has no row for a stream's first token: nothing is before it
    def const first_of(g : Segment) : int64 => g.start == 0l ? 1l : 0l

    //! the drafting head's K and V rows of a window
    def window_head_rows(run : MulRun) {
        let y & = unsafe(layers[shape.layers])
        let kvd = kv_dim(shape)
        head_input(desk_in.dev, w.x, w, run, true)
        norm_rows(s, w.x, 0ul, y.attn_norm, shape.dim, run, shape.eps, mul_forms(k, head_kv, run), w.normed)
        run_mul(s, k, head_kv, run, w.normed, [CudY(at = w.keys, stride = kvd), CudY(at = w.keys + uint64(padded_rows(WINDOW) * kvd) * 4ul, stride = kvd)], muls)
        for (g in segs) {
            let skip = first_of(g)
            continue if (g.rows == skip)
            keep_window(y, Segment(slot = g.slot, row0 = g.row0 + skip, rows = g.rows - skip, start = g.start + skip - 1l), key_rope_args(shape, y.q_norm, y.k_norm, kvd), w.head_cossin, e.head_tok)
        }
    }

    //! what the drafting head's layer starts from, at `p.x`: the rows of the tokens at `ids`, or with `pictures` a window's pictures', each joined to
    //! the model's one before it at `before`
    def head_input(ids, before : uint64; p : PassSpans; run : MulRun; pictures : bool = false) {
        let dim = shape.dim
        table_rows(s, table_in, ids, p.y, run.rows)
        lay_pictures_over(p.y) if (pictures)
        norm_rows(s, p.y, 0ul, token_norm, dim, run, shape.eps, CudForms.floats, CudX(floats = p.gate))
        norm_rows(s, before, 0ul, row_norm, dim, run, shape.eps, CudForms.floats, CudX(floats = p.up))
        enc_cat2_cls(s, fixed_array(p.pairs.floats, p.gate, p.up), GkCat2Args(d = uint(dim), rows = uint(run.rows)), (run.rows * dim + 255l) / 256l)
        convert_rows(s, p.pairs, mul_forms(k, join, run), 2l * dim, run)
        run_mul(s, k, join, run, p.pairs, [CudY(at = p.x, stride = dim)], muls)
    }

    //! layer `l`'s Q, K and V rows normed and roped, K and V into their streams' planes
    def window_qkv(l : int64; run : MulRun) {
        let y & = unsafe(layers[l])
        let kvd = kv_dim(shape)
        let values = w.keys + uint64(padded_rows(WINDOW) * kvd) * 4ul
        run_mul(s, k, y.ins, run, w.normed, [CudY(at = w.rows_in, stride = 2l * q_dim(shape)), CudY(at = w.keys, stride = kvd), CudY(at = values, stride = kvd)], muls)
        for (g in segs) {
            keep_window(y, g, rope_args(shape, y.q_norm, y.k_norm, kvd, 2l * q_dim(shape)), w.cossin, e.tok)
        }
    }

    //! the K rows of `g` at `w.keys` and the V rows behind them, normed and roped as `args` says, into the stream's planes; its Q rows too, where `args` counts their heads
    def keep_window(y : LayerMuls; g : Segment; args : GkQknRopeArgs; cossin, tok : uint64) {
        let k_bytes = uint64(padded_rows(WINDOW) * kv_dim(shape)) * 4ul
        var pc = args
        pc.win = 1u
        pc.row0 = uint(g.row0)
        pc.vbase = uint(k_bytes / 4ul)
        let groups = int64(pc.rowwg) * g.rows
        if (!kv_block_codec(kept_as)) {
            pc.pos0 = uint(g.start)
            enc_qkn_rope_f16_cls(s, fixed_array(w.rows_in, w.keys, row_at(g.slot, y.nth, 0l), row_at(g.slot, attentions + y.nth, 0l), cossin, y.head_norms, tok, floats, w.keys), pc, groups)
            return
        }
        pc.pos0 = uint(g.row0)          // in place: a row goes back to its own of the pass
        enc_qkn_rope_cls(s, fixed_array(w.rows_in, w.keys, w.keys, w.keys + k_bytes, cossin, y.head_norms, tok, floats, w.keys), pc, groups)
        let from = w.keys + uint64(g.row0 * kv_dim(shape)) * 4ul
        let qrow = 2l * q_dim(shape)
        store_blocks(w.rows_in + uint64(g.row0 * qrow) * 4ul, from, from + k_bytes, fixed_array(row_at(g.slot, y.nth, 0l), row_at(g.slot, attentions + y.nth, 0l)), 0ul,
            turn_args(shape, pc.nh, qrow, g.start), g.rows)
    }

    //! `rows` normed and roped rows of an attention, K at `ks` and V at `vs`, into the planes `to` as blocks: from position `turn.pos0` on, or with `tok` each where it says.
    //! Under tq4 the rows are turned first, and with them the `turn.nqh` heads a row of the Q rows at `qs`
    def store_blocks(qs, ks, vs : uint64; to : uint64[2]; tok : uint64; turn : KvTqStoreArgs; rows : int64) {
        let kvd = kv_dim(shape)
        if (kept_as == KVDtype.tq4) {
            let groups = rows * (int64(turn.nqh) + 2l * shape.kv_heads)
            if (tok == 0ul) {
                enc_kv_tq4_store_b_cls(s, fixed_array(qs, ks, vs, to[0], to[1], signs), turn, groups)
            } else {
                enc_kv_tq4_store_cls(s, fixed_array(qs, ks, vs, to[0], to[1], signs, tok), turn, groups)
            }
            return
        }
        let pc = KvQStoreArgs(kvd = uint(kvd), rows = uint(rows), pos0 = turn.pos0)
        let groups = kv_store_wgs(rows * kvd)
        if (kept_as == KVDtype.nvfp4) {
            if (tok == 0ul) {
                enc_kv_nv4_store_b_cls(s, fixed_array(ks, vs, to[0], to[1]), pc, groups)
            } else {
                enc_kv_nv4_store_cls(s, fixed_array(ks, vs, to[0], to[1], tok), pc, groups)
            }
        } elif (tok == 0ul) {
            enc_kv_q8_store_b_cls(s, fixed_array(ks, vs, to[0], to[1]), pc, groups)
        } else {
            enc_kv_q8_store_cls(s, fixed_array(ks, vs, to[0], to[1], tok), pc, groups)
        }
    }

    //! tq4's attention rows, floats at `out`, turned back and under their gates, which the turned Q rows at `qs` still have, `qrow` floats from one to the next
    def turn_back(out, qs : uint64; qrow, rows : int64) {
        enc_kv_tq4_unrot_cls(s, fixed_array(out, qs, signs), unturn_args(shape, qrow), shape.heads * rows)
    }

    //! the first `rows` K and V rows of attention `nth` for slot `slot` as halves: where they lie, or unpacked into `shadow`
    def half_rows(slot, nth, rows : int64) : uint64[2] {
        let own = fixed_array(row_at(slot, nth, 0l), row_at(slot, attentions + nth, 0l))
        return own if (!kv_block_codec(kept_as))
        let kvd = kv_dim(shape)
        let to = fixed_array(shadow, shadow + uint64(plan.ctx * kvd) * 2ul)
        let pc = KvQShadowArgs(kvd = uint(kvd), rows = uint(rows))
        let planes = fixed_array(own[0], own[1], to[0], to[1])
        let groups = (kv_row_units(kept_as, kvd) * rows + 255l) / 256l
        if (kept_as == KVDtype.tq4) {
            enc_kv_tq4_shadow_cls(s, planes, pc, groups)
        } elif (kept_as == KVDtype.nvfp4) {
            enc_kv_nv4_shadow_cls(s, planes, pc, groups)
        } else {
            enc_kv_q8_shadow_cls(s, planes, pc, groups)
        }
        return to
    }

    //! the rows of `g` over the keys their stream has, under their gates, to `out` as halves or as floats
    def window_attend(l : int64; g : Segment; half : bool; out : uint64) {
        let y & = unsafe(layers[l])
        let qd = q_dim(shape)
        let turned = kept_as == KVDtype.tq4
        let qs = w.rows_in + uint64(g.row0 * 2l * qd) * 4ul
        let halves = half_rows(g.slot, y.nth, g.start + g.rows)
        var pc = FaArgs(rows = uint(g.rows), w0 = uint(g.start), qd = uint(qd), kvd = uint(kv_dim(shape)), kv_mul = uint(shape.heads / shape.kv_heads), scale = 1.0 / sqrt(float(HEAD)),
            qstride = uint(2l * qd), qhs = uint(2l * HEAD))
        cud_fa_enc(s, HEAD, !turned, half, false, fixed_array(qs, halves[0], halves[1], out), 0ul, pc, fa_stamp_wgs(cud_fa_khr(HEAD), shape.heads, g.rows))
        if (turned) {
            turn_back(out, qs, 2l * qd, g.rows)
        }
    }

    //! deltanet `l` over a window: each segment's rows take its stream's state on from row to row, the gated rows go to `w.att`
    def window_deltanet(l : int64; run : MulRun) {
        let y & = unsafe(layers[l])
        let cd = conv_dim(shape)
        let z = w.rows_in + uint64(padded_rows(WINDOW) * cd) * 4ul
        run_mul(s, k, y.ins, run, w.normed, [CudY(at = w.rows_in, stride = cd), CudY(at = z, stride = value_dim(shape))], muls)
        gates(l, w, run)
        for (g in segs) {
            convolve(s, l, g.slot, image[g.slot], g.rows, g.row0)
            for (i in g.marks) {
                keep_rows(s, l, g.slot, image[g.slot], marks[i].row, g.row0, history_float(shape, file, mark_place(plan, g, marks, i), y.nth, 0l))
            }
            keep_ahead(s, l, g.slot, image[g.slot], g.rows, g.row0)
        }
        for (g in segs) {
            var from = 0l
            for (i in g.marks) {
                window_scan(l, g.slot, g.row0 + from, marks[i].row - from)
                sent(cuda_memcpy_dtod(state_at(mark_place(plan, g, marks, i), y.nth), state_at(g.slot, y.nth), layer_state_bytes(shape), s))
                from = marks[i].row
            }
            window_scan(l, g.slot, g.row0 + from, g.rows - from)
        }
        output_gate(l, w, z, run)
    }

    //! `rows` rows of a window from its row `row0` on through deltanet `l`, the state of `slot` taken on past them
    def window_scan(l, slot, row0, rows : int64) {
        let pc = scan_args(l, rows, row0)
        let planes = fixed_array(w.conv, state_at(slot, layers[l].nth), floats, w.att.floats, w.conv, w.conv, w.chunks)
        enc_dn_chunk_intra_cls(s, planes, pc, (rows + int64(DN_CHUNK_C) - 1l) / int64(DN_CHUNK_C) * shape.value_heads)
        enc_dn_scan_chunk_pre_st16_cls(s, planes, pc, dn_scan_chunk_wgs(shape.value_heads, STATE, DNC_V))
    }

    //! deltanet `l`'s convolution of `rows` rows of the window's scratch from row `row0` on, image `was` of `slot` the rows ahead of them
    def convolve(var q : void?; l, slot, was, rows, row0 : int64) {
        let own & = unsafe(layers[l].own)
        let cd = conv_dim(shape)
        enc_dn_conv_cls(q, fixed_array(w.rows_in, w.conv, floats),
            GkDnConvArgs(npos = uint(rows), cd = uint(cd), kd = uint(shape.key_heads * STATE), ds = uint(STATE), dconv = uint(shape.taps), hist_mode = 1u, taps_off = own.taps,
            hist_off = history_float(shape, file, own_index(slot), layers[l].nth, was), eps = shape.eps, qscale = 1.0 / sqrt(float(STATE)), row0 = uint(row0)), dn_conv_wgs(cd, rows))
    }

    //! ... and the other image, for the next convolution: the last of the rows and, where they are few, the end of image `was`
    def keep_ahead(var q : void?; l, slot, was, rows, row0 : int64) {
        keep_rows(q, l, slot, was, rows, row0, history_float(shape, file, slot, layers[l].nth, 1l - was))
    }

    //! ... to the image that starts at float `to`
    def keep_rows(var q : void?; l, slot, was, rows, row0 : int64; to : uint) {
        enc_dn_tail_cls(q, fixed_array(w.rows_in, floats),
            tail_args(shape, rows, row0, history_float(shape, file, slot, layers[l].nth, was), to), (conv_dim(shape) * (shape.taps - 1l) + 255l) / 256l)
    }

    //! deltanet `l`'s scan of `rows` rows from row `row0` on, their gates `past` floats into the two planes
    def const scan_args(l, rows, row0 : int64; past : int64 = 0l) : DnScanArgs {
        let own & = unsafe(layers[l].own)
        return DnScanArgs(npos = uint(rows), cd = uint(conv_dim(shape)), kd = uint(shape.key_heads * STATE), nvh = uint(shape.value_heads), nkh = uint(shape.key_heads), ds = uint(STATE),
            beta_off = uint(int64(WRITE_AT) + past), g_off = uint(int64(DECAY_AT) + past), a_off = own.decay, dt_off = own.bias, di = uint(value_dim(shape)), row0 = uint(row0))
    }

    //! the scanned rows of `p.att` normed and through deltanet `l`'s output gate, in the forms its output weights read
    def output_gate(l : int64; p : PassSpans; out_gate : uint64; run : MulRun) {
        let y & = unsafe(layers[l])
        let di = value_dim(shape)
        enc_dn_scan_p3_cls(s, fixed_array(out_gate, p.att.floats, floats),
            GkDnGateArgs(nvh = uint(shape.value_heads), di = uint(di), ds = uint(STATE), wnorm_off = y.own.out_norm, eps = shape.eps), run.rows)
        convert_rows(s, p.att, mul_forms(k, y.out, run), di, run)
    }

    def const state_at(place, nth : int64) : uint64 =>
        (in_extra(place) ? extra_at(place - own_places(), 0ul) : states + uint64(own_index(place)) * state_bytes(shape, file)) + uint64(nth) * layer_state_bytes(shape)

    //! the last layer, an attention, on the rows that end a prompt alone: they finish as a decode step's rows do
    def window_last(l : int64) {
        let qd = q_dim(shape)
        var ends = 0l
        for (g in segs) {
            continue if (!g.ends)
            let row = g.row0 + g.rows - 1l
            window_attend(l, Segment(slot = g.slot, row0 = row, rows = 1l, start = g.start + g.rows - 1l), false, d.att.floats + uint64(ends * qd) * 4ul)
            sent(cuda_memcpy_dtod(d.x + uint64(ends * shape.dim) * 4ul, w.x + uint64(row * shape.dim) * 4ul, uint64(shape.dim) * 4ul, s))
            ends++
        }
        if (ends > 0l) {
            let run = step_rows(ends)
            convert_rows(s, d.att, mul_forms(k, layers[l].out, run), qd, run)
            rest(l, d, run, out_norm, mul_forms(k, table_out, run))
            step_head(run, Draws.row)
        }
    }

    // ===== decode =====

    def override decode(asks : array<DecodeAsk>; var out : array<DecodeAnswer>) : void {
        cud_bind()
        delete out
        out <- [for (a in asks); DecodeAnswer(id = a.id)]
        var inscope fed : array<int64>      // the asks of the step being gathered
        fed |> reserve(pass_rows)
        for (a, i in asks, count()) {
            var st & = unsafe(book.slots[held(book, a.id)])
            if (a.feed < 0l) {
                answer(st, out[i])
            } elif (long_length(st.rows) >= plan.ctx) {
                out[i].why = "the context of {plan.ctx} tokens is full"
            } else {
                st.s.recent |> push(a.feed)
                fed |> push(int64(i))
                if (long_length(fed) == pass_rows) {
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
            step(asks, fed, out)
        } else {
            round(team, out)
        }
    }

    def keep_logits(var st : Slot; row : int64) {
        unsafe {
            memcpy(addr(st.s.logits[0]), reinterpret<uint8?>(desk_out.host) + (pass_rows + row * shape.vocab) * 4l, shape.vocab * 4l)
        }
    }

    def step(asks : array<DecodeAsk>; fed : array<int64>; var out : array<DecodeAnswer>) {
        var keys = 0l
        var draws : Draws
        for (i, r in fed, count()) {
            let slot = held(book, asks[i].id)
            var st & = unsafe(book.slots[slot])
            let at = long_length(st.rows)
            row_in(int64(r), slot, at, asks[i].feed)
            if (head) {
                head_row_in(int64(r), slot, max(at - 1l, 0l))
                copy_last(last_at(slot), step_last(int64(r)))
            }
            keys = max(keys, at + 1l)
            let from = draws_from(st, true)
            if (from.top) {
                ask_top(st, top_asks(), int64(r))
            }
            draws |= from
        }
        launch_step(step_rows(long_length(fed)), draws, key_pieces(long_length(fed), keys))
        await_card()
        if (block_drafter != null) {
            var inscope runs : array<DflashRows>
            runs |> reserve(length(fed))
            for (i, r in fed, count()) {
                let slot = held(book, asks[i].id)
                runs |> push(DflashRows(slot = slot, row0 = int64(r), rows = 1l, pos = long_length(book.slots[slot].rows)))
            }
            block_drafter.keep(s, k, runs, step_rows(rows_of(runs)))
        }
        let top = top_landing(long_length(fed))
        let picks = unsafe(reinterpret<uint const?>(desk_out.host))
        for (i, r in fed, count()) {
            let slot = held(book, asks[i].id)
            var st & = unsafe(book.slots[slot])
            image[slot] ^= 1l
            feed_token(st, asks[i].feed)
            if (head) {
                copy_last(step_last(int64(r)), last_at(slot))
            }
            row_says(st, draws_from(st, true), int64(r), int64(unsafe(picks[r])), top, draws.row, out[i])
        }
    }

    //! the token row `r` of the last step gives its stream: the card's `pick`, a draw of its largest logits, or one of the whole row,
    //! which the host has where `whole`
    def row_says(var st : Slot; from : Draws; r, pick : int64; top : SelLanding; whole : bool; var ans : DecodeAnswer) {
        if (from.best) {
            ans.toks |> push(pick)
        } elif (!from.top || !answer_top(st, top, r, ans)) {
            if (!whole) {
                late_row(r)
            }
            keep_logits(st, r)
            answer(st, ans)
        }
    }

    // ===== rounds: the streams' next tokens drafted, by the file's head or a block drafter, and scored together =====

    //! the most rows of a round of `streams`: where every format has a kernel for many, a row more costs little
    def const round_rows(streams : int64) : int64 => wide_steps ? min(streams * ROUND_ROWS, PASS_ROWS) : ROUND_ROWS

    //! the most streams a round pays for: without such kernels a block drafter drafts for one after another, the file's head for all at once
    def const team_most : int64 => wide_steps ? WIDE_TEAM : block_drafter == null ? TEAM : 2l

    //! the row of the window's scratch a round's rows through deltanet `nth` start at
    def const round_base(nth : int64) : int64 => nth * round_room

    //! the streams of these asks and what each is to draft; empty = they take a plain step
    def drafting(asks : array<DecodeAsk>; fed : array<int64>) : array<Drafting> {
        return <- array<Drafting>() if (drafts == 0l || long_length(fed) > team_most())
        return <- team_of(book, depths, plan.ctx, asks, fed, round_rows(long_length(fed)), drafts)
    }

    def round(var team : array<Drafting>; var out : array<DecodeAnswer>) {
        if (block_drafter != null) {
            draft_blocks(team)
            share(team, round_rows(long_length(team)), drafts)
        }
        var draws : Draws
        var keys = 0l
        for (g, i in team, range64(long_length(team))) {
            let st & = unsafe(book.slots[g.slot])
            var from = draws_from(st, true)
            if (from.top && g.n > 0l && !penalties_off(st.ask.sampler)) {   // what a draft's own row is penalized for is not known yet
                from = Draws.row
            }
            g.from = from
            draws |= from
            keys = max(keys, g.at + g.n + 1l)
            lay_drafting(g)
            if (head) {
                copy_last(last_at(g.slot), step_last(i))
            }
        }
        if (head) {
            lay_head(team)
        }
        launch_round(team, draws, keys)
        await_card()
        let rows = rows_of(team)
        let toks = round_tokens(rows)
        let top = top_landing(rows)
        for (g in team) {
            var st & = unsafe(book.slots[g.slot])
            feed_token(st, g.feed)
            let stood = take_round(st, g, toks, top, draws.row, out[g.ask])
            g.kept = stood + 1l
            out[g.ask].drafted = g.n
            out[g.ask].accepted = stood
            if (head) {
                learn(depths[g.slot], g.n, stood, drafts)
            }
        }
        keep_round(team)
        if (block_drafter != null) {
            var inscope runs <- [for (g in team); DflashRows(slot = g.slot, row0 = g.row0, rows = g.kept, pos = g.at)]
            block_drafter.keep(s, k, runs, step_rows(rows))
        }
    }

    //! what the model's rows of a stream of a round are read by; the head's drafts come from what drafted them, on the card
    def lay_drafting(g : Drafting) {
        for (r in range64(g.n + 1l)) {
            row_in(g.row0 + r, g.slot, g.at + r, r == 0l || head ? g.feed : int64(unsafe(guesses(g)[r])))
            if (g.from.top) {
                ask_top(book.slots[g.slot], top_asks(), g.row0 + r)
            }
        }
    }

    def lay_head(team : array<Drafting>) {
        each_draft(team) $(nth, row, streams) {
            for (i in range64(streams)) {
                head_row_in(row + i, team[i].slot, max(team[i].at + nth - 1l, 0l))
            }
        }
    }

    //! the tokens the rows of the last round fed
    def const round_tokens(rows : int64) : uint[int(PASS_ROWS)] {
        var toks : uint[int(PASS_ROWS)]
        unsafe {
            let there = head ? reinterpret<uint8?>(desk_out.host) + desk_out_bytes(shape, pass_rows) : reinterpret<uint8?>(desk_in.host) + pass_rows * TOK_WORDS * 4l
            memcpy(addr(toks[0]), there, rows * 4l)
        }
        return toks
    }

    //! What the block drafter left for the host of stream `g`: a word of no use, its drafts, then past a block's rows how sure it is of each
    def const guesses(g : Drafting) : uint const? {
        unsafe {
            return reinterpret<uint const?>(reinterpret<uint8?>(desk_out.host) + desk_out_bytes(shape, pass_rows) + g.guess_at * PICKED_WORDS * 4l)
        }
    }

    //! The block drafter's drafts behind each stream's token, and how many of them a round is to score. The card is waited for: a row not
    //! scored saves more than that costs
    def draft_blocks(var team : array<Drafting>) {
        let rows = block_drafter.shape.rows
        let words = uint64(desk_in_bytes(shape, pass_rows))
        var inscope asks : array<DflashAsk>
        for (g in team) {
            continue if (g.n == 0l)
            g.guess_at = long_length(asks)
            unsafe {
                var toks = reinterpret<uint?>(reinterpret<uint8?>(desk_in.host) + words) + g.guess_at * rows
                for (r in range64(rows)) {
                    toks[r] = uint(r == 0l ? g.feed : block_drafter.shape.mask)
                }
            }
            asks |> push(DflashAsk(slot = g.slot, pos = g.at, n = g.n))
        }
        return if (empty(asks))
        cud_words(s, desk_in.dev + words, block_drafter.b.tok, long_length(asks) * rows)
        block_drafter.draft(s, k, asks, table_in, likely)
        cud_words(s, block_drafter.b.picked, desk_out.dev + uint64(desk_out_bytes(shape, pass_rows)), long_length(asks) * PICKED_WORDS)
        await_card()
        for (g in team) {
            continue if (g.n == 0l)
            var sure : float[int(STEP_ROWS)]
            unsafe {
                memcpy(addr(sure[0]), guesses(g) + rows, g.n * 4l)
            }
            g.n = drafts_to_score(sure, g.n)
        }
    }

    //! the tokens a stream's rows of a round give, each as a step of its own would, up to the first that is not the draft behind it; how many were
    def take_round(var st : Slot; g : Drafting; toks : uint const[int(PASS_ROWS)]; top : SelLanding; whole : bool; var ans : DecodeAnswer) : int64 {
        let picks = unsafe(reinterpret<uint const?>(desk_out.host))
        var ended = false
        for (r in range64(g.n + 1l)) {
            let row = g.row0 + r
            row_says(st, g.from, row, int64(unsafe(picks[row])), top, whole, ans)
            return r if (long_length(ans.toks) <= r || r == g.n || ended)
            let tok = ans.toks[r]
            return r if (tok != int64(toks[row + 1l]))
            ended = has_value(st.ask.stop_ids, tok)     // what is said past a stop stays unfed
            feed_token(st, tok)
            st.s.recent |> push(tok)        // nolint:PERF006 - a round's few, onto a reply's worth
        }
        return g.n
    }

    //! A lone stream's round is a captured graph, which reads the copy `lend_state` makes. The launches of several streams' go uncaptured:
    //! each way to share the rows out would need a graph of its own
    def launch_round(team : array<Drafting>; draws : Draws; keys : int64) {
        let rows = rows_of(team)
        if (long_length(team) > 1l) {
            round_launches(team, draws, keys, round_pieces(team, keys))
            return
        }
        lend_state(team[0].slot)
        let all = round_pieces(team, keys)
        launch_as(rounds, round_key(step_rows(rows), draws, head ? key_pieces(1l, keys) : KeyPieces(), all)) $ {
            round_launches(team, draws, keys, all)
        }
    }

    //! The model over each stream's token and the drafts behind it. The head's come first, each off the one before it, and after the model
    //! its own rows for them again, now off the model's: a stream's first there follows another's last, and goes where that one's next round
    //! writes. A block drafter's drafts are on the desk already
    def round_launches(team : array<Drafting>; draws : Draws; keys : int64; pieces : KeyPieces) {
        let run = step_rows(rows_of(team))
        rows_from_desk(run.rows)
        if (!head) {
            trunk(desk_ids(), run, pieces, team)
            step_head(run, draws)
            return
        }
        cud_words(s, desk_ids(), e.ids, run.rows)
        draft_all(team, keys)
        trunk(e.ids, run, pieces, team)
        step_head(run, draws)
        cud_words(s, e.ids, desk_out.dev + uint64(desk_out_bytes(shape, pass_rows)), run.rows)      // from the first: a copy starts on a whole sixteen bytes
        if (run.rows > 1l) {
            head_rows(e.ids + 4ul, e.tok, d.cossin, step_rows(run.rows - 1l))
        }
    }

    //! each draft off the one before it, into the round's tokens at `e.ids`: a lone stream's go straight there
    def draft_all(team : array<Drafting>; keys : int64) {
        let lone = long_length(team) == 1l
        var rows = 0l
        each_draft(team) $(_nth, row, streams) {
            rows = row + streams
        }
        head_from_desk(rows)
        if (!lone) {
            for (g, i in team, count()) {
                copy_word(e.ids + uint64(g.row0) * 4ul, e.pick + uint64(i) * 4ul)
            }
        }
        each_draft(team) $(nth, row, streams) {
            let ids = lone ? e.ids + uint64(nth) * 4ul : e.pick
            let picked = lone ? ids + 4ul : e.pick
            draft(ids, nth == 0l ? e.lasts : d.normed.floats, picked, row, step_rows(streams), key_pieces(streams, keys))
            for (i in range64(lone ? 0l : streams)) {
                if (team[i].n > nth) {
                    copy_word(e.pick + uint64(i) * 4ul, e.ids + uint64(team[i].row0 + nth + 1l) * 4ul)
                }
            }
        }
    }

    def copy_word(from, to : uint64) {
        sent(cuda_memcpy_dtod(to, from, 4ul, s))
    }

    //! A draft of the head for each of `run.rows` streams, whose head rows start at row `row` of the desk's: from the tokens at `ids` and the
    //! model's or the head's rows before them to the tokens at `picked`, and the head's next rows at `d.normed`
    def draft(ids, before, picked : uint64; row : int64; run : MulRun; pieces : KeyPieces) {
        let l = shape.layers
        head_input(ids, before, d, run)
        norm_rows(s, d.x, 0ul, layers[l].attn_norm, shape.dim, run, shape.eps, forms_in(l, run), d.normed)
        let no_team : array<Drafting>
        step_attention(l, run, pieces, e.head_tok + uint64(row * TOK_META_BYTES), d.head_cossin + uint64(row * shape.rope) * 4ul, no_team)
        rest(l, d, run, head_norm, mul_forms(k, table_out, run) | CudForms.floats)
        let likely_ids = likely.planes[0].d
        run_mul(s, k, likely, run, d.normed, [CudY(at = e.logits, stride = likely_ids)], muls)
        pick_best(run, likely_ids, picked)
    }

    //! The drafting head's K and V rows of the tokens at `ids`, the model's rows before them at `e.lasts`: what its next draft reads
    def head_rows(ids, tok, cossin_at : uint64; run : MulRun) {
        let y & = unsafe(layers[shape.layers])
        let row = step_row()
        head_input(ids, e.lasts, d, run)
        norm_rows(s, d.x, 0ul, y.attn_norm, shape.dim, run, shape.eps, mul_forms(k, head_kv, run), d.normed)
        run_mul(s, k, head_kv, run, d.normed, [CudY(at = d.rows_in + uint64(2l * q_dim(shape)) * 4ul, stride = row),
            CudY(at = d.rows_in + uint64(2l * q_dim(shape) + kv_dim(shape)) * 4ul, stride = row)], muls)
        keep_step(y, run.rows, key_rope_args(shape, y.q_norm, y.k_norm, row), tok, cossin_at)
    }

    //! the bytes of the desk past a step's own and a window's: where the drafting head's rows of a step stand, then their rope; or a window's rope
    def const head_desk_bytes : int64 => max(WINDOW * shape.rope * 4l, pass_rows * (TOK_META_BYTES + shape.rope * 4l))
    def const head_desk_tok(r : int64) : int64 => desk_in_bytes(shape, pass_rows) + r * TOK_META_BYTES
    def const head_desk_cossin(r : int64) : int64 => head_desk_tok(pass_rows) + r * shape.rope * 4l

    //! row `r` of the drafting head stands at position `at` of slot `slot`
    def head_row_in(r, slot, at : int64) {
        let region = region_of(slot)
        unsafe {
            *reinterpret<TokMeta?>(reinterpret<uint8?>(desk_in.host) + head_desk_tok(r)) = TokMeta(pos = uint(at), cnt = uint(at + 1l), mirbase = tok_mir_lo(region), mirhi = tok_mir_hi(region))
        }
        rope_into(head_desk_cossin(0l), r, slot, at, 1l)
    }

    def head_from_desk(rows : int64) {
        cud_words(s, desk_in.dev + uint64(head_desk_tok(0l)), e.head_tok, rows * TOK_WORDS)
        cud_words(s, desk_in.dev + uint64(head_desk_cossin(0l)), d.head_cossin, rows * shape.rope)
    }

    // ===== a step =====

    def top_asks : void? {
        unsafe {
            return reinterpret<void?>(reinterpret<uint?>(desk_in.host) + top_asks_word(shape, pass_rows))
        }
    }

    //! the largest logits of the last step's `rows` rows
    def const top_landing(rows : int64) : SelLanding {
        unsafe {
            return sel_landing_at(reinterpret<uint8?>(desk_out.host) + top_byte(shape, SEL_PLANE_HDR, pass_rows), pass_rows, rows)
        }
    }

    //! row `r` of the last step's logits to the host after all
    def late_row(r : int64) {
        row_to_desk(r)
        await_card()
    }

    def row_to_desk(r : int64) {
        cud_words(s, e.logits + uint64(r * shape.vocab) * 4ul, desk_out.dev + uint64(pass_rows + r * shape.vocab) * 4ul, shape.vocab)
    }

    //! how a step of `rows` rows walks its keys, the longest row's `keys` of them
    def const key_pieces(rows, keys : int64) : KeyPieces {
        let far = rows == 1l && far_ok ? fa_dec_far_pieces(keys, shape.kv_heads, shape.heads / shape.kv_heads, HEAD, int64(g_cud.sm_count)) : 0l
        return far > 0l ? KeyPieces(count = far, tile = true) : KeyPieces(count = keys < WHOLE_KEYS ? 1l : attention_pieces(shape, kept_as))
    }

    //! ... and how a round's do: the prompt's kernel reads a stream's many keys once for its rows together
    def const round_pieces(team : array<Drafting>; keys : int64) : KeyPieces {
        let rows = rows_of(team)
        return key_pieces(rows, keys) if (!key_pieces(1l, keys).tile || (long_length(team) > 1l && keys < WHOLE_KEYS))
        let groups = fa_dec_groups(shape.kv_heads, most_rows(team), shape.heads / shape.kv_heads)
        return KeyPieces(count = fa_dec_pieces(2l * int64(g_cud.sm_count), groups, ROUND_PIECES_MOST), tile = true)
    }

    //! row `r` of the step feeds `tok` to slot `slot` at position `at`
    def row_in(r, slot, at, tok : int64) {
        let region = region_of(slot)
        unsafe {
            var row = reinterpret<TokMeta?>(desk_in.host) + r
            *row = TokMeta(pos = uint(at), cnt = uint(at + 1l), parity = uint(image[slot]), mirbase = tok_mir_lo(region), mirhi = tok_mir_hi(region), dnslot = uint(slot * layers_of(file, true)))
            var words = reinterpret<uint?>(desk_in.host)
            words[pass_rows * TOK_WORDS + r] = uint(tok)
        }
        rope_into(pass_rows * (TOK_WORDS + 1l) * 4l, r, slot, at, 1l)
    }

    //! `launches` as the graph captured of them, one a `key`; the first of all of `like` run as they are, which loads every kernel
    def launch_as(var like : table<int64; void?>; key : int64; launches : block<void>) {
        if (empty(like) || cud_launch_timing_on()) {
            like[key] = null
            invoke(launches)
            return
        }
        var graph = like?[key] ?? null
        if (graph == null) {
            graph = cuda_graph_capture(s, launches)
            like[key] = graph
        }
        sent(cuda_graph_launch(graph, s))
    }

    def launch_step(run : MulRun; draws : Draws; pieces : KeyPieces) {
        launch_as(steps, step_key(run, draws, pieces)) $ {
            step_launches(run, draws, pieces)
        }
    }

    def step_launches(run : MulRun; draws : Draws; pieces : KeyPieces) {
        rows_from_desk(run.rows)
        if (head) {
            head_from_desk(run.rows)
            head_rows(desk_ids(), e.head_tok, d.head_cossin, run)
        }
        let no_team : array<Drafting>
        trunk(desk_ids(), run, pieces, no_team)
        step_head(run, draws)
    }

    //! where the step's rows stand, and their rope
    def rows_from_desk(rows : int64) {
        cud_words(s, desk_in.dev, e.tok, rows * TOK_WORDS)
        cud_words(s, desk_in.dev + uint64(pass_rows * (TOK_WORDS + 1l)) * 4ul, d.cossin, rows * shape.rope)
    }

    //! ... and their tokens
    def const desk_ids : uint64 => desk_in.dev + uint64(pass_rows * TOK_WORDS) * 4ul

    //! the rows of the tokens at `ids` through every layer of the model, to `d.normed`: a row a stream, or a round's of the streams of `team`
    def trunk(ids : uint64; run : MulRun; pieces : KeyPieces; team : array<Drafting>) {
        table_rows(s, table_in, ids, d.x, run.rows)
        norm_rows(s, d.x, 0ul, layers[0].attn_norm, shape.dim, run, shape.eps, forms_in(0l, run), d.normed)
        let last = shape.layers - 1l
        for (l in range64(shape.layers)) {
            if (layers[l].deltanet && empty(team)) {
                step_deltanet(l, run)
            } elif (layers[l].deltanet) {
                round_deltanet(l, run, team)
            } else {
                step_attention(l, run, pieces, e.tok, d.cossin, team)
            }
            if (l < last) {
                rest(l, d, run, layers[l + 1l].attn_norm, forms_in(l + 1l, run))
            } else {
                var forms = mul_forms(k, table_out, run)
                forms.floats = forms.floats || head
                rest(l, d, run, out_norm, forms)
            }
            let part = block_drafter == null ? -1l : part_of(block_drafter.file, l)
            if (part >= 0l) {
                block_drafter.take_layer(s, k, part, d.x, 0l, run.rows, run)
            }
        }
        if (head) {
            cud_words(s, d.normed.floats, e.lasts, run.rows * shape.dim)
        }
    }

    //! the rows through deltanet `l`, a stream's each, its state stepped where it lies, the gated ones into `d.att`
    def step_deltanet(l : int64; run : MulRun) {
        let y & = unsafe(layers[l])
        let cd = conv_dim(shape)
        let di = value_dim(shape)
        run_mul(s, k, y.ins, run, d.normed, [CudY(at = d.rows_in, stride = cd + di), CudY(at = d.rows_in + uint64(cd) * 4ul, stride = cd + di)], muls)
        gates(l, d, run)
        let forms = mul_forms(k, y.out, run)
        let whole = forms == CudForms.q8           // the step writes these rows itself
        enc_dn_step_st16_cls(s, fixed_array(d.rows_in, state_at(0l, y.nth), floats, whole ? d.att.q8_scales : d.att.floats, whole ? d.att.q8 : d.att.floats, e.tok, d.att.floats),
            DnStepArgs(cd = uint(cd), kd = uint(shape.key_heads * STATE), nkh = uint(shape.key_heads), ds = uint(STATE), dconv = uint(shape.taps), beta_off = WRITE_AT, g_off = DECAY_AT,
            taps_off = y.own.taps, wnorm_off = y.own.out_norm, a_off = y.own.decay, dt_off = y.own.bias, hist_off = history_float(shape, file, 0l, y.nth, 0l), eps = shape.eps,
            qscale = 1.0 / sqrt(float(STATE)), out_f32 = whole ? 0u : 1u, beta_row_stride = uint(shape.value_heads)), shape.value_heads * run.rows)
        if (!whole) {
            convert_rows(s, d.att, forms, di, run)
        }
    }

    //! ... and a round's or a prompt's end, each stream's scanned together: the states stay as they were, and the rows stay in the window's
    //! scratch for `keep_round`
    def round_deltanet(l : int64; run : MulRun; team : array<Drafting>) {
        let y & = unsafe(layers[l])
        let cd = conv_dim(shape)
        let base = round_base(y.nth)
        let lone = drafts > 0l && long_length(team) == 1l
        run_mul(s, k, y.ins, run, d.normed, [CudY(at = w.rows_in + uint64(base * cd) * 4ul, stride = cd), CudY(at = d.rows_in, stride = value_dim(shape))], muls)
        gates(l, d, run, base * shape.value_heads)
        on_own_queues(team) $(var q; g) {
            let place = lone ? state_places(plan) : g.slot          // what `lend_state` left, or the stream's own
            convolve(q, l, place, lone ? 0l : image[g.slot], g.n + 1l, base + g.row0)
            scan_round(q, l, place, g.row0, g.n + 1l, false)
        }
        output_gate(l, d, d.rows_in, run)
    }

    //! What `blk` sends for a stream of `team` past the first goes to a queue of its own, behind all sent so far: the streams' rows do not
    //! depend on each other, and the card takes them side by side. What is sent next waits for them all. With no queues they go one by one
    def on_own_queues(team : array<Drafting>; blk : block<(var q : void?; g : Drafting) : void>) {
        let more = min(length(team) - 1, sides)
        if (more > 0) {
            sent(cud_fork_mark(s))
        }
        for (g, i in team, count()) {
            if (i == 0 || more == 0) {
                invoke(blk, s, g)
            } else {
                sent(cud_fork_branch(i - 1))
                invoke(blk, g_cud.side.streams[i - 1], g)
            }
        }
        for (i in range(more)) {
            sent(cud_fork_join(s, i))
        }
    }

    //! `rows` rows of a round from its row `row0` on through deltanet `l`, from its state at `place`, which goes on only where `keep`
    def scan_round(var q : void?; l, place, row0, rows : int64; keep : bool) {
        let nth = layers[l].nth
        let there = round_base(nth) + row0
        var pc = scan_args(l, rows, 0l, there * shape.value_heads)
        pc.no_state = keep ? 0u : 1u
        let conv = w.conv + uint64(there * conv_dim(shape)) * 4ul
        let to = d.att.floats + uint64(row0 * value_dim(shape)) * 4ul
        enc_dn_scan_chunk_st16_cls(q, fixed_array(conv, state_at(place, nth), floats, to, conv, conv), pc, dn_scan_chunk_wgs(shape.value_heads, STATE, DNC_V))
    }

    //! The rows of the last round that stand into its streams' states, and where the head drafts the model's row of the last of each beside
    //! them; no graph, as each slot, image and number of rows would need its own
    def keep_round(team : array<Drafting>) {
        on_own_queues(team) $(var q; g) {
            for (y, l in layers, range64(shape.layers)) {
                continue if (!y.deltanet)
                scan_round(q, l, g.slot, g.row0, g.kept, true)
                keep_ahead(q, l, g.slot, image[g.slot], g.kept, round_base(y.nth) + g.row0)
            }
        }
        for (g in team) {
            image[g.slot] ^= 1l
            if (head) {
                copy_last(step_last(g.row0 + g.kept - 1l), last_at(g.slot))
            }
        }
    }

    //! the floats of a step's row of an attention's gated queries, keys and values
    def const step_row : int64 => 2l * q_dim(shape) + 2l * kv_dim(shape)

    //! `rows` K and V rows of a step, normed and roped as `args` says, into the planes of their streams, each where `tok` says; their Q rows too, where `args` counts their heads
    def keep_step(y : LayerMuls; rows : int64; args : GkQknRopeArgs; tok, cossin_at : uint64) {
        let to = fixed_array(row_at(0l, y.nth, 0l), row_at(0l, attentions + y.nth, 0l))
        let groups = int64(args.rowwg) * rows
        if (!kv_block_codec(kept_as)) {
            enc_qkn_rope_f16_cls(s, fixed_array(d.rows_in, d.rows_in, to[0], to[1], cossin_at, y.head_norms, tok, floats, d.rows_in), args, groups)
            return
        }
        let values = d.keys + uint64(pass_rows * kv_dim(shape)) * 4ul
        var pc = args
        pc.win = 1u             // to rows of their own, one after another
        pc.kbase = pc.qd
        pc.vbase = pc.qd + pc.kvd
        enc_qkn_rope_cls(s, fixed_array(d.rows_in, d.rows_in, d.keys, values, cossin_at, y.head_norms, tok, floats, d.rows_in), pc, groups)
        store_blocks(d.rows_in, d.keys, values, to, tok, turn_args(shape, pc.nh, int64(args.kvrow)), rows)
    }

    //! The step's rows through attention `l`, each where `tok` says and under its rope at `cossin_at`: the K and V rows into the streams'
    //! planes, Q over all the keys there, in `pieces`; a round's rows are the streams' of `team`
    def step_attention(l : int64; run : MulRun; pieces : KeyPieces; tok, cossin_at : uint64; team : array<Drafting>) {
        let y & = unsafe(layers[l])
        let qd = q_dim(shape)
        let kvd = kv_dim(shape)
        let kv_mul = shape.heads / shape.kv_heads
        let row = step_row()
        let keys = row_at(0l, y.nth, 0l)
        let values = row_at(0l, attentions + y.nth, 0l)
        run_mul(s, k, y.ins, run, d.normed, [CudY(at = d.rows_in, stride = row), CudY(at = d.rows_in + uint64(2l * qd) * 4ul, stride = row),
            CudY(at = d.rows_in + uint64(2l * qd + kvd) * 4ul, stride = row)], muls)
        keep_step(y, run.rows, rope_args(shape, y.q_norm, y.k_norm, row, row), tok, cossin_at)
        let forms = mul_forms(k, y.out, run)
        let q8k = forms == CudForms.q8k
        let turned = kept_as == KVDtype.tq4
        let whole = !turned && (q8k || forms == CudForms.q8)    // the attention writes these rows itself
        var groups = da_attn_row_wgs(shape.heads, kv_mul, pieces.count)
        var pc = DaAttnArgs(kvd = uint(kvd), hs = uint(HEAD), kv_mul = uint(kv_mul), scale = 1.0 / sqrt(float(HEAD)), qstride = uint(2l * HEAD), gated = turned ? 0u : 1u, nsplit = uint(pieces.count),
            rqk = !whole ? DA_RQ_NONE : q8k ? DA_RQ_Q8K : DA_RQ_Q8, rowwg = uint(groups), qrow = uint(row), cntoff = uint(part_floats(shape, pass_pieces, pass_rows)))
        let planes = fixed_array(d.rows_in, keys, values, d.att.floats, tok, e.parts, !whole ? d.att.floats : q8k ? d.att.q8k : d.att.q8,
            !whole ? d.att.floats : q8k ? d.att.q8k_scales : d.att.q8_scales)
        if (pieces.tile) {              // the tile leaves each piece's sums: the row form then only adds them up
            if (empty(team)) {
                tile_rows(y.nth, 0l, run.rows, pieces.count, tok)
            }
            for (g in team) {
                tile_rows(y.nth, g.row0, g.n + 1l, pieces.count, tok)
            }
            groups = da_attn_comb_wgs(shape.heads)
            pc.nsplit = da_attn_comb_pieces(pieces.count)
            pc.rowwg = uint(groups)
            pc.comb = 1u
        }
        attend_rows(planes, pc, groups * run.rows)
        if (turned) {
            turn_back(d.att.floats, d.rows_in, row, run.rows)
        }
        if (!whole) {
            convert_rows(s, d.att, forms, qd, run)
        }
    }

    //! the rows walk over keys and values as they are kept
    def attend_rows(planes : uint64[8]; pc : DaAttnArgs; groups : int64) {
        let two = da_slab_is_g2(int64(pc.kv_mul))
        if (kept_as == KVDtype.q8_0) {
            if (two) {
                enc_da_attn_q8_g2_cls(s, planes, pc, groups)
            } else {
                enc_da_attn_q8_cls(s, planes, pc, groups)
            }
        } elif (kept_as == KVDtype.tq4) {
            if (two) {
                enc_da_attn_tq4_g2_cls(s, planes, pc, groups)
            } else {
                enc_da_attn_tq4_cls(s, planes, pc, groups)
            }
        } elif (kept_as == KVDtype.nvfp4) {
            if (two) {
                enc_da_attn_nv4_g2_cls(s, planes, pc, groups)
            } else {
                enc_da_attn_nv4_cls(s, planes, pc, groups)
            }
        } elif (two) {
            enc_da_attn_f16_g2_cls(s, planes, pc, groups)
        } else {
            enc_da_attn_f16_cls(s, planes, pc, groups)
        }
    }

    //! `rows` of the step's rows from its row `row0` on, one stream's, over attention `nth`'s keys in `count` pieces, into the partial sums
    def tile_rows(nth, row0, rows, count : int64; tok : uint64) {
        let row = step_row()
        let kv_mul = shape.heads / shape.kv_heads
        let pc = tile_args(shape, rows, row, count)
        let sums = e.parts + uint64(row0 * shape.heads * count * (HEAD + 2l)) * 4ul
        enc_fa_khr_dec_h256_cls(s, fixed_array(d.rows_in + uint64(row0 * row) * 4ul, row_at(0l, nth, 0l), row_at(0l, attentions + nth, 0l), sums, tok + uint64(row0 * TOK_META_BYTES)), pc,
            fa_dec_groups(shape.kv_heads, rows, kv_mul) * count)
    }

    //! the logits of the rows in `d.normed`, and to the host what the rows' tokens are drawn from
    def step_head(run : MulRun; draws : Draws) {
        run_mul(s, k, table_out, run, d.normed, [CudY(at = e.logits, stride = shape.vocab)], muls)
        if (draws.best) {
            pick_best(run, shape.vocab, e.pick)
            cud_words(s, e.pick, desk_out.dev, run.rows)
        }
        if (draws.top) {
            enc_cls_select(s, fixed_array(e.logits, desk_in.dev + uint64(top_asks_word(shape, pass_rows)) * 4ul, desk_out.dev + uint64(top_byte(shape, SEL_PLANE_HDR, pass_rows)), desk_out.dev + uint64(top_byte(shape, SEL_PLANE_IDS, pass_rows)),
                desk_out.dev + uint64(top_byte(shape, SEL_PLANE_VALS, pass_rows)), desk_out.dev + uint64(top_byte(shape, SEL_PLANE_REC, pass_rows))), GkClsSelArgs(vocab = uint(shape.vocab)), run.rows)
        }
        if (draws.row) {
            cud_words(s, e.logits, desk_out.dev + uint64(pass_rows) * 4ul, run.rows * shape.vocab)
        }
    }

    //! the best token of each row at `e.logits`, `ids` logits long
    def pick_best(run : MulRun; ids : int64; to : uint64) {
        let pc = ArgmaxArgs(vocab = uint(ids))
        enc_cls_argmax_part(s, fixed_array(e.logits, e.slice_max, e.slice_id), pc, run.rows * int64(CLS_ARGMAX_CHUNKS))
        enc_cls_argmax_fin(s, fixed_array(e.slice_max, e.slice_id, to), pc, run.rows)
    }

    def sent(ok : bool) {
        panic("qwen35 on cuda: the card took no more work: {cuda_last_error()}") if (!ok)
    }

    def await_card {
        panic("qwen35 on cuda: the card failed: {cuda_last_error()}") if (!cud_sync())
    }

    def finalize {
        if (g_cud.ready) {
            cud_bind()
            cud_sync()
            for (graphs in [unsafe(addr(steps)), unsafe(addr(rounds))]) {
                for (g in values(*graphs)) {
                    if (g != null) {
                        cuda_graph_destroy(g)
                    }
                }
            }
            for (at in [weights, rows_at, shadow, states, lasts, floats, scratch, extra_mem.host == null ? extra : 0ul]) {
                if (at != 0ul) {
                    cuda_mem_free(at)
                }
            }
            cud_mapped_free(extra_mem)
            cud_mapped_free(desk_in)
            cud_mapped_free(desk_out)
        }
        delete steps
        delete rounds
        delete k
        delete file
        delete book
        delete layers
        delete table_out
        delete join
        delete likely
        delete head_kv
        delete image
        delete depths
        delete cossin
        delete segs
        delete ends_team
        delete ends_saves
        delete seen_at
        unsafe {
            delete block_drafter
            delete tower
            delete said
        }
    }
}

//! the pieces a head's keys are walked in, past `WHOLE_KEYS` of them
def private attention_pieces(s : Qwen35Shape; kept_as : KVDtype) : int64 {
    let groups = da_attn_row_wgs(s.heads, s.heads / s.kv_heads, 1l)
    let wave = kv_block_codec(kept_as) ? cud_attn_wave_blk() : cud_attn_wave()
    return wave > 0l ? attn_wave_nsplit(wave, groups, DA_NSPLIT_MAX) : da_nsplit(s.heads, int64(g_cud.sm_count))
}

//! what keeps this driver from serving a file it can read; no card is asked
def refuse_qwen35_cuda(f : Qwen35File; drafts : int64 = 0l) : string {
    var why = refuse_round(f, drafts)
    why = empty(why) ? refuse_qwen35_card(f, "CUDA", CUD_ROW_UNIT) : why
    return empty(why) ? refuse_norm(f.shape.dim) : why
}

//! ... and where it drafts: the gates have room for `GATE_ROWS` rows, and a round takes `PASS_ROWS` of them for each deltanet
def private refuse_round(f : Qwen35File; drafts : int64) : string {
    let deltanets = layers_of(f, true)
    return drafts > 0l && deltanets * PASS_ROWS > GATE_ROWS ? "{deltanets} deltanets: up to {GATE_ROWS / PASS_ROWS} are served where tokens are drafted" : ""
}

//! `rows` rows' scratch of a pass, a step's or a window's
def private lay_pass(var b : CudBump; m : Qwen35Cuda; most : MulRun) : PassSpans {
    let s = m.shape
    let n = most.step ? most.rows : padded_rows(most.rows)
    var norms, outs, downs, pairs : CudForms
    norms.floats = m.drafts > 0l
    if (m.head) {
        norms = mul_forms_most(m.k, m.head_kv, most) | CudForms.floats
        pairs = mul_forms_most(m.k, m.join, most) | CudForms.floats
    }
    for (y, l in m.layers, count()) {
        norms |= forms_most(m, int64(l), most) | mul_forms_most(m.k, y.gated, most)
        outs |= mul_forms_most(m.k, y.out, most)
        downs |= mul_forms_most(m.k, y.down, most)
    }
    if (most.step) {
        norms |= mul_forms_most(m.k, m.table_out, most)
    }
    outs.floats = true
    var p = PassSpans()   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
    p.cossin = take_floats(b, n, s.rope)
    p.x = take_floats(b, n, s.dim)
    p.y = take_floats(b, n, s.dim)
    p.normed = take_x(b, n, s.dim, norms)
    p.att = take_x(b, n, max(q_dim(s), value_dim(s)), outs)
    let round_rows = m.drafts > 0l && !most.step ? layers_of(m.file, true) * m.round_room : 0l     // of every deltanet at once: `round_base`
    p.rows_in = take_floats(b, 1l, max(n * max(2l * q_dim(s) + (most.step ? 2l * kv_dim(s) : 0l), conv_dim(s) + value_dim(s)), round_rows * conv_dim(s)))
    if (!most.step || kv_block_codec(m.kept_as)) {
        p.keys = take_floats(b, n, 2l * kv_dim(s))
    }
    if (!most.step) {
        p.conv = take_floats(b, max(n, round_rows), conv_dim(s))
        p.chunks = take(b, uint64(((n + int64(DN_CHUNK_C) - 1l) / int64(DN_CHUNK_C) + m.pass_rows) * s.value_heads * int64(DNC_REC_Q)) * 16ul)
    }
    p.gate = take_floats(b, n, max(s.ffn, s.dim))
    p.up = take_floats(b, n, max(s.ffn, s.dim))
    p.hidden = take_x(b, n, s.ffn, downs)
    if (m.head) {
        p.pairs = take_x(b, n, 2l * s.dim, pairs)
        p.head_cossin = take_floats(b, n, s.rope)
    }
    return p
}

def private forms_most(m : Qwen35Cuda; l : int64; most : MulRun) : CudForms {
    let y & = unsafe(m.layers[l])
    var forms = mul_forms_most(m.k, y.ins, most)
    if (y.f32_gates != 0ul) {
        forms |= most.step ? CudForms.floats : CudForms.half
    } elif (y.deltanet) {
        forms |= mul_forms_most(m.k, y.gates, most)
    }
    return forms
}

def private lay_step(var b : CudBump; m : Qwen35Cuda) : StepSpans {
    let s & = unsafe(m.shape)
    let rows = m.pass_rows
    var e : StepSpans   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
    e.tok = take(b, uint64(rows * TOK_META_BYTES))
    e.parts = take_floats(b, 1l, part_floats(s, m.pass_pieces, rows) + rows * s.heads)
    e.logits = take_floats(b, rows, s.vocab)
    e.slice_max = take_floats(b, rows, int64(CLS_ARGMAX_CHUNKS))
    e.slice_id = take_floats(b, rows, int64(CLS_ARGMAX_CHUNKS))
    e.pick = take_floats(b, rows, 1l)
    if (m.head) {
        e.lasts = take_floats(b, rows, s.dim)
        e.head_tok = take(b, uint64(rows * TOK_META_BYTES))
        e.ids = take_floats(b, rows, 1l)
    }
    return e
}

def private each_mul(m : Qwen35Cuda; blk : block<(what : CudMul) : void>) {
    invoke(blk, m.table_out)
    if (m.drafts > 0l) {
        invoke(blk, m.likely)
    }
    if (m.head) {
        invoke(blk, m.join)
        invoke(blk, m.head_kv)
    }
    if (m.block_drafter != null) {
        m.block_drafter.each_mul(blk)
    }
    for (y in m.layers) {
        invoke(blk, y.ins)
        if (!empty(y.gates.planes)) {
            invoke(blk, y.gates)
        }
        invoke(blk, y.out)
        invoke(blk, y.gated)
        invoke(blk, y.down)
    }
}

//! the scratch's bytes, or the spans themselves once `b` has an address
def private lay_scratch(var m : Qwen35Cuda; var b : CudBump) {
    let fork = b.bytes
    m.w = lay_pass(b, m, window_rows(WINDOW))
    if (m.tower != null) {              // its scratch lies over the window's: `window` encodes its pictures before it writes any of its own
        let end = b.bytes
        b.bytes = fork
        m.tower.lay_scratch(b)
        b.bytes = max(b.bytes, end)
        m.tower.made = take_floats(b, padded_rows(m.tower.cap), m.shape.dim)
        m.seen = take_floats(b, WINDOW, m.shape.dim)
    }
    m.d = lay_pass(b, m, step_rows(m.pass_rows))
    m.e = lay_step(b, m)
    if (m.kept_as == KVDtype.tq4) {
        m.signs = take_floats(b, 1l, KV_TQ4_SIGNS)
    }
    var most = 0ul
    each_mul(m) $(what) {
        most = max(most, mul_scratch(m.k, what))
    }
    m.muls = take(b, most)
    if (m.block_drafter != null) {
        m.block_drafter.blocks_a_pass = m.wide_steps ? max(BLOCK_ROWS / m.block_drafter.shape.rows, 1l) : 1l
        m.block_drafter.lay_scratch(b, m.k, WIDE_TEAM, m.pass_rows, WINDOW, m.likely)
        m.block_drafter.muls = m.muls
    }
}

//! a layer's multiplies and norms. `steps_only` = no prompt's window goes through it
def private lay_layer(var m : Qwen35Cuda; y : Qwen35Layer; steps_only : bool = false) : LayerMuls {
    var l = LayerMuls(deltanet = y.deltanet, nth = y.nth, attn_norm = m->norm(y.attn_norm), ffn_norm = m->norm(y.ffn_norm), decay_first = y.decay_first)
    l.out <- cud_mul(m.k, [m->plane(y.o)], steps_only)
    l.gated <- cud_mul(m.k, [m->plane(y.gate), m->plane(y.up)], steps_only)
    l.down <- cud_mul(m.k, [m->plane(y.down)], steps_only)
    if (y.deltanet) {
        l.ins <- cud_mul(m.k, [m->plane(y.q), m->plane(y.k)])
        if (m.file.weights.planes[y.v].norm) {
            l.f32_gates = m->norm(y.v)
        } else {
            l.gates <- cud_mul(m.k, [m->plane(y.decay_first ? y.v : y.later), m->plane(y.decay_first ? y.later : y.v)])
        }
        l.own = delta_numbers(m.shape, y.nth)
    } else {
        l.ins <- cud_mul(m.k, [m->plane(y.q), m->plane(y.k), m->plane(y.v)], steps_only)
        let q = m->norm(y.q_norm)
        let k = m->norm(y.k_norm)
        l.head_norms = min(q, k)
        l.q_norm = uint((q - min(q, k)) / 4ul)
        l.k_norm = uint((k - min(q, k)) / 4ul)
    }
    return <- l
}

//! the multiplies of the file's planes, and where a deltanet's own numbers go
def private lay_layers(var m : Qwen35Cuda) {
    let f & = unsafe(m.file)
    m.table_in = m->plane(f.embed)
    m.table_out <- cud_mul(m.k, [m->plane(f.head)], true)
    m.out_norm = m->norm(f.out_norm)
    m.layers |> reserve(long_length(f.layers) + 1l)
    for (y in f.layers) {
        m.layers |> emplace(lay_layer(m, y))
    }
    if (m.drafts > 0l) {
        var ids = m->plane(f.head)
        ids.d = draft_ids(m.shape, -1l)
        m.likely <- cud_mul(m.k, [ids], true)
    }
    if (m.block_drafter != null) {
        m.block_drafter.lay_weights(m.k)
    }
    if (m.tower != null) {
        m.tower.lay_weights()
    }
    if (m.head) {
        let own & = unsafe(f.drafter)
        m.layers |> emplace(lay_layer(m, own.layer, true))
        m.join <- cud_mul(m.k, [m->plane(own.join)])
        m.head_kv <- cud_mul(m.k, [m->plane(own.layer.k), m->plane(own.layer.v)])
        m.token_norm = m->norm(own.token_norm)
        m.row_norm = m->norm(own.row_norm)
        m.head_norm = m->norm(own.out_norm)
    }
    m.history_at = history_start(m.shape, f)
}

//! the deltanets' own numbers to where their kernels read them
def private put_numbers(m : Qwen35Cuda) : bool {
    var ok = true
    for (y, l in m.file.layers, m.layers) {
        continue if (!y.deltanet)
        for (plane, to in [y.conv, y.out_norm, y.decay, y.decay_bias], [l.own.taps, l.own.out_norm, l.own.decay, l.own.bias]) {
            ok &&= cuda_memcpy_dtod(m.floats + uint64(to) * 4ul, m->norm(plane), uint64(m.file.weights.planes[plane].values) * 4ul, m.s)
        }
    }
    return ok
}

//! the signs of tq4's rotation to where its kernels read them
def private put_signs(m : Qwen35Cuda) : bool {
    return true if (m.kept_as != KVDtype.tq4)
    var inscope signs : array<float>
    tq4_fill_signs(signs, KV_TQ4_SIGNS)
    return cuda_memcpy_htod(m.signs, unsafe(addr<void?>(signs[0])), uint64(KV_TQ4_SIGNS) * 4ul, m.s) && cud_sync()
}

//! the bytes of every weight image: the model's, its block drafter's and its tower's
def private weight_bytes(m : Qwen35Cuda) : uint64 => (dev_image_bytes(m.file.weights) + (m.block_drafter == null ? 0ul : dflash_image_bytes(m.block_drafter.file))
    + (m.tower == null ? 0ul : tower_image_bytes(m.tower.file)))

//! the card's memory for each of them, `image` in all of the `free` bytes it has to give; "" = it is there
def private take_weights(var m : Qwen35Cuda; image, free : uint64) : string {
    let why = refuse_weights(image, free)
    return why if (!empty(why))
    m.weights = cuda_mem_alloc(dev_image_bytes(m.file.weights))
    if (m.block_drafter != null) {
        m.block_drafter.weights = cuda_mem_alloc(dflash_image_bytes(m.block_drafter.file))
    }
    if (m.tower != null) {
        m.tower.weights = cuda_mem_alloc(tower_image_bytes(m.tower.file))
    }
    let taken = m.weights != 0ul && (m.block_drafter == null || m.block_drafter.weights != 0ul) && (m.tower == null || m.tower.weights != 0ul)
    return taken ? "" : "the card refused the {int64(image >> 20ul)} MB of the weights"
}

//! each of them copied to the card; false = a copy failed
def private land_weights(var m : Qwen35Cuda) : bool =>
    (land_cud_image(m.file.weights, m.weights, m.s) && put_numbers(m) && put_signs(m) && (m.block_drafter == null || m.block_drafter.land(m.s))
        && (m.tower == null || land_cud_image(m.tower.file.weights, m.tower.weights, m.s)))

//! how many rows a decode pass may have, by how many streams there are and who may draft
def private size_passes(var m : Qwen35Cuda; how : LlmSettings) {
    m.wide_steps &&= m.drafts > 0l && how.streams != 1l
    m.round_room = m.wide_steps ? PASS_ROWS : STEP_ROWS
    m.pass_rows = m.wide_steps || streams_of(mem_ask(how)) > STEP_ROWS ? PASS_ROWS : STEP_ROWS
    m.pass_pieces = m.kept_as != KVDtype.f16 ? 0l : ROUND_PIECES_MOST * (m.wide_steps ? PASS_ROWS : m.drafts == 0l ? STEP_ROWS : ROUND_ROWS)     // the tile reads halves
}

//! the zeros behind the last stream's rows, which a prompt's attention may load whole rows of and unpacking blocks a word
def private rows_slack(m : Qwen35Cuda) : uint64 => uint64(RDEC_MIR_SLACK_ROWS) * row_bytes(m.shape, m.kept_as)

//! ... and those behind the copy in halves of one stream's
def private shadow_slack(m : Qwen35Cuda) : uint64 => uint64(RDEC_MIR_SLACK_ROWS) * shadow_token_bytes(m.shape, m.kept_as)

def private rows_bytes(m : Qwen35Cuda) : uint64 => uint64(m.plan.streams * m.plan.ctx) * 2ul * uint64(m.attentions) * row_bytes(m.shape, m.kept_as) + rows_slack(m)

def private shadow_bytes(m : Qwen35Cuda) : uint64 => uint64(m.plan.ctx) * shadow_token_bytes(m.shape, m.kept_as) + shadow_slack(m)

//! a row nobody wrote yet is zeros: the attention weighs it at nothing, and a NaN there would stay one
def private clear_rows(m : Qwen35Cuda) : bool =>
    cuda_memset_d8(m.rows_at, 0u8, rows_bytes(m), m.s) && (m.shadow == 0ul || cuda_memset_d8(m.shadow, 0u8, shadow_bytes(m), m.s))

//! the streams' rows, `places` states and `lent` more, and what goes with them; false = the card refused some
def private take_streams(var m : Qwen35Cuda; places, lent : int64) : bool {
    let s & = unsafe(m.shape)
    m.rows_at = cuda_mem_alloc(rows_bytes(m))
    m.states = cuda_mem_alloc(uint64(places + lent) * state_bytes(s, m.file))
    m.floats = cuda_mem_alloc(uint64(m.history_at) * 4ul + uint64(places + lent) * history_bytes(s, m.file))
    var whole = m.rows_at != 0ul && m.states != 0ul && m.floats != 0ul
    if (kv_block_codec(m.kept_as)) {
        m.shadow = cuda_mem_alloc(shadow_bytes(m))
        whole &&= m.shadow != 0ul
    }
    if (m.head) {
        m.lasts = cuda_mem_alloc(uint64(places * s.dim) * 4ul)
        whole &&= m.lasts != 0ul
    }
    return whole
}

//! everything there is to allocate, and the weights onto the card
def private settle(var m : Qwen35Cuda; how : LlmSettings) : string {
    let s & = unsafe(m.shape)
    let free = cud_plan_room()
    let image = weight_bytes(m)
    var why = take_weights(m, image, free)
    if (!empty(why)) return why
    lay_layers(m)
    each_mul(m) $(what) {
        why = empty(why) ? refuse_mul(m.k, what, STEP_ROWS) : why
    }
    if (m.tower != null && empty(why)) {
        why = m.tower.refuse_kernels()
    }
    if (!empty(why)) return why
    m.wide_steps = takes_wide_steps(m)
    size_passes(m, how)
    var counted = CudBump()
    lay_scratch(m, counted)
    let lent = m.drafts > 0l ? 1l : 0l          // the state a round reads
    m.plan = plan_card(m.file, how, free, image + counted.bytes + uint64(m.history_at) * 4ul + rows_slack(m) + shadow_slack(m), m.head, m.block_drafter == null ? 0ul : dflash_ring_bytes(m.block_drafter.shape), lent, [unpacks = true])
    if (!empty(m.plan.why)) return m.plan.why
    let places = m->own_places()
    m.image |> resize(state_places(m.plan))
    m.segs |> reserve(m.pass_rows)
    m.marks |> reserve(m.pass_rows * KEEP_INSIDE)
    m.ends_team |> reserve(STEP_ROWS)
    m.ends_saves |> reserve(STEP_ROWS)
    m.scratch = cuda_mem_alloc(counted.bytes)
    let kept = take_streams(m, places, lent)
    m.sides = m.drafts == 0l || get_platform_name() == "windows" ? 0 : int(min(m.plan.streams, m->team_most())) - 1
    let queued = cud_ensure_sides(m.sides)
    let ringed = m.block_drafter == null || m.block_drafter.take_rings(m.plan.streams, m.plan.extra_checkpoints)
    var oom = false
    if (m.plan.extra_tokens > 0l) {
        let bytes = m->extra_at(m.plan.extra_checkpoints, 0ul)         // `extra` is still 0: the address past the last state is the size
        if (m.plan.extra_place == ExtraPlace.host) {
            m.extra_mem = cud_mapped_make(oom, int64(bytes))
            m.extra = m.extra_mem.dev
        } else {
            m.extra = cuda_mem_alloc(bytes)
        }
        if (oom || m.extra == 0ul) return "the {int64(m.plan.extra_bytes >> 20ul)} MB of the extra cache were refused {m.plan.extra_place == ExtraPlace.host ? "in main memory" : "on the card"}"
    }
    m.desk_in = cud_mapped_make(oom, desk_in_bytes(s, m.pass_rows) + (m.head ? m->head_desk_bytes() : WIDE_TEAM * STEP_ROWS * 4l))
    m.desk_out = cud_mapped_make(oom, desk_out_bytes(s, m.pass_rows) + WIDE_TEAM * PICKED_WORDS * 4l)
    if (oom || !queued || !ringed || !kept || m.scratch == 0ul) {
        return "the card refused the {int64(m.plan.gpu_bytes >> 20ul)} MB of the plan: {cuda_last_error()}"
    }
    if (m.tower != null) {
        why = m.tower.take_desk()
        if (!empty(why)) return why
        m.seen_at |> reserve(WINDOW)
    }
    var b = CudBump(base = m.scratch)
    lay_scratch(m, b)
    why = land_cud_kit(m.k)
    if (m.tower != null && empty(why)) {
        why = land_cud_kit(m.tower.kit)
    }
    if (!empty(why)) return why
    to_log(LOG_INFO, "qwen35 on cuda: {int64(m.plan.gpu_bytes >> 20ul)} MB of the {int64(free >> 20ul)} MB there are: weights {int64(image >> 20ul)}, scratch {int64(counted.bytes >> 20ul)}, streams {int64(m.plan.streams_bytes >> 20ul)}, extra cache {int64(m.plan.extra_bytes >> 20ul)}, {m.plan.checkpoints} checkpoints a stream\n")
    let landed = (land_weights(m) && clear_rows(m)
        && cuda_memset_d8(m.e.parts, 0u8, uint64(part_floats(s, m.pass_pieces, m.pass_rows) + m.pass_rows * s.heads) * 4ul, m.s) && cud_sync())
    return landed ? "" : "the weights did not reach the card: {cuda_last_error()}"
}

//! every plane has a kernel that takes a step of `PASS_ROWS` rows at once
def private takes_wide_steps(m : Qwen35Cuda) : bool {
    var inscope gaps : table<KqFmt; CudHas>
    each_mul(m) $(what) {
        note_missing(gaps, m.k, what, PASS_ROWS)
    }
    for (gap in values(gaps)) {
        return false if (gap.cores)
    }
    return true
}

def private slow_paths(m : Qwen35Cuda) : array<string> {
    var inscope gaps : table<KqFmt; CudHas>
    let team = min(m.plan.streams, m->team_most())
    let least = m.drafts > 0l ? min(m->round_rows(team), team * (m.drafts + 1l)) : STEP_ROWS    // a prompt's short end is a step's rows
    each_mul(m) $(what) {
        note_missing(gaps, m.k, what, clamp(m.plan.streams, least, m.pass_rows))
    }
    if (m.block_drafter != null) {
        m.block_drafter.each_mul() $(what) {
            note_missing(gaps, m.k, what, m.block_drafter.shape.rows)
        }
    }
    var out <- missing_lines(gaps)
    if (m.tower != null) {
        var inscope tower_gaps : table<KqFmt; CudHas>
        m.tower.each_mul() $(what) {
            note_missing(tower_gaps, m.tower.kit, what, 1l)
        }
        out |> push_from([for (line in missing_lines(tower_gaps)); "the tower, {line}"])
    }
    if (m.drafts > 0l && m.plan.streams > m->team_most() && m->team_most() < WIDE_TEAM) {
        out |> push("no kernel multiplies {PASS_ROWS} rows of every format at once: past {m->team_most()} streams nothing is drafted")
    }
    if (!m.far_ok) {
        out |> push("no kernel for one stream's step over many keys: the one for few keys walks them")
    }
    if (kv_block_codec(m.kept_as)) {
        out |> push("no kernel reads a prompt's keys in {m.kept_as}: each of its windows unpacks the stream's rows to halves first")
    }
    if (!empty(m.file.headless)) {
        out |> push("nothing is drafted: {m.file.headless}")
    }
    return <- out
}

// ===== the family's calls =====

//! the file as this driver serves it, its drafting head with it
def private open_file(path : string; how : LlmSettings; words : bool) : Qwen35File {
    let own = without_dflash(how)
    return <- open_to_draft(path, own, words, true) $(f) => refuse_qwen35_cuda(f, drafts_of(f.shape, own))
}

//! ... and the block drafter the settings name
def private open_drafter(how : LlmSettings; trunk : Qwen35File) : DflashFile {
    var f <- open_dflash_card(how, trunk.shape, "CUDA", CUD_ROW_UNIT)
    if (empty(f.why) && !empty(f.path)) {
        f.why = refuse_round(trunk, drafts_of(f.shape, how))
    }
    return <- f
}

def private image_of(f : Qwen35File) : ImageKind {
    var kind = IMAGE
    kind.beside = f.beside
    return kind
}

//! what keeps a card of compute capability `sm` from reading rows kept as `kv`: nvfp4's go through a convert of the FP4 rung
def refuse_rows(kv : KVDtype; sm : int) : string =>
    kv == KVDtype.nvfp4 && sm < FP4_RUNG_SM ? "keys and values kept as nvfp4 need a card of compute capability {FP4_RUNG_SM / 10}.{FP4_RUNG_SM % 10}, this one has {sm / 10}.{sm % 10}: tq4 is as small" : ""

def refuses_qwen35_cuda(path : string; how : LlmSettings) : string {
    var inscope file <- open_file(path, how, false)
    let why = refuse_opened(file, how)
    return why if (!empty(why))
    var inscope drafter <- open_drafter(how, file)
    return drafter.why if (!empty(drafter.why))
    var inscope tower <- open_tower_cuda(how, file.shape)
    return tower.why if (!empty(tower.why))
    return "" if (!cud_init())
    let unread = refuse_rows(kept_as(how), g_cud.sm)
    return empty(unread) ? refuse_unbaked(file, how, !empty(drafter.path), dflash_image_bytes(drafter) + tower_image_bytes(tower), ~0ul, cud_plan_room()) : unread
}

//! the images still to bake, or the model's where all of them stand
def qwen35_cuda_image(path : string; how : LlmSettings) : string {
    var inscope file <- open_file(path, how, false)
    return "" if (!empty(file.why))
    var inscope drafter <- open_drafter(how, file)
    var inscope tower <- open_tower_cuda(how, file.shape)
    let own = image_path(path, image_of(file))
    var missing : array<string>
    if (!dev_image_stands(file.weights, path, image_of(file))) {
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

def qwen35_cuda_image_ready(path : string; how : LlmSettings) : bool {
    var inscope file <- open_file(path, how, false)
    return false if (!empty(file.why) || !dev_image_stands(file.weights, path, image_of(file)))
    var inscope drafter <- open_drafter(how, file)
    var inscope tower <- open_tower_cuda(how, file.shape)
    return empty(drafter.why) && dflash_image_ready(drafter) && empty(tower.why) && tower_image_ready(tower)
}

def bake_qwen35_cuda(path : string; how : LlmSettings) : string {
    var inscope file <- open_file(path, how, false)
    let why = refuse_opened(file, how)
    return why if (!empty(why))
    var inscope drafter <- open_drafter(how, file)
    return drafter.why if (!empty(drafter.why))
    var inscope tower <- open_tower_cuda(how, file.shape)
    return tower.why if (!empty(tower.why))
    if (!dev_image_stands(file.weights, path, image_of(file))) {
        let failed = bake_dev_image(file.weights, path, image_of(file))
        return failed if (!empty(failed))
    }
    let failed = bake_dflash(drafter)
    return empty(failed) ? bake_tower(tower) : failed
}

//! the DFlash file the settings name, in place of the model's own drafting head; "" with none too
def private open_block_drafter(var m : Qwen35Cuda; how : LlmSettings) : string {
    var inscope f <- open_drafter(how, m.file)
    return f.why if (!empty(f.why) || empty(f.path))
    let why = serve_dflash(f)
    return why if (!empty(why))
    m.drafts = drafts_of(f.shape, how)
    m.head = false
    m.block_drafter = new Qwen35DflashCuda(shape = f.shape)
    m.block_drafter.file <- f
    return ""
}

//! the tower of the file the settings name; "" with none too
def private open_tower(var m : Qwen35Cuda; how : LlmSettings) : string {
    var inscope f <- open_tower_cuda(how, m.shape)
    return f.why if (!empty(f.why) || empty(f.path))
    let why = serve_tower(f)
    return why if (!empty(why))
    m.tower = tower_on_card(f, cap_of(how))
    return ""
}

//! the file at `path` served from this box's card; null = `why` says what keeps it from it
def load_qwen35_cuda(path : string; how : LlmSettings; var why : string&) : Qwen35Cuda? {
    var file <- open_file(path, how, true)
    why = refuse_opened(file, how)
    let drafts = drafts_of(file.shape, how)
    var m = new Qwen35Cuda(shape = file.shape, kept_as = kept_as(how), drafts = drafts, head = drafts > 0l)
    m.file <- file
    if (empty(why)) {
        why = open_block_drafter(*m, how)
    }
    if (empty(why)) {
        apply_box_profile_runtime()         // ahead of every kit: it copies the picks
        why = open_tower(*m, how)
    }
    if (empty(why)) {
        why = serve_dev_image(m.file.weights, path, image_of(m.file))
    }
    if (empty(why) && !m.head && m.file.shape.drafts) {
        drop_head(m.file)
    }
    m.attentions = attentions_of(m.file, m.head)
    if (empty(why)) {
        m.k <- make_cud_kit(WINDOW)
        m.s = m.k.stream
        why = empty(m.k.err) ? refuse_rows(m.kept_as, g_cud.sm) : m.k.err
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
    m.far_ok = m.kept_as == KVDtype.f16 && ensure_fa_khr_dec_h256_cls()       // it reads halves
    for (what in slow_paths(*m)) {
        log_slow_path("qwen35 on cuda", what)
    }
    m.cossin <- rope_table(m.file, m.plan.ctx)
    m.said = new Qwen35Text()
    m.said.said = unsafe(addr(m.file.words))
    m.book <- make_slots(m.plan, m.shape.vocab, false, OPENER)
    m.depths <- [for (_ in range64(m.plan.streams)); DraftDepth(worth = WORTH, next = m.drafts)]
    return m
}
