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
require dasllama/dasllama_kqformat
require dasllama/dasllama_sampler
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require dasllama_llm/dasllama_slots
require qwen35/qwen35_file
require daslib/linq
require math

//! Qwen3.5 on an NVIDIA card. Every weight, every stream's K/V rows, deltanet states and checkpoints, and every scratch byte is on
//! the card and allocated at load. Launches go to one stream and run in the order they are made. A prompt goes in windows, several
//! streams side by side; a decode call steps up to `STEP_ROWS` streams through the layers together, as one captured graph. A state is
//! stepped where it lies, so a stream has one, and starts only where a state was left: after its last row, or at a checkpoint.

let private IMAGE = ImageKind(family = "qwen35", home = "cuda", version = 1ul)  //!< the version goes up with the order the planes are taken in
let private WINDOW = 1024l              //! the rows of one prefill pass
let private SEGMENTS = 8l               //! the streams of one
let private STEP_ROWS = 16l             //! ... and of one decode pass
let private HEAD = 256l                 //! the one width of an attention head this family has
let private STATE = 128l                //! ... and of a deltanet's
let private OPENER = 16l                //! the last tokens of a prompt its next turn may write otherwise: the reply's opener
let private WHOLE_KEYS = 512l           //! a step over fewer keys than these walks them in one piece a head

//! one stream's rows in a prefill pass
struct private Segment {
    slot : int64
    row0 : int64
    rows : int64
    start : int64                       //! the position of its first row
    ends : bool                         //! its last row ends the prompt: that row's logits are the answer
    save : int64 = -1l                  //! the checkpoint to leave after its last row
}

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
    taps_at : uint                      //! a deltanet's own numbers, floats into `floats`
    out_norm_at : uint
    decay_at : uint
    bias_at : uint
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
}

//! what a step's launches read and leave beside the layers' rows
struct private StepSpans {
    tok : uint64
    parts : uint64                      //! the attention's partial sums, and past them its counters, which stand at zero between launches
    logits : uint64
    slice_max : uint64
    slice_id : uint64
    pick : uint64
}

//! the pieces a head's keys are walked in, each by a workgroup of its own
struct private KeyPieces {
    count : int64
    tile : bool                         //! by the prompt's kernel, on one row over many keys
}

class Qwen35CudaText : LlmText {
    @do_not_delete said : ModelText const?      //! the file's
    def override const words : ModelText const? => said
}

class Qwen35Cuda : LlmModel {
    file : Qwen35File = Qwen35File()
    shape : Qwen35Shape
    k : CudKit = CudKit()
    @do_not_delete s : void?
    plan : MemPlan
    said : Qwen35CudaText?
    book : SlotBook = SlotBook()
    layers : array<LayerMuls>
    table_in : DevPlane
    table_out : CudMul = CudMul()
    out_norm : uint64
    weights : uint64
    rows_at : uint64                    //! the K/V rows: a slot's K planes, its V planes, slot after slot, then the extra cache's
    states : uint64                     //! a place a state, in halves: the slots' own, their checkpoints, the extra cache's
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
    graphs : table<int64; void?>
    far_ok : bool                       //! there is a kernel for one row over many keys
    warm : bool                         //! a step has run launch by launch, so a captured one loads nothing

    def override const info : LlmInfo =>
        LlmInfo(family = "qwen35", home = "cuda", ctx = plan.ctx, max_streams = plan.streams, prefill_cap = WINDOW, prefill_joint = true, keeps_unclosed = true, shares_filed = true,
            dim = shape.dim, chunk = WINDOW, chunk_idle = WINDOW)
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
            copy_state(place_of(o.slot, m.save), place_of(-1l, m.place))
        }
        if (o.from.rows == 0l) {
            sent(cuda_memset_d8(states + uint64(o.slot) * state_bytes(shape, file), 0u8, state_bytes(shape, file), s))
            sent(cuda_memset_d8(history(o.slot), 0u8, history_bytes(shape, file), s))
            return
        }
        let in_place = o.slot == o.from.slot
        return if (in_place && o.from.save < 0l)
        let stands = place_of(o.from.slot, o.from.save)
        for (r in o.back) {
            copy_rows(-1l, r.cache_row, o.slot, r.slot_row, r.rows)
        }
        if (o.from.slot >= 0l && !in_place) {
            copy_rows(o.from.slot, 0l, o.slot, 0l, o.from.rows)
        }
        if (o.save >= 0l) {
            copy_state(stands, place_of(o.slot, o.save))
        }
        copy_state(stands, o.slot)
    }

    //! the place of a slot's checkpoint, or of its own state (-1); slot -1 is the extra cache: its states alone
    def const place_of(slot, save : int64) : int64 {
        return plan.streams * (1l + plan.checkpoints) + save if (slot < 0l)
        return save < 0l ? slot : plan.streams + slot * plan.checkpoints + save
    }

    def copy_state(from, to : int64) {
        sent(cuda_memcpy_dtod(states + uint64(to) * state_bytes(shape, file), states + uint64(from) * state_bytes(shape, file), state_bytes(shape, file), s))
        sent(cuda_memcpy_dtod(history(to), history(from), history_bytes(shape, file), s))
        image[to] = image[from]
    }

    //! `rows` rows of every attention layer from one slot to another; slot -1 is the extra cache, laid out as a slot of its own context
    def copy_rows(from, from_row, to, to_row, rows : int64) {
        for (nth in range64(2l * layers_of(file, false))) {
            sent(cuda_memcpy_dtod(row_at(to, nth, to_row), row_at(from, nth, from_row), uint64(rows) * row_bytes(shape), s))
        }
    }

    //! row `row` of a slot's plane `nth`: the attention layers' keys, then their values
    def const row_at(slot, nth, row : int64) : uint64 =>
        rows_at + (slot < 0l ? uint64(plan.streams) * slot_bytes() : uint64(slot) * slot_bytes()) + uint64(nth * (slot < 0l ? plan.extra_tokens : plan.ctx) + row) * row_bytes(shape)

    def const plane(i : int) : DevPlane => cud_plane_at(file.weights, weights, i)
    def const norm(i : int) : uint64 => cud_norm_at(file.weights, weights, i)

    def const slot_bytes : uint64 => 2ul * uint64(layers_of(file, false)) * uint64(plan.ctx) * row_bytes(shape)

    def const history(place : int64) : uint64 => floats + uint64(history_at) * 4ul + uint64(place) * history_bytes(shape, file)

    //! floats into `floats`: image `which` of the rows deltanet `nth` keeps for its next convolution
    def const history_of(place, nth, which : int64) : uint =>
        uint(history_at + ((place * layers_of(file, true) + nth) * 2l + which) * conv_dim(shape) * (shape.taps - 1l))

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

    def const rope_args(l, kvrow, qrow : int64) : GkQknRopeArgs {
        let y & = unsafe(layers[l])
        return GkQknRopeArgs(qd = uint(2l * q_dim(shape)), kvd = uint(kv_dim(shape)), hs = uint(HEAD), half = uint(shape.rope / 2l), neox = 1u, nh = uint(shape.heads),
            qwoff = y.q_norm, kwoff = y.k_norm, eps = shape.eps, qstride = uint(2l * HEAD), rowwg = uint(shape.heads + shape.kv_heads), kvrow = uint(kvrow),
            qrow = uint(qrow), cosrow = uint(shape.rope))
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
            }
        }
        sent(cuda_memcpy_dtod(w.cossin, desk_in.dev + uint64(WINDOW) * 4ul, uint64(rows * shape.rope) * 4ul, s))
        table_rows(s, table_in, desk_in.dev, w.x, rows)
        norm_rows(s, w.x, 0ul, layers[0].attn_norm, shape.dim, run, shape.eps, forms_in(0l, run), w.normed)
        let last = shape.layers - 1l
        for (l in range64(last)) {
            if (layers[l].deltanet) {
                window_deltanet(l, run)
            } else {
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
            rest(l, w, run, layers[l + 1l].attn_norm, forms_in(l + 1l, run))
        }
        window_qkv(last, run)
        for (g in segs) {
            image[g.slot] ^= 1l
            if (g.save >= 0l) {
                copy_state(g.slot, place_of(g.slot, g.save))
            }
        }
        window_last(last)
    }

    //! layer `l`'s Q, K and V rows normed and roped, K and V into their streams' planes
    def window_qkv(l : int64; run : MulRun) {
        let y & = unsafe(layers[l])
        let kvd = kv_dim(shape)
        let values = w.keys + uint64(padded_rows(WINDOW) * kvd) * 4ul
        run_mul(s, k, y.ins, run, w.normed, [CudY(at = w.rows_in, stride = 2l * q_dim(shape)), CudY(at = w.keys, stride = kvd), CudY(at = values, stride = kvd)], muls)
        for (g in segs) {
            var pc = rope_args(l, kvd, 2l * q_dim(shape))
            pc.win = 1u
            pc.pos0 = uint(g.start)
            pc.row0 = uint(g.row0)
            pc.vbase = uint(padded_rows(WINDOW) * kvd)
            enc_qkn_rope_f16_cls(s, fixed_array(w.rows_in, w.keys, row_at(g.slot, y.nth, 0l), row_at(g.slot, layers_of(file, false) + y.nth, 0l), w.cossin,
                y.head_norms, e.tok, floats, w.keys), pc, (shape.heads + shape.kv_heads) * g.rows)
        }
    }

    //! the rows of `g` over the keys their stream has, under their gates, to `out` as halves or as floats
    def window_attend(l : int64; g : Segment; half : bool; out : uint64) {
        let y & = unsafe(layers[l])
        let qd = q_dim(shape)
        var pc = FaArgs(rows = uint(g.rows), w0 = uint(g.start), qd = uint(qd), kvd = uint(kv_dim(shape)), kv_mul = uint(shape.heads / shape.kv_heads), scale = 1.0 / sqrt(float(HEAD)),
            qstride = uint(2l * qd), qhs = uint(2l * HEAD))
        cud_fa_enc(s, HEAD, true, half, false, fixed_array(w.rows_in + uint64(g.row0 * 2l * qd) * 4ul, row_at(g.slot, y.nth, 0l), row_at(g.slot, layers_of(file, false) + y.nth, 0l), out),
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
            let from = history_of(g.slot, y.nth, image[g.slot])
            enc_dn_conv_cls(s, fixed_array(w.rows_in, w.conv, floats),
                GkDnConvArgs(npos = uint(g.rows), cd = uint(cd), kd = kd, ds = uint(STATE), dconv = uint(shape.taps), hist_mode = 1u, taps_off = y.taps_at, hist_off = from,
                eps = shape.eps, qscale = 1.0 / sqrt(float(STATE)), row0 = uint(g.row0)), dn_conv_wgs(cd, g.rows))
            enc_dn_tail_cls(s, fixed_array(w.rows_in, floats),
                DnTailArgs(cd = uint(cd), taps = uint(taps), row0 = uint(g.row0 + max(g.rows - taps, 0l)), hist_off = history_of(g.slot, y.nth, 1l - image[g.slot]),
                old_rows = uint(max(taps - g.rows, 0l)), old_off = from), (cd * taps + 255l) / 256l)
        }
        for (g in segs) {
            let pc = DnScanArgs(npos = uint(g.rows), cd = uint(cd), kd = kd, nvh = uint(shape.value_heads), nkh = uint(shape.key_heads), ds = uint(STATE), beta_off = WRITE_AT,
                g_off = DECAY_AT, a_off = y.decay_at, dt_off = y.bias_at, di = uint(di), row0 = uint(g.row0))
            let planes = fixed_array(w.conv, state_at(g.slot, y.nth), floats, w.att.floats, w.conv, w.conv, w.chunks)
            enc_dn_chunk_intra_cls(s, planes, pc, (g.rows + int64(DN_CHUNK_C) - 1l) / int64(DN_CHUNK_C) * shape.value_heads)
            enc_dn_scan_chunk_pre_st16_cls(s, planes, pc, dn_scan_chunk_wgs(shape.value_heads, STATE, DNC_V))
        }
        enc_dn_scan_p3_cls(s, fixed_array(z, w.att.floats, floats),
            GkDnGateArgs(nvh = uint(shape.value_heads), di = uint(di), ds = uint(STATE), wnorm_off = y.out_norm_at, eps = shape.eps), run.rows)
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
            step_head(run, true, false)
        }
        await_card()
        var row = 0l
        for (g in segs) {
            if (g.ends) {
                keep_logits(book.slots[g.slot], row++)
            }
        }
    }

    // ===== decode =====

    def override decode(asks : array<DecodeAsk>; var out : array<DecodeAnswer>) : void {
        cud_bind()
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
        var greedy = false
        var sampled = false
        for (i, r in fed, count()) {
            let slot = held(book, asks[i].id)
            let st & = unsafe(book.slots[slot])
            let at = long_length(st.rows)
            row_in(int64(r), slot, at, asks[i].feed)
            keys = max(keys, at + 1l)
            greedy ||= picks_alone(st)
            sampled ||= !picks_alone(st)
        }
        launch_step(step_rows(long_length(fed)), sampled, greedy, key_pieces(long_length(fed), keys))
        await_card()
        let picks = unsafe(reinterpret<uint const?>(desk_out.host))
        for (i, r in fed, count()) {
            let slot = held(book, asks[i].id)
            var st & = unsafe(book.slots[slot])
            image[slot] ^= 1l
            feed_token(st, asks[i].feed)
            if (picks_alone(st)) {
                out[i].toks |> push(int64(unsafe(picks[r])))
            } else {
                keep_logits(st, int64(r))
                answer(st, out[i])
            }
        }
    }

    //! how a step of `rows` rows walks its keys, the longest row's `keys` of them
    def const key_pieces(rows, keys : int64) : KeyPieces {
        let far = rows == 1l && far_ok ? fa_dec_far_pieces(keys, shape.kv_heads, shape.heads / shape.kv_heads, HEAD, int64(g_cud.sm_count)) : 0l
        return far > 0l ? KeyPieces(count = far, tile = true) : KeyPieces(count = keys < WHOLE_KEYS ? 1l : attention_pieces(shape))
    }

    //! row `r` of the step feeds `tok` to slot `slot` at position `at`
    def row_in(r, slot, at, tok : int64) {
        let region = uint64(slot) * slot_bytes() / 2ul
        unsafe {
            var row = reinterpret<TokMeta?>(desk_in.host) + r
            *row = TokMeta(pos = uint(at), cnt = uint(at + 1l), parity = uint(image[slot]), mirbase = tok_mir_lo(region), mirhi = tok_mir_hi(region), dnslot = uint(slot * layers_of(file, true)))
            var words = reinterpret<uint?>(desk_in.host)
            words[STEP_ROWS * TOK_WORDS + r] = uint(tok)
            memcpy(addr(words[STEP_ROWS * (TOK_WORDS + 1l) + r * shape.rope]), addr(cossin[at * shape.rope]), shape.rope * 4l)
        }
    }

    //! the step's launches, as the graph captured of a step like it; the first of all runs as it is, which loads every kernel
    def launch_step(run : MulRun; logits, greedy : bool; pieces : KeyPieces) {
        if (!warm || cud_launch_timing_on()) {
            step_launches(run, logits, greedy, pieces)
            warm = true
            return
        }
        let key = ((run.rows * 1024l + pieces.count) * 2l + (pieces.tile ? 1l : 0l)) * 4l + (logits ? 2l : 0l) + (greedy ? 1l : 0l)
        if (!key_exists(graphs, key)) {
            graphs[key] = cuda_graph_capture(s) {
                step_launches(run, logits, greedy, pieces)
            }
        }
        sent(cuda_graph_launch(graphs[key], s))
    }

    def step_launches(run : MulRun; logits, greedy : bool; pieces : KeyPieces) {
        cud_words(s, desk_in.dev, e.tok, run.rows * TOK_WORDS)
        cud_words(s, desk_in.dev + uint64(STEP_ROWS * (TOK_WORDS + 1l)) * 4ul, d.cossin, run.rows * shape.rope)
        table_rows(s, table_in, desk_in.dev + uint64(STEP_ROWS * TOK_WORDS) * 4ul, d.x, run.rows)
        norm_rows(s, d.x, 0ul, layers[0].attn_norm, shape.dim, run, shape.eps, forms_in(0l, run), d.normed)
        for (l in range64(shape.layers)) {
            if (layers[l].deltanet) {
                step_deltanet(l, run)
            } else {
                step_attention(l, run, pieces)
            }
            if (l + 1l < shape.layers) {
                rest(l, d, run, layers[l + 1l].attn_norm, forms_in(l + 1l, run))
            } else {
                rest(l, d, run, out_norm, mul_forms(k, table_out, run))
            }
        }
        step_head(run, logits, greedy)
    }

    //! a row of each stream through deltanet `l`, its state stepped where it lies, the gated row into `d.att`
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
            taps_off = y.taps_at, wnorm_off = y.out_norm_at, a_off = y.decay_at, dt_off = y.bias_at, hist_off = history_of(0l, y.nth, 0l), eps = shape.eps,
            qscale = 1.0 / sqrt(float(STATE)), out_f32 = whole ? 0u : 1u, beta_row_stride = uint(shape.value_heads)), shape.value_heads * run.rows)
        if (!whole) {
            convert_rows(s, d.att, forms, di, run)
        }
    }

    //! a row of each stream through attention `l`: its K and V rows into the stream's planes, its Q over all the keys there, in `pieces`
    def step_attention(l : int64; run : MulRun; pieces : KeyPieces) {
        let y & = unsafe(layers[l])
        let qd = q_dim(shape)
        let kvd = kv_dim(shape)
        let kv_mul = shape.heads / shape.kv_heads
        let row = 2l * qd + 2l * kvd
        let keys = row_at(0l, y.nth, 0l)
        let values = row_at(0l, layers_of(file, false) + y.nth, 0l)
        run_mul(s, k, y.ins, run, d.normed, [CudY(at = d.rows_in, stride = row), CudY(at = d.rows_in + uint64(2l * qd) * 4ul, stride = row),
            CudY(at = d.rows_in + uint64(2l * qd + kvd) * 4ul, stride = row)], muls)
        enc_qkn_rope_f16_cls(s, fixed_array(d.rows_in, d.rows_in, keys, values, d.cossin, y.head_norms, e.tok, floats, d.rows_in), rope_args(l, row, row),
            (shape.heads + shape.kv_heads) * run.rows)
        let forms = mul_forms(k, y.out, run)
        let q8k = forms == CudForms.q8k
        let whole = q8k || forms == CudForms.q8    // the attention writes these rows itself
        var groups = da_attn_row_wgs(shape.heads, kv_mul, pieces.count)
        var pc = DaAttnArgs(kvd = uint(kvd), hs = uint(HEAD), kv_mul = uint(kv_mul), scale = 1.0 / sqrt(float(HEAD)), qstride = uint(2l * HEAD), gated = 1u, nsplit = uint(pieces.count),
            rqk = !whole ? DA_RQ_NONE : q8k ? DA_RQ_Q8K : DA_RQ_Q8, rowwg = uint(groups), qrow = uint(row), cntoff = uint(part_floats(shape)))
        let planes = fixed_array(d.rows_in, keys, values, d.att.floats, e.tok, e.parts, !whole ? d.att.floats : q8k ? d.att.q8k : d.att.q8,
            !whole ? d.att.floats : q8k ? d.att.q8k_scales : d.att.q8_scales)
        if (pieces.tile) {              // the tile leaves each piece's sums: the row form then only adds them up
            let tiles = fa_dec_groups(shape.kv_heads, run.rows, kv_mul)
            let far = FaArgs(rows = uint(run.rows), qd = uint(qd), kvd = uint(kvd), kv_mul = uint(kv_mul), scale = pc.scale, qstride = uint(row), qhs = uint(2l * HEAD),
                nsplit = uint(pieces.count))
            enc_fa_khr_dec_h256_cls(s, fixed_array(d.rows_in, keys, values, e.parts, e.tok), far, tiles * pieces.count)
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

    //! the logits of the rows in `d.normed`, to the host where they are asked for, and each row's best token
    def step_head(run : MulRun; logits, greedy : bool) {
        run_mul(s, k, table_out, run, d.normed, [CudY(at = e.logits, stride = shape.vocab)], muls)
        if (greedy) {
            let pc = ArgmaxArgs(vocab = uint(shape.vocab))
            enc_cls_argmax_part(s, fixed_array(e.logits, e.slice_max, e.slice_id), pc, run.rows * int64(CLS_ARGMAX_CHUNKS))
            enc_cls_argmax_fin(s, fixed_array(e.slice_max, e.slice_id, e.pick), pc, run.rows)
            cud_words(s, e.pick, desk_out.dev, run.rows)
        }
        if (logits) {
            cud_words(s, e.logits, desk_out.dev + uint64(STEP_ROWS) * 4ul, run.rows * shape.vocab)
        }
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
            for (g in values(graphs)) {
                cuda_graph_destroy(g)
            }
            for (at in [weights, rows_at, states, floats, scratch]) {
                if (at != 0ul) {
                    cuda_mem_free(at)
                }
            }
            cud_mapped_free(desk_in)
            cud_mapped_free(desk_out)
        }
        delete graphs
        delete k
        delete file
        delete book
        delete layers
        delete table_out
        delete image
        delete cossin
        delete segs
        unsafe {
            delete said
        }
    }
}

let private TOK_WORDS = TOK_META_BYTES / 4l
let private MOST_VALUE_HEADS = 64l
let private DECAY_AT = 0u                                                       //! floats into `floats`: a pass's decay gates, a row of them a row
let private WRITE_AT = uint((WINDOW + WINDOW_PAD) * MOST_VALUE_HEADS)           //! ... and its write gates
let private NUMBERS_AT = 2l * (WINDOW + WINDOW_PAD) * MOST_VALUE_HEADS          //! ... and the layers' own numbers

def private layers_of(f : Qwen35File; deltanet : bool) : int64 {
    var n = 0l
    for (y in f.layers) {
        n += y.deltanet == deltanet ? 1l : 0l
    }
    return n
}

def private row_bytes(s : Qwen35Shape) : uint64 => uint64(kv_dim(s)) * 2ul

//! a deltanet's state in halves
def private layer_state_bytes(s : Qwen35Shape) : uint64 => uint64(value_dim(s)) * uint64(STATE) * 2ul

//! ... every deltanet's of one place, and their two images of the rows a convolution reaches back to
def private state_bytes(s : Qwen35Shape; f : Qwen35File) : uint64 => uint64(layers_of(f, true)) * layer_state_bytes(s)
def private history_bytes(s : Qwen35Shape; f : Qwen35File) : uint64 => uint64(layers_of(f, true)) * 2ul * uint64(conv_dim(s) * (s.taps - 1l)) * 4ul

//! the pieces a head's keys are walked in, past `WHOLE_KEYS` of them
def private attention_pieces(s : Qwen35Shape) : int64 {
    let groups = da_attn_row_wgs(s.heads, s.heads / s.kv_heads, 1l)
    return cud_attn_wave() > 0l ? attn_wave_nsplit(cud_attn_wave(), groups, DA_NSPLIT_MAX) : da_nsplit(s.heads, int64(g_cud.sm_count))
}

def private part_floats(s : Qwen35Shape) : int64 => s.heads * max(DA_NSPLIT_MAX * STEP_ROWS, FA_DEC_SPLIT_MAX) * (HEAD + 2l)

//! what keeps this driver from serving a file it can read; no card is asked
def refuse_qwen35_cuda(f : Qwen35File) : string {
    if (!empty(f.why)) return f.why
    let s & = unsafe(f.shape)
    if (s.head != HEAD) return "a head of {s.head} values: {HEAD} is served"
    if (s.heads % s.kv_heads != 0l) return "{s.heads} heads over {s.kv_heads}"
    if (s.state != STATE) return "deltanet states {s.state} wide: {STATE} is served"
    if (s.taps < 2l || s.taps > DN_MAX_DCONV || s.value_heads % s.key_heads != 0l || s.value_heads > MOST_VALUE_HEADS) return "deltanets of {s.taps} taps and {s.value_heads} heads over {s.key_heads}"
    if (f.layers[s.layers - 1l].deltanet) return "a last layer that is a deltanet"
    let norm = refuse_norm(s.dim)
    if (!empty(norm)) return norm
    for (y in f.layers) {
        if (y.deltanet && any(f32_values(f.weights, y.decay)) $(a) => a > 0.0) return "a deltanet whose state grows: it is kept in half floats"
        if (!y.deltanet && f.weights.planes[y.q_norm].shard != f.weights.planes[y.k_norm].shard) return "a layer's two head norms in two files"
    }
    for (p in f.weights.planes) {
        if (!p.norm && !dev_serves(p.fmt)) return "no CUDA kernels multiply {p.fmt} weights"
    }
    return ""
}

//! `rows` rows' scratch of a pass, a step's or a window's
def private lay_pass(var b : CudBump; m : Qwen35Cuda; most : MulRun) : PassSpans {
    let s = m.shape
    let n = most.step ? most.rows : padded_rows(most.rows)
    var norms, outs, downs : CudForms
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
    p.gate = take_floats(b, n, s.ffn)
    p.up = take_floats(b, n, s.ffn)
    p.hidden = take_x(b, n, s.ffn, downs)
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

def private lay_step(var b : CudBump; s : Qwen35Shape) : StepSpans {
    var e : StepSpans   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
    e.tok = take(b, uint64(STEP_ROWS * TOK_META_BYTES))
    e.parts = take_floats(b, 1l, part_floats(s) + STEP_ROWS * s.heads)
    e.logits = take_floats(b, STEP_ROWS, s.vocab)
    e.slice_max = take_floats(b, STEP_ROWS, int64(CLS_ARGMAX_CHUNKS))
    e.slice_id = take_floats(b, STEP_ROWS, int64(CLS_ARGMAX_CHUNKS))
    e.pick = take_floats(b, STEP_ROWS, 1l)
    return e
}

def private each_mul(m : Qwen35Cuda; blk : block<(what : CudMul) : void>) {
    invoke(blk, m.table_out)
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
    m.e = lay_step(b, m.shape)
    var most = 0ul
    each_mul(m) $(what) {
        most = max(most, mul_scratch(m.k, what))
    }
    m.muls = take(b, most)
}

//! the multiplies of the file's planes, and where a deltanet's own numbers go
def private lay_layers(var m : Qwen35Cuda) {
    let f & = unsafe(m.file)
    let s & = unsafe(m.shape)
    m.table_in = m->plane(f.embed)
    m.table_out <- cud_mul(m.k, [m->plane(f.head)])
    m.out_norm = m->norm(f.out_norm)
    let own = conv_dim(s) * s.taps + STATE + 2l * s.value_heads         // a deltanet's numbers
    m.layers |> reserve(length(f.layers))
    for (y in f.layers) {
        var l = LayerMuls(deltanet = y.deltanet, nth = y.nth, attn_norm = m->norm(y.attn_norm), ffn_norm = m->norm(y.ffn_norm), decay_first = y.decay_first)
        l.out <- cud_mul(m.k, [m->plane(y.o)])
        l.gated <- cud_mul(m.k, [m->plane(y.gate), m->plane(y.up)])
        l.down <- cud_mul(m.k, [m->plane(y.down)])
        if (y.deltanet) {
            l.ins <- cud_mul(m.k, [m->plane(y.q), m->plane(y.k)])
            if (f.weights.planes[y.v].norm) {
                l.f32_gates = m->norm(y.v)
            } else {
                l.gates <- cud_mul(m.k, [m->plane(y.decay_first ? y.v : y.later), m->plane(y.decay_first ? y.later : y.v)])
            }
            l.taps_at = uint(NUMBERS_AT + y.nth * own)
            l.out_norm_at = l.taps_at + uint(conv_dim(s) * s.taps)
            l.decay_at = l.out_norm_at + uint(STATE)
            l.bias_at = l.decay_at + uint(s.value_heads)
        } else {
            l.ins <- cud_mul(m.k, [m->plane(y.q), m->plane(y.k), m->plane(y.v)])
            let q = m->norm(y.q_norm)
            let k = m->norm(y.k_norm)
            l.head_norms = min(q, k)
            l.q_norm = uint((q - min(q, k)) / 4ul)
            l.k_norm = uint((k - min(q, k)) / 4ul)
        }
        m.layers |> emplace(l)
    }
    m.history_at = (NUMBERS_AT + layers_of(f, true) * own + 63l) / 64l * 64l
}

//! the deltanets' own numbers to where their kernels read them
def private put_numbers(m : Qwen35Cuda) : bool {
    var ok = true
    for (y, l in m.file.layers, m.layers) {
        continue if (!y.deltanet)
        for (plane, to in [y.conv, y.out_norm, y.decay, y.decay_bias], [l.taps_at, l.out_norm_at, l.decay_at, l.bias_at]) {
            ok &&= cuda_memcpy_dtod(m.floats + uint64(to) * 4ul, m->norm(plane), uint64(m.file.weights.planes[plane].values) * 4ul, m.s)
        }
    }
    return ok
}

//! the plan, by what the card had free ahead of the weights
def private plan_card(var m : Qwen35Cuda; how : LlmSettings; free, scratch : uint64) : string {
    let s & = unsafe(m.shape)
    let place = state_bytes(s, m.file) + history_bytes(s, m.file)
    m.plan = plan_memory(
        MemCosts(max_ctx = s.max_ctx, token = 2ul * uint64(layers_of(m.file, false)) * row_bytes(s), stream = place, checkpoint = place,
            gpu_fixed = dev_image_bytes(m.file.weights) + scratch + uint64(m.history_at) * 4ul),
        MemAsk(ctx = how.ctx > 0l ? how.ctx : AUTO, streams = how.streams > 0l ? how.streams : AUTO, checkpoints = how.checkpoints,
            extra_tokens = how.extra_tokens, extra_checkpoints = how.extra_checkpoints),
        MemBox(gpu = free, host = free, spared = true))
    if (!empty(m.plan.why)) return m.plan.why
    // a step's kernel counts the streams' states, and the rows ahead of them, in 32 bits
    let streams = uint64(m.plan.streams)
    if (max(streams * state_bytes(s, m.file) / 2ul, uint64(m.history_at) + streams * history_bytes(s, m.file) / 4ul) >> 32ul != 0ul) {
        return "the states of {m.plan.streams} streams are more than a step's kernel reaches"
    }
    return ""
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
    why = plan_card(m, how, free, counted.bytes)
    if (!empty(why)) return why
    let places = m.plan.streams * (1l + m.plan.checkpoints) + m.plan.extra_checkpoints
    m.image |> resize(places)
    m.scratch = cuda_mem_alloc(counted.bytes)
    m.rows_at = cuda_mem_alloc(uint64(m.plan.streams * m.plan.ctx + m.plan.extra_tokens) * 2ul * uint64(layers_of(m.file, false)) * row_bytes(s))
    m.states = cuda_mem_alloc(uint64(places) * state_bytes(s, m.file))
    m.floats = cuda_mem_alloc(uint64(m.history_at) * 4ul + uint64(places) * history_bytes(s, m.file))
    var oom = false
    m.desk_in = cud_mapped_make(oom, WINDOW * (1l + s.rope) * 4l)
    m.desk_out = cud_mapped_make(oom, STEP_ROWS * (1l + s.vocab) * 4l)
    if (oom || m.scratch == 0ul || m.rows_at == 0ul || m.states == 0ul || m.floats == 0ul) {
        return "the card refused the {int64(m.plan.gpu_bytes >> 20ul)} MB of the plan: {cuda_last_error()}"
    }
    var b = CudBump(base = m.scratch)
    lay_scratch(m, b)
    why = land_cud_kit(m.k)
    if (!empty(why)) return why
    to_log(LOG_INFO, "qwen35 on cuda: {int64(m.plan.gpu_bytes >> 20ul)} MB of the {int64(free >> 20ul)} MB there are: weights {int64(dev_image_bytes(m.file.weights) >> 20ul)}, scratch {int64(counted.bytes >> 20ul)}, streams {int64(m.plan.streams_bytes >> 20ul)}, extra cache {int64(m.plan.extra_bytes >> 20ul)}, {m.plan.checkpoints} checkpoints a stream\n")
    let landed = (land_cud_image(m.file.weights, m.weights, m.s) && put_numbers(m)
        && cuda_memset_d8(m.e.parts, 0u8, uint64(part_floats(s) + STEP_ROWS * s.heads) * 4ul, m.s) && cud_sync())
    return landed ? "" : "the weights did not reach the card: {cuda_last_error()}"
}

def private open_split(path : string; words : bool) : Qwen35File {
    var f <- open_qwen35(path, words)
    if (empty(f.why)) {
        split_gates(f)
    }
    return <- f
}

def private slow_paths(m : Qwen35Cuda) : array<string> {
    var inscope gaps : table<KqFmt; CudHas>
    each_mul(m) $(what) {
        note_missing(gaps, m.k, what, min(m.plan.streams, STEP_ROWS))
    }
    return <- missing_lines(gaps)
}

//! the rope's rows: a position's cosines, then its sines
def private rope_table(f : Qwen35File; ctx : int64) : array<float> {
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

// ===== the family's calls =====

def refuses_qwen35_cuda(path : string) : string {
    var inscope file <- open_qwen35(path, false)
    return refuse_qwen35_cuda(file)
}

def qwen35_cuda_image(path : string) : string => image_path(path, IMAGE)

def qwen35_cuda_image_ready(path : string) : bool {
    var inscope file <- open_split(path, false)
    return empty(file.why) && dev_image_stands(file.weights, path, IMAGE)
}

def bake_qwen35_cuda(path : string) : string {
    var inscope file <- open_split(path, false)
    let why = refuse_qwen35_cuda(file)
    return empty(why) ? bake_dev_image(file.weights, path, IMAGE) : why
}

//! the file at `path` served from this box's card; null = `why` says what keeps it from it
def load_qwen35_cuda(path : string; how : LlmSettings; var why : string&) : Qwen35Cuda? {
    var file <- open_split(path, true)
    why = refuse_qwen35_cuda(file)
    if (empty(why)) {
        why = serve_dev_image(file.weights, path, IMAGE)
    }
    var m = new Qwen35Cuda(shape = file.shape)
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
    for (what in slow_paths(*m)) {
        log_slow_path("qwen35 on cuda", what)
    }
    if (m.shape.drafts) {
        log_slow_path("qwen35 on cuda", "the file's drafting head is left out: a stream gets one token a step")
    }
    m.far_ok = ensure_fa_khr_dec_h256_cls()
    if (!m.far_ok) {
        log_slow_path("qwen35 on cuda", "no kernel for one stream's step over many keys: the one for few keys walks them")
    }
    m.cossin <- rope_table(m.file, m.plan.ctx)
    m.said = new Qwen35CudaText()
    m.said.said = unsafe(addr(m.file.words))
    m.book <- make_slots(m.plan, m.shape.vocab, false, OPENER)
    return m
}
