options gen2
options persistent_heap
options stack = 524288
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama
require dasllama/dasllama_metal_pick
require dasllama/dasllama_kqformat
require ?das_metal _metal_mul_cells

// The multiply picker's answers cover every row once, whatever the shape; `_metal_mul_cells.das` runs each form it names.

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
    for (r in range64(1l, 9l)) {
        let p <- covers(t, MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l, rows = r, decode = true), BoxPicks())
        t |> equal(p.parts[0].form, r == 1l ? MulForm.gemv : r == 2l ? MulForm.rows2 : MulForm.rows8)
    }
}

[test(description = "A shape no kernel serves gets no part: a driver refuses it at load")]
def test_pick_refuses(t : T?) {
    for (a in [MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 100l, n = 2048l, rows = 1l), MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 300l, rows = 1l),
               MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l, rows = 9l, decode = true), MulAsk(fmt = KqFmt.q8, has = Q8_HAS, d = 512l, n = 2048l)]) {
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
