options gen2
options persistent_heap
options stack = 524288
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama
require dasllama/dasllama_metal_pick
require dasllama/dasllama_kqformat
require daslib/linq   // any
require daslib/strings_boost
require _metal_boxes
require ?das_metal _metal_mul_cells

// The multiply picker's answers cover every row once, whatever the shape; `_metal_mul_cells.das` runs each form it names, on a build with
// Metal. The forms of the matrix unit skip where no tensor kernel compiles or the eight-row kernels' probe fails, those for a GPU without
// one only where there is no Metal device, and of these the tiles over half floats where the system's compiler lacks them. The cells of the
// races skip with no device too, and those that file them where a run goes by no tune file's (`DASLLAMA_METAL_TENSOR=0`, a policy of no crowns).

let private Q8_HAS = MulHas.unpack | MulHas.matrix8 | MulHas.tiles8 | MulHas.plain8

def private covers(t : T?; a : MulAsk; box : BoxPicks) : MulPlan {
    var p <- pick_mul(a, box)
    var at = 0l
    for (q in p.parts) {
        if (q.row0 != at || q.rows < 1l || q.ways < 1l) {
            t |> failure("{a}: a part at row {q.row0} of {q.rows} rows, {at} expected")
        }
        at += q.rows
    }
    if (at < a.rows) {
        t |> failure("{a}: {at} rows covered")
    }
    if (p.partial == 0ul && !empty([for (q in p.parts); q; where q.ways > 1l])) {
        t |> failure("{a}: a split with no room for its partial sums")
    }
    return <- p
}

//! a GPU with no matrix unit
let private PLAIN_BOX = off_the_unit(BoxPicks(tall = false))
//! ... on a system whose compiler lacks the tiles over unpacked weights
let private OLD_BOX = off_the_unit(BoxPicks(half_tiles = false, tall = false))

def private for_a_unit(form : MulForm) : bool => form == MulForm.rows8 || (int(form) >= int(MulForm.tile8) && int(form) <= int(MulForm.split16))
def private plain(form : MulForm) : bool => int(form) >= int(MulForm.plain8) && int(form) <= int(MulForm.plain_split)

[test(description = "The picker covers every row of a window and a decode pass exactly once, over the widths models have, and where x may change its form it names no kernel of another kind of GPU")]
def test_pick_covers(t : T?) {
    for (box in [BoxPicks(), PLAIN_BOX, OLD_BOX]) {
        for (d in [512l, 1024l, 2048l, 4096l, 8192l, 128256l]) {
            for (n in [2048l, 4096l, 8192l]) {
                for (r in range64(1l, 2049l)) {
                    let free <- covers(t, MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = d, n = n, rows = r), box)
                    let held <- covers(t, MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = d, n = n, rows = r, x_free = false), box)
                    t |> success(!empty(free.parts) && !empty(held.parts))
                    if (any(free.parts) $(q) => box.rows8 ? plain(q.form) : for_a_unit(q.form)) {
                        t |> failure("{r} rows of {n} by {d}: {forms(free)}")
                    }
                }
            }
        }
    }
    for (r in range64(1l, ROWS_A_PASS + 1l)) {
        let p <- covers(t, MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l, rows = r, decode = true), PLAIN_BOX)
        t |> equal(p.parts[0].form, r == 1l ? MulForm.gemv : r == 2l ? MulForm.rows2 : MulForm.plain8)
    }
    for (r in range64(1l, METAL_STEP_ROWS + 1l)) {
        let p <- covers(t, MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l, rows = r, decode = true), BoxPicks())
        t |> equal(p.parts[0].form, r == 1l ? MulForm.gemv : r == 2l ? MulForm.rows2 : MulForm.rows8)
    }
}

[test(description = "A step's race speaks for the row counts whose last group past whole eights goes by the same kernel: one row, two, up to four or up to eight, all as eight where the eight-row table takes them, and each count alone where rows go in passes")]
def test_step_rungs(t : T?) {
    for ((by_table, passes, rung, least, most) in [(false, false, 4l, 3l, 4l), (false, false, 8l, 5l, 8l), (false, false, 9l, 9l, 9l), (false, false, 10l, 10l, 10l), (false, false, 12l, 11l, 12l),
                                                   (false, false, 16l, 13l, 16l), (false, false, 17l, 17l, 17l), (false, false, 32l, 29l, 32l), (true, false, 8l, 3l, 8l), (true, true, 16l, 9l, 16l),
                                                   (true, false, 24l, 17l, 24l), (true, false, 32l, 25l, 32l), (false, true, 3l, 3l, 3l), (false, true, 7l, 7l, 7l), (false, true, 13l, 13l, 13l)]) {
        let bits = step_rung_bits(rung, by_table, passes)
        for (rows in range64(3l, METAL_STEP_ROWS + 1l)) {
            let spoken = rows >= least && rows <= most
            let say = "{rows} rows, the race of {rung}, the table {by_table}, passes {passes}"
            t |> equal(step_rung(rows, by_table, passes) == rung, spoken, say)
            t |> equal((bits & row_bit(rows)) != 0u, spoken, say)
        }
    }
}

[test(description = "Nine to thirty-two rows of a step go by eights, or in a window's tile at the row counts whose races crowned it")]
def test_pick_wide_steps(t : T?) {
    for ((least, most) in [(9l, 9l), (10l, 12l), (13l, 16l), (17l, 24l), (25l, 32l)]) {
        for ((f, has, box, eights) in [(KqFmt.q8, Q8_HAS, BoxPicks(), MulForm.rows8), (KqFmt.q8, Q8_HAS, PLAIN_BOX, MulForm.plain8), (KqFmt.k3, MulHas.two_half, BoxPicks(), MulForm.walk),
                                       (KqFmt.k3, MulHas.two_half, PLAIN_BOX, MulForm.walk)]) {
            for (r in range64(ROWS_A_PASS + 1l, METAL_STEP_ROWS + 1l)) {
                let step = MulAsk(fmt = f, has = has, d = 512l, n = 2048l, rows = r, decode = true)
                let p <- covers(t, step, tiles_box(box, f, least, most))
                let whole <- covers(t, MulAsk(fmt = f, has = has, d = 512l, n = 2048l, rows = r), box)
                let tiled = r >= least && r <= most
                t |> equal(forms(p) == forms(whole), tiled, "{f}, {r} rows, a tile from {least} to {most}: {forms(p)}")
                t |> equal(p.parts[0].form == eights, !tiled, "{f}, {r} rows, a tile from {least} to {most}: {forms(p)}")
                t |> equal(p.missing.matrix8, box.rows8 && f != KqFmt.q8 && !tiled)
            }
        }
    }
    let by_rest <- covers(t, MulAsk(fmt = KqFmt.k3, d = 512l, n = 2048l, rows = 19l, decode = true), BoxPicks())
    t |> equal(forms(by_rest), "walk 8, walk 8, walk 3")
    let box = BoxPicks()
    t |> equal([for (r in [1l, 8l, 9l, 16l, 40l]); step_room(r, box)], [8l, 8l, 32l, 32l, 32l], "the rows a multiply may write")
    t |> success(read_once([for (_ in range(2)); pick_mul(MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l, rows = 16l, decode = true), BoxPicks())]))
    t |> success(!read_once([for (rows in [8l, 16l]); pick_mul(MulAsk(fmt = KqFmt.k3, d = 512l, n = 2048l, rows = rows, decode = true), BoxPicks())]))
}

[test(description = "Three to eight rows of a step go in one of a window's tiles, the matrix unit's or a plain one, at the row counts whose races crowned it, ahead of the rows8 kernels too; the plan still names the kernel the format has none of, and a step's scratch has room for thirty-two rows")]
def test_pick_few_in_window_tile(t : T?) {
    for ((least, most) in [(3l, 4l), (5l, 8l)]) {
        for ((f, has, given, tile, few) in [(KqFmt.q8, Q8_HAS, PLAIN_BOX, "plain_split 32", "plain8"), (KqFmt.k3, MulHas.two_half, PLAIN_BOX, "plain_split 32", "walk"),
                                            (KqFmt.q8, Q8_HAS, BoxPicks(), "split 32", "rows8"), (KqFmt.k3, MulHas.two_half, BoxPicks(), "split 32", "walk")]) {
            let box = tiles_box(given, f, least, most, true)
            for (r in range64(3l, ROWS_A_PASS + 1l)) {
                let tiled = r >= least && r <= most
                let p <- covers(t, MulAsk(fmt = f, has = has, d = 512l, n = 2048l, rows = r, decode = true), box)
                t |> equal(forms(p), tiled ? tile : "{few} {few == "rows8" ? ROWS_A_PASS : r}", "{f}, {r} rows, a tile from {least} to {most}")
                t |> equal([p.missing.matrix8, p.missing.plain8], [f == KqFmt.k3 && given.rows8, f == KqFmt.k3 && !given.rows8], "{f}, {r} rows: what the plan goes without")
            }
            t |> equal([for (r in range64(1l, 10l)); step_room(r, box)], [for (r in range64(1l, 10l)); r >= least ? 32l : 8l], "room for a step of up to so many rows, a tile from {least} to {most}")
            t |> equal(rows_share(f, MulHas.two_half, tiles_box(PLAIN_BOX, f, least, most, true)), most == 8l, "{f}: eight rows cost less than eight steps where they go in one tile")
        }
    }
}

[test(description = "A window over a big k plane: slices that fit the unpack room, 128-row tiles first for k4 to k6, a left-over row by itself")]
def test_pick_big_planes(t : T?) {
    let box = BoxPicks()
    for (f in [KqFmt.iq3s, KqFmt.k4]) {
        for (dn in [(17408l, 5120l), (5120l, 17408l), (12288l, 5120l), (5120l, 6144l), (28672l, 8192l)]) {
            for (r in range64(1l, 4097l)) {
                let p <- covers(t, MulAsk(fmt = f, has = MulHas.unpack, d = dn._0, n = dn._1, rows = r), box)
                if (p.unpacked > box.unpack_bytes || dn._0 % (p.slices * 64l) != 0l) {
                    t |> failure("{f}, {r} rows: {p.slices} slices of {p.unpacked} bytes")
                }
            }
        }
    }
    let gate = MulAsk(fmt = KqFmt.iq3s, has = MulHas.unpack, d = 17408l, n = 5120l, rows = 1024l)
    let cut <- pick_mul(gate, box)
    t |> equal(cut.slices, 8l)
    t |> equal(forms(cut), "unpack128 1024")
    t |> equal(mul_scratch(cut), 2ul * 17408ul / 8ul * 5120ul * 2ul)
    var ask = gate
    ask.fmt = KqFmt.k4
    t |> equal(forms(pick_mul(ask, box)), "tile128 1024")
    ask.rows = 321l
    t |> equal(forms(pick_mul(ask, box)), "tile128 256, tile 64, gemv 1")
    ask.fmt = KqFmt.iq3s
    t |> equal(forms(pick_mul(ask, box)), "tile128 256, tile 64, gemv 1")
    var short_box = box
    short_box.tall = false
    t |> equal(forms(pick_mul(ask, short_box)), "tile 320, gemv 1")
}

[test(description = "Two to eight rows go the way the box's races of their format ended, in a step and past a window's tiles, and a format whose tiles lost to simdgroup matrices goes as on a GPU with no unit")]
def test_pick_races(t : T?) {
    let has = MulHas.two_half | MulHas.walk_half | MulHas.two_tile
    for ((race, half, two, three, eight, rest) in [
            (FormatRace(), false, "rows2 2", "walk 3", "walk 8", "rows2 2"),
            (FormatRace.few_half | FormatRace.few_alone, true, "rows2 2", "walk 3", "walk 8", "gemv 1, gemv 1"),
            (FormatRace.few_alone | FormatRace.two_tile, false, "gemv 1, gemv 1", "gemv 1, gemv 1, gemv 1", join([for (_ in range(8)); "gemv 1"], ", "), "gemv 1, gemv 1"),
            (FormatRace.two_tile, false, "rows2_tile 2", "rows2_tile 2, gemv 1", "rows2_tile 2, rows2_tile 2, rows2_tile 2, rows2_tile 2", "rows2_tile 2")]) {
        let box = raced_box(PLAIN_BOX, KqFmt.k4, race)
        for ((rows, want) in [(2l, two), (3l, three), (8l, eight)]) {
            let step = MulAsk(fmt = KqFmt.k4, has = has, d = 512l, n = 2048l, rows = rows, decode = true)
            let p <- covers(t, step, box)
            t |> equal(forms(p), want)
            t |> equal(p.x, half ? XForm.half : XForm.f32)
            var held = step
            held.x_free = false
            t |> equal(covers(t, held, box).x, XForm.f32)
        }
        let window <- covers(t, MulAsk(fmt = KqFmt.k4, has = has, d = 512l, n = 2048l, rows = 34l), box)
        t |> equal(forms(window), "plain_split 32, {rest}")
    }
    let lost = raced_box(BoxPicks(), KqFmt.k4, FormatRace.plain_tiles)
    t |> equal(forms(pick_mul(MulAsk(fmt = KqFmt.k4, d = 512l, n = 2048l, rows = 32l), lost)), "plain_split 32")
    t |> equal(forms(pick_mul(MulAsk(fmt = KqFmt.k6, d = 512l, n = 2048l, rows = 32l), lost)), "split 32")
    t |> equal(forms(pick_mul(MulAsk(fmt = KqFmt.k4, has = MulHas.matrix8, d = 512l, n = 2048l, rows = 3l, decode = true), lost)), "rows8 8", "the eight-row kernels have a probe of their own")
    t |> equal(forms(pick_mul(MulAsk(fmt = KqFmt.k4, has = MulHas.matrix8, d = 512l, n = 2048l, rows = 3l), lost)), "walk 3", "... and a window has no table for them")
    t |> success(!rows_share(KqFmt.k4, MulHas(), lost) && rows_share(KqFmt.k4, MulHas.matrix8, lost) && rows_share(KqFmt.k6, MulHas(), lost))
    let q8_lost = raced_box(BoxPicks(), KqFmt.q8, FormatRace.plain_tiles)
    t |> equal(forms(pick_mul(MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l, rows = 32l), q8_lost)), "plain_split 32")
    t |> equal(forms(pick_mul(MulAsk(fmt = KqFmt.k4, d = 512l, n = 2048l, rows = 32l), q8_lost)), "split 32", "the q8 race speaks for q8 alone")
    let unlike = BoxPicks(rows8 = false)
    for ((d, want) in [(512l, "split8 8"), (192l, "plain8 3")]) {
        t |> equal(forms(covers(t, MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = d, n = 2048l, rows = 3l, decode = true), unlike)), want, "{d} values a row")
    }
    let tiles8 = MulHas.tiles8 | MulHas.walk_half | MulHas.two_half
    for ((least, most, four, eight) in [(1l, 0l, "walk 4", "walk 5"), (3l, 4l, "split8 8", "walk 5"), (5l, 8l, "walk 4", "split8 8")]) {
        for ((rows, want) in [(4l, four), (5l, eight)]) {
            let step = MulAsk(fmt = KqFmt.k4, has = tiles8, d = 512l, n = 2048l, rows = rows, decode = true)
            t |> equal(forms(covers(t, step, tiles_box(BoxPicks(), KqFmt.k4, least, most))), want)
            t |> equal(forms(covers(t, step, tiles_box(PLAIN_BOX, KqFmt.k4, least, most))), want, "a box whose tiles of 32 lost: they answer for themselves")
            t |> equal(forms(covers(t, step, tiles_box(BoxPicks(few_tiles = false), KqFmt.k4, least, most))), "walk {rows}", "the knob is off")
        }
    }
    t |> success(!rows_share(KqFmt.k4, tiles8, PLAIN_BOX) && rows_share(KqFmt.k4, tiles8, raced_box(PLAIN_BOX, KqFmt.k4, FormatRace.few_half)), "a walk over halves that won")
    t |> success(rows_share(KqFmt.k4, tiles8, tiles_box(PLAIN_BOX, KqFmt.k4, 5l, 8l)), "a tile of eight that won")
}

[test(description = "Off the matrix unit a window's x is made halves by a dispatch of its own only from as many rows as the box's knee says, and a step of a format with no such tile says what it goes without")]
def test_pick_paid_halves(t : T?) {
    for ((rows, free, halves, want) in [(224l, false, false, "plain_split 224"), (224l, true, false, "unpack 224"), (224l, false, true, "unpack 224"), (256l, false, false, "unpack 256")]) {
        let p <- covers(t, MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 1024l, n = 2048l, rows = rows, x_free = free, halves = halves), PLAIN_BOX)
        t |> equal(forms(p), want, "{rows} rows, free {free}, halves {halves}")
        t |> equal(p.convert, want != "plain_split 224" && !free)
    }
    for ((f, has, box, missing) in [(KqFmt.k4, MulHas(), PLAIN_BOX, MulHas.plain8), (KqFmt.q8, Q8_HAS, PLAIN_BOX, MulHas()), (KqFmt.k4, MulHas(), BoxPicks(), MulHas.matrix8)]) {
        t |> equal(pick_mul(MulAsk(fmt = f, has = has, d = 512l, n = 2048l, rows = 3l, decode = true), box).missing, missing)
    }
}

[test(description = "A shape no kernel serves gets no part, a system without the tiles over half floats is told which one has them, and x is held in halves only where such a tile reads them")]
def test_pick_refuses(t : T?) {
    for (a in [MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 100l, n = 2048l, rows = 1l), MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 300l, rows = 1l),
               MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l, rows = 33l, decode = true), MulAsk(fmt = KqFmt.k2, d = 512l, n = 2048l, rows = 33l, decode = true),
               MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l)]) {
        t |> success(empty(pick_mul(a, BoxPicks()).parts))
    }
    t |> success(empty(pick_mul(MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l, rows = 33l, decode = true), PLAIN_BOX).parts))
    t |> success(empty(pick_half_mul(1024l, 768l, 48l, OLD_BOX).parts) && !empty(pick_half_mul(1024l, 768l, 48l, PLAIN_BOX).parts))
    t |> success(find(refuse_halves(OLD_BOX), "macOS 26") >= 0 && empty(refuse_halves(PLAIN_BOX)))
    let halves = MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 1024l, n = 2048l, rows = 48l, halves = true)
    t |> success(pick_mul(halves, OLD_BOX).x != XForm.half && pick_mul(halves, PLAIN_BOX).x == XForm.half)
}

[test(description = "A pass sent and not waited for is done ahead of the one sent behind it, and a copied row is the row alone")]
def test_passes(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_passes(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "Every q8 form the picker names for a GPU with a matrix unit gives the CPU's sums, two planes side by side over one x")]
def test_q8_forms(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_q8_forms(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "Weights that are half floats already are multiplied as they lie, in rows of any 64s, two planes side by side over one x")]
def test_half_forms(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_half_forms(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "Every form the picker names for every other format gives the sums of the file's own blocks read as floats")]
def test_every_format(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_every_format(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "Every form the picker names for a GPU with no matrix unit, but the 128-row tile over unpacked weights, gives the CPU's sums in every format, and no kernel for that unit is compiled there")]
def test_plain_forms(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_every_plain_format(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "A unit whose lanes lie another way, and a format whose tiles lost their race, get kernels that need neither, and those give the CPU's sums")]
def test_unlike_unit(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        for (f in [KqFmt.q8, KqFmt.k4, KqFmt.iq3s]) {
            t |> run("{f}") @(t : T?) {
                run_unlike_unit(t, f, false)
                run_unlike_unit(t, f, true)
            }
        }
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "The probes of the matrix unit's lanes tell one layout from the other, and a prompt's attention takes the unit's kernel where that won its race and passed, whatever the other races said")]
def test_probes(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_probes(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "The picks read a box's races under the names its tune profile keeps the winners by, and none a run under other settings left")]
def test_race_names(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_race_names(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "Of the races of a step's rows a format has, those a tune file lacks are run at a load, a race that could not be run is neither won nor lost, and a tile that does not build has lost")]
def test_owed_races(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_owed_races(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "The first load of a format leaves its races of a step's rows in the tune file beside the results the file has, and the next load runs none of them again")]
def test_kept_races(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_kept_races(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "A model's own step is raced by the fused kernels and by separate ones at each count of rows, the faster side is gone by, and the tune file keeps it for the next load")]
def test_fused_race(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_fused_race(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "A mint adds the races of a step's rows, in the formats it names, to the crowns it has, and leaves the process its own")]
def test_minted_races(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_minted_races(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "A race of a step's rows times what takes eight against one tile, from four rows to thirty-two, and both give the same sums, in formats of the eight-row table and in one without, where the matrix unit's tiles won and where they lost")]
def test_step_races(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_step_races(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "A new arm that gives other numbers than the old one, or a number that is none, loses however fast it is, and an old arm that gives one leaves the race with no winner")]
def test_race_verdicts(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_race_verdicts(t)
    } else {
        t->skip("no Metal in this build")
    }
}

[test(description = "The kernel table has what the kernel classes' names say, and its gaps are the known ones")]
def test_kernel_table(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        check_table(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "A format without a kernel gets a slower plan that says which one is missing")]
def test_missing_kernels(t : T?) {
    let bare = MulAsk(fmt = KqFmt.k2, d = 512l, n = 512l, rows = 416l)
    let whole = BoxPicks(split_kq = 0l, tall_floor = 1l)
    t |> success(pick_mul(bare, whole).missing.unpack)
    var full = bare
    full.has.unpack = true
    t |> success(!pick_mul(full, whole).missing.unpack)
    let step = MulAsk(fmt = KqFmt.k2, d = 512l, n = 512l, rows = 3l, decode = true)
    t |> success(pick_mul(step, whole).missing.matrix8)
    t |> equal(pick_mul(step, whole).parts[0].form, MulForm.walk)
    t |> equal(pick_mul(MulAsk(fmt = KqFmt.k2, d = 512l, n = 512l, rows = 40l), BoxPicks()).missing, MulHas())
}
