options gen2
options _dasllama_internal = true

module qwen35moe_cpu shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_common   // the box profile, a batch's norm, activation and sum
require dasllama/dasllama_cpu_attn
require dasllama/dasllama_cpu_deltanet
require dasllama/dasllama_cpu_mul
require dasllama/dasllama_cpu_routed
require dasllama/dasllama_cpu_weight_image
require dasllama/dasllama_kv_dtype
require dasllama/dasllama_math
require dasllama/dasllama_par
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require dasllama_llm/dasllama_slots
require qwen35/qwen35_file
require qwen35/qwen35_tower
require qwen35/qwen35_tower_cpu
require daslib/fio
require daslib/strings_boost
require jobque
require math

//! Qwen3.5 with routed experts on the CPU. In every layer a row goes through the few experts its router picks and through one that all
//! rows share, which the row's own gate lets in; the rest is the dense model's. A pass takes some rows through every layer: a prompt's window, of several streams side by side, or a decode
//! step, a row of each stream; the layers are the same code. Every stream's K/V rows, deltanet states and checkpoints, and all a pass
//! works in, are allocated at load. A state is stepped where it lies, so a stream has one, and starts only where a state was left:
//! after its last row, or at a checkpoint.

let private IMAGE_VERSION = 1ul         //!< goes up with the order the planes are taken in
let private WINDOW = 512l               //! the rows of one prefill pass
let private STREAMS_A_PASS = 16l        //! ... and the most streams in one, of a prompt or of a step
let private KEEP_INSIDE = 4l            //! the checkpoints each of them leaves on the way through its rows
let private OPENER = 16l                //! the last tokens of a prompt its next turn may write otherwise: the reply's opener

struct private CpuLayer {
    deltanet : bool
    nth : int64
    q : CpuPlane                        //! a deltanet's queries, keys and values
    k : CpuPlane                        //! ... its output gate
    v : CpuPlane                        //! ... its write gate
    decay : CpuPlane                    //! ... its decay gate
    o : CpuPlane
    gate : CpuPlane                     //! the shared expert's three
    up : CpuPlane
    down : CpuPlane
    experts : CpuExperts = CpuExperts()
    @do_not_delete shared_gate : float const?
    @do_not_delete attn_norm : float const?
    @do_not_delete ffn_norm : float const?
    @do_not_delete q_norm : float const?
    @do_not_delete k_norm : float const?
    @do_not_delete f32_write : float const?         //! the two gates where the file has them as floats
    @do_not_delete f32_decay : float const?
    @do_not_delete own : DnWeights
}

//! one stream's rows in a pass
struct private Segment {
    slot : int64
    row0 : int64
    rows : int64
    start : int64                       //! the position of its first row
    ends : bool                         //! its last row's logits are wanted
    save : int64 = -1l                  //! the checkpoint to leave after its last row
    marks : range                       //!< the checkpoints left on the way through its rows, in `Scratch.marks`
}

//! what a pass works in: `WINDOW` rows of each, but for the logits, the head sums, the taps and the chunks
struct private Scratch {
    @exact_size cosines : array<float>              //! the rope's rows of the pass
    @exact_size sines : array<float>
    @exact_size toks : array<int64>
    @exact_size x : array<float>
    @exact_size y : array<float>
    @exact_size shared_y : array<float>               //! what the shared expert makes
    @exact_size normed : array<float>
    @exact_size qkv : array<float>                  //! an attention's q and its gates, head by head; a deltanet's fused rows
    @exact_size q : array<float>
    @exact_size k : array<float>
    @exact_size v : array<float>
    @exact_size z : array<float>                    //! the output gate, an attention's or a deltanet's
    @exact_size att : array<float>
    @exact_size conv : array<float>
    @exact_size write : array<float>
    @exact_size decay : array<float>
    @exact_size gate_up : array<float>
    @exact_size logits : array<float>               //! `STREAMS_A_PASS` rows
    @exact_size taps : array<float>
    @exact_size chunks : array<float>
    @exact_size head_sums : array<float>
    rows_in : CpuRows
    rows_att : CpuRows
    rows_delta : CpuRows
    rows_hidden : CpuRows
    experts_room : CpuRoutedRoom
    attn : CpuAttnRoom
    streams : array<CpuAttnRow>
    states : array<DnRow>
    marks : array<Mark>
    mark_rows : array<int64>
    mark_states : array<uint64>
    fed : array<int64>                  //! the asks of the decode step being gathered
}

class Qwen35MoeCpu : LlmModel {
    file : Qwen35File = Qwen35File()
    shape : Qwen35Shape
    box : CpuBox
    plan : MemPlan
    said : Qwen35Text?
    book : SlotBook = SlotBook()
    layers : array<CpuLayer>
    table_in : CpuPlane
    table_out : CpuPlane
    @do_not_delete out_norm : float const?
    attn : CpuAttn
    dn : DnShape
    @exact_size kv : array<array<uint8>>            //! each attention's keys, then each one's values: slot after slot, then the extra cache's rows
    @exact_size states : array<float>   //! a place: every deltanet's state, then the rows its convolution reaches back to
    cosines : array<float>              //! the rope, a row a place
    sines : array<float>
    tower : Qwen35TowerCpu?             //! what makes a picture into rows; null = the model takes none
    shown : int64                       //! the first prompt entry of the picture whose rows `tower.made` has; 0 = none
    segs : array<Segment>
    s : Scratch = Scratch()

    def override const info : LlmInfo =>
        LlmInfo(family = "qwen35", home = "cpu", ctx = plan.ctx, max_streams = plan.streams, prefill_cap = WINDOW, prefill_joint = true, keeps_unclosed = true, shares_filed = true,
            dim = shape.dim, chunk = WINDOW, chunk_idle = WINDOW, keep_inside = KEEP_INSIDE)
    def override const text : LlmText const? => said
    def override const stats : LlmStats => LlmStats(kv_bytes = int64(plan.streams_bytes + plan.extra_bytes), cache_pages = held_pages(book.extra),
        kept = "{attn.keys} rows and f32 states, every stream's context and {plan.checkpoints} checkpoints, and {plan.extra_tokens} tokens and {plan.extra_checkpoints} states of extra cache set aside")
    def override const cached_len(prompt : array<int64>) : int64 => best_opening(book, prompt).rows
    def override const cache_list : array<CachedPrompt> => <- kept_prompts(book)
    def override cache_clear : CacheDropped => drop_kept(book)

    def const picture_most : int64 => tower == null ? 0l : min(tower.cap, plan.ctx / 2l)
    def override const picture_grid(width, height : int64) : int2 => qwen35_tower::picture_grid(width, height, picture_most())
    def override const encode_us(id : int64) : int64 => book.slots[held(book, id)].encode_us

    def override begin(var ask : StreamAsk) : BeginAnswer {
        let had = empty(ask.spans) || ask.no_cache ? 0l : best_opening(book, ask.prompt).rows
        let taken = admit_pictures(ask.spans, picture_most(), had)
        return taken if (taken.state != BeginState.ok)
        var inscope start <- begin_stream(book, ask)
        if (start.answer.state == BeginState.ok) {
            drop_cached_pixels(book.slots[start.slot].ask.spans, start.from.rows)
            take_opening(start)
        }
        return start.answer
    }

    //! What the slot had goes to the extra cache, then the opening's rows and the state after them into the slot; an empty opening
    //! starts from nothing
    def take_opening(o : Start) {
        let in_place = o.from.rows != 0l && o.slot == o.from.slot && o.from.save < 0l
        for (r in o.away.rows) {
            copy_rows(o.slot, r.slot_row, -1l, r.cache_row, r.rows)
        }
        for (m in o.away.states) {
            copy_state(state_place(plan, o.slot, m.save), state_place(plan, -1l, m.place))
        }
        return if (in_place)
        if (o.from.rows == 0l) {
            par_zero(state_at(o.slot), place_floats(shape, file) * 4l)
            return
        }
        let stands = state_place(plan, o.from.slot, o.from.save)
        for (r in o.back) {
            copy_rows(-1l, r.cache_row, o.slot, r.slot_row, r.rows)
        }
        if (o.from.slot >= 0l && o.slot != o.from.slot) {
            copy_rows(o.from.slot, 0l, o.slot, 0l, o.from.rows)
        }
        if (o.save >= 0l) {
            copy_state(stands, state_place(plan, o.slot, o.save))
        }
        copy_state(stands, o.slot)
    }

    def state_at(place : int64) : float? => unsafe(addr(states[place * place_floats(shape, file)]))

    //! a stream's state of deltanet `nth`, and the rows its convolution reaches back to
    def state_of(slot, nth : int64) : float? => unsafe(addr(states[slot * place_floats(shape, file) + nth * state_floats(shape)]))
    def history_of(slot, nth : int64) : float? => unsafe(addr(states[slot * place_floats(shape, file) + layers_of(file, true) * state_floats(shape) + nth * history_floats(shape)]))

    def copy_state(from, to : int64) {
        return if (from == to)
        par_memcpy(state_at(to), state_at(from), place_floats(shape, file) * 4l)
    }

    //! `rows` rows of every attention from one slot to another; slot -1 is the extra cache
    def copy_rows(from, from_row, to, to_row, rows : int64) {
        for (buf, i in kv, count()) {
            let bytes = cpu_kv_bytes(attn, int64(i) < layers_of(file, false) ? attn.keys : attn.values, 1l)
            unsafe {
                par_memcpy(addr(buf[slot_row(plan, to, to_row) * bytes]), addr(buf[slot_row(plan, from, from_row) * bytes]), rows * bytes)
            }
        }
    }

    //! a stream's keys of attention `nth`, and its values
    def keys_of(slot, nth : int64) : uint8? => unsafe(addr(kv[nth][slot_row(plan, slot, 0l) * cpu_kv_bytes(attn, attn.keys, 1l)]))
    def values_of(slot, nth : int64) : uint8? =>
        unsafe(addr(kv[layers_of(file, false) + nth][slot_row(plan, slot, 0l) * cpu_kv_bytes(attn, attn.values, 1l)]))

    def override end(id : int64; how : StreamEnd) : void {
        end_stream(book, id, how)
    }

    def override drop_all : void {
        end_all(book)
    }

    def override prefill(asks : array<PrefillAsk>) : void {
        segs |> clear()
        s.marks |> clear()
        var used = 0l
        for (a in asks) {
            let slot = held(book, a.id)
            var st & = unsafe(book.slots[slot])
            var left = a.rows
            while (left > 0l) {
                let start = long_length(st.rows)
                let n = min(left, WINDOW - used)
                let mark0 = length(s.marks)
                let save = feed_prompt(st, n, a.keep_at, s.marks)
                segs |> push(Segment(slot = slot, row0 = used, rows = n, start = start, ends = start + n == long_length(st.ask.prompt), save = save, marks = range(mark0, length(s.marks))))
                for (j in range64(n)) {
                    s.toks[used + j] = st.ask.prompt[start + j]
                }
                left -= n
                used += n
                if (used == WINDOW || long_length(segs) == STREAMS_A_PASS) {
                    run(used)
                    segs |> clear()
                    s.marks |> clear()
                    used = 0l
                }
            }
        }
        if (used > 0l) {
            run(used)
        }
    }

    def override decode(asks : array<DecodeAsk>; var out : array<DecodeAnswer>) : void {
        delete out
        out <- [for (a in asks); DecodeAnswer(id = a.id)]
        s.fed |> clear()
        for (a, i in asks, count()) {
            var st & = unsafe(book.slots[held(book, a.id)])
            if (a.feed < 0l) {
                answer(st, out[i])
            } elif (long_length(st.rows) >= plan.ctx) {
                out[i].why = "the context of {plan.ctx} tokens is full"
            } else {
                st.s.recent |> push(a.feed)
                s.fed |> push(int64(i))
                if (long_length(s.fed) == STREAMS_A_PASS) {
                    step(asks, s.fed, out)
                    s.fed |> clear()
                }
            }
        }
        if (!empty(s.fed)) {
            step(asks, s.fed, out)
        }
    }

    def step(asks : array<DecodeAsk>; fed : array<int64>; var out : array<DecodeAnswer>) {
        segs |> clear()
        for (i, r in fed, count()) {
            let slot = held(book, asks[i].id)
            segs |> push(Segment(slot = slot, row0 = int64(r), rows = 1l, start = long_length(book.slots[slot].rows), ends = true))
            s.toks[r] = asks[i].feed
        }
        run(long_length(fed))
        for (i, g in fed, segs) {
            var st & = unsafe(book.slots[g.slot])
            feed_token(st, asks[i].feed)
            answer(st, out[i])
        }
    }

    //! the rows of `segs`, their tokens in `s.toks`, through the model: their K and V rows and states in place, and the logits of the
    //! rows that end a segment whose end is asked for in its slot
    def run(rows : int64) {
        for (g in segs) {
            lay_rows(g)
        }
        cpu_pass(rows)          // behind the rows: a picture is encoded in a pass of its own
        var left = rows
        var ends_alone = false
        for (l in range64(shape.layers)) {
            norm(layers[l].attn_norm, left)
            if (layers[l].deltanet) {
                run_deltanet(l, left)
            } else {
                attention_rows(l, left)
                if (l + 1l == shape.layers) {
                    left = keep_ends(true)      // K and V of every row are in place: the rows nobody asks about stop here
                    ends_alone = true
                    break if (left == 0l)
                    attend_ends(l, left)
                } else {
                    attend(l, left)
                }
                attention_out(l, left)
            }
            feed_forward(l, left)
        }
        for (g in segs) {
            if (g.save >= 0l) {
                copy_state(g.slot, state_place(plan, g.slot, g.save))
            }
        }
        if (!ends_alone) {
            left = keep_ends(false)
        }
        if (left > 0l) {
            head(left)
        }
    }

    //! a segment's rows into x, its tokens' off the table and its pictures', and the rope's rows of where they stand
    def lay_rows(g : Segment) {
        let half = shape.rope / 2l
        var st & = unsafe(book.slots[g.slot])
        each_run(st.ask.spans, g.start, g.rows) $(span, at, n) {
            let row = g.row0 + at - g.start
            if (span >= 0l) {
                lay_picture(st, span, at, n, row)
                return
            }
            let place = text_place(st.ask.spans, at) * half
            unsafe {
                cpu_plane_rows(table_in, addr<int64 const?>(s.toks[row]), n, addr(s.x[row * shape.dim]))
                copy_floats(addr(s.cosines[row * half]), addr<float const?>(cosines[place]), n * half)
                copy_floats(addr(s.sines[row * half]), addr<float const?>(sines[place]), n * half)
            }
        }
    }

    //! Rows `at .. at + n` of a prompt, a picture's, into rows `row ..` of the pass, the picture encoded first unless `tower.made` has it
    def lay_picture(var st : Slot; span, at, n, row : int64) {
        var p & = unsafe(st.ask.spans[span])
        let half = shape.rope / 2l
        if (shown != st.ask.prompt[p.at]) {
            shown = 0l
            let t0 = ref_time_ticks()
            tower->encode(p.picture, p.grid)
            st.encode_us += get_time_nsec(t0) / 1000l
            shown = st.ask.prompt[p.at]
        }
        let place = text_place(st.ask.spans, p.at)
        unsafe {
            copy_floats(addr(s.x[row * shape.dim]), addr<float const?>(tower.made[(at - p.at) * shape.dim]), n * shape.dim)
            for (i in range64(n)) {
                picture_rope(addr(s.cosines[(row + i) * half]), addr(s.sines[(row + i) * half]), addr<float const?>(cosines[0]), addr<float const?>(sines[0]), half, half, place, p.grid,
                    at + i - p.at)
            }
        }
        if (at + n == p.at + p.n) {
            delete p.picture
        }
    }

    def const plane(i : int) : CpuPlane => cpu_plane_at(box, file.weights, i)
    def const floats(i : int) : float const? => f32_at(file.weights, i)

    //! x's first `rows` rows under `weight` into `s.normed`, and into the forms the planes of a layer read
    def norm(weight : float const?; rows : int64) {
        unsafe {
            rms_batch(addr(s.normed[0]), addr<float const?>(s.x[0]), weight, shape.dim, rows, shape.eps)
            feed_rows(s.rows_in, addr<float const?>(s.normed[0]), rows)
        }
    }

    //! attention `l` over the rows in `s.normed`: q and k normed and turned to their positions, q's gates, and v; k and v go to their streams' places
    def attention_rows(l, rows : int64) {
        let y & = unsafe(layers[l])
        unsafe {
            cpu_mul(y.q, s.rows_in, addr(s.qkv[0]))
            cpu_mul(y.k, s.rows_in, addr(s.k[0]))
            cpu_mul(y.v, s.rows_in, addr(s.v[0]))
            var at = HeadRows(gated = addr<float const?>(s.qkv[0]), q = addr(s.q[0]), gates = addr(s.z[0]), k = addr(s.k[0]),
                cosines = addr<float const?>(s.cosines[0]), sines = addr<float const?>(s.sines[0]), q_norm = y.q_norm, k_norm = y.k_norm)
            head_rows(shape, at, rows)
            for (g in segs) {
                put_kv(attn, keys_of(g.slot, y.nth), values_of(g.slot, y.nth), g.start, g.rows, addr(s.k[g.row0 * kv_dim(shape)]),
                    addr(s.v[g.row0 * kv_dim(shape)]), s.attn)
            }
        }
    }

    //! every row over the keys up to its own place, to `s.att`
    def attend(l, rows : int64) {
        let nth = layers[l].nth
        let qd = q_dim(shape)
        if (rows == long_length(segs)) {
            attend_ends(l, rows)
            return
        }
        unsafe {
            for (g in segs) {
                attend_window(attn, keys_of(g.slot, nth), values_of(g.slot, nth), g.start, g.rows, addr(s.q[g.row0 * qd]), s.attn, addr(s.att[g.row0 * qd]))
            }
        }
    }

    //! ... where each of the first `rows` rows is the last its stream has
    def attend_ends(l, rows : int64) {
        let nth = layers[l].nth
        let all = rows == long_length(segs)
        var n = 0l
        for (g in segs) {
            if (all || g.ends) {
                s.streams[n++] = CpuAttnRow(k = keys_of(g.slot, nth), v = values_of(g.slot, nth), at = g.start + g.rows - 1l)
            }
        }
        unsafe {
            attend_step(attn, addr<CpuAttnRow const?>(s.streams[0]), n, addr(s.q[0]), s.attn, addr(s.att[0]))
        }
    }

    def attention_out(l, rows : int64) {
        unsafe {
            sigmoid_gate_rows(addr(s.att[0]), addr<float const?>(s.z[0]), rows, q_dim(shape))
            feed_rows(s.rows_att, addr<float const?>(s.att[0]), rows)
            cpu_mul(layers[l].o, s.rows_att, addr(s.y[0]))
            add_batch(addr(s.x[0]), addr<float const?>(s.y[0]), rows * shape.dim)
        }
    }

    //! a stream's state of deltanet `nth`, and place `r` of the room a single row works in
    def one_row(g : Segment; nth, r : int64) : DnRow {
        unsafe {
            return DnRow(hist = history_of(g.slot, nth), state = state_of(g.slot, nth), conv = addr(s.conv[r * conv_dim(shape)]), sk = addr(s.head_sums[r * value_dim(shape)]))
        }
    }

    //! deltanet `l`: each stream's rows take its state on from row to row
    def run_deltanet(l, rows : int64) {
        let y & = unsafe(layers[l])
        let cd = conv_dim(shape)
        let di = value_dim(shape)
        let vh = shape.value_heads
        unsafe {
            cpu_mul(y.q, s.rows_in, addr(s.qkv[0]))
            cpu_mul(y.k, s.rows_in, addr(s.z[0]))
            if (y.f32_write != null) {
                float_rows(addr(s.write[0]), y.f32_write, addr<float const?>(s.normed[0]), shape.dim, vh, rows)
                float_rows(addr(s.decay[0]), y.f32_decay, addr<float const?>(s.normed[0]), shape.dim, vh, rows)
            } else {
                cpu_mul(y.v, s.rows_in, addr(s.write[0]))
                cpu_mul(y.decay, s.rows_in, addr(s.decay[0]))
            }
            if (rows == long_length(segs)) {
                for (g, r in segs, count()) {
                    s.states[r] = one_row(g, y.nth, int64(r))
                }
                dn_step(dn, y.own, addr(s.states[0]), rows, addr<float const?>(s.qkv[0]), addr(s.z[0]), addr(s.write[0]), addr(s.decay[0]), addr(s.att[0]))
            } else {
                for (g in segs) {
                    let r = g.row0
                    if (g.rows == 1l) {
                        s.states[0] = one_row(g, y.nth, 0l)
                        dn_step(dn, y.own, addr(s.states[0]), 1l, addr<float const?>(s.qkv[r * cd]), addr(s.z[r * di]), addr(s.write[r * vh]), addr(s.decay[r * vh]),
                            addr(s.att[r * di]))
                        continue
                    }
                    let hist = history_of(g.slot, y.nth)
                    let fused = addr<float const?>(s.qkv[r * cd])
                    dn_conv_window(dn, y.own, fused, hist, g.rows, addr(s.taps[0]), addr(s.conv[r * cd]), g.rows * cd >= g_act_par_threshold)
                    s.mark_rows |> clear()
                    s.mark_states |> clear()
                    for (i in g.marks) {
                        let mark = s.marks[i]
                        let place = state_place(plan, g.slot, mark.save)
                        dn_conv_hist_at(history_of(place, y.nth), fused, hist, mark.row, cd, dn.back)       // ahead of the stream's own, which goes over `hist`
                        s.mark_rows |> push(mark.row)
                        s.mark_states |> push(intptr(state_of(place, y.nth)))
                    }
                    let kept = empty(s.mark_rows) ? DnCaptures() : DnCaptures(n = long_length(s.mark_rows), rows = addr<int64 const?>(s.mark_rows[0]),
                        states = addr<uint64 const?>(s.mark_states[0]))
                    dn_conv_hist_at(history_of(g.slot, y.nth), fused, hist, g.rows, cd, dn.back)
                    dn_scan_window(dn, y.own, state_of(g.slot, y.nth), addr<float const?>(s.conv[r * cd]), addr<float const?>(s.z[r * di]), addr<float const?>(s.write[r * vh]),
                        addr<float const?>(s.decay[r * vh]), g.rows, addr(s.chunks[0]), addr(s.att[r * di]), g_act_vec, kept)
                }
            }
            feed_rows(s.rows_delta, addr<float const?>(s.att[0]), rows)
            cpu_mul(y.o, s.rows_delta, addr(s.y[0]))
            add_batch(addr(s.x[0]), addr<float const?>(s.y[0]), rows * shape.dim)
        }
    }

    def shared_expert(y : CpuLayer; rows : int64) {
        unsafe {
            var up = addr(s.gate_up[rows * shape.ffn])
            cpu_mul(y.gate, s.rows_in, addr(s.gate_up[0]))
            cpu_mul(y.up, s.rows_in, up)
            gate_batch(addr(s.gate_up[0]), up, FfnAct.silu, shape.ffn, rows)
            feed_rows(s.rows_hidden, addr<float const?>(s.gate_up[0]), rows)
            cpu_mul(y.down, s.rows_hidden, addr(s.shared_y[0]))
        }
    }

    //! as much of the shared expert as a row's gate says, onto what its own experts made
    def add_shared(gate : float const?; rows : int64) {
        unsafe {
            let dim = shape.dim
            let normed = addr<float const?>(s.normed[0])
            let made = addr<float const?>(s.shared_y[0])
            var y = addr(s.y[0])
            maybe_parallel_for(rows * dim >= g_act_par_threshold, 0, int(rows), get_dispatch_lanes()) $(r0, r1) {
                unsafe {
                    for (r in range64(int64(r0), int64(r1))) {
                        axpy(y + r * dim, made + r * dim, sigmoid_f32(dot(gate, normed + r * dim, dim)), dim)
                    }
                }
            }
        }
    }

    def feed_forward(l, rows : int64) {
        let y & = unsafe(layers[l])
        norm(y.ffn_norm, rows)
        unsafe {
            route_rows(y.experts, addr<float const?>(s.normed[0]), rows, s.experts_room)
            routed_ffn(y.experts, cpu_acts(s.rows_in, y.experts.gate.fmt), cpu_acts(s.rows_in, y.experts.up.fmt), s.experts_room, addr(s.y[0]))
            shared_expert(y, rows)
            add_shared(y.shared_gate, rows)
            add_batch(addr(s.x[0]), addr<float const?>(s.y[0]), rows * shape.dim)
        }
    }

    //! the rows whose logits are wanted to the front of x, and with `heads` of the q and gate rows too; how many they are
    def keep_ends(heads : bool) : int64 {
        let dim = shape.dim
        let qd = q_dim(shape)
        var n = 0l
        for (g in segs) {
            continue if (!g.ends)
            let r = g.row0 + g.rows - 1l
            if (r != n) {
                unsafe {
                    copy_floats(addr(s.x[n * dim]), addr<float const?>(s.x[r * dim]), dim)
                    if (heads) {
                        copy_floats(addr(s.q[n * qd]), addr<float const?>(s.q[r * qd]), qd)
                        copy_floats(addr(s.z[n * qd]), addr<float const?>(s.z[r * qd]), qd)
                    }
                }
            }
            n++
        }
        return n
    }

    //! the logits of x's first `rows` rows, each into the slot of its stream
    def head(rows : int64) {
        norm(out_norm, rows)
        unsafe {
            if (rows == 1l) {
                for (g in segs) {
                    if (g.ends) {
                        cpu_mul(table_out, s.rows_in, addr(book.slots[g.slot].s.logits[0]))
                    }
                }
                return
            }
            cpu_mul(table_out, s.rows_in, addr(s.logits[0]))
            var r = 0l
            for (g in segs) {
                if (g.ends) {
                    copy_floats(addr(book.slots[g.slot].s.logits[0]), addr<float const?>(s.logits[r++ * shape.vocab]), shape.vocab)
                }
            }
        }
    }

    def finalize {
        delete file
        delete book
        delete layers
        delete kv
        delete states
        delete cosines
        delete sines
        delete segs
        delete s
        unsafe {
            delete said
            delete tower
        }
    }
}

//! `rows` rows of `x` times a plane of whole floats
def private float_rows(var y : float?; w, x : float const?; n, d, rows : int64) {
    if (rows == 1l) {
        matmul(y, w, x, n, d)
    } else {
        matmul_batch(y, w, x, n, d, rows)
    }
}

//! where `head_rows` finds a pass's rows
struct private HeadRows {
    @do_not_delete gated : float const?
    @do_not_delete q : float?
    @do_not_delete gates : float?
    @do_not_delete k : float?
    @do_not_delete cosines : float const?
    @do_not_delete sines : float const?
    @do_not_delete q_norm : float const?
    @do_not_delete k_norm : float const?
}

//! a row of `gated` is each head's q, then its gates: the two apart, q and k normed a head at a time and turned by their row of the rope
def private head_rows(shape : Qwen35Shape; var at : HeadRows; rows : int64) {
    unsafe {
        let sp = addr(shape)
        var ap = addr(at)
        let par = rows * q_dim(shape) >= g_norm_par_threshold || rows * (q_dim(shape) + kv_dim(shape)) >= g_rope_par_threshold
        maybe_parallel_for(par, 0, int(rows), get_dispatch_lanes()) $(r0, r1) {
            unsafe {
                let w = sp.head
                let qd = q_dim(*sp)
                let kvd = kv_dim(*sp)
                let half = sp.rope / 2l
                for (r in range64(int64(r0), int64(r1))) {
                    let from = ap.gated + r * 2l * qd
                    var q = ap.q + r * qd
                    var k = ap.k + r * kvd
                    for (h in range64(sp.heads)) {
                        rmsnorm(q + h * w, from + 2l * h * w, ap.q_norm, w, sp.eps)
                        copy_floats(ap.gates + r * qd + h * w, from + (2l * h + 1l) * w, w)
                    }
                    for (h in range64(sp.kv_heads)) {
                        rmsnorm(k + h * w, k + h * w, ap.k_norm, w, sp.eps)
                    }
                    let c = ap.cosines + r * half
                    let s = ap.sines + r * half
                    rope_scaled_neox_tab_part(q, w, sp.rope, qd, c, s)
                    rope_scaled_neox_tab_part(k, w, sp.rope, kvd, c, s)
                }
            }
        }
    }
}

//! the floats of a stream's state of one deltanet, of the rows its convolution reaches back to, and of a place: every deltanet's of both
def private place_floats(s : Qwen35Shape; f : Qwen35File) : int64 => layers_of(f, true) * (state_floats(s) + history_floats(s))

def private scales_of(m : Qwen35MoeCpu; plane : int) : float const? => plane < 0 ? null : m->floats(plane)

def private lay_layers(var m : Qwen35MoeCpu) {
    let f & = unsafe(m.file)
    let gate = m.shape.value_heads * m.shape.dim
    m.table_in = m->plane(f.embed)
    m.table_out = m->plane(f.head)
    m.out_norm = m->floats(f.out_norm)
    m.layers |> reserve(length(f.layers))
    for (y in f.layers) {
        var l = CpuLayer(deltanet = y.deltanet, nth = y.nth, attn_norm = m->floats(y.attn_norm), ffn_norm = m->floats(y.ffn_norm))
        l.q = m->plane(y.q)
        l.k = m->plane(y.k)
        l.o = m->plane(y.o)
        l.gate = m->plane(y.gate)
        l.up = m->plane(y.up)
        l.down = m->plane(y.down)
        l.shared_gate = m->floats(y.shared_gate)
        l.experts = CpuExperts(experts = m.shape.experts, picked = m.shape.picked, router = m->floats(y.router), gate = m->plane(y.expert_gate),
            up = m->plane(y.expert_up), down = m->plane(y.expert_down), gate_scales = scales_of(m, y.expert_gate_scales),
            up_scales = scales_of(m, y.expert_up_scales), down_scales = scales_of(m, y.expert_down_scales))
        if (!y.deltanet) {
            l.v = m->plane(y.v)
            l.q_norm = m->floats(y.q_norm)
            l.k_norm = m->floats(y.k_norm)
        } elif (f.weights.planes[y.v].norm) {
            let both = m->floats(y.v)
            l.f32_decay = unsafe(both + (y.decay_first ? 0l : gate))
            l.f32_write = unsafe(both + (y.decay_first ? gate : 0l))
        } else {
            l.decay = m->plane(y.decay_first ? y.v : y.later)
            l.v = m->plane(y.decay_first ? y.later : y.v)
        }
        if (y.deltanet) {
            l.own = DnWeights(conv = m->floats(y.conv), a = m->floats(y.decay), dt = m->floats(y.decay_bias), norm = m->floats(y.out_norm))
        }
        m.layers |> push(l)
    }
}

def private lay_scratch(var m : Qwen35MoeCpu) {
    let c = m.shape
    var s & = unsafe(m.s)
    let qd = q_dim(c)
    let di = value_dim(c)
    var inscope normed, att, delta, hidden : array<CpuPlane>
    hidden |> reserve(length(m.layers))
    normed |> push(m.table_out)
    for (y in m.layers) {
        normed |> push_from([y.q, y.k, y.gate, y.up, y.experts.gate, y.experts.up])
        if (y.f32_write == null) {
            normed |> push(y.v)
        }
        if (y.deltanet && y.f32_write == null) {
            normed |> push(y.decay)
        }
        if (y.deltanet) {
            delta |> push(y.o)
        } else {
            att |> push(y.o)
        }
        hidden |> push(y.down)
    }
    s.rows_in <- cpu_rows(c.dim, WINDOW, normed)
    s.rows_att <- cpu_rows(qd, WINDOW, att)
    s.rows_delta <- cpu_rows(di, WINDOW, delta)
    s.rows_hidden <- cpu_rows(c.ffn, WINDOW, hidden)
    s.experts_room <- cpu_routed_room([for (y in m.layers); y.experts], WINDOW)
    s.shared_y |> reserve_resize(WINDOW * c.dim)
    s.cosines |> reserve_resize(WINDOW * c.rope / 2l)
    s.sines |> reserve_resize(WINDOW * c.rope / 2l)
    s.toks |> reserve_resize(WINDOW)
    s.x |> reserve_resize(WINDOW * c.dim)
    s.y |> reserve_resize(WINDOW * c.dim)
    s.normed |> reserve_resize(WINDOW * c.dim)
    s.qkv |> reserve_resize(WINDOW * max(2l * qd, conv_dim(c)))
    s.q |> reserve_resize(WINDOW * qd)
    s.k |> reserve_resize(WINDOW * kv_dim(c))
    s.v |> reserve_resize(WINDOW * kv_dim(c))
    s.z |> reserve_resize(WINDOW * max(qd, di))
    s.att |> reserve_resize(WINDOW * max(qd, di))
    s.conv |> reserve_resize(WINDOW * conv_dim(c))
    s.write |> reserve_resize(WINDOW * c.value_heads)
    s.decay |> reserve_resize(WINDOW * c.value_heads)
    s.gate_up |> reserve_resize(WINDOW * 2l * c.ffn)
    s.logits |> reserve_resize(STREAMS_A_PASS * c.vocab)
    s.taps |> reserve_resize(c.taps * conv_dim(c))
    s.chunks |> reserve_resize(c.value_heads * dn_chunk_room(c.state))
    s.head_sums |> reserve_resize(STREAMS_A_PASS * di)
    s.streams |> resize(STREAMS_A_PASS)
    s.states |> resize(STREAMS_A_PASS)
    s.marks |> reserve(STREAMS_A_PASS * KEEP_INSIDE)
    s.mark_rows |> reserve(KEEP_INSIDE)
    s.mark_states |> reserve(KEEP_INSIDE)
    s.fed |> reserve(STREAMS_A_PASS)
    m.segs |> reserve(STREAMS_A_PASS)
}

def private tower_mb(m : Qwen35MoeCpu) : string =>
    m.tower == null ? "" : "the tower {int64(file_bytes(m.tower.file.weights) >> 20ul)} beside {m.tower->room_bytes() >> 20l} taken for a picture, "

//! the memory plan, then the layers, the scratch, the K/V rows and the states under it; "" = done, else why the model is refused
def private settle(var m : Qwen35MoeCpu; how : LlmSettings) : string {
    if (!is_job_que_available() && !get_single_thread_()) return "the job threads are not up, and what a pass works in is sized by their number: load the model inside with_dasllama_jobque"
    let c = m.shape
    let kv = kept_as(how, default_kv_dtype_())
    m.attn = attention_of(c, kv)
    m.dn = DnShape(key_heads = c.key_heads, heads = c.value_heads, ds = c.state, back = c.taps - 1l, eps = c.eps)
    lay_layers(m)
    lay_scratch(m)
    let attentions = layers_of(m.file, false)
    let row = cpu_kv_bytes(m.attn, kv, 1l)
    let place = uint64(place_floats(c, m.file)) * 4ul
    let free = available_memory()
    if (free == 0ul && how.ctx <= 0l) return "this system does not say how much memory is free: name a context length"
    let room = free == 0ul ? 0xFFFFFFFFFFFFFFFFul : free / 4ul * 3ul          // the rest is the system's, and the programs' beside this one
    let image = file_bytes(m.file.weights)
    let tower_bytes = m.tower == null ? 0ul : file_bytes(m.tower.file.weights)         // what a picture is worked in is made already: it is not in `free`
    let once = uint64(int64(get_dispatch_slot_bound()) + c.rope) * 4ul        // a lane's scores, and the rope's row
    m.plan = plan_memory(
        MemCosts(max_ctx = c.max_ctx, token = 2ul * uint64(attentions * row), stream = place, checkpoint = place, gpu_fixed = image + tower_bytes, host_token = once),
        mem_ask(how),
        MemBox(gpu = room, host = room, one_memory = true))
    if (!empty(m.plan.why)) return m.plan.why
    let p = m.plan
    let there = free == 0ul ? "" : " of the {int64(free >> 20ul)} MB free"
    m.kv |> reserve_resize(2l * attentions)
    for (plane in m.kv) {
        plane |> reserve_resize((p.streams * p.ctx + p.extra_tokens) * row)
    }
    m.states |> reserve_resize(state_places(p) * place_floats(c, m.file))
    m.s.attn <- cpu_attn_room(m.attn, STREAMS_A_PASS, p.ctx)
    rope_rows(m.file, p.ctx, m.cosines, m.sines)
    to_log(LOG_INFO, "qwen35moe on cpu: {int64(p.gpu_bytes + p.host_bytes) >> 20l} MB{there}: weights {int64(image >> 20ul)}, {tower_mb(m)}{p.streams} streams of {p.ctx} tokens and {p.checkpoints} checkpoints, extra cache of {p.extra_tokens} tokens and {p.extra_checkpoints} states\n")
    return ""
}

//! the tower of the file the settings name; "" with none too
def private open_tower(var m : Qwen35MoeCpu; how : LlmSettings) : string {
    var inscope f <- open_tower_cpu(how, m.shape)
    return f.why if (!empty(f.why) || empty(f.path))
    let why = serve_tower(m.box, f)
    return why if (!empty(why))
    m.tower = new Qwen35TowerCpu(shape = f.shape, cap = cap_of(how))
    m.tower.file <- f
    m.tower->lay(m.box)
    return ""
}

def private named(formats : table<KqFmt>) : string {
    var inscope names <- [for (f in keys(formats)); "{f}"]
    names |> sort()
    return join(names, ", ")
}

def private slow_paths(m : Qwen35MoeCpu) : array<string> {
    var gaps : array<string>
    var apart, slow : table<KqFmt>
    for (y in m.layers) {
        for (w in [y.experts.gate, y.experts.up, y.experts.down]) {
            if (cpu_experts_slow(w)) {
                apart |> insert(w.fmt)
            }
        }
        for (w in [y.q, y.k, y.v, y.decay, y.o, y.gate, y.up, y.down, y.experts.gate, y.experts.up, y.experts.down]) {
            if (w.quants != null && cpu_plane_slow(w)) {
                slow |> insert(w.fmt)
            }
        }
    }
    if (!empty(m.box.slow)) {
        gaps |> push(m.box.slow)
    } elif (!empty(slow)) {
        gaps |> push("this box's fast kernels do not take weights in {named(slow)}: the plain ones multiply them")
    }
    if (!empty(apart)) {
        gaps |> push("no kernel for many rows of many experts at once in {named(apart)}: a prompt's go a row or an expert at a time")
    }
    if (m.attn.keys == KVDtype.nvfp4) {
        gaps |> push("a CPU has plain loops alone for keys and values in nvfp4: tq4 has fast kernels at the same size")
    }
    if (m.shape.drafts) {
        gaps |> push("the file's drafting head is left out: a stream gets one token a step")
    }
    return <- gaps
}

def private attention_of(c : Qwen35Shape; kv : KVDtype) : CpuAttn =>
    CpuAttn(heads = c.heads, kv_heads = c.kv_heads, width = c.head, scale = 1.0 / sqrt(float(c.head)), keys = kv, values = kv)

//! what keeps this driver from serving a file it can read
def private refuse_file(f : Qwen35File; how : LlmSettings) : string {
    if (!empty(f.why)) return f.why
    let s & = unsafe(f.shape)
    if (s.heads % s.kv_heads != 0l) return "{s.heads} heads over {s.kv_heads}"
    if (s.head % 32l != 0l) return "a head of {s.head} values: only multiples of 32 are served"
    if (s.state % 32l != 0l) return "deltanet states {s.state} wide: only multiples of 32 are served"
    if (s.taps < 2l || s.value_heads % s.key_heads != 0l) return "deltanets of {s.taps} taps and {s.value_heads} heads over {s.key_heads}"
    let kv = kept_as(how, default_kv_dtype_())
    if (!cpu_attn_serves(attention_of(s, kv))) return "heads of {s.head} values do not go into {kv} whole"
    return refuse_cpu_planes(f.weights)
}

//! ... and what this box's kernels cannot: an expert is multiplied on its own
def private refuse_experts(box : CpuBox; f : Qwen35File) : string {
    for (y in f.layers) {
        for (plane, rows in [y.expert_gate, y.expert_up, y.expert_down], [f.shape.expert_ffn, f.shape.expert_ffn, f.shape.dim]) {
            let why = cpu_experts_refused(box, f.weights.planes[plane].fmt, rows)
            return why if (!empty(why))
        }
    }
    return ""
}

def private image_kind : ImageKind => cpu_image_kind("qwen35moe", IMAGE_VERSION)

def refuses_qwen35moe_cpu(path : string; how : LlmSettings) : string {
    var inscope file <- open_split_moe(path, false)
    var why = refuse_file(file, how)
    why = empty(why) ? refuse_experts(profiled_cpu_box(), file) : why
    return why if (!empty(why))
    var inscope tower <- open_tower_cpu(how, file.shape)
    return tower.why
}

//! the images still to bake, or the model's where all of them stand
def qwen35moe_cpu_image(path : string; how : LlmSettings) : string {
    var inscope file <- open_split_moe(path, false)
    return "" if (!empty(file.why))
    let box = profiled_cpu_box()
    let own = image_path(path, image_kind())
    var inscope tower <- open_tower_cpu(how, file.shape)
    var missing : array<string>
    if (!cpu_image_stands(box, file.weights, path, image_kind())) {
        missing |> push(own)
    }
    if (empty(tower.why) && !tower_image_ready(box, tower)) {
        missing |> push(tower_image(tower))
    }
    return empty(missing) ? own : join(missing, ", ")
}

def qwen35moe_cpu_image_ready(path : string; how : LlmSettings) : bool {
    var inscope file <- open_split_moe(path, false)
    let box = profiled_cpu_box()
    return false if (!empty(file.why) || !cpu_image_stands(box, file.weights, path, image_kind()))
    var inscope tower <- open_tower_cpu(how, file.shape)
    return empty(tower.why) && tower_image_ready(box, tower)
}

def bake_qwen35moe_cpu(path : string; how : LlmSettings) : string {
    var inscope file <- open_split_moe(path, false)
    let why = refuse_file(file, how)
    return why if (!empty(why))
    var inscope tower <- open_tower_cpu(how, file.shape)
    return tower.why if (!empty(tower.why))
    let box = profiled_cpu_box()
    let refused = refuse_experts(box, file)
    return refused if (!empty(refused))
    if (!cpu_image_stands(box, file.weights, path, image_kind())) {
        let failed = bake_cpu_image(box, file.weights, path, image_kind())
        return failed if (!empty(failed))
    }
    return bake_tower(box, tower)
}

//! the file at `path` served from this box's CPU; null = `why` says what keeps it from it
def load_qwen35moe_cpu(path : string; how : LlmSettings; var why : string&) : Qwen35MoeCpu? {
    var file <- open_split_moe(path, true)
    why = refuse_file(file, how)
    let box = profiled_cpu_box()
    if (empty(why)) {
        why = refuse_experts(box, file)
    }
    if (empty(why)) {
        why = serve_cpu_image(box, file.weights, path, image_kind())
    }
    var m = new Qwen35MoeCpu(shape = file.shape, box = box)
    m.file <- file
    if (empty(why)) {
        why = open_tower(*m, how)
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
        log_slow_path("qwen35moe on cpu", what)
    }
    m.said = new Qwen35Text()
    m.said.said = unsafe(addr(m.file.words))
    m.book <- make_slots(m.plan, m.shape.vocab, false, OPENER)
    return m
}
