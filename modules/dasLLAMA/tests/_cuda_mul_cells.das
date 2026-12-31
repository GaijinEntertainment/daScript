options gen2
options _dasllama_internal = true

module _cuda_mul_cells shared public

require dastest/testing_boost public
require _compares   // nan_wide_diff
require _mul_planes
require dasllama/dasllama_common   // the box's file
require dasllama/dasllama_cuda_mul
require dasllama/dasllama_gpu_knee   // the card's picks
require dasllama/dasllama_kqformat
require dasllama/dasllama_lever   // with_put_back
require daslib/fio
require strings
require math

// `run_mul` over random planes against the same sums on the CPU, and the launches that write what it reads: no model.

let private WINDOW = 256l
let private STEP = 20l

//! a block of card memory for the length of a cell
struct private Block {
    at : uint64
}

def finalize(var b : Block) {
    if (b.at != 0ul) {
        cuda_mem_free(b.at)
        b.at = 0ul
    }
}

def private block_of(t : T?; bytes : uint64) : Block {
    let b = Block(at = cud_dev_zeroed(int64(bytes)))
    t |> success(b.at != 0ul, "{int64(bytes >> 20ul)} MB of card memory")
    return b
}

def private put(at : uint64; a : array<auto(TT)>) {
    cuda_memcpy_htod(at, unsafe(addr<void?>(a[0])), uint64(long_length(a)) * uint64(typeinfo sizeof(type<TT>)), g_cud.stream)
}

//! the picks this process had before a kit raced its own, set again at the end of a cell
struct private PicksBefore {
    box : CudBoxPicks = CudBoxPicks()
    splits : CardRaces
}

def private picks_now() : PicksBefore {
    var picks = PicksBefore(box = cud_box_picks())
    picks.splits <- take_cud_splits()
    return <- picks
}

def finalize(var p : PicksBefore) {
    put_cud_splits(p.splits)
    put_cud_box_picks(p.box)
}

//! planes of format `f` made of random blocks, on the card
struct private Weights {
    file : array<FileBlocks>
    planes : array<DevPlane>
    room : Block
}

def private weights_of(t : T?; k : CudKit; f : KqFmt; shapes : array<tuple<d : int64; n : int64>>) : Weights {
    var w = Weights()
    var inscope lay <- lay_dev_planes([for (s in shapes); (fmt = f, d = s.d, n = s.n)], ~0ul)
    w.room = block_of(t, lay.bytes)
    for (p, i in lay.planes, count()) {
        var inscope b <- baked_plane(p, uint(i) * 77u + 7u)
        w.planes |> push(at_base(p, w.room.at))
        unsafe {
            t |> success(put_cud_plane(k, w.planes[i], addr<uint8 const?>(b.quants[0]), addr<uint8 const?>(b.scales[0])), "{f}: plane {i} on the card")
        }
        w.file |> emplace(b.file)
    }
    return <- w
}

//! how far a form's sums may be from exact ones: x is rounded to 4 bits or to 8, and a tile's sum to a half at every step
def private bar_of(form : CudForm) : float => form == CudForm.fp4 ? 0.5 : 3.0e-2

//! the forms the planes went by, each with a check of its own
def private check_mul(t : T?; k : CudKit; f : KqFmt; m : CudMul; file : array<FileBlocks>; run : MulRun; apart : bool; var seen : table<CudForm>) {
    let rows = run.step ? run.rows : padded_rows(run.rows)
    let forms = mul_forms(k, m, run)
    var wide = 0l
    for (p in m.planes) {
        wide += p.d + (apart ? 64l : 0l)
    }
    var count = CudBump()
    take_x(count, rows, m.n, forms | CudForms.floats)
    take_floats(count, rows, wide)
    take(count, mul_scratch(k, m))
    var inscope room <- block_of(t, count.bytes)
    var b = CudBump(base = room.at)
    let x = take_x(b, rows, m.n, forms | CudForms.floats)
    let y = take_floats(b, rows, wide)
    let scratch = take(b, mul_scratch(k, m))
    var inscope held <- make_rows(run.rows, m.n, 5u)
    put(x.floats, held)
    var inscope ys : array<CudY>
    ys |> reserve(length(m.planes))
    var at = 0l
    for (p in m.planes) {
        ys |> push(run.step ? CudY(at = y + uint64(at) * 4ul, stride = wide) : CudY(at = y + uint64(rows * at) * 4ul, stride = p.d))
        at += p.d + (apart ? 64l : 0l)
    }
    convert_rows(g_cud.stream, x, forms, m.n, MulRun(rows = rows, step = run.step))
    run_mul(g_cud.stream, k, m, run, x, ys, scratch)
    t |> success(cud_sync(), "{f}: {cuda_last_error()}")
    var inscope got <- buf_download(y, int(rows * wide), type<float>)
    for (p, o, file_w, i in m.planes, ys, file, count()) {
        let form = plan_of(k, p, run).form
        seen |> insert(form)
        let far = worst(file_w.w, p.d, p.n, held, run.rows, o.stride, unsafe(addr<float const?>(got[int64(o.at - y) / 4l])))
        t |> success(far < bar_of(form), "{f}: plane {i}, {run.rows} rows of {p.n} by {p.d}, {run.step ? "step" : "window"}, {form}: off by {far}")
        // the same sums off by a weight row: the bar tells them apart
        let astray = worst(file_w.w, p.d - 1l, p.n, held, run.rows, o.stride, unsafe(addr<float const?>(got[int64(o.at - y) / 4l + 1l])))
        t |> success(astray > 1.0, "{f}: plane {i} is {astray} from the rows beside")
    }
}

def private table_cell(t : T?; f : KqFmt; w : DevPlane; file : FileBlocks) {
    var inscope room <- block_of(t, uint64(w.n) * 16ul + 256ul)
    let x = room.at + 256ul
    put(room.at, [for (id in TABLE_IDS); id])
    table_rows(g_cud.stream, w, room.at, x, 4l, TABLE_SCALE)
    t |> success(cud_sync(), "{f}: {cuda_last_error()}")
    var inscope got <- buf_download(x, int(w.n * 4l), type<float>)
    let far = table_miss(got, file.w, w.n)
    t |> success(far <= 1.0e-3, "{f}: token table rows off by {far}")
    t |> success(table_miss(got, file.w, w.n, 1l) > 0.1, "{f}: ... and far from the rows beside them")
}

def private format_cells(t : T?; f : KqFmt; split : bool; var seen : table<CudForm>) {
    var inscope k <- make_cud_kit(WINDOW)
    t |> equal(k.err, "")
    return if (!empty(k.err))
    k.box.split_bytes = split ? 64l : 0l
    k.box.cores = split ? k.box.cores : 0l
    set_cud_split_k_tgs(f, split ? max(cud_split_k_tgs(), k.box.cores) : 0l)
    var inscope near <- weights_of(t, k, f, [(d = 256l, n = 512l), (d = 128l, n = 512l), (d = 128l, n = 512l)])
    var inscope wide <- weights_of(t, k, f, [(d = 256l, n = 2048l), (d = 128l, n = 2048l)])
    let m0 <- cud_mul(k, near.planes)
    let m1 <- cud_mul(k, wide.planes)
    t |> equal(land_cud_kit(k), "")
    t |> equal([m0.pieces, m0.piece, m1.pieces, m1.piece], [4l, 128l, 3l, 128l], "{f}: neighbours go in one launch")
    if (split) {
        for (rows in [1l, 3l, 8l, STEP]) {
            check_mul(t, k, f, m0, near.file, step_rows(rows), false, seen)
            check_mul(t, k, f, m1, wide.file, step_rows(rows), false, seen)
        }
        check_mul(t, k, f, m0, near.file, step_rows(3l), true, seen)
        table_cell(t, f, near.planes[0], near.file[0])
    }
    for (rows in [1l, 40l, 200l]) {
        check_mul(t, k, f, m0, near.file, window_rows(rows), false, seen)
        check_mul(t, k, f, m1, wide.file, window_rows(rows), false, seen)
    }
}

def run_cud_formats(t : T?) {
    var inscope before <- picks_now()
    var inscope seen : table<CudForm>
    for (f in dev_formats()) {
        unsafe {
            t |> run("{f}") @capture(& seen)(t : T ?) {
                format_cells(t, f, true, seen)
                format_cells(t, f, false, seen)
            }
        }
    }
    for (form in [CudForm.gemv, CudForm.walk8, CudForm.cores16, CudForm.cores32, CudForm.bytes, CudForm.bytes_split, CudForm.tiles]) {
        t |> success(key_exists(seen, form), "{form} ran")
    }
    t |> equal(key_exists(seen, CudForm.fp4), card_picks().fp4, "fp4 ran where the card has it")
}

//! rows that end inside 256 values, of the formats whose blocks let them: the sum's last piece is a short one
def run_cud_loose_rows(t : T?) {
    var inscope before <- picks_now()
    var inscope seen : table<CudForm>
    for (f in dev_formats()) {
        continue if (kq_group_elems(f) > CUD_ROW_UNIT)
        for (split in [true, false]) {
            var inscope k <- make_cud_kit(WINDOW)
            k.box.cores = split ? k.box.cores : 0l
            set_cud_split_k_tgs(f, split ? max(cud_split_k_tgs(), k.box.cores) : 0l)
            var inscope w <- weights_of(t, k, f, [(d = 256l, n = 1152l), (d = 128l, n = 1152l)])
            var inscope thin <- weights_of(t, k, f, [(d = 256l, n = 320l)])
            let m <- cud_mul(k, w.planes)
            let n <- cud_mul(k, thin.planes)
            t |> equal(land_cud_kit(k), "")
            for (run in [step_rows(1l), step_rows(3l), step_rows(8l), step_rows(STEP), window_rows(20l), window_rows(40l), window_rows(200l)]) {
                check_mul(t, k, f, m, w.file, run, false, seen)
                check_mul(t, k, f, n, thin.file, run, false, seen)
            }
            t |> equal(plan_of(k, w.planes[0], window_rows(20l)).ways > 1l, split, "{f}: the sum of 20 rows is cut")
        }
    }
    for (form in [CudForm.gemv, CudForm.walk8, CudForm.cores16, CudForm.cores32, CudForm.tiles]) {
        t |> success(key_exists(seen, form), "{form} ran")
    }
}

//! the launches of `blk` done: made one by one, or captured first and sent as a graph, the way a driver repeats a step
def private send(graph : bool; blk : block) : bool {
    if (!graph) {
        invoke(blk)
        return cud_sync()
    }
    let g = cuda_graph_capture(g_cud.stream) {
        invoke(blk)
    }
    return false if (g == null)
    let done = cuda_graph_launch(g, g_cud.stream) && cud_sync()
    cuda_graph_destroy(g)
    return done
}

//! the two feed-forwards of `ffn_twice` the way a driver launches them, a step's as a graph, against the CPU: `f` is the gate and up, `g` the
//! way back; the norms also write the row in `norm_forms`, for readers other than these multiplies
def private block_cell(t : T?; f, g : KqFmt; run : MulRun; norm_forms : CudForms = CudForms()) {
    let dim = 512l
    let hidden = 1024l
    let eps = 1.0e-5
    var inscope k <- make_cud_kit(WINDOW)
    var inscope into <- weights_of(t, k, f, [(d = hidden, n = dim), (d = hidden, n = dim)])
    var inscope back <- weights_of(t, k, g, [(d = dim, n = hidden)])
    let m_in <- cud_mul(k, into.planes)
    let m_out <- cud_mul(k, back.planes)
    t |> equal(land_cud_kit(k), "")
    let rows = run.step ? run.rows : padded_rows(run.rows)
    var read_in = mul_forms(k, m_in, run)
    read_in |= norm_forms
    let read_out = mul_forms(k, m_out, run)
    let scratch_bytes = max(mul_scratch(k, m_in), mul_scratch(k, m_out))
    let bytes = uint64(rows * (dim + hidden)) * 4ul * 8ul + scratch_bytes + 65536ul
    var inscope room <- block_of(t, bytes)
    var b = CudBump(base = room.at)
    let x = take_floats(b, rows, dim)
    let more = take_floats(b, rows, dim)
    let norm = take_floats(b, 1l, dim)
    let v = take_x(b, rows, dim, read_in)
    let h = take_x(b, rows, hidden, mul_forms_most(k, m_out, run))
    let gate = take_floats(b, rows, hidden * 2l)
    let y = take_floats(b, rows, dim)
    let scratch = take(b, scratch_bytes)
    t |> success(b.bytes <= bytes, "the cell's own buffers fit")
    var inscope x0 <- make_rows(run.rows, dim, 5u)
    var inscope m0 <- make_rows(run.rows, dim, 15u)
    var inscope w0 <- make_rows(1l, dim, 25u)
    put(x, x0)
    put(more, m0)
    put(norm, w0)
    var s = g_cud.stream
    let sent = send(run.step) {
        norm_rows(s, x, more, norm, dim, run, eps, read_in, v)
        run_gated(s, k, m_in, ACT_SILU, run, v, gate, gate + uint64(rows * hidden) * 4ul, read_out, h, scratch)
        run_mul_onto(s, k, m_out, run, h, y, x, norm, eps, read_in, v, scratch)
        run_gated(s, k, m_in, ACT_SILU, run, v, gate, gate + uint64(rows * hidden) * 4ul, read_out, h, scratch)
        run_mul(s, k, m_out, run, h, [CudY(at = y, stride = dim)], scratch)
    }
    t |> success(sent, "{f} and {g}: {cuda_last_error()}")
    var inscope got_x <- buf_download(x, int(run.rows * dim), type<float>)
    var inscope got_y <- buf_download(y, int(run.rows * dim), type<float>)
    var inscope want_y : array<float>
    ffn_twice(into.file, back.file[0], x0, m0, w0, dim, hidden, run.rows, eps, want_y)
    let four_bits = read_in.fp4 || read_out.fp4             // else x is rounded to 8 bits ahead of each of the five products
    let say = "{f} and {g}, {run.rows} rows, {run.step ? "step" : "window"}"
    let ex = off_by(got_x, x0)
    let ey = off_by(got_y, want_y)
    t |> success(ex < (four_bits ? 0.15 : 0.04), "{say}: the stream off by {ex}")
    t |> success(ey < (four_bits ? 0.4 : 0.08), "{say}: the product off by {ey}")
    t |> success(off_by(got_x, want_y) > 0.5 && off_by(got_y, x0) > 0.5, "{say}: the control, each against the other")
    if (norm_forms.floats || norm_forms.half) {
        let values = int(run.rows * dim)
        var inscope got_v <- norm_forms.floats ? buf_download(v.floats, values, type<float>) : halves_widened(buf_download(v.half, values, type<uint16>))
        let ev = off_by(got_v, normed(got_x, w0, dim, run.rows, eps))
        t |> success(ev < 2.0e-3, "{say}: the row normed for the gates off by {ev}")
        t |> success(off_by(got_v, got_x) > 0.1, "{say}: ... and far from the row as it was")
    }
}

def run_cud_blocks(t : T?) {
    var inscope before <- picks_now()
    for (f in [KqFmt.q8, KqFmt.k4, KqFmt.k6, KqFmt.nv4]) {
        for (g in [KqFmt.q8, KqFmt.k4, KqFmt.k6]) {
            for (run in [step_rows(1l), step_rows(3l), step_rows(8l), step_rows(STEP), window_rows(40l)]) {
                block_cell(t, f, g, run)
            }
        }
        block_cell(t, f, KqFmt.q8, step_rows(1l), CudForms.floats)      // a deltanet's gates in floats read the same row
        block_cell(t, f, KqFmt.q8, window_rows(40l), CudForms.half)
    }
}

def run_cud_refusals(t : T?) {
    var inscope before <- picks_now()
    var inscope k <- make_cud_kit(WINDOW)
    var inscope w <- weights_of(t, k, KqFmt.q8, [(d = 128l, n = 512l)])
    var inscope m <- cud_mul(k, w.planes)
    t |> equal(refuse_mul(k, m, STEP), "")
    m.planes[0].n = 288l
    m.planes[0].fmt = KqFmt.k4
    t |> success(refuse_mul(k, m, 1l) |> find("1 rows of 288") >= 0, "a row of 288 is no whole superblocks")
    m.planes[0].fmt = KqFmt.mx4
    t |> success(refuse_mul(k, m, 1l) |> find("mx4") >= 0)
}

//! a kit races the card's picks where one is not on record or none holds, and leaves those that hold as they are
def run_cud_raced_picks(t : T?) {
    var inscope before <- picks_now()
    set_cud_attn_wave(0l)
    set_cud_attn_wave_blk(0l)
    set_cud_mmq_split_tgs(0l)
    set_cud_picks_on_record(CudPicked())
    t |> success(!cud_race_picks(1l << 46l) && cud_picks_unraced(), "a card with no room for the race: no pick is set")
    for (stale in [0l, cud_live_nvrtc() + 1l]) {
        set_cud_raced_nvrtc(stale)
        var inscope k <- make_cud_kit(WINDOW)
        t |> success(k.err == "" && cud_raced_nvrtc() == cud_live_nvrtc() && cud_attn_wave() > 0l && cud_attn_wave_blk() > 0l, "raced, with {stale} on record")
    }
    for (record in [cud_live_nvrtc(), 0l]) {
        set_cud_raced_nvrtc(record)
        set_cud_mmq_split_tgs(777l)
        var inscope k <- make_cud_kit(WINDOW)
        t |> equal([cud_mmq_split_tgs(), cud_raced_nvrtc()], [777l, record], "picks that hold stand")
    }
    put_cud_box_picks(CudBoxPicks(wave = 777l, wave_blk = 777l, on_record = ALL_CUD_PICKED, raced_on = "another card"))
    var inscope moved <- make_cud_kit(WINDOW)
    t |> success(moved.raced == 1 && cud_attn_wave() != 777l, "another card's picks: all are raced")
    if (g_cud.sm >= 90) {
        let launched = cuda_launch_pdl()
        with_put_back(${ cuda_set_launch_pdl(launched); g_cud.card = ""; }) {
            var inscope cards : table<string>
            for (on in [true, false]) {
                cuda_set_launch_pdl(on)
                g_cud.card = ""
                cards |> insert(cud_card())
            }
            t |> equal(length(cards), 2, "a card whose launches a setting changes is another one to a race")
        }
    }
    set_cud_picks_on_record(CudPicked())
    set_cud_split_k_tgs(777l)
    set_cud_attn_wave(777l)
    set_cud_attn_wave_blk(777l)
    set_cud_fa_masked_fp4(CUD_FA_MASKED_F16)
    var inscope k <- make_cud_kit(WINDOW)
    t |> success(k.err == "" && cud_split_k_tgs() != 777l && cud_attn_wave() != 777l, "four of the five on record: all are raced")
}

//! what a load raced on this card is in the box's file: the next process on the card reads it there and races nothing
def run_cud_races_kept(t : T?) {
    if (!empty(cud_launch_settings())) {
        t |> skip("{cud_launch_settings()} is set: no file keeps the races of a load")
        return
    }
    var inscope before <- picks_now()
    let path = path_join(test_temp_dir(), "cuda_box_races.json")
    t |> success(fwrite(path, "\{\"kernel_library\":\"\",\"runtime\":\{\"metal_tensor\":\"\"\}\}"), "a box's file with no race")
    var split = 0l
    for (turn, raced in range(3), [2, 0, 0]) {
        put_cud_box_picks(CudBoxPicks())        // as a process starts
        if (turn < 2) {
            set_cud_card("")
        }
        apply_box_profile_runtime_at(path)
        set_cud_card(cud_card())                // as its device comes up
        var inscope k <- make_cud_kit(WINDOW)
        var inscope w <- weights_of(t, k, KqFmt.k4, [(d = 256l, n = 1024l)])
        let m <- cud_mul(k, w.planes)
        t |> equal(k.raced, raced, "load {turn}: the picks' race and the format's")
        t |> equal(land_cud_kit(k), "")
        split = turn == 0 ? cud_split_k_tgs(KqFmt.k4) : split
        t |> equal(k.box.split_tiles[int(KqFmt.k4)], split, "load {turn}: the split")
    }
    t |> success(find(fread(path), "nvrtc_{g_cud.nvrtc}") >= 0, "the file names the card and its compiler")
    apply_box_profile_runtime(path)
    remove(path)
}

//! the first multiply of a format in a process races how its short windows split, and later kits go by it
def run_cud_split_races(t : T?) {
    var inscope before <- picks_now()
    var inscope k <- make_cud_kit(WINDOW)
    set_cud_split_k_tgs(777l)
    t |> success(!cud_race_split_of(KqFmt.k4, 1l << 46l) && !cud_split_raced(KqFmt.k4), "a card with no room for the race")
    t |> equal(cud_split_k_tgs(KqFmt.k4), 777l, "... goes by Q8_0's")
    for (f in [KqFmt.q8, KqFmt.k4, KqFmt.iq2xxs, KqFmt.nv4]) {
        var inscope w <- weights_of(t, k, f, [(d = 256l, n = 1024l)])
        let m <- cud_mul(k, w.planes)
        t |> success(cud_split_raced(f) && (cud_split_k_tgs(f) == 777l) == (f == KqFmt.q8), "{f}: {cud_split_k_tgs(f)}")
        t |> equal(k.box.split_tiles[int(f)], cud_split_k_tgs(f), "{f}: the kit goes by it")
        set_cud_split_k_tgs(f, 555l)
        var inscope later <- make_cud_kit(WINDOW)
        let again <- cud_mul(later, w.planes)
        t |> equal(later.box.split_tiles[int(f)], 555l, "{f}: raced once")
    }
    var inscope head <- weights_of(t, k, KqFmt.k6, [(d = 256l, n = 1024l)])
    let steps <- cud_mul(k, head.planes, true)
    t |> success(!cud_split_raced(KqFmt.k6) && mul_scratch(k, steps) == 0ul, "k6 multiplies steps alone: its windows are not raced, and have no scratch")
    t |> equal(refuse_mul(k, steps, STEP), "")
    let windows <- cud_mul(k, head.planes)
    t |> success(cud_split_raced(KqFmt.k6) && mul_scratch(k, windows) != 0ul, "... and are once it multiplies a prompt's rows")
}
