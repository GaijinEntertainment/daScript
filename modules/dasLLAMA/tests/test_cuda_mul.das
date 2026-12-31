options gen2
options persistent_heap
options stack = 524288
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama
require dasllama/dasllama_cuda_pick
require dasllama/dasllama_gpu_knee   // short_split_pick
require dasllama/dasllama_kqformat
require ?cuda _cuda_mul_cells
require daslib/cmp
require math
require strings
require ?cuda dasllama/dasllama_cuda_mul
require dasllama/dasllama_gemm_schema   // dev_rows_bytes
require dasllama/dasllama_gpu_planes

// What the CUDA multiply picker answers on any box; `_cuda_mul_cells.das` runs each form it names on a card, and skips on a box with
// none. The refusal by a row's width skips on a build with no CUDA.

let private CARDS <- [CudPicks(), CudPicks(cores = 36l, fp4 = true, split_bytes = 32l), CudPicks(cores = 170l, fp4 = true, split_bytes = 256l), CudPicks(cores = 60l, use_bytes = 0l)]
def private splitting(card : CudPicks; f : KqFmt; tgs : int64) : CudPicks {
    var box = card
    box.split_tiles[int(f)] = tgs
    return box
}

let private KERNELS <- [CudHas(), CudHas.bytes | CudHas.cores, CudHas.bytes | CudHas.bytes_sums, CudHas.bytes | CudHas.bytes_unsure, CudHas.fp4]

[test(description = "Every window gets a plan whose tiles cover its rows and whose shares cover a row of x")]
def test_window_plans(t : T?) {
    for (box in CARDS) {
        for (has in KERNELS) {
            for (f in [KqFmt.q8, KqFmt.k4]) {
                let card = splitting(box, f, 64l)
                for (d in [16l, 512l, 1024l, 17408l]) {
                    for (n in [256l, 1024l, 1152l, 3584l, 5120l]) {
                        continue if (n % kq_group_elems(f) != 0l)
                        for (rows in range64(1l, 300l)) {
                            let p = pick_cud_mul(CudAsk(fmt = f, has = has, d = d, n = n, rows = rows), card)
                            let grid = (d + 127l) / 128l * ((p.rows + p.tile - 1l) / p.tile) * p.ways
                            let whole = p.ways == 1l || (p.share * p.ways >= n && p.share * (p.ways - 1l) < n && p.share % 256l == 0l)
                            let room = p.ways == 1l ? 0ul : uint64(p.ways * p.rows * d) * 4ul
                            if (p.rows < rows || p.rows > (rows + 127l) / 128l * 128l || p.groups != grid || !whole || p.partial != room || uint(p.x) == 0u) {
                                t |> failure("{f} {has}, {rows} rows of {n} by {d} on {box}: {p}")
                                return
                            }
                        }
                    }
                }
            }
        }
    }
}

[test(description = "A tower's window takes the tile of the towers' own rule, not a prompt's, and splits, as wide as a tile gets, only where four of its whole grids fit the card's workgroup slots")]
def test_tower_windows(t : T?) {
    let card = CudPicks(cores = 36l, tower = true)
    var prompt = card
    prompt.tower = false
    for ((rows, d, tile, ways) in [(1000l, 1152l, 128l, 1l), (512l, 1152l, 128l, 1l), (100l, 1152l, 256l, 6l), (129l, 384l, 32l, 4l), (64l, 4224l, 32l, 1l)]) {
        let p = pick_cud_mul(CudAsk(fmt = KqFmt.q8, d = d, n = 1152l * 4l, rows = rows), card)
        t |> equal([p.tile, p.ways, p.groups], [tile, ways, cm2_tiles_at(d, p.rows, tile) * ways], "{rows} rows of {d}")
    }
    let ask = CudAsk(fmt = KqFmt.q8, d = 1152l, n = 1152l, rows = 1000l)
    t |> success(pick_cud_mul(ask, card).tile != pick_cud_mul(ask, prompt).tile, "the control: a prompt's window of that shape takes another")
}

[test(description = "A window of fewer than 32 rows is padded to 32 and split as the card's race of short windows has it: whole at 0, and at a knee of the card's workgroup slots no less than a power of two under a window of 32")]
def test_few_rows(t : T?) {
    var split = 0
    for (card in CARDS) {
        for (d in [512l, 5120l, 17408l]) {
            for (n in [1024l, 5120l, 17408l]) {
                let full = pick_cud_mul(CudAsk(fmt = KqFmt.k4, d = d, n = n, rows = 32l), card)
                for (rows in [1l, 7l, 31l]) {
                    let ask = CudAsk(fmt = KqFmt.k4, d = d, n = n, rows = rows)
                    let say = "{rows} rows of {n} by {d} on {card}"
                    let whole = pick_cud_mul(ask, splitting(card, KqFmt.q8, 1024l))
                    t |> success(whole.form == CudForm.tiles && whole.tile == 32l && whole.rows == 32l && whole.ways == 1l, "{say}: whole, whatever another format's race says")
                    let slots = pick_cud_mul(ask, splitting(card, KqFmt.k4, 2l * card.cores))
                    t |> success(slots.ways <= full.ways && slots.ways * 2l > full.ways, "{say}: {slots.ways} ways and {full.ways}")
                    for (tgs in [16l, 64l, 1024l]) {
                        let p = pick_cud_mul(ask, splitting(card, KqFmt.k4, tgs))
                        let raced = short_split_pick(d, rows, n, 0l, LONG_MAX, tgs)
                        t |> equal([p.ways, p.share, p.tile, p.groups], [raced.nsplit, raced.ksplit, 32l, cm2_tiles_at(d, 32l, 32l) * raced.nsplit], "{say}, a knee of {tgs}")
                        split += p.ways > 1l ? 1 : 0
                    }
                }
            }
        }
    }
    t |> success(split > 0, "some of the windows split")
}

[test(description = "A step's rows go to the tensor cores from five up, where the format and the width have a kernel")]
def test_step_plans(t : T?) {
    let ask = CudAsk(fmt = KqFmt.k4, has = CudHas.cores, d = 512l, n = 2048l, step = true)
    let forms <- [for (rows in [1l, 4l, 5l, 16l, 17l, 64l, 65l]); pick_cud_mul(CudAsk(fmt = ask.fmt, has = ask.has, d = ask.d, n = ask.n, step = true, rows = rows), CudPicks()).form]
    t |> equal(forms, [CudForm.gemv, CudForm.walk8, CudForm.cores16, CudForm.cores16, CudForm.cores32, CudForm.cores32, CudForm.none])
    let narrow = pick_cud_mul(CudAsk(fmt = KqFmt.k4, has = CudHas.cores, d = 512l, n = 1024l, step = true, rows = 8l), CudPicks())
    t |> equal(narrow.form, CudForm.walk8)
    t |> equal(narrow.missing, CudHas())
    t |> equal(pick_cud_mul(CudAsk(fmt = KqFmt.q8, has = CudHas.cores, d = 512l, n = 1152l, step = true, rows = 8l), CudPicks()).form, CudForm.cores16, "rows of whole 32s are enough for q8")
    let bare = pick_cud_mul(CudAsk(fmt = KqFmt.k2, d = 512l, n = 2048l, step = true, rows = 8l), CudPicks())
    t |> equal(bare.form, CudForm.walk8)
    t |> equal(bare.missing, CudHas.cores)
}

[test(description = "A window without its tensor core kernel says which one is missing, and one with it says nothing")]
def test_missing_words(t : T?) {
    let four = CudAsk(fmt = KqFmt.nv4, has = CudHas.fp4, d = 512l, n = 1024l, rows = 200l)
    t |> equal(pick_cud_mul(four, CudPicks(fp4 = true)).form, CudForm.fp4)
    t |> equal(pick_cud_mul(four, CudPicks(fp4 = true)).missing, CudHas())
    t |> equal(pick_cud_mul(four, CudPicks()).form, CudForm.tiles)
    t |> equal(pick_cud_mul(four, CudPicks()).missing, CudHas.fp4)
    let off = pick_cud_mul(four, CudPicks(fp4 = true, use_bytes = 0l))
    t |> equal(off.form, CudForm.tiles, "DASLLAMA_CUDA_MMQ=0 turns the FP4 window off")
    t |> equal(off.missing, CudHas(), "a kernel turned off is not a missing one")
    let bare = CudAsk(fmt = KqFmt.k6, d = 512l, n = 1024l, rows = 200l)
    t |> equal(pick_cud_mul(bare, CudPicks()).missing, CudHas.bytes)
    t |> equal(pick_cud_mul(CudAsk(fmt = KqFmt.k6, d = 512l, n = 1024l, rows = 20l), CudPicks()).missing, CudHas())
    let sums = CudHas.bytes | CudHas.bytes_sums
    for (n, form in [768l, 1024l], [CudForm.tiles, CudForm.bytes]) {
        t |> equal(pick_cud_mul(CudAsk(fmt = KqFmt.k4, has = sums, d = 512l, n = n, rows = 200l), CudPicks()).form, form, "sums over 512s of a row of {n}")
    }
    let loose = CudAsk(fmt = KqFmt.q8, has = CudHas.bytes, d = 512l, n = 1152l, rows = 40l)
    t |> equal(pick_cud_mul(loose, CudPicks()).missing, CudHas.loose, "the int8 kernel takes no rows of 1152 values")
    t |> equal(pick_cud_mul(loose, CudPicks(use_bytes = 0l)).missing, CudHas(), "... and is not missed where it is turned off")
    t |> equal(length(cud_missing_words(CudHas.fp4 | CudHas.bytes | CudHas.cores | CudHas.loose)), 4)
    t |> equal(length(cud_missing_words(CudHas())), 0)
}

[test(description = "A shape or a format no kernel serves gets no plan: a driver refuses it at load")]
def test_no_plan(t : T?) {
    for (a in [CudAsk(fmt = KqFmt.q8, d = 512l, n = 300l, rows = 1l, step = true), CudAsk(fmt = KqFmt.q8, d = 512l, n = 288l, rows = 1l),
               CudAsk(fmt = KqFmt.k4, d = 512l, n = 288l, rows = 1l, step = true), CudAsk(fmt = KqFmt.q8, d = 512l, n = 512l),
               CudAsk(fmt = KqFmt.mx4, d = 512l, n = 512l, rows = 1l), CudAsk(fmt = KqFmt.mlx4, d = 512l, n = 512l, rows = 1l)]) {
        t |> equal(pick_cud_mul(a, CudPicks()).form, CudForm.none, "{a}")
    }
}

[test(description = "A file's weights are refused, with no card asked, exactly where a step or a prompt has no plan, by every format and rows of 32 values to 1024")]
def test_refused_with_no_card(t : T?) {
    var served = 0
    for (f in dev_formats()) {
        for (n in range64(1l, 33l)) {
            let step = pick_cud_mul(CudAsk(fmt = f, d = 512l, n = 32l * n, rows = 1l, step = true), CudPicks()).form
            let window = pick_cud_mul(CudAsk(fmt = f, d = 512l, n = 32l * n, rows = 200l), CudPicks()).form
            let planned = step != CudForm.none && window != CudForm.none
            var inscope file = WeightFile(planes <- [FilePlane(norm = true, values = 33l, n = 33l), FilePlane(fmt = f, values = 512l * 32l * n, n = 32l * n)])
            let why = refuse_dev_planes(file, "CUDA", CUD_ROW_UNIT)
            t |> equal(empty(why), planned, "{f}, rows of {32l * n}: '{why}'")
            served += planned ? 1 : 0
        }
    }
    var wanted = 0
    for (f in dev_formats()) {
        wanted += int(1024l / max(kq_group_elems(f), CUD_ROW_UNIT))
    }
    t |> equal(served, wanted, "whole blocks, and whole 64s")
    var inscope loose = WeightFile(planes <- [FilePlane(fmt = KqFmt.q8, values = 288l, n = 288l)])
    t |> equal(refuse_dev_planes(loose, "Vulkan"), "", "a home with no unit of its own takes whole blocks")
    loose.planes[0].fmt = KqFmt.q40
    t |> equal(refuse_dev_planes(loose, "Vulkan"), "no Vulkan kernel multiplies rows of 288 values by q40 weights: they go by whole 256s")
    loose.planes[0].book = true
    t |> equal(refuse_dev_planes(loose, "Vulkan"), "no Vulkan kernel looks rows up in a codebook of q40 weights")
    loose.planes[0].fmt = KqFmt.k4
    t |> equal(refuse_dev_planes(loose, "Vulkan"), "", "a codebook is looked up, not multiplied: rows of 288 are no matter")
    loose.planes[0].scale = 0.5
    t |> equal(refuse_dev_planes(loose, "Vulkan"), "a codebook of k4 weights has a scale of its own beside it")
}

[test(description = "A row wider than the norm kernels keep in shared memory is refused, with its width")]
def test_wide_norm(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        t |> equal(refuse_norm(5120l), "")
        t |> equal(refuse_norm(8192l), "")
        t |> success(refuse_norm(8193l) |> find("8193") >= 0)
    } else {
        t->skip("a build with no CUDA")
    }
}

[test(description = "Planes of one format lie side by side, each on a 16-byte line and none over another, and a slab is cut only between planes")]
def test_plane_places(t : T?) {
    var sizes : array<tuple<fmt : KqFmt; d : int64; n : int64>>
    for (d in [3l, 100l, 64l]) {
        sizes |> push_from([for (f in dev_formats()); (fmt = f, d = d, n = 512l)])
    }
    for (most in [~0ul, 65536ul, 1ul]) {
        let lay <- lay_dev_planes(sizes, most)
        var inscope spans : array<tuple<at : uint64; bytes : uint64>>
        spans |> reserve(length(lay.planes) * 2)
        for (p in lay.planes) {
            let bytes = dev_rows_bytes(p.fmt, p.n, p.d)
            spans |> push((at = p.quants, bytes = uint64(bytes.q)))
            spans |> push((at = p.scales, bytes = uint64(bytes.s)))
            let start = lay.slabs[p.slab]
            let end = start + slab_bytes(lay, p.slab)
            t |> success(start % 256ul == 0ul && p.quants >= start && p.quants + uint64(bytes.q) <= end && p.scales >= start && p.scales + uint64(bytes.s) <= end,
                "slabs of {int64(most)}: a plane of {p.fmt} is all in slab {p.slab}")
        }
        sort(spans) <| cmp_by(_.at)
        var end = 0ul
        for (s in spans) {
            t |> success(s.at % 16ul == 0ul && s.at >= end, "{int64(s.bytes)} bytes at {int64(s.at)}, the ones ahead end at {int64(end)}")
            end = s.at + s.bytes
        }
        t |> success(lay.bytes >= end)
        t |> equal(length(lay.slabs) == 1, most == ~0ul)
        if (most == 1ul) {
            t |> equal(length(lay.slabs), length(sizes), "a plane too big for a slab has one of its own")
        }
        continue if (most != ~0ul)
        var inscope q <- [for (p in lay.planes); int64(p.quants); where p.fmt == KqFmt.q8]
        t |> equal(q, [0l, 4096l, 57344l])                      // 48 blocks, then 1600: whole 128s of 32 bytes each
    }
}

[test(description = "Every format's planes multiply a step's rows and a window's on a card, each way the picker names, to the CPU's sums", timeout = 240)]
def test_cud_formats(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        if (cud_init()) {
            run_cud_formats(t)
            return
        }
    }
    t->skip("no CUDA card")
}

[test(description = "Rows of 1152 and of 320 values, which end inside 256, multiply as the CPU does on a card, a step's and a prompt's; the sums of 1152 are cut too", timeout = 240)]
def test_cud_loose_rows(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        if (cud_init()) {
            run_cud_loose_rows(t)
            return
        }
    }
    t->skip("no CUDA card")
}

[test(description = "A feed-forward block of the shared launches keeps to the CPU's floats, over the formats that read x in different forms", timeout = 240)]
def test_cud_blocks(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        if (cud_init()) {
            run_cud_blocks(t)
            return
        }
    }
    t->skip("no CUDA card")
}

[test(description = "A format or a row no kernel serves is refused by name")]
def test_cud_refusals(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        if (cud_init()) {
            run_cud_refusals(t)
            return
        }
    }
    t->skip("no CUDA card")
}

[test(description = "A model's load races the card's picks where none is on record or another compiler's or card's are, and leaves those of this compiler and of none named", timeout = 60)]
def test_cud_raced_picks(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        if (cud_init()) {
            run_cud_raced_picks(t)
            return
        }
    }
    t->skip("no CUDA card")
}

[test(description = "What a load raced goes into the box's file, and the next process on that card reads it there and races nothing", timeout = 60)]
def test_cud_races_kept(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        if (cud_init()) {
            run_cud_races_kept(t)
            return
        }
    }
    t->skip("no CUDA card")
}

[test(description = "The first multiply of a format in a process races how its own short windows split, a later kit goes by that, and a card with no room for the race goes by Q8_0's", timeout = 60)]
def test_cud_split_races(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        if (cud_init()) {
            run_cud_split_races(t)
            return
        }
    }
    t->skip("no CUDA card")
}
