options gen2
options _dasllama_internal = true
options _metal_manual_dispatch = true

module _metal_mul_cells shared public

require dastest/testing_boost public
require _metal4_probe
require _compares   // nan_wide_diff
require _mul_planes
require dasllama/dasllama_common   // set_metal_tensor_crowns
require dasllama/dasllama_env   // g_env_metal
require _metal_boxes
require dasllama/dasllama_metal_mul
require dasllama/dasllama_box_runtime   // with_step_races
require dasllama/dasllama_kqformat
require dasllama/dasllama_lever   // with_put_back
require dasllama/dasllama_convert
require dasllama/dasllama_gguf
require daslib/enum_trait   // a loop over the kernels' roles
require daslib/fio
require daslib/json_boost
require daslib/linq   // any
require daslib/f16_cvt
require daslib/math_bits
require daslib/math_boost
require daslib/strings_boost
require strings
require math

// `encode_muls` over random planes against the same sum on the CPU: no model, one shape a form.

struct Plane {
    d : int64
    n : int64
    blocks : array<uint8>       //! q8: the file's own blocks; a k plane's quants
    scales : array<uint8>       //! a k plane's, in their Metal form
    w : array<float>            //! the same weights as floats
}

//! random GGUF blocks, baked for the GPU where it does not read them as they lie
def make_k_plane(f : KqFmt; d, n : int64; salt : uint) : Plane {
    var file <- random_blocks(f, d, n, salt)
    var p = Plane(d = d, n = n)
    p.w <- file.w
    if (metal_reads_disk(f)) {
        p.blocks <- file.disk
    } else {
        bake_metal_plane(f, unsafe(addr<uint8 const?>(file.disk[0])), d * n, p.blocks, p.scales)
    }
    return <- p
}

//! an MLX file's codes and its (scale, bias) pairs, already in the plane's form, and the same weights as floats
def private make_mlx_plane(f : KqFmt; d, n : int64; salt : uint) : Plane {
    var p = Plane(d = d, n = n)
    let bytes = metal_plane_bytes(f, d * n)
    p.blocks <- [for (i in range64(bytes.quants)); uint8(mix(uint(i) * 5u + salt) & 255u)]
    p.scales |> resize(bytes.scales)
    let brain = f == KqFmt.mlx4b || f == KqFmt.mlx6b || f == KqFmt.mlx8b
    for (g in range64(bytes.scales / 4l)) {
        let v = 0.0002 + 0.0004 * float(mix(uint(g) + salt) & 255u) / 255.0
        for (half, at in [v, v * -7.0], [0l, 2l]) {
            let bits = brain ? float_bits_to_uint(half) >> 16u : f32_to_f16(half)
            p.scales[g * 4l + at] = uint8(bits & 255u)
            p.scales[g * 4l + at + 1l] = uint8(bits >> 8u)
        }
    }
    p.w |> resize(d * n)
    for (b in range64(d * n / KQ_B32_ELEMS)) {
        dequant_b32_plane_block(f, p.blocks, p.scales, b, p.w, b * KQ_B32_ELEMS)
    }
    return <- p
}

def make_plane(f : KqFmt; d, n : int64; salt : uint) : Plane {
    return <- make_mlx_plane(f, d, n, salt) if (kq_mlx_affine(f))
    return <- make_k_plane(f, d, n, salt)
}

def span_of(k : MetalKit; bytes : uint64) : MetalSpan => MetalSpan(buf = metal_new_buffer(k.dev, bytes))

let private UNWRITTEN = -12345.0        //! what an output holds ahead of a multiply

def floats(s : MetalSpan) : float? => unsafe(reinterpret<float?>(metal_buffer_contents(s.buf)))

def private untouched(y : float const?; at : range64) : bool {
    for (i in at) {
        return false if (unsafe(y[i]) != UNWRITTEN)
    }
    return true
}

def fill(s : MetalSpan; src : array<auto(TT)>) {
    unsafe {
        memcpy(metal_buffer_contents(s.buf), addr(src[0]), uint64(long_length(src)) * uint64(typeinfo sizeof(src[0])))
    }
}

def in_pass(k : MetalKit; blk : block<(enc : MetalComputeEncoder?) : void>) {
    var inscope gpu = MetalPass()
    invoke(blk, open_pass(gpu, k))
    await_pass(gpu)
}

def run_cell(t : T?; k : MetalKit; f : KqFmt; rows : int64; d, n : int64; decode, x_free : bool; box : BoxPicks; want : array<MulForm>;
             slices : int64 = 1l; halves : bool = false) {
    var a = mul_ask(f, d, n, rows, decode, x_free)
    a.halves = halves
    let plans <- [for (_ in range(2)); pick_mul(a, box)]
    let say = "{f}: {rows} rows of {n} by {d}{decode ? ", decode" : ""}{x_free ? "" : ", x held as f32"}"
    t |> equal(join([for (q in plans[0].parts); "{q.form}"], " "), join([for (w in want); "{w}"], " "), say)
    t |> equal(plans[0].slices, slices, say)
    let pad = (rows + 127l) / 128l * 128l
    var p0 <- make_plane(f, d, n, 7u)
    var p1 <- make_plane(f, d, n, 99u)
    var x <- make_rows(rows, n, 5u)
    x |> resize(pad * n)
    var spans <- [for (b in [uint64(pad * n) * 4ul, uint64(pad * n) * 2ul, uint64(METAL_STEP_ROWS * n) * 2ul, uint64(n) * 4ul]); span_of(k, b)]
    let mx = MulX(f32 = spans[0], half = spans[1], grouped = spans[2], sums = spans[3])
    fill(mx.f32, x)
    let stride = decode ? d * 2l : d
    var ys <- [for (_ in range(2)); span_of(k, uint64(pad * stride) * 4ul + 256ul)]
    var ws <- [for (_ in range(2)); span_of(k, uint64(long_length(p0.blocks)) + 64ul)]
    let scratch = span_of(k, muls_scratch(plans) + 256ul)
    fill(ws[0], p0.blocks)
    fill(ws[1], p1.blocks)
    var ss <- [for (_ in range(2)); span_of(k, uint64(long_length(p0.scales)) + 64ul)]
    if (f != KqFmt.q8) {
        fill(ss[0], p0.scales)
        fill(ss[1], p1.scales)
    }
    fill(ys[0], [for (_ in range64(pad * stride)); UNWRITTEN])
    let sites <- [for (w, s, y in ws, ss, ys); mul_site(metal_plane(f, w, s, d * n), d, y, stride)]
    in_pass(k) $(enc) {
        encode_convert(enc, k, plans[0], decode ? round_up(rows, ROWS_A_PASS) : pad, n, mx)
        fence(enc)
        encode_muls(enc, k, plans, sites, n, mx, scratch)
    }
    if (decode) {
        let room = step_room(rows, box)
        t |> success(untouched(floats(ys[0]), range64(room * stride, pad * stride)), "{say}: nothing is written past the {room} rows a step has room for")
    }
    let e0 = worst(p0.w, d, n, x, rows, stride, floats(ys[0]))
    let e1 = worst(p1.w, d, n, x, rows, stride, floats(ys[1]))
    t |> success(e0 < 5.0e-3 && e1 < 5.0e-3, "{say}: off by {e0} and {e1}")
    t |> success(worst(p1.w, d, n, x, 1l, stride, floats(ys[0])) > 5.0e-3, "{say}: the control, the other plane's sums")
    for (s in spans) {
        metal_release(s.buf)
    }
    for (y, w, s in ys, ws, ss) {
        metal_release(s.buf)
        metal_release(y.buf)
        metal_release(w.buf)
    }
    metal_release(scratch.buf)
}

//! a kit for planes of `f`: `unit` = every race and probe went for the matrix unit, else against it
def with_kit(t : T?; f : KqFmt; unit : bool; blk : block<(var k : MetalKit) : void>) {
    with_kit(t, [f], unit, "", blk)
}

//! `blk` with the fused kernels on for one row and for two, whatever DASLLAMA_METAL_KQ_FAT says
def with_fused_kernels(blk : block<void>) {
    let own = metal_kq_fat_mode()
    set_metal_kq_fat(3)
    with_put_back(${ set_metal_kq_fat(own); }) {
        invoke(blk)
    }
}

//! `blk` with `path` a file of its own for tune results; the process has its crowns and its own file's races again after it
def with_tune_file(name : string; blk : block<(path : string) : void>) {
    let path = path_join(test_temp_dir(), name)
    let own = get_metal_tensor_crowns()
    var inscope held <- take_held_races()
    with_put_back(${
        apply_box_profile_runtime(path)     // a path its caller names is written to no more
        put_held_races(held)
        set_metal_tensor_crowns(own)
        remove(path)
    }) {
        invoke(blk, path)
    }
}

//! ... of `formats`, on a box that crowned `more` too
def with_kit(t : T?; formats : array<KqFmt>; unit : bool; more : string; blk : block<(var k : MetalKit) : void>) {
    var inscope crowns <- [for (f in formats); "kq_mulmm_{f}"; where unit]
    if (unit) {
        crowns |> push("mulmm_q8")
    }
    if (!empty(more)) {
        crowns |> push(more)
    }
    with_crowns(join(crowns, ",")) {
        var inscope k <- make_kit()
        if (k.dev == null) {
            t->skip("no Metal device")
        } elif (unit && !metal4_tensor_available(k.dev)) {
            t->skip("no device that compiles the matrix unit's kernels")
        } elif (unit && !k.rows8 && any(formats) $(f) => mul_has(f).matrix8) {
            t->skip("the eight-row kernels are off (DASLLAMA_METAL_ROWS_MT=0), or this unit lays its lanes another way than they take them")
        } else {
            k.rows8 &&= unit
            for (f in formats) {
                kit_add_format(k, f)
            }
            t |> equal(k.err, "")
            with_fused_kernels() {
                invoke(blk, k)
            }
        }
    }
}

//! rows copied by a pass that is sent, not waited for, are there for the pass sent behind it; a wait takes both out
def run_passes(t : T?) {
    with_kit(t, KqFmt.q8, true) $(k) {
        let n = 1000l
        var x <- make_rows(1l, n + 1l, 5u)
        let spans <- [for (_ in range(3)); span_of(k, uint64(n + 1l) * 4ul)]
        fill(spans[0], x)
        fill(spans[2], [for (_ in range64(n + 1l)); -7.0])
        var inscope gpu = MetalPass()
        copy_row(open_pass(gpu, k), k, spans[0], spans[1], n + 1l)
        send_pass(gpu)
        copy_row(open_pass(gpu, k), k, spans[1] + 4ul, spans[2], n)
        send_pass(gpu)
        t |> equal(length(gpu.sent), 2)
        land(gpu.sent)
        t |> equal(length(gpu.sent), 0)
        for (i in range64(n)) {
            if (unsafe(floats(spans[2])[i]) != x[i + 1l]) {
                t |> failure("float {i} of the copied row")
                break
            }
        }
        t |> equal(unsafe(floats(spans[2])[n]), -7.0, "past the row")
        for (s in spans) {
            metal_release(s.buf)
        }
    }
}

//! every q8 form the picker names, two planes side by side over one x, against the CPU's sums
def run_q8_forms(t : T?) {
    with_kit(t, KqFmt.q8, true) $(k) {
        let f = KqFmt.q8
        let box = BoxPicks()
        for (n in [GEMV_SG_MAX_N, 2048l]) {     // the last width of the short form, and one past it
            run_cell(t, k, f, 1l, 512l, n, true, true, box, [MulForm.gemv])
            run_gate_up(t, k, 516l, n)
        }
        run_cell(t, k, f, 2l, 512l, 1024l, true, true, box, [MulForm.rows2])
        run_cell(t, k, f, 3l, 512l, 1024l, true, true, box, [MulForm.rows8])
        run_cell(t, k, f, 8l, 576l, 768l, true, false, box, [MulForm.rows8])
        run_cell(t, k, f, 9l, 512l, 1024l, true, true, box, [MulForm.rows8])
        run_cell(t, k, f, METAL_STEP_ROWS, 576l, 768l, true, false, box, [MulForm.rows8])
        run_wide(t, k, f, box, [MulForm.rows8], [MulForm.split16], [MulForm.split])
        for (free in [true, false]) {
            run_cell(t, k, f, 5l, 512l, 2048l, false, free, box, [MulForm.split16])
            run_cell(t, k, f, 40l, 512l, 1024l, false, free, box, [MulForm.split])
            run_cell(t, k, f, 90l, 4096l, 256l, false, free, box, [MulForm.tile])
        }
        run_cell(t, k, f, 150l, 4096l, 256l, false, false, box, [MulForm.tile128, MulForm.tile])
        run_cell(t, k, f, 300l, 2048l, 256l, false, true, box, [MulForm.tile128, MulForm.tile])
        run_cell(t, k, f, 2080l, 256l, 1024l, false, true, box, [MulForm.unpack128, MulForm.unpack_split])
        let grid = BoxPicks(split_unpack = 0l)
        run_cell(t, k, f, 2080l, 256l, 512l, false, true, grid, [MulForm.unpack128, MulForm.unpack])
        run_cell(t, k, f, 33l, 512l, 1024l, false, true, box, [MulForm.split, MulForm.gemv])
        run_cell(t, k, f, 98l, 4096l, 256l, false, true, box, [MulForm.tile, MulForm.rows2])
        let cut = BoxPicks(unpack_bytes = 100000ul, unpack_min_grid = 1l, tall_floor = 1l)
        run_cell(t, k, f, 2049l, 256l, 512l, false, true, cut, [MulForm.unpack128, MulForm.gemv], 4l)
        run_cell(t, k, f, 2080l, 256l, 512l, false, true, cut, [MulForm.unpack128, MulForm.unpack_split], 4l)
    }
}

//! what rows of x are to be multiplied by for the largest sum two planes make of them to be 4, where a gate tells itself from a product
def private to_size(a, b : Loaded; d, n : int64; x : array<float>; rows : int64) : float {
    var most = 0.0
    for (l in [unsafe(addr(a)), unsafe(addr(b))]) {
        var inscope sums <- mul_floats(l.p.w, d, n, x, rows)
        for (v in sums) {
            most = max(most, abs(v))
        }
    }
    return 4.0 / most
}

def private scale(var x : array<float>; by : float) {
    for (v in x) {
        v *= by
    }
}

//! how far `got` is from what a gate and an up make of a value, over the size of the three
def private gate_gap(got, gate, up : float) : float => nan_wide_diff(got, gate / (1.0 + exp(-gate)) * up) / (abs(gate * up) + abs(gate) + abs(up) + 1.0)

//! a row through a q8 gate and up in one dispatch, against the CPU's silu(gate) x up
def private run_gate_up(t : T?; k : MetalKit; d, n : int64) {
    let f = KqFmt.q8
    let a <- load_plane(k, f, d, n, 7u)
    let b <- load_plane(k, f, d, n, 99u)
    var x <- make_rows(1l, n, 5u)
    scale(x, to_size(a, b, d, n, x, 1l))
    let spans <- [for (_ in range(2)); span_of(k, uint64(max(d, n) + 1l) * 4ul)]
    fill(spans[0], x)
    fill(spans[1], [for (_ in range64(d + 1l)); -7.0])
    in_pass(k) $(enc) {
        encode_gate_up(enc, k, plane_of(f, a), plane_of(f, b), d, n, spans[0], spans[1])
    }
    var gap, turned = 0.0
    for (at in range64(d)) {
        var gate, up = 0.0
        for (j in range64(n)) {
            gate += a.p.w[at * n + j] * x[j]
            up += b.p.w[at * n + j] * x[j]
        }
        gap = max(gap, gate_gap(unsafe(floats(spans[1])[at]), gate, up))
        turned = max(turned, gate_gap(unsafe(floats(spans[1])[at]), up, gate))
    }
    t |> success(gap < 5.0e-3, "{d} values of {n}: gate and up, off by {gap}")
    t |> success(turned > 5.0e-3, "{d} values of {n}: the control, the up plane as the gate, is off by {turned}")
    t |> equal(unsafe(floats(spans[1])[d]), -7.0, "{d} values of {n}: past the row")
    for (s in spans) {
        metal_release(s.buf)
    }
    drop(a)
    drop(b)
}

//! a plane, and its weights and scales on the card
struct Loaded {
    p : Plane
    w : MetalSpan
    s : MetalSpan
}

def load_plane(k : MetalKit; f : KqFmt; d, n : int64; salt : uint) : Loaded {
    var l = Loaded(p <- make_plane(f, d, n, salt))
    l.w = span_of(k, uint64(long_length(l.p.blocks)) + 256ul)
    l.s = span_of(k, uint64(long_length(l.p.scales)) + 256ul)
    fill(l.w, l.p.blocks)
    if (!empty(l.p.scales)) {
        fill(l.s, l.p.scales)
    }
    return <- l
}

def plane_of(f : KqFmt; l : Loaded) : MetalPlane => metal_plane(f, l.w, l.s, l.p.d * l.p.n)

def drop(l : Loaded) {
    metal_release(l.w.buf)
    metal_release(l.s.buf)
}

//! two planes of unlike widths, cut in pieces of unlike sizes: the partial sums of one are added up while the other is unpacked
def private run_uneven_cuts(t : T?; k : MetalKit; f : KqFmt; rows, d0, d1, n : int64; box : BoxPicks) {
    let ds = [d0, d1]
    let say = "{f}: {rows} rows of {n} by {d0} and {d1}, cut"
    let plans <- [for (d in ds); pick_mul(mul_ask(f, d, n, rows, false), box)]
    for (p in plans) {
        t |> success(p.slices > 1l && p.partial != 0ul, "{say}: {p.slices} pieces, {p.partial} bytes of partial sums")
    }
    t |> success(plans[0].unpacked != plans[1].unpacked, "{say}: pieces of two sizes")
    t |> equal(muls_scratch(plans), 2ul * (max(plans[0].unpacked, plans[1].unpacked) + max(plans[0].partial, plans[1].partial)), "{say}: two rooms for the largest of each")
    let pad = (rows + 127l) / 128l * 128l
    var x <- make_rows(rows, n, 5u)
    x |> resize(pad * n)
    let f32 = span_of(k, uint64(pad * n) * 4ul)
    let half = span_of(k, uint64(pad * n) * 2ul)
    let mx = MulX(f32 = f32 + 0ul, half = half + 0ul)
    fill(f32, x)
    let ps <- [for (d, salt in ds, [7u, 99u]); load_plane(k, f, d, n, salt)]
    let ys <- [for (d in ds); span_of(k, uint64(pad * d) * 4ul)]
    let sites <- [for (p, y, d in ps, ys, ds); mul_site(plane_of(f, p), d, y, d)]
    let scratch = span_of(k, muls_scratch(plans) + 256ul)
    in_pass(k) $(enc) {
        encode_convert(enc, k, plans[0], pad, n, mx)
        fence(enc)
        encode_muls(enc, k, plans, sites, n, mx, scratch)
    }
    for (p, y, d in ps, ys, ds) {
        let off = worst(p.p.w, d, n, x, rows, d, floats(y))
        t |> success(off < 5.0e-3, "{say}: the plane of {d} is off by {off}")
        let miss = worst(p.p.w, d, n, x, 1l, d, unsafe(floats(y) + d))
        t |> success(miss > 5.0e-3 && miss < INFINITE_DIFF, "{say}: the control, the plane of {d} a row off, by {miss}")
        metal_release(y.buf)
        drop(p)
    }
    metal_release(f32.buf)
    metal_release(half.buf)
    metal_release(scratch.buf)
}

//! two planes of half floats over one x, against the CPU's sums, in rows no format of blocks has
def run_half_forms(t : T?) {
    var inscope k <- make_kit()
    if (k.dev == null || !metal4_tensor_available(k.dev)) {
        t->skip("no device that compiles the matrix unit's kernels")
        return
    }
    kit_add_halves(k)
    t |> equal(k.err, "")
    run_half_cell(t, k, 40l, 192l, 320l, BoxPicks(), [MulForm.unpack_split])
    run_half_cell(t, k, 40l, 1152l, 1152l, BoxPicks(split_unpack = 0l), [MulForm.unpack])
    run_half_cell(t, k, 300l, 2048l, 1152l, BoxPicks(), [MulForm.unpack128, MulForm.unpack])
    run_half_cell(t, k, 256l, 4352l, 576l, BoxPicks(), [MulForm.unpack128])
}

def private run_half_cell(t : T?; k : MetalKit; rows, d, n : int64; box : BoxPicks; want : array<MulForm>) {
    let say = "half floats: {rows} rows of {n} by {d}"
    let plans <- [for (_ in range(2)); pick_half_mul(d, n, rows, box)]
    t |> equal(join([for (q in plans[0].parts); "{q.form}"], " "), join([for (w in want); "{w}"], " "), say)
    let pad = (rows + 127l) / 128l * 128l
    let ws <- [for (salt in [7u, 99u]); [for (v in make_rows(d, n, salt)); f16_to_f32(f32_to_f16(v))]]
    var x <- make_rows(rows, n, 5u)
    x |> resize(pad * n)
    let f32 = span_of(k, uint64(pad * n) * 4ul)
    let half = span_of(k, uint64(pad * n) * 2ul)
    let mx = MulX(f32 = f32 + 0ul, half = half + 0ul)
    fill(f32, x)
    let planes <- [for (_w in ws); span_of(k, uint64(d * n) * 2ul)]
    for (p, w in planes, ws) {
        fill(p, [for (v in w); uint16(f32_to_f16(v))])
    }
    let ys <- [for (_ in range(2)); span_of(k, uint64(pad * d) * 4ul)]
    let scratch = span_of(k, muls_scratch(plans) + 256ul)
    let sites <- [for (p, y in planes, ys); mul_site(metal_half_plane(p), d, y, d)]
    in_pass(k) $(enc) {
        encode_convert(enc, k, plans[0], pad, n, mx)
        fence(enc)
        encode_muls(enc, k, plans, sites, n, mx, scratch)
    }
    for (w, y in ws, ys) {
        let off = worst(w, d, n, x, rows, d, floats(y))
        t |> success(off < 5.0e-3, "{say}: off by {off}")
    }
    let miss = worst(ws[1], d, n, x, 1l, d, floats(ys[0]))
    t |> success(miss > 5.0e-3 && miss < INFINITE_DIFF, "{say}: the control, the other plane's sums, by {miss}")
    metal_release(f32.buf)
    metal_release(half.buf)
    metal_release(scratch.buf)
    for (p, y in planes, ys) {
        metal_release(p.buf)
        metal_release(y.buf)
    }
}

//! two to `most` rows of a format that is raced, under each end of its races; a longer step is another kernel's on this box
def private run_few(t : T?; k : MetalKit; f : KqFmt; box : BoxPicks; most : int64) {
    return if (!mul_has(f).two_half)
    for (rows in [2l, 3l, 4l, 7l, 8l]) {
        break if (rows > most)
        let whole = rows == 2l ? MulForm.rows2 : MulForm.walk
        run_cell(t, k, f, rows, 576l, 768l, true, true, raced_box(box, f, FormatRace.few_half | FormatRace.few_alone), [whole])
        run_cell(t, k, f, rows, 576l, 768l, true, false, raced_box(box, f, FormatRace.few_half), [whole])
        run_cell(t, k, f, rows, 512l, 1024l, true, true, raced_box(box, f, FormatRace.few_alone), [for (_ in range64(rows)); MulForm.gemv])
        if (f == KqFmt.k4) {
            var inscope pairs <- [for (_ in range64(rows / 2l)); MulForm.rows2_tile]
            if (rows % 2l != 0l) {
                pairs |> push(MulForm.gemv)
            }
            run_cell(t, k, f, rows, 576l, 768l, true, true, raced_box(box, f, FormatRace.two_tile), pairs)
        }
    }
}

//! nine to thirty-two rows of a step by `eights`, and in one tile where the box's races crowned it: `short` up to sixteen rows, `tile` past them
def private run_wide(t : T?; k : MetalKit; f : KqFmt; box : BoxPicks; eights, short, tile : array<MulForm>) {
    let won = tiles_box(box, f, ROWS_A_PASS + 1l, METAL_STEP_ROWS)
    for (free in [true, false]) {
        run_cell(t, k, f, 24l, 576l, 768l, true, free, box, eights)
        run_cell(t, k, f, 12l, 512l, 1024l, true, free, won, short)
        run_cell(t, k, f, 20l, 512l, 1024l, true, free, won, tile)
        run_cell(t, k, f, 32l, 512l, 2048l, true, free, won, tile)
    }
    run_cell(t, k, f, 17l, 512l, 1024l, true, true, won, tile)
    let has = mul_has(f)
    if (has.walk_half && !takes_rows8(has, box)) {     // eights of unlike kinds: a walk reads halves, a tile of eight and one row floats
        let halves = raced_box(box, f, FormatRace.few_half)
        run_cell(t, k, f, 9l, 576l, 768l, true, true, halves, [MulForm.walk, MulForm.gemv])
        run_cell(t, k, f, 13l, 576l, 768l, true, true, halves, [MulForm.walk, MulForm.walk])
        if (has.tiles8 && unit_tiles(f, box)) {
            run_cell(t, k, f, 12l, 576l, 768l, true, true, tiles_box(halves, f, 5l, 8l), [MulForm.split8, MulForm.walk])
        }
    }
}

//! every form the picker names for any other format, its slower ways where a kernel is missing
def run_forms(t : T?; f : KqFmt) {
    with_kit(t, f, true) $(k) {
        let has = mul_has(f)
        let box = BoxPicks()
        let few = has.matrix8 ? MulForm.rows8 : MulForm.walk
        let crowns = get_metal_tensor_crowns()
        set_metal_tensor_crowns("mulmm_q8")         // which kernel a row alone takes is the box's race otherwise
        run_cell(t, k, f, 1l, 64l, 1024l, true, true, box, [MulForm.gemv])
        run_cell(t, k, f, 1l, 256l, 4096l, true, true, box, [MulForm.gemv])
        run_cell(t, k, f, 1l, 2048l, 256l, true, true, box, [MulForm.gemv])
        for (raced in ["mulmm_q8,kq_gemv_{f}_f4", "mulmm_q8"]) {
            set_metal_tensor_crowns(raced)
            run_cell(t, k, f, 1l, 2048l, 4096l, true, true, box, [MulForm.gemv])
        }
        for (free in [true, false]) {
            run_cell(t, k, f, 2l, 512l, 1024l, true, free, box, [MulForm.rows2])
            run_cell(t, k, f, 2l, 2048l, 256l, true, free, box, [MulForm.rows2])
            run_cell(t, k, f, 3l, 512l, 1024l, true, free, box, [few])
            run_cell(t, k, f, 4l, 2048l, 256l, true, free, box, [few])
            run_cell(t, k, f, 7l, 2048l, 256l, true, free, box, [few])
            run_cell(t, k, f, 8l, 576l, 768l, true, free, box, [few])
            if (has.matrix8) {
                run_cell(t, k, f, 13l, 2048l, 256l, true, free, box, [few])
                run_cell(t, k, f, METAL_STEP_ROWS, 512l, 1024l, true, free, box, [few])
            } else {
                let four = tiles_box(box, f, 3l, 4l)
                let eight = tiles_box(box, f, 5l, 8l)
                run_cell(t, k, f, 3l, 2048l, 256l, true, free, four, [MulForm.tile8])
                run_cell(t, k, f, 4l, 576l, 768l, true, free, four, [MulForm.split8])
                run_cell(t, k, f, 5l, 576l, 768l, true, free, four, [few])
                run_cell(t, k, f, 4l, 576l, 768l, true, free, eight, [few])
                run_cell(t, k, f, 5l, 2048l, 256l, true, free, eight, [MulForm.tile8])
                run_cell(t, k, f, 8l, 512l, 2048l, true, free, eight, [MulForm.split8])
            }
            run_cell(t, k, f, 5l, 512l, 2048l, false, free, box, [MulForm.split16])
            run_cell(t, k, f, 40l, 512l, 1024l, false, free, box, [MulForm.split])
        }
        let whole = BoxPicks(split_kq = 0l, tall_floor = 1l)
        run_cell(t, k, f, 416l, 512l, 512l, false, true, whole, has.unpack ? [MulForm.unpack128, MulForm.unpack_split] : [MulForm.tile])
        let grid = BoxPicks(split_unpack = 0l, split_kq = 0l, tall_floor = 1l)
        run_cell(t, k, f, 90l, 512l, 256l, false, true, grid, [MulForm.tile])
        run_cell(t, k, f, 90l, 512l, 256l, false, false, grid, [MulForm.tile])
        run_cell(t, k, f, 416l, 512l, 256l, false, true, grid, has.unpack ? [MulForm.unpack128, MulForm.unpack] : [MulForm.tile])
        if (has.unpack) {
            let cut = BoxPicks(split_kq = 0l, tall_floor = 1l, unpack_bytes = 200000ul, unpack_min_grid = 1l)
            run_cell(t, k, f, 416l, 576l, 512l, false, true, cut, [MulForm.unpack128, MulForm.unpack_split], 3l)
            let plain = BoxPicks(split_kq = 0l, split_unpack = 0l, tall_floor = 1l, unpack_bytes = 200000ul, unpack_min_grid = 1l)
            run_cell(t, k, f, 416l, 512l, 512l, false, true, plain, [MulForm.unpack128, MulForm.unpack], 4l)
            let uneven = BoxPicks(tall = false, split_kq = 0l, split_unpack = 4096l, unpack_bytes = 1100000ul, unpack_min_grid = 1l)
            run_uneven_cuts(t, k, f, 416l, 768l, 2048l, 1024l, uneven)
            if (f == KqFmt.k4) {
                run_uneven_cuts(t, k, f, 416l, 2048l, 768l, 1024l, uneven)      // the widest first
            }
        }
        let deep = BoxPicks(tall_kq_bytes = 1ul)
        run_cell(t, k, f, 150l, 512l, 512l, false, true, deep, [MulForm.tile128, MulForm.tile])
        for (free in [true, false]) {
            run_cell(t, k, f, 65l, 512l, 1024l, false, free, box, [MulForm.split, MulForm.gemv])
            run_cell(t, k, f, 66l, 512l, 256l, false, free, grid, [MulForm.tile, MulForm.rows2])
        }
        run_few(t, k, f, box, has.matrix8 ? 2l : 8l)
        run_wide(t, k, f, box, [for (_ in range(has.matrix8 ? 1 : 3)); few], [MulForm.split16], [MulForm.split])
        run_cell(t, k, f, 66l, 512l, 256l, false, true, raced_box(grid, f, FormatRace.few_half), [MulForm.tile, MulForm.rows2])
        set_metal_tensor_crowns(crowns)
        run_table_rows(t, k, f)
        for (rows in range64(metal_fused_rows(f))) {
            run_fused(t, k, f, rows + 1l)
        }
    }
}

//! every form the picker names for a GPU with no matrix unit
def run_plain_forms(t : T?; f : KqFmt) {
    with_kit(t, f, false) $(var k) {
        for (rows in range64(metal_fused_rows(f))) {
            run_fused(t, k, f, rows + 1l)
        }
        if (f == KqFmt.q8) {
            for (n in [GEMV_SG_MAX_N, 2048l]) {     // the last width of the short form, and one past it
                run_gate_up(t, k, 516l, n)
            }
        }
        let box = off_the_unit(BoxPicks(half_tiles = false, tall = false))
        let few = mul_has(f).plain8 ? MulForm.plain8 : MulForm.walk
        for (free in [true, false]) {
            run_cell(t, k, f, 1l, 512l, 1024l, true, free, box, [MulForm.gemv])
            run_cell(t, k, f, 2l, 512l, 1024l, true, free, box, [MulForm.rows2])
            for (rows in [3l, 5l, 8l]) {
                run_cell(t, k, f, rows, 576l, 768l, true, free, box, [few])
            }
            for (rows in [3l, 8l]) {
                run_cell(t, k, f, rows, 576l, 768l, true, free, tiles_box(box, f, 3l, 8l, true), [MulForm.plain_split])
            }
            run_cell(t, k, f, 8l, 512l, 1024l, false, free, box, [few])
            run_cell(t, k, f, 9l, 512l, 1024l, false, free, box, [MulForm.plain_split])
            run_cell(t, k, f, 65l, 512l, 2048l, false, free, box, [MulForm.plain_split, MulForm.gemv])
            if (mul_has(f).plain8) {
                run_cell(t, k, f, 72l, 512l, 1024l, false, free, box, [MulForm.plain_split, MulForm.plain8])
            } else {
                run_cell(t, k, f, 67l, 512l, 1024l, false, free, box, [MulForm.plain_split])
            }
        }
        run_few(t, k, f, box, 8l)
        run_wide(t, k, f, box, [for (_ in range(3)); few], [MulForm.plain_split], [MulForm.plain_split])
        let whole = off_the_unit(BoxPicks(half_tiles = false, tall = false, split_q8_plain = 0l, split_kq_plain = 0l))
        run_cell(t, k, f, 90l, 576l, 768l, false, true, whole, [MulForm.plain])
        run_cell(t, k, f, 66l, 512l, 256l, false, false, whole, [MulForm.plain, MulForm.rows2])
        if (!metal4_tensor_available(k.dev)) {
            t->skip("this system's compiler has no tiles over half floats")
        } else {
            t |> success(k.half_tiles, "the tiles over half floats compile")
            let unpacks = off_the_unit(BoxPicks(tall = false, unpack_min_grid = 1l))
            run_cell(t, k, f, 41l, 512l, 512l, false, true, unpacks, [MulForm.unpack_split])
            run_cell(t, k, f, 32l, 512l, 512l, false, true, unpacks, [MulForm.plain_split])
            run_cell(t, k, f, 5l, 512l, 512l, false, false, unpacks, [MulForm.unpack_split], 1l, true)
            let cut = off_the_unit(BoxPicks(tall = false, unpack_min_grid = 1l, unpack_bytes = 200000ul, split_unpack = 0l))
            run_cell(t, k, f, 96l, 512l, 512l, false, true, cut, [MulForm.unpack], 4l)
        }
        for (r in type<KernelRole>) {
            let c = kernel_cell(f, r)
            t |> success(!key_exists(k.kernels, c.entry) || find(c.source, "mpp::tensor_ops") < 0, "{r} is a kernel of the matrix unit")
        }
    }
}

//! a unit whose lanes lie another way than the eight-row kernels take them, on a box where the tiles of `f` lost to simdgroup matrices, or `won`; a k
//! format's tile of eight has a race of its own, lost and won
def run_unlike_unit(t : T?; f : KqFmt; won : bool) {
    let tiles = won ? "kq_mulmm_{f}" : "mulmm_q8"
    unlike_unit(t, f, won, false, tiles)
    if (f != KqFmt.q8) {
        unlike_unit(t, f, won, true, "{tiles},{step_tile_crown(f, 8l)}")
    }
}

def private unlike_unit(t : T?; f : KqFmt; won, few : bool; crowns : string) {
    with_crowns(crowns) {
        var inscope k <- make_kit()
        if (k.dev == null || !metal4_tensor_available(k.dev)) {
            t->skip("no device that compiles the matrix unit's kernels")
        } else {
            k.rows8 = false
            kit_add_format(k, f)
            t |> equal(k.err, "")
            let own = box_picks(k)
            let box = BoxPicks(rows8 = own.rows8, half_tiles = own.half_tiles, raced = own.raced, one_tile_rows = own.one_tile_rows)       // the races as read, the knees as the forms below want them
            let q8 = f == KqFmt.q8
            let unit = won != q8        // the races are each a format's own
            let plain = q8 ? MulForm.plain8 : MulForm.walk
            run_cell(t, k, f, 3l, 576l, 768l, true, true, box, [q8 && unit ? MulForm.split8 : plain])
            run_cell(t, k, f, 8l, 576l, 768l, true, true, box, [(q8 ? unit : few) ? MulForm.split8 : plain])
            if (q8) {
                run_cell(t, k, f, 8l, 512l, 256l, true, true, box, [unit ? MulForm.tile8 : plain])
                run_cell(t, k, f, 8l, 192l, 768l, true, true, box, [plain])
            }
            if (q8 && !unit) {
                run_cell(t, k, f, 40l, 512l, 1024l, false, true, box, [MulForm.plain_split, MulForm.plain8])
            } else {
                run_cell(t, k, f, 40l, 512l, 1024l, false, true, box, [unit ? MulForm.split : MulForm.plain_split])
            }
        }
    }
}

//! a tune file with one of a step's races has the others run at a load, and a race that could not be run is neither won nor lost
def run_owed_races(t : T?) {
    let window_of_8 = StepRace(rows = 8l, window = true)
    let four = step_tile_crown(KqFmt.k3, 4l)
    let eight = step_tile_crown(KqFmt.k3, 8l)
    with_crowns("mulmm_q8,kq_mulmm_k3,-{four}") {
        hold_race(MetalTensorRaceResult(family = eight, note = "a kernel that does not build"), "up to eight rows at a time", "one tile")
        t |> success(!metal_tensor_raced(eight), "a race that could not be run")
        hold_race(untimed_race("kq_tile8_k5", "a walk that does not build", "a walk that does not build"), "up to eight rows at a time", "one tile")
        t |> success(!metal_tensor_raced("kq_tile8_k5"), "walks that do not build")
        hold_race(untimed_race("kq_tile8_k5", "", "a tile that does not build"), "up to eight rows at a time", "one tile")
        t |> success(metal_tensor_raced("kq_tile8_k5") && !metal_tensor_crowned("kq_tile8_k5"), "a tile that does not build has lost")
        var inscope k <- make_kit()
        if (k.dev == null || !metal4_tensor_available(k.dev)) {
            t->skip("no device that compiles the matrix unit's kernels")
        } else {
            var box = box_picks(k)
            var inscope few <- [for (race in step_races(KqFmt.k5, box)); step_tile_crown(KqFmt.k5, race); where race.rows <= ROWS_A_PASS]
            var inscope order <- [for (rows in [4l, 8l]); step_tile_crown(KqFmt.k5, rows); where g_env_metal.tensor]
            order |> push_from([for (rows in [4l, 8l]); step_tile_crown(KqFmt.k5, StepRace(rows = rows, window = true))])
            t |> equal(few, order, "a window's tile is raced last, against what won the races before it")
            hold_metal_tensor_race(step_tile_crown(KqFmt.k5, window_of_8), true)
            settle_step_tiles(box, [KqFmt.k3, KqFmt.k5])
            if (tune_policy_keeps_crowns(tune_policy_env())) {
                t |> equal(box.few_in_window_tile[int(KqFmt.k5)] & 0xF0u, 0xF0u, "a load goes by what the races it has just run say, and by those before")
                t |> equal(metal_tensor_raced(eight), g_env_metal.tensor, "the race the file lacks was run, unless DASLLAMA_METAL_TENSOR=0 has the unit's tile of eight off")
                for (rows in [9l, 10l, 12l, 16l, 17l, 18l, 20l, 24l, 25l, 26l, 28l, 32l]) {
                    t |> success(metal_tensor_raced(step_tile_crown(KqFmt.k3, rows)), "{rows} rows were raced")
                }
                for (f in [KqFmt.k3, KqFmt.k5]) {
                    t |> success(metal_tensor_raced(step_tile_crown(f, window_of_8)), "eight rows of {f} were raced in a window's tile, whichever tiles of the format won")
                }
            } else {
                t |> success(!metal_tensor_raced(eight) && !metal_tensor_raced(step_tile_crown(KqFmt.k3, 32l)), "a policy that keeps no crowns has no races run")
            }
            t |> success(!metal_tensor_crowned(four) && metal_tensor_raced(four), "the one it has was not")
        }
    }
}

//! the results a tune file names, a loser behind its minus
def crowns_in(path : string) : array<string> {
    var err = ""
    var doc = read_json(fread(path), err)
    var names <- split(doc?["runtime"]?["metal_tensor"] ?? "", ",")
    delete_json(doc)
    return <- names
}

//! a format's first load leaves its races in the tune file it read, and the next goes by what is there, though that be the other way round
def run_kept_races(t : T?) {
    var inscope k <- make_kit()
    if (k.dev == null || !g_env_metal.tensor || !tune_policy_keeps_crowns(tune_policy_env())) {
        t->skip("no Metal device, or a run that goes by no tune file's races")
        return
    }
    with_tune_file("kept_races.json") $(path) {
        let f = KqFmt.k4
        t |> success(fwrite(path, "\{\"runtime\":\{\"metal_tensor\":\"mulmm_q8\"\}\}"), "a tune file with no race of a step's")
        apply_box_profile_runtime_at(path)
        var box = box_picks(k)
        let races <- [for (race in step_races(f, box)); step_tile_crown(f, race)]
        settle_step_tiles(box, [f])
        let first <- crowns_in(path)
        t |> success(has_value(first, "mulmm_q8"), "the file's own race stays")
        for (race in races) {
            t |> success(has_value(first, race) || has_value(first, "-{race}"), "{race} is in the file")
        }
        let turned <- [for (race in races); has_value(first, race) ? "-{race}" : race]
        t |> success(fwrite(path, "\{\"runtime\":\{\"metal_tensor\":\"mulmm_q8,{join(turned, ",")}\"\}\}"), "a file with each of them the other way round")
        apply_box_profile_runtime_at(path)
        settle_step_tiles(box, [f])
        for (race in races) {
            t |> equal(metal_tensor_crowned(race), has_value(turned, race), "{race} is not raced again")
        }
    }
}

//! a model's step is raced at each count of rows, and the faster side is gone by, now and by the next load
def run_fused_race(t : T?) {
    var inscope k <- make_kit()
    kit_add_format(k, KqFmt.q8)
    if (k.dev == null || !g_env_metal.tensor || !tune_policy_keeps_crowns(tune_policy_env())) {
        t->skip("no Metal device, or a run that goes by no tune file's races")
        return
    }
    let n = 1l << 20l
    let spans <- [for (_ in range(2)); span_of(k, uint64(n) * 4ul)]
    var inscope gpu = MetalPass()
    let names = [fused_race_name("made", 1l), fused_race_name("made", 2l)]
    with_tune_file("fused_race.json") $(path) {
        for (races in ["", ",-{names[0]},{names[1]}"]) {        // a file with no race of a step's, and one with each the other way round
            t |> success(fwrite(path, "\{\"runtime\":\{\"metal_tensor\":\"mulmm_q8{races}\"\}\}"), "a tune file")
            apply_box_profile_runtime_at(path)
            var steps = 0
            let bits = settle_fused(gpu, "made", 2l) $(rows, fused) {
                let enc = open_pass(gpu, k)
                for (_ in range(fused == (rows == 1l) ? 32 : 1)) {      // the fused side is the slower at one row, and the faster at two
                    copy_row(enc, k, spans[0], spans[1], n)
                    fence(enc)
                }
                send_pass(gpu)
                steps++
            }
            if (empty(races)) {
                t |> equal(bits, row_bit(2l), "the fused kernels where they are the faster")
                t |> success(steps > 0, "both sides were timed")
                var inscope kept <- crowns_in(path)
                t |> success(has_value(kept, names[0]) && has_value(kept, "-{names[1]}"), "the file says so")
            } else {
                t |> equal(bits, row_bit(1l), "what the file says is gone by")
                t |> equal(steps, 0, "and nothing is raced again")
            }
        }
    }
    for (s in spans) {
        metal_release(s.buf)
    }
    let wide = get_metal_b32_moe_wide()
    let name = fused_race_name("made", 1l)
    with_put_back(${ set_metal_b32_moe_wide(wide); }) {
        set_metal_b32_moe_wide(!wide)
        t |> success(name != fused_race_name("made", 1l), "a run under another setting has a race of its own")
    }
}

//! a mint adds a format's races to the crowns it has, and the process keeps its own
def run_minted_races(t : T?) {
    var inscope k <- make_kit()
    if (k.dev == null) {
        t->skip("no Metal device")
        return
    }
    let own = get_metal_tensor_crowns()
    var inscope race <- with_step_races(CrownRace(wins <- ["hmm_tall"], lost <- ["mulmm_q8"]), [KqFmt.q8])
    t |> success(has_value(race.wins, "hmm_tall") && has_value(race.lost, "mulmm_q8"), "the results it was given")
    for (rows in [16l, 32l]) {
        let name = step_tile_crown(KqFmt.q8, rows)
        t |> success(has_value(race.wins, name) != has_value(race.lost, name), name)
    }
    let steps = "{step_tile_crown(KqFmt.q8, 16l)},-{step_tile_crown(KqFmt.k3, StepRace(rows = 8l, window = true))},-{step_tile_crown(KqFmt.k3, 4l)}"
    t |> equal(crowns_without_step_races("mulmm_q8,{steps},-kq_rows_k6"), "mulmm_q8,-kq_rows_k6", "what a mint of new knees leaves")
    let other = step_tile_crown(KqFmt.k4, 16l)
    t |> success(!has_value(race.wins, other) && !has_value(race.lost, other), "no other format's")
    t |> equal(get_metal_tensor_crowns(), own)
}

//! races time two plans apart, and either gives the sums the other does
def private run_races(t : T?; f : KqFmt; races : array<StepRace>; box : BoxPicks) {
    for (race in races) {
        var inscope eights <- race_plans(f, RaceSite(d = 512l, n = 2048l), race, false, box)
        var inscope tile <- race_plans(f, RaceSite(d = 512l, n = 2048l), race, true, box)
        t |> success(length(tile[0].parts) == 1 && tile[0].parts[0].form != eights[0].parts[0].form, "{step_tile_crown(f, race)}: {forms(eights[0])} against {forms(tile[0])}")
    }
    for (r in race_step_tiles(f, races, box)) {
        t |> success(find(r.note, "within envelope") >= 0 && !ends_with(r.note, "maxref=0") && !empty(r.winner), "{r.family}: {r.note}")
    }
}

//! in formats whose rows8 kernel reads the eight-row table, in one whose kernel reads halves and in one with none; a window's tile where the unit's tiles
//! won and where they lost, with rows8 kernels and without
def run_step_races(t : T?) {
    var inscope k <- make_kit()
    if (k.dev == null) {
        t->skip("no Metal device")
        return
    }
    let few <- [for (rows in [4l, 8l]); StepRace(rows = rows, window = true)]
    let box = box_picks(k)
    for (f in [KqFmt.q8, KqFmt.k4, KqFmt.k6, KqFmt.k3]) {
        run_races(t, f, [for (rows in [9l, 24l, 32l]); StepRace(rows = rows)], box)
        run_races(t, f, few, box)
    }
    with_crowns("-mulmm_q8,-kq_mulmm_k3") {
        var off = box_picks(k)
        off.rows8 = false
        for (f in [KqFmt.q8, KqFmt.k3]) {
            run_races(t, f, few, off)
        }
    }
}

//! two arms' payloads agree within the envelope or the new arm loses; an old arm that wrote no number voids the race
def run_race_verdicts(t : T?) {
    var inscope k <- make_kit()
    if (k.dev == null) {
        t->skip("no Metal device")
        return
    }
    let (nan, inf) = (uint_bits_to_float(0x7fc00000u), INFINITE_DIFF)
    for ((a, b, winner, say) in [(1.0, 1.01, "tensor", "near"), (1.0, 2.0, "simdgroup", "far"), (1.0, nan, "simdgroup", "a NaN in the twin"), (1.0, inf, "simdgroup", "an endless one in the twin"),
                                 (nan, 1.0, "", "a NaN in the base"), (inf, inf, "", "both endless")]) {
        var inscope spans <- [for (_ in range(2)); span_of(k, 16ul)]
        fill(spans[0], [a, 1.0, 1.0, 1.0])
        fill(spans[1], [b, 1.0, 1.0, 1.0])
        var r = MetalTensorRaceResult(base_ms = 2.0lf, twin_ms = 1.0lf)
        kq_race_verdict(r, spans[0].buf, spans[1].buf, 4)
        t |> equal(r.winner, winner, "{say}: {r.note}")
        for (s in spans) {
            metal_release(s.buf)
        }
    }
}

def private in_fours(var dev : MetalDevice?; var queue : MetalCommandQueue?; var pso : MetalComputePipeline?) : bool => rows8_probe(dev, queue, pso)

//! a unit's lanes lie one way: of the probe for the kernels in use and the probe for the other layout one passes
def run_probes(t : T?) {
    if (!g_env_metal.rows_mt) {
        t->skip("the eight-row kernels are off (DASLLAMA_METAL_ROWS_MT=0)")
        return
    }
    with_crowns("attn_flash_f16_256,-attn_flash_f16_96,-attn_flash_q8_0_256") {
        var inscope k <- make_kit()
        if (k.dev == null || !metal4_tensor_available(k.dev)) {
            t->skip("no device that compiles the matrix unit's kernels")
        } else {
            race_stems(kit_add, k, MetalRows8ProbeP_metal_rows8_probe_msl)
            race_stems(kit_add, k, metal_attn_flash_comb_msl)
            t |> equal(k.err, "")
            var pairs = (k.kernels?["MetalRows8ProbeP_metal_rows8_probe"] ?? MetalKernel()).pso
            t |> success(k.rows8 != rows8_probe(k.dev, k.queue, pairs, true), "in fours {k.rows8}")
            let other = passes(k, "MetalRows8ProbeP_metal_rows8_probe", "the other layout", @@in_fours)
            t |> equal(other, !k.rows8, "a kernel that reads rows laid out in pairs")
            let won = attn_back_end(k, KVDtype.f16, 256l)
            t |> equal(won, k.rows8 ? AttnSplitBackEnd.matrix_unit : AttnSplitBackEnd.simdgroup)
            t |> equal(attn_back_end(k, KVDtype.f16, 96l), AttnSplitBackEnd.simdgroup, "another head's race")
            t |> equal(attn_back_end(k, KVDtype.q8_0, 256l), AttnSplitBackEnd.simdgroup, "another format's race")
            t |> equal(k.rows8, k.flash, "the attention's kernels take the same lanes")
            with_crowns("mulmm_q8,-attn_flash_f16_256") {
                var inscope lost <- make_kit()
                t |> success(attn_back_end(lost, KVDtype.f16, 256l) == AttnSplitBackEnd.simdgroup && !lost.flash_asked, "the attention lost its race")
                t |> equal(lost.rows8, k.rows8, "the eight-row kernels have none")
            }
        }
    }
}

//! the races as the tune profile names their winners, and the knees as it has them
def run_race_names(t : T?) {
    let knees = [metal_split_k_tgs_base(), metal_split_k_tgs_kq_base()]
    set_metal_split_k_tgs_base(77l)
    set_metal_split_k_tgs_kq_base(99l)
    let own = box_picks()
    t |> equal([own.split_q8_plain, own.split_kq_plain], [77l, 99l])
    set_metal_split_k_tgs_base(knees[0])
    set_metal_split_k_tgs_kq_base(knees[1])
    let tiles = join([for ((f, rows, won) in [(KqFmt.k5, 4l, true), (KqFmt.k5, 8l, false), (KqFmt.iq3s, 8l, true), (KqFmt.k4, 16l, true), (KqFmt.k4, 24l, false), (KqFmt.k4, 32l, true),
                                             (KqFmt.k3, 9l, true), (KqFmt.k3, 12l, true)]); "{won ? "" : "-"}{step_tile_crown(f, rows)}"], ",")
    let window = join([for ((f, rows, won) in [(KqFmt.iq3s, 4l, true), (KqFmt.iq3s, 8l, false), (KqFmt.k5, 8l, true), (KqFmt.k4, 8l, true), (KqFmt.q8, 8l, false), (KqFmt.iq4nl, 5l, true)]);
        "{won ? "" : "-"}{step_tile_crown(f, StepRace(rows = rows, window = true))}"], ",")
    with_crowns("mulmm_q8,kq_mulmm_k4,kq_mvb2_k4_r2,kq_rows_k6,kq_rows_half_iq3s,kq_rows_iq4nl,{step_tile_crown(KqFmt.iq4nl, 14l)},{tiles},{window}") {
        let box = box_picks()
        t |> equal(box.raced[int(KqFmt.k4)], FormatRace.two_tile)
        t |> equal(box.raced[int(KqFmt.k6)], FormatRace.few_alone | FormatRace.plain_tiles)
        t |> equal(box.raced[int(KqFmt.iq3s)], FormatRace.few_half | FormatRace.plain_tiles)
        t |> equal(box.raced[int(KqFmt.q8)], FormatRace())
        // rows from the least bit up
        t |> equal([box.one_tile_rows[int(KqFmt.k5)], box.one_tile_rows[int(KqFmt.iq3s)]], [0xCu, 0xF0u])
        t |> equal([box.one_tile_rows[int(KqFmt.k4)], box.one_tile_rows[int(KqFmt.k3)], box.one_tile_rows[int(KqFmt.q8)]], [0xFF00FF00u, 0xD00u, 0u])
        t |> equal([for (f in [KqFmt.iq3s, KqFmt.k5, KqFmt.k4, KqFmt.q8]); box.few_in_window_tile[int(f)]], [0xCu, 0xF0u, 0xFCu, 0u], "the rows8 kernels take three rows as eight")
        t |> equal([box.one_tile_rows[int(KqFmt.iq4nl)], box.few_in_window_tile[int(KqFmt.iq4nl)]], [row_bit(14l), row_bit(5l)], "each count for itself where every row is a pass")
    }
    with_crowns("kq_mulmm_k4") {
        let box = box_picks()
        t |> equal(box.raced[int(KqFmt.q8)], FormatRace.plain_tiles)
        t |> equal(box.raced[int(KqFmt.k4)], FormatRace())
    }
    t |> equal(step_tile_crown(KqFmt.q8, StepRace(rows = 16l), true, true, true), "kq_tile16_q8")
    t |> equal(step_tile_crown(KqFmt.q8, StepRace(rows = 8l, window = true), true, true, true), "kq_window8_q8")
    let (mt, mm8, half) = (g_env_metal.rows_mt, g_env_metal.rows_mm8, g_env_metal.kq_half)
    for (other in [step_tile_crown(KqFmt.q8, StepRace(rows = 32l), !mt, mm8, half), step_tile_crown(KqFmt.q8, StepRace(rows = 32l), mt, !mm8, half), step_tile_crown(KqFmt.q8, StepRace(rows = 32l), mt, mm8, !half)]) {
        with_crowns("mulmm_q8,{other}") {
            t |> success(!metal_tensor_raced(step_tile_crown(KqFmt.q8, 32l)), "{other} is the race of a run under other settings")
            t |> equal(box_picks().one_tile_rows[int(KqFmt.q8)], 0u, other)
        }
    }
}

def run_every_plain_format(t : T?) {
    for (f in metal_formats()) {
        t |> run("{f}") @(t : T?) {
            run_plain_forms(t, f)
        }
    }
}

def run_every_format(t : T?) {
    for (f in metal_formats()) {
        if (f != KqFmt.q8) {
            t |> run("{f}") @(t : T?) {
                run_forms(t, f)
            }
        }
    }
}

//! rows of a token table against the same rows read as floats
def private run_table_rows(t : T?; k : MetalKit; f : KqFmt) {
    let n = 512l
    let l <- load_plane(k, f, 64l, n, 3u)
    let ids = [5u, 63u, 0u, 5u]
    let tok = span_of(k, 64ul)
    let x = span_of(k, uint64(n * 4l) * 4ul)
    fill(tok, ids)
    in_pass(k) $(enc) {
        encode_table_rows(enc, k, plane_of(f, l), tok, x, n, 4l)
    }
    var far = 0.0
    for (id, r in ids, count()) {
        for (i in range64(n)) {
            far = max(far, nan_wide_diff(unsafe(floats(x)[int64(r) * n + i]), l.p.w[int64(id) * n + i]))
        }
    }
    t |> success(far < 1.0e-4, "{f}: token table rows off by {far}")
    metal_release(tok.buf)
    metal_release(x.buf)
    drop(l)
}

//! the three fused steps of one row or two, against their parts on the CPU
def private run_fused(t : T?; k : MetalKit; f : KqFmt; rows : int64) {
    let n = 1024l
    let d = 512l
    let what = "{f}, {rows} rows"
    let a <- load_plane(k, f, d, n, 7u)
    let b <- load_plane(k, f, d, n, 99u)
    var raw <- make_rows(rows, n, 5u)
    var norm <- make_rows(1l, n, 11u)
    var base <- make_rows(rows, d, 17u)
    scale(raw, to_size(a, b, d, n, raw, rows))
    var inscope flat <- normed(raw, norm, n, rows, 1.0e-5)
    scale(norm, to_size(a, b, d, n, flat, rows))
    let x <- normed(raw, norm, n, rows, 1.0e-5)
    var spans <- [for (_ in range(9)); span_of(k, uint64(rows * n) * 4ul)]
    fill(spans[0], raw)
    fill(spans[1], norm)
    fill(spans[2], base)
    let apart = metal_rows_apart(f, rows)
    in_pass(k) $(enc) {
        let sites <- [mul_site(plane_of(f, a), d, spans[3], n), mul_site(plane_of(f, b), d, spans[4], n)]
        fused_norm(enc, k, spans[0], spans[1], n, 1.0e-5, sites, rows)
        fused_add(enc, k, spans[0], spans[2], n, mul_site(plane_of(f, a), d, spans[2], d), rows)
        fused_gate(enc, k, spans[0], spans[1], spans[5], n, 1.0e-5, plane_of(f, a), plane_of(f, b), d, spans[6], rows)
        if (apart) {
            fence(enc)
            let more <- [mul_site(plane_of(f, a), d, spans[7], n), mul_site(plane_of(f, b), d, spans[8], n)]
            rows_apart(enc, k, spans[5], n, more, rows)
        }
    }
    t |> success(worst(a.p.w, d, n, x, rows, n, floats(spans[3])) < 5.0e-3 && worst(b.p.w, d, n, x, rows, n, floats(spans[4])) < 5.0e-3, "{what}: norm and multiply")
    if (apart) {
        t |> success(worst(a.p.w, d, n, x, rows, n, floats(spans[7])) < 5.0e-3 && worst(b.p.w, d, n, x, rows, n, floats(spans[8])) < 5.0e-3, "{what}: normed rows, each by itself")
    }
    t |> success(worst(b.p.w, d, n, x, rows, n, floats(spans[3])) > 5.0e-3, "{what}: the control, the other plane's sums")
    var far, gap, miss, turned = 0.0
    for (r in range64(rows)) {
        for (at in range64(d)) {
            var plain, gate, up = 0.0
            for (j in range64(n)) {
                plain += a.p.w[at * n + j] * raw[r * n + j]
                gate += a.p.w[at * n + j] * x[r * n + j]
                up += b.p.w[at * n + j] * x[r * n + j]
            }
            let sum = unsafe(floats(spans[2])[r * d + at])
            far = max(far, nan_wide_diff(sum, base[r * d + at] + plain) / (abs(plain) + 1.0))
            miss = max(miss, nan_wide_diff(sum, plain) / (abs(plain) + 1.0))
            let made = unsafe(floats(spans[6])[r * d + at])
            gap = max(gap, gate_gap(made, gate, up))
            turned = max(turned, gate_gap(made, up, gate))
        }
    }
    t |> success(far < 5.0e-3, "{what}: multiply and add, off by {far}")
    t |> success(miss > 5.0e-3, "{what}: the control, nothing added, is off by {miss}")
    t |> success(gap < 5.0e-3, "{what}: norm, gate and up, off by {gap}")
    t |> success(turned > 5.0e-3, "{what}: the control, the up plane as the gate, is off by {turned}")
    for (s in spans) {
        metal_release(s.buf)
    }
    drop(a)
    drop(b)
}

def private formats_where(blk : block<(f : KqFmt) : bool>) : string => join([for (f in metal_formats()); "{f}"; where invoke(blk, f)], " ")

//! the roles some format has no kernel for: a class renamed away from its role's name shows here, not as a slow model
def check_table(t : T?) {
    t |> equal(length(metal_formats()), KQ_FMT_COUNT - 1)                       // all but mx4
    t |> equal(formats_where() $(f) => !mul_has(f).unpack || !mul_has(f).tiles8, "")
    t |> equal(formats_where() $(f) => !mul_has(f).matrix8,
        "k5 q40 q51 k3 iq3s iq3xxs iq4nl k2 iq2s iq2xs iq2xxs iq4nl32 iq3s4 q4032 q5032 nv4 q20 q10 iq1s iq1m tq2 tq1")
    t |> equal(formats_where() $(f) => mul_has(f).plain8, "q8")
    t |> equal([for (m in [MulHas(), MulHas.unpack, MulHas.matrix8, MulHas.plain8]); length(missing_words(m))], [0, 1, 1, 1])
    t |> equal(formats_where() $(f) => mul_has(f).two_tile, "k4")
    t |> equal(formats_where() $(f) => mul_has(f).two_half && !mul_has(f).walk_half, "")
    t |> equal(formats_where() $(f) => metal_rows_apart(f, 2l), "mlx4 mlx8 mlx4b mlx8b")
    t |> equal(length(formats_where() $(f) => metal_rows_apart(f, 1l) || metal_rows_apart(f, 3l)), 0, "one row has a kernel of its own, and three share their weights")
    t |> equal(formats_where() $(f) => !mul_has(f).two_half, "q8 q51 iq4nl32 iq3s4 q4032 q5032 mlx4 mlx8 mlx4b mlx8b mlx6b q20 q10")
    for (r in [KernelRole.expert_row, KernelRole.expert_tile, KernelRole.expert_tile128, KernelRole.expert_rest32]) {
        t |> equal(formats_where() $(f) => !has_kernel(f, r), "mlx6b", "{r}")
    }
    t |> equal(formats_where() $(f) => !has_kernel(f, KernelRole.expert_rest), "q8 mlx6b")
    t |> equal(formats_where() $(f) => has_kernel(f, KernelRole.expert_row_wide), "q51 q5032 mlx4 mlx8 mlx4b mlx8b q20 q10")
    t |> equal(formats_where() $(f) => has_kernel(f, KernelRole.expert_gate) || has_kernel(f, KernelRole.expert_gate_slab), "iq4xs iq3s mlx4b mlx8b")
    t |> equal(formats_where() $(f) => has_kernel(f, KernelRole.expert_row_slab), "iq3s")
    t |> equal(formats_where() $(f) => has_kernel(f, KernelRole.expert_down), "iq4xs iq4nl32 mlx4b mlx8b")
    t |> equal(formats_where() $(f) => has_kernel(f, KernelRole.expert_down_q8), "iq4nl32")
    t |> equal(formats_where() $(f) => has_kernel(f, KernelRole.expert_pairs), "mlx4b")
    with_fused_kernels() {
        t |> equal(formats_where() $(f) => !metal_fuses(f), "q51 iq3s iq3xxs iq2s iq2xs iq2xxs iq4nl32 q4032 q5032 mlx6b q20 q10 iq1s iq1m tq2 tq1")
        t |> equal(formats_where() $(f) => metal_fused_rows(f) == 2l, "mlx4 mlx8 mlx4b mlx8b")
        set_metal_kq_fat(2)
        t |> equal(length(formats_where() $(f) => metal_fused_rows(f) > 1l), 0, "at 2 it is one row's alone")
        set_metal_kq_fat(1)
        t |> equal(length(formats_where() $(f) => metal_fuses(f)), 0, "DASLLAMA_METAL_KQ_FAT under 2 turns a row's fused passes off")
    }
}
