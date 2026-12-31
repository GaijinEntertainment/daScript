options gen2
options _dasllama_internal = true

module _vulkan_mul_cells shared public

require dastest/testing_boost public
require _compares   // nan_wide_diff
require _mul_planes
require _vulkan_readback
require dasllama/dasllama_common   // the box's file
require dasllama/dasllama_env   // vk_alt_pinned
require dasllama/dasllama_lever   // with_put_back
require dasllama/dasllama_vulkan_common   // g_cm2_splitk
require dasllama/dasllama_gpu_knee   // VkBoxPicks
require dasllama/dasllama_kqformat
require dasllama/dasllama_vulkan_mul
require math
require daslib/fio
require strings
require vulkan

// `run_mul` over random planes against the same sums on the CPU, and the launches that write what it reads: no model.

let private WINDOW = 256l
let private STEP = 20l

//! `blk`, then the picks this process had before a kit raced its own
def private with_own_picks(blk : block<() : void>) {
    let was = vk_box_picks()
    var own <- take_vk_splits()
    with_put_back(${ put_vk_box_picks(was); put_vk_splits(own); }, blk)
}

//! a buffer for the length of a cell
struct private Block {
    b : VulBump
}

def finalize(var b : Block) {
    release_device_buf(b.b.dev)
}

def private block_of(t : T?; bytes : int64) : Block {
    let b = Block(b = VulBump(dev = make_device_buf(bytes, [soft = true])))
    t |> success(b.b.dev != 0ul, "{bytes >> 20l} MB of card memory")
    return b
}

def private put(to : RailBuf; a : array<float>) {
    put_bytes(rows_at(to, 0l, long_length(a), 4l), unsafe(addr<uint8 const?>(a[0])))
}

//! `rec` recorded, sent and waited for; every kernel it asked for was there
def private send(t : T?; what : string; rec : block<(var s : VulCmd) : void>) {
    var raw = alloc_transient_cmd()
    var s = VulCmd(raw = raw, h = cmd_open(raw, false))
    invoke(rec, s)
    cmd_close(raw)
    submit_wait(raw)
    free_transient_cmd(raw)
    let gone <- [for (k in keys(s.gone)); k]
    t |> equal(gone, array<string>(), what)
}

//! planes of format `f` made of random blocks, on the card
struct private Weights {
    file : array<FileBlocks>
    planes : array<DevPlane>
    room : VulWeights
}

def private weights_of(t : T?; f : KqFmt; shapes : array<tuple<d : int64; n : int64>>; most : uint64 = VUL_SLAB) : Weights {
    var w = Weights()
    var inscope lay <- lay_dev_planes([for (s in shapes); (fmt = f, d = s.d, n = s.n)], most)
    w.room <- vul_weights(lay.slabs, lay.bytes)
    t |> equal(length(w.room.bufs), length(lay.slabs), "{f}: a buffer for each slab")
    w.planes := lay.planes
    for (p, i in w.planes, count()) {
        var inscope b <- baked_plane(p, uint(i) * 77u + 7u)
        unsafe {
            put_vul_plane(w.room, p, addr<uint8 const?>(b.quants[0]), addr<uint8 const?>(b.scales[0]))
        }
        w.file |> emplace(b.file)
    }
    return <- w
}

let private BAR = 3.0e-2            //!< of the size of a sum's terms: x is rounded to 8 bits, and a tile's sum to a half at every step

def private check_mul(t : T?; k : VulKit; f : KqFmt; m : VulMul; file : array<FileBlocks>; run : MulRun; gap : int64; apart : bool) {
    let rows = run.step ? run.rows : padded_rows(run.rows)
    let forms = mul_forms(m, run) | VulForms.floats
    var wide = 0l
    for (p in m.planes) {
        wide += p.d + gap
    }
    var count = VulBump()
    take_x(count, rows, m.n, forms, apart)
    take_floats(count, rows, wide)
    take(count, mul_scratch(k, m))
    var inscope room <- block_of(t, count.bytes + 256l * long_length(m.planes))
    let x = take_x(room.b, rows, m.n, forms, apart)
    var inscope held <- make_rows(run.rows, m.n, 5u)
    put(x.floats, held)
    var inscope ys : array<VulY>
    ys |> reserve(length(m.planes))
    if (run.step) {
        let y = take_floats(room.b, rows, wide)
        var from = 0l
        for (p in m.planes) {
            ys |> push(VulY(at = y, from = from, stride = wide))
            from += p.d + gap
        }
    } else {
        for (p in m.planes) {
            ys |> push(VulY(at = take_floats(room.b, rows, p.d), stride = p.d))
        }
    }
    let scratch = take(room.b, mul_scratch(k, m))
    let say = "{f}, {run.rows} rows, {run.step ? "step" : "window"}{gap != 0l ? ", outputs apart" : ""}{apart ? ", rows apart" : ""}"
    send(t, say) $(var s) {
        convert_rows(s, x, mul_forms(m, run), m.n, run)
        run_mul(s, k, m, run, x, ys, scratch)
    }
    for (p, o, file_w, i in m.planes, ys, file, count()) {
        var inscope got <- download(o.at, type<float>)
        let far = worst(file_w.w, p.d, p.n, held, run.rows, o.stride, unsafe(addr<float const?>(got[o.from])))
        t |> success(far < BAR, "{say}: plane {i}, {p.n} by {p.d}, off by {far}")
        // the same sums off by a weight row: the bar tells them apart
        let astray = worst(file_w.w, p.d - 1l, p.n, held, run.rows, o.stride, unsafe(addr<float const?>(got[o.from + 1l])))
        t |> success(astray > 10.0 * BAR, "{say}: plane {i} is {astray} from the rows beside")
    }
}

def private table_cell(t : T?; k : VulKit; f : KqFmt; w : Weights) {
    let p = w.planes[0]
    var inscope room <- block_of(t, p.n * 16l + 256l)
    let tok = take(room.b, 16l)
    let x = take_floats(room.b, 4l, p.n)
    put_bytes(rows_at(tok, 0l, 4l, 4l), unsafe(addr<uint8 const?>(TABLE_IDS[0])))
    t |> equal(refuse_table(f, plane_seats(w.room, p)), "", "{f}: its token table is read")
    send(t, "{f}: the token table") $(var s) {
        table_rows(s, k, f, plane_seats(w.room, p), tok, x, 4l, p.n, TABLE_SCALE)
    }
    var inscope got <- download(x, type<float>)
    let far = table_miss(got, w.file[0].w, p.n)
    t |> success(far <= 1.0e-3, "{f}: token table rows off by {far}")
    t |> success(table_miss(got, w.file[0].w, p.n, 1l) > 0.1, "{f}: ... and far from the rows beside them")
}

def private format_cells(t : T?; f : KqFmt) {
    var inscope k <- make_vul_kit(WINDOW)
    t |> equal(k.err, "")
    return if (!empty(k.err))
    var inscope near <- weights_of(t, f, [(d = 256l, n = 512l), (d = 128l, n = 512l), (d = 128l, n = 512l)])
    var inscope wide <- weights_of(t, f, [(d = 256l, n = 2048l), (d = 128l, n = 2048l)])
    var inscope cut <- weights_of(t, f, [(d = 256l, n = 512l), (d = 128l, n = 512l)], 4096ul)
    var inscope m0 <- vul_mul(k, near.room, near.planes)
    var inscope m1 <- vul_mul(k, wide.room, wide.planes)
    var inscope m2 <- vul_mul(k, cut.room, cut.planes)
    t |> equal(land_vul_kit(k), "")
    t |> equal([length(m0.join.pairs), length(m1.join.pairs), length(m2.join.pairs)], [8, 6, 0], "{f}: neighbours of one buffer go in one launch")
    for (m in [unsafe(addr(m0)), unsafe(addr(m1)), unsafe(addr(m2))]) {
        t |> equal(refuse_mul(k, *m, STEP), "", "{f} is served")
    }
    for (rows in [1l, 3l, 8l, STEP]) {
        check_mul(t, k, f, m0, near.file, step_rows(rows), 0l, false)
        check_mul(t, k, f, m1, wide.file, step_rows(rows), 0l, false)
        check_mul(t, k, f, m2, cut.file, step_rows(rows), 0l, false)
    }
    check_mul(t, k, f, m0, near.file, step_rows(1l), 24l, false)
    check_mul(t, k, f, m0, near.file, step_rows(3l), 24l, false)
    for (rows in [1l, 40l, 200l, WINDOW]) {
        check_mul(t, k, f, m0, near.file, window_rows(rows), 0l, false)
        check_mul(t, k, f, m1, wide.file, window_rows(rows), 0l, false)
    }
    check_mul(t, k, f, m0, near.file, window_rows(200l), 0l, true)
    table_cell(t, k, f, near)
}

//! each format under a knee that is named, so no kit races it: the races have cells of their own (`run_vul_split_races`)
def run_vul_formats(t : T?) {
    return if (!vk_up(t))
    with_own_picks() {
        for (f in dev_formats()) {
            if (f != KqFmt.q8) {
                set_vk_split_k_tgs(f, KNEE_AS_FULL)
            }
            t |> run("{f}") @(t : T?) {
                format_cells(t, f)
            }
        }
    }
}

//! x cut in shares, each summed on its own and the sums put together: the form a wide window takes, asked for by name
def run_vul_shares(t : T?) {
    return if (!vk_up(t))
    let asked = g_cm2_splitk
    with_put_back(${ g_cm2_splitk = asked; }) {
        with_own_picks() {
            g_cm2_splitk = 4l
            for (f in [KqFmt.q8, KqFmt.k4]) {
                var inscope k <- make_vul_kit(WINDOW)
                k.split_most = vk_max_storage_range()       // a small card's own bound leaves no room for a second share
                var inscope wide <- weights_of(t, f, [(d = 256l, n = 2048l), (d = 128l, n = 2048l)])
                var inscope m <- vul_mul(k, wide.room, wide.planes)
                t |> equal(land_vul_kit(k), "")
                t |> success(mul_scratch(k, m) >= 4l * WINDOW * 256l * 4l, "{f}: there is room for four shares of the wider plane's sums")
                for (rows in [40l, WINDOW]) {
                    check_mul(t, k, f, m, wide.file, window_rows(rows), 0l, false)
                }
            }
        }
    }
}

//! windows of up to a tile's rows: whole at a knee of 0, in shares at one of 256 and as a full window is cut, the CPU's sums either way
def run_vul_few_rows(t : T?) {
    return if (!vk_up(t))
    let splits = g_gpu.coopmat_mode == COOPMAT_CM2 && g_gpu.sm_count > 0       // a card that names no count of its cores cuts nothing
    with_own_picks() {
        for (f in [KqFmt.q8, KqFmt.k4]) {
            var whole = ""
            for (knee in [0l, 256l, KNEE_AS_FULL]) {
                var inscope k <- make_vul_kit(WINDOW)
                k.split_most = vk_max_storage_range()
                set_vk_split_k_tgs(f, knee)
                var inscope w <- weights_of(t, f, [(d = 256l, n = 2048l), (d = 128l, n = 2048l)])
                var inscope m <- vul_mul(k, w.room, w.planes)
                t |> equal(land_vul_kit(k), "")
                let way = window_way(k, m, window_rows(32l))
                whole = knee == 0l ? way : whole
                t |> equal(way != whole, splits && knee != 0l, "{f} at a knee of {knee}: the sums are cut on the vendor's own matrix cores alone")
                for (rows in [2l, 20l, 32l]) {
                    check_mul(t, k, f, m, w.file, window_rows(rows), 0l, false)
                    t |> equal(window_way(k, m, window_rows(rows)), way, "{f}, {rows} rows: padded to a tile's, they go one way")
                }
            }
        }
    }
}

//! a format's first multiply of a prompt's window races its knee, where the card has the matrix cores it splits on; later kits go by it
def run_vul_split_races(t : T?) {
    return if (!vk_up(t))
    let races = g_gpu.coopmat_mode == COOPMAT_CM2
    with_own_picks() {
        for (f, turn in [KqFmt.iq4xs, KqFmt.iq4xs, KqFmt.k6], range(3)) {
            var inscope k <- make_vul_kit(WINDOW)
            let before = k.raced
            var inscope w <- weights_of(t, f, [(d = 256l, n = 1024l)])
            var inscope steps <- vul_mul(k, w.room, w.planes, true)
            t |> success(k.raced == before && mul_scratch(k, steps) == 0l, "{f}, turn {turn}: planes multiplied by steps alone race nothing, and have no scratch")
            t |> equal(refuse_mul(k, steps, STEP), "")
            let pools = length(g_gpu.desc_pools)
            var inscope m <- vul_mul(k, w.room, w.planes)
            t |> equal(length(g_gpu.desc_pools), pools, "{f}, turn {turn}: the race's sets are gone with it")
            t |> equal(k.raced - before, races && turn != 1 ? 1 : 0, "{f}, turn {turn}: raced once")
            t |> equal(vk_split_raced(f), races, "... and on record")
            t |> equal(k.knees[int(f)], vk_split_k_tgs(f), "... which the kit goes by")
        }
    }
}

//! a kit on a card with no race on record runs both and counts it, where the card has the room; one with a record leaves the picks alone
def run_vul_raced_picks(t : T?) {
    return if (!vk_up(t))
    let none = VkBoxPicks()
    with_own_picks() {
        let marker = 1l << 40l          // a bit no alternate has
        var inscope up <- make_vul_kit(WINDOW)
        put_vk_box_picks(VkBoxPicks(split_k = 777l, alt = marker, raced_on = "another card"))
        t |> success(!vul_race_picks(1ul << 46ul) && !vul_race_split_of(KqFmt.iq4xs, 1ul << 46ul) && vk_picks_unraced(), "a card with no room races nothing")
        t |> equal([vk_split_k_tgs(), vk_alt_stamps(), vk_split_k_tgs(KqFmt.iq4xs)], [none.split_k, none.alt, none.split_k], "... and another card's picks are not its own")
        for (on, raced in [vk_card(), "another card", ""], [0, 1, 1]) {
            put_vk_box_picks(VkBoxPicks(split_k = 777l, alt = marker, raced_on = on))
            var inscope k <- make_vul_kit(WINDOW)
            t |> equal(k.err, "")
            t |> equal(k.raced, raced, "with the races of '{on}' on record")
            t |> equal(vk_alt_stamps() == marker, raced == 0 || (vk_alt_pinned() && on == ""), "... whose picks stand, and stand unraced under DASLLAMA_VK_ALT_STAMPS")
            t |> success(on != "another card" || vk_split_k_tgs() != 777l, "a race the card has no kernels for leaves the default, not another card's")
            t |> success(!vk_picks_unraced(), "on record from here on")
        }
        var inscope room <- block_of(t, 1024l)
        t |> success(ensure_router_gemv_cls(), "a kernel a model's step binds")
        vk_as(up.own) $ {
            seat_router_gemv_cls(fixed_array(take(room.b, 64l), take(room.b, 64l), take(room.b, 64l), take(room.b, 64l)))
        }
        for (raced in [0, 1]) {
            put_vk_box_picks(VkBoxPicks())
            var inscope k <- make_vul_kit(WINDOW)
            t |> equal(k.raced, raced, "beside a model with steps bound the picks' race waits, and once that is gone it runs")
            t |> equal(vk_picks_unraced(), raced == 0)
            vk_drop_owner(up.own)
        }
        let forced = g_coopmat_mode_force
        with_put_back(${ g_coopmat_mode_force = forced; g_gpu.card = ""; }) {
            var inscope cards : table<string>
            for (mode in [-1, COOPMAT_SDOT4, COOPMAT_MM]) {
                g_coopmat_mode_force = mode
                g_gpu.card = ""
                cards |> insert(vk_card())
            }
            t |> equal(length(cards), 3, "a card whose kernels a setting swaps is another one to a race, and another at each value")
        }
    }
}

//! what a load raced on this card is in the box's file: the next process on the card reads it there and races nothing
def run_vul_races_kept(t : T?) {
    return if (!vk_up(t))
    if (vk_alt_pinned() || !empty(vk_kernel_settings())) {
        t |> skip("{vk_alt_pinned() ? "DASLLAMA_VK_ALT_STAMPS" : vk_kernel_settings()} is set: no file keeps the races of a load")
        return
    }
    let path = path_join(test_temp_dir(), "vulkan_box_races.json")
    let splits = g_gpu.coopmat_mode == COOPMAT_CM2 ? 1 : 0
    with_own_picks() {
        t |> success(fwrite(path, "\{\"kernel_library\":\"\",\"runtime\":\{\"metal_tensor\":\"\"\}\}"), "a box's file with no race")
        var picks : array<int64>
        for (turn, raced in range(2), [1 + splits, 0]) {
            put_vk_box_picks(VkBoxPicks())      // as a process starts
            set_vk_card("")
            apply_box_profile_runtime_at(path)
            set_vk_card(vk_card())              // as its device comes up
            var inscope k <- make_vul_kit(WINDOW)
            var inscope w <- weights_of(t, KqFmt.k4, [(d = 256l, n = 1024l)])
            var inscope m <- vul_mul(k, w.room, w.planes)
            t |> equal(k.raced, raced, "load {turn}: the picks' races, and the format's on the vendor's own matrix cores")
            t |> equal(land_vul_kit(k), "")
            var inscope now <- [vk_split_k_tgs(), vk_alt_stamps(), vk_split_k_tgs(KqFmt.k4), k.knees[int(KqFmt.k4)]]
            if (turn == 0) {
                picks := now
            }
            t |> equal(now, picks, "load {turn}: the picks")
        }
        apply_box_profile_runtime(path)
        remove(path)
    }
}

//! a feed-forward block the way a driver records it: `f` its gate and up and `g` its way back, against the CPU
def private block_cell(t : T?; f, g : KqFmt; run : MulRun) {
    let dim = 512l
    let hidden = 1024l
    let eps = 1.0e-5
    var inscope k <- make_vul_kit(WINDOW)
    var inscope into <- weights_of(t, f, [(d = hidden, n = dim), (d = hidden, n = dim)])
    var inscope back <- weights_of(t, g, [(d = dim, n = hidden)])
    var inscope m_in <- vul_mul(k, into.room, into.planes)
    var inscope m_out <- vul_mul(k, back.room, back.planes)
    t |> equal(land_vul_kit(k), "")
    let rows = run.step ? run.rows : padded_rows(run.rows)
    let read_in = mul_forms(m_in, run)
    let read_out = mul_forms(m_out, run)
    let scratch_bytes = max(mul_scratch(k, m_in), mul_scratch(k, m_out))
    var inscope room <- block_of(t, rows * (dim + hidden) * 4l * 8l + scratch_bytes + 4194304l)
    let x = take_floats(room.b, rows, dim)
    let more = take_floats(room.b, rows, dim)
    let norm = take_floats(room.b, 1l, dim)
    let v = take_x(room.b, rows, dim, read_in)
    let h = take_x(room.b, rows, hidden, read_out)
    let gate = take_floats(room.b, rows, hidden)
    let up = take_floats(room.b, rows, hidden)
    let y = take_floats(room.b, rows, dim)
    let scratch = take(room.b, scratch_bytes)
    var inscope x0 <- make_rows(run.rows, dim, 5u)
    var inscope m0 <- make_rows(run.rows, dim, 15u)
    var inscope w0 <- make_rows(1l, dim, 25u)
    put(x, x0)
    put(more, m0)
    put(norm, w0)
    let say = "{f} and {g}, {run.rows} rows, {run.step ? "step" : "window"}"
    send(t, say) $(var s) {
        norm_rows(s, x, more, norm, dim, run, eps, read_in, v)
        run_gated(s, k, m_in, ACT_SILU, run, v, gate, up, read_out, h, scratch)
        run_mul_onto(s, k, m_out, run, h, y, x, norm, eps, read_in, v, scratch)
        run_gated(s, k, m_in, ACT_SILU, run, v, gate, up, read_out, h, scratch)
        run_mul(s, k, m_out, run, h, [VulY(at = y, stride = dim)], scratch)
    }
    var inscope got_x <- download(rows_at(x, 0l, run.rows, dim * 4l), type<float>)
    var inscope got_y <- download(rows_at(y, 0l, run.rows, dim * 4l), type<float>)
    var inscope want_y : array<float>
    ffn_twice(into.file, back.file[0], x0, m0, w0, dim, hidden, run.rows, eps, want_y)
    let ex = off_by(got_x, x0)
    let ey = off_by(got_y, want_y)
    t |> success(ex < 0.04, "{say}: the stream off by {ex}")
    t |> success(ey < 0.08, "{say}: the product off by {ey}")
}

def run_vul_blocks(t : T?) {
    return if (!vk_up(t))
    with_own_picks() {
        for (f in [KqFmt.q8, KqFmt.k4, KqFmt.k6]) {
            for (g in [KqFmt.q8, KqFmt.k4]) {
                for (run in [step_rows(1l), step_rows(3l), step_rows(8l), step_rows(STEP), window_rows(40l)]) {
                    block_cell(t, f, g, run)
                }
            }
        }
    }
}

//! a Q8_0 plane and one of another format read one normed `x`, each alone and both, its floats taken too
def private mixed_cell(t : T?; f : KqFmt; run : MulRun; read_q8, read_f, floats : bool) {
    let n = 512l
    let eps = 1.0e-5
    var inscope k <- make_vul_kit(WINDOW)
    var inscope a <- weights_of(t, KqFmt.q8, [(d = 256l, n = n)])
    var inscope b <- weights_of(t, f, [(d = 128l, n = n)])
    var inscope m_a <- vul_mul(k, a.room, a.planes)
    var inscope m_b <- vul_mul(k, b.room, b.planes)
    t |> equal(land_vul_kit(k), "")
    let rows = run.step ? run.rows : padded_rows(run.rows)
    var forms : VulForms
    if (read_q8) {
        forms |= mul_forms(m_a, run)
    }
    if (read_f) {
        forms |= mul_forms(m_b, run)
    }
    forms.floats = floats
    let scratch_bytes = max(mul_scratch(k, m_a), mul_scratch(k, m_b))
    var inscope room <- block_of(t, rows * n * 4l * 12l + scratch_bytes + 4194304l)
    let x = take_floats(room.b, rows, n)
    let norm = take_floats(room.b, 1l, n)
    var every = forms
    every.floats = true
    let v = take_x(room.b, rows, n, every)
    let y_a = take_floats(room.b, rows, 256l)
    let y_b = take_floats(room.b, rows, 128l)
    let scratch = take(room.b, scratch_bytes)
    var inscope x0 <- make_rows(run.rows, n, 5u)
    var inscope w0 <- make_rows(1l, n, 25u)
    put(x, x0)
    put(norm, w0)
    let say = "{f} and Q8_0, {run.rows} rows, {run.step ? "step" : "window"}, {forms}"
    send(t, say) $(var s) {
        norm_rows(s, x, VUL_NONE, norm, n, run, eps, forms, v)
        if (read_q8) {
            run_mul(s, k, m_a, run, v, [VulY(at = y_a, stride = 256l)], scratch)
        }
        if (read_f) {
            run_mul(s, k, m_b, run, v, [VulY(at = y_b, stride = 128l)], scratch)
        }
    }
    var inscope want <- normed(x0, w0, n, run.rows, eps)
    if (read_q8) {
        var inscope got <- download(y_a, type<float>)
        let far = worst(a.file[0].w, 256l, n, want, run.rows, 256l, unsafe(addr<float const?>(got[0])))
        t |> success(far < BAR, "{say}: Q8_0 off by {far}")
    }
    if (read_f) {
        var inscope got <- download(y_b, type<float>)
        let far = worst(b.file[0].w, 128l, n, want, run.rows, 128l, unsafe(addr<float const?>(got[0])))
        t |> success(far < BAR, "{say}: the other off by {far}")
    }
    if (floats) {
        var inscope got <- download(rows_at(v.floats, 0l, run.rows, n * 4l), type<float>)
        let far = off_by(got, want)
        t |> success(far < 1.0e-4, "{say}: the floats off by {far}")
    }
}

def run_vul_mixed(t : T?) {
    return if (!vk_up(t))
    with_own_picks() {
        for (f in [KqFmt.k4, KqFmt.iq4nl]) {
            for (run in [step_rows(1l), step_rows(3l), step_rows(STEP), window_rows(40l)]) {
                for (read_q8, read_f, floats in [true, true, true, false], [true, true, false, true], [false, true, true, true]) {
                    mixed_cell(t, f, run, read_q8, read_f, floats)
                }
            }
        }
    }
}

def run_vul_refusals(t : T?) {
    return if (!vk_up(t))
    with_own_picks() {
        var inscope k <- make_vul_kit(WINDOW)
        var inscope w <- weights_of(t, KqFmt.q8, [(d = 32l, n = 288l)])
        var inscope m <- vul_mul(k, w.room, w.planes)
        t |> equal(refuse_mul(k, m, STEP), "", "whole Q8_0 blocks are a row")
        m.planes[0].fmt = KqFmt.k4
        t |> success(refuse_mul(k, m, 1l) |> find("288") >= 0, "a row of 288 is no whole superblocks")
        m.planes[0].fmt = KqFmt.mx4
        t |> success(refuse_mul(k, m, 1l) |> find("mx4") >= 0)
        t |> equal(refuse_norm(1024l), "")
        t |> success(refuse_norm(8193l) |> find("8193") >= 0)
    }
}
