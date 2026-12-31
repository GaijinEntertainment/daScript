options gen2
options _dasllama_internal = true

module qwen35_dflash_cuda shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_classes_dflash
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_mul
require dasllama/dasllama_cuda_weight_image
require dasllama/dasllama_gpu_kernels_common
require dasllama/dasllama_gpu_kernels_discrete
require dasllama/dasllama_gpu_math   // ACT_SILU
require dasllama/dasllama_kqformat
require qwen35/qwen35_card   // STEP_ROWS
require qwen35/qwen35_dflash public
require qwen35/qwen35_file
require math

//! The DFlash2 file on an NVIDIA card: its weights beside the trunk's, a ring of keys and values a stream, and the launches the trunk's
//! driver makes among its own. `keep` joins the trunk's rows into the rings as they are read; `draft` runs the block and leaves its
//! tokens where the trunk's round reads them, with how sure it is of each. Nothing here waits for the card

let private IMAGE = ImageKind(family = "qwen35-dflash", home = "cuda", version = 1ul)    //!< the version goes up with the order the file's planes are taken in

struct private DflashMuls {             //! a `DflashLayer`'s norms, and its multiplies: planes that go through one are named together
    attn_norm : uint64
    ffn_norm : uint64
    q_norm : uint64
    k_norm : uint64
    attn_base : uint64
    ffn_base : uint64
    attn_mix : CudMul = CudMul()
    qkv : CudMul = CudMul()
    kv : CudMul = CudMul()              //! the keys and values alone, of the rows on their way into the rings
    out : CudMul = CudMul()
    ffn_mix : CudMul = CudMul()
    gated : CudMul = CudMul()
    down : CudMul = CudMul()
}

let PICKED_WORDS = 2l * STEP_ROWS       //!< what a block leaves of its walk, room for the longest one

//! a stream's block to draft
struct DflashAsk {
    slot : int64
    pos : int64                         //! the position the token its drafts follow is to be fed at
    n : int64                           //! the drafts wanted
}

//! the scratch of the blocks drafted side by side, a row each of a block's rows
struct private BlockSpans {
    tok : uint64                        //! each block's token to feed, then its masks: a round's streams each have a place here and at `picked`
    x : uint64
    normed : CudX = CudX()
    factors : uint64
    mixed : CudX = CudX()
    q : uint64
    k : uint64
    v : uint64
    q_roped : uint64
    k_roped : uint64
    parts : uint64
    att : CudX = CudX()
    gate : uint64
    up : uint64
    hidden : CudX = CudX()
    out : uint64
    logits : uint64
    narrowed : uint64                   //! the rows in the selector's width
    slice_ids : uint64
    slice_vals : uint64
    ids : uint64                        //! a row's candidates
    vals : uint64
    picked : uint64                     //! a block's token fed and the drafts behind it; from its rows on, how sure the walk was of each: `PICKED_WORDS` apart
}

//! the scratch of the rows on their way into the rings
struct private KeepSpans {
    wide : CudX = CudX()                //! a row of each trunk layer read, side by side
    joined : uint64
    normed : CudX = CudX()
    k : uint64
    k_roped : uint64
    v : uint64
}

class Qwen35DflashCuda {
    file : DflashFile = DflashFile()
    shape : DflashShape
    weights : uint64
    layers : array<DflashMuls>
    join : CudMul = CudMul()
    join_norm : uint64
    out_norm : uint64
    select : CudMul = CudMul()
    before : DevPlane
    after : DevPlane
    seen : array<DflashSeen>            //! one for each stream, then one for each state of the extra cache, whose rings the trunk's driver keeps
    rings : uint64                      //! a ring for each stream, `dflash_ring_bytes` apart: a layer's keys, then its values, then the next layer's
    freqs : uint64                      //! how fast each pair of a head turns
    blocks_a_pass : int64               //! the most blocks drafted side by side
    b : BlockSpans = BlockSpans()
    step : KeepSpans = KeepSpans()      //! a step's or a round's rows
    window : KeepSpans = KeepSpans()    //! a prompt's
    muls : uint64                       //! the trunk's driver's

    // ===== the rings =====

    //! the bytes of a layer's keys in a ring, and of its values
    def const layer_bytes : uint64 => uint64(shape.window * kv_dim(shape)) * 2ul
    def const keys_at(slot, l : int64) : uint64 => rings + uint64(slot) * dflash_ring_bytes(shape) + uint64(2l * l) * layer_bytes()

    def const ring_row_bytes : int64 => dflash_ring_row_bytes(shape)

    //! where rows `lo .. to` of stream `slot`'s ring lie: each layer's keys, then its values. The rest of a ring may be of another conversation
    def const each_kept(slot, lo, to : int64; blk : block<(at : uint64; bytes : int64) : void>) {
        let row = kv_dim(shape) * 2l
        for (l in range64(shape.layers)) {
            for (plane in [keys_at(slot, l), keys_at(slot, l) + layer_bytes()]) {
                kv_ring_runs(lo, to, shape.window) $(_pos, n, place) {
                    invoke(blk, plane + uint64(place * row), n * row)
                }
            }
        }
    }

    //! a window's rows are kept as halves where that is all its join reads
    def const kept_as_halves(k : CudKit; run : MulRun) : bool => !run.step && mul_forms(k, join, run) == CudForms.half

    //! `rows` rows a trunk layer left at `x` into their part of the wide rows from row `to` on; `run` = all that are kept together
    def take_layer(var s : void?; k : CudKit; part : int64; x : uint64; to, rows : int64; run : MulRun) {
        let wide = wide_dim(file)
        let at = uint64(to * wide + part * shape.dim)
        let values = rows * shape.dim
        var pc = GkClampArgs(nelem = uint(values), lo = -FLT_MAX, hi = FLT_MAX, scale = 1.0, rown = uint(shape.dim), hxs = uint(wide))
        if (kept_as_halves(k, run)) {
            pc.scale = DFLASH_HALF_SCALE
            enc_dflash_take_half_cls(s, fixed_array(x, window.wide.half + at * 2ul), pc, rq_wgs(false, values))
        } else {
            enc_dflash_take_cls(s, fixed_array(x, (run.step ? step.wide.floats : window.wide.floats) + at * 4ul), pc, rq_wgs(false, values))
        }
    }

    //! the rows that stand in the wide scratch, `run` of them, into their streams' rings
    def keep(var s : void?; k : CudKit; runs : array<DflashRows>; run : MulRun) {
        if (run.step) {
            keep_at(s, k, step, runs, run)
        } else {
            keep_at(s, k, window, runs, run)
        }
    }

    def keep_at(var s : void?; k : CudKit; at : KeepSpans; runs : array<DflashRows>; run : MulRun) {
        let kvd = kv_dim(shape)
        if (!kept_as_halves(k, run)) {
            convert_rows(s, at.wide, mul_forms(k, join, run), wide_dim(file), run)
        }
        run_mul(s, k, join, run, at.wide, [CudY(at = at.joined, stride = shape.dim)], muls)
        norm_rows(s, at.joined, 0ul, join_norm, shape.dim, run, shape.eps, kv_forms(k, run), at.normed)
        for (y, l in layers, count()) {
            run_mul(s, k, y.kv, run, at.normed, [CudY(at = at.k, stride = kvd), CudY(at = at.v, stride = kvd)], muls)
            for (r in runs) {
                store(s, at, y, int64(l), r)
            }
        }
        mark_kept(seen, runs, shape.window)
    }

    //! a run's keys, normed and roped, and its values into layer `l` of its ring, in two pieces where it runs past the ring's end
    def store(var s : void?; at : KeepSpans; y : DflashMuls; l : int64; r : DflashRows) {
        let kvd = kv_dim(shape)
        rope_heads(s, at.k, y.k_norm, at.k_roped, shape.kv_heads, r.row0, r.rows, r.pos)
        var done = 0l
        while (done < r.rows) {
            let place = (r.pos + done) % shape.window
            let n = min(r.rows - done, shape.window - place)
            let from = uint64((r.row0 + done) * kvd) * 4ul
            let to = keys_at(r.slot, l) + uint64(place * kvd) * 2ul
            let pc = gk_f16_rows_args(uint(n * kvd))
            enc_tower_clamp_cvt_cls(s, fixed_array(at.k_roped + from, to), pc, rq_wgs(false, n * kvd))
            enc_tower_clamp_cvt_cls(s, fixed_array(at.v + from, to + layer_bytes()), pc, rq_wgs(false, n * kvd))
            done += n
        }
    }

    //! `heads` heads a row normed and turned, `rows` rows from row `row0` on, the first at position `pos`
    def rope_heads(var s : void?; x, norm, y : uint64; heads, row0, rows, pos : int64) {
        let width = heads * shape.head
        let from = uint64(row0 * width) * 4ul
        enc_dflash_qkn_cls(s, fixed_array(x + from, norm, freqs, y + from),
            GkDflashQknArgs(hs = uint(shape.head), nheads = uint(heads), xs = uint(width), ys = uint(width), pos0 = uint(pos), eps = shape.eps), heads * rows)
    }

    // ===== the block =====

    //! Tokens drafted behind the one at `b.tok` of each of `asks`: they land behind it at `b.picked`, with how sure the walk was of each past
    //! them. `words` = the trunk's token table, `likely` = the rows of its output table a draft is picked from
    def draft(var s : void?; k : CudKit; asks : array<DflashAsk>; words : DevPlane; likely : CudMul) {
        for (a in asks) {
            go_on(seen[a.slot], a.pos, shape.window)
        }
        var first = 0l
        while (first < long_length(asks)) {
            var inscope some <- [for (i in range64(first, min(first + blocks_a_pass, long_length(asks)))); asks[i]]
            draft_beside(s, k, some, first, words, likely)
            first += blocks_a_pass
        }
    }

    //! ... of as many as go side by side, the first of them the round's `first`
    def draft_beside(var s : void?; k : CudKit; asks : array<DflashAsk>; first : int64; words : DevPlane; likely : CudMul) {
        let run = step_rows(long_length(asks) * shape.rows)
        table_rows(s, words, b.tok + uint64(first * shape.rows) * 4ul, b.x, run.rows)
        norm_rows(s, b.x, 0ul, layers[0].attn_norm, shape.dim, run, shape.eps, mul_forms(k, layers[0].attn_mix, run) | CudForms.floats, b.normed)
        for (y, l in layers, count()) {
            attend(s, k, y, int64(l), asks, run)
            feed_forward(s, k, y, run)
            if (l + 1 < length(layers)) {
                let next & = unsafe(layers[l + 1])
                norm_rows(s, b.x, b.mixed.floats, next.attn_norm, shape.dim, run, shape.eps, mul_forms(k, next.attn_mix, run) | CudForms.floats, b.normed)
            }
        }
        pick(s, k, asks, first, likely)
    }

    //! a row's mix with the row before it in its block, `side` 0 into a sublayer and 1 out of it
    def mix(var s : void?; x, base : uint64; side : int64; run : MulRun) {
        let pc = GkDflashConvArgs(dim = uint(shape.dim), g = uint(shape.group), side = uint(side), convk = 2u, rows = uint(shape.rows))
        for (nth in range64(run.rows / shape.rows)) {
            let row0 = nth * shape.rows
            let at = uint64(row0 * shape.dim) * 4ul
            enc_dflash_conv_cls(s, fixed_array(x + at, b.mixed.floats + at, b.factors + uint64(row0 * mix_dim(shape)) * 4ul, base), pc, (shape.rows * shape.dim + 255l) / 256l)
        }
    }

    //! A layer's attention: each block's over the keys of its stream's ring and over its own. The norm ahead of the feed-forward, sent here
    //! too, adds what it says to x
    def attend(var s : void?; k : CudKit; y : DflashMuls; l : int64; asks : array<DflashAsk>; run : MulRun) {
        let qd = q_dim(shape)
        let kvd = kv_dim(shape)
        run_mul(s, k, y.attn_mix, run, b.normed, [CudY(at = b.factors, stride = mix_dim(shape))], muls)
        mix(s, b.normed.floats, y.attn_base, 0l, run)
        convert_rows(s, b.mixed, mul_forms(k, y.qkv, run), shape.dim, run)
        run_mul(s, k, y.qkv, run, b.mixed, [CudY(at = b.q, stride = qd), CudY(at = b.k, stride = kvd), CudY(at = b.v, stride = kvd)], muls)
        for (a, nth in asks, range64(long_length(asks))) {
            attend_block(s, y, l, a, nth * shape.rows)
        }
        convert_rows(s, b.att, mul_forms(k, y.out, run), qd, run)
        run_mul(s, k, y.out, run, b.att, [CudY(at = b.out, stride = shape.dim)], muls)
        mix(s, b.out, y.attn_base, 1l, run)
        norm_rows(s, b.x, b.mixed.floats, y.ffn_norm, shape.dim, run, shape.eps, mul_forms(k, y.ffn_mix, run) | CudForms.floats, b.normed)
    }

    //! the block whose rows start at `row0`, over the keys its stream has from the first it sees on and over its own
    def attend_block(var s : void?; y : DflashMuls; l : int64; a : DflashAsk; row0 : int64) {
        let kv_mul = shape.heads / shape.kv_heads
        let lo = first_seen(seen[a.slot], shape, a.pos)
        let at_q = uint64(row0 * q_dim(shape)) * 4ul
        let at_kv = uint64(row0 * kv_dim(shape)) * 4ul
        let layer_keys = keys_at(a.slot, l)
        rope_heads(s, b.q, y.q_norm, b.q_roped, shape.heads, row0, shape.rows, a.pos)
        rope_heads(s, b.k, y.k_norm, b.k_roped, shape.kv_heads, row0, shape.rows, a.pos)
        let pc = GkDflashAttnArgs(rows = uint(shape.rows), pos0 = uint(a.pos), lo = uint(lo), nctx = uint(a.pos - lo), w = uint(shape.window), hs = uint(shape.head), nheads = uint(shape.heads),
            grp = uint(kv_mul), scale = 1.0 / sqrt(float(shape.head)), causal = shape.causal ? 1u : 0u)
        enc_dflash_attn_tile_cls(s, fixed_array(b.q_roped + at_q, b.k_roped + at_kv, b.v + at_kv, layer_keys, layer_keys + layer_bytes(), b.parts), pc,
            gk_dflash_attn_tile_wgs(shape.rows, shape.heads, kv_mul, gk_dflash_attn_tiles(a.pos - lo + shape.rows)))
        enc_dflash_attn_merge_cls(s, fixed_array(b.parts, b.att.floats + at_q), pc, shape.heads * shape.rows)
    }

    //! a layer's feed-forward over all the blocks, which leaves what x is to take on at `b.mixed`
    def feed_forward(var s : void?; k : CudKit; y : DflashMuls; run : MulRun) {
        run_mul(s, k, y.ffn_mix, run, b.normed, [CudY(at = b.factors, stride = mix_dim(shape))], muls)
        mix(s, b.normed.floats, y.ffn_base, 0l, run)
        convert_rows(s, b.mixed, mul_forms(k, y.gated, run), shape.dim, run)
        run_gated(s, k, y.gated, ACT_SILU, run, b.mixed, b.gate, b.up, mul_forms(k, y.down, run), b.hidden, muls)
        run_mul(s, k, y.down, run, b.hidden, [CudY(at = b.out, stride = shape.dim)], muls)
        mix(s, b.out, y.ffn_base, 1l, run)
    }

    //! The blocks' drafts. The trunk's output table gives the candidates of one run of rows, from row 1 of the first block to the last row
    //! drafted of the last one; then each block's are walked from the token it was fed
    def pick(var s : void?; k : CudKit; asks : array<DflashAsk>; first : int64; likely : CudMul) {
        let last = long_length(asks) - 1l
        let run = step_rows(last * shape.rows + asks[last].n)
        let row = uint64(shape.dim) * 4ul
        let ids = likely.planes[0].d
        norm_rows(s, b.x + row, b.mixed.floats + row, out_norm, shape.dim, run, shape.eps, mul_forms(k, likely, run) | mul_forms(k, select, run), b.normed)
        run_mul(s, k, likely, run, b.normed, [CudY(at = b.logits, stride = ids)], muls)
        run_mul(s, k, select, run, b.normed, [CudY(at = b.narrowed, stride = shape.rank)], muls)
        let top = gk_dflash_topk_args(ids, shape.top)
        enc_dflash_topk_slices_cls(s, fixed_array(b.logits, b.logits, b.slice_ids, b.slice_vals), top.slices, gk_dflash_topk_slices(ids) * run.rows)
        enc_dflash_topk_merge_cls(s, fixed_array(b.slice_vals, b.slice_ids, b.ids, b.vals), top.merge, run.rows)
        for (a, nth in asks, range64(long_length(asks))) {
            let lists = uint64(nth * shape.rows * shape.top) * 4ul
            enc_dflash_walk_cls(s, fixed_array(b.tok + uint64((first + nth) * shape.rows) * 4ul, b.narrowed + uint64(nth * shape.rows * shape.rank) * 4ul, b.ids + lists, b.vals + lists, before.quants, before.quants,
                before.scales, before.scales, after.quants, after.quants, after.scales, after.scales, b.picked + uint64((first + nth) * PICKED_WORDS) * 4ul),
                GkDflashWalkArgs(rank = uint(shape.rank), k = uint(shape.top), nd = uint(a.n), pfmt = uint(kq_walk_code(before.fmt)), nfmt = uint(kq_walk_code(after.fmt)), cbase = uint(shape.rows)), 1l)
        }
    }

    def const kv_forms(k : CudKit; run : MulRun) : CudForms {
        var forms : CudForms
        for (y in layers) {
            forms |= mul_forms(k, y.kv, run)
        }
        return forms
    }

    // ===== at load =====

    //! the multiplies of the file's planes, once its weights have their memory. A prompt's window reads the join and the keys' and values' alone
    def lay_weights(var k : CudKit) {
        let f & = unsafe(file.weights)
        join <- cud_mul(k, [cud_plane_at(f, weights, file.join)])
        join_norm = cud_norm_at(f, weights, file.join_norm)
        out_norm = cud_norm_at(f, weights, file.out_norm)
        select <- cud_mul(k, [cud_plane_at(f, weights, file.select)], true)
        before = cud_plane_at(f, weights, file.before)
        after = cud_plane_at(f, weights, file.after)
        layers |> reserve(shape.layers)
        for (l in file.layers) {
            var y = DflashMuls(attn_norm = cud_norm_at(f, weights, l.attn_norm), ffn_norm = cud_norm_at(f, weights, l.ffn_norm), q_norm = cud_norm_at(f, weights, l.q_norm),
                k_norm = cud_norm_at(f, weights, l.k_norm), attn_base = cud_norm_at(f, weights, l.attn_base), ffn_base = cud_norm_at(f, weights, l.ffn_base))
            let keys = cud_plane_at(f, weights, l.k)
            let values = cud_plane_at(f, weights, l.v)
            y.attn_mix <- cud_mul(k, [cud_plane_at(f, weights, l.attn_mix)], true)
            y.qkv <- cud_mul(k, [cud_plane_at(f, weights, l.q), keys, values], true)
            y.kv <- cud_mul(k, [keys, values])
            y.out <- cud_mul(k, [cud_plane_at(f, weights, l.o)], true)
            y.ffn_mix <- cud_mul(k, [cud_plane_at(f, weights, l.ffn_mix)], true)
            y.gated <- cud_mul(k, [cud_plane_at(f, weights, l.gate), cud_plane_at(f, weights, l.up)], true)
            y.down <- cud_mul(k, [cud_plane_at(f, weights, l.down)], true)
            layers |> emplace(y)
        }
    }

    def const each_mul(blk : block<(what : CudMul) : void>) {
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

    def lay_keep(var m : CudBump; k : CudKit; most : MulRun) : KeepSpans {
        let n = most.step ? most.rows : padded_rows(most.rows)
        var wide = mul_forms_most(k, join, most)
        if (most.step || wide != CudForms.half) {
            wide.floats = true
        }
        var forms : CudForms
        for (y in layers) {
            forms |= mul_forms_most(k, y.kv, most)
        }
        var s = KeepSpans()   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
        s.wide = take_x(m, n, wide_dim(file), wide)
        s.joined = take_floats(m, n, shape.dim)
        s.normed = take_x(m, n, shape.dim, forms)
        s.k = take_floats(m, n, kv_dim(shape))
        s.k_roped = take_floats(m, n, kv_dim(shape))
        s.v = take_floats(m, n, kv_dim(shape))
        return s
    }

    //! `streams` = the most that draft in a round, `stepped` = the most rows kept as a step's are, `most` = a prompt's window; `likely` = the
    //! rows of the trunk's output table a draft is picked from
    def lay_scratch(var m : CudBump; k : CudKit; streams, stepped, most : int64; likely : CudMul) {
        let s = shape
        let n = blocks_a_pass * s.rows
        let ids = likely.planes[0].d
        let run = step_rows(n)
        var norms = mul_forms_most(k, likely, run) | mul_forms_most(k, select, run) | CudForms.floats
        var mixes, outs, downs : CudForms
        mixes.floats = true
        outs.floats = true
        for (y in layers) {
            norms |= mul_forms_most(k, y.attn_mix, run) | mul_forms_most(k, y.ffn_mix, run)
            mixes |= mul_forms_most(k, y.qkv, run) | mul_forms_most(k, y.gated, run)
            outs |= mul_forms_most(k, y.out, run)
            downs |= mul_forms_most(k, y.down, run)
        }
        step = lay_keep(m, k, step_rows(stepped))
        window = lay_keep(m, k, window_rows(most))
        freqs = take_floats(m, 1l, s.head / 2l)
        b.tok = take_floats(m, streams, s.rows)
        b.x = take_floats(m, n, s.dim)
        b.normed = take_x(m, n, s.dim, norms)
        b.factors = take_floats(m, n, mix_dim(s))
        b.mixed = take_x(m, n, s.dim, mixes)
        b.q = take_floats(m, n, q_dim(s))
        b.k = take_floats(m, n, kv_dim(s))
        b.v = take_floats(m, n, kv_dim(s))
        b.q_roped = take_floats(m, n, q_dim(s))
        b.k_roped = take_floats(m, n, kv_dim(s))
        b.parts = take_floats(m, 1l, gk_dflash_attn_partials(s.rows, s.heads, s.head, s.window + s.rows))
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
        b.picked = take_floats(m, streams, PICKED_WORDS)
    }

    //! a ring for each of `streams`, and what the rings of them and of `saved` states have; false = the card has no room for them
    def take_rings(streams, saved : int64) : bool {
        rings = cuda_mem_alloc(uint64(streams) * dflash_ring_bytes(shape))
        seen |> resize(streams + saved)
        return rings != 0ul
    }

    //! the file's planes onto the card, and what its rope turns by; false = the card failed
    def land(var s : void?) : bool {
        let half = shape.head / 2l
        var inscope turns <- dflash_turns(shape)
        return cuda_memcpy_htod(freqs, unsafe(addr<void?>(turns[0])), uint64(half) * 4ul, s) && land_cud_image(file.weights, weights, s)
    }

    def finalize {
        if (g_cud.ready) {
            for (at in [weights, rings]) {
                if (at != 0ul) {
                    cuda_mem_free(at)
                }
            }
        }
        delete file
        delete layers
        delete join
        delete select
        delete seen
    }
}

def dflash_image(f : DflashFile) : string => image_path(f.path, IMAGE)
def dflash_image_ready(f : DflashFile) : bool => empty(f.path) || dev_image_stands(f.weights, f.path, IMAGE)
def bake_dflash(f : DflashFile) : string => dflash_image_ready(f) ? "" : bake_dev_image(f.weights, f.path, IMAGE)
def serve_dflash(var f : DflashFile) : string => serve_dev_image(f.weights, f.path, IMAGE)
def dflash_image_bytes(f : DflashFile) : uint64 => dev_image_bytes(f.weights)
