options gen2
options _dasllama_internal = true

module qwen35_dflash_vulkan shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gpu_kernels_common
require dasllama/dasllama_gpu_kernels_discrete
require dasllama/dasllama_gpu_math   // ACT_SILU
require dasllama/dasllama_gpu_rail   // RailBuf
require dasllama/dasllama_kqformat
require dasllama/dasllama_vulkan_classes
require dasllama/dasllama_vulkan_classes_dflash
require dasllama/dasllama_vulkan_common
require dasllama/dasllama_vulkan_mul
require dasllama/dasllama_vulkan_weight_image
require dasllama_llm/dasllama_llm
require qwen35/qwen35_card
require qwen35/qwen35_dflash public
require qwen35/qwen35_file
require daslib/fio
require math
require vulkan

//! The DFlash2 file on a Vulkan card: its weights beside the trunk's, a ring of keys and values a stream, and the launches the trunk's
//! driver records among its own. `keep` joins the trunk's rows into the rings as they are read; `draft` runs the block and leaves its
//! tokens where the trunk's round reads them, with how sure it is of each. Nothing here waits for the card

let private IMAGE = ImageKind(family = "qwen35-dflash", home = "vulkan", version = 1ul, slab = VUL_SLAB)    //!< the version goes up with the order the file's planes are taken in
let private TAKE = 1.0 / 16.0           //! a window's rows are kept as halves: this much smaller they fit, and the norm past the join undoes it
let private RINGS_BIT = 1u << 27u

struct private DflashSeats {            //! a `DflashLayer`'s norms, and its multiplies: planes that go through one are named together
    attn_norm : RailBuf
    ffn_norm : RailBuf
    q_norm : RailBuf
    k_norm : RailBuf
    attn_base : RailBuf
    ffn_base : RailBuf
    attn_mix : VulMul = VulMul()
    qkv : VulMul = VulMul()
    kv : VulMul = VulMul()              //! the keys and values alone, of the rows on their way into the rings
    out : VulMul = VulMul()
    ffn_mix : VulMul = VulMul()
    gated : VulMul = VulMul()
    down : VulMul = VulMul()
}

//! a block's scratch, a row each of its rows
struct private BlockSpans {
    tok : RailBuf                       //! the token to feed, then the masks
    x : RailBuf
    normed : VulX = VulX()
    factors : RailBuf
    mixed : VulX = VulX()
    q : RailBuf
    k : RailBuf
    v : RailBuf
    q_roped : RailBuf
    k_roped : RailBuf
    parts : RailBuf
    att : VulX = VulX()
    gate : RailBuf
    up : RailBuf
    hidden : VulX = VulX()
    out : RailBuf
    logits : RailBuf
    narrowed : RailBuf                  //! the rows in the selector's width
    slice_ids : RailBuf
    slice_vals : RailBuf
    ids : RailBuf                       //! a row's candidates
    vals : RailBuf
    picked : RailBuf                    //! the token fed and the drafts behind it; from a block's rows on, how sure the walk was of each
}

//! the scratch of the rows on their way into the rings
struct private KeepSpans {
    wide : VulX = VulX()                //! a row of each trunk layer read, side by side
    joined : RailBuf
    normed : VulX = VulX()
    k : RailBuf
    k_roped : RailBuf
    v : RailBuf
}

class Qwen35DflashVulkan {
    file : DflashFile = DflashFile()
    shape : DflashShape
    weights : VulWeights = VulWeights()
    layers : array<DflashSeats>
    join : VulMul = VulMul()
    join_norm : RailBuf
    out_norm : RailBuf
    select : VulMul = VulMul()
    before : PlaneSeats
    after : PlaneSeats
    seen : array<DflashSeen>            //! a stream's each
    keys : uint64                       //! every stream's ring of keys, a layer after another in it, and the values' alike
    values : uint64
    rings_bytes : int64                 //! ... the bytes of either
    freqs : RailBuf                     //! how fast each pair of a head turns
    b : BlockSpans = BlockSpans()
    step : KeepSpans = KeepSpans()      //! a step's or a round's rows, or a few of a prompt
    window : KeepSpans = KeepSpans()    //! a prompt's
    halves : bool                       //! a prompt's wide rows are kept in halves alone
    muls : RailBuf                      //! the trunk's driver's

    // ===== the rings =====

    //! the numbers in a layer's part of a ring, and in a stream's ring
    def const layer_numbers : int64 => shape.window * kv_dim(shape)
    def const ring_numbers : int64 => int64(dflash_ring_bytes(shape)) / 4l
    def const ring_at(slot, l : int64) : int64 => slot * ring_numbers() + l * layer_numbers()
    def const all_keys : RailBuf => RailBuf(dev = keys, bytes = rings_bytes, bit = RINGS_BIT)
    def const all_values : RailBuf => RailBuf(dev = values, bytes = rings_bytes, bit = RINGS_BIT)

    //! the copy alone: the barriers around it are the caller's
    def copy_ring(s : VulCmd; from, to : int64) {
        let bytes = ring_numbers() * 2l
        for (ring in [keys, values]) {
            cmd_copy_range(s.raw, ring, from * bytes, ring, to * bytes, bytes)
        }
    }

    //! `rows` rows a trunk layer left at `x`, from its row `from` on, into their part of the wide rows from row `to` on; `run` = all that are kept together
    def take_layer(var s : VulCmd; part : int64; x : RailBuf; from, to, rows : int64; run : MulRun) {
        let wide = wide_dim(file)
        let row = shape.dim * 4l
        if (run.step || !halves) {
            let into = run.step ? step.wide.floats : window.wide.floats
            vhz_dep(s.raw, s.h, x.bit, into.bit, true)
            cmd_copy_rows(s.raw, x.dev, x.off + from * row, row, into.dev, into.off + to * wide * 4l + part * row, wide * 4l, row, rows)
        } else {
            var pc = gk_f16_rows_args(uint(rows * shape.dim), TAKE, uint(to * window.wide.half_stride + part * shape.dim))
            pc.xoff = uint(from * shape.dim)
            pc.rown = uint(shape.dim)
            pc.hxs = uint(window.wide.half_stride)
            var at = seat_tower_clamp_cvt_s_cls(fixed_array(x, window.wide.half))
            enc_tower_clamp_cvt_s_cls(s.raw, s.h, at, pc, rq_wgs(false, rows * shape.dim))
        }
    }

    //! the rows that stand in the wide scratch, `run` of them, into their streams' rings
    def keep(var s : VulCmd; k : VulKit; runs : array<DflashRows>; run : MulRun) {
        if (run.step) {
            keep_at(s, k, step, runs, run)
        } else {
            keep_at(s, k, window, runs, run)
        }
    }

    def keep_at(var s : VulCmd; k : VulKit; at : KeepSpans; runs : array<DflashRows>; run : MulRun) {
        let kvd = kv_dim(shape)
        if (run.step || !halves) {
            convert_rows(s, at.wide, mul_forms(join, run), wide_dim(file), run)
        }
        run_mul(s, k, join, run, at.wide, [VulY(at = at.joined, stride = shape.dim)], muls)
        norm_rows(s, at.joined, VUL_NONE, join_norm, shape.dim, run, shape.eps, kept_forms(run), at.normed)
        for (y, l in layers, count()) {
            run_mul(s, k, y.kv, run, at.normed, [VulY(at = at.k, stride = kvd), VulY(at = at.v, stride = kvd)], muls)
            for (r in runs) {
                store(s, at, y, int64(l), r)
            }
        }
        for (r in runs) {
            go_on(seen[r.slot], r.pos, shape.window)
            seen[r.slot].to = r.pos + r.rows
        }
    }

    //! a run's keys, normed and roped, and its values into layer `l` of its ring, in two pieces where it runs past the ring's end
    def store(var s : VulCmd; at : KeepSpans; y : DflashSeats; l : int64; r : DflashRows) {
        let kvd = kv_dim(shape)
        rope_heads(s, at.k, y.k_norm, at.k_roped, shape.kv_heads, r.row0, r.rows, r.pos)
        var done = 0l
        while (done < r.rows) {
            let place = (r.pos + done) % shape.window
            let n = min(r.rows - done, shape.window - place)
            for (from, to in [at.k_roped, at.v], [all_keys(), all_values()]) {
                var pc = gk_f16_rows_args(uint(n * kvd), 1.0, uint(ring_at(r.slot, l) + place * kvd))
                pc.xoff = uint((r.row0 + done) * kvd)
                var bound = seat_tower_clamp_cvt_cls(fixed_array(from, to))
                enc_tower_clamp_cvt_cls(s.raw, s.h, bound, pc, rq_wgs(false, n * kvd))
            }
            done += n
        }
    }

    //! `heads` heads a row normed and turned, `rows` rows from row `row0` on, the first at position `pos`
    def rope_heads(var s : VulCmd; x, norm, y : RailBuf; heads, row0, rows, pos : int64) {
        let width = uint(heads * shape.head)
        var at = seat_dflash_qkn_cls(fixed_array(x, norm, freqs, y))
        var pc = GkDflashQknArgs(hs = uint(shape.head), nheads = uint(heads), xs = width, ys = width, pos0 = uint(pos), xoff = uint(row0 * heads * shape.head), yoff = uint(row0 * heads * shape.head), eps = shape.eps)
        enc_dflash_qkn_cls(s.raw, s.h, at, pc, heads * rows)
    }

    // ===== the block =====

    //! `n` tokens drafted behind the one at `b.tok`, which is to be position `pos` of stream `slot`: they land behind it at `b.picked`, with
    //! how sure the walk was of each past them.
    //! `words` = the format of the trunk's token table, `likely` = the rows of its output table a draft is picked from
    def draft(var s : VulCmd; k : VulKit; slot, pos, n : int64; words : KqFmt; words_at : PlaneSeats; likely : VulMul) {
        go_on(seen[slot], pos, shape.window)
        let lo = first_seen(seen[slot], shape, pos)
        let run = step_rows(shape.rows)
        table_rows(s, k, words, words_at, b.tok, b.x, run.rows, shape.dim)
        norm_rows(s, b.x, VUL_NONE, layers[0].attn_norm, shape.dim, run, shape.eps, mul_forms(layers[0].attn_mix, run) | VulForms.floats, b.normed)
        for (y, l in layers, range64(1l, shape.layers + 1l)) {
            attend(s, k, y, ring_at(slot, l - 1l), lo, pos)
            feed_forward(s, k, y)
            if (l < shape.layers) {
                let next & = unsafe(layers[l])
                norm_rows(s, b.x, b.mixed.floats, next.attn_norm, shape.dim, run, shape.eps, mul_forms(next.attn_mix, run) | VulForms.floats, b.normed)
            }
        }
        pick(s, k, n, likely)
    }

    //! a row's mix with the row before it, `side` 0 into a sublayer and 1 out of it
    def mix(var s : VulCmd; x, base : RailBuf; side : int64) {
        let all = shape.rows * shape.dim
        var at = seat_dflash_conv_cls(fixed_array(x, b.mixed.floats, b.factors, base))
        var pc = GkDflashConvArgs(dim = uint(shape.dim), g = uint(shape.group), side = uint(side), convk = 2u, rows = uint(shape.rows))
        enc_dflash_conv_cls(s.raw, s.h, at, pc, (all + 255l) / 256l)
    }

    //! a layer's attention over the stream's keys from position `lo` on, at `ring` of the rings, and the block's own; what it adds to x is left at `b.mixed`
    //! until the feed-forward's norm has added it
    def attend(var s : VulCmd; k : VulKit; y : DflashSeats; ring, lo, pos : int64) {
        let run = step_rows(shape.rows)
        let qd = q_dim(shape)
        let kvd = kv_dim(shape)
        run_mul(s, k, y.attn_mix, run, b.normed, [VulY(at = b.factors, stride = mix_dim(shape))], muls)
        mix(s, b.normed.floats, y.attn_base, 0l)
        convert_rows(s, b.mixed, mul_forms(y.qkv, run), shape.dim, run)
        run_mul(s, k, y.qkv, run, b.mixed, [VulY(at = b.q, stride = qd), VulY(at = b.k, stride = kvd), VulY(at = b.v, stride = kvd)], muls)
        rope_heads(s, b.q, y.q_norm, b.q_roped, shape.heads, 0l, run.rows, pos)
        rope_heads(s, b.k, y.k_norm, b.k_roped, shape.kv_heads, 0l, run.rows, pos)
        let kv_mul = shape.heads / shape.kv_heads
        var pc = GkDflashAttnArgs(rows = uint(run.rows), pos0 = uint(pos), lo = uint(lo), nctx = uint(pos - lo), w = uint(shape.window), hs = uint(shape.head), nheads = uint(shape.heads),
            grp = uint(kv_mul), scale = 1.0 / sqrt(float(shape.head)), koff = uint(ring), voff = uint(ring), causal = shape.causal ? 1u : 0u)
        var tile_at = seat_dflash_attn_tile_cls(fixed_array(b.q_roped, b.k_roped, b.v, all_keys(), all_values(), b.parts))
        enc_dflash_attn_tile_cls(s.raw, s.h, tile_at, pc, gk_dflash_attn_tile_wgs(run.rows, shape.heads, kv_mul, gk_dflash_attn_tiles(pos - lo + run.rows)))
        var sum_at = seat_dflash_attn_merge_cls(fixed_array(b.parts, b.att.floats))
        enc_dflash_attn_merge_cls(s.raw, s.h, sum_at, pc, shape.heads * run.rows)
        convert_rows(s, b.att, mul_forms(y.out, run), qd, run)
        run_mul(s, k, y.out, run, b.att, [VulY(at = b.out, stride = shape.dim)], muls)
        mix(s, b.out, y.attn_base, 1l)
        norm_rows(s, b.x, b.mixed.floats, y.ffn_norm, shape.dim, run, shape.eps, mul_forms(y.ffn_mix, run) | VulForms.floats, b.normed)
    }

    //! ... and its feed-forward, which leaves what x is to take on at `b.mixed`
    def feed_forward(var s : VulCmd; k : VulKit; y : DflashSeats) {
        let run = step_rows(shape.rows)
        run_mul(s, k, y.ffn_mix, run, b.normed, [VulY(at = b.factors, stride = mix_dim(shape))], muls)
        mix(s, b.normed.floats, y.ffn_base, 0l)
        convert_rows(s, b.mixed, mul_forms(y.gated, run), shape.dim, run)
        run_gated(s, k, y.gated, ACT_SILU, run, b.mixed, b.gate, b.up, mul_forms(y.down, run), b.hidden, muls)
        run_mul(s, k, y.down, run, b.hidden, [VulY(at = b.out, stride = shape.dim)], muls)
        mix(s, b.out, y.ffn_base, 1l)
    }

    //! the drafts of the block's rows 1 .. n: each row's candidates by the trunk's own output table, then a walk over them from the token fed
    def pick(var s : VulCmd; k : VulKit; n : int64; likely : VulMul) {
        let run = step_rows(n)
        let row = shape.dim * 4l
        let ids = likely.planes[0].d
        norm_rows(s, rows_at(b.x, 1l, n, row), rows_at(b.mixed.floats, 1l, n, row), out_norm, shape.dim, run, shape.eps, mul_forms(likely, run) | mul_forms(select, run), b.normed)
        run_mul(s, k, likely, run, b.normed, [VulY(at = b.logits, stride = ids)], muls)
        run_mul(s, k, select, run, b.normed, [VulY(at = b.narrowed, stride = shape.rank)], muls)
        var top = gk_dflash_topk_args(ids, shape.top)
        var slices_at = seat_dflash_topk_slices_cls(fixed_array(b.logits, b.logits, b.slice_ids, b.slice_vals))
        enc_dflash_topk_slices_cls(s.raw, s.h, slices_at, top.slices, gk_dflash_topk_slices(ids) * n)
        var merge_at = seat_dflash_topk_merge_cls(fixed_array(b.slice_vals, b.slice_ids, b.ids, b.vals))
        enc_dflash_topk_merge_cls(s.raw, s.h, merge_at, top.merge, n)
        var walk_at = seat_dflash_walk_cls(fixed_array(b.tok, b.narrowed, b.ids, b.vals, before.quants, before.quants, before.scales, before.scales,
            after.quants, after.quants, after.scales, after.scales, b.picked))
        var pc = GkDflashWalkArgs(rank = uint(shape.rank), k = uint(shape.top), nd = uint(n), pfmt = uint(kq_walk_code(book_format(file.before))), nfmt = uint(kq_walk_code(book_format(file.after))),
            cbase = uint(shape.rows))
        enc_dflash_walk_cls(s.raw, s.h, walk_at, pc, 1l)
    }

    def const book_format(plane : int) : KqFmt => file.weights.planes[plane].fmt

    //! the forms the layers' keys and values read their normed rows in
    def const kept_forms(run : MulRun) : VulForms {
        var forms : VulForms
        for (y in layers) {
            forms |= mul_forms(y.kv, run)
        }
        return forms
    }

    // ===== at load =====

    //! the multiplies of the file's planes, once its weights have their buffers
    def lay_weights(var k : VulKit) {
        let f & = unsafe(file.weights)
        join <- vul_mul(k, weights, [vul_plane_at(f, weights, file.join)])
        join_norm = vul_norm_at(f, weights, file.join_norm)
        out_norm = vul_norm_at(f, weights, file.out_norm)
        select <- vul_mul(k, weights, [vul_plane_at(f, weights, file.select)])
        before = vul_book_at(f, weights, file.before)
        after = vul_book_at(f, weights, file.after)
        layers |> reserve(shape.layers)
        for (l in file.layers) {
            var y = DflashSeats(attn_norm = vul_norm_at(f, weights, l.attn_norm), ffn_norm = vul_norm_at(f, weights, l.ffn_norm), q_norm = vul_norm_at(f, weights, l.q_norm),
                k_norm = vul_norm_at(f, weights, l.k_norm), attn_base = vul_norm_at(f, weights, l.attn_base), ffn_base = vul_norm_at(f, weights, l.ffn_base))
            let keys_at = vul_plane_at(f, weights, l.k)
            let values_at = vul_plane_at(f, weights, l.v)
            y.attn_mix <- vul_mul(k, weights, [vul_plane_at(f, weights, l.attn_mix)])
            y.qkv <- vul_mul(k, weights, [vul_plane_at(f, weights, l.q), keys_at, values_at])
            y.kv <- vul_mul(k, weights, [keys_at, values_at])
            y.out <- vul_mul(k, weights, [vul_plane_at(f, weights, l.o)])
            y.ffn_mix <- vul_mul(k, weights, [vul_plane_at(f, weights, l.ffn_mix)])
            y.gated <- vul_mul(k, weights, [vul_plane_at(f, weights, l.gate), vul_plane_at(f, weights, l.up)])
            y.down <- vul_mul(k, weights, [vul_plane_at(f, weights, l.down)])
            layers |> emplace(y)
        }
        halves = mul_forms(join, window_rows(WINDOW)) == VulForms.half
    }

    def const each_mul(blk : block<(what : VulMul) : void>) {
        invoke(blk, join)
        invoke(blk, select)
        for (y in layers) {
            invoke(blk, y.attn_mix)
            invoke(blk, y.qkv)
            invoke(blk, y.kv)
            invoke(blk, y.out)
            invoke(blk, y.ffn_mix)
            invoke(blk, y.gated)
            invoke(blk, y.down)
        }
    }

    def lay_keep(var m : VulBump; most : MulRun) : KeepSpans {
        let n = most.step ? most.rows : padded_rows(most.rows)
        let wide = wide_dim(file)
        var s = KeepSpans()
        if (!most.step && halves) {
            s.wide.half_stride = khr_row_stride(wide)
            s.wide.half = take(m, (n + WINDOW_PAD) * s.wide.half_stride * 2l)
        } else {
            s.wide = take_x(m, n, wide, mul_forms(join, most) | VulForms.floats)
        }
        s.joined = take_floats(m, n, shape.dim)
        s.normed = take_x(m, n, shape.dim, kept_forms(most))
        s.k = take_floats(m, n, kv_dim(shape))
        s.k_roped = take_floats(m, n, kv_dim(shape))
        s.v = take_floats(m, n, kv_dim(shape))
        return s
    }

    //! `few` = the most rows kept as a step's are, `most` = a prompt's window; `likely` = the rows of the trunk's output table a draft is picked from
    def lay_scratch(var m : VulBump; few, most : int64; likely : VulMul) {
        let s = shape
        let n = s.rows
        let ids = likely.planes[0].d
        let run = step_rows(n)
        var norms = mul_forms(likely, run) | mul_forms(select, run) | VulForms.floats
        var mixes, outs, downs : VulForms
        mixes.floats = true
        outs.floats = true
        for (y in layers) {
            norms |= mul_forms(y.attn_mix, run) | mul_forms(y.ffn_mix, run)
            mixes |= mul_forms(y.qkv, run) | mul_forms(y.gated, run)
            outs |= mul_forms(y.out, run)
            downs |= mul_forms(y.down, run)
        }
        step = lay_keep(m, step_rows(few))
        window = lay_keep(m, window_rows(most))
        freqs = take_floats(m, 1l, s.head / 2l)
        b.tok = take_floats(m, 1l, n)
        b.x = take_floats(m, n, s.dim)
        b.normed = take_x(m, n, s.dim, norms)
        b.factors = take_floats(m, n, mix_dim(s))
        b.mixed = take_x(m, n, s.dim, mixes)
        b.q = take_floats(m, n, q_dim(s))
        b.k = take_floats(m, n, kv_dim(s))
        b.v = take_floats(m, n, kv_dim(s))
        b.q_roped = take_floats(m, n, q_dim(s))
        b.k_roped = take_floats(m, n, kv_dim(s))
        b.parts = take_floats(m, 1l, gk_dflash_attn_partials(n, s.heads, s.head, s.window + n))
        b.att = take_x(m, n, q_dim(s), outs)
        b.gate = take_floats(m, n, s.ffn)
        b.up = take_floats(m, n, s.ffn)
        b.hidden = take_x(m, n, s.ffn, downs)
        b.out = take_floats(m, n, s.dim)
        b.logits = take_floats(m, n, ids)
        b.narrowed = take_floats(m, n, s.rank)
        b.slice_ids = take_floats(m, n * gk_dflash_topk_slices(ids), s.top)
        b.slice_vals = take_floats(m, n * gk_dflash_topk_slices(ids), s.top)
        b.ids = take_floats(m, n, s.top)
        b.vals = take_floats(m, n, s.top)
        b.picked = take_floats(m, 2l, n)
    }

    //! the rings of `streams` streams; "" = the card gave them
    def take_rings(streams : int64) : string {
        rings_bytes = streams * int64(dflash_ring_bytes(shape)) / 2l
        if (!vk_range_ok(rings_bytes)) return "the block drafter's keys are {rings_bytes >> 20l} MB and the card's kernels reach {vk_max_storage_range() >> 20l}: fewer streams fit"
        keys = make_device_buf(rings_bytes, [soft = true])
        values = make_device_buf(rings_bytes, [soft = true])
        seen |> resize(streams)
        return keys == 0ul || values == 0ul ? "the card refused the {rings_bytes >> 19l} MB of the block drafter's rings" : ""
    }

    //! the file's planes onto the card, and what its rope turns by
    def land {
        land_vul_image(file.weights, weights)
        let half = shape.head / 2l
        var inscope turns <- [for (i in range64(half)); pow(shape.theta, -float(i) / float(half))]
        put_bytes(RailBuf(dev = freqs.dev, bytes = half * 4l, off = freqs.off), unsafe(addr<uint8 const?>(turns[0])))
    }
}

//! the bytes of a stream's ring, its keys and its values
def dflash_ring_bytes(s : DflashShape) : uint64 => uint64(s.layers * s.window * kv_dim(s)) * 4ul

//! every kernel the drafter launches itself is on the card
def dflash_kernels_there : bool => (ensure_dflash_conv_cls() && ensure_dflash_qkn_cls() && ensure_dflash_attn_tile_cls() && ensure_dflash_attn_merge_cls()
    && ensure_dflash_topk_slices_cls() && ensure_dflash_topk_merge_cls() && ensure_dflash_walk_cls() && ensure_tower_clamp_cvt_cls() && ensure_tower_clamp_cvt_s_cls())

//! the DFlash file the settings name, for `trunk`; `why` = what keeps it from drafting there. With none named, or no drafts wanted, `path` is empty
def open_dflash_vulkan(how : LlmSettings; trunk : Qwen35Shape) : DflashFile {
    var f : DflashFile
    return <- f if (how.drafts == 0l || !is_dflash(how.drafter))
    f <- open_dflash(how.drafter, trunk)
    if (empty(f.why)) {
        let why = refuse_dflash_card(f, "Vulkan")
        f.why = empty(why) ? "" : "{base_name(how.drafter)}: {why}"
    }
    return <- f
}

def dflash_image(f : DflashFile) : string => image_path(f.path, IMAGE)
def dflash_image_ready(f : DflashFile) : bool => empty(f.path) || dev_image_stands(f.weights, f.path, IMAGE)
def bake_dflash(f : DflashFile) : string => dflash_image_ready(f) ? "" : bake_dev_image(f.weights, f.path, IMAGE)
def serve_dflash(var f : DflashFile) : string => serve_dev_image(f.weights, f.path, IMAGE)
def dflash_image_bytes(f : DflashFile) : uint64 => dev_image_bytes(f.weights, IMAGE.slab)
def dflash_image_room(f : DflashFile) : VulWeights => <- vul_image_room(f.weights, IMAGE)
