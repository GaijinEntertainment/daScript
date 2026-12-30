options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_cpu_routed shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_common   // FfnAct, gate_batch, the box profile's thresholds
require dasllama/dasllama_cpu_mul public
require dasllama/dasllama_math
require dasllama/dasllama_moe   // moe_select_core
require dasllama/dasllama_par
require daslib/math_boost   // round_up
require math

//! Rows through a layer's routed experts on the CPU: each row goes through the few experts its router scores highest, and what they
//! make is summed by weight. The rows of one expert are multiplied together, and all experts of a pass in one round of the job threads.
//!
//!     let e = CpuExperts(experts = 256l, picked = 8l, router = router, gate = gate, up = up, down = down)     // at load, a layer
//!     var room <- cpu_routed_room([e], most_rows)
//!     route_rows(e, x, rows, room)                    // a step: the rows as floats, `gate.n` a row
//!     feed_rows(fed, x, rows)                         // ... and in the form the planes read
//!     routed_ffn(e, cpu_acts(fed, e.gate.fmt), cpu_acts(fed, e.up.fmt), room, y)

//! a layer's experts: `gate`, `up` and `down` have the rows of one after another's
struct CpuExperts {
    experts : int64
    picked : int64                              //!< experts a row goes through
    @do_not_delete router : float const?        //!< a row of floats an expert
    gate : CpuPlane
    up : CpuPlane
    down : CpuPlane
    @do_not_delete gate_scales : float const?   //!< a factor an expert over what its rows make; null = none has one
    @do_not_delete up_scales : float const?
    @do_not_delete down_scales : float const?
    act : FfnAct = FfnAct.silu
}

//! some rows of one expert's
struct private ExpertRun {
    expert : int64
    first : int64                               //!< of its rows' places in expert order
    rows : int64
}

//! what a pass works in: `most` rows' picks, and the rows of each pick
struct CpuRoutedRoom {
    most : int64
    rows : int64                                //!< routed last
    @exact_size logits : array<float>
    @exact_size picks : array<int64>            //!< a row's experts, best first, and what each weighs
    @exact_size weights : array<float>
    @exact_size pick_at : array<int64>          //!< expert order: the pick at each place there
    @exact_size place : array<int64>            //!< ... and a pick's place there
    @exact_size counts : array<int64>           //!< an expert's rows
    @exact_size next_place : array<int64>
    order : array<int2>
    @exact_size runs : array<ExpertRun>         //!< `runs_n` of them stand
    runs_n : int64
    @exact_size regions : array<int64>          //!< the runs as the kernels take them
    gathered : CpuRows
    hidden : CpuRows
    @exact_size gate_up : array<float>
    @exact_size made : array<float>
}

//! why experts of `rows` rows each do not serve in format `f` on this box; "" = they do
def cpu_experts_refused(box : CpuBox; f : KqFmt; rows : int64) : string {
    let mr = max(box.mr[int(f)], 1l)
    return rows % mr == 0l ? "" : "an expert's {rows} rows in {f} are no whole groups of the {mr} this box's kernels read together"
}

let private RUN_ROWS = 32l                      //! the most rows of one expert that one thread's part of the work may have

def cpu_routed_room(layers : array<CpuExperts>; most : int64) : CpuRoutedRoom {
    var room = CpuRoutedRoom(most = most)
    var experts, picked, hidden, dim = 0l
    var inscope pairs, downs : array<CpuPlane>
    pairs |> reserve(2 * length(layers))
    downs |> reserve(length(layers))
    for (e in layers) {
        experts = max(experts, e.experts)
        picked = max(picked, e.picked)
        hidden = max(hidden, e.down.n)
        dim = max(dim, e.gate.n)
        pairs |> push_from([e.gate, e.up])
        downs |> push(e.down)
    }
    let picks = picked * most
    room.logits |> reserve_resize(most * experts)
    room.picks |> reserve_resize(picks)
    room.weights |> reserve_resize(picks)
    room.pick_at |> reserve_resize(picks)
    room.place |> reserve_resize(picks)
    room.counts |> reserve_resize(experts)
    room.next_place |> reserve_resize(experts)
    room.order |> reserve(experts)
    let runs = experts + picks / RUN_ROWS + 1l
    room.runs |> reserve_resize(runs)
    room.regions |> reserve_resize(max(3l * runs, 2l * picks))
    room.gathered <- cpu_rows(dim, picks, pairs)
    room.hidden <- cpu_rows(hidden, picks, downs)
    room.gate_up |> reserve(2l * picks * hidden)
    room.gate_up |> resize_no_init(2l * picks * hidden)
    room.made |> reserve(picks * dim)
    room.made |> resize_no_init(picks * dim)
    return <- room
}

//! the picks in expert order, and the runs of them the threads take, the experts with most rows first
[arch(at="../ARCHITECTURE_RUNTIME_JOBQUE.md#moe-region-split")]
def private sort_picks(experts, picks : int64; var room : CpuRoutedRoom) {
    for (e in range64(experts)) {
        room.counts[e] = 0l
    }
    for (p in range64(picks)) {
        room.counts[room.picks[p]]++
    }
    room.order |> clear()
    var next = 0l
    for (e in range64(experts)) {
        let n = room.counts[e]
        room.next_place[e] = next
        next += n
        if (n > 0l) {
            room.order |> push(int2(int(e), int(n)))
        }
    }
    for (p in range64(picks)) {
        let at = room.next_place[room.picks[p]]++
        room.place[p] = at
        room.pick_at[at] = p
    }
    lpt_order(room.order)
    room.runs_n = 0l
    for (o in room.order) {
        let rows = int64(o.y)
        let first = room.next_place[o.x] - rows
        for (from in range64((rows + RUN_ROWS - 1l) / RUN_ROWS)) {
            room.runs[room.runs_n++] = ExpertRun(expert = int64(o.x), first = first + from * RUN_ROWS, rows = min(RUN_ROWS, rows - from * RUN_ROWS))
        }
    }
}

//! each of `rows` rows at `x` to the experts it goes through, and the rows of each expert side by side
def route_rows(e : CpuExperts; x : float const?; rows : int64; var room : CpuRoutedRoom) {
    verify(rows >= 1l && rows <= room.most, "dasLLAMA: more rows than there is room for")
    room.rows = rows
    unsafe {
        var logits = addr(room.logits[0])
        var picks = addr(room.picks[0])
        var weights = addr(room.weights[0])
        if (rows == 1l) {
            matmul(logits, e.router, x, e.gate.n, e.experts)
        } else {
            matmul_batch_rows(logits, e.router, x, e.gate.n, e.experts, rows)       // a row's bits are what it gets alone: a tie parts the same way
        }
        let experts = e.experts
        let picked = e.picked
        maybe_parallel_for(rows > 1l, 0, int(rows), get_dispatch_lanes()) $(r0, r1) {
            unsafe {
                for (r in range64(int64(r0), int64(r1))) {
                    moe_select_core(MoeGate.softmax, experts, picked, true, 1.0, logits + r * experts, picks, weights, r * picked)
                }
            }
        }
    }
    if (rows == 1l) {
        for (j in range64(e.picked)) {
            room.place[j] = j
            room.runs[j] = ExpertRun(expert = room.picks[j], first = j, rows = 1l)
        }
        room.runs_n = e.picked
    } else {
        sort_picks(e.experts, rows * e.picked, room)
    }
}

//! the row of each pick, in expert order, out of the rows at `a`
def private gather(var room : CpuRoutedRoom; a : ChainActs; picked : int64; superblock : bool) : ChainActs {
    let n = room.gathered.n
    let scales = n / (superblock ? KQ_SB_ELEMS : KQ_B32_ELEMS)
    let picks = room.rows * picked
    unsafe {
        var q = superblock ? addr(room.gathered.k8[0]) : addr(room.gathered.q8[0])
        var s = superblock ? addr(room.gathered.k8_scales[0]) : addr(room.gathered.q8_scales[0])
        var sums = superblock ? addr(room.gathered.k8_sums[0]) : null
        let pick_at = addr<int64 const?>(room.pick_at[0])
        let xq = a.xq
        let xs = a.xs
        let xbs = a.xbs
        maybe_parallel_for(picks * n >= g_requant_par_threshold, 0, int(picks), get_dispatch_lanes()) $(p0, p1) {
            unsafe {
                for (p in range64(int64(p0), int64(p1))) {
                    let r = pick_at[p] / picked
                    memcpy(q + p * n, xq + r * n, n)
                    copy_floats(s + p * scales, xs + r * scales, scales)
                    if (sums != null) {
                        memcpy(sums + p * n / KQ_SUM_ELEMS, xbs + r * n / KQ_SUM_ELEMS, n / KQ_SUM_ELEMS * 4l)
                    }
                }
            }
        }
        return ChainActs(xq = q, xs = s, xbs = sums)
    }
}

//! the kernels take a list of runs for one round of the job threads
def private lists_runs(p : CpuPlane; one_row : bool) : bool =>
    kq_sb(p.fmt) ? p.packed && (one_row ? kernel_backend_has_kq_groupn() : kernel_backend_has_kq_batch_groupn()) : p.fmt != KqFmt.q8 || one_row

//! the rows at `a` from row `at` on
def private acts_at(a : ChainActs; f : KqFmt; n, at : int64) : ChainActs {
    unsafe {
        return (kq_sb(f) ? ChainActs(xq = a.xq + at * n, xs = a.xs + at * n / KQ_SB_ELEMS, xbs = a.xbs + at * n / KQ_SUM_ELEMS)
            : ChainActs(xq = a.xq + at * n, xs = a.xs + at * n / KQ_B32_ELEMS))
    }
}

def private mul_list(p : CpuPlane; a : ChainActs; one_row : bool; regions : int64 const?; n, d : int64; var y : float?) {
    unsafe {
        if (kq_sb(p.fmt)) {
            let kernel = kq_schema_id(p.fmt)
            if (one_row) {
                invoke(g_mm_kq_groupn, kernel, y, p.quants, p.scales, regions, n, a.xq, a.xs, a.xbs, p.n, d)
            } else {
                invoke(g_mm_kq_batch_groupn, kernel, y, p.quants, p.scales, regions, n, a.xq, a.xs, a.xbs, p.n, d)
            }
        } elif (p.fmt != KqFmt.q8) {
            let kernels & = unsafe(g_b32[int(p.fmt)])
            invoke(one_row ? kernels.groupn : kernels.batch_groupn, y, p.quants, p.scales, regions, n, a.xq, a.xs, p.n, d)
        } elif (p.halves) {
            invoke(g_mm_q8q8_groupn_s16, y, reinterpret<int8 const?>(p.quants), reinterpret<uint16 const?>(p.scales), regions, n, a.xq, a.xs, null, null, p.n, d)
        } else {
            invoke(g_mm_q8q8_groupn, y, reinterpret<int8 const?>(p.quants), reinterpret<float const?>(p.scales), regions, n, a.xq, a.xs, null, null, p.n, d)
        }
    }
}

//! plane `p` has every expert's rows, and each run's rows are multiplied by its expert's: into their places in `y`, `p.d / experts` floats
//! a row. With `one_row` every run is one, and all of them read the first at `a` unless `apart`
[arch(at="../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-site-scale")]
def private mul_runs(p : CpuPlane; experts : int64; scales : float const?; a : ChainActs; one_row, apart : bool; var room : CpuRoutedRoom; var y : float?) {
    let d = p.d / experts
    if (lists_runs(p, one_row)) {
        var i = 0l
        for (n in range64(room.runs_n)) {
            let run = room.runs[n]
            room.regions[i++] = run.expert * d * p.n
            room.regions[i++] = one_row && !apart ? 0l : one_row ? run.first * p.n : run.first
            if (!one_row) {
                room.regions[i++] = run.rows
            }
        }
        mul_list(p, a, one_row, unsafe(addr<int64 const?>(room.regions[0])), room.runs_n, d, y)
    } elif (lists_runs(p, true)) {          // every row by itself, all in one round
        var picks = 0l
        for (n in range64(room.runs_n)) {
            let run = room.runs[n]
            for (at in range64(run.first, run.first + run.rows)) {
                room.regions[2l * at] = run.expert * d * p.n
                room.regions[2l * at + 1l] = at * p.n
            }
            picks += run.rows
        }
        mul_list(p, a, true, unsafe(addr<int64 const?>(room.regions[0])), picks, d, y)
    } else {
        for (n in range64(room.runs_n)) {
            let run = room.runs[n]
            let rows = acts_at(a, p.fmt, p.n, one_row && !apart ? 0l : run.first)
            cpu_mul(cpu_plane_part(p, run.expert * d, d), rows, run.rows, unsafe(y + run.first * d))
        }
    }
    if (scales != null) {
        for (n in range64(room.runs_n)) {
            let run = room.runs[n]
            unsafe {
                scale_inplace(y + run.first * d, scales[run.expert], run.rows * d)
            }
        }
    }
}

//! a row's experts best first, whatever order they were worked in: a sum of floats has the order of its terms in it
def private sum_picks(e : CpuExperts; room : CpuRoutedRoom; var y : float?) {
    let dim = e.gate.n
    let picked = e.picked
    unsafe {
        var to = y
        let made = addr<float const?>(room.made[0])
        let place = addr<int64 const?>(room.place[0])
        let weights = addr<float const?>(room.weights[0])
        maybe_parallel_for(room.rows * picked * dim >= g_act_par_threshold, 0, int(room.rows), get_dispatch_lanes()) $(r0, r1) {
            unsafe {
                for (r in range64(int64(r0), int64(r1))) {
                    memset8(to + r * dim, 0u8, int(dim * 4l))
                    for (p in range64(r * picked, (r + 1l) * picked)) {
                        axpy(to + r * dim, made + place[p] * dim, weights[p], dim)
                    }
                }
            }
        }
    }
}

//! The rows routed last, in the forms the gate and the up plane read, through their experts: a row's weighted sum, `gate.n` floats, one
//! after another into `y`
def routed_ffn(e : CpuExperts; gate_x, up_x : ChainActs; var room : CpuRoutedRoom; var y : float?) {
    let one_row = room.rows == 1l
    let picks = room.rows * e.picked
    let hidden = e.down.n
    unsafe {
        let superblock = kq_sb(e.gate.fmt)
        let gate_rows = one_row ? gate_x : gather(room, gate_x, e.picked, superblock)
        let up_rows = one_row ? up_x : kq_sb(e.up.fmt) == superblock ? gate_rows : gather(room, up_x, e.picked, !superblock)
        var gate = addr(room.gate_up[0])
        var up = addr(room.gate_up[picks * hidden])
        mul_runs(e.gate, e.experts, e.gate_scales, gate_rows, one_row, false, room, gate)
        mul_runs(e.up, e.experts, e.up_scales, up_rows, one_row, false, room, up)
        gate_batch(gate, up, e.act, hidden, picks)
        feed_rows(room.hidden, addr<float const?>(room.gate_up[0]), picks)
        mul_runs(e.down, e.experts, e.down_scales, cpu_acts(room.hidden, e.down.fmt), one_row, true, room, addr(room.made[0]))
    }
    sum_picks(e, room, y)
}

//! no kernel multiplies many rows of many experts of a stack like `p` at once: a prompt's go a row or an expert at a time
def cpu_experts_slow(p : CpuPlane) : bool => !lists_runs(p, false)
