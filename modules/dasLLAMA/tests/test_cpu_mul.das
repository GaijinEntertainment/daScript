options gen2
options persistent_heap
options stack = 524288
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_core   // with_dasllama_jobque
require dasllama/dasllama_cpu_mul
require dasllama/dasllama_kqformat
require dasllama/dasllama_lever   // with_put_back
require _cpu_planes
require _cpu_image_cells
require daslib/fio
require daslib/json_boost
require daslib/tune   // tune_sidecar_merge
require math

// A CPU driver's planes and multiply over random blocks of every format, on the kernels this box picks and on the plain ones. No model.

let private N = 1024l
let private FAR = 0.03                  //!< a sum's largest error over the size of its terms: what x loses in 8 bits, the 2-bit formats' the most

//! runs `blk` on the kernels this box picks, then on the plain ones; no job threads yet
def private each_kernels(blk : block<(box : CpuBox; what : string) : void>) {
    let seat = kernel_backend_seat()
    invoke(blk, cpu_box(), "this box's kernels")
    pin_kernel_backend("portable")
    invoke(blk, cpu_box(), "the plain kernels")
    restore_kernel_backend(seat)
}

def private each_box(blk : block<(box : CpuBox; what : string) : void>) {
    with_dasllama_jobque() {
        each_kernels(blk)
    }
}

def private times(p : CpuPlane; var x : CpuRows; values : array<float>; rows : int64) : array<float> {
    var y : array<float>
    y |> resize(rows * p.d)
    unsafe {
        feed_rows(x, addr<float const?>(values[0]), rows)
        cpu_mul(p, x, addr(y[0]))
    }
    return <- y
}

//! the sums of `c`'s plane and `rows` rows are those of the file's own weights. The control: against the row beside they are not, the next one
//! of the weights for a single row, else of x
def private sums_hold(t : T?; c : CpuMade; var x : CpuRows; rows : int64; what : string) {
    let d = c.w.d
    var inscope values <- make_rows(rows, N, uint(rows))
    var inscope y <- times(c.w, x, values, rows)
    let far = worst(c.file.w, d, N, values, rows, d, unsafe(addr<float const?>(y[0])))
    t |> success(far < FAR, "{what}: {c.w.fmt}, {d} by {N} times {rows} rows is out by {far}")
    let one = rows == 1l
    let beside = worst(c.file.w, one ? d - 1l : d, N, values, 1l, d, unsafe(addr<float const?>(y[one ? 1l : d])))
    t |> success(beside > 10.0 * FAR && beside < INFINITE_DIFF, "{what}, the control: {c.w.fmt}, {rows} rows, against the row beside is out by {beside}")
}

[test(description = "every format's plane times a step's row, a few rows and a window's gives the sums of the file's own weights, and not those of the row beside")]
def test_cpu_mul_formats(t : T?) {
    each_box() $(box, what) {
        for (f in cpu_formats()) {
            for (d in [64l, 77l]) {
                let c <- cpu_made(box, f, d, N)
                var x <- cpu_rows(N, 37l, [c.w])
                for (rows in [1l, 3l, 37l]) {
                    sums_hold(t, c, x, rows, what)
                }
            }
        }
    }
}

[test(description = "a plane baked a run of rows at a time on the job threads holds the bytes of one repacked whole, for every format, its last rows short of a group")]
def test_cpu_plane_runs(t : T?) {
    let D = 301l
    each_kernels() $(box, what) {
        var whole : array<CpuMade>
        for (f in cpu_formats()) {
            var one <- cpu_made(box, f, D, N)
            whole |> emplace(one)
        }
        with_dasllama_jobque() {
            for (one in whole) {
                let c <- cpu_made(box, one.w.fmt, D, N)
                same(t, c.quants, one.quants, "{what}: {one.w.fmt} quants")
                same(t, c.scales, one.scales, "{what}: {one.w.fmt} scales")
            }
        }
    }
}

[test(description = "a token's row read back from a plane is the file's, times the tensor's own scale, wherever it lies in a group of rows")]
def test_cpu_plane_row(t : T?) {
    let D = 77l
    each_box() $(box, what) {
        for (f in cpu_formats()) {
            let c <- cpu_made(box, f, D, N, 0.5)
            for (r in [0l, 5l, 63l, 64l, 76l]) {
                var inscope row : array<float>
                row |> resize(N)
                cpu_plane_row(c.w, r, unsafe(addr(row[0])))
                var off, off_beside = 0
                for (i in range64(N)) {
                    off += row[i] == c.file.w[r * N + i] * 0.5 ? 0 : 1
                    off_beside += row[i] == c.file.w[(r == 76l ? 75l : r + 1l) * N + i] * 0.5 ? 0 : 1
                }
                t |> equal(off, 0, "{what}: {f}, row {r}")
                t |> success(int64(off_beside) > N / 8l, "the control: {f}, {off_beside} of {N} values are not those of the row beside {r}")
            }
            var inscope toks <- [for (i in range64(300l)); (i * 37l) % D]
            var inscope many, one : array<float>
            many |> resize(long_length(toks) * N)
            one |> resize(N)
            unsafe {
                cpu_plane_rows(c.w, addr<int64 const?>(toks[0]), long_length(toks), addr(many[0]))
                var off = 0
                for (tok, r in toks, count()) {
                    cpu_plane_row(c.w, tok, addr(one[0]))
                    off += memcmp(addr(one[0]), addr(many[int64(r) * N]), N * 4l) == 0 ? 0 : 1
                }
                t |> equal(off, 0, "{what}: {f}, rows read side by side")
            }
        }
    }
}

def private count_of(bytes : array<uint8>) : int64 {
    var n = 0l
    for (x in bytes) {
        n += x != 0u8 ? 1l : 0l
    }
    return n
}

[test(description = "a copy and a fill split over the job threads reach every byte asked for and none past them")]
def test_wide_copies(t : T?) {
    with_dasllama_jobque() {
        for (bytes in [77l, 5l << 20l, (4l << 20l) + 13l]) {
            var inscope from, to : array<uint8>
            from |> reserve_resize(bytes + 1l)
            to |> reserve_resize(bytes + 1l)
            for (x, i in from, count()) {
                x = uint8(i % 251 + 1)
            }
            unsafe {
                par_memcpy(addr(to[0]), addr(from[0]), bytes)
                t |> success(memcmp(addr(to[0]), addr(from[0]), bytes) == 0 && to[bytes] == 0u8, "{bytes} bytes copied")
                par_zero(addr(from[0]), bytes)
                let left = count_of(from)
                t |> success(left == 1l && from[bytes] != 0u8, "{bytes} bytes zeroed, {left} bytes left")
            }
        }
    }
}

def private fed_fine(t : T?; c : CpuMade; var x : CpuRows; values : array<float>; what : string) {
    for (threads in [false, true]) {
        with_threads(threads) {
            var inscope y <- times(c.w, x, values, 40l)
            let far = worst(c.file.w, c.w.d, N, values, 40l, c.w.d, unsafe(addr<float const?>(y[0])))
            t |> success(far < FAR, "{what}: {c.w.fmt} is out by {far}")
            let beside = worst(c.file.w, c.w.d, N, values, 39l, c.w.d, unsafe(addr<float const?>(y[c.w.d])))
            t |> success(beside > 10.0 * FAR && beside < INFINITE_DIFF, "the control: {c.w.fmt} against the row beside is out by {beside}")
        }
    }
}

[test(description = "rows fed once serve planes of both forms, a tensor's own scale is in its sums, on the job threads and off them, and more rows than there is room for are refused")]
def test_cpu_rows(t : T?) {
    each_box() $(box, what) {
        let small <- cpu_made(box, KqFmt.q8, 32l, N)
        var wide <- cpu_made(box, KqFmt.k4, 32l, N, 0.25)
        var x <- cpu_rows(N, 40l, [small.w, wide.w])
        var inscope values <- make_rows(41l, N, 3u)
        for (v in wide.file.w) {
            v *= 0.25
        }
        fed_fine(t, small, x, values, what)
        fed_fine(t, wide, x, values, what)
        panics(t, "41 rows into room for 40") {
            feed_rows(x, unsafe(addr<float const?>(values[0])), 41l)
        }
        let only <- cpu_rows(N, 1l, [small.w])
        t |> equal([length(only.q8), length(only.k8)], [int(N), 0], "no room for a form no plane reads")
    }
}

[test(description = "a baked CPU image holds every plane in the order this box's kernels read, whatever part of the file it came from and floats among them; another order is another image, and a plane no CPU kernel multiplies is refused")]
def test_cpu_image(t : T?) {
    cpu_image_round(t)
}

[test(description = "a plane and a norm an image makes whole, more than is read at once, stand in a CPU image as those a file has whole, and a plane that stays in floats stands there as the file has it")]
def test_cpu_image_made_whole(t : T?) {
    cpu_image_made_whole(t)
}

[test(description = "where a box has slow cores a step runs without them and a prompt's window wakes them again")]
def test_cpu_pass(t : T?) {
    let was = get_phase_decode_workers()
    with_dasllama_jobque() {
        let all = get_dispatch_lanes()
        if (all < 3 || get_dispatch_worker_limit_() > 0) {
            t->skip("two lanes, or a limit of the program's own")
        } else {
            set_phase_decode_workers(1)
            cpu_pass(1l)
            let step = get_dispatch_lanes()
            cpu_pass(32l)
            t |> success(step < all, "{step} lanes in a step, of {all}")
            t |> equal(get_dispatch_lanes(), all, "a window's lanes")
        }
    }
    set_phase_decode_workers(was)
}

[test(description = "a box whose settings keep a scale in four bytes lays planes out so, another image than the two-byte one, and its sums are those of the file's own weights")]
def test_cpu_scale_width(t : T?) {
    let had = get_wscale_f16()
    let seat = kernel_backend_seat()
    with_put_back($ {
        set_wscale_f16(had)
        restore_kernel_backend(seat)
    }) {
        with_dasllama_jobque() {
            var stamps : array<uint64>
            for (halves in [true, false]) {
                set_wscale_f16(halves)
                let box = cpu_box()
                t |> equal(box.halves, halves && kernel_backend_has_wscale16())
                stamps |> push(layout_stamp(box))
                let c <- cpu_made(box, KqFmt.q8, 77l, N)
                var x <- cpu_rows(N, 37l, [c.w])
                for (rows in [1l, 37l]) {
                    sums_hold(t, c, x, rows, "a scale in {box.halves ? 2 : 4} bytes")
                }
            }
            t |> equal(stamps[0] != stamps[1], kernel_backend_has_wscale16(), "{stamps}")
        }
    }
}

[test(description = "a driver's pick of the kernels goes by the box's file: one that keeps a scale in four bytes is a box of four-byte scales")]
def test_cpu_box_profiled(t : T?) {
    let had = get_wscale_f16()
    let seat = kernel_backend_seat()
    with_put_back($ {
        set_tune_manifest_runtime_path("")
        set_wscale_f16(had)
        restore_kernel_backend(seat)
    }) {
        set_tune_manifest_runtime_path(path_join(test_temp_dir(), "box.tune.json"))
        let none : table<string; string>
        t |> success(tune_sidecar_merge(none, JV((wscale_f16 = 0))), "the box's file is written")
        set_wscale_f16(true)
        let box = profiled_cpu_box()
        t |> success(!box.halves && !get_wscale_f16(), "two-byte scales: the box {box.halves}, the switch {get_wscale_f16()}")
    }
}

[test(description = "the plain kernels say they are slow and lay planes out another way than the generated ones, and formats with no kernel are not in the list")]
def test_cpu_box(t : T?) {
    var stamps : array<uint64>
    each_box() $(box, what) {
        stamps |> push(layout_stamp(box))
        t |> equal(empty(box.slow), active_kernel_backend() != "portable", "{what}: '{box.slow}'")
        t |> equal(layout_stamp(box), layout_stamp(cpu_box()), "the same box again")
    }
    t |> equal(stamps[0] != stamps[1], jit_enabled(), "{stamps}")
    for (f in cpu_formats()) {
        t |> success(f != KqFmt.mx4 && f != KqFmt.mlx4 && f != KqFmt.mlx8b)
    }
}
