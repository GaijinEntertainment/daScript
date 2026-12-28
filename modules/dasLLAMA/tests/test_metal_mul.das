options gen2
options persistent_heap
options stack = 524288
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama
require dasllama/dasllama_metal_pick
require dasllama/dasllama_kqformat
require daslib/strings_boost
require ?das_metal _metal_mul_cells

// The multiply picker's answers cover every row once, whatever the shape; `_metal_mul_cells.das` runs each form it names,
// on a build with Metal and a GPU that has a matrix unit alone.

let private Q8_HAS = MulHas.unpack | MulHas.matrix8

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

[test(description = "The picker covers every row of a window and a decode pass exactly once, over the widths models have")]
def test_pick_covers(t : T?) {
    for (d in [512l, 1024l, 2048l, 4096l, 8192l, 128256l]) {
        for (n in [2048l, 4096l, 8192l]) {
            for (r in range64(1l, 2049l)) {
                let free <- covers(t, MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = d, n = n, rows = r), BoxPicks())
                let held <- covers(t, MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = d, n = n, rows = r, x_free = false), BoxPicks())
                t |> success(!empty(free.parts) && !empty(held.parts))
            }
        }
    }
    for (r in range64(1l, TILED_ROWS + 1l)) {
        let p <- covers(t, MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l, rows = r, decode = true), BoxPicks())
        t |> equal(p.parts[0].form, r == 1l ? MulForm.gemv : r == 2l ? MulForm.rows2 : MulForm.rows8)
    }
}

def private forms(p : MulPlan) : string => join([for (q in p.parts); "{q.form} {q.rows}"], ", ")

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

[test(description = "A shape no kernel serves gets no part: a driver refuses it at load")]
def test_pick_refuses(t : T?) {
    for (a in [MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 100l, n = 2048l, rows = 1l), MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 300l, rows = 1l),
               MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l, rows = 33l, decode = true), MulAsk(fmt = KqFmt.k2, d = 512l, n = 2048l, rows = 9l, decode = true),
               MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l)]) {
        t |> success(empty(pick_mul(a, BoxPicks()).parts))
    }
}

[test(description = "A pass sent and not waited for is done ahead of the one sent behind it, and a copied row is the row alone")]
def test_passes(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_passes(t)
    } else {
        t->skip("a build with no Metal")
    }
}

[test(description = "Every q8 form the picker names gives the CPU's sums, two planes side by side over one x")]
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

[test(description = "Every form the picker names for every other format gives the sums of the file's own blocks read as floats", timeout = 240)]
def test_every_format(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        run_every_format(t)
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
