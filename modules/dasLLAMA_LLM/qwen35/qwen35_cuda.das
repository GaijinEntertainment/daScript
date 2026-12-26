options gen2
options _dasllama_internal = true

module qwen35_cuda shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_chat_template
require dasllama/dasllama_common   // the box profile
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_mul
require dasllama/dasllama_cuda_weight_image
require dasllama/dasllama_gpu_knee   // the attention's raced split
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gpu_tier   // the layout of a landing
require dasllama/dasllama_kqformat
require dasllama/dasllama_sampler
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require dasllama_llm/dasllama_slots
require qwen35/qwen35_card
require qwen35/qwen35_file
require math

//! Qwen3.5 on an NVIDIA card. Every weight, every stream's K/V rows, deltanet states and checkpoints, and every scratch byte is on
//! the card and allocated at load. Launches go to one stream and run in the order they are made. A prompt goes in windows, several
//! streams side by side; a decode call steps up to `STEP_ROWS` streams through the layers together, as one captured graph. A state is
//! stepped where it lies, so a stream has one, and starts only where a state was left: after its last row, or at a checkpoint. A
//! stream alone takes rounds where the file has a drafting head: tokens are drafted, then scored in one step whose every row has a
//! state of its own, so the one after the last draft that stood is there to go on from.

let private IMAGE = ImageKind(family = "qwen35", home = "cuda", version = 1ul)  //!< the version goes up with the order the planes are taken in
let private WHOLE_KEYS = 512l           //! a step over fewer keys than these walks them in one piece a head
let private ROUND_PIECES_MOST = 64l     //! the pieces the prompt's kernel walks a round's keys in, a head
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
    keys : uint64                       //! a window's alone: its k rows, then its v rows
    conv : uint64                       //! ... a deltanet's rows past their convolution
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
    ids : uint64                        //! a round's tokens: the one fed, then its drafts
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
    depth : DraftDepth = DraftDepth()   //! ... in the next round
    attentions : int64                  //! the layers with K/V rows, the head's among them where it drafts
    join : CudMul = CudMul()            //! the head's: a token's row and the model's before it into one
    likely : CudMul = CudMul()          //! ... the rows of the output table a draft is picked from: the lowest ids alone
    head_kv : CudMul = CudMul()         //! ... its layer's keys and values alone
    token_norm : uint64
    row_norm : uint64
    head_norm : uint64
    weights : uint64
    rows_at : uint64                    //! the K/V rows: a slot's K planes, its V planes, slot after slot, then the extra cache's
    states : uint64                     //! a place a state, in halves: the slots' own, their checkpoints, the extra cache's, a round's rows'
    lasts : uint64                      //! the model's last row, normed, a place each: what the next draft is made from
    floats : uint64                     //! the deltanets' own numbers, a pass's two gates, then two images a place of the rows a convolution reaches back to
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
    steps : table<int64; void?>         //! the graphs captured of them
    rounds : table<int64; void?>
    far_ok : bool                       //! there is a kernel for one row over many keys

    def override const info : LlmInfo =>
        LlmInfo(family = "qwen35", home = "cuda", ctx = plan.ctx, max_streams = plan.streams, prefill_cap = WINDOW, prefill_joint = true, picks_top = true, keeps_unclosed = true, shares_filed = true,
            dim = shape.dim, chunk = WINDOW, chunk_idle = WINDOW, speculates = drafts > 0l)
    def override const text : LlmText const? => said
    def override const stats : LlmStats => LlmStats(kv_bytes = int64(plan.streams_bytes + plan.extra_bytes), cache_pages = held_pages(book.extra), on_card = true,
        kept = "f16 rows and states, every stream's context and {plan.checkpoints} checkpoints, and {plan.extra_tokens} tokens and {plan.extra_checkpoints} states of extra cache set aside")
    def override const cached_len(prompt : array<int64>) : int64 => best_opening(book, prompt).rows
    def override const cache_list : array<CachedPrompt> => <- kept_prompts(book)
    def override cache_clear : CacheDropped => drop_kept(book)

    // ===== streams =====

    def override begin(var ask : StreamAsk) : BeginAnswer {
        return BeginAnswer(state = BeginState.refused, why = "this model takes no image or audio") if (!empty(ask.spans))
        cud_bind()
        var inscope start <- begin_stream(book, ask)
        if (start.answer.state == BeginState.ok) {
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
        }
        if (o.from.rows == 0l) {
            sent(cuda_memset_d8(states + uint64(o.slot) * state_bytes(shape, file), 0u8, state_bytes(shape, file), s))
            sent(cuda_memset_d8(history(o.slot), 0u8, history_bytes(shape, file), s))
            if (drafts > 0l) {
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
        if (o.save >= 0l) {
            copy_state(stands, state_place(plan, o.slot, o.save))
        }
        copy_state(stands, o.slot)
    }

    def copy_state(from, to : int64) {
        sent(cuda_memcpy_dtod(states + uint64(to) * state_bytes(shape, file), states + uint64(from) * state_bytes(shape, file), state_bytes(shape, file), s))
        sent(cuda_memcpy_dtod(history(to), history(from), history_bytes(shape, file), s))
        image[to] = image[from]
        if (drafts > 0l) {
            copy_last(from, to)
        }
    }

    //! the place of row `r` of a round
    def const round_place(r : int64) : int64 => state_places(plan) + r

    //! the model's last row of a place; a row of a step has its own in the step's scratch
    def const last_at(place : int64) : uint64 =>
        (place >= round_place(0l) ? e.lasts + uint64(place - round_place(0l)) * uint64(shape.dim) * 4ul : lasts + uint64(place) * uint64(shape.dim) * 4ul)

    def copy_last(from, to : int64) {
        sent(cuda_memcpy_dtod(last_at(to), last_at(from), uint64(shape.dim) * 4ul, s))
    }

    //! `rows` rows of every attention layer from one slot to another; slot -1 is the extra cache, laid out as a slot of its own context
    def copy_rows(from, from_row, to, to_row, rows : int64) {
        for (nth in range64(2l * attentions)) {
            sent(cuda_memcpy_dtod(row_at(to, nth, to_row), row_at(from, nth, from_row), uint64(rows) * row_bytes(shape), s))
        }
    }

    //! row `row` of a slot's plane `nth`: the attentions' keys, then their values
    def const row_at(slot, nth, row : int64) : uint64 =>
        rows_at + (slot < 0l ? uint64(plan.streams) * slot_bytes() : uint64(slot) * slot_bytes()) + uint64(nth * (slot < 0l ? plan.extra_tokens : plan.ctx) + row) * row_bytes(shape)

    def const plane(i : int) : DevPlane => cud_plane_at(file.weights, weights, i)
    def const norm(i : int) : uint64 => cud_norm_at(file.weights, weights, i)

    def const slot_bytes : uint64 => 2ul * uint64(attentions) * uint64(plan.ctx) * row_bytes(shape)

    def const history(place : int64) : uint64 => floats + uint64(history_at) * 4ul + uint64(place) * history_bytes(shape, file)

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

    //! a deltanet's decay and write gates off its normed rows, into `floats`
    def gates(l : int64; p : PassSpans; run : MulRun) {
        let y & = unsafe(layers[l])
        let nvh = uint(shape.value_heads)
        let first = y.decay_first ? DECAY_AT : WRITE_AT
        let second = y.decay_first ? WRITE_AT : DECAY_AT
        if (y.f32_gates == 0ul) {
            run_mul(s, k, y.gates, run, p.normed, [CudY(at = floats + uint64(DECAY_AT) * 4ul, stride = shape.value_heads),
                CudY(at = floats + uint64(WRITE_AT) * 4ul, stride = shape.value_heads)], muls)
        } elif (run.step) {
            cud_router_enc_cols(false, s, fixed_array(y.f32_gates, p.normed.floats, floats, floats),
                GkRouterArgs(ne = 2u * nvh, dim = uint(shape.dim), obase = first, ne_split = nvh, obase_split = second, ncols = uint(run.rows)), 2l * shape.value_heads)
        } else {
            enc_dn_ba_cls(s, fixed_array(y.f32_gates, p.normed.half, floats),
                DnBaArgs(npos = uint(run.rows), dim = uint(shape.dim), nvh = nvh, xstride = uint(shape.dim), obase_b = first, obase_g = second, ostride = nvh),
                dn_ba_wgs(run.rows, shape.value_heads))
        }
    }

    // ===== prefill =====

    def override prefill(asks : array<PrefillAsk>) : void {
        cud_bind()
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
                segs |> push(Segment(slot = slot, row0 = used, rows = n, start = start, ends = start + n == long_length(st.ask.prompt), save = save))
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
        let run = window_rows(rows)
        var toks = unsafe(reinterpret<uint?>(desk_in.host))
        for (g in segs) {
            let prompt & = unsafe(book.slots[g.slot].ask.prompt)
            for (j in range64(g.rows)) {
                unsafe(toks[g.row0 + j]) = uint(prompt[g.start + j])
            }
            unsafe {
                memcpy(reinterpret<uint8?>(desk_in.host) + WINDOW * 4l + g.row0 * shape.rope * 4l, addr(cossin[g.start * shape.rope]), g.rows * shape.rope * 4l)
                if (drafts > 0l) {
                    let skip = first_of(g)
                    memcpy(reinterpret<uint8?>(desk_in.host) + desk_in_bytes(shape) + (g.row0 + skip) * shape.rope * 4l, addr(cossin[(g.start + skip - 1l) * shape.rope]),
                        (g.rows - skip) * shape.rope * 4l)
                }
            }
        }
        sent(cuda_memcpy_dtod(w.cossin, desk_in.dev + uint64(WINDOW) * 4ul, uint64(rows * shape.rope) * 4ul, s))
        if (drafts > 0l) {
            sent(cuda_memcpy_dtod(w.head_cossin, desk_in.dev + uint64(desk_in_bytes(shape)), uint64(rows * shape.rope) * 4ul, s))
        }
        table_rows(s, table_in, desk_in.dev, w.x, rows)
        norm_rows(s, w.x, 0ul, layers[0].attn_norm, shape.dim, run, shape.eps, forms_in(0l, run), w.normed)
        let last = shape.layers - 1l
        for (l in range64(last)) {
            if (layers[l].deltanet) {
                window_deltanet(l, run)
            } else {
                window_attention(l, run)
            }
            rest(l, w, run, layers[l + 1l].attn_norm, forms_in(l + 1l, run))
        }
        if (drafts > 0l) {          // the drafting head reads every row
            window_attention(last, run)
            rest(last, w, run, out_norm, CudForms.floats)
            window_lasts(rows)
        } else {
            window_qkv(last, run)
        }
        for (g in segs) {
            image[g.slot] ^= 1l
            if (g.save >= 0l) {
                copy_state(g.slot, state_place(plan, g.slot, g.save))
            }
        }
        if (drafts > 0l) {
            window_logits()
            window_head_rows(run)
        } else {
            window_last(last)
        }
        await_card()
        var row = 0l
        for (g in segs) {
            if (g.ends) {
                keep_logits(book.slots[g.slot], row++)
            }
        }
    }

    def window_attention(l : int64; run : MulRun) {
        window_qkv(l, run)
        let forms = mul_forms(k, layers[l].out, run)
        let half = forms == CudForms.half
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
        head_input(desk_in.dev, w.x, w, run)
        norm_rows(s, w.x, 0ul, y.attn_norm, shape.dim, run, shape.eps, mul_forms(k, head_kv, run), w.normed)
        run_mul(s, k, head_kv, run, w.normed, [CudY(at = w.keys, stride = kvd), CudY(at = w.keys + uint64(padded_rows(WINDOW) * kvd) * 4ul, stride = kvd)], muls)
        for (g in segs) {
            let skip = first_of(g)
            continue if (g.rows == skip)
            var pc = key_rope_args(shape, y.q_norm, y.k_norm, kvd)
            pc.win = 1u
            pc.pos0 = uint(g.start + skip - 1l)
            pc.row0 = uint(g.row0 + skip)
            pc.vbase = uint(padded_rows(WINDOW) * kvd)
            enc_qkn_rope_f16_cls(s, fixed_array(w.rows_in, w.keys, row_at(g.slot, y.nth, 0l), row_at(g.slot, attentions + y.nth, 0l), w.head_cossin,
                y.head_norms, e.head_tok, floats, w.keys), pc, shape.kv_heads * (g.rows - skip))
        }
    }

    //! what the drafting head's layer starts from, at `p.x`: the rows of the tokens at `ids`, each joined to the model's one before it at `before`
    def head_input(ids, before : uint64; p : PassSpans; run : MulRun) {
        let dim = shape.dim
        table_rows(s, table_in, ids, p.y, run.rows)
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
            var pc = rope_args(shape, y.q_norm, y.k_norm, kvd, 2l * q_dim(shape))
            pc.win = 1u
            pc.pos0 = uint(g.start)
            pc.row0 = uint(g.row0)
            pc.vbase = uint(padded_rows(WINDOW) * kvd)
            enc_qkn_rope_f16_cls(s, fixed_array(w.rows_in, w.keys, row_at(g.slot, y.nth, 0l), row_at(g.slot, attentions + y.nth, 0l), w.cossin,
                y.head_norms, e.tok, floats, w.keys), pc, (shape.heads + shape.kv_heads) * g.rows)
        }
    }

    //! the rows of `g` over the keys their stream has, under their gates, to `out` as halves or as floats
    def window_attend(l : int64; g : Segment; half : bool; out : uint64) {
        let y & = unsafe(layers[l])
        let qd = q_dim(shape)
        var pc = FaArgs(rows = uint(g.rows), w0 = uint(g.start), qd = uint(qd), kvd = uint(kv_dim(shape)), kv_mul = uint(shape.heads / shape.kv_heads), scale = 1.0 / sqrt(float(HEAD)),
            qstride = uint(2l * qd), qhs = uint(2l * HEAD))
        cud_fa_enc(s, HEAD, true, half, false, fixed_array(w.rows_in + uint64(g.row0 * 2l * qd) * 4ul, row_at(g.slot, y.nth, 0l), row_at(g.slot, attentions + y.nth, 0l), out),
            0ul, pc, fa_stamp_wgs(cud_fa_khr(HEAD), shape.heads, g.rows))
    }

    //! deltanet `l` over a window: each segment's rows take its stream's state on from row to row, the gated rows go to `w.att`
    def window_deltanet(l : int64; run : MulRun) {
        let y & = unsafe(layers[l])
        let cd = conv_dim(shape)
        let di = value_dim(shape)
        let taps = shape.taps - 1l
        let kd = uint(shape.key_heads * STATE)
        let z = w.rows_in + uint64(padded_rows(WINDOW) * cd) * 4ul
        run_mul(s, k, y.ins, run, w.normed, [CudY(at = w.rows_in, stride = cd), CudY(at = z, stride = di)], muls)
        gates(l, w, run)
        for (g in segs) {
            let from = history_float(shape, file, g.slot, y.nth, image[g.slot])
            enc_dn_conv_cls(s, fixed_array(w.rows_in, w.conv, floats),
                GkDnConvArgs(npos = uint(g.rows), cd = uint(cd), kd = kd, ds = uint(STATE), dconv = uint(shape.taps), hist_mode = 1u, taps_off = y.own.taps, hist_off = from,
                eps = shape.eps, qscale = 1.0 / sqrt(float(STATE)), row0 = uint(g.row0)), dn_conv_wgs(cd, g.rows))
            enc_dn_tail_cls(s, fixed_array(w.rows_in, floats),
                DnTailArgs(cd = uint(cd), taps = uint(taps), row0 = uint(g.row0 + max(g.rows - taps, 0l)), hist_off = history_float(shape, file, g.slot, y.nth, 1l - image[g.slot]),
                old_rows = uint(max(taps - g.rows, 0l)), old_off = from), (cd * taps + 255l) / 256l)
        }
        for (g in segs) {
            let pc = DnScanArgs(npos = uint(g.rows), cd = uint(cd), kd = kd, nvh = uint(shape.value_heads), nkh = uint(shape.key_heads), ds = uint(STATE), beta_off = WRITE_AT,
                g_off = DECAY_AT, a_off = y.own.decay, dt_off = y.own.bias, di = uint(di), row0 = uint(g.row0))
            let planes = fixed_array(w.conv, state_at(g.slot, y.nth), floats, w.att.floats, w.conv, w.conv, w.chunks)
            enc_dn_chunk_intra_cls(s, planes, pc, (g.rows + int64(DN_CHUNK_C) - 1l) / int64(DN_CHUNK_C) * shape.value_heads)
            enc_dn_scan_chunk_pre_st16_cls(s, planes, pc, dn_scan_chunk_wgs(shape.value_heads, STATE, DNC_V))
        }
        enc_dn_scan_p3_cls(s, fixed_array(z, w.att.floats, floats),
            GkDnGateArgs(nvh = uint(shape.value_heads), di = uint(di), ds = uint(STATE), wnorm_off = y.own.out_norm, eps = shape.eps), run.rows)
        convert_rows(s, w.att, mul_forms(k, y.out, run), di, run)
    }

    def const state_at(place, nth : int64) : uint64 => states + uint64(place) * state_bytes(shape, file) + uint64(nth) * layer_state_bytes(shape)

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
        if (long_length(asks) == 1l && drafts_for(asks[0]) > 0l) {
            round(asks[0], out[0])
            return
        }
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
                    step(asks, fed, out)
                    fed |> clear()
                }
            }
        }
        if (!empty(fed)) {
            step(asks, fed, out)
        }
    }

    def keep_logits(var st : Slot; row : int64) {
        unsafe {
            memcpy(addr(st.s.logits[0]), reinterpret<uint8?>(desk_out.host) + (STEP_ROWS + row * shape.vocab) * 4l, shape.vocab * 4l)
        }
    }

    def step(asks : array<DecodeAsk>; fed : array<int64>; var out : array<DecodeAnswer>) {
        var keys = 0l
        var draws : Draws
        for (i, r in fed, count()) {
            let slot = held(book, asks[i].id)
            var st & = unsafe(book.slots[slot])
            let at = long_length(st.rows)
            row_in(int64(r), slot, at, asks[i].feed, slot, image[slot])
            if (drafts > 0l) {
                head_row_in(int64(r), slot, max(at - 1l, 0l))
                copy_last(slot, round_place(int64(r)))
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
        let top = top_landing(long_length(fed))
        let picks = unsafe(reinterpret<uint const?>(desk_out.host))
        for (i, r in fed, count()) {
            let slot = held(book, asks[i].id)
            var st & = unsafe(book.slots[slot])
            image[slot] ^= 1l
            feed_token(st, asks[i].feed)
            if (drafts > 0l) {
                copy_last(round_place(int64(r)), slot)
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

    // ===== rounds: a lone stream's next tokens drafted by the file's head, and scored together =====

    //! the tokens to draft behind the one this ask feeds; 0 = it is a plain step's
    def const drafts_for(ask : DecodeAsk) : int64 {
        return 0l if (drafts == 0l || ask.feed < 0l)
        let st & = unsafe(book.slots[held(book, ask.id)])
        let rows = long_length(st.rows)
        return 0l if (rows == 0l || st.s.constrain != null)     // a constraint may take a draft and nothing after it: the draft is fed by then
        return clamp(min(ask.max_tokens, plan.ctx - rows) - 1l, 0l, depth.next)
    }

    def round(ask : DecodeAsk; var ans : DecodeAnswer) {
        let slot = held(book, ask.id)
        let n = drafts_for(ask)
        var st & = unsafe(book.slots[slot])
        let at = long_length(st.rows)
        st.s.recent |> push(ask.feed)
        var from = draws_from(st, true)
        if (from.top && !penalties_off(st.ask.sampler)) {   // what a draft's own row is penalized for is not known yet
            from = Draws.row
        }
        copy_state(slot, round_place(0l))
        let was = image[slot]
        for (r in range64(n + 1l)) {
            row_in(r, slot, at + r, ask.feed, r, was ^ (r & 1l))        // the drafts' own tokens come from the head, on the card
            head_row_in(r, slot, at + r - 1l)
            image[round_place(r)] = was ^ (r & 1l) ^ 1l
            if (from.top) {
                ask_top(st, top_asks(), r)
            }
        }
        launch_round(n, from, at + n + 1l)
        await_card()
        feed_token(st, ask.feed)
        ans.drafted = n
        ans.accepted = take_round(st, n, from, ans)
        learn(depth, n, ans.accepted, drafts)
        copy_state(round_place(ans.accepted), slot)
    }

    //! the tokens the rows of a round give, each as a step of its own would, up to the first that is not the draft behind it; how many were
    def take_round(var st : Slot; n : int64; from : Draws; var ans : DecodeAnswer) : int64 {
        let picks = unsafe(reinterpret<uint const?>(desk_out.host))
        let guess = unsafe(picks + (desk_out_bytes(shape) / 4l + 1l))
        let top = top_landing(n + 1l)
        var ended = false
        for (r in range64(n + 1l)) {
            row_says(st, from, r, int64(unsafe(picks[r])), top, from.row, ans)
            return r if (long_length(ans.toks) <= r || r == n || ended)
            let tok = ans.toks[r]
            return r if (tok != int64(unsafe(guess[r])))
            ended = has_value(st.ask.stop_ids, tok)     // what is said past a stop stays unfed
            feed_token(st, tok)
            st.s.recent |> push(tok)        // nolint:PERF006 - a round's few, onto a reply's worth
        }
        return n
    }

    def launch_round(n : int64; draws : Draws; keys : int64) {
        let one = key_pieces(1l, keys)
        let all = round_pieces(n + 1l, keys)
        launch_as(rounds, round_key(step_rows(n + 1l), draws, one, all)) $ {
            round_launches(n, draws, one, all)
        }
    }

    //! The drafts, each off the one before it, then the model over the token fed and all of them, then the head's own rows for the
    //! drafts again, now off the model's rows
    def round_launches(n : int64; draws : Draws; one, all : KeyPieces) {
        let run = step_rows(n + 1l)
        rows_from_desk(run.rows)
        cud_words(s, desk_ids(), e.ids, 1l)
        head_from_desk(n)
        for (i in range64(n)) {
            draft(i, one)
        }
        trunk(e.ids, run, all, true)
        step_head(run, draws)
        cud_words(s, e.ids, desk_out.dev + uint64(desk_out_bytes(shape)), n + 1l)      // from the first: a copy starts on a whole sixteen bytes
        head_rows(e.ids + 4ul, e.tok, d.cossin, step_rows(n))
    }

    //! draft `i` of a round: from the token before it and the row before that to its own, and the head's next row at `d.normed`
    def draft(i : int64; pieces : KeyPieces) {
        let l = shape.layers
        let run = step_rows(1l)
        head_input(e.ids + uint64(i) * 4ul, i == 0l ? e.lasts : d.normed.floats, d, run)
        norm_rows(s, d.x, 0ul, layers[l].attn_norm, shape.dim, run, shape.eps, forms_in(l, run), d.normed)
        step_attention(l, run, pieces, e.head_tok + uint64(i * TOK_META_BYTES), d.head_cossin + uint64(i * shape.rope) * 4ul)
        rest(l, d, run, head_norm, mul_forms(k, table_out, run) | CudForms.floats)
        let ids = likely.planes[0].d
        run_mul(s, k, likely, run, d.normed, [CudY(at = e.logits, stride = ids)], muls)
        pick_best(run, ids, e.ids + uint64(i + 1l) * 4ul)
    }

    //! The drafting head's K and V rows of the tokens at `ids`, the model's rows before them at `e.lasts`: what its next draft reads
    def head_rows(ids, tok, cossin_at : uint64; run : MulRun) {
        let y & = unsafe(layers[shape.layers])
        let row = step_row()
        head_input(ids, e.lasts, d, run)
        norm_rows(s, d.x, 0ul, y.attn_norm, shape.dim, run, shape.eps, mul_forms(k, head_kv, run), d.normed)
        run_mul(s, k, head_kv, run, d.normed, [CudY(at = d.rows_in + uint64(2l * q_dim(shape)) * 4ul, stride = row),
            CudY(at = d.rows_in + uint64(2l * q_dim(shape) + kv_dim(shape)) * 4ul, stride = row)], muls)
        enc_qkn_rope_f16_cls(s, fixed_array(d.rows_in, d.rows_in, row_at(0l, y.nth, 0l), row_at(0l, attentions + y.nth, 0l), cossin_at, y.head_norms, tok, floats, d.rows_in),
            key_rope_args(shape, y.q_norm, y.k_norm, row), shape.kv_heads * run.rows)
    }

    //! the bytes of the desk past a step's own and a window's: where the drafting head's rows of a step stand, then their rope; or a window's rope
    def const head_desk_bytes : int64 => max(WINDOW * shape.rope * 4l, STEP_ROWS * (TOK_META_BYTES + shape.rope * 4l))
    def const head_desk_tok(r : int64) : int64 => desk_in_bytes(shape) + r * TOK_META_BYTES
    def const head_desk_cossin(r : int64) : int64 => head_desk_tok(STEP_ROWS) + r * shape.rope * 4l

    //! row `r` of the drafting head stands at position `at` of slot `slot`
    def head_row_in(r, slot, at : int64) {
        let region = uint64(slot) * slot_bytes() / 2ul
        unsafe {
            *reinterpret<TokMeta?>(reinterpret<uint8?>(desk_in.host) + head_desk_tok(r)) = TokMeta(pos = uint(at), cnt = uint(at + 1l), mirbase = tok_mir_lo(region), mirhi = tok_mir_hi(region))
            memcpy(reinterpret<uint8?>(desk_in.host) + head_desk_cossin(r), addr(cossin[at * shape.rope]), shape.rope * 4l)
        }
    }

    def head_from_desk(rows : int64) {
        cud_words(s, desk_in.dev + uint64(head_desk_tok(0l)), e.head_tok, rows * TOK_WORDS)
        cud_words(s, desk_in.dev + uint64(head_desk_cossin(0l)), d.head_cossin, rows * shape.rope)
    }

    // ===== a step =====

    def top_asks : void? {
        unsafe {
            return reinterpret<void?>(reinterpret<uint?>(desk_in.host) + top_asks_word(shape))
        }
    }

    //! the largest logits of the last step's `rows` rows
    def const top_landing(rows : int64) : SelLanding {
        unsafe {
            return sel_landing_at(reinterpret<uint8?>(desk_out.host) + top_byte(shape, SEL_PLANE_HDR), STEP_ROWS, rows)
        }
    }

    //! row `r` of the last step's logits to the host after all
    def late_row(r : int64) {
        cud_words(s, e.logits + uint64(r * shape.vocab) * 4ul, desk_out.dev + uint64(STEP_ROWS + r * shape.vocab) * 4ul, shape.vocab)
        await_card()
    }

    //! how a step of `rows` rows walks its keys, the longest row's `keys` of them
    def const key_pieces(rows, keys : int64) : KeyPieces {
        let far = rows == 1l && far_ok ? fa_dec_far_pieces(keys, shape.kv_heads, shape.heads / shape.kv_heads, HEAD, int64(g_cud.sm_count)) : 0l
        return far > 0l ? KeyPieces(count = far, tile = true) : KeyPieces(count = keys < WHOLE_KEYS ? 1l : attention_pieces(shape))
    }

    //! ... and how a round's do, all of one stream: the prompt's kernel reads many keys once for them all
    def const round_pieces(rows, keys : int64) : KeyPieces {
        return key_pieces(rows, keys) if (!key_pieces(1l, keys).tile)
        let most = min(ROUND_PIECES_MOST, DA_NSPLIT_MAX * STEP_ROWS / rows)
        return KeyPieces(count = fa_dec_pieces(2l * int64(g_cud.sm_count), fa_dec_groups(shape.kv_heads, rows, shape.heads / shape.kv_heads), most), tile = true)
    }

    //! row `r` of the step feeds `tok` to slot `slot` at position `at`; its state is the `state`th of those the step is given, and image `was` stands
    def row_in(r, slot, at, tok, state, was : int64) {
        let region = uint64(slot) * slot_bytes() / 2ul
        unsafe {
            var row = reinterpret<TokMeta?>(desk_in.host) + r
            *row = TokMeta(pos = uint(at), cnt = uint(at + 1l), parity = uint(was), mirbase = tok_mir_lo(region), mirhi = tok_mir_hi(region), dnslot = uint(state * layers_of(file, true)))
            var words = reinterpret<uint?>(desk_in.host)
            words[STEP_ROWS * TOK_WORDS + r] = uint(tok)
            memcpy(addr(words[STEP_ROWS * (TOK_WORDS + 1l) + r * shape.rope]), addr(cossin[at * shape.rope]), shape.rope * 4l)
        }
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
        if (drafts > 0l) {
            head_from_desk(run.rows)
            head_rows(desk_ids(), e.head_tok, d.head_cossin, run)
        }
        trunk(desk_ids(), run, pieces, false)
        step_head(run, draws)
    }

    //! where the step's rows stand, and their rope
    def rows_from_desk(rows : int64) {
        cud_words(s, desk_in.dev, e.tok, rows * TOK_WORDS)
        cud_words(s, desk_in.dev + uint64(STEP_ROWS * (TOK_WORDS + 1l)) * 4ul, d.cossin, rows * shape.rope)
    }

    //! ... and their tokens
    def const desk_ids : uint64 => desk_in.dev + uint64(STEP_ROWS * TOK_WORDS) * 4ul

    //! the rows of the tokens at `ids` through every layer of the model, to `d.normed`; `of_round` = one after another of one stream
    def trunk(ids : uint64; run : MulRun; pieces : KeyPieces; of_round : bool) {
        table_rows(s, table_in, ids, d.x, run.rows)
        norm_rows(s, d.x, 0ul, layers[0].attn_norm, shape.dim, run, shape.eps, forms_in(0l, run), d.normed)
        for (l in range64(shape.layers)) {
            if (layers[l].deltanet) {
                step_deltanet(l, run, of_round)
            } else {
                step_attention(l, run, pieces, e.tok, d.cossin)
            }
            if (l + 1l < shape.layers) {
                rest(l, d, run, layers[l + 1l].attn_norm, forms_in(l + 1l, run))
            }
        }
        var forms = mul_forms(k, table_out, run)
        if (drafts > 0l) {
            forms.floats = true
        }
        rest(shape.layers - 1l, d, run, out_norm, forms)
        if (drafts > 0l) {
            cud_words(s, d.normed.floats, e.lasts, run.rows * shape.dim)
        }
    }

    //! The rows through deltanet `l`, the gated ones into `d.att`: a row of each stream, its state stepped where it lies, or a round's,
    //! each on a state of its own that it takes over from the row ahead
    def step_deltanet(l : int64; run : MulRun; of_round : bool) {
        let y & = unsafe(layers[l])
        let cd = conv_dim(shape)
        let di = value_dim(shape)
        let place = of_round ? round_place(0l) : 0l
        run_mul(s, k, y.ins, run, d.normed, [CudY(at = d.rows_in, stride = cd + di), CudY(at = d.rows_in + uint64(cd) * 4ul, stride = cd + di)], muls)
        gates(l, d, run)
        let forms = mul_forms(k, y.out, run)
        let whole = forms == CudForms.q8           // the step writes these rows itself
        let planes = fixed_array(d.rows_in, state_at(place, y.nth), floats, whole ? d.att.q8_scales : d.att.floats, whole ? d.att.q8 : d.att.floats, e.tok, d.att.floats)
        var pc = DnStepArgs(cd = uint(cd), kd = uint(shape.key_heads * STATE), nkh = uint(shape.key_heads), ds = uint(STATE), dconv = uint(shape.taps), beta_off = WRITE_AT, g_off = DECAY_AT,
            taps_off = y.own.taps, wnorm_off = y.own.out_norm, a_off = y.own.decay, dt_off = y.own.bias, hist_off = history_float(shape, file, place, y.nth, 0l), eps = shape.eps,
            qscale = 1.0 / sqrt(float(STATE)), out_f32 = whole ? 0u : 1u, beta_row_stride = uint(shape.value_heads))
        if (of_round) {
            for (r in range64(run.rows)) {
                if (r > 0l) {
                    hand_over(y.nth, r)
                }
                pc.row0 = uint(r)
                enc_dn_step_st16_cls(s, planes, pc, shape.value_heads)
            }
        } else {
            enc_dn_step_st16_cls(s, planes, pc, shape.value_heads * run.rows)
        }
        if (!whole) {
            convert_rows(s, d.att, forms, di, run)
        }
    }

    //! deltanet `nth`'s state and history from the row ahead of row `r` of a round to that row's place
    def hand_over(nth, r : int64) {
        cud_words(s, state_at(round_place(r - 1l), nth), state_at(round_place(r), nth), int64(layer_state_bytes(shape) / 4ul))
        let ahead = floats + uint64(history_float(shape, file, round_place(r - 1l), nth, 0l)) * 4ul
        cud_words(s, ahead, ahead + history_bytes(shape, file), 2l * history_floats(shape))
    }

    //! the floats of a step's row of an attention's gated queries, keys and values
    def const step_row : int64 => 2l * q_dim(shape) + 2l * kv_dim(shape)

    //! The step's rows through attention `l`, each where `tok` says and under its rope at `cossin_at`: the K and V rows into the streams'
    //! planes, Q over all the keys there, in `pieces`
    def step_attention(l : int64; run : MulRun; pieces : KeyPieces; tok, cossin_at : uint64) {
        let y & = unsafe(layers[l])
        let qd = q_dim(shape)
        let kvd = kv_dim(shape)
        let kv_mul = shape.heads / shape.kv_heads
        let row = step_row()
        let keys = row_at(0l, y.nth, 0l)
        let values = row_at(0l, attentions + y.nth, 0l)
        run_mul(s, k, y.ins, run, d.normed, [CudY(at = d.rows_in, stride = row), CudY(at = d.rows_in + uint64(2l * qd) * 4ul, stride = row),
            CudY(at = d.rows_in + uint64(2l * qd + kvd) * 4ul, stride = row)], muls)
        enc_qkn_rope_f16_cls(s, fixed_array(d.rows_in, d.rows_in, keys, values, cossin_at, y.head_norms, tok, floats, d.rows_in), rope_args(shape, y.q_norm, y.k_norm, row, row),
            (shape.heads + shape.kv_heads) * run.rows)
        let forms = mul_forms(k, y.out, run)
        let q8k = forms == CudForms.q8k
        let whole = q8k || forms == CudForms.q8    // the attention writes these rows itself
        var groups = da_attn_row_wgs(shape.heads, kv_mul, pieces.count)
        var pc = DaAttnArgs(kvd = uint(kvd), hs = uint(HEAD), kv_mul = uint(kv_mul), scale = 1.0 / sqrt(float(HEAD)), qstride = uint(2l * HEAD), gated = 1u, nsplit = uint(pieces.count),
            rqk = !whole ? DA_RQ_NONE : q8k ? DA_RQ_Q8K : DA_RQ_Q8, rowwg = uint(groups), qrow = uint(row), cntoff = uint(part_floats(shape, FA_DEC_SPLIT_MAX)))
        let planes = fixed_array(d.rows_in, keys, values, d.att.floats, tok, e.parts, !whole ? d.att.floats : q8k ? d.att.q8k : d.att.q8,
            !whole ? d.att.floats : q8k ? d.att.q8k_scales : d.att.q8_scales)
        if (pieces.tile) {              // the tile leaves each piece's sums: the row form then only adds them up
            let tiles = fa_dec_groups(shape.kv_heads, run.rows, kv_mul)
            let far = FaArgs(rows = uint(run.rows), qd = uint(qd), kvd = uint(kvd), kv_mul = uint(kv_mul), scale = pc.scale, qstride = uint(row), qhs = uint(2l * HEAD),
                nsplit = uint(pieces.count))
            enc_fa_khr_dec_h256_cls(s, fixed_array(d.rows_in, keys, values, e.parts, tok), far, tiles * pieces.count)
            groups = da_attn_comb_wgs(shape.heads)
            pc.nsplit = da_attn_comb_pieces(pieces.count)
            pc.rowwg = uint(groups)
            pc.comb = 1u
        }
        if (da_slab_is_g2(kv_mul)) {
            enc_da_attn_f16_g2_cls(s, planes, pc, groups * run.rows)
        } else {
            enc_da_attn_f16_cls(s, planes, pc, groups * run.rows)
        }
        if (!whole) {
            convert_rows(s, d.att, forms, qd, run)
        }
    }

    //! the logits of the rows in `d.normed`, and to the host what the rows' tokens are drawn from
    def step_head(run : MulRun; draws : Draws) {
        run_mul(s, k, table_out, run, d.normed, [CudY(at = e.logits, stride = shape.vocab)], muls)
        if (draws.best) {
            pick_best(run, shape.vocab, e.pick)
            cud_words(s, e.pick, desk_out.dev, run.rows)
        }
        if (draws.top) {
            enc_cls_select(s, fixed_array(e.logits, desk_in.dev + uint64(top_asks_word(shape)) * 4ul, desk_out.dev + uint64(top_byte(shape, SEL_PLANE_HDR)), desk_out.dev + uint64(top_byte(shape, SEL_PLANE_IDS)),
                desk_out.dev + uint64(top_byte(shape, SEL_PLANE_VALS)), desk_out.dev + uint64(top_byte(shape, SEL_PLANE_REC))), GkClsSelArgs(vocab = uint(shape.vocab)), run.rows)
        }
        if (draws.row) {
            cud_words(s, e.logits, desk_out.dev + uint64(STEP_ROWS) * 4ul, run.rows * shape.vocab)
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
            for (at in [weights, rows_at, states, lasts, floats, scratch]) {
                if (at != 0ul) {
                    cuda_mem_free(at)
                }
            }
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
        delete cossin
        delete segs
        unsafe {
            delete said
        }
    }
}

//! the pieces a head's keys are walked in, past `WHOLE_KEYS` of them
def private attention_pieces(s : Qwen35Shape) : int64 {
    let groups = da_attn_row_wgs(s.heads, s.heads / s.kv_heads, 1l)
    return cud_attn_wave() > 0l ? attn_wave_nsplit(cud_attn_wave(), groups, DA_NSPLIT_MAX) : da_nsplit(s.heads, int64(g_cud.sm_count))
}

//! what keeps this driver from serving a file it can read; no card is asked
def refuse_qwen35_cuda(f : Qwen35File) : string {
    let why = refuse_qwen35_card(f, "CUDA", CUD_ROW_UNIT)
    return empty(why) ? refuse_norm(f.shape.dim) : why
}

//! `rows` rows' scratch of a pass, a step's or a window's
def private lay_pass(var b : CudBump; m : Qwen35Cuda; most : MulRun) : PassSpans {
    let s = m.shape
    let n = most.step ? most.rows : padded_rows(most.rows)
    let drafts = m.drafts > 0l
    var norms, outs, downs, pairs : CudForms
    if (drafts) {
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
    p.rows_in = take_floats(b, n, max(2l * q_dim(s) + (most.step ? 2l * kv_dim(s) : 0l), conv_dim(s) + value_dim(s)))
    if (!most.step) {
        p.keys = take_floats(b, n, 2l * kv_dim(s))
        p.conv = take_floats(b, n, conv_dim(s))
        p.chunks = take(b, uint64(((n + int64(DN_CHUNK_C) - 1l) / int64(DN_CHUNK_C) + SEGMENTS) * s.value_heads * int64(DNC_REC_Q)) * 16ul)
    }
    p.gate = take_floats(b, n, max(s.ffn, s.dim))
    p.up = take_floats(b, n, max(s.ffn, s.dim))
    p.hidden = take_x(b, n, s.ffn, downs)
    if (drafts) {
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

def private lay_step(var b : CudBump; s : Qwen35Shape; drafts : bool) : StepSpans {
    var e : StepSpans   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
    e.tok = take(b, uint64(STEP_ROWS * TOK_META_BYTES))
    e.parts = take_floats(b, 1l, part_floats(s, FA_DEC_SPLIT_MAX) + STEP_ROWS * s.heads)
    e.logits = take_floats(b, STEP_ROWS, s.vocab)
    e.slice_max = take_floats(b, STEP_ROWS, int64(CLS_ARGMAX_CHUNKS))
    e.slice_id = take_floats(b, STEP_ROWS, int64(CLS_ARGMAX_CHUNKS))
    e.pick = take_floats(b, STEP_ROWS, 1l)
    if (drafts) {
        e.lasts = take_floats(b, STEP_ROWS, s.dim)
        e.head_tok = take(b, uint64(STEP_ROWS * TOK_META_BYTES))
        e.ids = take_floats(b, STEP_ROWS, 1l)
    }
    return e
}

def private each_mul(m : Qwen35Cuda; blk : block<(what : CudMul) : void>) {
    invoke(blk, m.table_out)
    if (m.drafts > 0l) {
        invoke(blk, m.join)
        invoke(blk, m.likely)
        invoke(blk, m.head_kv)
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
    m.w = lay_pass(b, m, window_rows(WINDOW))
    m.d = lay_pass(b, m, step_rows(STEP_ROWS))
    m.e = lay_step(b, m.shape, m.drafts > 0l)
    var most = 0ul
    each_mul(m) $(what) {
        most = max(most, mul_scratch(m.k, what))
    }
    m.muls = take(b, most)
}

//! a layer's multiplies and norms
def private lay_layer(var m : Qwen35Cuda; y : Qwen35Layer) : LayerMuls {
    var l = LayerMuls(deltanet = y.deltanet, nth = y.nth, attn_norm = m->norm(y.attn_norm), ffn_norm = m->norm(y.ffn_norm), decay_first = y.decay_first)
    l.out <- cud_mul(m.k, [m->plane(y.o)])
    l.gated <- cud_mul(m.k, [m->plane(y.gate), m->plane(y.up)])
    l.down <- cud_mul(m.k, [m->plane(y.down)])
    if (y.deltanet) {
        l.ins <- cud_mul(m.k, [m->plane(y.q), m->plane(y.k)])
        if (m.file.weights.planes[y.v].norm) {
            l.f32_gates = m->norm(y.v)
        } else {
            l.gates <- cud_mul(m.k, [m->plane(y.decay_first ? y.v : y.later), m->plane(y.decay_first ? y.later : y.v)])
        }
        l.own = delta_numbers(m.shape, y.nth)
    } else {
        l.ins <- cud_mul(m.k, [m->plane(y.q), m->plane(y.k), m->plane(y.v)])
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
    m.table_out <- cud_mul(m.k, [m->plane(f.head)])
    m.out_norm = m->norm(f.out_norm)
    m.layers |> reserve(long_length(f.layers) + 1l)
    for (y in f.layers) {
        m.layers |> emplace(lay_layer(m, y))
    }
    if (m.drafts > 0l) {
        let own & = unsafe(f.drafter)
        m.layers |> emplace(lay_layer(m, own.layer))
        m.join <- cud_mul(m.k, [m->plane(own.join)])
        var ids = m->plane(f.head)
        ids.d = draft_ids(m.shape)
        m.likely <- cud_mul(m.k, [ids])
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

//! everything there is to allocate, and the weights onto the card
def private settle(var m : Qwen35Cuda; how : LlmSettings) : string {
    let s & = unsafe(m.shape)
    let free = cud_plan_room()
    if (dev_image_bytes(m.file.weights) < free) {
        m.weights = cuda_mem_alloc(dev_image_bytes(m.file.weights))
    }
    if (m.weights == 0ul) return "the weights take {int64(dev_image_bytes(m.file.weights) >> 20ul)} MB, and the card has {int64(free >> 20ul)} MB to give"
    lay_layers(m)
    var why = ""
    each_mul(m) $(what) {
        why = empty(why) ? refuse_mul(m.k, what, STEP_ROWS) : why
    }
    if (!empty(why)) return why
    var counted = CudBump()
    lay_scratch(m, counted)
    m.plan = plan_card(m.file, how, free, dev_image_bytes(m.file.weights) + counted.bytes + uint64(m.history_at) * 4ul, m.drafts)
    if (!empty(m.plan.why)) return m.plan.why
    let places = state_places(m.plan)
    let rounds = m.drafts > 0l ? m.drafts + 1l : 0l
    m.image |> resize(places + rounds)
    m.scratch = cuda_mem_alloc(counted.bytes)
    m.rows_at = cuda_mem_alloc(uint64(m.plan.streams * m.plan.ctx + m.plan.extra_tokens) * 2ul * uint64(m.attentions) * row_bytes(s))
    m.states = cuda_mem_alloc(uint64(places + rounds) * state_bytes(s, m.file))
    m.floats = cuda_mem_alloc(uint64(m.history_at) * 4ul + uint64(places + rounds) * history_bytes(s, m.file))
    if (rounds > 0l) {
        m.lasts = cuda_mem_alloc(uint64(places * s.dim) * 4ul)
    }
    var oom = false
    m.desk_in = cud_mapped_make(oom, desk_in_bytes(s) + (rounds > 0l ? m->head_desk_bytes() : 0l))
    m.desk_out = cud_mapped_make(oom, desk_out_bytes(s) + STEP_ROWS * 4l)
    if (oom || (rounds > 0l && m.lasts == 0ul) || m.scratch == 0ul || m.rows_at == 0ul || m.states == 0ul || m.floats == 0ul) {
        return "the card refused the {int64(m.plan.gpu_bytes >> 20ul)} MB of the plan: {cuda_last_error()}"
    }
    var b = CudBump(base = m.scratch)
    lay_scratch(m, b)
    why = land_cud_kit(m.k)
    if (!empty(why)) return why
    to_log(LOG_INFO, "qwen35 on cuda: {int64(m.plan.gpu_bytes >> 20ul)} MB of the {int64(free >> 20ul)} MB there are: weights {int64(dev_image_bytes(m.file.weights) >> 20ul)}, scratch {int64(counted.bytes >> 20ul)}, streams {int64(m.plan.streams_bytes >> 20ul)}, extra cache {int64(m.plan.extra_bytes >> 20ul)}, {m.plan.checkpoints} checkpoints a stream\n")
    let landed = (land_cud_image(m.file.weights, m.weights, m.s) && put_numbers(m)
        && cuda_memset_d8(m.e.parts, 0u8, uint64(part_floats(s, FA_DEC_SPLIT_MAX) + STEP_ROWS * s.heads) * 4ul, m.s) && cud_sync())
    return landed ? "" : "the weights did not reach the card: {cuda_last_error()}"
}

def private slow_paths(m : Qwen35Cuda) : array<string> {
    var inscope gaps : table<KqFmt; CudHas>
    each_mul(m) $(what) {
        note_missing(gaps, m.k, what, clamp(m.plan.streams, m.drafts + 1l, STEP_ROWS))
    }
    var out <- missing_lines(gaps)
    if (!m.far_ok) {
        out |> push("no kernel for one stream's step over many keys: the one for few keys walks them")
    }
    if (!empty(m.file.headless)) {
        out |> push("nothing is drafted: {m.file.headless}")
    }
    return <- out
}

// ===== the family's calls =====

//! the file as this driver serves it, its drafting head with it
def private open_file(path : string; how : LlmSettings; words : bool) : Qwen35File =>
    <- open_to_draft(path, how, words, true) $(f) => refuse_qwen35_cuda(f)

def private refuse_file(f : Qwen35File; how : LlmSettings) : string => empty(f.why) ? refuse_headless(f, how) : f.why

def private image_of(f : Qwen35File) : ImageKind {
    var kind = IMAGE
    kind.beside = f.beside
    return kind
}

def refuses_qwen35_cuda(path : string; how : LlmSettings) : string {
    var inscope file <- open_file(path, how, false)
    return refuse_file(file, how)
}

def qwen35_cuda_image(path : string; how : LlmSettings) : string {
    var inscope file <- open_file(path, how, false)
    return empty(file.why) ? image_path(path, image_of(file)) : ""
}

def qwen35_cuda_image_ready(path : string; how : LlmSettings) : bool {
    var inscope file <- open_file(path, how, false)
    return empty(file.why) && dev_image_stands(file.weights, path, image_of(file))
}

def bake_qwen35_cuda(path : string; how : LlmSettings) : string {
    var inscope file <- open_file(path, how, false)
    let why = refuse_file(file, how)
    return empty(why) ? bake_dev_image(file.weights, path, image_of(file)) : why
}

//! the file at `path` served from this box's card; null = `why` says what keeps it from it
def load_qwen35_cuda(path : string; how : LlmSettings; var why : string&) : Qwen35Cuda? {
    var file <- open_file(path, how, true)
    why = refuse_file(file, how)
    if (empty(why)) {
        why = serve_dev_image(file.weights, path, image_of(file))
    }
    let drafts = drafts_of(file.shape, how)
    if (empty(why) && drafts == 0l && file.shape.drafts) {
        drop_head(file)
    }
    var m = new Qwen35Cuda(shape = file.shape, drafts = drafts, depth = DraftDepth(worth = WORTH, next = drafts), attentions = attentions_of(file, drafts > 0l))
    m.file <- file
    if (empty(why)) {
        apply_box_profile_runtime()
        m.k <- make_cud_kit(WINDOW)
        m.s = m.k.stream
        why = m.k.err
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
    m.far_ok = ensure_fa_khr_dec_h256_cls()
    for (what in slow_paths(*m)) {
        log_slow_path("qwen35 on cuda", what)
    }
    m.cossin <- rope_table(m.file, m.plan.ctx)
    m.said = new Qwen35Text()
    m.said.said = unsafe(addr(m.file.words))
    m.book <- make_slots(m.plan, m.shape.vocab, false, OPENER)
    return m
}
