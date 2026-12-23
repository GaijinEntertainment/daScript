options gen2
options _dasllama_internal = true

module _cuda_mul_cells shared public

require dastest/testing_boost public
require _compares   // nan_wide_diff
require _mul_planes
require dasllama/dasllama_cuda_mul
require dasllama/dasllama_kqformat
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

//! planes of format `f` made of random blocks, on the card
struct private Weights {
    file : array<FileBlocks>
    planes : array<CudPlane>
    room : Block
}

def private weights_of(t : T?; k : CudKit; f : KqFmt; shapes : array<tuple<d : int64; n : int64>>) : Weights {
    var w = Weights()
    var inscope lay <- lay_cud_planes([for (s in shapes); (fmt = f, d = s.d, n = s.n)])
    w.room = block_of(t, lay.bytes)
    let scale = f == KqFmt.nv4 ? 0.75 : 1.0
    var inscope quants, scales : array<uint8>
    for (p, i in lay.planes, count()) {
        var inscope file <- random_blocks(f, p.d, p.n, uint(i) * 77u + 7u)
        for (v in file.w) {
            v *= scale
        }
        w.file |> emplace(file)
        w.planes |> push(at_base(p, w.room.at))
        unsafe {
            bake_cud_plane(f, addr<uint8 const?>(w.file[i].disk[0]), p.d, p.n, quants, scales, scale)
            t |> success(put_cud_plane(k, w.planes[i], addr<uint8 const?>(quants[0]), addr<uint8 const?>(scales[0])), "{f}: plane {i} on the card")
        }
    }
    return <- w
}

//! how far a form's sums may be from exact ones: x is rounded to 4 bits or to 8, and a tile's sum to a half at every step
def private bar_of(form : CudForm) : float => form == CudForm.fp4 ? 0.5 : 3.0e-2

//! the forms the planes went by, each with a check of its own
def private check_mul(t : T?; k : CudKit; f : KqFmt; m : CudMul; file : array<FileBlocks>; run : CudRun; apart : bool; var seen : table<CudForm>) {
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
    convert_rows(g_cud.stream, x, forms, m.n, CudRun(rows = rows, step = run.step))
    run_mul(g_cud.stream, k, m, run, x, ys, scratch)
    t |> success(cud_sync(), "{f}: {cuda_last_error()}")
    var inscope got <- buf_download(y, int(rows * wide), type<float>)
    for (p, o, file_w, i in m.planes, ys, file, count()) {
        let form = plan_of(k, p, run).form
        seen |> insert(form)
        let far = worst(file_w.w, p.d, p.n, held, run.rows, o.stride, unsafe(addr<float const?>(got[int64(o.at - y) / 4l])))
        t |> success(far < bar_of(form), "{f}: plane {i}, {run.rows} rows of {p.n} by {p.d}, {run.step ? "step" : "window"}, {form}: off by {far}")
    }
}

def private table_cell(t : T?; f : KqFmt; w : CudPlane; file : FileBlocks) {
    let ids = [5u, 63u, 0u, 5u]
    var inscope room <- block_of(t, uint64(w.n) * 16ul + 256ul)
    let x = room.at + 256ul
    put(room.at, ids)
    table_rows(g_cud.stream, w, room.at, x, 4l, 2.0)
    t |> success(cud_sync(), "{f}: {cuda_last_error()}")
    var inscope got <- buf_download(x, int(w.n * 4l), type<float>)
    var far, top = 0.0
    for (id, r in ids, count()) {
        for (i in range64(w.n)) {
            let want = file.w[int64(id) * w.n + i] * 2.0
            far = max(far, nan_wide_diff(got[int64(r) * w.n + i], want))
            top = max(top, abs(want))
        }
    }
    t |> success(far <= 1.0e-3 * top, "{f}: token table rows off by {far} of {top}")
}

def private format_cells(t : T?; f : KqFmt; split : bool; var seen : table<CudForm>) {
    var inscope k <- make_cud_kit(WINDOW)
    t |> equal(k.err, "")
    return if (!empty(k.err))
    k.box.split_bytes = split ? 64l : 0l
    if (!split) {
        k.box.cores = 0l
        k.box.split_tiles = 0l
    }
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
    var inscope seen : table<CudForm>
    for (f in cud_formats()) {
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

def private mul_floats(w : array<float>; d, n : int64; x : array<float>; rows : int64) : array<float> {
    var y : array<float>
    y |> resize(rows * d)
    for (r in range64(rows)) {
        for (i in range64(d)) {
            var sum = 0.0
            for (j in range64(n)) {
                sum += w[i * n + j] * x[r * n + j]
            }
            y[r * d + i] = sum
        }
    }
    return <- y
}

def private normed(x, norm : array<float>; n, rows : int64; eps : float) : array<float> {
    var y : array<float>
    y |> resize(rows * n)
    for (r in range64(rows)) {
        var sq = 0.0
        for (i in range64(n)) {
            sq += x[r * n + i] * x[r * n + i]
        }
        let inv = 1.0 / sqrt(sq / float(n) + eps)
        for (i in range64(n)) {
            y[r * n + i] = x[r * n + i] * inv * norm[i]
        }
    }
    return <- y
}

//! the size of the difference over the size of what it should be
def private off_by(got, want : array<float>) : float {
    var diff, size = 0.0
    for (g, w in got, want) {
        diff += (g - w) * (g - w)
        size += w * w
    }
    return sqrt(diff / size)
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

//! a feed-forward block the way a driver launches it, a step's as a graph: `f` its gate and up and `g` its way back, against the CPU
def private block_cell(t : T?; f, g : KqFmt; run : CudRun) {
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
    let read_in = mul_forms(k, m_in, run)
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
    for (i in range64(run.rows * dim)) {
        x0[i] += m0[i]
    }
    var inscope want_y : array<float>
    for (turn in range(2)) {
        var inscope n0 <- normed(x0, w0, dim, run.rows, eps)
        var inscope g0 <- mul_floats(into.file[0].w, hidden, dim, n0, run.rows)
        var inscope u0 <- mul_floats(into.file[1].w, hidden, dim, n0, run.rows)
        for (a, u in g0, u0) {
            a = a / (1.0 + exp(-a)) * u
        }
        delete want_y
        want_y <- mul_floats(back.file[0].w, dim, hidden, g0, run.rows)
        if (turn == 0) {
            for (i in range64(run.rows * dim)) {
                x0[i] += want_y[i]
            }
        }
    }
    let four_bits = read_in.fp4 || read_out.fp4             // else x is rounded to 8 bits ahead of each of the five products
    let say = "{f} and {g}, {run.rows} rows, {run.step ? "step" : "window"}"
    let ex = off_by(got_x, x0)
    let ey = off_by(got_y, want_y)
    t |> success(ex < (four_bits ? 0.15 : 0.04), "{say}: the stream off by {ex}")
    t |> success(ey < (four_bits ? 0.4 : 0.08), "{say}: the product off by {ey}")
}

def run_cud_blocks(t : T?) {
    for (f in [KqFmt.q8, KqFmt.k4, KqFmt.k6, KqFmt.nv4]) {
        for (g in [KqFmt.q8, KqFmt.k4, KqFmt.k6]) {
            for (run in [step_rows(1l), step_rows(3l), step_rows(8l), step_rows(STEP), window_rows(40l)]) {
                block_cell(t, f, g, run)
            }
        }
    }
}
