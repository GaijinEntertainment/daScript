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
// one only where there is no Metal device, and of these the tiles over half floats where the system's compiler lacks them.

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

def private forms(p : MulPlan) : string => join([for (q in p.parts); "{q.form} {q.rows}"], ", ")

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
    for (r in range64(1l, TILED_ROWS + 1l)) {
        let p <- covers(t, MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l, rows = r, decode = true), BoxPicks())
        t |> equal(p.parts[0].form, r == 1l ? MulForm.gemv : r == 2l ? MulForm.rows2 : MulForm.rows8)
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
    t |> equal(decode_rows(MulHas.matrix8, lost), TILED_ROWS)
    t |> equal(decode_rows(MulHas.matrix8, PLAIN_BOX), ROWS_A_PASS)
    t |> success(!rows_share(KqFmt.k4, MulHas(), lost) && rows_share(KqFmt.k4, MulHas.matrix8, lost) && rows_share(KqFmt.k6, MulHas(), lost))
    let q8_lost = raced_box(BoxPicks(), KqFmt.q8, FormatRace.plain_tiles)
    t |> equal(forms(pick_mul(MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l, rows = 32l), q8_lost)), "plain_split 32")
    t |> equal(forms(pick_mul(MulAsk(fmt = KqFmt.k4, d = 512l, n = 2048l, rows = 32l), q8_lost)), "split 32", "the q8 race speaks for q8 alone")
    let unlike = BoxPicks(rows8 = false)
    t |> equal(decode_rows(Q8_HAS, unlike), ROWS_A_PASS)
    for ((d, want) in [(512l, "split8 8"), (192l, "plain8 3")]) {
        t |> equal(forms(covers(t, MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = d, n = 2048l, rows = 3l, decode = true), unlike)), want, "{d} values a row")
    }
    let tiles8 = MulHas.tiles8 | MulHas.walk_half | MulHas.two_half
    for ((race, four, eight) in [(FormatRace(), "walk 4", "walk 5"), (FormatRace.tile_four, "split8 8", "walk 5"), (FormatRace.tile_eight, "walk 4", "split8 8")]) {
        for ((rows, want) in [(4l, four), (5l, eight)]) {
            let step = MulAsk(fmt = KqFmt.k4, has = tiles8, d = 512l, n = 2048l, rows = rows, decode = true)
            t |> equal(forms(covers(t, step, raced_box(BoxPicks(), KqFmt.k4, race))), want)
            t |> equal(forms(covers(t, step, raced_box(PLAIN_BOX, KqFmt.k4, race))), want, "a box whose tiles of 32 lost: they answer for themselves")
            t |> equal(forms(covers(t, step, raced_box(BoxPicks(few_tiles = false), KqFmt.k4, race))), "walk {rows}", "the knob is off")
        }
    }
    t |> success(!rows_share(KqFmt.k4, tiles8, PLAIN_BOX) && rows_share(KqFmt.k4, tiles8, raced_box(PLAIN_BOX, KqFmt.k4, FormatRace.few_half)), "a walk over halves that won")
    t |> success(rows_share(KqFmt.k4, tiles8, raced_box(PLAIN_BOX, KqFmt.k4, FormatRace.tile_eight)), "a tile of eight that won")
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
               MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l, rows = 33l, decode = true), MulAsk(fmt = KqFmt.k2, d = 512l, n = 2048l, rows = 9l, decode = true),
               MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l)]) {
        t |> success(empty(pick_mul(a, BoxPicks()).parts))
    }
    t |> success(empty(pick_mul(MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l, rows = 9l, decode = true), PLAIN_BOX).parts))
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

[test(description = "The picks read a box's races under the names its tune profile keeps the winners by")]
def test_race_names(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_race_names(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "Of a format's two races of a step's few rows, the one a tune file lacks is run, a race that could not be run is neither won nor lost, and a tile that does not build has lost")]
def test_owed_races(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_owed_races(t)
    } else {
        t->skip("a build with no Metal")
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
