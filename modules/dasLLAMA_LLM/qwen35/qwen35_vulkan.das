options gen2
options _dasllama_internal = true

module qwen35_vulkan shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_common   // the box profile
require dasllama/dasllama_gpu_kernels_common
require dasllama/dasllama_gpu_kernels_discrete
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gpu_tier   // the layout of a landing
require dasllama/dasllama_gpu_rail   // RailBuf
require dasllama/dasllama_kqformat
require dasllama/dasllama_sampler
require dasllama/dasllama_vulkan_classes
require dasllama/dasllama_vulkan_common
require dasllama/dasllama_vulkan_mul
require dasllama/dasllama_vulkan_weight_image
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require dasllama_llm/dasllama_slots
require qwen35/qwen35_card
require qwen35/qwen35_file
require daslib/strings_boost
require math
require vulkan

//! Qwen3.5 on a Vulkan card. Every weight, every stream's K/V rows, deltanet states and checkpoints, and every scratch byte is on
//! the card and allocated at load. A pass is recorded into commands: a prompt's window as it comes, several streams side by side,
//! cut into a few commands so the card starts on the first layers while the host records the rest; a decode step once for each
//! shape of step, then sent again with its rows' tokens in the memory it reads. A state is stepped where it lies, so a stream has
//! one, and starts only where a state was left: after its last row, or at a checkpoint.

let private IMAGE = ImageKind(family = "qwen35", home = "vulkan", version = 1ul, slab = VUL_SLAB)   //!< the version goes up with the order the planes are taken in
let private LAYERS_MOST = 8l            //! the layers of one command of a window
let private FEW_ROWS = 32l              //! a window of no more rows multiplies as a step does: on KHR matrix cores a prompt's kernels cost as much for one row as for sixty-four
let private FEW_ROWS_NV = 8l            //! ... on the vendor's own they start cheaper
let private TILE_PIECES_MOST = 64l      //! the pieces the prompt's kernel walks a step's keys in, a head

//! the bits of the buffers beside the scratch
let private ROWS_BIT = 1u << 31u
let private STATES_BIT = 1u << 30u
let private FLOATS_BIT = 1u << 29u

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
    keys : RailBuf                      //! a window's alone: its k rows
    values : RailBuf                    //! ... its v rows
    z : RailBuf                         //! ... a deltanet's output gate
    conv : RailBuf                      //! ... its rows past their convolution
    att : VulX = VulX()                 //! what an attention's output weights read
    att_delta : VulX = VulX()           //! ... and a deltanet's
    gate : RailBuf
    up : RailBuf
    hidden : VulX = VulX()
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
    layers : array<LayerMuls>
    table_in : DevPlane
    table_out : VulMul = VulMul()
    out_norm : RailBuf
    weights : VulWeights = VulWeights()
    kv : array<uint64>                  //! a buffer for each attention's keys, then for each one's values: slot after slot, then the extra cache's rows
    states : uint64                     //! the slots' own states, in halves
    kept : array<uint64>                //! ... and their checkpoints' and the extra cache's, `kept_each` in a buffer
    kept_each : int64
    floats : uint64                     //! the deltanets' own numbers, a pass's two gates, then two images a place of the rows a convolution reaches back to
    floats_bytes : int64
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
    steps : table<int64; VkCommandBuffer>
    idle : array<VkCommandBuffer>
    spent : array<VkCommandBuffer>      //! sent, and not known to be done
    rehearsing : bool                   //! commands are recorded and not sent
    khr : bool                          //! a prompt's attention is on the KHR matrix cores, not on the vendor's own
    scan : Scan
    far_ok : bool                       //! there is a kernel for one row over many keys
    top_ok : bool                       //! ... and one that picks a row's largest logits out

    def override const info : LlmInfo =>
        LlmInfo(family = "qwen35", home = "vulkan", ctx = plan.ctx, max_streams = plan.streams, prefill_cap = WINDOW, prefill_joint = true, picks_top = top_ok, keeps_unclosed = true, shares_filed = true,
            dim = shape.dim, chunk = WINDOW, chunk_idle = WINDOW)
    def override const text : LlmText const? => said
    def override const stats : LlmStats => LlmStats(kv_bytes = int64(plan.streams_bytes + plan.extra_bytes), cache_pages = held_pages(book.extra), on_card = true,
        kept = "f16 rows and states, every stream's context and {plan.checkpoints} checkpoints, and {plan.extra_tokens} tokens and {plan.extra_checkpoints} states of extra cache set aside")
    def override const cached_len(prompt : array<int64>) : int64 => best_opening(book, prompt).rows
    def override const cache_list : array<CachedPrompt> => <- kept_prompts(book)
    def override cache_clear : CacheDropped => drop_kept(book)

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

    //! `bytes` from one place to another between two launches
    def carry(from, to : RailBuf; bytes : int64) {
        vhz_dep(s.raw, s.h, from.bit, to.bit, true)
        cmd_copy_range(s.raw, from.dev, from.off, to.dev, to.off, bytes)
    }

    def override begin(var ask : StreamAsk) : BeginAnswer {
        return BeginAnswer(state = BeginState.refused, why = "this model takes no image or audio") if (!empty(ask.spans))
        var inscope start <- begin_stream(book, ask)
        if (start.answer.state == BeginState.ok) {
            vk_as(k.own) $ {
                take_opening(start)
            }
        }
        return start.answer
    }

    //! What the slot had goes to the extra cache, then the opening's rows and the state after them into the slot; an empty opening
    //! starts from nothing. The copies are sent, not waited for: what reads them is sent behind them. Streams that end with none of
    //! their prompt read leave only such copies: past a stream's worth each, the next is waited for
    def take_opening(o : Start) {
        let in_place = o.from.rows != 0l && o.slot == o.from.slot && o.from.save < 0l
        return if (in_place && empty(o.away.rows) && empty(o.away.states))
        open_cmd()
        for (r in o.away.rows) {
            copy_rows(o.slot, r.slot_row, -1l, r.cache_row, r.rows)
        }
        for (m in o.away.states) {
            copy_state(state_place(plan, o.slot, m.save), state_place(plan, -1l, m.place))
        }
        cmd_full_barrier(s.raw)
        if (o.from.rows == 0l) {
            let place = state_at(o.slot)
            cmd_fill_zero(s.raw, place.dev, place.off, place.bytes)
            cmd_fill_zero(s.raw, floats, history(o.slot), int64(history_bytes(shape, file)))
        } elif (!in_place) {
            let stands = state_place(plan, o.from.slot, o.from.save)
            for (r in o.back) {
                copy_rows(-1l, r.cache_row, o.slot, r.slot_row, r.rows)
            }
            if (o.from.slot >= 0l && o.slot != o.from.slot) {
                copy_rows(o.from.slot, 0l, o.slot, 0l, o.from.rows)
            }
            if (o.save >= 0l) {
                copy_state(stands, state_place(plan, o.slot, o.save))
                cmd_full_barrier(s.raw)
            }
            copy_state(stands, o.slot)
        }
        let full = long_length(spent) >= plan.streams
        send_cmd(full)
        if (full) {
            await_card()
        }
    }

    def const state_at(place : int64) : RailBuf {
        let bytes = int64(state_bytes(shape, file))
        return RailBuf(dev = states, bytes = bytes, bit = STATES_BIT, off = place * bytes) if (place < plan.streams)
        let nth = place - plan.streams
        return RailBuf(dev = kept[nth / kept_each], bytes = bytes, bit = STATES_BIT, off = nth % kept_each * bytes)
    }

    //! the copy alone: what is ahead of it and behind it is the caller's to part
    def copy_state(from, to : int64) {
        return if (from == to)
        let a = state_at(from)
        let b = state_at(to)
        cmd_copy_range(s.raw, a.dev, a.off, b.dev, b.off, a.bytes)
        cmd_copy_range(s.raw, floats, history(from), floats, history(to), int64(history_bytes(shape, file)))
        image[to] = image[from]
    }

    //! `rows` rows of every attention layer from one slot to another; slot -1 is the extra cache
    def copy_rows(from, from_row, to, to_row, rows : int64) {
        let bytes = int64(row_bytes(shape))
        for (buf in kv) {
            cmd_copy_range(s.raw, buf, row_of(from, from_row) * bytes, buf, row_of(to, to_row) * bytes, rows * bytes)
        }
    }

    //! row `row` of a slot, in every K/V buffer
    def const row_of(slot, row : int64) : int64 => (slot < 0l ? plan.streams : slot) * plan.ctx + row

    //! the streams' rows of attention `nth`: their keys, or their values
    def const keys_of(nth : int64) : RailBuf => RailBuf(dev = kv[nth], bytes = plan.streams * plan.ctx * int64(row_bytes(shape)), bit = ROWS_BIT)
    def const values_of(nth : int64) : RailBuf => keys_of(layers_of(file, false) + nth)

    //! where a slot's rows start there, in values
    def const region(slot : int64) : uint => uint(row_of(slot, 0l) * kv_dim(shape))

    //! the streams' states of deltanet `nth`, each `state_bytes` past the one ahead
    def const states_of(nth : int64) : RailBuf {
        let ahead = nth * int64(layer_state_bytes(shape))
        return RailBuf(dev = states, bytes = plan.streams * int64(state_bytes(shape, file)) - ahead, bit = STATES_BIT, off = ahead)
    }

    def const all_floats : RailBuf => RailBuf(dev = floats, bytes = floats_bytes, bit = FLOATS_BIT)

    //! the byte of `floats` a place's history starts at
    def const history(place : int64) : int64 => history_start(shape, file) * 4l + place * int64(history_bytes(shape, file))

    def const plane(i : int) : DevPlane => vul_plane_at(file.weights, weights, i)
    def const norm(i : int) : RailBuf => vul_norm_at(file.weights, weights, i)

    def override end(id : int64; how : StreamEnd) : void {
        end_stream(book, id, how)
    }

    def override drop_all : void {
        end_all(book)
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

    //! a deltanet's decay and write gates off its normed rows, into `floats`
    def gates(l : int64; p : PassSpans; run : MulRun) {
        let y & = unsafe(layers[l])
        let nvh = uint(shape.value_heads)
        let first = y.decay_first ? DECAY_AT : WRITE_AT
        let second = y.decay_first ? WRITE_AT : DECAY_AT
        if (y.f32_gates.dev == 0ul) {
            let bytes = (WINDOW + WINDOW_PAD) * shape.value_heads * 4l      // one place whatever the rows: a set is made once
            run_mul(s, k, y.gates, run, p.normed_delta, [VulY(at = rows_at(all_floats(), int64(DECAY_AT) * 4l, bytes, 1l), stride = shape.value_heads),
                VulY(at = rows_at(all_floats(), int64(WRITE_AT) * 4l, bytes, 1l), stride = shape.value_heads)], muls)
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
                let save = feed_prompt(st, n, a.keep_at)
                segs |> push(Segment(slot = slot, row0 = used, rows = n, start = start, ends = start + n == long_length(st.ask.prompt), save = save))
                left -= n
                used += n
                if (used == WINDOW || n == most || long_length(segs) == SEGMENTS) {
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
        for (g in segs) {
            let prompt & = unsafe(book.slots[g.slot].ask.prompt)
            unsafe {
                var toks = reinterpret<uint?>(desk_in.mapped) + g.row0
                for (j in range64(g.rows)) {
                    toks[j] = uint(prompt[g.start + j])
                }
                memcpy(reinterpret<uint8?>(desk_in.mapped) + (WINDOW + g.row0 * shape.rope) * 4l, addr(cossin[g.start * shape.rope]), g.rows * shape.rope * 4l)
            }
        }
        vk_as(k.own) $ {
            window_launches(run_of(rows))
        }
        await_card()
        var row = 0l
        for (g in segs) {
            if (g.ends) {
                keep_logits(book.slots[g.slot], row++)
            }
        }
    }

    //! the desk's `bytes` from byte `at`, for a copy
    def const desk(at, bytes : int64) : RailBuf => RailBuf(dev = desk_in.buf, bytes = bytes, off = at)

    //! how a window of `rows` rows multiplies
    def const run_of(rows : int64) : MulRun => rows <= (khr ? FEW_ROWS : FEW_ROWS_NV) ? step_rows(rows) : window_rows(rows)

    def window_launches(run : MulRun) {
        open_cmd()
        carry(desk(0l, run.rows * 4l), w.ids, run.rows * 4l)
        carry(desk(WINDOW * 4l, run.rows * shape.rope * 4l), w.cossin, run.rows * shape.rope * 4l)
        table_rows(s, k, table_in.fmt, plane_seats(weights, table_in), w.ids, w.x, run.rows, shape.dim)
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
                window_qkv(l, run)
                let forms = mul_forms(layers[l].out, run)
                let half = forms == VulForms.half
                for (g in segs) {
                    window_attend(l, g, half)
                }
                if (!half) {
                    convert_rows(s, w.att, forms, q_dim(shape), run)
                }
            }
            rest(l, w, run, layers[l + 1l].attn_norm, forms_in(l + 1l, run), rows_for(l + 1l, w))
        }
        window_qkv(last, run)
        cmd_full_barrier(s.raw)
        for (g in segs) {
            continue if (rehearsing)
            image[g.slot] ^= 1l
            if (g.save >= 0l) {
                copy_state(g.slot, state_place(plan, g.slot, g.save))
            }
        }
        cmd_full_barrier(s.raw)
        window_last(last)
        send_cmd(true)
    }

    //! layer `l`'s Q, K and V rows normed and roped, K and V into their streams' planes
    def window_qkv(l : int64; run : MulRun) {
        let y & = unsafe(layers[l])
        let kvd = kv_dim(shape)
        run_mul(s, k, y.ins, run, w.normed, [VulY(at = w.rows_in, stride = 2l * q_dim(shape)), VulY(at = w.keys, stride = kvd), VulY(at = w.values, stride = kvd)], muls)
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

    //! the rows of `g` over the keys their stream has, under their gates, to `w.att` as halves or as floats
    def window_attend(l : int64; g : Segment; half : bool) {
        let y & = unsafe(layers[l])
        let qd = uint(q_dim(shape))
        var pc = FaArgs(rows = uint(g.rows), w0 = uint(g.start), qd = qd, kvd = uint(kv_dim(shape)), kv_mul = uint(shape.heads / shape.kv_heads), kvbase = region(g.slot),
            scale = 1.0 / sqrt(float(HEAD)), qstride = uint(2l * q_dim(shape)), qhs = uint(2l * HEAD), row0 = uint(g.row0))
        let wide = !khr && fa_stamp_wide(khr, HEAD, false, pc)
        var at = fa_stamp_seat(khr, fixed_array(w.rows_in, keys_of(y.nth), values_of(y.nth), half ? w.att.half : w.att.floats))
        fa_stamp_enc(khr, HEAD, true, false, false, half, s.raw, s.h, at, pc, fa_stamp_wgs(khr, shape.heads, g.rows, wide), false, wide)
    }

    //! deltanet `l` over a window: each segment's rows take its stream's state on from row to row, the gated rows go to `w.att_delta`
    def window_deltanet(l : int64; run : MulRun) {
        let y & = unsafe(layers[l])
        let cd = conv_dim(shape)
        let di = value_dim(shape)
        let taps = shape.taps - 1l
        let kd = uint(shape.key_heads * STATE)
        run_mul(s, k, y.ins, run, w.normed_delta, [VulY(at = w.rows_in, stride = cd), VulY(at = w.z, stride = di)], muls)
        gates(l, w, run)
        var conv_at = seat_dn_conv_cls(fixed_array(w.rows_in, w.conv, all_floats()))
        for (g in segs) {
            var pc = GkDnConvArgs(npos = uint(g.rows), cd = uint(cd), kd = kd, ds = uint(STATE), dconv = uint(shape.taps), hist_mode = 1u, taps_off = y.own.taps,
                hist_off = history_float(shape, file, g.slot, y.nth, image[g.slot]), eps = shape.eps, qscale = 1.0 / sqrt(float(STATE)), row0 = uint(g.row0))
            enc_dn_conv_cls(s.raw, s.h, conv_at, pc, dn_conv_wgs(cd, g.rows))
        }
        let state = states_of(y.nth)
        for (g in segs) {
            launch_scan(fixed_array(w.conv, state, all_floats(), w.att_delta.floats, all_floats(), state),
                DnScanArgs(npos = uint(g.rows), cd = uint(cd), kd = kd, nvh = uint(shape.value_heads), nkh = uint(shape.key_heads), ds = uint(STATE), beta_off = WRITE_AT,
                    g_off = DECAY_AT, a_off = y.own.decay, dt_off = y.own.bias, di = uint(di), region_state_base = uint(uint64(g.slot) * state_bytes(shape, file) / 2ul),
                    row0 = uint(g.row0)))
        }
        var gate_at = seat_dn_scan_p3_cls(fixed_array(w.z, w.att_delta.floats, all_floats()))
        var gate_pc = GkDnGateArgs(nvh = uint(shape.value_heads), di = uint(di), ds = uint(STATE), wnorm_off = y.own.out_norm, eps = shape.eps)
        enc_dn_scan_p3_cls(s.raw, s.h, gate_at, gate_pc, run.rows)
        var tail_at = seat_dn_tail_cls(fixed_array(w.rows_in, all_floats()))
        for (g in segs) {
            var pc = DnTailArgs(cd = uint(cd), taps = uint(taps), row0 = uint(g.row0 + max(g.rows - taps, 0l)), hist_off = history_float(shape, file, g.slot, y.nth, 1l - image[g.slot]),
                old_rows = uint(max(taps - g.rows, 0l)), old_off = history_float(shape, file, g.slot, y.nth, image[g.slot]))
            enc_dn_tail_cls(s.raw, s.h, tail_at, pc, (cd * taps + 255l) / 256l)
        }
        convert_rows(s, w.att_delta, mul_forms(y.out, run), di, run)
    }

    def launch_scan(at : RailBuf const[6]; args : DnScanArgs) {
        var pc = args
        if (scan == Scan.chunks) {
            var bound = seat_dn_scan_chunk_st16_cls(at)
            enc_dn_scan_chunk_st16_cls(s.raw, s.h, bound, pc, dn_scan_chunk_wgs(shape.value_heads, STATE, DN_CHUNK_VS))
        } elif (scan == Scan.lanes) {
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
        var ends = 0l
        for (g in segs) {
            continue if (!g.ends)
            let row = g.row0 + g.rows - 1l
            window_attend(l, Segment(slot = g.slot, row0 = row, rows = 1l, start = g.start + g.rows - 1l), false)
            carry(rows_at(w.att.floats, row, 1l, qd * 4l), rows_at(d.att.floats, ends, 1l, qd * 4l), qd * 4l)
            carry(rows_at(w.x, row, 1l, shape.dim * 4l), rows_at(d.x, ends, 1l, shape.dim * 4l), shape.dim * 4l)
            ends++
        }
        if (ends > 0l) {
            let run = step_rows(ends)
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
        host_buf_read(desk_out, unsafe(addr<void?>(st.s.logits[0])), shape.vocab * 4l, (STEP_ROWS + row * shape.vocab) * 4l)
    }

    def step(asks : array<DecodeAsk>; fed : array<int64>; var out : array<DecodeAnswer>) {
        var keys = 0l
        var draws : Draws
        for (i, r in fed, count()) {
            let slot = held(book, asks[i].id)
            var st & = unsafe(book.slots[slot])
            let at = long_length(st.rows)
            row_in(int64(r), slot, at, asks[i].feed)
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
        let top = top_landing(long_length(fed))
        for (i, r in fed, count()) {
            let slot = held(book, asks[i].id)
            var st & = unsafe(book.slots[slot])
            image[slot] ^= 1l
            feed_token(st, asks[i].feed)
            let from = draws_from(st, top_ok)
            if (from.best) {
                out[i].toks |> push(int64(picks[r]))
            } elif (!from.top || !answer_top(st, top, int64(r), out[i])) {
                if (!draws.row) {
                    late_row(int64(r))
                }
                keep_logits(st, int64(r))
                answer(st, out[i])
            }
        }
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
        if (rows == 1l && far_ok && keys > RD_WIDE_POS) {
            return KeyPieces(count = fa_dec_pieces(2l * int64(g_gpu.attn_wave), fa_dec_groups(shape.kv_heads, 1l, kv_mul), TILE_PIECES_MOST), tile = true)
        }
        // the rows' pieces together stay within one wave of the card's cores
        let groups = da_attn_row_wgs(shape.heads, kv_mul, 1l)
        let wave = int64(g_gpu.attn_wave)
        let most = clamp(wave / (groups * rows), 1l, da_nsplit(groups, wave))
        return KeyPieces(count = min(most, keys <= RD_UNSPLIT_POS ? 1l : (rows > 1l || keys <= RD_WIDE_POS) ? RD_SPLIT_PIECES : RD_SPLIT_WIDE_PIECES))
    }

    //! row `r` of the step feeds `tok` to slot `slot` at position `at`
    def row_in(r, slot, at, tok : int64) {
        unsafe {
            var row = reinterpret<TokMeta?>(desk_in.mapped) + r
            *row = TokMeta(pos = uint(at), cnt = uint(at + 1l), parity = uint(image[slot]), mirbase = region(slot), dnslot = uint(slot * layers_of(file, true)))
            var words = reinterpret<uint?>(desk_in.mapped)
            words[STEP_ROWS * TOK_WORDS + r] = uint(tok)
            memcpy(addr(words[STEP_ROWS * (TOK_WORDS + 1l) + r * shape.rope]), addr(cossin[at * shape.rope]), shape.rope * 4l)
        }
    }

    //! the command of a step like it, recorded the first time
    def step_cmd(run : MulRun; draws : Draws; pieces : KeyPieces) : VkCommandBuffer {
        let key = step_key(run, draws, pieces)
        if (!key_exists(steps, key)) {
            s.raw = alloc_transient_cmd()
            s.h = cmd_open(s.raw, false)
            cmd_full_barrier(s.raw)
            vk_as(k.own) $ {
                step_launches(run, draws, pieces)
            }
            cmd_close(s.raw)
            panic("qwen35 on vulkan: the card has no kernel for {gone_kernels()}") if (!rehearsing && !empty(s.gone))
            steps |> insert(key, s.raw)
        }
        return steps[key]
    }

    def step_launches(run : MulRun; draws : Draws; pieces : KeyPieces) {
        carry(desk(0l, run.rows * TOK_META_BYTES), e.tok, run.rows * TOK_META_BYTES)
        carry(desk(STEP_ROWS * TOK_META_BYTES, run.rows * 4l), d.ids, run.rows * 4l)
        carry(desk(STEP_ROWS * (TOK_WORDS + 1l) * 4l, run.rows * shape.rope * 4l), d.cossin, run.rows * shape.rope * 4l)
        table_rows(s, k, table_in.fmt, plane_seats(weights, table_in), d.ids, d.x, run.rows, shape.dim)
        norm_rows(s, d.x, VUL_NONE, layers[0].attn_norm, shape.dim, run, shape.eps, forms_in(0l, run), rows_for(0l, d))
        for (l in range64(shape.layers)) {
            if (layers[l].deltanet) {
                step_deltanet(l, run)
            } else {
                step_attention(l, run, pieces)
            }
            if (l + 1l < shape.layers) {
                rest(l, d, run, layers[l + 1l].attn_norm, forms_in(l + 1l, run), rows_for(l + 1l, d))
            } else {
                rest(l, d, run, out_norm, mul_forms(table_out, run), d.normed)
            }
        }
        step_head(run, draws)
    }

    //! a row of each stream through deltanet `l`, its state stepped where it lies, the gated row into `d.att_delta`
    def step_deltanet(l : int64; run : MulRun) {
        let y & = unsafe(layers[l])
        let cd = conv_dim(shape)
        let di = value_dim(shape)
        run_mul(s, k, y.ins, run, d.normed_delta, [VulY(at = d.rows_in, stride = cd + di), VulY(at = d.rows_in, from = cd, stride = cd + di)], muls)
        gates(l, d, run)
        let forms = mul_forms(y.out, run)
        let whole = forms == VulForms.q8           // the step writes these rows itself
        let to = d.att_delta
        var at = seat_dn_step_st16_cls(fixed_array(d.rows_in, states_of(y.nth), all_floats(), whole ? to.q8_scales : to.floats, whole ? to.q8 : to.floats, e.tok, to.floats))
        var pc = DnStepArgs(cd = uint(cd), kd = uint(shape.key_heads * STATE), nkh = uint(shape.key_heads), ds = uint(STATE), dconv = uint(shape.taps), beta_off = WRITE_AT, g_off = DECAY_AT,
            taps_off = y.own.taps, wnorm_off = y.own.out_norm, a_off = y.own.decay, dt_off = y.own.bias, hist_off = history_float(shape, file, 0l, y.nth, 0l), eps = shape.eps,
            qscale = 1.0 / sqrt(float(STATE)), out_f32 = whole ? 0u : 1u, beta_row_stride = uint(shape.value_heads))
        enc_dn_step_st16_cls(s.raw, s.h, at, pc, shape.value_heads * run.rows)
        if (!whole) {
            convert_rows(s, to, forms, di, run)
        }
    }

    //! a row of each stream through attention `l`: its K and V rows into the stream's planes, its Q over all the keys there, in `pieces`
    def step_attention(l : int64; run : MulRun; pieces : KeyPieces) {
        let y & = unsafe(layers[l])
        let qd = q_dim(shape)
        let kvd = kv_dim(shape)
        let kv_mul = shape.heads / shape.kv_heads
        let row = 2l * qd + 2l * kvd
        let keys = keys_of(y.nth)
        let values = values_of(y.nth)
        run_mul(s, k, y.ins, run, d.normed, [VulY(at = d.rows_in, stride = row), VulY(at = d.rows_in, from = 2l * qd, stride = row), VulY(at = d.rows_in, from = 2l * qd + kvd, stride = row)], muls)
        var rope_at = seat_qkn_rope_f16_cls(fixed_array(d.rows_in, d.rows_in, keys, values, d.cossin, y.head_norms, e.tok, all_floats(), d.rows_in))
        var rope_pc = rope_args(shape, y.q_norm, y.k_norm, row, row)
        rope_pc.kbase = uint(2l * qd)
        rope_pc.vbase = uint(2l * qd + kvd)
        enc_qkn_rope_f16_cls(s.raw, s.h, rope_at, rope_pc, (shape.heads + shape.kv_heads) * run.rows)
        let forms = mul_forms(y.out, run)
        let q8k = forms == VulForms.q8k
        let whole = q8k || forms == VulForms.q8    // the attention writes these rows itself
        var groups = da_attn_row_wgs(shape.heads, kv_mul, pieces.count)
        var pc = DaAttnArgs(kvd = uint(kvd), hs = uint(HEAD), kv_mul = uint(kv_mul), scale = 1.0 / sqrt(float(HEAD)), qstride = uint(2l * HEAD), gated = 1u, nsplit = uint(pieces.count),
            rqk = !whole ? DA_RQ_NONE : q8k ? DA_RQ_Q8K : DA_RQ_Q8, rowwg = uint(groups), qrow = uint(row), cntoff = uint(part_floats(shape, TILE_PIECES_MOST)))
        if (pieces.tile) {              // the tile leaves each piece's sums: the row form then only adds them up
            var far = FaArgs(rows = uint(run.rows), qd = uint(qd), kvd = uint(kvd), kv_mul = uint(kv_mul), scale = pc.scale, qstride = uint(row), qhs = uint(2l * HEAD),
                nsplit = uint(pieces.count))
            var tile_at = seat_fa_khr_dec_cls(fixed_array(d.rows_in, keys, values, e.parts, e.tok))
            enc_fa_khr_dec_h256_cls(s.raw, s.h, tile_at, far, fa_dec_groups(shape.kv_heads, run.rows, kv_mul) * pieces.count)
            groups = da_attn_comb_wgs(shape.heads)
            pc.nsplit = da_attn_comb_pieces(pieces.count)
            pc.rowwg = uint(groups)
            pc.comb = 1u
        }
        var at = seat_da_attn_f16_cls(fixed_array(d.rows_in, keys, values, d.att.floats, e.tok, e.parts, !whole ? d.att.floats : q8k ? d.att.q8k : d.att.q8,
            !whole ? d.att.floats : q8k ? d.att.q8k_scales : d.att.q8_scales))
        if (da_slab_is_g2(kv_mul)) {
            enc_da_attn_f16_g2_cls(s.raw, s.h, at, pc, groups * run.rows)
        } else {
            enc_da_attn_f16_cls(s.raw, s.h, at, pc, groups * run.rows)
        }
        if (!whole) {
            convert_rows(s, d.att, forms, qd, run)
        }
    }

    //! the logits of the rows in `d.normed`, and to the host what the rows' tokens are drawn from
    def step_head(run : MulRun; draws : Draws) {
        run_mul(s, k, table_out, run, d.normed, [VulY(at = e.logits, stride = shape.vocab)], muls)
        if (draws.best) {
            var pc = ArgmaxArgs(vocab = uint(shape.vocab))
            var part_at = seat_cls_argmax_part(fixed_array(e.logits, e.slice_max, e.slice_id))
            enc_cls_argmax_part(s.raw, s.h, part_at, pc, run.rows * int64(CLS_ARGMAX_CHUNKS))
            var fin_at = seat_cls_argmax_fin(fixed_array(e.slice_max, e.slice_id, e.pick))
            enc_cls_argmax_fin(s.raw, s.h, fin_at, pc, run.rows)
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

    //! the weights and the commands go here, and with the kit whatever else the model had on the card
    def finalize {
        if (k.own != null) {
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
            }
        }
        delete kv
        delete kept
        delete k
        delete file
        delete book
        delete layers
        delete table_out
        delete image
        delete cossin
        delete segs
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
    var norms, norms_delta, outs, outs_delta, downs : VulForms
    for (run in [most, most.step ? most : step_rows(FEW_ROWS)]) {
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
    p.gate = take_floats(b, n, s.ffn)
    p.up = take_floats(b, n, s.ffn)
    p.hidden = take_x(b, n, s.ffn, downs)
    return p
}

def private lay_step(var b : VulBump; s : Qwen35Shape) : StepSpans {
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
    return e
}

def private each_mul(m : Qwen35Vulkan; blk : block<(what : VulMul) : void>) {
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

//! the scratch's bytes, or the spans themselves once `b` has a buffer
def private lay_scratch(var m : Qwen35Vulkan; var b : VulBump) {
    m.w = lay_pass(b, m, window_rows(WINDOW))
    m.d = lay_pass(b, m, step_rows(STEP_ROWS))
    m.e = lay_step(b, m.shape)
    var most = 0l
    each_mul(m) $(what) {
        most = max(most, mul_scratch(m.k, what))
    }
    m.muls = take(b, most)
}

//! the multiplies of the file's planes, and where a deltanet's own numbers go
def private lay_layers(var m : Qwen35Vulkan) {
    let f & = unsafe(m.file)
    let s & = unsafe(m.shape)
    let w & = unsafe(m.weights)
    m.table_in = m->plane(f.embed)
    m.table_out <- vul_mul(m.k, w, [m->plane(f.head)])
    m.out_norm = m->norm(f.out_norm)
    m.layers |> reserve(length(f.layers))
    for (y in f.layers) {
        var l = LayerMuls(deltanet = y.deltanet, nth = y.nth, attn_norm = m->norm(y.attn_norm), ffn_norm = m->norm(y.ffn_norm), decay_first = y.decay_first)
        l.out <- vul_mul(m.k, w, [m->plane(y.o)])
        l.gated <- vul_mul(m.k, w, [m->plane(y.gate), m->plane(y.up)])
        l.down <- vul_mul(m.k, w, [m->plane(y.down)])
        if (y.deltanet) {
            l.ins <- vul_mul(m.k, w, [m->plane(y.q), m->plane(y.k)])
            if (f.weights.planes[y.v].norm) {
                l.f32_gates = m->norm(y.v)
            } else {
                l.gates <- vul_mul(m.k, w, [m->plane(y.decay_first ? y.v : y.later), m->plane(y.decay_first ? y.later : y.v)])
            }
            l.own = delta_numbers(s, y.nth)
        } else {
            l.ins <- vul_mul(m.k, w, [m->plane(y.q), m->plane(y.k), m->plane(y.v)])
            let q = m->norm(y.q_norm)
            let k = m->norm(y.k_norm)
            let first = min(q.off, k.off)
            l.head_norms = RailBuf(dev = q.dev, bytes = max(q.off + q.bytes, k.off + k.bytes) - first, off = first)
            l.q_norm = uint((q.off - first) / 4l)
            l.k_norm = uint((k.off - first) / 4l)
        }
        m.layers |> emplace(l)
    }
}

//! the deltanets' own numbers to where their kernels read them, and the attention's counters at zero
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
    m->send_cmd(true)
    m->await_card()
}

//! every kernel the driver launches itself, "" = the card took them all
def private missing_kernels(var m : Qwen35Vulkan) : string {
    var inscope gone : array<string>
    let kv_mul = m.shape.heads / m.shape.kv_heads
    m.khr = !cm2_fa_on()
    m.scan = (vk_dn_chunk_wanted() && ensure_dn_scan_chunk_st16_cls()) ? Scan.chunks : (khr_kq_tile_on() && ensure_dn_scan32_st16_cls()) ? Scan.lanes : Scan.rows
    m.far_ok = khr_kq_tile_on() && ensure_fa_khr_dec_h256_cls()
    m.top_ok = g_gpu.max_wg_invocations >= int64(CLS_SELECT_WG) && ensure_cls_select()
    for (what, there in ["a prompt's attention", "the rope", "a step's attention", "a deltanet's convolution", "its window", "its gate", "its tail", "its step", "its float gates", "the best token"],
        [m.khr ? khr_kq_tile_on() && fa_stamp_pair_ensure(true, HEAD, true, false, false, true) : fa_stamp_pair_ensure(false, HEAD, true, false, false, true) && fa_stamp_wide_ensure(true, true),
            ensure_qkn_rope_f16_cls(), da_slab_is_g2(kv_mul) ? ensure_da_attn_f16_g2_cls() : ensure_da_attn_f16_cls(), ensure_dn_conv_cls(), m.scan != Scan.rows || ensure_dn_scan_st16_cls(),
            ensure_dn_scan_p3_cls(), ensure_dn_tail_cls(), ensure_dn_step_st16_cls(), ensure_dn_ba_cls() && ensure_router_gemv_cls(), ensure_cls_argmax_part() && ensure_cls_argmax_fin()]) {
        if (!there) {
            gone |> push(what)
        }
    }
    return empty(gone) ? "" : "the card takes no kernel for {join(gone, ", ")}"
}

//! A pass of every kind recorded and not sent: every kernel gets made, and every shape of step is left recorded.
//! "" = the card took them all
def private rehearse(var m : Qwen35Vulkan) : string {
    m.rehearsing = true
    m.segs |> reserve(SEGMENTS)
    for (rows in [1l, 32l, 256l, WINDOW]) {
        m.segs |> clear()
        m.segs |> push(Segment(rows = rows, ends = true))
        m->window_launches(m->run_of(rows))
        m->await_card()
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
    m.rehearsing = false
    // a command each for the streams that begin together and one that finds them unread, on top of a window's
    let most = long_length(m.idle) + m.plan.streams + 1l
    m.spent |> reserve(most)
    m.idle |> reserve(most)
    while (long_length(m.idle) < most) {
        m.idle |> push(alloc_transient_cmd())
    }
    return empty(m.s.gone) ? "" : "the card takes no kernel for {m->gone_kernels()}"
}

//! the buffers a stream's rows, states and histories lie in; "" = the card gave them
def private take_streams(var m : Qwen35Vulkan) : string {
    let s & = unsafe(m.shape)
    let p & = unsafe(m.plan)
    let places = state_places(p)
    let rows = p.streams * p.ctx * int64(row_bytes(s))
    let state = int64(state_bytes(s, m.file))
    m.floats_bytes = history_start(s, m.file) * 4l + places * int64(history_bytes(s, m.file))
    for (what, bytes in ["a layer's keys", "the streams' states", "the convolutions' rows"], [rows, p.streams * state, m.floats_bytes]) {
        if (!vk_range_ok(bytes)) return "{what} are {bytes >> 20l} MB and the card's kernels reach {vk_max_storage_range() >> 20l}: a shorter context or fewer streams fit"
    }
    m.image |> resize(places)
    m.kv <- [for (_i in range64(2l * layers_of(m.file, false))); make_device_buf(rows + p.extra_tokens * int64(row_bytes(s)), [soft = true])]
    m.states = make_device_buf(p.streams * state, [soft = true])
    m.kept_each = max(int64(VUL_SLAB) / state, 1l)
    let kept = places - p.streams
    m.kept <- [for (i in range64((kept + m.kept_each - 1l) / m.kept_each)); make_device_buf(min(kept - i * m.kept_each, m.kept_each) * state, [soft = true])]
    m.floats = make_device_buf(m.floats_bytes, [soft = true])
    return has_value(m.kv, 0ul) || has_value(m.kept, 0ul) || m.states == 0ul || m.floats == 0ul ? "the card refused the {int64(p.gpu_bytes >> 20ul)} MB of the plan" : ""
}

//! everything there is to allocate, and the weights onto the card
def private settle(var m : Qwen35Vulkan; how : LlmSettings) : string {
    var why = refuse_norm(m.shape.dim)
    if (!empty(why)) return why
    why = missing_kernels(m)
    if (!empty(why)) return why
    let free = vul_plan_room()
    let image = dev_image_bytes(m.file.weights)
    if (image < free) {
        m.weights <- vul_image_room(m.file.weights, IMAGE)
    }
    if (empty(m.weights.bufs)) return "the weights take {int64(image >> 20ul)} MB, and the card has {int64(free >> 20ul)} MB to give"
    lay_layers(m)
    each_mul(m) $(what) {
        why = empty(why) ? refuse_mul(m.k, what, FEW_ROWS) : why
    }
    why = empty(why) ? refuse_table(m.table_in.fmt, plane_seats(m.weights, m.table_in)) : why
    if (!empty(why)) return why
    var counted = VulBump()
    lay_scratch(m, counted)
    m.plan = plan_card(m.file, how, free, image + uint64(counted.bytes) + uint64(history_start(m.shape, m.file)) * 4ul)
    if (!empty(m.plan.why)) return m.plan.why
    why = take_streams(m)
    if (!empty(why)) return why
    m.scratch = make_device_buf(counted.bytes, [soft = true])
    m.desk_in = make_host_buf(desk_in_bytes(m.shape), false, [soft = true])
    m.desk_out = make_host_buf(desk_out_bytes(m.shape), false, [cached = true, soft = true])
    if (m.scratch == 0ul || m.desk_in.buf == 0ul || m.desk_out.buf == 0ul) return "the card refused the {counted.bytes >> 20l} MB of a pass's scratch"
    var b = VulBump(dev = m.scratch)
    lay_scratch(m, b)
    why = land_vul_kit(m.k)
    if (!empty(why)) return why
    to_log(LOG_INFO, "qwen35 on vulkan: {int64(m.plan.gpu_bytes >> 20ul)} MB of the {int64(free >> 20ul)} MB there are: weights {int64(image >> 20ul)}, scratch {counted.bytes >> 20l}, {m.plan.streams} streams of {m.plan.ctx} tokens and {m.plan.checkpoints} checkpoints, extra cache of {m.plan.extra_tokens} tokens and {m.plan.extra_checkpoints} states\n")
    why = rehearse(m)
    if (!empty(why)) return why
    land_vul_image(m.file.weights, m.weights)
    put_numbers(m)
    return ""
}

def private slow_paths(m : Qwen35Vulkan) : array<string> {
    var gaps <- missing_lines(m.s)
    if (m.scan != Scan.chunks) {
        gaps |> push("no kernel for sixteen rows of a prompt through a deltanet at once: they go one at a time")
    }
    if (!m.far_ok) {
        gaps |> push("no kernel for one stream's step over many keys: the one for few keys walks them")
    }
    if (!m.top_ok) {
        gaps |> push("no kernel for a sampled row's largest logits: the host reads whole rows")
    }
    if (m.shape.drafts) {
        gaps |> push("the file's drafting head is left out: a stream gets one token a step")
    }
    return <- gaps
}

def refuses_qwen35_vulkan(path : string) : string {
    var inscope file <- open_qwen35(path, false)
    return refuse_qwen35_card(file, "Vulkan")
}

def qwen35_vulkan_image(path : string) : string => image_path(path, IMAGE)

def qwen35_vulkan_image_ready(path : string) : bool {
    var inscope file <- open_split(path, false)
    return empty(file.why) && dev_image_stands(file.weights, path, IMAGE)
}

def bake_qwen35_vulkan(path : string) : string {
    var inscope file <- open_split(path, false)
    let why = refuse_qwen35_card(file, "Vulkan")
    return empty(why) ? bake_dev_image(file.weights, path, IMAGE) : why
}

//! the file at `path` served from this box's card; null = `why` says what keeps it from it
def load_qwen35_vulkan(path : string; how : LlmSettings; var why : string&) : Qwen35Vulkan? {
    var file <- open_split(path, true)
    why = refuse_qwen35_card(file, "Vulkan")
    if (empty(why)) {
        why = serve_dev_image(file.weights, path, IMAGE)
    }
    var m = new Qwen35Vulkan(shape = file.shape)
    m.file <- file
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
    m.cossin <- rope_table(m.file, m.plan.ctx)
    m.said = new Qwen35Text()
    m.said.said = unsafe(addr(m.file.words))
    m.book <- make_slots(m.plan, m.shape.vocab, false, OPENER)
    return m
}
