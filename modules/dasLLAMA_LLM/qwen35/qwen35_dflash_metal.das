options gen2
options _dasllama_internal = true
options _metal_manual_dispatch = true   // its own pipelines and buffers: it holds none of the engine's `g_pso_*` slots

module qwen35_dflash_metal shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gpu_kernels_common
require dasllama/dasllama_kqformat
require dasllama/dasllama_metal_classes_dflash
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_metal_memory
require dasllama/dasllama_metal_mul
require dasllama/dasllama_metal_weight_image
require dasllama/dasllama_rope
require dasllama_llm/dasllama_llm
require qwen35/qwen35_dflash public
require qwen35/qwen35_file
require daslib/fio
require daslib/math_boost   // round_up
require math

//! The DFlash2 file on Metal: its weights behind the trunk's, a ring of keys and values a stream, and the passes the trunk's driver
//! encodes among its own. `keep` joins the trunk's rows into the rings as they are read; `draft` runs the block and leaves its
//! tokens where the trunk's pass reads them. Nothing here waits for the GPU

let private IMAGE = ImageKind(family = "qwen35-dflash", home = "metal", version = 1ul)      //!< the version goes up with the order the file's planes are taken in
let private HEAD = 128l                 //! the width of an attention head the block's kernel has

let private KEEP = 1024l                //! the rows of a window made into keys and values at a time
let TEAM = 4l                           //! the most streams that draft together, their drafts in one pass: past them a plain step gives more
let private TURNS = 3l                  //! the passes in flight at once: the one waited for, the one sent ahead of it, and what a pass before them still keeps

//! rows of a pass that follow each other in one stream
struct DflashRun {
    slot : int64
    ring : MetalSpan                    //! the stream's
    row0 : int64                        //! the first one's place in the pass
    rows : int64
    pos : int64
}

struct private DflashSpans {            //! the names are `DflashLayer`'s
    attn_norm : MetalSpan
    ffn_norm : MetalSpan
    q : MetalPlane
    k : MetalPlane
    v : MetalPlane
    o : MetalPlane
    q_norm : MetalSpan
    k_norm : MetalSpan
    attn_mix : MetalPlane
    attn_base : MetalSpan
    ffn_mix : MetalPlane
    ffn_base : MetalSpan
    gate : MetalPlane
    up : MetalPlane
    down : MetalPlane
}

//! the plans of a layer's multiplies over a block's rows
struct private DflashPlans {
    attn_mix : array<MulPlan>
    qkv : array<MulPlan>
    out : array<MulPlan>
    ffn_mix : array<MulPlan>
    gate_up : array<MulPlan>
    down : array<MulPlan>
}

//! a stream's block to draft
struct BlockAsk {
    slot : int64
    ring : MetalSpan
    feed : int64                        //! the token its drafts follow, and the position it is to be fed at
    pos : int64
    n : int64                           //! the drafts wanted
    to : MetalSpan                      //! where they land: the token fed, then they
    kept : MetalSpan                    //! where a count lands: the token fed and the drafts worth reading behind it; no buffer = it is not asked
    sure : uint                         //! how many words past `to` the drafts' confidences land then
}

//! the scratch of the blocks that go through the layers together, one behind another
struct private BlockSpans {
    tok : MetalSpan                     //! each block's token to feed, then its masks: a round's streams each have a place here and in the tables
    cosines : MetalSpan
    sines : MetalSpan
    x : MetalSpan
    normed : MulX
    factors : MetalSpan
    mixed : MulX
    q : MetalSpan
    k : MetalSpan                       //! the attention's kernel reads `DF_FLASH_STEP` rows of these at a time
    v : MetalSpan
    parts : MetalSpan
    att : MulX
    gate : MulX
    up : MetalSpan
    out : MetalSpan
    logits : MetalSpan
    drafted : MulX                      //! the rows that draft, normed, a block's behind another's
    narrowed : MetalSpan                //! ... in the selector's width
    slice_ids : MetalSpan
    slice_vals : MetalSpan
    ids : MetalSpan                     //! a row's candidates
    vals : MetalSpan
    best : MetalSpan                    //! the best of them behind each candidate of the row before
    confidence : MetalSpan
}

//! the scratch of the rows on their way into the rings
struct private KeepSpans {
    wide : MulX                         //! a row of each trunk layer read, side by side
    joined : MetalSpan
    normed : MulX
    k : MetalSpan
    v : MetalSpan
    cosines : MetalSpan                 //! a row for each of the pass's; a step's have `TURNS` sets
    sines : MetalSpan
}

//! the partial sums of a block's attention: the most pieces its keys are cut in
def private part_floats(s : DflashShape) : int64 => s.rows * s.heads * DF_FLASH_PIECES * (HEAD + 2l)

class Qwen35DflashMetal {
    file : DflashFile = DflashFile()
    shape : DflashShape
    @do_not_delete k : MetalKit?        //! the trunk's driver's
    box : BoxPicks = BoxPicks()
    layers : array<DflashSpans>
    plans : array<DflashPlans>          //! a layer's each for one block, then for two, ...
    blocks : int64 = 1l                 //! the blocks that go through the layers together
    step_rows : int64 = ROWS_A_PASS     //! the trunk's driver's: the most rows of a step, and the room of a round's
    join : MetalPlane
    join_norm : MetalSpan
    out_norm : MetalSpan
    select : MetalPlane
    before : MetalPlane
    after : MetalPlane
    likely : int64                      //! the lowest token ids a draft is picked from
    least : float                       //! `walk`'s: how sure of its drafts the drafter is to be
    seen : array<DflashSeen>            //! a stream's each, then one for each state of the extra cache
    @scratch cos_rows : array<float>    //! `rope_into`'s
    @scratch sin_rows : array<float>
    b : BlockSpans
    step : KeepSpans                    //! a step's or a round's
    window : KeepSpans                  //! a prompt's
    turn : int64                        //! the set of rope rows the step or round being encoded has
    muls : MetalSpan                    //! the trunk's driver's

    // ===== the rings =====

    //! the bytes of a ring's keys, every layer's `window` rows and the step of rows the attention's kernel may read past them; its values are as many, behind
    def const ring_half : uint64 => uint64(shape.layers * shape.window + DF_FLASH_STEP) * uint64(kv_dim(shape)) * 2ul
    def const ring_bytes : uint64 => 2ul * ring_half()
    def const ring_row_bytes : int64 => dflash_ring_row_bytes(shape)

    //! where rows `lo .. to` of a ring lie: each layer's keys, then each one's values. The rest of a ring may be of another conversation
    def const each_kept(ring : MetalSpan; lo, to : int64; blk : block<(at : MetalSpan; bytes : int64) : void>) {
        let row = kv_dim(shape) * 2l
        for (part in range64(2l * shape.layers)) {
            let from = ring + uint64(part / shape.layers) * ring_half() + uint64(part % shape.layers * shape.window * row)
            var pos = lo
            while (pos < to) {
                let place = pos % shape.window
                let n = min(to - pos, shape.window - place)
                invoke(blk, from + uint64(place * row), n * row)
                pos += n
            }
        }
    }

    //! the next step's or round's rope rows are the host's to write
    def next_turn {
        turn = (turn + 1l) % TURNS
    }

    def const turn_row(rows : MetalSpan; r : int64) : MetalSpan => rows + uint64((turn * step_rows + r) * (shape.head / 2l)) * 4ul

    //! rows `row ..` of a pass are positions `pos ..`
    def rope_into(row, pos, rows : int64; decode : bool) {
        let past = uint64(row * shape.head / 2l) * 4ul
        rope_to(decode ? turn_row(step.cosines, row) : window.cosines + past, decode ? turn_row(step.sines, row) : window.sines + past, pos, rows)
    }

    def rope_to(cosines, sines : MetalSpan; pos, rows : int64) {
        let none : array<float>
        build_rope_tabs(cos_rows, sin_rows, shape.theta, 1.0, 1.0, none, false, pos, rows, shape.head)
        let bytes = rows * shape.head / 2l * 4l
        unsafe {
            memcpy(host_at(cosines), addr(cos_rows[0]), bytes)
            memcpy(host_at(sines), addr(sin_rows[0]), bytes)
        }
    }

    //! block `nth`'s rows of some `wide` values each
    def const block_of(rows : MetalSpan; nth, wide : int64) : MetalSpan => rows + uint64(nth * shape.rows * wide) * 4ul

    //! the rows a step or a round took, `rows` in all, into their streams' rings: a row there may be a token's that does not stand, for
    //! the stream then goes on ahead of it
    def keep_step(enc : MetalComputeEncoder?; runs : array<DflashRun>; rows : int64) {
        keep(enc, step, runs, 0l, rows, true, turn_row(step.cosines, 0l), turn_row(step.sines, 0l))
    }

    //! a window's: runs whose rows stand one behind another go through the multiplies together, `KEEP` rows at a time
    def keep_window(enc : MetalComputeEncoder?; runs : array<DflashRun>) {
        var inscope adjoining : array<DflashRun>
        adjoining |> reserve(length(runs))
        var rows = 0l
        for (r in runs) {
            var done = 0l
            while (done < r.rows) {
                let at = r.row0 + done
                if (rows == KEEP || (rows > 0l && at != adjoining[0].row0 + rows)) {
                    keep_adjoining(enc, adjoining, rows)
                    adjoining |> clear()
                    rows = 0l
                }
                let n = min(r.rows - done, KEEP - rows)
                adjoining |> emplace(DflashRun(slot = r.slot, ring = r.ring + 0ul, row0 = at, rows = n, pos = r.pos + done))
                rows += n
                done += n
            }
        }
        if (rows > 0l) {
            keep_adjoining(enc, adjoining, rows)
        }
    }

    //! ... `rows` rows of it, all of `runs`
    def keep_adjoining(enc : MetalComputeEncoder?; runs : array<DflashRun>; rows : int64) {
        let first = runs[0].row0
        let past = uint64(first * shape.head / 2l) * 4ul
        keep(enc, window, runs, first, rows, false, window.cosines + past, window.sines + past)
    }

    //! the wide rows' one multiply, `asked` rows of a step or of a window
    def const join_plans(asked : int64; decode : bool) : array<MulPlan> => <- [join_plan(join.fmt, file, asked, decode, box)]

    //! a layer's keys and values off the joined rows
    def const kv_plans(y : DflashSpans; asked : int64; decode : bool) : array<MulPlan> =>
        <- [pick_mul(mul_ask(y.k.fmt, kv_dim(shape), shape.dim, asked, decode), box), pick_mul(mul_ask(y.v.fmt, kv_dim(shape), shape.dim, asked, decode), box)]

    //! rows that stand in the wide scratch, `rows` of them from its row `first` on, into their streams' rings. `cosines` and `sines`
    //! have a row for each
    def keep(enc : MetalComputeEncoder?; var s : KeepSpans; runs : array<DflashRun>; first, rows : int64; decode : bool; cosines, sines : MetalSpan) {
        fence(enc)
        let n = wide_dim(file)
        let dim = shape.dim
        let kvd = kv_dim(shape)
        let asked = decode ? rows : (rows + 31l) / 32l * 32l        // no row by itself behind a window's tiles: those read floats
        var wide = MulX(f32 = s.wide.f32 + uint64(first * n) * 4ul, half = s.wide.half + uint64(first * n) * 2ul, grouped = s.wide.grouped, sums = s.wide.sums)
        var inscope join_plan <- join_plans(asked, decode)
        convert(enc, join_plan, rows, n, wide)
        var inscope join_site <- [mul_site(join, dim, s.joined, dim)]
        multiply(enc, join_plan, join_site, n, wide)
        norm(enc, s.joined, join_norm, s.normed, asked, decode)
        for (y, l in layers, count()) {
            var inscope kv <- kv_plans(y, asked, decode)
            var inscope sites <- [mul_site(y.k, kvd, s.k, kvd), mul_site(y.v, kvd, s.v, kvd)]
            multiply(enc, kv, sites, dim, s.normed)
            for (r in runs) {
                store(enc, s, y, int64(l), r, first, cosines, sines)
            }
            fence(enc)
        }
        for (r in runs) {
            go_on(seen[r.slot], r.pos, shape.window)
            seen[r.slot].to = r.pos + r.rows
        }
    }

    //! a run's keys, normed and roped, and its values into layer `l` of its ring, in two pieces where it runs past the ring's end
    def store(enc : MetalComputeEncoder?; s : KeepSpans; y : DflashSpans; l : int64; r : DflashRun; first : int64; cosines, sines : MetalSpan) {
        let kvd = kv_dim(shape)
        let at = r.ring + uint64(l * shape.window * kvd) * 2ul
        var done = 0l
        while (done < r.rows) {
            let place = (r.pos + done) % shape.window
            let n = min(r.rows - done, shape.window - place)
            use_kernel(enc, *k, "MetalPfKvStoreF16_metal_pf_kv_store")
            bind(enc, 0, (s.k, s.v, cosines, sines, y.k_norm,
                PfKvStoreArgs(hs = uint(HEAD), kvd = uint(kvd), half = uint(HEAD / 2l), neox = 1u, norm = 1u, eps = shape.eps, row0 = uint(r.row0 - first + done), pos0 = uint(place)),
                at, at + ring_half()))
            go(enc, HEAD, 2l * shape.kv_heads, 1l, n)
            done += n
        }
    }

    //! `rows` rows a trunk layer made into its part of the wide rows from row `row0` on; `half` = a window's
    def take_layer(enc : MetalComputeEncoder?; part : int64; x : MetalSpan; row0, rows : int64; half : bool) {
        let to = (row0 * wide_dim(file) + part * shape.dim)
        use_kernel(enc, *k, half ? "metal_dflash_take_half" : "metal_dflash_take")
        bind(enc, 0, x)
        bind(enc, half ? 1 : 2, half ? window.wide.half + uint64(to) * 2ul : step.wide.f32 + uint64(to) * 4ul)
        bind_value(enc, half ? 2 : 3, dflash_take_args(rows, shape.dim, wide_dim(file), half ? DFLASH_HALF_SCALE : 1.0))
        go(enc, 64l, rows * shape.dim / 4l, 64l)
    }

    // ===== the block =====

    //! The drafts of a round's streams, `blocks` of them through the layers at a time
    def draft(enc : MetalComputeEncoder?; asks : array<BlockAsk>; table_in, table_out : MetalPlane) {
        let all = long_length(asks)
        for (a, i in asks, count()) {
            lay_block(a, int64(i))
        }
        var first = 0l
        while (first < all) {
            let n = min(all - first, blocks)
            encode_table_rows(enc, *k, table_in, block_of(b.tok, first, 1l), b.x, shape.dim, n * shape.rows)
            fence(enc)
            for (l in range64(shape.layers)) {
                let y & = unsafe(layers[l])
                let p & = unsafe(plans[(n - 1l) * shape.layers + l])
                attend(enc, y, p, l, asks, first, n)
                feed_forward(enc, y, p, n * shape.rows)
            }
            pick(enc, asks, first, n, table_out)
            first += n
        }
    }

    //! what the rows of the round's block `nth` are read by
    def lay_block(a : BlockAsk; nth : int64) {
        unsafe {
            var toks = reinterpret<uint?>(host_at(block_of(b.tok, nth, 1l)))
            for (r in range64(shape.rows)) {
                toks[r] = uint(r == 0l ? a.feed : shape.mask)
            }
        }
        rope_to(block_of(b.cosines, nth, shape.head / 2l), block_of(b.sines, nth, shape.head / 2l), a.pos, shape.rows)
        go_on(seen[a.slot], a.pos, shape.window)
    }

    //! a row's mix with the row before it in its block, `side` 0 into a sublayer and 1 out of it
    def mix(enc : MetalComputeEncoder?; x, y, base : MetalSpan; side, rows : int64) {
        use_kernel(enc, *k, "metal_dflash_conv")
        bind(enc, 0, (x, y, b.factors, base,
            GkDflashConvArgs(dim = uint(shape.dim), g = uint(shape.group), side = uint(side), convk = 2u, rows = uint(rows), blk = uint(shape.rows))))
        go(enc, 256l, rows * shape.dim, 256l)
        fence(enc)
    }

    def rope_heads(enc : MetalComputeEncoder?; x, weights : MetalSpan; heads, rows : int64; cosines, sines : MetalSpan) {
        use_kernel(enc, *k, "metal_pf_qkn_rope")
        bind(enc, 0, (x, x, x, x, cosines, weights, sines, cosines))
        bind(enc, 10, (x,
            GkQknRopeArgs(hs = uint(HEAD), half = uint(HEAD / 2l), neox = 1u, nh = uint(heads), eps = shape.eps, win = 1u,
            qrow = uint(heads * HEAD), cosrow = uint(HEAD / 2l), nreal = uint(rows))))
        go(enc, HEAD / 2l, heads, 1l, rows)
    }

    //! layer `l`'s attention of `n` blocks, from `first` on: each over its ring's rows that stand and its own
    def attend(enc : MetalComputeEncoder?; y : DflashSpans; p : DflashPlans; l : int64; asks : array<BlockAsk>; first, n : int64) {
        let rows = n * shape.rows
        let qd = q_dim(shape)
        let kvd = kv_dim(shape)
        let cosines = block_of(b.cosines, first, shape.head / 2l)
        let sines = block_of(b.sines, first, shape.head / 2l)
        norm(enc, b.x, y.attn_norm, b.normed, rows, true)
        var inscope factor_site <- [mul_site(y.attn_mix, mix_dim(shape), b.factors, mix_dim(shape))]
        multiply(enc, p.attn_mix, factor_site, shape.dim, b.normed)
        mix(enc, b.normed.f32, b.mixed.f32, y.attn_base, 0l, rows)
        convert(enc, p.qkv, rows, shape.dim, b.mixed)
        var inscope sites <- [mul_site(y.q, qd, b.q, qd), mul_site(y.k, kvd, b.k, kvd), mul_site(y.v, kvd, b.v, kvd)]
        multiply(enc, p.qkv, sites, shape.dim, b.mixed)
        rope_heads(enc, b.q, y.q_norm, shape.heads, rows, cosines, sines)
        rope_heads(enc, b.k, y.k_norm, shape.kv_heads, rows, cosines, sines)
        fence(enc)
        var merged = false
        for (nth in range64(n)) {
            let pieces = score_block(enc, l, asks[first + nth], nth)
            merged ||= pieces > 1l
        }
        fence(enc)
        if (merged) {
            for (nth in range64(n)) {
                merge_block(enc, asks[first + nth], nth)
            }
            fence(enc)
        }
        convert(enc, p.out, rows, qd, b.att)
        var inscope out_site <- [mul_site(y.o, shape.dim, b.out, shape.dim)]
        multiply(enc, p.out, out_site, qd, b.att)
        mix_into_x(enc, y.attn_base, rows)
    }

    def const parts_of(nth : int64) : MetalSpan => b.parts + uint64(nth * part_floats(shape)) * 4ul

    //! the pass's block `nth` over its keys, in so many pieces: more than one are still to be joined
    def score_block(enc : MetalComputeEncoder?; l : int64; a : BlockAsk; nth : int64) : int64 {
        let rows = shape.rows
        let lo = first_seen(seen[a.slot], shape, a.pos)
        let pieces = df_flash_pieces(lo, a.pos - lo)
        let kv_mul = shape.heads / shape.kv_heads
        let keys = a.ring + uint64(l * shape.window * kv_dim(shape)) * 2ul
        use_kernel(enc, *k, "metal_dflash_flash")
        bind(enc, 0, (b.q, b.k, b.v, keys, keys + ring_half(), pieces == 1l ? b.att.f32 : parts_of(nth),
            DfFlashArgs(rows = uint(rows), pos0 = uint(a.pos), lo = uint(lo), nctx = uint(a.pos - lo), w = uint(shape.window), nheads = uint(shape.heads), grp = uint(kv_mul),
            scale = 1.0 / sqrt(float(HEAD)), rbase = uint(nth * rows), pieces = uint(pieces), direct = pieces == 1l ? 1u : 0u, causal = shape.causal ? 1u : 0u)))
        metal_dispatch_threadgroups(enc, uint3(uint(pieces), uint(gk_dflash_attn_tile_wgs(rows, shape.heads, kv_mul, 1l)), 1u), uint3(128u, 1u, 1u))
        return pieces
    }

    def merge_block(enc : MetalComputeEncoder?; a : BlockAsk; nth : int64) {
        let rows = shape.rows
        let lo = first_seen(seen[a.slot], shape, a.pos)
        let pieces = df_flash_pieces(lo, a.pos - lo)
        return if (pieces == 1l)
        use_kernel(enc, *k, "metal_dflash_attn_merge")
        bind(enc, 0, (parts_of(nth), b.att.f32,         // `nctx` is not the keys there are: the merge counts its tiles off it, and this makes them `pieces`
            GkDflashAttnArgs(rows = uint(rows), pos0 = uint(a.pos), lo = uint(lo), nctx = uint(pieces * int64(GK_DFLASH_ATTN_TILE) - rows), w = uint(shape.window), hs = uint(HEAD),
            nheads = uint(shape.heads), grp = uint(shape.heads / shape.kv_heads), scale = 1.0 / sqrt(float(HEAD)), rbase = uint(nth * rows), causal = shape.causal ? 1u : 0u)))
        go(enc, 256l, shape.heads * rows, 1l)
    }

    def mix_into_x(enc : MetalComputeEncoder?; base : MetalSpan; rows : int64) {
        mix(enc, b.out, b.mixed.f32, base, 1l, rows)
        use_kernel(enc, *k, "MetalAdd_metal_ew2")
        bind(enc, 0, (b.x, b.mixed.f32, uint(rows * shape.dim), 1.0))
        go(enc, 64l, rows * shape.dim, 64l)
        fence(enc)
    }

    def feed_forward(enc : MetalComputeEncoder?; y : DflashSpans; p : DflashPlans; rows : int64) {
        norm(enc, b.x, y.ffn_norm, b.normed, rows, true)
        var inscope factor_site <- [mul_site(y.ffn_mix, mix_dim(shape), b.factors, mix_dim(shape))]
        multiply(enc, p.ffn_mix, factor_site, shape.dim, b.normed)
        mix(enc, b.normed.f32, b.mixed.f32, y.ffn_base, 0l, rows)
        convert(enc, p.gate_up, rows, shape.dim, b.mixed)
        var inscope sites <- [mul_site(y.gate, shape.ffn, b.gate.f32, shape.ffn), mul_site(y.up, shape.ffn, b.up, shape.ffn)]
        multiply(enc, p.gate_up, sites, shape.dim, b.mixed)
        use_kernel(enc, *k, rows > 2l ? "MetalSwigluHXT_metal_ew2" : "MetalSwigluHX_metal_ew2")
        bind(enc, 0, (b.gate.f32, b.up, uint(rows * shape.ffn)))
        bind(enc, 4, b.gate.half)
        if (rows > 2l) {
            bind(enc, 8, (uint(shape.ffn), b.gate.grouped, b.gate.sums))
        }
        go(enc, 64l, rows * shape.ffn, 64l)
        fence(enc)
        var inscope down_site <- [mul_site(y.down, shape.dim, b.out, shape.dim)]
        multiply(enc, p.down, down_site, shape.ffn, b.gate)
        mix_into_x(enc, y.ffn_base, rows)
    }

    //! The drafts of `n` blocks, from `first` on: the candidates of each row that drafts by the trunk's own output table, then a walk
    //! over a block's from the token it feeds
    def pick(enc : MetalComputeEncoder?; asks : array<BlockAsk>; first, n : int64; table_out : MetalPlane) {
        var rows = 0l
        for (nth in range64(n)) {
            let wanted = asks[first + nth].n
            let from = b.x + uint64((nth * shape.rows + 1l) * shape.dim) * 4ul
            if (n == 1l) {
                norm(enc, from, out_norm, b.drafted, wanted, true)
            } else {
                norm_floats(enc, from, out_norm, b.drafted.f32 + uint64(rows * shape.dim) * 4ul, wanted)
            }
            rows += wanted
        }
        fence(enc)
        var inscope own <- pick_plans(table_out.fmt, rows, n == 1l)
        convert(enc, own, rows, shape.dim, b.drafted)
        var inscope sites <- [mul_site(table_out, likely, b.logits, likely), mul_site(select, shape.rank, b.narrowed, shape.rank)]
        multiply(enc, own, sites, shape.dim, b.drafted)
        let slices = gk_dflash_topk_slices(likely)
        let top = gk_dflash_topk_args(likely, shape.top)
        use_kernel(enc, *k, "metal_dflash_topk_slices")
        bind(enc, 0, (b.logits, b.logits, b.slice_ids, b.slice_vals, top.slices))
        go(enc, 256l, slices * rows, 1l)
        fence(enc)
        use_kernel(enc, *k, "metal_dflash_topk_merge")
        bind(enc, 0, (b.slice_vals, b.slice_ids, b.ids, b.vals, top.merge))
        go(enc, 256l, rows, 1l)
        fence(enc)
        walk(enc, asks, first, n)
    }

    //! The draft of each row behind the one picked ahead of it. Where a block's `kept` is asked, its drafts are worth reading for as long as the product of
    //! their confidences is `least` at the least, the first always
    def walk(enc : MetalComputeEncoder?; asks : array<BlockAsk>; first, n : int64) {
        var row = 0l
        for (nth in range64(first, first + n)) {
            let lists = uint64(row * shape.top) * 4ul
            use_kernel(enc, *k, "metal_dflash_walk_split")
            bind(enc, 0, (block_of(b.tok, nth, 1l), b.narrowed + uint64(row * shape.rank) * 4ul, b.ids + lists, b.vals + lists, before.w, before.w, before.strips, before.strips,
                after.w, after.w, after.strips, after.strips))
            bind(enc, 12, (b.best + lists, b.confidence + lists,
                GkDflashWalkArgs(rank = uint(shape.rank), k = uint(shape.top), nd = uint(asks[nth].n), pfmt = uint(kq_walk_code(before.fmt)), nfmt = uint(kq_walk_code(after.fmt)))))
            go(enc, 256l, shape.top, 1l, asks[nth].n)
            row += asks[nth].n
        }
        fence(enc)
        row = 0l
        for (nth in range64(first, first + n)) {
            let lists = uint64(row * shape.top) * 4ul
            use_kernel(enc, *k, "metal_dflash_chase")
            bind(enc, 0, (block_of(b.tok, nth, 1l), b.ids + lists, b.best + lists, b.confidence + lists, asks[nth].to,
                DflashChaseArgs(nd = uint(asks[nth].n), k = uint(shape.top), cbase = asks[nth].sure, conf = asks[nth].kept.buf == null ? 0u : 1u)))
            go(enc, 32l, 1l, 1l)
            row += asks[nth].n
        }
        fence(enc)
        var counted = false
        for (nth in range64(first, first + n)) {
            continue if (asks[nth].kept.buf == null)
            counted = true
            use_kernel(enc, *k, "metal_dflash_depth")
            bind(enc, 0, (asks[nth].to, asks[nth].kept, DflashDepthArgs(nd = uint(asks[nth].n), cbase = asks[nth].sure, cut = least)))
            go(enc, 32l, 1l, 1l)
        }
        if (counted) {
            fence(enc)
        }
    }

    //! `x_free` = the norm ahead writes what the multiplies read
    def const pick_plans(scored : KqFmt; n : int64; x_free : bool) : array<MulPlan> =>
        <- [pick_mul(mul_ask(scored, likely, shape.dim, n, true, x_free), box), pick_mul(mul_ask(select.fmt, shape.rank, shape.dim, n, true, x_free), box)]

    // ===== what the passes share =====

    def multiply(enc : MetalComputeEncoder?; asks : array<MulPlan>; sites : array<MulSite>; n : int64; x : MulX) {
        encode_muls(enc, *k, asks, sites, n, x, muls)
        fence(enc)
    }

    //! rows of floats into the forms the plans read beside them
    def convert(enc : MetalComputeEncoder?; asks : array<MulPlan>; rows, n : int64; x : MulX) {
        var done = XForm.f32
        for (p in asks) {
            if (p.convert && p.x != done && p.x != XForm.f32) {
                encode_convert(enc, *k, p, rows, n, x)
                done = p.x
            }
        }
        fence(enc)
    }

    //! `rows` rows normed, in every form a pass multiplies so many in
    def norm(enc : MetalComputeEncoder?; x, weights : MetalSpan; to : MulX; rows : int64; decode : bool) {
        let grouped = decode && rows > 2l
        use_kernel(enc, *k, grouped ? "MetalRmsNormHXT_metal_rmsnorm" : "MetalRmsNormHX_metal_rmsnorm")
        bind(enc, 0, (x, weights, to.f32, uint(shape.dim), shape.eps))
        bind(enc, 5, to.half)
        if (grouped) {
            bind(enc, 6, (to.grouped, to.sums))
        }
        go(enc, decode ? norm_threads(shape.dim) : 256l, rows, 1l)
        fence(enc)
    }

    //! ... as floats alone
    def norm_floats(enc : MetalComputeEncoder?; x, weights, to : MetalSpan; rows : int64) {
        use_kernel(enc, *k, "MetalRmsNorm_metal_rmsnorm")
        bind(enc, 0, (x, weights, to, uint(shape.dim), shape.eps))
        go(enc, norm_threads(shape.dim), rows, 1l)
    }

    // ===== at load =====

    def lay_weights(var w : MetalWeights; from : int; scored : KqFmt) {
        join = plane_at(w, from + file.join)
        join_norm = norm_at(w, from + file.join_norm)
        out_norm = norm_at(w, from + file.out_norm)
        select = plane_at(w, from + file.select)
        before = plane_at(w, from + file.before)
        after = plane_at(w, from + file.after)
        layers <- [for (l in file.layers); DflashSpans(attn_norm = norm_at(w, from + l.attn_norm), ffn_norm = norm_at(w, from + l.ffn_norm),
            q = plane_at(w, from + l.q), k = plane_at(w, from + l.k), v = plane_at(w, from + l.v), o = plane_at(w, from + l.o),
            q_norm = norm_at(w, from + l.q_norm), k_norm = norm_at(w, from + l.k_norm), attn_mix = plane_at(w, from + l.attn_mix), attn_base = norm_at(w, from + l.attn_base),
            ffn_mix = plane_at(w, from + l.ffn_mix), ffn_base = norm_at(w, from + l.ffn_base), gate = plane_at(w, from + l.gate), up = plane_at(w, from + l.up), down = plane_at(w, from + l.down))]
        blocks = 1l
        while (blocks < TEAM && all_read_once(scored, blocks + 1l)) {
            blocks++
        }
        plans |> clear()
        plans |> reserve(blocks * shape.layers)
        for (n in range64(1l, blocks + 1l)) {
            for (y in layers) {
                var inscope p <- block_plans(y, n * shape.rows)
                plans |> emplace(p)
            }
        }
    }

    //! a layer's over `rows` rows
    def const block_plans(y : DflashSpans; rows : int64) : DflashPlans {
        let s = shape
        return <- DflashPlans(attn_mix <- [plan(y.attn_mix.fmt, mix_dim(s), s.dim, rows, true)],
            qkv <- [plan(y.q.fmt, q_dim(s), s.dim, rows, false), plan(y.k.fmt, kv_dim(s), s.dim, rows, false), plan(y.v.fmt, kv_dim(s), s.dim, rows, false)],
            out <- [plan(y.o.fmt, s.dim, q_dim(s), rows, false)], ffn_mix <- [plan(y.ffn_mix.fmt, mix_dim(s), s.dim, rows, true)],
            gate_up <- [plan(y.gate.fmt, s.ffn, s.dim, rows, false), plan(y.up.fmt, s.ffn, s.dim, rows, false)],
            down <- [plan(y.down.fmt, s.dim, s.ffn, rows, true)])
    }

    def const plan(fmt : KqFmt; d, n, rows : int64; x_free : bool) : MulPlan => <- pick_mul(mul_ask(fmt, d, n, rows, true, x_free), box)

    //! a layer's plans, a group of multiplies at a time
    def const each_block_plan(p : DflashPlans; blk : block<(asks : array<MulPlan>) : void>) {
        invoke(blk, p.attn_mix)
        invoke(blk, p.qkv)
        invoke(blk, p.out)
        invoke(blk, p.ffn_mix)
        invoke(blk, p.gate_up)
        invoke(blk, p.down)
    }

    //! every multiply of `n` blocks together reads its weights once, and so do those that pick as many rows' tokens, over a table in `scored`
    def const all_read_once(scored : KqFmt; n : int64) : bool {
        var inscope asks <- pick_plans(scored, n * shape.rows, true)
        var once = read_once(asks)
        for (y in layers) {
            var inscope p <- block_plans(y, n * shape.rows)
            each_block_plan(p) $(group) {
                once &&= read_once(group)
            }
        }
        return once
    }

    //! `rows` = the rows multiplied at a time, `most` = a pass's, `turns` = the sets of them the host has at once
    def lay_keep(var m : MetalBump; rows, most, turns : int64; decode : bool) : KeepSpans {
        var s : KeepSpans   // nolint:STYLE013 - each span starts where the take before it ended: a constructor's argument order is undefined
        s.wide = decode ? take_rows(m, most, wide_dim(file), true) : MulX(half = take(m, uint64((most + 32l) * wide_dim(file)) * 2ul))
        s.joined = take_floats(m, rows, shape.dim)
        s.normed = take_rows(m, rows, shape.dim, decode)
        s.k = take_floats(m, rows, kv_dim(shape))
        s.v = take_floats(m, rows, kv_dim(shape))
        s.cosines = take_floats(m, turns * most, shape.head / 2l)
        s.sines = take_floats(m, turns * most, shape.head / 2l)
        return s
    }

    def lay_scratch(var m : MetalBump; window_rows, most : int64) {
        step_rows = most
        let n = step_room(blocks * shape.rows, box)
        let s = shape
        step = lay_keep(m, most, most, TURNS, true)
        window = lay_keep(m, KEEP, window_rows, 1l, false)
        b.tok = take_floats(m, TEAM, s.rows)
        b.cosines = take_floats(m, TEAM * s.rows, s.head / 2l)
        b.sines = take_floats(m, TEAM * s.rows, s.head / 2l)
        b.x = take_floats(m, n, s.dim)
        b.normed = take_rows(m, n, s.dim, true)
        b.factors = take_floats(m, n, mix_dim(s))
        b.mixed = take_rows(m, n, s.dim, true)
        b.q = take_floats(m, n, q_dim(s))
        b.k = take_floats(m, n + DF_FLASH_STEP, kv_dim(s))
        b.v = take_floats(m, n + DF_FLASH_STEP, kv_dim(s))
        b.parts = take_floats(m, blocks, part_floats(s))
        b.att = take_rows(m, n, q_dim(s), true)
        b.gate = take_rows(m, n, s.ffn, true)
        b.up = take_floats(m, n, s.ffn)
        b.out = take_floats(m, n, s.dim)
        b.drafted = take_rows(m, most, s.dim, true)
        b.logits = take_floats(m, most, likely)
        b.narrowed = take_floats(m, most, s.rank)
        b.slice_ids = take_floats(m, most * gk_dflash_topk_slices(likely), s.top)
        b.slice_vals = take_floats(m, most * gk_dflash_topk_slices(likely), s.top)
        b.ids = take_floats(m, most, s.top)
        b.vals = take_floats(m, most, s.top)
        b.best = take_floats(m, most, s.top)
        b.confidence = take_floats(m, most, s.top)
    }

    //! the plans of what keeps `rows` rows of the trunk's, a step's or a window's, a group of multiplies at a time
    def const each_keep_plan(rows : int64; decode : bool; blk : block<(asks : array<MulPlan>) : void>) {
        var inscope join_plan <- join_plans(rows, decode)
        invoke(blk, join_plan)
        for (y in layers) {
            var inscope kv <- kv_plans(y, rows, decode)
            invoke(blk, kv)
        }
    }

    //! ... of every pass there is
    def const each_plans(scored : KqFmt; most : int64; blk : block<(asks : array<MulPlan>) : void>) {
        for (p in plans) {
            each_block_plan(p, blk)
        }
        for (n in range64(1l, blocks == 1l ? shape.rows : most)) {
            var inscope asks <- pick_plans(scored, n, true)
            invoke(blk, asks)
        }
        for (rows in range64(1l, most + KEEP / 32l + 1l)) {
            each_keep_plan(rows <= most ? rows : (rows - most) * 32l, rows <= most, blk)
        }
    }

    //! a round of `rows` rows reads its weights once
    def const rows_read_once(scored : KqFmt; rows : int64) : bool {
        var inscope asks <- pick_plans(scored, rows, true)
        var once = read_once(asks)
        each_keep_plan(rows, true) $(group) {
            once &&= read_once(group)
        }
        return once
    }

    //! what its weights go the slow way for, a line each
    def const slow_paths(scored : KqFmt; most : int64) : array<string> {
        var inscope gaps : table<KqFmt; MulHas>
        each_plans(scored, most) $(asks) {
            note_missing(gaps, asks)
        }
        var out : array<string>
        out |> reserve(length(gaps))
        for (f in keys(gaps)) {
            for (why in missing_words(gaps?[f] ?? MulHas())) {
                out |> push("the block drafter's {format_name(f)}: {why}")
            }
        }
        return <- out
    }
}

//! what the drafter's passes run beside the kernels the trunk's driver has
def add_dflash_kernels(var k : MetalKit; f : DflashFile) {
    for (x in formats_of(f.weights)) {
        kit_add_format(k, x)
    }
    race_stems(kit_add, k, metal_pf_qkn_rope_msl)
    race_stems(kit_add, k, metal_dflash_conv_msl)
    race_stems(kit_add, k, metal_dflash_flash_msl)
    race_stems(kit_add, k, metal_dflash_attn_merge_msl)
    race_stems(kit_add, k, metal_dflash_topk_slices_msl)
    race_stems(kit_add, k, metal_dflash_topk_merge_msl)
    race_stems(kit_add, k, metal_dflash_walk_split_msl)
    race_stems(kit_add, k, metal_dflash_chase_msl)
    race_stems(kit_add, k, metal_dflash_depth_msl)
    race_stems(kit_add, k, metal_dflash_take_msl)
    race_stems(kit_add, k, metal_dflash_take_half_msl)
}

//! what these kernels lack for a file that could draft
def private refuse_dflash_metal(f : DflashFile) : string {
    let s & = unsafe(f.shape)
    if (s.head != HEAD) return "a head of {s.head} values: {HEAD} is served"
    if (s.window % DF_FLASH_STEP != 0l) return "a window of {s.window} positions: a multiple of {DF_FLASH_STEP} is served"
    if (s.rows > ROWS_A_PASS) return "a block of {s.rows} rows: {ROWS_A_PASS} are served"
    if (s.top > int64(GK_DFLASH_SEL_K) || !kq_walk_fits(s.rank, s.top)) return "a selector of {s.top} candidates and {s.rank} values"
    for (book in [f.before, f.after]) {
        let p & = unsafe(f.weights.planes[book])
        if (kq_walk_code(p.fmt) < 0 || s.rank % kq_elems(p.fmt) != 0l) return "a selector's table of {format_name(p.fmt)} in rows of {s.rank}"
        if (p.scale != 1.0) return "a selector's table has a scale of its own beside it"
    }
    return refuse_planes(f.weights)
}

//! the plan of the join's multiply: a step's rows are there as floats, a window's as halves alone
def private join_plan(fmt : KqFmt; f : DflashFile; rows : int64; decode : bool; box : BoxPicks) : MulPlan {
    var ask = mul_ask(fmt, f.shape.dim, wide_dim(f), rows, decode, !decode)
    ask.halves = !decode
    return <- pick_mul(ask, box)
}

//! "" = this box multiplies the join's weights by half floats, the one form a prefill pass's rows are kept in
def refuse_join(f : DflashFile; box : BoxPicks) : string {
    let join = f.weights.planes[f.join].fmt
    let plan <- join_plan(join, f, KEEP, false, box)
    return "" if (plan.x == XForm.half)
    let halves = refuse_halves(box)
    let why = empty(halves) ? "weights of {format_name(join)} are not multiplied by half floats here" : halves
    return "{base_name(f.path)}: {why}"
}

//! the DFlash file the settings name, for `trunk`; `why` = what keeps it from drafting there. With none named, or no drafts wanted, `path` is empty
def open_dflash_metal(how : LlmSettings; trunk : Qwen35Shape) : DflashFile {
    var f : DflashFile
    return <- f if (how.drafts == 0l || !is_dflash(how.drafter))
    f <- open_dflash(how.drafter, trunk)
    if (empty(f.why)) {
        let why = refuse_dflash_metal(f)
        f.why = empty(why) ? refuse_join(f, box_picks()) : "{base_name(how.drafter)}: {why}"
    }
    return <- f
}

def dflash_image(f : DflashFile) : string => image_path(f.path, IMAGE)
def dflash_image_ready(f : DflashFile) : bool => empty(f.path) || image_ready(f.weights, f.path, IMAGE)
def bake_dflash(f : DflashFile) : string => dflash_image_ready(f) ? "" : bake_image(f.weights, f.path, IMAGE)
def serve_dflash(var f : DflashFile) : string => needs_image(f.weights) ? serve_image(f.weights, f.path, IMAGE) : ""
