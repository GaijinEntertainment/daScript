options gen2
options _dasllama_internal = true
options _metal_manual_dispatch = true

module _metal_routed_cells shared public

require dastest/testing_boost public
require _metal_boxes   // with_crowns
require _metal_mul_cells
require _mul_planes
require dasllama/dasllama_common   // the raced crowns, metal_moe_gemv_max
require dasllama/dasllama_env   // g_env_metal
require dasllama/dasllama_kqformat
require dasllama/dasllama_lever   // with_put_back
require dasllama/dasllama_metal_prefill   // settle_expert_races
require dasllama/dasllama_metal_routed
require daslib/enum_trait   // a loop over the formats
require daslib/f16_cvt
require daslib/fio
require daslib/linq
require daslib/math_boost
require strings
require math

// Rows through made-up experts on the GPU against the same rows an expert at a time in floats on the CPU: no model.

let private EPS = 1.0e-6
let private BAR = 5.0e-3
let private UNTOUCHED = -7.0        //!< what a pass's buffers hold ahead of it
let private FAVOUR = 2.5            //!< what the first expert's score has over what it would: every row picks it

let private WINDOWS = [150l, 40l, 10l]      //!< the first expert's rows in a 128-row tile and past it, in 32-row tiles alone, and as they lie
let private STEPS = [1l, 2l, 3l, 8l]
let private KNEE = 16l              //!< the widest window whose rows go as they lie
let private FAR_KNEE = 64l          //!< ... on a box that measured another

//! a layer: its shape and its formats
struct private Mix {
    s : RoutedShape
    f : RoutedFormats
}

let private SHAPE = RoutedShape(experts = 12l, picked = 3l, dim = 512l, hidden = 256l, shared_hidden = 256l)
let private UNEVEN = RoutedShape(experts = 12l, picked = 3l, dim = 512l, hidden = 640l, shared_hidden = 256l)      //!< 640 is no whole superblocks
let private MANY = RoutedShape(experts = 264l, picked = 3l, dim = 256l, hidden = 64l, shared_hidden = 256l)

//! experts whose gate and up, or whose sum, have a kernel of their own and those with none, a shared expert of another format, experts of so
//! many values that a format's wide kernel takes them, and more experts than the first of the two picking kernels reads
let private MIXES = [
    Mix(s = SHAPE, f = RoutedFormats(gate = KqFmt.iq2xxs, up = KqFmt.iq2xxs, down = KqFmt.iq3s, shared_gate = KqFmt.k5, shared_up = KqFmt.k5, shared_down = KqFmt.k6)),
    Mix(s = SHAPE, f = RoutedFormats(gate = KqFmt.iq4xs, up = KqFmt.iq4xs, down = KqFmt.iq4xs, shared_gate = KqFmt.iq4xs, shared_up = KqFmt.iq4xs, shared_down = KqFmt.iq4xs)),
    Mix(s = SHAPE, f = RoutedFormats(gate = KqFmt.iq3s, up = KqFmt.iq3s, down = KqFmt.iq4nl32, shared_gate = KqFmt.q8, shared_up = KqFmt.q8, shared_down = KqFmt.q8)),
    Mix(s = SHAPE, f = RoutedFormats(gate = KqFmt.q8, up = KqFmt.q8, down = KqFmt.q8, shared_gate = KqFmt.q8, shared_up = KqFmt.q8, shared_down = KqFmt.q8)),
    Mix(s = SHAPE, f = RoutedFormats(gate = KqFmt.mlx4b, up = KqFmt.mlx4b, down = KqFmt.mlx4b, shared_gate = KqFmt.mlx4b, shared_up = KqFmt.mlx4b, shared_down = KqFmt.mlx4b)),
    Mix(s = SHAPE, f = RoutedFormats(gate = KqFmt.k4, up = KqFmt.q51, down = KqFmt.nv4, shared_gate = KqFmt.k4, shared_up = KqFmt.q8, shared_down = KqFmt.nv4)),
    Mix(s = UNEVEN, f = RoutedFormats(gate = KqFmt.q51, up = KqFmt.mlx8, down = KqFmt.iq4nl32, shared_gate = KqFmt.q51, shared_up = KqFmt.q51, shared_down = KqFmt.iq4nl32)),
    Mix(s = MANY, f = RoutedFormats(gate = KqFmt.q8, up = KqFmt.q8, down = KqFmt.q8, shared_gate = KqFmt.q8, shared_up = KqFmt.q8, shared_down = KqFmt.q8)),
]

//! the gates of `MIXES` whose experts have a kernel for the gate and up and one for the sum: those take one row with no norm ahead. IQ3_S is one where
//! its slab form was crowned
let private ONE_PASS = [KqFmt.iq4xs, KqFmt.mlx4b]

struct private Made {
    s : RoutedShape
    planes : array<Loaded>          //!< gate, up, down, then the shared expert's
    router : array<float>
    e : MetalExperts
}

def private made(k : MetalKit; mix : Mix) : Made {
    let s = mix.s
    let f = mix.f
    var m = Made(s = s)
    m.planes <- [
        load_plane(k, f.gate, s.experts * s.hidden, s.dim, 7u),
        load_plane(k, f.up, s.experts * s.hidden, s.dim, 99u),
        load_plane(k, f.down, s.experts * s.dim, s.hidden, 31u),
        load_plane(k, f.shared_gate, s.shared_hidden, s.dim, 8u),
        load_plane(k, f.shared_up, s.shared_hidden, s.dim, 98u),
        load_plane(k, f.shared_down, s.dim, s.shared_hidden, 32u),
    ]
    m.e.gate = plane_of(f.gate, m.planes[0])
    m.e.up = plane_of(f.up, m.planes[1])
    m.e.down = plane_of(f.down, m.planes[2])
    m.e.shared_gate = plane_of(f.shared_gate, m.planes[3])
    m.e.shared_up = plane_of(f.shared_up, m.planes[4])
    m.e.shared_down = plane_of(f.shared_down, m.planes[5])
    m.router <- make_rows(s.experts + 1l, s.dim, 77u)
    let small = 0.0625 * sqrt(512.0 / float(s.dim))
    for (w in m.router) {
        w *= small          // no expert takes all of a row's weight
    }
    for (e in range64(s.experts + 1l)) {
        m.router[e * s.dim] = e == 0l ? 1.0 : 0.0       // the first value of a row is `FAVOUR`
    }
    var halves <- [for (w in m.router); uint16(f32_to_f16(w))]
    halves |> resize(wide_of(s.experts + 1l) * s.dim)
    m.e.router = span_of(k, uint64(long_length(halves)) * 2ul + 256ul)
    fill(m.e.router, halves)
    return <- m
}

def private drop(m : Made) {
    for (p in m.planes) {
        drop(p)
    }
    metal_release(m.e.router.buf)
}

def private gated(gate, up : array<float>; at, d, n : int64; x : array<float>; row : int64) : array<float> {
    var g <- mul_floats(gate, d, n, x, 1l, at * d, row)
    let u <- mul_floats(up, d, n, x, 1l, at * d, row)
    for (a, b in g, u) {
        a = a / (1.0 + exp(-a)) * b
    }
    return <- g
}

//! a row's experts, best first, and what each weighs
def private chosen(s : RoutedShape; logits : array<float>) : tuple<picks : array<int64>; weights : array<float>> {
    var picks : array<int64>
    var weights : array<float>
    var sum = 0.0
    picks |> reserve(s.picked)
    weights |> reserve(s.picked)
    for (_ in range64(s.picked)) {
        var best = -1l
        for (e in range64(s.experts)) {
            continue if (!empty([for (p in picks); p; where p == e]))
            best = best < 0l || logits[e] > logits[best] ? e : best
        }
        picks |> push(best)
        weights |> push(exp(logits[best]))
        sum += exp(logits[best])
    }
    for (w in weights) {
        w /= sum
    }
    return <- (picks <- picks, weights <- weights)
}

//! what each row's experts and the shared one make of it, one after another; the most rows an expert got
def private plain(m : Made; x : array<float>; rows : int64) : tuple<y : array<float>; most : int64> {
    let s = m.s
    var y : array<float>
    var took : array<int64>
    y |> reserve(rows * s.dim)
    took |> resize(s.experts)
    for (r in range64(rows)) {
        var inscope logits <- mul_floats(m.router, s.experts + 1l, s.dim, x, 1l, 0l, r)
        let c <- chosen(s, logits)
        var inscope shared_mid <- gated(m.planes[3].p.w, m.planes[4].p.w, 0l, s.shared_hidden, s.dim, x, r)
        var inscope sum <- mul_floats(m.planes[5].p.w, s.dim, s.shared_hidden, shared_mid, 1l)
        let door = 1.0 / (1.0 + exp(-logits[s.experts]))
        for (v in sum) {
            v *= door
        }
        for (e, weight in c.picks, c.weights) {
            var inscope mid <- gated(m.planes[0].p.w, m.planes[1].p.w, e, s.hidden, s.dim, x, r)
            var inscope part <- mul_floats(m.planes[2].p.w, s.dim, s.hidden, mid, 1l, e * s.dim)
            for (v, p in sum, part) {
                v += p * weight
            }
            took[e]++
        }
        y |> push_from(sum)
    }
    var most = 0l
    for (n in took) {
        most = max(most, n)
    }
    return <- (y <- y, most = most)
}

//! a pass's buffers: the room, the scratch of its plans, and rows of x and y
struct private Desk {
    room : RoutedRoom
    x : MulX
    y : MetalSpan
    scratch : MetalSpan
    norm : MetalSpan
}

def private lay(var b : MetalBump; s : RoutedShape; rows : int64; window, plain : bool; scratch : uint64) : Desk {
    var d : Desk
    let most = round_up(rows, window ? 32l : ROWS_A_PASS)
    d.room = lay_routed(b, s, most, window, plain)
    d.x = take_rows(b, most, s.dim, !window)
    d.y = take_floats(b, most, s.dim)
    d.scratch = take(b, scratch)
    d.norm = take_floats(b, 1l, s.dim)
    return d
}

def private with_desk(k : MetalKit; s : RoutedShape; rows : int64; window, plain : bool; plans : RoutedPlans; blk : block<(d : Desk) : void>) {
    var count = MetalBump()
    lay(count, s, rows, window, plain, routed_scratch(plans))
    var b = MetalBump(buf = metal_new_buffer(k.dev, count.top))
    let all = MetalSpan(buf = b.buf)
    let words = int64(count.top / 4ul)
    for (i in range64(words)) {
        unsafe(floats(all)[i]) = UNTOUCHED
    }
    invoke(blk, lay(b, s, rows, window, plain, routed_scratch(plans)))
    metal_release(b.buf)
}

def private put(s : MetalSpan; x : array<float>; from, n : int64) {
    unsafe {
        memcpy(host_at(s), addr(x[from]), n * 4l)
    }
}

def private rows_at(s : MetalSpan; n : int64) : array<float> => <- [for (i in range64(n)); unsafe(host_at(s)[i])]

//! rows `from ..` of what should come out against what did; the control: each against the row after it
def private check(t : T?; got, want : array<float>; dim, from, rows : int64; what : string) {
    for (r in range64(rows)) {
        var inscope mine <- [for (i in range64(dim)); got[r * dim + i]]
        let off = off_by(mine, [for (i in range64(dim)); want[(from + r) * dim + i]])
        t |> success(off < BAR, "{what}: row {from + r} is off by {off}")
        let miss = off_by(mine, [for (i in range64(dim)); want[(from + r + 1l) * dim + i]])
        t |> success(miss > 10.0 * BAR, "{what}: the control, row {from + r} against the next one, is off by {miss}")
    }
}

def private forms_of(plans : RoutedPlans; k : MetalKit; enc : MetalComputeEncoder?; dim, rows : int64; x : MulX) {
    for (p in plans.first) {
        encode_convert(enc, k, p, rows, dim, x)
    }
    fence(enc)
}

def private run_window(t : T?; k : MetalKit; m : Made; f : RoutedFormats; box : BoxPicks; x, want : array<float>; rows : int64; what : string) {
    let s = m.s
    let plans <- routed_plans(s, f, rows, false, box)
    t |> equal(plans.short, rows <= metal_moe_gemv_max())
    with_desk(k, s, rows, true, plain_downs(f, box), plans) $(d) {
        put(d.x.f32, x, 0l, rows * s.dim)
        in_pass(k) $(enc) {
            encode_halves(enc, k, d.x.f32, d.x.half, round_up(rows, 32l) * s.dim)
            fence(enc)
            encode_routed_window(enc, k, s, m.e, plans, d.x, rows, d.room, box, d.scratch, d.y)
        }
        check(t, rows_at(d.y, rows * s.dim), want, s.dim, 0l, rows, "{what}, a window of {rows}")
    }
}

def private run_step(t : T?; k : MetalKit; m : Made; f : RoutedFormats; box : BoxPicks; x, want : array<float>; rows : int64; what : string) {
    let s = m.s
    let plans <- routed_plans(s, f, rows, true, box)
    with_desk(k, s, rows, false, false, plans) $(d) {
        for (from in range64(2l)) {
            put(d.x.f32, x, from * s.dim, rows * s.dim)
            in_pass(k) $(enc) {
                forms_of(plans, k, enc, s.dim, rows, d.x)
                encode_routed_rows(enc, k, s, m.e, plans, d.x, rows, d.room, d.scratch, d.y)
            }
            check(t, rows_at(d.y, rows * s.dim), want, s.dim, from, rows, "{what}, a step of {rows}")
        }
    }
}

//! four rows of which the GPU is told to take the first ones alone through their experts: those come out as ever, and the others' experts are not asked
def private run_kept(t : T?; k : MetalKit; m : Made; f : RoutedFormats; box : BoxPicks; x, want : array<float>; what : string) {
    let s = m.s
    let plans <- routed_plans(s, f, 4l, true, box)
    for (kept in range64(1l, 5l)) {
        with_desk(k, s, 4l, false, false, plans) $(d) {
            put(d.x.f32, x, 0l, 4l * s.dim)
            *unsafe(reinterpret<uint?>(host_at(d.norm))) = uint(kept)
            in_pass(k) $(enc) {
                forms_of(plans, k, enc, s.dim, 4l, d.x)
                encode_routed_rows(enc, k, s, m.e, plans, d.x, 4l, d.room, d.scratch, d.y, d.norm)
            }
            check(t, rows_at(d.y, kept * s.dim), want, s.dim, 0l, kept, "{what}, {kept} rows of 4")
            let row = s.picked * s.hidden
            var inscope gated <- rows_at(d.room.gate, 4l * row)
            t |> equal([for (r in range64(4l)); gated[r * row] != UNTOUCHED], [for (r in range64(4l)); r < kept], "{what}, {kept} rows of 4: the rows whose experts ran")
        }
    }
}

//! rows that are not normed, by the kernels that norm them themselves: what its experts make of a row is added onto it
def private run_fused(t : T?; k : MetalKit; m : Made; f : RoutedFormats; box : BoxPicks; raw, norm, want : array<float>; rows : int64; what : string) {
    let s = m.s
    let plans <- routed_plans(s, f, rows, true, box)
    let sums <- [for (v, w in raw, want); v + w]
    with_desk(k, s, 2l, false, false, plans) $(d) {
        for (from in range64(2l)) {
            put(d.y, raw, from * s.dim, rows * s.dim)
            put(d.norm, norm, 0l, s.dim)
            in_pass(k) $(enc) {
                encode_routed_fused(enc, k, s, m.e, d.y, d.norm, d.x.f32, EPS, rows, d.room)
            }
            check(t, rows_at(d.y, rows * s.dim), sums, s.dim, from, rows, "{what}, {rows} normed on the way")
        }
    }
}

//! every mix, with and without the kernels of the grid's staged form where the box could have raced it; `unit` = its races went for the matrix unit, else
//! it lost them or ran none
def private with_experts(t : T?; unit : bool; blk : block<(k : MetalKit; m : Made; f : RoutedFormats; box : BoxPicks; what : string) : void>) {
    let knee = metal_moe_gemv_max()
    set_metal_moe_gemv_max(KNEE)
    with_put_back(${ set_metal_moe_gemv_max(knee); }) {
        for (mix in MIXES) {
            let f = mix.f
            for (slab in f.gate == KqFmt.iq3s || f.down == KqFmt.iq3s ? ["", "kq_gemv_{KqFmt.iq3s}_f4"] : [""]) {
                let own = unit ? "moe_mulmm_{f.gate},moe_mulmm_{f.up},moe_mulmm_{f.down}" : "-moe_mulmm_{f.gate}"
                with_kit(t, [f.shared_gate, f.shared_up, f.shared_down], unit, empty(slab) ? own : "{own},{slab}") $(var k) {
                    var box = box_picks(k)
                    kit_add_halves(k)
                    kit_add_routed(k, mix.s, f, box)
                    t |> equal(k.err, "")
                    t |> equal(refuse_routed(mix.s, f), "")
                    let m <- made(k, mix)
                    invoke(blk, k, m, f, box, "{mix.s.experts} of {f.gate}, {f.up}, {f.down} beside {f.shared_gate}, {f.shared_up}, {f.shared_down}{unit ? "" : ", off the unit"} {slab}")
                    drop(m)
                }
            }
        }
    }
}

//! `rows` rows, the first value of each the favour the first expert has
def private rows_in(dim, rows : int64) : array<float> {
    var x <- make_rows(rows, dim, 5u)
    for (r in range64(rows)) {
        x[r * dim] = FAVOUR
    }
    return <- x
}

//! the rows of a window of every length there is a way for, and what they should come to
def private with_windows(t : T?; m : Made; what : string; blk : block<(x, want : array<float>) : void>) {
    let most = WINDOWS[0]
    let x <- rows_in(m.s.dim, most + 1l)
    let want <- plain(m, x, most + 1l)
    t |> success(want.most > 128l, "{what}: an expert has {want.most} rows, more than the tallest tile")
    invoke(blk, x, want.y)
}

//! windows by every way they are cut, on a box that raced the tall tiles and on one that did not
def run_routed_windows(t : T?) {
    with_experts(t, true) $(k, m, f, box, what) {
        with_windows(t, m, what) $(x, want) {
            for (tall in [true, false]) {
                var b = box
                b.tall = tall
                for (rows in WINDOWS) {
                    run_window(t, k, m, f, b, x, want, rows, "{what}{tall ? ", tall tiles raced" : ""}")
                }
            }
            set_metal_moe_gemv_max(FAR_KNEE)
            run_window(t, k, m, f, box, x, want, WINDOWS[1], "{what}, as they lie up to {FAR_KNEE}")
            set_metal_moe_gemv_max(KNEE)
        }
    }
}

//! ... on a GPU whose races went against the matrix unit: its tiles while an expert has few rows, then the plain ones; on one whose system builds none of
//! them; and with each of a layer's three stacks in tiles of its own kind
def run_plain_windows(t : T?) {
    with_experts(t, false) $(k, m, f, box, what) {
        with_windows(t, m, what) $(x, want) {
            for (rows in WINDOWS) {
                let plans <- routed_plans(m.s, f, rows, false, box)
                let few = metal_moe_kq_twin_pick(false, rows, m.s.picked, m.s.experts)
                t |> equal([plans.gate_on_unit, plans.up_on_unit, plans.down_on_unit], [for (x1 in [f.gate, f.up, f.down]); few && box.experts[int(x1)] == ExpertTiles.unit_few],
                    "{what}, {rows} rows: the matrix unit's tiles")
                run_window(t, k, m, f, box, x, want, rows, what)
            }
            var bare = box
            bare.half_tiles = false
            for (e in bare.experts) {
                e = ExpertTiles.plain
            }
            for (rows in WINDOWS) {
                run_window(t, k, m, f, bare, x, want, rows, "{what}, no half float tiles")
            }
            let lacks = any([f.gate, f.up, f.down]) $(x1) => box.experts[int(x1)] == ExpertTiles.plain      // a system that builds no such tile
            return if (lacks || f.gate == f.up || f.up == f.down || f.gate == f.down)
            for (mask in range(8)) {
                var own = box
                for (x1, i in [f.gate, f.up, f.down], count()) {
                    own.experts[int(x1)] = (mask & (1 << i)) != 0 ? ExpertTiles.unit : ExpertTiles.plain
                }
                run_window(t, k, m, f, own, x, want, WINDOWS[0], "{what}, stacks {mask} on the unit")
            }
        }
    }
}

//! `unit` = on a box whose races went for the matrix unit, else on one whose went against it
def run_routed_steps(t : T?; unit : bool) {
    with_experts(t, unit) $(k, m, f, box, what) {
        let most = STEPS[length(STEPS) - 1] + 2l
        var inscope raw <- rows_in(m.s.dim, most)
        var inscope norm <- [for (i in range64(m.s.dim)); 0.5 + 0.001 * float(i)]
        var inscope x <- normed(raw, norm, m.s.dim, most, EPS)
        let want <- plain(m, x, most)
        for (rows in STEPS) {
            run_step(t, k, m, f, box, x, want.y, rows, what)
        }
        let fused = routed_fused_rows(m.s, f)
        t |> equal(fused > 0l, has_value(ONE_PASS, f.gate) || f.gate == KqFmt.iq3s && slab_crowned(f.gate), what)
        t |> equal(fused > 1l, f.shared_gate == KqFmt.mlx4b, "{what}: two rows at once")
        t |> equal(routed_keeps(m.s, f, 4l), f.gate == KqFmt.mlx4b, what)
        if (routed_keeps(m.s, f, 4l)) {
            run_kept(t, k, m, f, box, x, want.y, what)
        }
        for (rows in range64(fused)) {
            run_fused(t, k, m, f, box, raw, norm, want.y, rows + 1l, what)
        }
    }
}

//! which tiles a box's crowns say a format's experts go in
def check_expert_races(t : T?) {
    for ((crowns, f, half, want) in [
        ("", KqFmt.k4, true, ExpertTiles.unit_few), ("kq_mulmm_k4", KqFmt.k4, true, ExpertTiles.unit), ("moe_mulmm_k4", KqFmt.k4, true, ExpertTiles.unit),
        ("-moe_mulmm_k4,kq_mulmm_k4", KqFmt.k4, true, ExpertTiles.unit_few), ("moe_mulmm_k4", KqFmt.k4, false, ExpertTiles.plain),
        ("mulmm_q8", KqFmt.q8, true, ExpertTiles.plain), ("moe_mulmm_q8", KqFmt.q8, true, ExpertTiles.unit)]) {
        with_crowns(crowns) {
            let box = box_picks(half, true)
            t |> equal(box.experts[int(f)], want, "{f} where the box has '{crowns}'{half ? "" : " and no half float tiles"}")
        }
    }
}

//! the races of experts' tiles that the tune file does not name are run at a load and kept, and those it names are gone by
def run_kept_expert_races(t : T?) {
    var inscope k <- make_kit()
    if (k.dev == null || !g_env_metal.tensor || !tune_policy_keeps_crowns(tune_policy_env())) {
        t->skip("no Metal device, or a run that goes by no tune file's races")
        return
    }
    with_tune_file("expert_races.json") $(path) {
        t |> success(fwrite(path, "\{\"runtime\":\{\"metal_tensor\":\"mulmm_q8,-moe_mulmm_k4\"\}\}"), "a tune file with the race of one format")
        apply_box_profile_runtime_at(path)
        settle_expert_races(k.dev, k.queue, [KqFmt.q8, KqFmt.k4, KqFmt.mlx4b])
        let kept <- crowns_in(path)
        for (f in [KqFmt.q8, KqFmt.mlx4b]) {
            t |> success(has_value(kept, "moe_mulmm_{f}") || has_value(kept, "-moe_mulmm_{f}"), "{f}: raced, and in the file")
        }
        t |> success(has_value(kept, "-moe_mulmm_k4"), "what the file says stays")
        t |> equal(length(kept), 4, "nothing else is raced")
    }
}

//! a shape or a format with no kernels is refused in words, and a pair of formats with no kernel of its own says so
def check_routed_refusals(t : T?) {
    let good = MIXES[1].f
    t |> equal(refuse_routed(SHAPE, good), "")
    var s = SHAPE
    s.experts = 1024l
    t |> success(find(refuse_routed(s, good), "1024 experts") >= 0, refuse_routed(s, good))
    s = SHAPE
    s.hidden = 640l
    t |> success(find(refuse_routed(s, good), "640 by 512") >= 0, "superblocks are of 256: {refuse_routed(s, good)}")
    t |> equal(refuse_routed(s, MIXES[2].f), "", "the last weights alone go across them, and those are in blocks of 32")
    s.hidden = 256l
    s.shared_hidden = 640l
    t |> success(find(refuse_routed(s, MIXES[2].f), "a shared expert of 640") >= 0, refuse_routed(s, MIXES[2].f))
    s.shared_hidden = 256l
    s.hidden = 96l
    t |> success(find(refuse_routed(s, MIXES[3].f), "96 by 512") >= 0, "a tile has 64 values across: {refuse_routed(s, MIXES[3].f)}")
    s = SHAPE
    s.experts = 512l
    s.dim = 4096l
    s.hidden = 2048l
    t |> success(find(refuse_routed(s, good), "weights a stack") >= 0, "more than the kernels can count: {refuse_routed(s, good)}")
    s = SHAPE
    s.picked = 0l
    t |> success(find(refuse_routed(s, good), "0 of 12") >= 0, refuse_routed(s, good))
    var f = good
    for (x in type<KqFmt>) {
        f.down = x
        if (x == KqFmt.mlx6b || x == KqFmt.mx4) {      // of the first there is no kernel, those of the second bind other tables
            t |> success(find(refuse_routed(SHAPE, f), "the down weights of experts in {format_name(x)}") >= 0, "{x}: '{refuse_routed(SHAPE, f)}'")
        } else {
            t |> equal(refuse_routed(SHAPE, f), "", "{x}")
        }
    }
    with_fused_kernels() {
        let said = ["for two rows of a step", "through their gate and up at once", "sums what they make at once", "past an expert's whole 128s at once"]
        for (at, lines in [4, 1, 0, 3], [0, 1, 3, 4]) {       // the first so many of those are said
            var inscope all <- routed_slow_paths(SHAPE, MIXES[at].f)
            t |> equal([for (words in said); any(all) $(line) => find(line, words) >= 0], [for (i in range(4)); i < lines], "{MIXES[at].f.gate}: {all}")
            t |> equal(length(all), lines)
        }
    }
}
