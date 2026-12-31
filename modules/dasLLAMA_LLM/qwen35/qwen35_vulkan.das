options gen2
options _dasllama_internal = true

module qwen35_vulkan shared public

require dasllama/dasllama_env   // the settings of the box: which rows a draft is picked from
require dasllama/dasllama_lint public
require dasllama/dasllama_box_runtime   // nolint:STYLE030,LINT019 - [init]-only: the box's file of races, which the profile reads and a load keeps its own in
require dasllama/dasllama_common   // the box profile
require dasllama/dasllama_gpu_kernels_common
require dasllama/dasllama_gpu_kernels_discrete
require dasllama/dasllama_gpu_knee   // rows_that_pay
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gpu_tier   // the layout of a landing
require dasllama/dasllama_gpu_rail   // RailBuf
require dasllama/dasllama_kernel_sources   // driver_sources_digest
require dasllama/dasllama_kqformat
require dasllama/dasllama_kv_codec   // tq4_fill_signs
require dasllama/dasllama_kv_dtype
require dasllama/dasllama_prefix   // context_weights_mark
require dasllama/dasllama_sampler
require dasllama/dasllama_vulkan_classes
require dasllama/dasllama_vulkan_common
require dasllama/dasllama_vulkan_mul
require dasllama/dasllama_vulkan_weight_image
require dasllama_llm/dasllama_context_file
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require dasllama_llm/dasllama_slots
require qwen35/qwen35_card
require qwen35/qwen35_dflash_vulkan
require qwen35/qwen35_file
require qwen35/qwen35_tower_vulkan
require daslib/fio
require daslib/linq
require daslib/math_bits   // uint_bits_to_float
require daslib/math_boost   // round_up
require daslib/module_path   // get_this_module_dir
require daslib/strings_boost
require math
require vulkan

//! Qwen3.5 on a Vulkan card. Every weight, every stream's K/V rows, deltanet states and checkpoints, and every scratch byte is on
//! the card and allocated at load. A pass is recorded into commands: a prompt's window as it comes, several streams side by side,
//! cut into a few commands so the card starts on the first layers while the host records the rest; a decode step once for each
//! shape of step, then sent again with its rows' tokens in the memory it reads. A state is stepped where it lies, so a stream has
//! one, and starts only where a state was left: after its last row, or at a checkpoint. Up to four streams take rounds together where
//! the file has a drafting head, or a DFlash file drafts in its place: tokens are drafted, then scored in one pass that leaves every
//! state as it was, and the rows that stood are scanned into the states after it.

let private IMAGE = ImageKind(family = "qwen35", home = "vulkan", version = 1ul, slab = VUL_SLAB)   //!< the version goes up with the order the planes are taken in
let private LAYERS_MOST = 8l            //! the layers of one command of a window
let private FEW_ROWS = 32l              //! the most rows a window multiplies as a step does: up to how many it does is raced (`Qwen35Vulkan.few_rows`)
let private FRAGMENT_ROWS = 16l         //! the rows of keys, and of values, the KHR attention loads at a time
let private TILE_PIECES_MOST = 64l      //! the pieces the prompt's kernel walks one row's keys in, a head; a round's rows take up to `DA_NSPLIT_MAX`
let private ROUND_ROWS = 8l             //! the rows a round scores: the card reads the weights once for them all, and past these the sums take longer than that
let private WORTH = 0.25                //! a draft that stands less often than this costs a round more than it gives

//! the bits of the buffers beside the scratch
let private ROWS_BIT = 1u << 31u
let private STATES_BIT = 1u << 30u
let private FLOATS_BIT = 1u << 29u
let private LASTS_BIT = 1u << 28u

struct private LayerMuls {
    deltanet : bool
    nth : int64
    f32_gates : RailBuf                 //! the two gates' weights where the file has them as floats, one after the other; none = `gates` multiplies them
    ins : VulMul = VulMul()             //! an attention's q, k and v; a deltanet's rows, then its output gate
    gates : VulMul = VulMul()           //! a deltanet's decay and write gates
    out : VulMul = VulMul()
    gated : VulMul = VulMul()
    down : VulMul = VulMul()
    attn_norm : RailBuf
    ffn_norm : RailBuf
    head_norms : RailBuf                //! the queries' and the keys' in one stretch, each `q_norm` and `k_norm` floats in
    q_norm : uint
    k_norm : uint
    decay_first : bool                  //! of the two gates in the file
    own : DeltaNumbers                  //! floats into `floats`
}

//! the scratch of a pass, of a window's rows or of a step's
struct private PassSpans {
    ids : RailBuf
    cossin : RailBuf
    x : RailBuf
    y : RailBuf
    normed : VulX = VulX()              //! what an attention, the feed-forward and the head read
    normed_delta : VulX = VulX()        //! ... and a deltanet: a window's halves stand apart there
    rows_in : RailBuf                   //! an attention's q, k and v; a deltanet's convolution's rows and its output gate
    keys : RailBuf                      //! a window's k rows; a step's, normed and roped, where the cache keeps blocks
    values : RailBuf                    //! ... its v rows
    tok : RailBuf                       //! ... and then where each of a window's rows goes
    head_tok : RailBuf                  //! ... and each of its drafting head's
    z : RailBuf                         //! a window's alone: a deltanet's output gate
    conv : RailBuf                      //! ... its rows past their convolution
    att : VulX = VulX()                 //! what an attention's output weights read
    att_delta : VulX = VulX()           //! ... and a deltanet's
    gate : RailBuf
    up : RailBuf
    hidden : VulX = VulX()
    pairs : VulX = VulX()               //! what the drafting head's layer starts from: a token's row and the model's before it, side by side
    head_cossin : RailBuf               //! ... and its rope: it stands a position behind the model's
}

//! what a step's launches read and leave beside the layers' rows
struct private StepSpans {
    tok : RailBuf
    parts : RailBuf                     //! the attention's partial sums, and past them its counters, which stand at zero between launches
    logits : RailBuf
    slice_max : RailBuf
    slice_id : RailBuf
    pick : RailBuf
    top_asks : RailBuf                  //! what each row asks of the kernel that picks its largest logits
    top : RailBuf[4]                    //! ... and those logits, the planes of a landing
    lasts : RailBuf                     //! the model's normed row before each of the step's rows, then those rows' own
    head_tok : RailBuf                  //! where the drafting head's rows stand
}

//! the kernel that takes a state over a window's rows
enum private Scan {
    chunks          //! sixteen rows at once, on matrix cores
    lanes           //! a row at a time, 32 lanes a subgroup
    rows            //! ... on any card
}

class Qwen35Vulkan : LlmModel {
    file : Qwen35File = Qwen35File()
    shape : Qwen35Shape
    k : VulKit = VulKit()
    s : VulCmd = VulCmd()               //! the command being recorded
    plan : MemPlan
    said : Qwen35Text?
    book : SlotBook = SlotBook()
    layers : array<LayerMuls>           //! the model's, then the drafting head's own
    table_in : DevPlane
    table_out : VulMul = VulMul()
    out_norm : RailBuf
    drafts : int64                      //! the most tokens drafted at once, 0 = there is no drafting
    depths : array<DraftDepth>          //! ... in each slot's next round
    guess : array<uint>                 //! a block drafter's drafts, and how sure it is of each: `STEP_ROWS` of both a stream
    head : bool                         //! the file's own drafting head drafts them
    block_drafter : Qwen35DflashVulkan? //! ... or a DFlash file does; null = none
    tower : Qwen35TowerVulkan?          //! what makes a picture into rows; null = the model takes none
    shown : int64                       //! the first prompt entry of the picture whose rows `tower.made` has; 0 = none
    seen : RailBuf                      //! a window's rows that are pictures', each where the window has it
    seen_at : array<range64>            //! ... which those are
    attentions : int64                  //! the layers with K/V rows, the head's among them where it drafts
    likely : VulMul = VulMul()          //! the rows of the output table a draft is picked from, the head's or a block drafter's: the lowest ids alone
    join : VulMul = VulMul()            //! the head's: a token's row and the model's before it into one
    head_kv : VulMul = VulMul()         //! ... its layer's keys and values alone
    token_norm : RailBuf
    row_norm : RailBuf
    head_norm : RailBuf
    owed : array<int64>                 //! the slots of the last step where the head drafts: the model's row of each lies in `StepSpans.lasts` alone
    weights : VulWeights = VulWeights()
    kept_as : KVDtype = KVDtype.f16     //! what the K/V rows are, the extra cache's too
    signs : RailBuf                     //! tq4's: the signs of its rotation
    kv : array<uint64>                  //! a buffer for each attention's keys, then for each one's values: slot after slot
    states : uint64                     //! the slots' own states, in halves
    kept : array<uint64>                //! ... and their checkpoints', `kept_each` in a buffer
    kept_each : int64
    extra_kv : array<uint64>            //! the extra cache's rows, a buffer for each of `kv`: on the card or in main memory, as its states are
    extra_kept : array<uint64>          //! ... and its states, `extra_each` in a buffer, each with all that goes with it (`extra_part`)
    extra_each : int64
    floats : uint64                     //! the deltanets' own numbers, a pass's two gates, then two images a place of the rows a convolution reaches back to
    floats_bytes : int64
    lasts : uint64                      //! the model's last row, normed, a place each: what the next draft is made from
    scratch : uint64
    image : array<int64>                //! which of its two images stands, a place each: a step reads one and writes the other
    w : PassSpans = PassSpans()
    d : PassSpans = PassSpans()
    e : StepSpans
    muls : RailBuf
    desk_in : HostBuf
    desk_out : HostBuf
    cossin : array<float>               //! the rope's rows, a position each: its cosines, then its sines
    segs : array<Segment>
    marks : array<Mark>                 //! the checkpoints left on the way through their rows
    steps : table<int64; VkCommandBuffer>
    idle : array<VkCommandBuffer>
    spent : array<VkCommandBuffer>      //! sent, and not known to be done
    rehearsing : bool                   //! commands are recorded and not sent
    few_rows : int64                    //! a window of no more rows multiplies as a step does
    khr : bool                          //! a prompt's attention is on the KHR matrix cores, not on the vendor's own
    scan : Scan
    few_scan : Scan                     //! ... and over a round's few, which may leave the state as it was
    far_ok : bool                       //! there is a kernel that reads keys as a prompt's does, for one row over many
    round_past : int64                  //! ... and for a round's rows, which take it over more keys than these
    top_ok : bool                       //! ... and one that picks a row's largest logits out

    def override const info : LlmInfo =>
        LlmInfo(family = "qwen35", home = "vulkan", ctx = plan.ctx, max_streams = plan.streams, prefill_cap = WINDOW, prefill_joint = true, cuts_media = true, picks_top = top_ok, keeps_unclosed = true, shares_filed = true,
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

    //! every launch of a command sees what the ones ahead of it wrote
    def open_cmd {
        if (empty(idle)) {
            s.raw = alloc_transient_cmd()
        } else {
            s.raw = idle[length(idle) - 1]
            idle |> pop()
        }
        s.h = cmd_open(s.raw, true)
        cmd_full_barrier(s.raw)
    }

    //! the open command to the card; `last` = `await_card` comes next
    def send_cmd(last : bool) {
        panic("qwen35 on vulkan: the card has no kernel for {gone_kernels()}") if (!rehearsing && !empty(s.gone))
        cmd_close(s.raw)
        if (!rehearsing) {
            if (last) {
                submit_nowait(s.raw)
            } else {
                submit_nofence(s.raw)
            }
        }
        spent |> push(s.raw)
    }

    //! until the card is done with everything sent
    def await_card {
        if (!rehearsing) {
            wait_fence()
        }
        idle |> push_from(spent)
        spent |> clear()
    }

    def const gone_kernels : string => join([for (what in keys(s.gone)); what], ", ")

    def carry(from, to : RailBuf; bytes : int64) {
        dasllama_vulkan_mul::carry(s, from, to, bytes)
    }

    def override begin(var ask : StreamAsk) : BeginAnswer {
        let had = empty(ask.spans) || ask.no_cache ? 0l : best_opening(book, ask.prompt).rows
        let taken = admit_pictures(ask.spans, picture_most(), had)
        return taken if (taken.state != BeginState.ok)
        var inscope start <- begin_stream(book, ask)
        if (start.answer.state == BeginState.ok) {
            drop_cached_pixels(book.slots[start.slot].ask.spans, start.from.rows)
            vk_as(k.own) $ {
                take_opening(start)
            }
        }
        return start.answer
    }

    //! What the slot had goes to the extra cache, then the opening's rows and the state after them into the slot; an empty opening
    //! starts from nothing
    def take_opening(o : Start) {
        let in_place = o.from.rows != 0l && o.slot == o.from.slot && o.from.save < 0l
        return if (in_place && empty(o.away.rows) && empty(o.away.states))
        open_cmd()
        settle_owed()
        for (r in o.away.rows) {
            copy_rows(o.slot, r.slot_row, -1l, r.cache_row, r.rows)
        }
        for (m in o.away.states) {
            copy_state(state_place(plan, o.slot, m.save), state_place(plan, -1l, m.place))
            if (block_drafter != null) {
                copy_ring(o.slot, ring_place(plan, -1l, m.place), m.at)
            }
        }
        cmd_full_barrier(s.raw)
        if (o.from.rows == 0l) {
            let place = state_at(o.slot)
            cmd_fill_zero(s.raw, place.dev, place.off, place.bytes)
            let ahead = history_at(o.slot)
            cmd_fill_zero(s.raw, ahead.dev, ahead.off, ahead.bytes)
            if (head) {
                cmd_fill_zero(s.raw, lasts, last_at(o.slot).off, last_at(o.slot).bytes)
            }
            if (block_drafter != null) {
                block_drafter.seen[o.slot] = DflashSeen()
            }
        } elif (!in_place) {
            let stands = state_place(plan, o.from.slot, o.from.save)
            for (r in o.back) {
                copy_rows(-1l, r.cache_row, o.slot, r.slot_row, r.rows)
            }
            if (o.from.slot >= 0l && o.slot != o.from.slot) {
                copy_rows(o.from.slot, 0l, o.slot, 0l, o.from.rows)
            }
            if (block_drafter != null) {
                copy_ring(ring_place(plan, o.from.slot, o.from.save), o.slot, o.from.rows)
            }
            if (o.save >= 0l) {
                copy_state(stands, state_place(plan, o.slot, o.save))
                cmd_full_barrier(s.raw)
            }
            copy_state(stands, o.slot)
        }
        send_copy()
    }

    //! The open command, copies alone, to the card. What reads them is sent behind them, so they are waited for only once as many
    //! commands are out as there are streams: streams that end with none of their prompt read send nothing else
    def send_copy {
        let full = long_length(spent) >= plan.streams
        send_cmd(full)
        if (full) {
            await_card()
        }
    }

    //! the block drafter's rows for whoever goes on from row `at`; `from` and `to` are places (`ring_place`)
    def copy_ring(from, to, at : int64) {
        let has = seen_from(block_drafter.seen[from], at, block_drafter.shape.window)
        block_drafter.seen[to] = has
        return if (from == to || has.lo >= has.to)
        for (half in range64(2l)) {
            copy_part(ring_half(from, half), ring_half(to, half))
        }
    }

    //! a place's ring, `ring_place`'s: its keys, or its values
    def const ring_half(place, half : int64) : RailBuf {
        let bytes = int64(dflash_ring_bytes(block_drafter.shape)) / 2l
        return RailBuf(dev = half == 0l ? block_drafter.keys : block_drafter.values, bytes = bytes, off = place * bytes) if (place < plan.streams)
        return extra_part(place - plan.streams, extra_ring_at() + half * bytes, bytes)
    }

    //! `bytes` of state `nth` of the extra cache from byte `at` on: the state, both images of its history, the model's last row, the drafter's ring
    def const extra_part(nth, at, bytes : int64) : RailBuf =>
        RailBuf(dev = extra_kept[nth / extra_each], bytes = bytes, bit = STATES_BIT, off = nth % extra_each * extra_bytes() + at)

    def const extra_last_at : int64 => int64(state_bytes(shape, file) + history_bytes(shape, file))
    def const extra_ring_at : int64 => extra_last_at() + (head ? shape.dim * 4l : 0l)
    def const extra_bytes : int64 => extra_ring_at() + (block_drafter == null ? 0l : int64(dflash_ring_bytes(block_drafter.shape)))

    //! the places of the slots' own states and checkpoints; the extra cache's are past them
    def const own_places : int64 => own_places(plan)

    def const state_at(place : int64) : RailBuf {
        let bytes = int64(state_bytes(shape, file))
        return RailBuf(dev = states, bytes = bytes, bit = STATES_BIT, off = place * bytes) if (place < plan.streams)
        return extra_part(place - own_places(), 0l, bytes) if (place >= own_places())
        let nth = place - plan.streams
        return RailBuf(dev = kept[nth / kept_each], bytes = bytes, bit = STATES_BIT, off = nth % kept_each * bytes)
    }

    //! the copy alone: what is ahead of it and behind it is the caller's to part
    def copy_state(from, to : int64) {
        return if (from == to)
        copy_part(state_at(from), state_at(to))
        copy_part(history_at(from), history_at(to))
        image[to] = image[from]
        if (head) {
            copy_part(last_at(from), last_at(to))
        }
    }

    //! the model's last row of a place
    def const last_at(place : int64) : RailBuf {
        let bytes = shape.dim * 4l
        return extra_part(place - own_places(), extra_last_at(), bytes) if (place >= own_places())
        return RailBuf(dev = lasts, bytes = bytes, bit = LASTS_BIT, off = place * bytes)
    }

    //! ... and that of row `r` of a step or a round
    def const row_last(r : int64) : RailBuf => rows_at(e.lasts, r, 1l, shape.dim * 4l)

    def copy_part(from, to : RailBuf) {
        cmd_copy_range(s.raw, from.dev, from.off, to.dev, to.off, from.bytes)
    }

    //! What the last step left in its scratch to the slots it is of, ahead of whatever else the open command does. Its launches see it
    def settle_owed {
        return if (empty(owed))
        for (slot, r in owed, count()) {
            copy_part(row_last(int64(r)), last_at(slot))
        }
        owed |> clear()
        cmd_full_barrier(s.raw)
    }

    //! `rows` rows of every attention layer from one slot to another; slot -1 is the extra cache
    def copy_rows(from, from_row, to, to_row, rows : int64) {
        for (nth in range64(2l * attentions)) {
            copy_part(slot_rows(nth, from, from_row, rows), slot_rows(nth, to, to_row, rows))
        }
    }

    //! `rows` rows of a slot in buffer `nth` of `kv`
    def const slot_rows(nth, slot, row, rows : int64) : RailBuf {
        let bytes = int64(row_bytes(shape, kept_as))
        return RailBuf(dev = extra_kv[nth], bytes = rows * bytes, bit = ROWS_BIT, off = row * bytes) if (slot < 0l)
        return RailBuf(dev = kv[nth], bytes = rows * bytes, bit = ROWS_BIT, off = slot_row(plan, slot, row) * bytes)
    }

    //! the streams' keys, or values, of one attention, and behind the last the zeros a prompt's attention may load rows of
    def const plane_bytes : int64 => plan.streams * plan.ctx * int64(row_bytes(shape, kept_as)) + plane_slack()
    def const plane_slack : int64 => RDEC_MIR_SLACK_ROWS * int64(row_bytes(shape, kept_as))

    //! the streams' rows of attention `nth`: their keys, or their values
    def const keys_of(nth : int64) : RailBuf => RailBuf(dev = kv[nth], bytes = plane_bytes(), bit = ROWS_BIT)
    def const values_of(nth : int64) : RailBuf => keys_of(attentions + nth)

    //! where a slot's rows start there, in what the kernels count them in: values, or blocks
    def const region(slot : int64) : uint => uint(slot_row(plan, slot, 0l) * kv_row_units(kept_as, kv_dim(shape)))

    //! the streams' states of deltanet `nth`, each `state_bytes` past the one ahead
    def const states_of(nth : int64) : RailBuf {
        let ahead = nth * int64(layer_state_bytes(shape))
        return RailBuf(dev = states, bytes = plan.streams * int64(state_bytes(shape, file)) - ahead, bit = STATES_BIT, off = ahead)
    }

    def const all_floats : RailBuf => RailBuf(dev = floats, bytes = floats_bytes, bit = FLOATS_BIT)

    //! both images of a place's history
    def const history_at(place : int64) : RailBuf {
        let bytes = int64(history_bytes(shape, file))
        return extra_part(place - own_places(), int64(state_bytes(shape, file)), bytes) if (place >= own_places())
        return RailBuf(dev = floats, bytes = bytes, bit = FLOATS_BIT, off = history_start(shape, file) * 4l + place * bytes)
    }

    def const plane(i : int) : DevPlane => vul_plane_at(file.weights, weights, i)
    def const norm(i : int) : RailBuf => vul_norm_at(file.weights, weights, i)

    def override end(id : int64; how : StreamEnd) : void {
        end_stream(book, id, how)
    }

    def override drop_all : void {
        end_all(book)
    }

    // ===== a finished conversation in a file =====

    //! the bytes of a state's history in a file: of its two images the one that stands
    def const standing_bytes : int64 => layers_of(file, true) * history_floats(shape) * 4l

    def const context_cut : ContextCut => ContextCut(mark = context_weights_mark(f32_at(file.weights, file.out_norm), shape.dim) ^ int64(hash("qwen35 vulkan")), kept_as = kept_as,
        drafter = block_drafter != null ? context_weights_mark(f32_at(block_drafter.file.weights, block_drafter.file.join_norm), shape.dim) : head ? context_weights_mark(f32_at(file.weights, file.drafter.row_norm), shape.dim) : 0l,
        planes = 2l * attentions, row_bytes = int64(row_bytes(shape, kept_as)), state_bytes = int64(state_bytes(shape, file)) + standing_bytes() + (head ? shape.dim * 4l : 0l),
        ring_row_bytes = block_drafter == null ? 0l : block_drafter->ring_row_bytes(), ring_rows = block_drafter == null ? 0l : block_drafter.shape.window)

    //! where a conversation of slot `slot` lies on the card, in the order a file has it
    def each_part(slot : int64; talk : KeptContext; blk : block<(at : RailBuf) : void>) {
        for (nth in range64(2l * attentions)) {
            invoke(blk, slot_rows(nth, slot, 0l, long_length(talk.rows)))
        }
        if (talk.ring_lo < talk.ring_to) {
            block_drafter->each_kept(slot, talk.ring_lo, talk.ring_to, blk)
        }
        for (one in talk.states) {
            let place = state_place(plan, slot, one.save)
            invoke(blk, state_at(place))
            for (nth in range64(layers_of(file, true))) {
                let bytes = history_floats(shape) * 4l
                invoke(blk, RailBuf(dev = floats, bytes = bytes, bit = FLOATS_BIT, off = history_at(place).off + (2l * nth + image[place]) * bytes))
            }
            if (head) {
                invoke(blk, last_at(place))
            }
        }
    }

    //! `at` a desk's worth at a time: a piece of it, and as many bytes of the desk
    def each_piece(at : RailBuf; blk : block<(piece, through : RailBuf) : void>) {
        let most = desk_out_bytes(shape)
        var done = 0l
        while (done < at.bytes) {
            let n = min(at.bytes - done, most)
            invoke(blk, RailBuf(dev = at.dev, bytes = n, bit = at.bit, off = at.off + done), RailBuf(dev = desk_out.buf, bytes = n))
            done += n
        }
    }

    //! a copy to the desk or off it, and the card done with everything sent
    def copy_now(from, to : RailBuf) {
        vk_as(k.own) $ {
            open_cmd()
            settle_owed()
            copy_part(from, to)
            send_cmd(true)
        }
        await_card()
    }

    //! The drafting head's rows of a conversation's last token are none of its own, for want of the token after it: an earlier conversation's
    //! may lie there, or what a round made of a neighbour's token. No file is to have them, and the next turn writes them
    def clear_last_head_rows(slot, rows : int64) {
        return if (!head)
        vk_as(k.own) $ {
            open_cmd()
            settle_owed()
            for (nth in [attentions - 1l, 2l * attentions - 1l]) {
                let at = slot_rows(nth, slot, rows - 1l, 1l)
                cmd_fill_zero(s.raw, at.dev, at.off, at.bytes)
            }
            send_cmd(true)
        }
        await_card()
    }

    def override context_save(path : string) : ContextFile {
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
            each_part(slot, talk) $(at) {
                each_piece(at) $(piece, through) {
                    copy_now(piece, through)
                    out.bytes += write_bytes(f, desk_out.mapped, piece.bytes)
                }
            }
            if (out.bytes != context_bytes(cut, talk)) {
                out.why = "'{path}' took {out.bytes} of {context_bytes(cut, talk)} bytes: the disk is full, or the write failed"
            }
        }
        return <- out
    }

    def override context_restore(path : string) : ContextFile {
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
            vk_as(k.own) $ {
                take_opening(start)
            }
            var left = 0l
            each_part(start.slot, talk) $(at) {
                each_piece(at) $(piece, through) {
                    left += piece.bytes - read_bytes(f, desk_out.mapped, piece.bytes)
                    copy_now(through, piece)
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

    //! the forms of its normed rows layer `l` reads
    def const forms_in(l : int64; run : MulRun) : VulForms {
        let y & = unsafe(layers[l])
        var forms = mul_forms(y.ins, run)
        if (y.f32_gates.dev != 0ul) {
            forms.floats = true
        } elif (y.deltanet) {
            forms |= mul_forms(y.gates, run)
        }
        return forms
    }

    def const rows_for(l : int64; p : PassSpans) : VulX => layers[l].deltanet ? p.normed_delta : p.normed

    //! what layer `l` left for its output weights through them and its feed-forward, each onto x; x's norm under `norm` lands `to` `forms`
    def rest(l : int64; p : PassSpans; run : MulRun; norm : RailBuf; forms : VulForms; to : VulX) {
        let y & = unsafe(layers[l])
        run_mul_onto(s, k, y.out, run, y.deltanet ? p.att_delta : p.att, p.y, p.x, y.ffn_norm, shape.eps, mul_forms(y.gated, run), p.normed, muls)
        run_gated(s, k, y.gated, ACT_SILU, run, p.normed, p.gate, p.up, mul_forms(y.down, run), p.hidden, muls)
        run_mul_onto(s, k, y.down, run, p.hidden, p.y, p.x, norm, shape.eps, forms, to, muls)
    }

    //! a deltanet's decay and write gates off its normed rows, into `floats`, their first row the `base`th there
    def gates(l : int64; p : PassSpans; run : MulRun; base : int64 = 0l) {
        let y & = unsafe(layers[l])
        let nvh = uint(shape.value_heads)
        let past = base * shape.value_heads
        let first = (y.decay_first ? DECAY_AT : WRITE_AT) + uint(past)
        let second = (y.decay_first ? WRITE_AT : DECAY_AT) + uint(past)
        if (y.f32_gates.dev == 0ul) {
            let bytes = (WINDOW + WINDOW_PAD) * shape.value_heads * 4l      // one place whatever the rows: a set is made once
            run_mul(s, k, y.gates, run, p.normed_delta, [VulY(at = rows_at(all_floats(), int64(DECAY_AT) * 4l, bytes, 1l), from = past, stride = shape.value_heads),
                VulY(at = rows_at(all_floats(), int64(WRITE_AT) * 4l, bytes, 1l), from = past, stride = shape.value_heads)], muls)
        } elif (run.step) {
            var at = seat_router_gemv_cls(fixed_array(y.f32_gates, p.normed_delta.floats, all_floats(), out_norm))
            var pc = GkRouterArgs(ne = uint(2l * shape.value_heads), dim = uint(shape.dim), obase = first, ne_split = nvh, obase_split = second, ncols = uint(run.rows))
            router_enc_cols(false, s.raw, s.h, at, pc, 2l * shape.value_heads)
        } else {
            var at = seat_dn_ba_cls(fixed_array(y.f32_gates, p.normed_delta.floats, all_floats()))
            var pc = DnBaArgs(npos = uint(run.rows), dim = uint(shape.dim), nvh = nvh, xstride = uint(shape.dim), obase_b = first, obase_g = second, ostride = nvh)
            enc_dn_ba_cls(s.raw, s.h, at, pc, dn_ba_wgs(run.rows, shape.value_heads))
        }
    }

    def override prefill(asks : array<PrefillAsk>) : void {
        segs |> clear()
        marks |> clear()
        var used = 0l
        for (a in asks) {
            let slot = held(book, a.id)
            var st & = unsafe(book.slots[slot])
            var left = a.rows
            while (left > 0l) {
                let start = long_length(st.rows)
                // a card that shares the host's memory has a watchdog: one launch over many keys takes fewer rows
                let most = vk_pf_window_rows(WINDOW, start, kv_dim(shape))
                let n = min(left, min(WINDOW - used, most))
                let mark0 = length(marks)
                let save = feed_prompt(st, n, a.keep_at, marks)
                segs |> push(Segment(slot = slot, row0 = used, rows = n, start = start, ends = start + n == long_length(st.ask.prompt), save = save, marks = range(mark0, length(marks))))
                left -= n
                used += n
                if (used == WINDOW || n == most || long_length(segs) == STEP_ROWS) {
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
        lay_pictures()
        for (g in segs) {
            let prompt & = unsafe(book.slots[g.slot].ask.prompt)
            unsafe {
                var toks = reinterpret<uint?>(desk_in.mapped) + g.row0
                for (j in range64(g.rows)) {
                    toks[j] = uint(max(prompt[g.start + j], 0l))        // a picture's entry is no token: its row is laid over this one's
                }
            }
            rope_into(WINDOW * 4l, g.row0, g.slot, g.start, g.rows)
            if (head) {
                let skip = first_of(g)
                rope_into(desk_in_bytes(shape), g.row0 + skip, g.slot, g.start + skip - 1l, g.rows - skip)
            }
            if (kv_block_codec(kept_as)) {
                window_tok_in(g)
            }
        }
        vk_as(k.own) $ {
            var inscope runs <- start_runs()
            window_launches(run_of(rows), runs)
        }
        await_card()
        var row = 0l
        for (g in segs) {
            if (g.ends) {
                keep_logits(book.slots[g.slot], row++)
            }
        }
    }

    //! the byte of the desk where a window's rows are told their places, its drafting head's after all of them
    def const window_tok_at : int64 => desk_in_bytes(shape) + (head ? head_desk_bytes() : TEAM * STEP_ROWS * 4l)

    //! where the rows of `g` go in their stream. The head's row of a stream's first token is no one's: it goes where the head has none yet, the last token's
    def window_tok_in(g : Segment) {
        unsafe {
            var to = reinterpret<TokMeta?>(reinterpret<uint8?>(desk_in.mapped) + window_tok_at()) + g.row0
            for (j in range64(g.rows)) {
                to[j] = TokMeta(pos = uint(g.start + j), mirbase = region(g.slot))
                if (head) {
                    to[WINDOW + j] = TokMeta(pos = uint(j < first_of(g) ? g.start + g.rows - 1l : g.start + j - 1l), mirbase = region(g.slot))
                }
            }
        }
    }

    //! the rope of rows `at .. at + rows` of slot `slot` into rows `row ..` of the table at byte `table_at` of the desk
    def rope_into(table_at, row, slot, at, rows : int64) {
        unsafe {
            prompt_rope(reinterpret<float?>(reinterpret<uint8?>(desk_in.mapped) + table_at) + row * shape.rope, cossin, shape.rope, book.slots[slot].ask.spans, at, rows)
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
        let bytes = shape.dim * 4l
        vk_as(k.own) $ {
            if (shown != st.ask.prompt[p.at]) {
                shown = 0l
                let t0 = ref_time_ticks()
                encode_picture(tower.to_desk(p.picture, p.grid))
                st.encode_us += get_time_nsec(t0) / 1000l
                shown = st.ask.prompt[p.at]
            }
            open_cmd()
            carry(rows_at(tower.made, at - p.at, n, bytes), rows_at(seen, row, n, bytes), n * bytes)
            send_copy()
        }
        seen_at |> push(range64(row, row + n))
        if (at + n == p.at + p.n) {
            delete p.picture
        }
    }

    //! the `n` patches on the tower's desk into its rows of the model's
    def encode_picture(n : int64) {
        open_cmd()
        tower->encode(s, k, n) $ {
            send_cmd(false)
            open_cmd()
        }
        send_cmd(true)
        await_card()
    }

    //! a window's pictures over the rows its table gave them, at `to`
    def lay_pictures_over(to : RailBuf) {
        let bytes = shape.dim * 4l
        for (r in seen_at) {
            carry(rows_at(seen, r.x, r.y - r.x, bytes), rows_at(to, r.x, r.y - r.x, bytes), (r.y - r.x) * bytes)
        }
    }

    //! the desk's `bytes` from byte `at`, for a copy
    def const desk(at, bytes : int64) : RailBuf => RailBuf(dev = desk_in.buf, bytes = bytes, off = at)

    //! Races `few_rows`: whole windows of a fresh slot, multiplied as a prompt's rows are and as a step's, which take longer with each row where a
    //! prompt's hardly do. Nothing is served yet
    def race_few_rows {
        book.slots[0].ask.prompt |> resize(FEW_ROWS)
        vk_as(k.own) $ {
            take_opening(Start(slot = 0l))
        }
        few_rows = rows_that_pay(min(FEW_ROWS, plan.ctx)) $(rows : int64) : tuple<b : double; t : double> {
            segs |> clear()
            segs |> push(Segment(rows = rows, ends = true))
            let us = knee_arms_us(1, $ { few_rows = 0l; window(rows); }, $ { few_rows = rows; window(rows); })
            to_log(LOG_INFO, "qwen35 on vulkan: {rows} rows take {us.b} us as a prompt's and {us.t} as a step's\n")
            return us
        }
        segs |> clear()
        book.slots[0].ask.prompt |> clear()
        image[0] = 0l
        if (block_drafter != null) {
            block_drafter.seen[0] = DflashSeen()
        }
    }

    //! how a window of `rows` rows multiplies
    def const run_of(rows : int64) : MulRun => rows <= few_rows ? step_rows(rows) : window_rows(rows)

    //! the drafting head has no row for a stream's first token: nothing is before it
    def const first_of(g : Segment) : int64 => g.start == 0l ? 1l : 0l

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
            block_drafter.take_layer(s, part, w.x, r.from, r.row0, r.rows, keeps)
        }
    }

    //! Zeros the value rows behind each segment's end that the KHR attention loads together with the last ones. They weigh nothing, but the matrix
    //! cores round a row by the one beside it, so a reply would turn on what the slot held before. A cache in blocks needs none: there the kernel
    //! reads zeros itself
    def clear_past_ends {
        return if (!khr || kv_block_codec(kept_as))
        cmd_full_barrier(s.raw)
        for (g in segs) {
            let to = g.start + g.rows
            let rows = min(round_up(to, FRAGMENT_ROWS), plan.ctx) - to
            continue if (rows <= 0l)
            for (nth in range64(attentions)) {
                let past = slot_rows(attentions + nth, g.slot, to, rows)
                cmd_fill(s.raw, past.dev, past.off, past.bytes, 0u)
            }
        }
        cmd_full_barrier(s.raw)
    }

    def window_launches(run : MulRun; runs : array<DflashRows>) {
        let keeps = run_of(rows_of(runs))
        open_cmd()
        settle_owed()
        clear_past_ends()
        carry(desk(0l, run.rows * 4l), w.ids, run.rows * 4l)
        carry(desk(WINDOW * 4l, run.rows * shape.rope * 4l), w.cossin, run.rows * shape.rope * 4l)
        if (head) {
            carry(desk(desk_in_bytes(shape), run.rows * shape.rope * 4l), w.head_cossin, run.rows * shape.rope * 4l)
        }
        if (kv_block_codec(kept_as)) {
            carry(desk(window_tok_at(), run.rows * TOK_META_BYTES), w.tok, run.rows * TOK_META_BYTES)
            if (head) {
                carry(desk(window_tok_at() + WINDOW * TOK_META_BYTES, run.rows * TOK_META_BYTES), w.head_tok, run.rows * TOK_META_BYTES)
            }
        }
        table_rows(s, k, table_in.fmt, plane_seats(weights, table_in), w.ids, w.x, run.rows, shape.dim)
        lay_pictures_over(w.x)
        norm_rows(s, w.x, VUL_NONE, layers[0].attn_norm, shape.dim, run, shape.eps, forms_in(0l, run), rows_for(0l, w))
        let last = shape.layers - 1l
        // a card that shares the host's memory has a watchdog: a command of it is no longer than a layer of a full window
        let widest = g_gpu.integrated ? clamp(WINDOW / run.rows, 1l, LAYERS_MOST) : LAYERS_MOST
        var cut = 1l
        var most = 1l
        for (l in range64(last)) {
            if (l == cut) {
                send_cmd(false)
                open_cmd()
                most = min(most * 2l, widest)
                cut += most
            }
            if (layers[l].deltanet) {
                window_deltanet(l, run)
            } else {
                window_attention(l, run)
            }
            rest(l, w, run, layers[l + 1l].attn_norm, forms_in(l + 1l, run), rows_for(l + 1l, w))
            window_take(l, runs, keeps)
        }
        let whole = head || (!empty(runs) && part_of(block_drafter.file, last) >= 0l)
        if (whole) {                // the head, or a drafter that reads the last layer, takes every row of it, not only those that end a prompt
            window_attention(last, run)
            rest(last, w, run, out_norm, VulForms.floats, w.normed)
            window_take(last, runs, keeps)
        } else {
            window_qkv(last, run)
        }
        if (head) {
            window_lasts(run.rows)
        }
        cmd_full_barrier(s.raw)
        for (g in segs) {
            continue if (rehearsing)
            image[g.slot] ^= 1l
            for (i in g.marks) {
                image[mark_place(plan, g, marks, i)] = 0l
            }
            if (g.save >= 0l) {
                copy_state(g.slot, state_place(plan, g.slot, g.save))
            }
        }
        cmd_full_barrier(s.raw)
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
        send_cmd(true)
    }

    def window_attention(l : int64; run : MulRun) {
        window_qkv(l, run)
        let forms = mul_forms(layers[l].out, run)
        let half = forms == VulForms.half && kept_as != KVDtype.tq4       // whose rows are turned back as floats
        for (g in segs) {
            window_attend(l, g, half)
        }
        if (kept_as == KVDtype.tq4) {
            turn_back(w.att.floats, w.rows_in, 2l * q_dim(shape), run.rows)
        }
        if (!half) {
            convert_rows(s, w.att, forms, q_dim(shape), run)
        }
    }

    //! the model's normed rows from `w.normed`: the one before each of the window's to `w.x`, each stream's last to its slot
    def window_lasts(rows : int64) {
        let bytes = shape.dim * 4l
        if (rows > 1l) {
            carry(w.normed.floats, rows_at(w.x, 1l, rows - 1l, bytes), (rows - 1l) * bytes)
        }
        for (g in segs) {
            carry(last_at(g.slot), rows_at(w.x, g.row0, 1l, bytes), bytes)
        }
        for (g in segs) {
            carry(rows_at(w.normed.floats, g.row0 + g.rows - 1l, 1l, bytes), last_at(g.slot), bytes)
            for (i in g.marks) {
                carry(rows_at(w.normed.floats, g.row0 + marks[i].row - 1l, 1l, bytes), last_at(mark_place(plan, g, marks, i)), bytes)
            }
        }
    }

    //! the logits of the rows that end a prompt, off `w.normed`
    def window_logits {
        let bytes = shape.dim * 4l
        var ends = 0l
        for (g in segs) {
            continue if (!g.ends)
            carry(rows_at(w.normed.floats, g.row0 + g.rows - 1l, 1l, bytes), rows_at(d.normed.floats, ends, 1l, bytes), bytes)
            ends++
        }
        if (ends > 0l) {
            let run = step_rows(ends)
            convert_rows(s, d.normed, mul_forms(table_out, run), shape.dim, run)
            step_head(run, Draws.row)
        }
    }

    //! the drafting head's K and V rows of a window
    def window_head_rows(run : MulRun) {
        let y & = unsafe(layers[shape.layers])
        let kvd = kv_dim(shape)
        head_input(w.ids, w, run, true)
        norm_rows(s, w.x, VUL_NONE, y.attn_norm, shape.dim, run, shape.eps, mul_forms(head_kv, run), w.normed)
        run_mul(s, k, head_kv, run, w.normed, [VulY(at = w.keys, stride = kvd), VulY(at = w.values, stride = kvd)], muls)
        if (kv_block_codec(kept_as)) {
            keep_blocks(w, y, run.rows, key_rope_args(shape, y.q_norm, y.k_norm, kvd), w.head_cossin, w.head_tok, w.keys, w.values)
            return
        }
        var at = seat_qkn_rope_f16_cls(fixed_array(w.rows_in, w.keys, keys_of(y.nth), values_of(y.nth), w.head_cossin, y.head_norms, e.head_tok, all_floats(), w.values))
        for (g in segs) {
            let skip = first_of(g)
            continue if (g.rows == skip)
            var pc = key_rope_args(shape, y.q_norm, y.k_norm, kvd)
            pc.win = 1u
            pc.layerbase = region(g.slot)
            pc.pos0 = uint(g.start + skip - 1l)
            pc.row0 = uint(g.row0 + skip)
            enc_qkn_rope_f16_cls(s.raw, s.h, at, pc, shape.kv_heads * (g.rows - skip))
        }
    }

    //! what the drafting head's layer starts from, at `p.x`: the rows of the tokens at `ids`, or with `pictures` a window's pictures', each joined to
    //! the model's before it, there now
    def head_input(ids : RailBuf; p : PassSpans; run : MulRun; pictures : bool = false) {
        let dim = shape.dim
        table_rows(s, k, table_in.fmt, plane_seats(weights, table_in), ids, p.y, run.rows, dim)
        lay_pictures_over(p.y) if (pictures)
        norm_rows(s, p.y, VUL_NONE, token_norm, dim, run, shape.eps, VulForms.floats, VulX(floats = p.gate))
        norm_rows(s, p.x, VUL_NONE, row_norm, dim, run, shape.eps, VulForms.floats, VulX(floats = p.up))
        var at = seat_cat2_cls(fixed_array(p.pairs.floats, p.gate, p.up))
        var pc = GkCat2Args(d = uint(dim), rows = uint(run.rows))
        enc_cat2_cls(s.raw, s.h, at, pc, (run.rows * dim + 255l) / 256l)
        convert_rows(s, p.pairs, mul_forms(join, run), 2l * dim, run)
        run_mul(s, k, join, run, p.pairs, [VulY(at = p.x, stride = dim)], muls)
    }

    //! layer `l`'s Q, K and V rows normed and roped, K and V into their streams' planes
    def window_qkv(l : int64; run : MulRun) {
        let y & = unsafe(layers[l])
        let kvd = kv_dim(shape)
        run_mul(s, k, y.ins, run, w.normed, [VulY(at = w.rows_in, stride = 2l * q_dim(shape)), VulY(at = w.keys, stride = kvd), VulY(at = w.values, stride = kvd)], muls)
        if (kv_block_codec(kept_as)) {
            keep_blocks(w, y, run.rows, rope_args(shape, y.q_norm, y.k_norm, kvd, 2l * q_dim(shape)), w.cossin, w.tok, w.keys, w.values)
            return
        }
        var at = seat_qkn_rope_f16_cls(fixed_array(w.rows_in, w.keys, keys_of(y.nth), values_of(y.nth), w.cossin, y.head_norms, e.tok, all_floats(), w.values))
        for (g in segs) {
            var pc = rope_args(shape, y.q_norm, y.k_norm, kvd, 2l * q_dim(shape))
            pc.win = 1u
            pc.layerbase = region(g.slot)
            pc.pos0 = uint(g.start)
            pc.row0 = uint(g.row0)
            enc_qkn_rope_f16_cls(s.raw, s.h, at, pc, (shape.heads + shape.kv_heads) * g.rows)
        }
    }

    //! The first `rows` K and V rows of a pass normed and roped as `args` says, to `p.keys` and `p.values`, then into their streams' planes as blocks, each where `tok`
    //! says; its Q rows too, where `args` counts their heads. `ks` and `vs` are where the K and V rows lie before
    def keep_blocks(p : PassSpans; y : LayerMuls; rows : int64; args : GkQknRopeArgs; cossin_at, tok, ks, vs : RailBuf) {
        var pc = args
        pc.win = 1u             // to rows of their own, one after another
        var rope_at = seat_qkn_rope_cls(fixed_array(p.rows_in, ks, p.keys, p.values, cossin_at, y.head_norms, tok, all_floats(), vs))
        enc_qkn_rope_cls(s.raw, s.h, rope_at, pc, int64(pc.rowwg) * rows)
        let keys = keys_of(y.nth)
        let values = values_of(y.nth)
        if (kept_as == KVDtype.tq4) {           // the Q rows are turned with them
            var at = seat_kv_tq4_store_cls(fixed_array(p.rows_in, p.keys, p.values, keys, values, signs, tok))
            var how = turn_args(shape, pc.nh, int64(pc.qrow))
            enc_kv_tq4_store_cls(s.raw, s.h, at, how, rows * (int64(pc.nh) + 2l * shape.kv_heads))
            return
        }
        let planes = fixed_array(p.keys, p.values, keys, values, tok)
        var how = KvQStoreArgs(kvd = uint(kv_dim(shape)), rows = uint(rows))
        let groups = (rows * kv_dim(shape) + 255l) / 256l
        if (kept_as == KVDtype.nvfp4) {
            var at = seat_kv_nv4_store_cls(planes)
            enc_kv_nv4_store_cls(s.raw, s.h, at, how, groups)
        } else {
            var at = seat_kv_q8_store_cls(planes)
            enc_kv_q8_store_cls(s.raw, s.h, at, how, groups)
        }
    }

    //! tq4's attention rows, floats at `out`, turned back and under their gates, which the turned Q rows at `qs` still have, `qrow` floats from one to the next
    def turn_back(out, qs : RailBuf; qrow, rows : int64) {
        var at = seat_kv_tq4_unrot_cls(fixed_array(out, qs, signs))
        var pc = unturn_args(shape, qrow)
        enc_kv_tq4_unrot_cls(s.raw, s.h, at, pc, shape.heads * rows)
    }

    //! the rows of `g` over the keys their stream has, to `w.att` as halves or as floats, under their gates but for tq4's: `turn_back` puts those under theirs
    def window_attend(l : int64; g : Segment; half : bool) {
        let y & = unsafe(layers[l])
        let qd = uint(q_dim(shape))
        var pc = FaArgs(rows = uint(g.rows), w0 = uint(g.start), qd = qd, kvd = uint(kv_dim(shape)), kv_mul = uint(shape.heads / shape.kv_heads), kvbase = region(g.slot),
            scale = 1.0 / sqrt(float(HEAD)), qstride = uint(2l * q_dim(shape)), qhs = uint(2l * HEAD), row0 = uint(g.row0))
        let wide = !khr && fa_stamp_wide(khr, HEAD, false, pc)
        var at = fa_stamp_seat(khr, fixed_array(w.rows_in, keys_of(y.nth), values_of(y.nth), half ? w.att.half : w.att.floats))
        let blocks = kv_block_codec(kept_as)
        fa_stamp_enc(khr, HEAD, kept_as != KVDtype.tq4, false, false, half, s.raw, s.h, at, pc, fa_stamp_wgs(khr, shape.heads, g.rows, wide, blocks ? HEAD : 0l), false, wide, blocks)
    }

    //! deltanet `l` over a window: each segment's rows take its stream's state on from row to row, the gated rows go to `w.att_delta`
    def window_deltanet(l : int64; run : MulRun) {
        let y & = unsafe(layers[l])
        run_mul(s, k, y.ins, run, w.normed_delta, [VulY(at = w.rows_in, stride = conv_dim(shape)), VulY(at = w.z, stride = value_dim(shape))], muls)
        gates(l, w, run)
        for (g in segs) {
            convolve(l, g, 0l)
        }
        for (g in segs) {
            var from = 0l
            for (i in g.marks) {
                window_scan(l, g.slot, g.row0 + from, marks[i].row - from)
                keep_state(y.nth, g.slot, mark_place(plan, g, marks, i))
                from = marks[i].row
            }
            window_scan(l, g.slot, g.row0 + from, g.rows - from)
        }
        output_gate(l, w.att_delta.floats, run.rows)
        for (g in segs) {
            for (i in g.marks) {
                keep_rows(l, g.slot, g.row0, marks[i].row, history_float(shape, file, mark_place(plan, g, marks, i), y.nth, 0l))
            }
            keep_ahead(l, g.slot, g.row0, g.rows)
        }
        convert_rows(s, w.att_delta, mul_forms(y.out, run), value_dim(shape), run)
    }

    //! `rows` rows of a window from its row `row0` on through deltanet `l`, the state of `slot` taken on past them
    def window_scan(l, slot, row0, rows : int64) {
        let of = states_of(layers[l].nth)
        launch_scan(scan, fixed_array(w.conv, of, all_floats(), w.att_delta.floats, all_floats(), of), scan_args(l, slot, row0, rows, 0l))
    }

    //! the state of deltanet `nth` of place `from` as it stands between two scans, to place `to`
    def keep_state(nth, from, to : int64) {
        let bytes = int64(layer_state_bytes(shape))
        cmd_full_barrier(s.raw)
        copy_part(rows_at(state_at(from), nth, 1l, bytes), rows_at(state_at(to), nth, 1l, bytes))
        cmd_full_barrier(s.raw)
    }

    //! the rows of segment `g` past the convolution of deltanet `l`, from and to the window's scratch, where the pass's rows start at row `base`
    def convolve(l : int64; g : Segment; base : int64) {
        let y & = unsafe(layers[l])
        let cd = conv_dim(shape)
        var at = seat_dn_conv_cls(fixed_array(w.rows_in, w.conv, all_floats()))
        var pc = GkDnConvArgs(npos = uint(g.rows), cd = uint(cd), kd = uint(shape.key_heads * STATE), ds = uint(STATE), dconv = uint(shape.taps), hist_mode = 1u, taps_off = y.own.taps,
            hist_off = history_float(shape, file, g.slot, y.nth, image[g.slot]), eps = shape.eps, qscale = 1.0 / sqrt(float(STATE)), row0 = uint(base + g.row0))
        enc_dn_conv_cls(s.raw, s.h, at, pc, dn_conv_wgs(cd, g.rows))
    }

    //! deltanet `l`'s scan of `rows` rows from row `row0` on over the state of `slot`, their gates `base` rows further on
    def const scan_args(l, slot, row0, rows, base : int64) : DnScanArgs {
        let own & = unsafe(layers[l].own)
        let past = uint(base * shape.value_heads)
        return DnScanArgs(npos = uint(rows), cd = uint(conv_dim(shape)), kd = uint(shape.key_heads * STATE), nvh = uint(shape.value_heads), nkh = uint(shape.key_heads), ds = uint(STATE),
            beta_off = WRITE_AT + past, g_off = DECAY_AT + past, a_off = own.decay, dt_off = own.bias, di = uint(value_dim(shape)),
            region_state_base = uint(uint64(slot) * state_bytes(shape, file) / 2ul), row0 = uint(row0))
    }

    //! the scan's rows at `to`, `rows` of them, normed and under the output gate at `w.z`
    def output_gate(l : int64; to : RailBuf; rows : int64) {
        var at = seat_dn_scan_p3_cls(fixed_array(w.z, to, all_floats()))
        var pc = GkDnGateArgs(nvh = uint(shape.value_heads), di = uint(value_dim(shape)), ds = uint(STATE), wnorm_off = layers[l].own.out_norm, eps = shape.eps)
        enc_dn_scan_p3_cls(s.raw, s.h, at, pc, rows)
    }

    //! the last of `rows` rows from row `row0` of the window's scratch on into the image of `slot`'s history that does not stand: what the next convolution reaches back to
    def keep_ahead(l, slot, row0, rows : int64) {
        keep_rows(l, slot, row0, rows, history_float(shape, file, slot, layers[l].nth, 1l - image[slot]))
    }

    //! ... into the image that starts at float `to`
    def keep_rows(l, slot, row0, rows : int64; to : uint) {
        var at = seat_dn_tail_cls(fixed_array(w.rows_in, all_floats()))
        var pc = tail_args(shape, rows, row0, history_float(shape, file, slot, layers[l].nth, image[slot]), to)
        enc_dn_tail_cls(s.raw, s.h, at, pc, (conv_dim(shape) * (shape.taps - 1l) + 255l) / 256l)
    }

    def launch_scan(kind : Scan; at : RailBuf const[6]; args : DnScanArgs) {
        var pc = args
        if (kind == Scan.chunks) {
            var bound = seat_dn_scan_chunk_st16_cls(at)
            enc_dn_scan_chunk_st16_cls(s.raw, s.h, bound, pc, dn_scan_chunk_wgs(shape.value_heads, STATE, DN_CHUNK_VS))
        } elif (kind == Scan.lanes) {
            var bound = seat_dn_scan32_st16_cls(at)
            enc_dn_scan32_st16_cls(s.raw, s.h, bound, pc, dn_scan32_wgs(shape.value_heads, STATE))
        } else {
            var bound = seat_dn_scan_st16_cls(at)
            enc_dn_scan_st16_cls(s.raw, s.h, bound, pc, dn_scan_wgs(shape.value_heads, STATE))
        }
    }

    //! the last layer, an attention, on the rows that end a prompt alone: they finish as a decode step's rows do
    def window_last(l : int64) {
        let qd = q_dim(shape)
        let turned = kept_as == KVDtype.tq4
        var ends = 0l
        for (g in segs) {
            continue if (!g.ends)
            let row = g.row0 + g.rows - 1l
            window_attend(l, Segment(slot = g.slot, row0 = row, rows = 1l, start = g.start + g.rows - 1l), false)
            carry(rows_at(w.att.floats, row, 1l, qd * 4l), rows_at(d.att.floats, ends, 1l, qd * 4l), qd * 4l)
            if (turned) {           // the turn back finds a row's gates beside it
                carry(rows_at(w.rows_in, row, 1l, qd * 8l), rows_at(d.rows_in, ends, 1l, qd * 8l), qd * 8l)
            }
            carry(rows_at(w.x, row, 1l, shape.dim * 4l), rows_at(d.x, ends, 1l, shape.dim * 4l), shape.dim * 4l)
            ends++
        }
        if (ends > 0l) {
            let run = step_rows(ends)
            if (turned) {
                turn_back(d.att.floats, d.rows_in, 2l * qd, ends)
            }
            convert_rows(s, d.att, mul_forms(layers[l].out, run), qd, run)
            rest(l, d, run, out_norm, mul_forms(table_out, run), d.normed)
            step_head(run, Draws.row)
        }
    }

    def override decode(asks : array<DecodeAsk>; var out : array<DecodeAnswer>) : void {
        delete out
        out <- [for (a in asks); DecodeAnswer(id = a.id)]
        var inscope fed : array<int64>      // the asks of the step being gathered
        fed |> reserve(STEP_ROWS)
        for (a, i in asks, count()) {
            var st & = unsafe(book.slots[held(book, a.id)])
            if (a.feed < 0l) {
                answer(st, out[i])
            } elif (long_length(st.rows) >= plan.ctx) {
                out[i].why = "the context of {plan.ctx} tokens is full"
            } else {
                st.s.recent |> push(a.feed)
                fed |> push(int64(i))
                if (long_length(fed) == STEP_ROWS) {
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
        host_buf_read(desk_out, unsafe(addr<void?>(st.s.logits[0])), shape.vocab * 4l, (STEP_ROWS + row * shape.vocab) * 4l)
    }

    def step(asks : array<DecodeAsk>; fed : array<int64>; var out : array<DecodeAnswer>) {
        var keys = 0l
        var draws : Draws
        if (head) {
            var inscope slots <- [for (i in fed); held(book, asks[i].id)]
            lay_owed(slots)
        }
        for (i, r in fed, count()) {
            let slot = held(book, asks[i].id)
            var st & = unsafe(book.slots[slot])
            let at = long_length(st.rows)
            row_in(int64(r), slot, at, asks[i].feed)
            if (head) {
                head_row_in(int64(r), slot, max(at - 1l, 0l))
            }
            keys = max(keys, at + 1l)
            let from = draws_from(st, top_ok)
            if (from.top) {
                ask_top(st, top_asks(), int64(r))
            }
            draws |= from
        }
        var raw = step_cmd(step_rows(long_length(fed)), draws, key_pieces(long_length(fed), keys))
        submit_nowait(raw)
        await_card()
        var picks : uint[int(STEP_ROWS)]
        host_buf_read(desk_out, unsafe(addr<void?>(picks[0])), STEP_ROWS * 4l)
        if (block_drafter != null) {
            var inscope runs : array<DflashRows>
            runs |> reserve(length(fed))
            for (i, r in fed, count()) {
                let slot = held(book, asks[i].id)
                runs |> push(DflashRows(slot = slot, row0 = int64(r), rows = 1l, pos = long_length(book.slots[slot].rows)))
            }
            block_keeps(runs, long_length(fed))
        }
        let top = top_landing(long_length(fed))
        for (i, r in fed, count()) {
            let slot = held(book, asks[i].id)
            var st & = unsafe(book.slots[slot])
            image[slot] ^= 1l
            feed_token(st, asks[i].feed)
            row_says(st, draws_from(st, top_ok), int64(r), int64(picks[r]), top, draws.row, out[i])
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

    //! Where the head drafts: the model's last row of each of `slots` to where a step of theirs reads it, unless the step before was of the same slots
    def lay_owed(slots : array<int64>) {
        if (!sequence_equal(owed, slots)) {
            vk_as(k.own) $ {
                open_cmd()
                settle_owed()
                for (slot, r in slots, count()) {
                    copy_part(last_at(slot), row_last(int64(r)))
                }
                send_cmd(false)
            }
        }
        owed := slots
    }

    // ===== rounds: the streams' next tokens drafted, by the file's head or a block drafter, and scored together =====

    //! The most rows of a round of `streams`: the window's scratch has them for every deltanet at once. A block drafter goes over a whole
    //! block for a stream however few of its drafts are scored, so of more than two streams more are
    def const round_rows(streams : int64) : int64 =>
        min(block_drafter != null && streams > 2l ? STEP_ROWS : ROUND_ROWS, WINDOW / max(layers_of(file, true), 1l))

    //! the row of the window's scratch a round's rows through deltanet `nth` start at, the same whatever the round: a set is made once
    def const round_base(nth : int64) : int64 => nth * round_rows(TEAM)

    //! the streams of these asks and what each is to draft; empty = they take a plain step
    def drafting(asks : array<DecodeAsk>; fed : array<int64>) : array<Drafting> {
        return <- array<Drafting>() if (drafts == 0l || long_length(fed) > TEAM)
        return <- team_of(book, depths, plan.ctx, asks, fed, round_rows(long_length(fed)), drafts)
    }

    def round(var team : array<Drafting>; var out : array<DecodeAnswer>) {
        if (block_drafter != null) {
            draft_blocks(team)
            share(team, round_rows(long_length(team)), drafts)
        }
        var draws : Draws
        var keys = 0l
        for (g in team) {
            let st & = unsafe(book.slots[g.slot])
            var from = draws_from(st, top_ok)
            if (from.top && g.n > 0l && !penalties_off(st.ask.sampler)) {   // what a draft's own row is penalized for is not known yet
                from = Draws.row
            }
            g.from = from
            draws |= from
            keys = max(keys, g.at + g.n + 1l)
            lay_drafting(g)
        }
        if (head) {
            lay_head(team)
        }
        send_round(team, draws, keys)
        await_card()
        var picks, toks : uint[int(STEP_ROWS)]
        host_buf_read(desk_out, unsafe(addr<void?>(picks[0])), STEP_ROWS * 4l)
        host_buf_read(desk_out, unsafe(addr<void?>(toks[0])), STEP_ROWS * 4l, desk_out_bytes(shape))
        let top = top_landing(rows_of(team))
        for (g in team) {
            var st & = unsafe(book.slots[g.slot])
            feed_token(st, g.feed)
            let stood = take_round(st, g, picks, toks, top, draws.row, out[g.ask])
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
            block_keeps(runs, rows_of(team))
        }
    }

    //! what the model's rows of a stream of a round are read by; the head's drafts come from what drafted them, on the card
    def lay_drafting(g : Drafting) {
        for (r in range64(g.n + 1l)) {
            row_in(g.row0 + r, g.slot, g.at + r, r == 0l || head ? g.feed : int64(guess[drafts_word(g) + r - 1l]))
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

    //! The head's drafts, the card at work on them while the model's own rows are recorded, then those; the last command is to be waited for
    def send_round(team : array<Drafting>; draws : Draws; keys : int64) {
        vk_as(k.own) $ {
            if (head) {
                open_cmd()
                settle_owed()
                draft_all(team, keys)
                send_cmd(false)
            }
            open_cmd()
            round_launches(team, draws, round_pieces(team, keys))
            send_cmd(true)
        }
    }

    //! each draft off the one before it, into the round's tokens at `d.ids`
    def draft_all(team : array<Drafting>; keys : int64) {
        let row = shape.dim * 4l
        rows_from_desk(rows_of(team))
        for (g, i in team, range64(long_length(team))) {
            carry(rows_at(d.ids, g.row0, 1l, 4l), rows_at(e.pick, i, 1l, 4l), 4l)
            carry(last_at(g.slot), rows_at(d.x, i, 1l, row), row)
        }
        each_draft(team) $(nth, first, streams) {
            carry(desk(head_desk_tok(first), streams * TOK_META_BYTES), e.head_tok, streams * TOK_META_BYTES)
            carry(desk(head_desk_cossin(first), streams * shape.rope * 4l), d.head_cossin, streams * shape.rope * 4l)
            if (nth > 0l) {
                carry(d.normed.floats, d.x, streams * row)
            }
            draft(step_rows(streams), key_pieces(streams, keys))
            for (i in range64(streams)) {
                if (team[i].n > nth) {
                    carry(rows_at(e.pick, i, 1l, 4l), rows_at(d.ids, team[i].row0 + nth + 1l, 1l, 4l), 4l)
                }
            }
        }
    }

    //! The model over each stream's token and the drafts behind it. The head's own rows for the drafts come again after it, now off the
    //! model's: a stream's first row there follows another's last, and goes where that one's next round writes
    def round_launches(team : array<Drafting>; draws : Draws; pieces : KeyPieces) {
        let run = step_rows(rows_of(team))
        if (!head) {
            rows_from_desk(run.rows)
        }
        trunk(run, pieces, team)
        step_head(run, draws)
        carry(d.ids, RailBuf(dev = desk_out.buf, off = desk_out_bytes(shape)), run.rows * 4l)
        if (head) {
            carry(e.lasts, d.x, (run.rows - 1l) * shape.dim * 4l)
            carry(rows_at(d.ids, 1l, run.rows - 1l, 4l), e.pick, (run.rows - 1l) * 4l)
            head_rows(e.pick, e.tok, d.cossin, step_rows(run.rows - 1l))
        }
    }

    //! the words behind a step's own on their way to the host: a round's tokens, or a block drafter's drafts of `TEAM` streams with how sure it is of each
    def const desk_guess_words : int64 => TEAM * 2l * STEP_ROWS

    //! where a stream's drafts start in `guess`, and how sure the drafter is of each
    def const drafts_word(g : Drafting) : int64 => g.guess_at * 2l * STEP_ROWS
    def const sure_word(g : Drafting) : int64 => drafts_word(g) + STEP_ROWS

    //! The block drafter's drafts behind each stream's token, left in `guess`, and how many of them a round is to score. The card is
    //! waited for: a row not scored saves more than that costs
    def draft_blocks(var team : array<Drafting>) {
        let rows = block_drafter.shape.rows
        for (g, i in team, range64(long_length(team))) {
            g.guess_at = i
            unsafe {
                var toks = reinterpret<uint?>(reinterpret<uint8?>(desk_in.mapped) + desk_in_bytes(shape)) + i * rows
                for (r in range64(rows)) {
                    toks[r] = uint(r == 0l ? g.feed : block_drafter.shape.mask)
                }
            }
        }
        vk_as(k.own) $ {
            open_cmd()
            for (g in team) {
                continue if (g.n == 0l)
                carry(desk(desk_in_bytes(shape) + g.guess_at * rows * 4l, rows * 4l), block_drafter.b.tok, rows * 4l)
                block_drafter.draft(s, k, g.slot, g.at, g.n, table_in.fmt, plane_seats(weights, table_in), likely)
                for (from, word in [1l, rows], [drafts_word(g), sure_word(g)]) {
                    carry(rows_at(block_drafter.b.picked, from, g.n, 4l), RailBuf(dev = desk_out.buf, off = desk_out_bytes(shape) + word * 4l), g.n * 4l)
                }
            }
            send_cmd(true)
        }
        await_card()
        return if (rehearsing)
        host_buf_read(desk_out, unsafe(addr<void?>(guess[0])), desk_guess_words() * 4l, desk_out_bytes(shape))
        for (g in team) {
            continue if (g.n == 0l)
            var sure : float[int(STEP_ROWS)]
            for (r in range64(g.n)) {
                sure[r] = uint_bits_to_float(guess[sure_word(g) + r])
            }
            g.n = drafts_to_score(sure, g.n)
        }
    }

    //! those of the last pass's `rows` rows that stand, into the block drafter's rings: sent, not waited for
    def block_keeps(runs : array<DflashRows>; rows : int64) {
        vk_as(k.own) $ {
            open_cmd()
            block_drafter.keep(s, k, runs, step_rows(rows))
            send_cmd(false)
        }
    }

    //! the tokens a stream's rows of a round give, each as a step of its own would, up to the first that is not the draft behind it; how many were
    def take_round(var st : Slot; g : Drafting; picks, toks : uint const[int(STEP_ROWS)]; top : SelLanding; whole : bool; var ans : DecodeAnswer) : int64 {
        var ended = false
        for (r in range64(g.n + 1l)) {
            let row = g.row0 + r
            row_says(st, g.from, row, int64(picks[row]), top, whole, ans)
            return r if (long_length(ans.toks) <= r || r == g.n || ended)
            let tok = ans.toks[r]
            return r if (tok != int64(toks[row + 1l]))
            ended = has_value(st.ask.stop_ids, tok)     // what is said past a stop stays unfed
            feed_token(st, tok)
            st.s.recent |> push(tok)        // nolint:PERF006 - a round's few, onto a reply's worth
        }
        return g.n
    }

    //! a draft of the head for each of `run.rows` streams: from the tokens at `e.pick` and the rows before them at `d.x` to the next tokens there and the next rows at `d.normed`
    def draft(run : MulRun; pieces : KeyPieces) {
        let l = shape.layers
        head_input(e.pick, d, run)
        norm_rows(s, d.x, VUL_NONE, layers[l].attn_norm, shape.dim, run, shape.eps, forms_in(l, run), d.normed)
        let no_team : array<Drafting>
        step_attention(l, run, pieces, e.head_tok, d.head_cossin, no_team)
        rest(l, d, run, head_norm, mul_forms(table_out, run) | VulForms.floats, d.normed)
        let ids = likely.planes[0].d
        run_mul(s, k, likely, run, d.normed, [VulY(at = e.logits, stride = ids)], muls)
        pick_best(run, ids)
    }

    //! The drafting head's K and V rows of the tokens at `ids`, the model's rows before them at `d.x`: what its next draft reads
    def head_rows(ids, tok, cossin_at : RailBuf; run : MulRun) {
        let y & = unsafe(layers[shape.layers])
        let row = step_row()
        head_input(ids, d, run)
        norm_rows(s, d.x, VUL_NONE, y.attn_norm, shape.dim, run, shape.eps, mul_forms(head_kv, run), d.normed)
        run_mul(s, k, head_kv, run, d.normed, [VulY(at = d.rows_in, from = 2l * q_dim(shape), stride = row), VulY(at = d.rows_in, from = 2l * q_dim(shape) + kv_dim(shape), stride = row)], muls)
        keep_step(y, run.rows, key_rope_args(shape, y.q_norm, y.k_norm, row), tok, cossin_at)
    }

    //! the bytes of the desk past a step's own and a window's: where the drafting head's rows of a step stand, then their rope; or a window's rope
    def const head_desk_bytes : int64 => max(WINDOW * shape.rope * 4l, STEP_ROWS * (TOK_META_BYTES + shape.rope * 4l))
    def const head_desk_tok(r : int64) : int64 => desk_in_bytes(shape) + r * TOK_META_BYTES
    def const head_desk_cossin(r : int64) : int64 => head_desk_tok(STEP_ROWS) + r * shape.rope * 4l

    //! row `r` of the drafting head stands at position `at` of slot `slot`
    def head_row_in(r, slot, at : int64) {
        unsafe {
            *reinterpret<TokMeta?>(reinterpret<uint8?>(desk_in.mapped) + head_desk_tok(r)) = TokMeta(pos = uint(at), cnt = uint(at + 1l), mirbase = region(slot))
        }
        rope_into(head_desk_cossin(0l), r, slot, at, 1l)
    }

    def top_asks : void? {
        unsafe {
            return reinterpret<void?>(reinterpret<uint?>(desk_in.mapped) + top_asks_word(shape))
        }
    }

    //! the largest logits of the last step's `rows` rows
    def const top_landing(rows : int64) : SelLanding {
        unsafe {
            return sel_landing_at(reinterpret<uint8?>(desk_out.mapped) + top_byte(shape, SEL_PLANE_HDR), STEP_ROWS, rows)
        }
    }

    //! row `r` of the last step's logits to the host after all
    def late_row(r : int64) {
        vk_as(k.own) $ {
            open_cmd()
            carry(rows_at(e.logits, r, 1l, shape.vocab * 4l), RailBuf(dev = desk_out.buf, off = (STEP_ROWS + r * shape.vocab) * 4l), shape.vocab * 4l)
            send_cmd(true)
        }
        await_card()
    }

    //! how a step of `rows` rows walks its keys, the longest row's `keys` of them
    def const key_pieces(rows, keys : int64) : KeyPieces {
        let kv_mul = shape.heads / shape.kv_heads
        return tile_pieces(1l, TILE_PIECES_MOST) if (rows == 1l && far_ok && keys > RD_WIDE_POS)
        // the rows' pieces together stay within one wave of the card's cores
        let groups = da_attn_row_wgs(shape.heads, kv_mul, 1l)
        let wave = int64(g_gpu.attn_wave)
        let most = clamp(wave / (groups * rows), 1l, da_nsplit(groups, wave))
        return KeyPieces(count = min(most, keys <= RD_UNSPLIT_POS ? 1l : (rows > 1l || keys <= RD_WIDE_POS) ? RD_SPLIT_PIECES : RD_SPLIT_WIDE_PIECES))
    }

    //! ... and how a round's rows do: the prompt's kernel reads each stream's keys once for its rows together, where the card binds them
    def const round_pieces(team : array<Drafting>; keys : int64) : KeyPieces {
        if (keys > round_past) {
            let tile = tile_pieces(most_rows(team), DA_NSPLIT_MAX)
            return tile if (long_length(team) == 1l || binds_any_row(tile.count))
        }
        return key_pieces(rows_of(team), keys)
    }

    //! the bytes of a step's row of partial sums, in `count` pieces a head
    def const row_sums(count : int64) : int64 => shape.heads * count * (HEAD + 2l) * 4l

    //! the card takes `tile_rows` from any row of a step on: a buffer may start at each one's numbers, token record and sums in `count` pieces
    def const binds_any_row(count : int64) : bool {
        let unit = max(g_gpu.storage_align, 1l)
        return step_row() * 4l % unit == 0l && TOK_META_BYTES % unit == 0l && row_sums(count) % unit == 0l
    }

    def const tile_pieces(rows, most : int64) : KeyPieces =>
        KeyPieces(count = fa_dec_pieces(2l * int64(g_gpu.attn_wave), fa_dec_groups(shape.kv_heads, rows, shape.heads / shape.kv_heads), most), tile = true)

    //! row `r` of the step feeds `tok` to slot `slot` at position `at`
    def row_in(r, slot, at, tok : int64) {
        unsafe {
            var row = reinterpret<TokMeta?>(desk_in.mapped) + r
            *row = TokMeta(pos = uint(at), cnt = uint(at + 1l), parity = uint(image[slot]), mirbase = region(slot), dnslot = uint(slot * layers_of(file, true)))
            var words = reinterpret<uint?>(desk_in.mapped)
            words[STEP_ROWS * TOK_WORDS + r] = uint(tok)
        }
        rope_into(STEP_ROWS * (TOK_WORDS + 1l) * 4l, r, slot, at, 1l)
    }

    //! the command of a step like it, recorded the first time
    def step_cmd(run : MulRun; draws : Draws; pieces : KeyPieces) : VkCommandBuffer {
        let key = step_key(run, draws, pieces)
        if (!key_exists(steps, key)) {
            steps |> insert(key, record() $ {
                step_launches(run, draws, pieces)
            })
        }
        return steps[key]
    }

    //! a command to be sent again and again
    def record(launches : block<void>) : VkCommandBuffer {
        s.raw = alloc_transient_cmd()
        s.h = cmd_open(s.raw, false)
        cmd_full_barrier(s.raw)
        vk_as(k.own, launches)
        cmd_close(s.raw)
        panic("qwen35 on vulkan: the card has no kernel for {gone_kernels()}") if (!rehearsing && !empty(s.gone))
        return s.raw
    }

    def step_launches(run : MulRun; draws : Draws; pieces : KeyPieces) {
        rows_from_desk(run.rows)
        if (head) {
            carry(desk(head_desk_tok(0l), run.rows * TOK_META_BYTES), e.head_tok, run.rows * TOK_META_BYTES)
            carry(desk(head_desk_cossin(0l), run.rows * shape.rope * 4l), d.head_cossin, run.rows * shape.rope * 4l)
            carry(e.lasts, d.x, run.rows * shape.dim * 4l)
            head_rows(d.ids, e.head_tok, d.head_cossin, run)
        }
        let no_team : array<Drafting>
        trunk(run, pieces, no_team)
        step_head(run, draws)
    }

    //! where the step's rows stand, their tokens and their rope
    def rows_from_desk(rows : int64) {
        carry(desk(0l, rows * TOK_META_BYTES), e.tok, rows * TOK_META_BYTES)
        carry(desk(STEP_ROWS * TOK_META_BYTES, rows * 4l), d.ids, rows * 4l)
        carry(desk(STEP_ROWS * (TOK_WORDS + 1l) * 4l, rows * shape.rope * 4l), d.cossin, rows * shape.rope * 4l)
    }

    //! the step's rows through every layer of the model, to `d.normed`; `team` = the streams of a round, whose rows follow one another
    def trunk(run : MulRun; pieces : KeyPieces; team : array<Drafting>) {
        table_rows(s, k, table_in.fmt, plane_seats(weights, table_in), d.ids, d.x, run.rows, shape.dim)
        norm_rows(s, d.x, VUL_NONE, layers[0].attn_norm, shape.dim, run, shape.eps, forms_in(0l, run), rows_for(0l, d))
        let last = shape.layers - 1l
        var forms = mul_forms(table_out, run)
        forms.floats = forms.floats || head
        for (l in range64(shape.layers)) {
            if (layers[l].deltanet && empty(team)) {
                step_deltanet(l, run)
            } elif (layers[l].deltanet) {
                round_deltanet(l, run, team)
            } else {
                step_attention(l, run, pieces, e.tok, d.cossin, team)
            }
            if (l < last) {
                rest(l, d, run, layers[l + 1l].attn_norm, forms_in(l + 1l, run), rows_for(l + 1l, d))
            } else {
                rest(l, d, run, out_norm, forms, d.normed)
            }
            let part = block_drafter == null ? -1l : part_of(block_drafter.file, l)
            if (part >= 0l) {
                block_drafter.take_layer(s, part, d.x, 0l, 0l, run.rows, run)
            }
        }
        if (head) {
            carry(d.normed.floats, e.lasts, run.rows * shape.dim * 4l)
        }
    }

    //! The rows through deltanet `l`, the gated ones into `d.att_delta`: a row of each stream, its state stepped where it lies
    def step_deltanet(l : int64; run : MulRun) {
        let y & = unsafe(layers[l])
        let cd = conv_dim(shape)
        let di = value_dim(shape)
        run_mul(s, k, y.ins, run, d.normed_delta, [VulY(at = d.rows_in, stride = cd + di), VulY(at = d.rows_in, from = cd, stride = cd + di)], muls)
        gates(l, d, run)
        let forms = mul_forms(y.out, run)
        let quants = forms == VulForms.q8          // the step writes these rows itself
        let to = d.att_delta
        var at = seat_dn_step_st16_cls(fixed_array(d.rows_in, states_of(y.nth), all_floats(), quants ? to.q8_scales : to.floats,
            quants ? to.q8 : to.floats, e.tok, to.floats))
        var pc = DnStepArgs(cd = uint(cd), kd = uint(shape.key_heads * STATE), nkh = uint(shape.key_heads), ds = uint(STATE), dconv = uint(shape.taps), beta_off = WRITE_AT, g_off = DECAY_AT,
            taps_off = y.own.taps, wnorm_off = y.own.out_norm, a_off = y.own.decay, dt_off = y.own.bias, hist_off = history_float(shape, file, 0l, y.nth, 0l), eps = shape.eps,
            qscale = 1.0 / sqrt(float(STATE)), out_f32 = quants ? 0u : 1u, beta_row_stride = uint(shape.value_heads))
        enc_dn_step_st16_cls(s.raw, s.h, at, pc, shape.value_heads * run.rows)
        if (!quants) {
            convert_rows(s, to, forms, di, run)
        }
    }

    //! ... or a round's, each stream's scanned together: the states stay as they were, and the rows stay in the window's scratch for `keep_round`
    def round_deltanet(l : int64; run : MulRun; team : array<Drafting>) {
        let y & = unsafe(layers[l])
        let cd = conv_dim(shape)
        let base = round_base(y.nth)
        run_mul(s, k, y.ins, run, d.normed_delta, [VulY(at = w.rows_in, from = base * cd, stride = cd), VulY(at = w.z, stride = value_dim(shape))], muls)
        gates(l, d, run, base)
        for (g in team) {
            convolve(l, Segment(slot = g.slot, row0 = g.row0, rows = g.n + 1l), base)
        }
        for (g in team) {
            scan_round(l, g, g.n + 1l, base, false)
        }
        output_gate(l, d.att_delta.floats, run.rows)
        convert_rows(s, d.att_delta, mul_forms(y.out, run), value_dim(shape), run)
    }

    //! the first `rows` rows of a stream of a round through deltanet `l`, the pass's rows from row `base` of the window's scratch on; its state goes on only where `keep`
    def scan_round(l : int64; g : Drafting; rows, base : int64; keep : bool) {
        let stand = states_of(layers[l].nth)
        var pc = scan_args(l, g.slot, g.row0, rows, base)
        pc.no_state = keep ? 0u : 1u
        launch_scan(few_scan, fixed_array(rows_at(w.conv, base, STEP_ROWS, conv_dim(shape) * 4l), stand, all_floats(), d.att_delta.floats, all_floats(), stand), pc)
    }

    //! The rows of the last round that stand into its streams' states, and where the head drafts the model's row of the last of each
    //! beside them. Sent, not waited for
    def keep_round(team : array<Drafting>) {
        vk_as(k.own) $ {
            open_cmd()
            for (y, l in layers, range64(shape.layers)) {
                continue if (!y.deltanet)
                let base = round_base(y.nth)
                for (g in team) {
                    scan_round(l, g, g.kept, base, true)
                    keep_ahead(l, g.slot, base + g.row0, g.kept)
                }
            }
            for (g in team) {
                image[g.slot] ^= 1l
                if (head) {
                    carry(row_last(g.row0 + g.kept - 1l), last_at(g.slot), shape.dim * 4l)
                }
            }
            send_cmd(false)
        }
    }

    //! the floats of a step's row of an attention's gated queries, keys and values
    def const step_row : int64 => 2l * q_dim(shape) + 2l * kv_dim(shape)

    //! `rows` K and V rows of a step, normed and roped as `args` says, into the planes of their streams, each where `tok` says; their Q rows too, where `args` counts their heads
    def keep_step(y : LayerMuls; rows : int64; args : GkQknRopeArgs; tok, cossin_at : RailBuf) {
        var pc = args
        if (kv_block_codec(kept_as)) {
            pc.kbase = pc.qd        // past a row's gated queries
            pc.vbase = pc.qd + pc.kvd
            keep_blocks(d, y, rows, pc, cossin_at, tok, d.rows_in, d.rows_in)
            return
        }
        var at = seat_qkn_rope_f16_cls(fixed_array(d.rows_in, d.rows_in, keys_of(y.nth), values_of(y.nth), cossin_at, y.head_norms, tok, all_floats(), d.rows_in))
        enc_qkn_rope_f16_cls(s.raw, s.h, at, pc, int64(pc.rowwg) * rows)
    }

    //! The step's rows through attention `l`, each where `tok` says and under its rope at `cossin_at`: the K and V rows into the streams'
    //! planes, Q over all the keys there, in `pieces`
    def step_attention(l : int64; run : MulRun; pieces : KeyPieces; tok, cossin_at : RailBuf; team : array<Drafting>) {
        let y & = unsafe(layers[l])
        let qd = q_dim(shape)
        let kvd = kv_dim(shape)
        let kv_mul = shape.heads / shape.kv_heads
        let row = step_row()
        let keys = keys_of(y.nth)
        let values = values_of(y.nth)
        run_mul(s, k, y.ins, run, d.normed, [VulY(at = d.rows_in, stride = row), VulY(at = d.rows_in, from = 2l * qd, stride = row), VulY(at = d.rows_in, from = 2l * qd + kvd, stride = row)], muls)
        keep_step(y, run.rows, rope_args(shape, y.q_norm, y.k_norm, row, row), tok, cossin_at)
        let forms = mul_forms(y.out, run)
        let q8k = forms == VulForms.q8k
        let turned = kept_as == KVDtype.tq4
        let whole = !turned && (q8k || forms == VulForms.q8)    // the attention writes these rows itself
        var groups = da_attn_row_wgs(shape.heads, kv_mul, pieces.count)
        var pc = DaAttnArgs(kvd = uint(kvd), hs = uint(HEAD), kv_mul = uint(kv_mul), scale = 1.0 / sqrt(float(HEAD)), qstride = uint(2l * HEAD), gated = turned ? 0u : 1u, nsplit = uint(pieces.count),
            rqk = !whole ? DA_RQ_NONE : q8k ? DA_RQ_Q8K : DA_RQ_Q8, rowwg = uint(groups), qrow = uint(row), cntoff = uint(part_floats(shape, TILE_PIECES_MOST)))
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
        var at = attn_seat(fixed_array(d.rows_in, keys, values, d.att.floats, tok, e.parts, !whole ? d.att.floats : q8k ? d.att.q8k : d.att.q8,
            !whole ? d.att.floats : q8k ? d.att.q8k_scales : d.att.q8_scales))
        da_attn_stamp_enc(kept_as, slab_of(shape), s.raw, s.h, at, pc, groups * run.rows)
        if (turned) {
            turn_back(d.att.floats, d.rows_in, row, run.rows)
        }
        if (!whole) {
            convert_rows(s, d.att, forms, qd, run)
        }
    }

    //! the planes of the rows walk over keys and values as they are kept
    def const attn_seat(planes : RailBuf[8]) : VkDescriptorSet =>
        kept_as == KVDtype.q8_0 ? seat_da_attn_q8_cls(planes) : kept_as == KVDtype.tq4 ? seat_da_attn_tq4_cls(planes) : kept_as == KVDtype.nvfp4 ? seat_da_attn_nv4_cls(planes) : seat_da_attn_f16_cls(planes)

    //! what is left of a place past its first `bytes`
    def static past(r : RailBuf; bytes : int64) : RailBuf => RailBuf(dev = r.dev, bytes = r.bytes - bytes, bit = r.bit, off = r.off + bytes)

    //! `rows` of the step's rows from its row `row0` on, one stream's, over attention `nth`'s keys in `count` pieces, into the partial sums
    def tile_rows(nth, row0, rows, count : int64; tok : RailBuf) {
        let row = step_row()
        let kv_mul = shape.heads / shape.kv_heads
        var pc = tile_args(shape, rows, row, count)
        var at = seat_fa_khr_dec_cls(fixed_array(past(d.rows_in, row0 * row * 4l), keys_of(nth), values_of(nth),
            past(e.parts, row0 * row_sums(count)), past(tok, row0 * TOK_META_BYTES)))
        enc_fa_khr_dec_h256_cls(s.raw, s.h, at, pc, fa_dec_groups(shape.kv_heads, rows, kv_mul) * count)
    }

    //! `tile_rows` recorded at load from every row a stream's rows can start at: rounds of uneven drafts start them anywhere
    def rehearse_tiles() {
        let tok = e.tok
        vk_as(k.own) $ {
            open_cmd()
            for (most in range64(2l, drafts + 2l)) {
                let count = tile_pieces(most, DA_NSPLIT_MAX).count
                for (at in range64(binds_any_row(count) ? attentions * STEP_ROWS : 0l)) {
                    tile_rows(at % attentions, at / attentions, 1l, count, tok)
                }
            }
            send_cmd(true)
        }
    }

    //! the logits of the rows in `d.normed`, and to the host what the rows' tokens are drawn from
    def step_head(run : MulRun; draws : Draws) {
        run_mul(s, k, table_out, run, d.normed, [VulY(at = e.logits, stride = shape.vocab)], muls)
        if (draws.best) {
            pick_best(run, shape.vocab)
            carry(e.pick, RailBuf(dev = desk_out.buf), run.rows * 4l)
        }
        if (draws.top) {
            carry(desk(top_asks_word(shape) * 4l, run.rows * SEL_WORDS * 4l), e.top_asks, run.rows * SEL_WORDS * 4l)
            var at = seat_cls_select(fixed_array(e.logits, e.top_asks, e.top[0], e.top[1], e.top[2], e.top[3]))
            var pc = GkClsSelArgs(vocab = uint(shape.vocab))
            enc_cls_select(s.raw, s.h, at, pc, run.rows)
            for (from, i in e.top, range64(SEL_PLANES)) {
                carry(from, RailBuf(dev = desk_out.buf, off = top_byte(shape, i)), cls_sel_plane_bytes(i, run.rows))
            }
        }
        if (draws.row) {
            carry(e.logits, RailBuf(dev = desk_out.buf, off = STEP_ROWS * 4l), run.rows * shape.vocab * 4l)
        }
    }

    //! the best token of each row at `e.logits`, `ids` logits long
    def pick_best(run : MulRun; ids : int64) {
        var pc = ArgmaxArgs(vocab = uint(ids))
        var part_at = seat_cls_argmax_part(fixed_array(e.logits, e.slice_max, e.slice_id))
        enc_cls_argmax_part(s.raw, s.h, part_at, pc, run.rows * int64(CLS_ARGMAX_CHUNKS))
        var fin_at = seat_cls_argmax_fin(fixed_array(e.slice_max, e.slice_id, e.pick))
        enc_cls_argmax_fin(s.raw, s.h, fin_at, pc, run.rows)
    }

    //! the weights and the commands go here, and with the kit whatever else the model had on the card
    def finalize {
        if (k.own != null) {
            vkd_drop_kv_codec(intptr(k.own))
            vk_as(k.own) $ {
                if (!empty(spent)) {
                    open_cmd()
                    send_cmd(true)
                    await_card()
                }
                for (raw in values(steps)) {
                    free_transient_cmd(raw)
                }
                for (raw in idle) {
                    free_transient_cmd(raw)
                }
                delete weights
                unsafe {
                    delete block_drafter
                    delete tower
                }
            }
        } else {
            unsafe {
                delete block_drafter
                delete tower
            }
        }
        delete kv
        delete kept
        delete extra_kv
        delete extra_kept
        delete k
        delete file
        delete book
        delete layers
        delete table_out
        delete join
        delete likely
        delete head_kv
        delete owed
        delete depths
        delete guess
        delete image
        delete cossin
        delete segs
        delete seen_at
        unsafe {
            delete steps
            delete idle
            delete spent
            delete s
            delete said
        }
    }
}


//! `rows` rows' scratch of a pass, a step's or a window's
def private lay_pass(var b : VulBump; m : Qwen35Vulkan; most : MulRun) : PassSpans {
    let s = m.shape
    let n = most.step ? most.rows : padded_rows(most.rows)
    var norms, norms_delta, outs, outs_delta, downs, pairs : VulForms
    norms.floats = m.drafts > 0l
    pairs.floats = true
    for (run in [most, most.step ? most : step_rows(FEW_ROWS)]) {
        if (m.head) {
            norms |= mul_forms(m.head_kv, run)
            pairs |= mul_forms(m.join, run)
        }
        for (y, l in m.layers, count()) {
            norms |= mul_forms(y.gated, run)
            downs |= mul_forms(y.down, run)
            if (y.deltanet) {
                norms_delta |= m->forms_in(int64(l), run)
                outs_delta |= mul_forms(y.out, run)
            } else {
                norms |= m->forms_in(int64(l), run)
                outs |= mul_forms(y.out, run)
            }
        }
    }
    if (most.step) {
        norms |= mul_forms(m.table_out, most) | norms_delta
        outs |= outs_delta
    }
    outs.floats = true
    outs_delta.floats = true
    var p = PassSpans()   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
    p.ids = take(b, n * 4l)
    p.cossin = take_floats(b, n, s.rope)
    p.x = take_floats(b, n, s.dim)
    p.y = take_floats(b, n, s.dim)
    p.normed = take_x(b, n, s.dim, norms)
    p.att = take_x(b, n, max(q_dim(s), most.step ? value_dim(s) : 0l), outs)
    if (most.step) {
        p.normed_delta = p.normed
        p.att_delta = p.att
        p.rows_in = take_floats(b, n, max(2l * q_dim(s) + 2l * kv_dim(s), conv_dim(s) + value_dim(s)))
    } else {
        p.normed_delta = take_x(b, n, s.dim, norms_delta, true)
        p.att_delta = take_x(b, n, value_dim(s), outs_delta, true)
        p.rows_in = take_floats(b, n, max(2l * q_dim(s), conv_dim(s)))
        p.keys = take_floats(b, n, kv_dim(s))
        p.values = take_floats(b, n, kv_dim(s))
        p.z = take_floats(b, n, value_dim(s))
        p.conv = take_floats(b, n, conv_dim(s))
    }
    if (kv_block_codec(m.kept_as)) {
        if (most.step) {
            p.keys = take_floats(b, n, kv_dim(s))
            p.values = take_floats(b, n, kv_dim(s))
        } else {
            p.tok = take(b, n * TOK_META_BYTES)
            p.head_tok = take(b, n * TOK_META_BYTES)
        }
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

def private lay_step(var b : VulBump; s : Qwen35Shape; head : bool) : StepSpans {
    var e : StepSpans   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
    e.tok = take(b, STEP_ROWS * TOK_META_BYTES)
    e.parts = take_floats(b, 1l, part_floats(s, TILE_PIECES_MOST) + STEP_ROWS * s.heads)
    e.logits = take_floats(b, STEP_ROWS, s.vocab)
    e.slice_max = take_floats(b, STEP_ROWS, int64(CLS_ARGMAX_CHUNKS))
    e.slice_id = take_floats(b, STEP_ROWS, int64(CLS_ARGMAX_CHUNKS))
    e.pick = take_floats(b, STEP_ROWS, 1l)
    e.top_asks = take_floats(b, STEP_ROWS, SEL_WORDS)
    for (to, i in e.top, range64(SEL_PLANES)) {
        to = take(b, cls_sel_plane_bytes(i, STEP_ROWS))
    }
    if (head) {
        e.lasts = take_floats(b, STEP_ROWS, s.dim)
        e.head_tok = take(b, STEP_ROWS * TOK_META_BYTES)
    }
    return e
}

def private each_mul(m : Qwen35Vulkan; blk : block<(what : VulMul) : void>) {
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
    if (m.tower != null) {
        m.tower.each_mul(blk)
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

//! `m` as the record of that race names it: its cache's format, its deltanet's kernel, the planes a window multiplies by and the heap they stand in, how
//! it cuts each format's and the alternates it is served, and the sources of the steps and windows it timed
def few_rows_key(m : Qwen35Vulkan) : string {
    let all = build_string() $(var words) {
        words |> write("qwen35 {m.shape.dim} {m.kept_as} {m.scan} {m.k.knees} {vk_alt_served()} {g_gpu.weights_host} {driver_sources_digest(get_this_module_dir(), "qwen35")}")
        each_mul(m) $(what) {
            return if (what.steps_only)
            for (p in what.planes) {
                words |> write(" {p.fmt} {p.n} {p.d}")
            }
        }
    }
    return "{hash(all)}"
}

//! the scratch's bytes, or the spans themselves once `b` has a buffer
def private lay_scratch(var m : Qwen35Vulkan; var b : VulBump) {
    let fork = b.bytes
    m.w = lay_pass(b, m, window_rows(WINDOW))
    if (m.tower != null) {              // a picture is made into rows before anything of a window's stands
        let end = b.bytes
        b.bytes = fork
        m.tower.lay_scratch(b)
        b.bytes = max(b.bytes, end)
        m.tower.made = take_floats(b, padded_rows(m.tower.cap), m.shape.dim)
        m.seen = take_floats(b, WINDOW, m.shape.dim)
    }
    m.d = lay_pass(b, m, step_rows(STEP_ROWS))
    m.e = lay_step(b, m.shape, m.head)
    if (m.kept_as == KVDtype.tq4) {
        m.signs = take_floats(b, 1l, KV_TQ4_SIGNS)
    }
    var most = 0l
    each_mul(m) $(what) {
        most = max(most, mul_scratch(m.k, what))
    }
    m.muls = take(b, most)
    if (m.block_drafter != null) {
        m.block_drafter.lay_scratch(b, FEW_ROWS, WINDOW, m.likely)
        m.block_drafter.muls = m.muls
    }
    if (m.tower != null) {
        m.tower.muls = m.muls
    }
}

//! a layer's multiplies and norms; `steps_only` = of one no prompt's window goes through
def private lay_layer(var m : Qwen35Vulkan; y : Qwen35Layer; steps_only : bool = false) : LayerMuls {
    let w & = unsafe(m.weights)
    var l = LayerMuls(deltanet = y.deltanet, nth = y.nth, attn_norm = m->norm(y.attn_norm), ffn_norm = m->norm(y.ffn_norm), decay_first = y.decay_first)
    l.out <- vul_mul(m.k, w, [m->plane(y.o)], steps_only)
    l.gated <- vul_mul(m.k, w, [m->plane(y.gate), m->plane(y.up)], steps_only)
    l.down <- vul_mul(m.k, w, [m->plane(y.down)], steps_only)
    if (y.deltanet) {
        l.ins <- vul_mul(m.k, w, [m->plane(y.q), m->plane(y.k)], steps_only)
        if (m.file.weights.planes[y.v].norm) {
            l.f32_gates = m->norm(y.v)
        } else {
            l.gates <- vul_mul(m.k, w, [m->plane(y.decay_first ? y.v : y.later), m->plane(y.decay_first ? y.later : y.v)], steps_only)
        }
        l.own = delta_numbers(m.shape, y.nth)
    } else {
        l.ins <- vul_mul(m.k, w, [m->plane(y.q), m->plane(y.k), m->plane(y.v)], steps_only)
        let q = m->norm(y.q_norm)
        let k = m->norm(y.k_norm)
        let first = min(q.off, k.off)
        l.head_norms = RailBuf(dev = q.dev, bytes = max(q.off + q.bytes, k.off + k.bytes) - first, off = first)
        l.q_norm = uint((q.off - first) / 4l)
        l.k_norm = uint((k.off - first) / 4l)
    }
    return <- l
}

//! the multiplies of the file's planes, and where a deltanet's own numbers go
def private lay_layers(var m : Qwen35Vulkan) {
    let f & = unsafe(m.file)
    let w & = unsafe(m.weights)
    m.table_in = m->plane(f.embed)
    m.table_out <- vul_mul(m.k, w, [m->plane(f.head)], true)
    m.out_norm = m->norm(f.out_norm)
    m.layers |> reserve(long_length(f.layers) + 1l)
    for (y in f.layers) {
        m.layers |> emplace(lay_layer(m, y))
    }
    if (m.drafts > 0l) {
        var ids = m->plane(f.head)
        ids.d = draft_ids(m.shape, g_env_vulkan.vk_draft_rows)
        m.likely <- vul_mul(m.k, w, [ids], true)
    }
    if (m.block_drafter != null) {
        m.block_drafter.lay_weights(m.k)
    }
    if (m.tower != null) {
        m.tower.lay_weights(m.k)
    }
    if (m.head) {
        let own & = unsafe(f.drafter)
        m.layers |> emplace(lay_layer(m, own.layer, true))
        m.join <- vul_mul(m.k, w, [m->plane(own.join)])
        m.head_kv <- vul_mul(m.k, w, [m->plane(own.layer.k), m->plane(own.layer.v)])
        m.token_norm = m->norm(own.token_norm)
        m.row_norm = m->norm(own.row_norm)
        m.head_norm = m->norm(own.out_norm)
    }
}

//! the deltanets' own numbers to where their kernels read them; the attention's counters at zero, and the streams' rows: it weighs one nobody wrote
//! at nothing, and a NaN there would stay one
def private put_numbers(var m : Qwen35Vulkan) {
    m->open_cmd()
    for (y, l in m.file.layers, m.layers) {
        continue if (!y.deltanet)
        for (plane, to in [y.conv, y.out_norm, y.decay, y.decay_bias], [l.own.taps, l.own.out_norm, l.own.decay, l.own.bias]) {
            let from = m->norm(plane)
            cmd_copy_range(m.s.raw, from.dev, from.off, m.floats, int64(to) * 4l, from.bytes)
        }
    }
    cmd_fill_zero(m.s.raw, m.e.parts.dev, m.e.parts.off, m.e.parts.bytes)
    for (plane in m.kv) {
        cmd_fill_zero(m.s.raw, plane, 0l, m->plane_bytes())
    }
    m->send_cmd(true)
    m->await_card()
}

//! the signs of tq4's rotation to where its kernels read them
def private put_signs(m : Qwen35Vulkan) {
    return if (m.kept_as != KVDtype.tq4)
    var inscope signs : array<float>
    tq4_fill_signs(signs, KV_TQ4_SIGNS)
    upload_region_at(m.signs.dev, m.signs.off, unsafe(addr<uint8 const?>(signs[0])), KV_TQ4_SIGNS * 4l)
}

//! the row walk's form for the model's heads
def private slab_of(s : Qwen35Shape) : DaSlab => da_slab_of(false, s.heads / s.kv_heads)

//! the kernels that put rows into a cache kept as `kv`
def private store_kernels_there(kv : KVDtype) : bool {
    return ensure_qkn_rope_f16_cls() if (!kv_block_codec(kv))
    return false if (!ensure_qkn_rope_cls())
    return ensure_kv_tq4_store_cls() && ensure_kv_tq4_unrot_cls() if (kv == KVDtype.tq4)
    return kv == KVDtype.nvfp4 ? ensure_kv_nv4_store_cls() : ensure_kv_q8_store_cls()
}

//! ... and those that read a prompt's from it: tq4's rows come out as floats, not yet under their gates
def private read_kernels_there(khr : bool; kv : KVDtype) : bool {
    let blocks = kv_block_codec(kv)
    let gated = kv != KVDtype.tq4
    return khr_kq_tile_on() && fa_stamp_pair_ensure(true, HEAD, gated, false, false, gated, blocks) if (khr)
    return fa_stamp_pair_ensure(false, HEAD, gated, false, false, gated, blocks) && fa_stamp_wide_ensure(gated, gated, blocks)
}

//! the keys past which a round's rows take the prompt's kernel, LONG_MAX = they never do. `asked` is the box's setting: 0 = never, over 0 =
//! on every card as on KHR matrix cores. On the vendor's own a small model's rounds lose by it over a thousand keys or two, and a large one's gain over more
def rounds_tile_past(there, khr : bool; asked : int64) : int64 =>
    !there || asked == 0l ? LONG_MAX : (khr || asked > 0l) ? RD_UNSPLIT_POS : RD_WIDE_POS

//! every kernel the driver launches itself, "" = the card took them all
def private missing_kernels(var m : Qwen35Vulkan) : string {
    var inscope gone : array<string>
    if (kv_block_codec(m.kept_as) && !vkd_take_kv_codec(intptr(m.k.own), fa_codec_of(m.kept_as))) {        // the kernels asked for below are built for it
        return "another model on this card keeps its cache in another format of blocks than {m.kept_as}: they need one format, or f16"
    }
    m.khr = !cm2_fa_on()
    m.scan = (vk_dn_chunk_wanted() && ensure_dn_scan_chunk_st16_cls()) ? Scan.chunks : (khr_kq_tile_on() && ensure_dn_scan32_st16_cls()) ? Scan.lanes : Scan.rows
    let tile = m.kept_as == KVDtype.f16 && khr_kq_tile_on() && ensure_fa_khr_dec_h256_cls()       // it reads halves
    m.far_ok = tile && g_env_vulkan.vk_attn_tile_far != 0l
    m.round_past = rounds_tile_past(tile, m.khr, g_env_vulkan.vk_attn_tile)
    m.few_scan = khr_kq_tile_on() && ensure_dn_scan32_st16_cls() ? Scan.lanes : Scan.rows
    m.top_ok = g_gpu.max_wg_invocations >= int64(CLS_SELECT_WG) && ensure_cls_select()
    for (what, there in ["a prompt's attention", "the rope", "a step's attention", "a deltanet's convolution", "its window", "its gate", "its tail", "its step", "its float gates", "the best token", "the drafting head's rows", "a picture's rows", "the block drafter"],
        [read_kernels_there(m.khr, m.kept_as), store_kernels_there(m.kept_as), da_attn_stamp_ensure(m.kept_as, slab_of(m.shape)), ensure_dn_conv_cls(), m.scan != Scan.rows && (m.drafts == 0l || m.few_scan != Scan.rows) || ensure_dn_scan_st16_cls(),
            ensure_dn_scan_p3_cls(), ensure_dn_tail_cls(), ensure_dn_step_st16_cls(), ensure_dn_ba_cls() && ensure_router_gemv_cls(), ensure_cls_argmax_part() && ensure_cls_argmax_fin(), !m.head || ensure_cat2_cls(),
            m.tower == null || tower_kernels_there(*m.tower),
            m.block_drafter == null || dflash_kernels_there()]) {
        if (!there) {
            gone |> push(what)
        }
    }
    return empty(gone) ? "" : "the card takes no kernel for {join(gone, ", ")}"
}

def private rehearse_rounds(var m : Qwen35Vulkan) {
    if (m.block_drafter != null) {
        for (n in range64(1l, m.drafts + 1l)) {
            var inscope lone <- [Drafting(n = n)]
            m->draft_blocks(lone)
        }
        for (rows in range64(1l, STEP_ROWS + 1l)) {
            var inscope runs <- [DflashRows(rows = rows)]
            m->block_keeps(runs, rows)
            m->await_card()
        }
        m.block_drafter.seen[0] = DflashSeen()
    }
    for (streams in range64(1l, min(TEAM, m.plan.streams) + 1l)) {
        for (n in range64(1l, min(m.drafts, m->round_rows(streams) / streams - 1l) + 1l)) {
            var inscope team <- [for (i in range64(streams)); Drafting(slot = i, n = n, row0 = i * (n + 1l), kept = 1l)]
            for (keys in [1l, RD_UNSPLIT_POS + 1l, RD_WIDE_POS + 1l]) {
                if (keys <= m.plan.ctx) {
                    m->send_round(team, Draws.best, keys)
                }
            }
            m->keep_round(team)
            m->await_card()
        }
    }
    if (m.plan.streams > 1l && m.plan.ctx > m.round_past) {
        m->rehearse_tiles()
        m->await_card()
    }
    for (stands in m.image) {
        stands = 0l
    }
}

def private rehearse_window(var m : Qwen35Vulkan; run : MulRun) {
    m.segs |> clear()
    m.segs |> push(Segment(rows = run.rows, ends = true))
    var inscope runs : array<DflashRows>
    if (m.block_drafter != null) {
        runs |> push(DflashRows(rows = run.rows))
    }
    m.few_rows = run.step ? run.rows : 0l
    m->window_launches(run, runs)
    m->await_card()
}

//! A pass of every kind recorded and not sent: every kernel gets made, and every shape of step is left recorded.
//! "" = the card took them all
def private rehearse(var m : Qwen35Vulkan) : string {
    m.rehearsing = true
    m.segs |> reserve(STEP_ROWS)
    m.marks |> reserve(STEP_ROWS * KEEP_INSIDE)
    m.owed |> reserve(STEP_ROWS)
    for (most in [step_rows(FEW_ROWS), window_rows(WINDOW)]) {
        each_run(most) $(run) {     // a multiply's kernel goes by the rows of a window, and few multiply either way
            rehearse_window(m, run)
        }
    }
    if (m.tower != null) {
        m->encode_picture(m.tower->most_patches())      // no other takes more commands
        m.tower->every_size(m.k) $(n) {
            m->encode_picture(n)
        }
        m.seen_at |> reserve(WINDOW)
    }
    m.segs |> clear()
    for (rows in range64(1l, min(m.plan.streams, STEP_ROWS) + 1l)) {
        for (keys in [1l, RD_UNSPLIT_POS + 1l, RD_WIDE_POS + 1l]) {
            continue if (keys > m.plan.ctx)
            for (draws in [Draws.best, Draws.top, Draws.row, Draws.best | Draws.top, Draws.best | Draws.row, Draws.top | Draws.row, Draws.best | Draws.top | Draws.row]) {
                if ((m.top_ok || !draws.top) && (rows > 1l || popcnt(uint(draws)) == 1u)) {
                    m->step_cmd(step_rows(rows), draws, m->key_pieces(rows, keys))
                }
            }
        }
    }
    if (m.drafts > 0l) {
        rehearse_rounds(m)
    }
    m.rehearsing = false
    // a command each for the streams that begin together and one that finds them unread, on top of a window's; a round
    // sends up to three besides its own: the drafts, the rows it keeps and those a block drafter does
    let most = long_length(m.idle) + max(m.plan.streams, 3l) + 1l
    m.spent |> reserve(most)
    m.idle |> reserve(most)
    while (long_length(m.idle) < most) {
        m.idle |> push(alloc_transient_cmd())
    }
    return empty(m.s.gone) ? "" : "the card takes no kernel for {m->gone_kernels()}"
}

def private extra_buf(p : MemPlan; bytes : int64) : uint64 =>
    p.extra_place == ExtraPlace.host ? make_host_buf(bytes, false, [cached = true, soft = true]).buf : make_device_buf(bytes, [soft = true])

//! the buffers a stream's rows, states and histories lie in; "" = the card gave them
def private take_streams(var m : Qwen35Vulkan) : string {
    let s & = unsafe(m.shape)
    let p & = unsafe(m.plan)
    let places = m->own_places()
    let rows = m->plane_bytes()
    let state = int64(state_bytes(s, m.file))
    m.floats_bytes = history_start(s, m.file) * 4l + places * int64(history_bytes(s, m.file))
    for (what, bytes in ["a layer's keys", "the streams' states", "the convolutions' rows"], [rows, p.streams * state, m.floats_bytes]) {
        if (!vk_range_ok(bytes)) return "{what} are {bytes >> 20l} MB and the card's kernels reach {vk_max_storage_range() >> 20l}: a shorter context or fewer streams fit"
    }
    m.image |> resize(state_places(p))
    m.kv <- [for (_i in range64(2l * m.attentions)); make_device_buf(rows, [soft = true])]
    m.states = make_device_buf(p.streams * state, [soft = true])
    m.kept_each = max(int64(VUL_SLAB) / state, 1l)
    let kept = places - p.streams
    m.kept <- [for (i in range64((kept + m.kept_each - 1l) / m.kept_each)); make_device_buf(min(kept - i * m.kept_each, m.kept_each) * state, [soft = true])]
    m.floats = make_device_buf(m.floats_bytes, [soft = true])
    if (m.head) {
        m.lasts = make_device_buf(places * s.dim * 4l, [soft = true])
    }
    if (m.block_drafter != null) {
        let why = m.block_drafter.take_rings(p.streams, p.extra_checkpoints)
        if (!empty(why)) return why
    }
    if (p.extra_tokens > 0l) {
        let each = m->extra_bytes()
        m.extra_each = max(int64(VUL_SLAB) / each, 1l)
        m.extra_kv <- [for (_ in m.kv); extra_buf(p, p.extra_tokens * int64(row_bytes(s, m.kept_as)))]
        m.extra_kept <- [for (i in range64((p.extra_checkpoints + m.extra_each - 1l) / m.extra_each)); extra_buf(p, min(p.extra_checkpoints - i * m.extra_each, m.extra_each) * each)]
        if (has_value(m.extra_kv, 0ul) || has_value(m.extra_kept, 0ul)) return "the {int64(p.extra_bytes >> 20ul)} MB of the extra cache were refused {p.extra_place == ExtraPlace.host ? "in main memory" : "on the card"}"
    }
    return has_value(m.kv, 0ul) || has_value(m.kept, 0ul) || m.states == 0ul || m.floats == 0ul || m.head && m.lasts == 0ul ? "the card refused the {int64(p.gpu_bytes >> 20ul)} MB of the plan" : ""
}

//! the model's, and those of the files beside it
def private weight_bytes(m : Qwen35Vulkan) : uint64 => (dev_image_bytes(m.file.weights, VUL_SLAB) + (m.block_drafter == null ? 0ul : dflash_image_bytes(m.block_drafter.file))
    + (m.tower == null ? 0ul : tower_image_bytes(m.tower.file)))

//! ... and the buffers they go in, `image` in all of the `free` bytes the card has to give; "" = they are there
def private take_weights(var m : Qwen35Vulkan; image, free : uint64) : string {
    let why = refuse_weights(image, free)
    return why if (!empty(why))
    m.weights <- vul_image_room(m.file.weights, IMAGE)
    if (m.block_drafter != null) {
        m.block_drafter.weights <- dflash_image_room(m.block_drafter.file)
    }
    if (m.tower != null) {
        m.tower.weights <- tower_image_room(m.tower.file)
    }
    let taken = !empty(m.weights.bufs) && (m.block_drafter == null || !empty(m.block_drafter.weights.bufs)) && (m.tower == null || !empty(m.tower.weights.bufs))
    return taken ? "" : "the card refused the {int64(image >> 20ul)} MB of the weights"
}

//! everything there is to allocate, and the weights onto the card
def private settle(var m : Qwen35Vulkan; how : LlmSettings) : string {
    var why = refuse_norm(m.shape.dim)
    if (!empty(why)) return why
    why = missing_kernels(m)
    if (!empty(why)) return why
    let free = vul_plan_room()
    let image = weight_bytes(m)
    why = take_weights(m, image, free)
    if (!empty(why)) return why
    lay_layers(m)
    each_mul(m) $(what) {
        why = empty(why) ? refuse_mul(m.k, what, FEW_ROWS) : why
    }
    why = empty(why) ? refuse_table(m.table_in.fmt, plane_seats(m.weights, m.table_in)) : why
    if (!empty(why)) return why
    var counted = VulBump()
    lay_scratch(m, counted)
    m.plan = plan_card(m.file, how, free, image + uint64(counted.bytes) + uint64(history_start(m.shape, m.file)) * 4ul + 2ul * uint64(m.attentions * m->plane_slack()), m.head,
        m.block_drafter == null ? 0ul : dflash_ring_bytes(m.block_drafter.shape), [fragment = FRAGMENT_ROWS])
    if (!empty(m.plan.why)) return m.plan.why
    if (m.drafts > 0l) {
        if (m->round_rows(1l) <= m.drafts) return "{layers_of(m.file, true)} deltanets: with {m.drafts} drafts a round up to {WINDOW / (m.drafts + 1l)} are served"
        m.guess |> resize(m->desk_guess_words())
    }
    why = take_streams(m)
    if (!empty(why)) return why
    m.scratch = make_device_buf(counted.bytes, [soft = true])
    m.desk_in = make_host_buf(m->window_tok_at() + (kv_block_codec(m.kept_as) ? 2l * WINDOW * TOK_META_BYTES : 0l), false, [soft = true])
    m.desk_out = make_host_buf(desk_out_bytes(m.shape) + m->desk_guess_words() * 4l, false, [cached = true, soft = true])
    if (m.scratch == 0ul || m.desk_in.buf == 0ul || m.desk_out.buf == 0ul) return "the card refused the {counted.bytes >> 20l} MB of a pass's scratch"
    if (m.tower != null) {
        why = m.tower.take_desk()
        if (!empty(why)) return why
    }
    var b = VulBump(dev = m.scratch)
    lay_scratch(m, b)
    why = land_vul_kit(m.k)
    if (!empty(why)) return why
    to_log(LOG_INFO, "qwen35 on vulkan: {int64(m.plan.gpu_bytes >> 20ul)} MB of the {int64(free >> 20ul)} MB there are: weights {int64(image >> 20ul)}, scratch {counted.bytes >> 20l}, {m.plan.streams} streams of {m.plan.ctx} tokens and {m.plan.checkpoints} checkpoints, extra cache of {m.plan.extra_tokens} tokens and {m.plan.extra_checkpoints} states{m.plan.extra_place == ExtraPlace.host ? " in main memory" : ""}\n")
    why = rehearse(m)
    if (!empty(why)) return why
    land_vul_image(m.file.weights, m.weights)
    if (m.block_drafter != null) {
        m.block_drafter.land()
    }
    if (m.tower != null) {
        land_vul_image(m.tower.file.weights, m.tower.weights)
    }
    put_signs(m)
    put_numbers(m)
    return ""
}

//! `few_rows` off the card's record, or raced where it has none. A race that a setting or a short context has each load run is on no record
def settle_few_rows(var m : Qwen35Vulkan) {
    let under = m.plan.ctx < FEW_ROWS ? "a context of under {FEW_ROWS} tokens" : vul_multiply_settings()
    let key = few_rows_key(m)
    m.few_rows = empty(under) ? min(vk_few_rows(key), FEW_ROWS) : -1l
    return if (m.few_rows >= 0l)
    m->race_few_rows()
    var kept = ""
    if (empty(under)) {
        set_vk_few_rows(key, m.few_rows)
        kept = keep_vulkan_races()
    }
    say_load_races("vulkan", 1, kept, under)
}

def private slow_paths(m : Qwen35Vulkan) : array<string> {
    var gaps <- missing_lines(m.s)
    if (m.scan != Scan.chunks && (vk_dn_chunk_wanted() || g_env_vulkan.dn_chunk == 0l || !khr_kq_tile_on())) {       // else the card's race turned it down
        gaps |> push("{g_env_vulkan.dn_chunk == 0l ? "DASLLAMA_DN_CHUNK=0 leaves out the" : "no"} kernel for sixteen rows of a prompt through a deltanet at once: they go one at a time")
    }
    if (m.drafts > 0l && m.few_scan == Scan.rows) {
        gaps |> push("no kernel for a round's rows through a deltanet at once: they go one at a time")
    }
    if (!m.far_ok) {
        gaps |> push("{g_env_vulkan.vk_attn_tile_far == 0l ? "DASLLAMA_VK_ATTN_TILE_FAR=0 leaves out the" : "no"} kernel for one stream's step over many keys: the one for few keys walks them")
    }
    if (g_env_vulkan.vk_attn_tile == 0l && m.drafts > 0l) {
        gaps |> push("DASLLAMA_VK_ATTN_TILE=0 leaves out the kernel for a round's rows over many keys: the one for few keys walks them")
    }
    if (!m.top_ok) {
        gaps |> push("no kernel for a sampled row's largest logits: the host reads whole rows")
    }
    if (!empty(m.file.headless)) {
        gaps |> push("nothing is drafted: {m.file.headless}")
    }
    return <- gaps
}

//! the file as this driver serves it, its drafting head with it
def private open_file(path : string; how : LlmSettings; words : bool) : Qwen35File =>
    <- open_to_draft(path, without_dflash(how), words, true) $(f) => refuse_qwen35_card(f, "Vulkan")

//! ... and the block drafter the settings name
def private open_drafter(how : LlmSettings; trunk : Qwen35Shape) : DflashFile => <- open_dflash_card(how, trunk, "Vulkan")

def private image_of(f : Qwen35File) : ImageKind {
    var kind = IMAGE
    kind.beside = f.beside
    return kind
}

def refuses_qwen35_vulkan(path : string; how : LlmSettings) : string {
    var inscope file <- open_file(path, how, false)
    let why = refuse_opened(file, how)
    return why if (!empty(why))
    var inscope drafter <- open_drafter(how, file.shape)
    return drafter.why if (!empty(drafter.why))
    var inscope tower <- open_tower_vulkan(how, file.shape)
    return tower.why if (!empty(tower.why))
    return vk_moe_init() ? refuse_unbaked(file, how, !empty(drafter.path), dflash_image_bytes(drafter) + tower_image_bytes(tower), VUL_SLAB, vul_plan_room()) : ""
}

//! the images still to bake, or the model's where all of them stand
def qwen35_vulkan_image(path : string; how : LlmSettings) : string {
    var inscope file <- open_file(path, how, false)
    return "" if (!empty(file.why))
    var inscope drafter <- open_drafter(how, file.shape)
    var inscope tower <- open_tower_vulkan(how, file.shape)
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

def qwen35_vulkan_image_ready(path : string; how : LlmSettings) : bool {
    var inscope file <- open_file(path, how, false)
    return false if (!empty(file.why) || !dev_image_stands(file.weights, path, image_of(file)))
    var inscope drafter <- open_drafter(how, file.shape)
    var inscope tower <- open_tower_vulkan(how, file.shape)
    return empty(drafter.why) && dflash_image_ready(drafter) && empty(tower.why) && tower_image_ready(tower)
}

def bake_qwen35_vulkan(path : string; how : LlmSettings) : string {
    var inscope file <- open_file(path, how, false)
    let why = refuse_opened(file, how)
    return why if (!empty(why))
    var inscope drafter <- open_drafter(how, file.shape)
    return drafter.why if (!empty(drafter.why))
    var inscope tower <- open_tower_vulkan(how, file.shape)
    return tower.why if (!empty(tower.why))
    if (!dev_image_stands(file.weights, path, image_of(file))) {
        let failed = bake_dev_image(file.weights, path, image_of(file))
        return failed if (!empty(failed))
    }
    let failed = bake_dflash(drafter)
    return empty(failed) ? bake_tower(tower) : failed
}

//! the DFlash file the settings name, in place of the model's own drafting head; "" with none too
def private open_block_drafter(var m : Qwen35Vulkan; how : LlmSettings) : string {
    var inscope f <- open_drafter(how, m.shape)
    return f.why if (!empty(f.why) || empty(f.path))
    let why = serve_dflash(f)
    return why if (!empty(why))
    m.drafts = min(drafts_of(f.shape, how), ROUND_ROWS - 1l)     // a longer block drafts whole, and those a round has rows for are scored
    m.head = false
    m.block_drafter = new Qwen35DflashVulkan(shape = f.shape)
    m.block_drafter.file <- f
    return ""
}

//! the tower of the file the settings name; "" with none too
def private open_tower(var m : Qwen35Vulkan; how : LlmSettings) : string {
    var inscope f <- open_tower_vulkan(how, m.shape)
    return f.why if (!empty(f.why) || empty(f.path))
    let why = serve_tower(f)
    return why if (!empty(why))
    m.tower = new Qwen35TowerVulkan(shape = f.shape, cap = cap_of(how))
    m.tower.file <- f
    return ""
}

//! the file at `path` served from this box's card; null = `why` says what keeps it from it
def load_qwen35_vulkan(path : string; how : LlmSettings; var why : string&) : Qwen35Vulkan? {
    var file <- open_file(path, how, true)
    why = refuse_opened(file, how)
    let drafts = drafts_of(file.shape, how)
    var m = new Qwen35Vulkan(shape = file.shape, kept_as = kept_as(how), drafts = drafts, head = drafts > 0l)
    m.file <- file
    if (empty(why)) {
        why = open_block_drafter(*m, how)
    }
    if (empty(why)) {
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
        apply_box_profile_runtime()
        m.k <- make_vul_kit(WINDOW)
        why = m.k.err
    }
    if (empty(why)) {
        vk_as(m.k.own) $ {
            why = settle(*m, how)
        }
    }
    if (!empty(why)) {
        unsafe {
            delete m
        }
        return null
    }
    for (what in slow_paths(*m)) {
        log_slow_path("qwen35 on vulkan", what)
    }
    m.depths <- [for (_ in range64(m.plan.streams)); DraftDepth(worth = WORTH, next = m.drafts)]
    m.cossin <- rope_table(m.file, m.plan.ctx)
    m.said = new Qwen35Text()
    m.said.said = unsafe(addr(m.file.words))
    m.book <- make_slots(m.plan, m.shape.vocab, false, OPENER)
    settle_few_rows(*m)
    return m
}
