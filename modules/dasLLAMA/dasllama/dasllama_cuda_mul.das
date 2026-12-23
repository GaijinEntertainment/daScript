options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_cuda_mul shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_convert   // kq_transcode_units
require dasllama/dasllama_cuda_classes public
require dasllama/dasllama_cuda_classes_rows public
require dasllama/dasllama_cuda_common public
require dasllama/dasllama_cuda_pick public
require dasllama/dasllama_env   // g_env_vulkan: the card's knobs
require dasllama/dasllama_gemm_schema   // the device blocks of a format
require dasllama/dasllama_gguf   // kq_disk_bytes
require dasllama/dasllama_gpu_knee
require dasllama/dasllama_kqformat
require dasllama/dasllama_layout   // kq_gather_rows_dev
require dasllama/dasllama_math   // reserve_resize
require dasllama/dasllama_mint_only public
require dasllama/dasllama_par
require daslib/math_bits
require math

//! A CUDA driver's weights on the card, and the multiply every driver runs over them. A `CudKit` is the caller's, for the one stream
//! it names, and so is every buffer. Launches run in the order they are made: nothing here waits or fences. No call asks a driver to
//! know a format:
//!
//!     var k <- make_cud_kit(2048l)                                // the card, its kernels, the rows of a prefill window
//!     let lay <- lay_cud_planes(sizes)                            // where each plane goes in one block of lay.bytes
//!     bake_cud_plane(f, disk, d, n, quants, scales)               // a GGUF tensor as the card reads it
//!     put_cud_plane(k, w, quants, scales)
//!     let m = cud_mul(k, n, [(w = q, d = 1024l), (w = v, d = 256l)])          // planes that multiply one x, at load
//!     land_cud_kit(k)                                             // after the last of them
//!     refuse_mul(k, m, 8l), refuse_norm(n)                        // why they cannot be served, "" = they can
//!     let to = take_x(b, rows, n, mul_forms_most(k, m, most))     // room for x in every form a pass of up to `most` rows reads
//!     let forms = mul_forms(k, m, run)                            // `run`: step_rows(r) or window_rows(r)
//!     norm_rows(s, x, 0ul, norm, n, run, eps, forms, to)       // the launch ahead writes those forms
//!     run_mul(s, k, m, run, to, ys, scratch)                      // scratch: mul_scratch(k, m) bytes, one for all
//!
//! A new format is a `kq_desc` row and its kernels in the ladders of `dasllama_cuda_classes`.

//! the rows of one pass: a decode step's, a stream each, or a prefill window's
struct CudRun {
    rows : int64
    step : bool
}

def step_rows(rows : int64) : CudRun => CudRun(rows = rows, step = true)
def window_rows(rows : int64) : CudRun => CudRun(rows = rows)

//! the rows a window's buffers have room for
def padded_rows(rows : int64) : int64 => (rows + WINDOW_PAD - 1l) / WINDOW_PAD * WINDOW_PAD

//! a weight plane on the card, `d` rows of `n` values
struct CudPlane {
    fmt : KqFmt
    d : int64
    n : int64
    quants : uint64
    scales : uint64
}

let private LINE = 256ul
let private LINE_BLOCKS = 128l          //!< a plane starts on a whole one of these, so both its addresses are on the kernels' widest load

def private lined(bytes : uint64) : uint64 => bytes + LINE - 1ul & ~(LINE - 1ul)

//! where planes go in one block of card memory, their addresses from its start
struct CudLayout {
    planes : array<CudPlane>
    bytes : uint64
}

//! places for planes of `sizes`, those of one format side by side: a step multiplies neighbours in one launch
def lay_cud_planes(sizes : array<tuple<fmt : KqFmt; d : int64; n : int64>>) : CudLayout {
    var lay = CudLayout()
    lay.planes |> resize(length(sizes))
    for (f in cud_formats()) {
        let b = dev_block_bytes(f)
        var blocks = 0l
        for (s, p in sizes, lay.planes) {
            continue if (s.fmt != f)
            p = CudPlane(fmt = f, d = s.d, n = s.n, quants = lay.bytes + uint64(blocks * b.qsb), scales = uint64(dev_scale_off(b, blocks)))
            blocks += (kq_blocks_for(s.n, s.d, f) + LINE_BLOCKS - 1l) / LINE_BLOCKS * LINE_BLOCKS
        }
        let scales_at = lay.bytes + lined(uint64(blocks * b.qsb))
        for (p in lay.planes) {
            p.scales += p.fmt == f && p.n != 0l ? scales_at : 0ul
        }
        lay.bytes = scales_at + lined(uint64(dev_scale_bytes(b, blocks)))
    }
    return <- lay
}

//! the plane, `base` bytes further
def at_base(p : CudPlane; base : uint64) : CudPlane {
    var q = p
    q.quants += base
    q.scales += base
    return q
}

//! the formats the card's kernels multiply
def cud_formats : array<KqFmt> => <- [for (slot in range(KQ_FMT_COUNT)); kq_fmt_of_slot(slot); where cud_serves(kq_fmt_of_slot(slot))]

def cud_serves(f : KqFmt) : bool => f != KqFmt.mx4 && !kq_mlx_affine(f)

//! a GGUF tensor's blocks at `disk`, `d` rows of `n` values, as the card reads them, on the job threads where there are any. `scale`
//! is the file's own factor for the whole tensor: an NVFP4 plane alone has a place for one
[mint_only(root = true, description = "this bakes a GGUF tensor's blocks into a CUDA weight plane")]
def bake_cud_plane(f : KqFmt; disk : uint8 const?; d, n : int64; var quants, scales : array<uint8>; scale : float = 1.0) {
    if (scale != 1.0 && f != KqFmt.nv4) {
        panic("dasLLAMA cuda: a {f} plane has no place for a tensor's own scale")
    }
    let bytes = dev_rows_bytes(f, n, d)
    let b = dev_block_bytes(f)
    let sb = kq_sb(f)                   // a superblock's rows are laid out once more, in the card's order
    let units = d * n / kq_group_elems(f)
    let from = kq_disk_bytes(f, kq_group_elems(f))
    let q = b.sgroup * (sb ? kq_qsb(f) : b.qsb)
    let s = sb ? kq_sbytes(f, b.sgroup) : b.ssb
    quants |> reserve_resize(bytes.q)
    scales |> reserve_resize(bytes.s)
    var inscope file_quants, file_scales : array<uint8>
    file_quants |> reserve_resize(sb ? units * q : 0l)
    file_scales |> reserve_resize(sb ? units * s : 0l)
    unsafe {
        var qp = sb ? addr(file_quants[0]) : addr(quants[0])
        var sp = sb ? addr(file_scales[0]) : addr(scales[0])
        let piece = 1024l
        let pieces = int((units + piece - 1l) / piece)
        maybe_parallel_for(0, pieces, is_job_que_available() ? min(pieces, 64) : 1) $(p0, p1) {
            unsafe {
                let u0 = int64(p0) * piece
                let u1 = min(int64(p1) * piece, units)
                if (f == KqFmt.q8) {
                    for (u in range64(u0, u1)) {
                        memcpy(sp + u * s, disk + u * from, s)
                        memcpy(qp + u * q, disk + u * from + s, q)
                    }
                } else {
                    kq_transcode_units(f, disk, qp, sp, u0, u1, from, q, s)
                }
            }
        }
        if (sb) {
            let factor <- [float_bits_to_uint(scale)]
            kq_gather_rows_dev(f, addr<uint8 const?>(file_quants[0]), addr<uint8 const?>(file_scales[0]), n, d, d, quants, scales, 0l, 0l, factor)
        }
    }
}

//! a baked plane's bytes onto the card
def put_cud_plane(k : CudKit; w : CudPlane; quants, scales : uint8 const?) : bool {
    let bytes = dev_rows_bytes(w.fmt, w.n, w.d)
    unsafe {
        return (cuda_memcpy_htod(w.quants, reinterpret<void?>(quants), uint64(bytes.q), k.stream)
            && cuda_memcpy_htod(w.scales, reinterpret<void?>(scales), uint64(bytes.s), k.stream))
    }
}

//! the card, what it measured, and the small tables the multiplies' launches read
struct CudKit {
    err : string                    //!< why the card does not serve; "" = it does
    @do_not_delete stream : void?
    box : CudPicks = CudPicks()
    window : int64                  //!< the most rows of a prefill window
    words : array<uint>             //!< the table, until `land_cud_kit`
    tables : uint64
    map_at : int64                  //!< the word its zeros start at: every workgroup of a window is on the tile record it is handed
    map_words : int64
}

let private PAIR_AT = 0l                //!< the words of a plane that is a launch's own: block 0 of it, block 0 of x
let private COUNT_AT = 4l               //!< a counter the fused residual step counts its workgroups with, and leaves at zero
let private TILES_AT = 8l               //!< a tile record for every 32 rows a window may have: its first block, its first row, its rows

def private tile_record(rows : int64) : int64 => TILES_AT + (rows / 32l - 1l) * 4l

def card_picks : CudPicks =>
    CudPicks(cores = int64(g_cud.sm_count), fp4 = g_cud.sm >= FP4_RUNG_SM, split_tiles = cud_split_k_tgs(), split_bytes = cud_mmq_split_tgs(),
        use_bytes = g_env_vulkan.cuda_mmq, cores_narrow = cud_alt(CUD_ALT_ROWS_MMA_NARROW), cores32 = cud_alt(CUD_ALT_ROWS_MMA32))

//! every kernel compiled and loaded: a captured graph loads none
def make_cud_kit(window : int64) : CudKit {
    var k = CudKit(window = padded_rows(window))
    if (!cud_init()) {
        k.err = empty(g_cud.why) ? "the card's context does not bind to this thread" : g_cud.why
        return <- k
    }
    k.stream = g_cud.stream
    k.box = card_picks()
    let failed <- cud_ensure_all()
    if (!empty(failed)) {
        k.err = "{length(failed)} kernels did not compile, {failed[0]} the first"
    } elif (cud_kq_grid() == 0ul) {
        k.err = "no room for the codebooks: {cuda_last_error()}"
    }
    k.words |> resize(TILES_AT + k.window / 32l * 4l)
    for (tiles in range64(1l, k.window / 32l + 1l)) {
        k.words[tile_record(tiles * 32l) + 2l] = uint(tiles * 32l)
    }
    return <- k
}

def finalize(var k : CudKit) {
    if (k.tables != 0ul && g_cud.ready) {
        cuda_mem_free(k.tables)
    }
    k.tables = 0ul
    delete k.words
}

//! the table onto the card: no multiply runs before it, and none is made after it. "" = it is there
def land_cud_kit(var k : CudKit) : string {
    k.map_at = long_length(k.words)
    k.words |> resize(k.map_at + k.map_words)
    k.tables = buf_upload(k.words, k.stream)
    return k.tables != 0ul && cud_sync() ? "" : "no room for the multiplies' tables: {cuda_last_error()}"
}

//! planes that multiply the same rows of `n` values. `pairs` is where a step's one launch over all of them finds the plane of
//! each `piece` of its output rows; 0 pieces = a launch each
struct CudMul {
    n : int64
    planes : array<CudPlane>
    pieces : int64
    piece : int64
    first : int
    pairs : int64
}

let private PIECES_MOST = 16l

def private common_rows(planes : array<CudPlane>) : int64 {
    var a = planes[0].d
    for (p in planes) {
        var b = p.d
        while (b != 0l) {
            let rest = a % b
            a = b
            b = rest
        }
    }
    return a
}

//! the blocks from `from` to `to`, one block of card memory holding both; -1 = no launch reaches one from the other
def private blocks_between(from, to : CudPlane) : int64 {
    return -1l if (to.fmt != from.fmt || to.quants < from.quants || to.scales < from.scales)
    let b = dev_block_bytes(from.fmt)
    let blocks = int64(to.quants - from.quants) / b.qsb
    return (blocks * b.qsb == int64(to.quants - from.quants) && blocks % b.sgroup == 0l && blocks < 1l << 32l
        && uint64(dev_scale_off(b, blocks)) == to.scales - from.scales) ? blocks : -1l
}

def private join_planes(var k : CudKit; var m : CudMul) {
    return if (length(m.planes) < 2)
    let piece = common_rows(m.planes)
    var rows = 0l
    var first = 0
    for (p, i in m.planes, count()) {
        rows += p.d
        first = p.quants < m.planes[first].quants ? i : first
    }
    return if (rows / piece > PIECES_MOST)
    var pairs : array<uint>
    pairs |> reserve(rows / piece * 2l + 2l)
    for (p in m.planes) {
        let at = blocks_between(m.planes[first], p)
        return if (at < 0l)
        for (i in range64(p.d / piece)) {
            pairs |> push(uint(at + kq_blocks_for(m.n, i * piece, p.fmt)))
            pairs |> push(0u)
        }
    }
    pairs |> resize((long_length(pairs) + 3l) / 4l * 4l)
    m.pieces = rows / piece
    m.piece = piece
    m.first = first
    m.pairs = long_length(k.words)
    k.words |> push_from(pairs)
}

def cud_ask(f : KqFmt; d, n : int64; run : CudRun) : CudAsk {
    var has : CudHas
    has.cores = cud_rows_mma_stamped(int(f))
    has.fp4 = f == KqFmt.nv4
    has.bytes = kq_mmq_leaf(f) && f != KqFmt.nv4
    has.bytes_sums = kq_mmq_min(f)
    has.bytes_unsure = kq_mmq_raced(f)
    return CudAsk(fmt = f, has = has, d = d, n = n, rows = run.rows, step = run.step)
}

def plan_of(k : CudKit; p : CudPlane; run : CudRun) : CudPlan => pick_cud_mul(cud_ask(p.fmt, p.d, p.n, run), k.box)

//! the runs of up to `most.rows` whose plans differ: every step, and a window at each whole tile and under one
def private each_run(most : CudRun; blk : block<(run : CudRun) : void>) {
    let grain = most.step ? 1l : 32l
    for (i in range64(1l, (most.rows + grain - 1l) / grain + 1l)) {
        invoke(blk, CudRun(rows = i * grain, step = most.step))
        if (!most.step && i == 1l) {
            invoke(blk, window_rows(1l))
        }
    }
}

//! made at load, before `land_cud_kit`
def cud_mul(var k : CudKit; planes : array<CudPlane>) : CudMul {
    var m = CudMul(n = planes[0].n, planes := planes)
    join_planes(k, m)
    each_run(window_rows(k.window)) $(run) {
        for (p in planes) {
            k.map_words = max(k.map_words, plan_of(k, p, run).groups)
        }
    }
    return <- m
}

//! the forms of x the planes read
def mul_forms(k : CudKit; m : CudMul; run : CudRun) : CudForms {
    var forms : CudForms
    for (p in m.planes) {
        forms |= plan_of(k, p, run).x
    }
    return forms
}

//! the forms of x any pass of up to `most.rows` reads
def mul_forms_most(k : CudKit; m : CudMul; most : CudRun) : CudForms {
    var forms : CudForms
    each_run(most) $(run) {
        forms |= mul_forms(k, m, run)
    }
    return forms
}

//! the bytes of partial sums any window of these planes takes
def mul_scratch(k : CudKit; m : CudMul) : uint64 {
    var bytes = 0ul
    each_run(window_rows(k.window)) $(run) {
        for (p in m.planes) {
            bytes = max(bytes, plan_of(k, p, run).partial)
        }
    }
    return bytes
}

//! "" = there is a kernel for every plane, a step of up to `step` rows and any window
def refuse_mul(k : CudKit; m : CudMul; step : int64) : string {
    for (p in m.planes) {
        if (!cud_serves(p.fmt)) return "no CUDA kernels multiply {p.fmt} weights"
        if (plan_of(k, p, step_rows(step)).form == CudForm.none) return "no CUDA kernel multiplies {step} rows of {p.n} values"
        if (plan_of(k, p, window_rows(k.window)).form == CudForm.none) return "no CUDA kernel multiplies a prompt's rows of {p.n} values"
    }
    return ""
}

//! "" = the card norms rows of `n` values: its kernels keep a whole row in shared memory
def refuse_norm(n : int64) : string => n > RDEC_AR_MAX_DIM ? "no CUDA kernel norms rows of {n} values: up to {RDEC_AR_MAX_DIM} are normed" : ""

//! the kernels these planes go without, by format
def note_missing(var gaps : table<KqFmt; CudHas>; k : CudKit; m : CudMul; step : int64) {
    for (p in m.planes) {
        let missing = plan_of(k, p, step_rows(step)).missing | plan_of(k, p, window_rows(k.window)).missing
        if (uint(missing) != 0u) {
            gaps[p.fmt] = (gaps?[p.fmt] ?? CudHas()) | missing
        }
    }
}

//! what a model goes the slow way for, a line each
def missing_lines(gaps : table<KqFmt; CudHas>) : array<string> {
    var out : array<string>
    for (f in cud_formats()) {
        out |> push_from([for (why in cud_missing_words(gaps?[f] ?? CudHas())); "{f}: {why}"])
    }
    return <- out
}

//! rows a multiply reads, in the forms the launch ahead wrote
struct CudX {
    floats : uint64
    q8 : uint64
    q8_scales : uint64
    q8_sums : uint64
    q8k : uint64
    q8k_scales : uint64
    half : uint64
    fp4 : uint64
    fp4_codes : uint64
    fp4_scales : uint64
    q8_lanes : uint64[3]            //!< the quants, their scales, their sums
    q8k_lanes : uint64[3]
}

//! hands out 256-byte lines of one block of card memory; from address 0 it only counts
struct CudBump {
    base : uint64
    bytes : uint64
}

def take(var b : CudBump; bytes : uint64) : uint64 {
    let at = b.base + b.bytes
    b.bytes += lined(bytes)
    return at
}

def take_floats(var b : CudBump; rows, n : int64) : uint64 => take(b, uint64(rows) * uint64(n) * 4ul)

def private take_lanes(var b : CudBump; rows, n : int64) : uint64[3] {
    let sets = uint64(rows_mma_feed_sets(rows))
    let one = rows_mma_feed_set_bytes(n)
    let quants = take(b, uint64(one.q) * sets)
    let scales = take(b, uint64(one.s) * sets)
    return fixed_array(quants, scales, take(b, uint64(one.m) * sets))
}

//! room for `rows` rows of `n` values in each of `forms`, and for the floats Q8_K rows are made from
def take_x(var b : CudBump; rows, n : int64; forms : CudForms) : CudX {
    var x = CudX()
    let values = uint64(rows) * uint64(n)
    if (forms.floats || forms.q8k) {
        x.floats = take(b, values * 4ul)
    }
    if (forms.q8) {
        x.q8 = take(b, values)
        x.q8_scales = take(b, values / 8ul)
    }
    if (forms.q8_sums) {
        x.q8_sums = take(b, values / 8ul)
    }
    if (forms.q8k) {
        x.q8k = take(b, values)
        x.q8k_scales = take(b, values / 64ul)
    }
    if (forms.half) {
        x.half = take(b, values * 2ul)
    }
    if (forms.fp4) {
        x.fp4 = take(b, values / uint64(FP4_NIBBLES_PER_BYTE))
        x.fp4_codes = take(b, values / uint64(NV4_FEED_STRIP))
        x.fp4_scales = take(b, uint64(rows) * 4ul)
    }
    if (forms.q8_lanes) {
        x.q8_lanes = take_lanes(b, rows, n)
    }
    if (forms.q8k_lanes) {
        x.q8k_lanes = take_lanes(b, rows, n)
    }
    return x
}

//! x's floats into its other `forms`
def convert_rows(var s : void?; x : CudX; forms : CudForms; n : int64; run : CudRun) {
    let values = run.rows * n
    if (forms.half) {
        enc_tower_clamp_cvt_cls(s, fixed_array(x.floats, x.half), gk_f16_rows_args(uint(values)), rq_wgs(false, values))
    }
    if (forms.fp4) {
        enc_fp4_rows(s, fixed_array(x.floats, x.fp4, x.fp4_codes, x.fp4_scales), Fp4RowsArgs(k = uint(n)), run.rows)
    }
    if (forms.q8) {
        let pc = RqArgs(nblk = uint(values / 32l), feed_units = uint(n / 32l))
        let groups = rq_wgs(false, values)
        if (forms.q8_lanes) {
            enc_cls_dn_rq_feed(s, fixed_array(x.floats, x.q8, x.q8_scales, x.q8_lanes[0], x.q8_lanes[1], x.q8_lanes[2]), pc, groups)
        } elif (forms.q8_sums) {
            enc_cls_dn_rq_sum(s, fixed_array(x.floats, x.q8, x.q8_scales, x.q8_sums), pc, groups)
        } else {
            enc_cls_dn_rq(s, fixed_array(x.floats, x.q8, x.q8_scales), pc, groups)
        }
    }
    if (forms.q8k) {
        let pc = RqArgs(nblk = uint(values / 256l), feed_units = uint(n / 256l))
        let groups = rq_wgs(true, values)
        if (forms.q8k_lanes) {
            enc_cls_q8k_rq_feed(s, fixed_array(x.floats, x.q8k, x.q8k_scales, x.q8k_lanes[0], x.q8k_lanes[1], x.q8k_lanes[2]), pc, groups)
        } else {
            enc_cls_q8k_rq(s, fixed_array(x.floats, x.q8k, x.q8k_scales), pc, groups)
        }
    }
}

//! the forms of one row a launch norms and stores without a second one
def private norm_one_row(var s : void?; x, more, norm : uint64; pc : GkAddRmsArgs; forms : CudForms; to : CudX) : bool {
    var quants = forms
    quants.floats = false
    if (quants == CudForms.q8) {
        if (forms.floats) {
            enc_cls_ar_rqx(s, fixed_array(x, more, norm, to.q8, to.q8_scales, to.floats), pc, 1l)
        } else {
            enc_cls_ar_rq_b(s, fixed_array(x, more, norm, to.q8, to.q8_scales), pc, 1l)
        }
        return true
    }
    return false if (quants != CudForms.q8k)
    if (forms.floats) {
        enc_cls_ar_rqkx(s, fixed_array(x, more, norm, to.q8k, to.q8k_scales, to.floats), pc, 1l)
    } else {
        enc_cls_ar_rqk(s, fixed_array(x, more, norm, to.q8k, to.q8k_scales), pc, 1l)
    }
    return true
}

//! The rows at `x` take those at `more` onto them (0 = nothing), and their root-mean-square norm under the weights at `norm` goes
//! `to` each of `forms`
def norm_rows(var s : void?; x, more, norm : uint64; n : int64; run : CudRun; eps : float; forms : CudForms; to : CudX) {
    panic("dasLLAMA cuda: {refuse_norm(n)}") if (n > RDEC_AR_MAX_DIM)
    var pc = GkAddRmsArgs(dim = uint(n), add_on = more != 0ul ? 1u : 0u, eps = eps, ascale = 1.0)
    var from = more != 0ul ? more : x
    return if (run.rows == 1l && norm_one_row(s, x, from, norm, pc, forms, to))
    if (forms.floats || forms.q8k) {
        enc_cls_ar(s, fixed_array(x, from, norm, to.floats), pc, run.rows)
        convert_rows(s, to, forms, n, run)
        return
    }
    if (forms.fp4) {
        enc_cls_ar_fp4_b(s, fixed_array(x, from, norm, to.fp4, to.fp4_codes, to.fp4_scales), pc, run.rows)
        pc.add_on = 0u
        from = x
    }
    if (forms.q8) {
        if (forms.q8_lanes) {
            enc_cls_ar_rq_feed_b(s, fixed_array(x, from, norm, to.q8, to.q8_lanes[0], to.q8_lanes[1], to.q8_lanes[2], to.q8_scales), pc, run.rows)
        } elif (forms.q8_sums) {
            enc_cls_ar_rq_sum_b(s, fixed_array(x, from, norm, to.q8, to.q8_scales, to.q8_sums), pc, run.rows)
        } else {
            enc_cls_ar_rq_b(s, fixed_array(x, from, norm, to.q8, to.q8_scales), pc, run.rows)
        }
        pc.add_on = 0u
        from = x
    }
    if (forms.half) {
        enc_cls_ar_f16_b(s, fixed_array(x, from, norm, to.half), pc, run.rows)
    }
}

//! act(gate) * up, `n` values a row, `to` each of `forms`; `act` an `ACT_*` code
def gate_rows(var s : void?; gate, up : uint64; act : uint; n : int64; run : CudRun; forms : CudForms; to : CudX) {
    verify(!forms.floats, "gate_rows: no kernel stores a gated row as floats")
    let values = run.rows * n
    if (forms.half) {
        enc_actf16_cls(s, fixed_array(gate, up, to.half), ActArgs(nelem = uint(values), act = act), rq_wgs(false, values))
    }
    if (forms.fp4) {
        enc_fp4_actrows(s, fixed_array(gate, up, to.fp4, to.fp4_codes, to.fp4_scales), Fp4RowsArgs(k = uint(n), act = act), run.rows)
    }
    if (forms.q8) {
        let pc = ActArgs(nelem = uint(values), act = act, nblk = uint(values / 32l), feed_units = uint(n / 32l))
        let groups = rq_wgs(false, values)
        if (forms.q8_lanes) {
            enc_q8_actrq_feed_cls(s, fixed_array(gate, up, to.q8, to.q8_scales, to.q8_lanes[0], to.q8_lanes[1], to.q8_lanes[2]), pc, groups)
        } elif (forms.q8_sums) {
            enc_q8_actrq_sum_cls(s, fixed_array(gate, up, to.q8, to.q8_scales, to.q8_sums), pc, groups)
        } else {
            enc_q8_actrq_cls(s, fixed_array(gate, up, to.q8, to.q8_scales), pc, groups)
        }
    }
    if (forms.q8k) {
        let pc = ActArgs(nelem = uint(values), act = act, nblk = uint(values / 256l), feed_units = uint(n / 256l))
        let groups = rq_wgs(true, values)
        if (forms.q8k_lanes) {
            enc_q8k_actrq_feed_cls(s, fixed_array(gate, up, to.q8k, to.q8k_scales, to.q8k_lanes[0], to.q8k_lanes[1], to.q8k_lanes[2]), pc, groups)
        } else {
            enc_q8k_actrq_cls(s, fixed_array(gate, up, to.q8k, to.q8k_scales), pc, groups)
        }
    }
}

//! where a plane's output rows go
struct CudY {
    at : uint64
    stride : int64                  //!< floats from one row to the next; a window's is the plane's `d`
}

def private step_launch(var s : void?; form : CudForm; w : CudPlane; pairs, pieces, piece : int64; k : CudKit; run : CudRun; x : CudX; y : CudY) {
    let sb = kq_sb(w.fmt)
    let quants = sb ? x.q8k : x.q8
    let scales = sb ? x.q8k_scales : x.q8_scales
    let regions = k.tables + uint64(pairs) * 4ul
    var pc = GemvArgs(n = uint(w.n), d = uint(piece), nreg = uint(pieces), ncols = uint(run.rows), ystride = uint(y.stride))
    if (form == CudForm.cores16 || form == CudForm.cores32) {
        cud_rows_mma_tiles_enc(int(w.fmt), s, w.quants, w.scales, regions, quants, scales, y.at, sb ? x.q8k_lanes : x.q8_lanes, pc, false,
            form == CudForm.cores32)
    } else {
        cud_gemv_enc(int(w.fmt), s, fixed_array(w.quants, w.scales, regions, quants, scales, y.at), pc, pieces * piece)
    }
}

def private reduce_ways(var s : void?; p : CudPlan; d : int64; scratch, y : uint64) {
    enc_splitk_reduce_cls(s, fixed_array(scratch, y), SkRedArgs(nelem = uint(p.rows * d), k = uint(p.ways)), splitk_reduce_wgs(p.rows * d))
}

def private window_launch(var s : void?; k : CudKit; p : CudPlan; w : CudPlane; x : CudX; y, scratch : uint64) {
    let f = int(w.fmt)
    if (p.form == CudForm.tiles) {
        let record = tile_record(p.rows)
        let tile = p.tile == 256l ? CUD_CM2_TC_L : p.tile == 128l ? CUD_CM2_TC_M : CUD_CM2_TC_S
        var pc = BatchArgs(n = uint(w.n), d = uint(w.d), map_off = uint(k.map_at - record), ksplit = uint(p.share))
        cud_cm2_enc(f, tile, s, fixed_array(w.quants, w.scales, k.tables + uint64(record) * 4ul, x.half, p.ways > 1l ? scratch : y), pc, p.groups)
    } elif (p.form == CudForm.fp4) {
        enc_nv4_mmq(s, fixed_array(w.quants, w.scales, x.fp4, x.fp4_codes, x.fp4_scales, y), MmqFp4Args(n = uint(w.n), d = uint(w.d), rows = uint(p.rows)), p.groups)
    } else {
        var pc = MmqArgs(n = uint(w.n), d = uint(w.d), rows = uint(p.rows), ksplit = uint(p.share))
        if (p.form == CudForm.bytes_split) {
            enc_q8_mmq_sk(s, fixed_array(w.quants, w.scales, x.q8, x.q8_scales, scratch), pc, p.groups)
        } else {
            cud_mmq_enc(f, s, fixed_array(w.quants, w.scales, x.q8, x.q8_scales, y, x.q8_sums), pc, p.groups)
        }
    }
    if (p.ways > 1l) {
        reduce_ways(s, p, w.d, scratch, y)
    }
}

//! each plane's output rows start where the one's ahead end: one launch writes them all
def private side_by_side(m : CudMul; ys : array<CudY>) : bool {
    var at = ys[0].at
    for (p, y in m.planes, ys) {
        return false if (y.at != at || y.stride != ys[0].stride)
        at += uint64(p.d) * 4ul
    }
    return true
}

//! Every plane of `m` times the rows of `x`, `ys[i]` the output of plane i. A window writes whole tiles: `y` has room for
//! `padded_rows`. `scratch` holds `mul_scratch(k, m)` bytes, and is free after the call for the next
def run_mul(var s : void?; k : CudKit; m : CudMul; run : CudRun; x : CudX; ys : array<CudY>; scratch : uint64) {
    if (run.step && m.pieces != 0l && side_by_side(m, ys)) {
        let w & = unsafe(m.planes[m.first])
        step_launch(s, plan_of(k, w, run).form, w, m.pairs, m.pieces, m.piece, k, run, x, ys[0])
        return
    }
    for (w, y in m.planes, ys) {
        let p = plan_of(k, w, run)
        if (p.form == CudForm.none) {
            panic("dasLLAMA cuda: no kernel multiplies {run.rows} rows of {w.n} values by {w.fmt} weights")
        }
        if (run.step) {
            step_launch(s, p.form, w, PAIR_AT, 1l, w.d, k, run, x, y)
        } else {
            window_launch(s, k, p, w, x, y.at, scratch)
        }
    }
}

//! `gated`'s two planes, the gate's and the up's, times the rows of `x`, and act(gate) * up `to` each of `forms`: one launch where
//! there is a kernel for it, else the products land at `gate` and `up`, a row's side by side in a step's one row
def run_gated(var s : void?; k : CudKit; gated : CudMul; act : uint; run : CudRun; x : CudX; gate, up : uint64; forms : CudForms; to : CudX; scratch : uint64) {
    let g & = unsafe(gated.planes[0])
    let u & = unsafe(gated.planes[1])
    let form = plan_of(k, g, run).form
    if (run.step && g.fmt == KqFmt.q8 && u.fmt == KqFmt.q8 && forms == CudForms.q8 && g.d % 32l == 0l && (form == CudForm.gemv || form == CudForm.walk8)) {
        var pc = GuNArgs(n = uint(g.n), d = uint(g.d), act = act, ncols = uint(run.rows))
        cud_gu_n_enc(s, fixed_array(g.quants, g.scales, u.quants, u.scales, x.q8, x.q8_scales, to.q8, to.q8_scales), pc, g.d / 32l)
        return
    }
    run_mul(s, k, gated, run, x, [CudY(at = gate, stride = g.d), CudY(at = up, stride = u.d)], scratch)
    gate_rows(s, gate, up, act, g.d, run, forms, to)
}

//! The rows of `v` times `m`'s one plane, onto the rows at `x`, then `x` normed under `norm` `to` each of `forms`; the product is
//! left at `y`
def run_mul_onto(var s : void?; k : CudKit; m : CudMul; run : CudRun; v : CudX; y, x, norm : uint64; eps : float; forms : CudForms; to : CudX; scratch : uint64) {
    let w & = unsafe(m.planes[0])
    if (run.step && run.rows == 1l && w.fmt == KqFmt.q8 && forms == CudForms.q8) {
        panic("dasLLAMA cuda: a kit's residual step runs on the kit's own stream: its workgroups count themselves in one place") if (s != k.stream)
        enc_q8_gemv_ar_cls(s, fixed_array(w.quants, w.scales, v.q8, v.q8_scales, y, x, norm, to.q8, to.q8_scales, k.tables + uint64(COUNT_AT) * 4ul),
            GemvArArgs(n = uint(w.n), d = uint(w.d), add_on = 1u, eps = eps, ascale = 1.0), ar_epilogue_wgs(w.d, g_cud.rows_per_wg))
        return
    }
    run_mul(s, k, m, run, v, [CudY(at = y, stride = w.d)], scratch)
    norm_rows(s, x, y, norm, w.d, run, eps, forms, to)
}

//! `rows` rows of the token table `w` by the ids at `tok`, as floats at `x`, each value times `scale`
def table_rows(var s : void?; w : CudPlane; tok, x : uint64; rows : int64; scale : float = 1.0) {
    cud_emb_enc(int(w.fmt), s, w.quants, w.scales, tok, x, x, rows, w.n, 0l, scale)
}
