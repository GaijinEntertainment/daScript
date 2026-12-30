options gen2
options persistent_heap
options _dasllama_internal = true

require dastest/testing_boost public
require _cpu_planes
require dasllama/dasllama_common
require dasllama/dasllama_cpu_mul
require dasllama/dasllama_cpu_routed
require dasllama/dasllama_kqformat
require dasllama/dasllama_math_gen      // kq_tileform_of, amx_bf16_tile_tokens
require dasllama/dasllama_moe
require dasllama/dasllama_par   // get_disp_count
require math
require strings

// Rows through a layer's routed experts, held to the same rows an expert at a time through the plain multiply. How many rounds of the
// job threads they take is asked where the picked kernels take a list of experts, and skipped on the portable ones.

let private DIM = 256l
let private HIDDEN = 256l
let private EXPERTS = 12l
let private PICKED = 3l
let private MOST = 150l         // of the rows an expert gets, some come to more than one thread's 32
let private FEW = 15l
let private TILE_BAR = 1.0e-2

def private at(a : array<float>; i : int64 = 0l) : float const? => unsafe(addr<float const?>(a[i]))
def private to(var a : array<float>; i : int64 = 0l) : float? => unsafe(addr(a[i]))

struct private Made {
    gate : CpuMade
    up : CpuMade
    down : CpuMade
    router : array<float>
    gate_scales : array<float>
    up_scales : array<float>
    down_scales : array<float>
    e : CpuExperts = CpuExperts()
}

def private made(box : CpuBox; fg, fu, fd : KqFmt; scaled : bool) : Made {
    var m = Made(gate <- cpu_made(box, fg, EXPERTS * HIDDEN, DIM), up <- cpu_made(box, fu, EXPERTS * HIDDEN, DIM),
        down <- cpu_made(box, fd, EXPERTS * DIM, HIDDEN), router <- make_rows(EXPERTS, DIM, 77u))
    for (i in range64(DIM)) {
        m.router[i] += 0.1          // the first expert gets more rows than the rest
    }
    m.e = CpuExperts(experts = EXPERTS, picked = PICKED, router = at(m.router), gate = m.gate.w, up = m.up.w, down = m.down.w)
    if (scaled) {
        m.gate_scales <- [for (i in range64(EXPERTS)); 0.5 + 0.125 * float(i)]
        m.up_scales <- [for (i in range64(EXPERTS)); 2.0 - 0.125 * float(i)]
        m.down_scales <- [for (i in range64(EXPERTS)); 1.0 + 0.25 * float(i)]
        m.e.gate_scales = at(m.gate_scales)
        m.e.up_scales = at(m.up_scales)
        m.e.down_scales = at(m.down_scales)
    }
    return <- m
}

//! one row's answer an expert at a time
def private plain_row(e : CpuExperts; x : array<float>; r : int64; var y : array<float>; var took : array<int64>) {
    var logits, weights, mid : array<float>
    var picks : array<int64>
    logits |> resize(e.experts)
    weights |> resize(e.picked)
    picks |> resize(e.picked)
    mid |> resize(2l * HIDDEN)
    mid |> nan_fill()
    matmul(to(logits), e.router, at(x, r * DIM), DIM, e.experts)
    moe_select_core(MoeGate.softmax, e.experts, e.picked, true, 1.0, to(logits), unsafe(addr(picks[0])), to(weights), 0l)
    var inscope fed <- cpu_rows(DIM, 1l, [e.gate, e.up])
    var inscope hidden <- cpu_rows(HIDDEN, 1l, [e.down])
    var row : array<float>
    row |> resize(DIM)
    row |> nan_fill()
    feed_rows(fed, at(x, r * DIM), 1l)
    for (p, w in picks, weights) {
        cpu_mul(cpu_plane_part(e.gate, p * HIDDEN, HIDDEN), fed, to(mid))
        cpu_mul(cpu_plane_part(e.up, p * HIDDEN, HIDDEN), fed, to(mid, HIDDEN))
        if (e.gate_scales != null) {
            scale_inplace(to(mid), unsafe(e.gate_scales[p]), HIDDEN)
            scale_inplace(to(mid, HIDDEN), unsafe(e.up_scales[p]), HIDDEN)
        }
        gate_batch(to(mid), at(mid, HIDDEN), e.act, HIDDEN, 1l)
        feed_rows(hidden, at(mid), 1l)
        cpu_mul(cpu_plane_part(e.down, p * DIM, DIM), hidden, to(row))
        if (e.down_scales != null) {
            scale_inplace(to(row), unsafe(e.down_scales[p]), DIM)
        }
        axpy(to(y, r * DIM), at(row), w, DIM)
        took[p]++
    }
}

def private routed(e : CpuExperts; x : array<float>; from, rows : int64; var room : CpuRoutedRoom; var fed : CpuRows; var y : array<float>) {
    feed_rows(fed, at(x, from * DIM), rows)
    route_rows(e, at(x, from * DIM), rows, room)
    routed_ffn(e, cpu_acts(fed, e.gate.fmt), cpu_acts(fed, e.up.fmt), room, to(y, from * DIM))
}

let private KINDS_GATE = [KqFmt.k4, KqFmt.iq2xxs, KqFmt.q8, KqFmt.nv4, KqFmt.k4, KqFmt.q51]
let private KINDS_UP = [KqFmt.k4, KqFmt.iq2xxs, KqFmt.q8, KqFmt.nv4, KqFmt.q8, KqFmt.k6]
let private KINDS_DOWN = [KqFmt.k6, KqFmt.iq2xs, KqFmt.q8, KqFmt.nv4, KqFmt.q51, KqFmt.k4]

//! made-up experts of each trio of formats and `rows` rows for them: `x`, and in `want` what each gives an expert at a time; `took` = the rows an expert got
def private each_kind(rows : int64; blk : block<(m : Made; x, want : array<float>; took : array<int64>; what : string) : void>) {
    with_cpu_box() $(box) {
        for (fg, fu, fd in KINDS_GATE, KINDS_UP, KINDS_DOWN) {
            let m <- made(box, fg, fu, fd, fg == KqFmt.nv4)
            var inscope x <- make_rows(rows, DIM, 5u)
            var inscope want : array<float>
            var inscope took : array<int64>
            want |> resize(rows * DIM)
            took |> resize(EXPERTS)
            for (r in range64(rows)) {
                plain_row(m.e, x, r, want, took)
            }
            for (threads in [true, false]) {
                with_threads(threads) {
                    invoke(blk, m, x, want, took, "{fg}, {fu}, {fd}, threads {threads}")
                }
            }
        }
    }
}

//! on this box a tile of half floats sums an expert's rows where it has many, and rounds as one row by itself does not
def private in_a_tile(e : CpuExperts; most : int64) : bool {
    return false if (most < amx_bf16_tile_tokens())
    for (p in [e.gate, e.up, e.down]) {
        let id = kq_desc(p.fmt).schema_id
        return true if (id >= 0 && kq_tileform_of(id) > 0)
    }
    return false
}

[test(description = "many rows through their experts at once give bit for bit what each gives an expert at a time, or within a hundredth where a tile of half floats sums them, whatever the experts' formats, with a factor an expert and without, on the job threads and off them")]
def test_cpu_routed_rows(t : T?) {
    each_kind(MOST) $(m; x; want; took; what) {
        var most = 0l
        for (n in took) {
            most = max(most, n)
        }
        t |> success(most > 32l && most < MOST, "{what}: an expert has {most} of {MOST} rows, more than one part of the work takes")
        var inscope room <- cpu_routed_room([m.e], MOST)
        var inscope fed <- cpu_rows(DIM, MOST, [m.e.gate, m.e.up])
        var inscope got : array<float>
        got |> resize(MOST * DIM)
        got |> nan_fill()
        routed(m.e, x, 0l, MOST, room, fed, got)
        if (in_a_tile(m.e, most)) {
            near(t, got, want, DIM, TILE_BAR, "{what}, {MOST} rows")
        } else {
            same(t, got, want, "{what}, {MOST} rows")
        }
    }
}

[test(description = "one row through its experts, and a few at once, give bit for bit what each gives an expert at a time, whatever the experts' formats, on the job threads and off them")]
def test_cpu_routed_few(t : T?) {
    each_kind(FEW) $(m; x; want; _took; what) {
        for (rows in [1l, 5l]) {
            var inscope room <- cpu_routed_room([m.e], rows)
            var inscope fed <- cpu_rows(DIM, rows, [m.e.gate, m.e.up])
            var inscope got : array<float>
            got |> resize(FEW * DIM)
            got |> nan_fill()
            for (from in range64(FEW / rows)) {
                routed(m.e, x, from * rows, rows, room, fed, got)
            }
            same(t, got, want, "{what}, {rows} rows at a time")
        }
    }
}

[test(description = "a few rows go through their experts in no more rounds of the job threads than there are experts, whatever the experts' formats, where the box's kernels take a list of them")]
def test_cpu_routed_rounds(t : T?) {
    each_kind(FEW) $(m; x; _want; _took; what) {
        if (!kernel_backend_has_kq_groupn() || !kernel_backend_has_kq_batch_groupn()) {
            t |> skip("the picked kernels take no list of experts")
            return
        }
        for (rows in [1l, 5l]) {
            var inscope room <- cpu_routed_room([m.e], rows)
            var inscope fed <- cpu_rows(DIM, rows, [m.e.gate, m.e.up])
            var inscope got : array<float>
            got |> resize(FEW * DIM)
            for (from in range64(FEW / rows)) {
                let before = get_disp_count() + get_disp_inline()
                routed(m.e, x, from * rows, rows, room, fed, got)
                let rounds = get_disp_count() + get_disp_inline() - before
                t |> success(rounds <= EXPERTS, "{what}, {rows} rows: {rounds} rounds")
            }
        }
    }
}

[test(description = "an expert whose rows end inside a group that a box's kernels read together is refused, and a stack in Q8_0 is told as one without a kernel for many rows of many experts, a Q5_1 one not")]
def test_cpu_routed_refusals(t : T?) {
    with_cpu_box() $(box) {
        var wide = box
        wide.mr[int(KqFmt.k4)] = 8l
        t |> equal(cpu_experts_refused(wide, KqFmt.k4, 512l), "")
        t |> success(find(cpu_experts_refused(wide, KqFmt.k4, 508l), "508 rows in k4") >= 0, cpu_experts_refused(wide, KqFmt.k4, 508l))
        let q8 <- made(box, KqFmt.q51, KqFmt.q51, KqFmt.q8, false)
        t |> success(cpu_experts_slow(q8.e.down) && !cpu_experts_slow(q8.e.gate))
    }
}
