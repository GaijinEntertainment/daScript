options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_cpu_ffn shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_common   // FfnAct, the box profile's thresholds
require dasllama/dasllama_convert   // quantize_q8_0_into_ptr, quantize_q8_k_into_ptr
require dasllama/dasllama_cpu_mul public
require dasllama/dasllama_math
require dasllama/dasllama_par
require math

//! One row through a gated feed-forward block, down(act(gate x) * (up x)), in a single fork of the job threads: a lane makes its own
//! rows of the gate and up products, activates them and quantizes them for the down plane while they are still in its cache.
//!
//!     var x <- cpu_rows(n, 1l, [gate, up])                    // at load
//!     var hidden <- cpu_rows(gate.d, 1l, [down])
//!     var f = gated_ffn(gate, up, down, act, gate_up, hidden) // gate_up : 2 * gate.d floats
//!     feed_rows(x, values, 1l)                                // a step, where one_fork_ffn_ok(gate, up, down)
//!     one_fork_ffn_row(f, cpu_acts(x, gate.fmt), cpu_acts(x, up.fmt), out, onto, stages)

//! a plane and the one row of x it multiplies, with the kernel that makes any 32 of its outputs. Made on the thread that forks: the
//! kernels are that thread's to read
struct private RowMul {
    w : CpuPlane
    x : ChainActs
    @safe_when_uninitialized kq : MatmulKqRowsFn
    @safe_when_uninitialized q8 : MatmulQ8Q8RowsFn
    @safe_when_uninitialized q8_halves : MatmulQ8Q8RowsFnS16
}

def private row_mul(w : CpuPlane; x : ChainActs) : RowMul {
    var r = RowMul(w = w, x = x)
    if (w.fmt != KqFmt.q8) {
        r.kq = kq_rows_for(w.fmt)
    } elif (w.halves) {
        r.q8_halves = mm_q8q8_rows16_fn()
    } else {
        r.q8 = mm_q8q8_rows_fn()
    }
    return r
}

//! outputs `r0` to `r1` into their places in `y`
[arch(at="../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-site-scale")]
def private mul_some(r : RowMul; var y : float?; r0, r1 : int64) {
    unsafe {
        if (r.w.fmt != KqFmt.q8) {
            invoke(r.kq, y, r.w.quants, r.w.scales, r.x.xq, r.x.xs, r.x.xbs, r.w.n, r0, r1)
        } elif (r.w.halves) {
            invoke(r.q8_halves, y, reinterpret<int8 const?>(r.w.quants), reinterpret<uint16 const?>(r.w.scales), r.x.xq, r.x.xs, r.w.n, r0, r1)
        } else {
            invoke(r.q8, y, reinterpret<int8 const?>(r.w.quants), reinterpret<float const?>(r.w.scales), r.x.xq, r.x.xs, r.w.n, r0, r1)
        }
        if (r.w.scale != 1.0) {
            scale_inplace(y + r0, r.w.scale, r1 - r0)
        }
    }
}

//! the three planes, and room for a row between them
struct GatedFfn {
    gate : CpuPlane
    up : CpuPlane
    down : CpuPlane
    act : FfnAct
    vec : bool                          //!< the activation four values at a time
    @do_not_delete gate_up : float?     //!< twice the hidden width
    @do_not_delete quants : int8?       //!< the hidden row in the form `down` reads it, its scales, and for the superblock formats its sums
    @do_not_delete scales : float?
    @do_not_delete sums : int?
}

//! the block over a driver's planes; `gate_up` is twice the hidden width; `hidden`, the rows `down` multiplies, is never the rows of x:
//! other lanes still read those
def gated_ffn(gate, up, down : CpuPlane; act : FfnAct; var gate_up : float?; var hidden : CpuRows) : GatedFfn {
    var f = GatedFfn(gate = gate, up = up, down = down, act = act, vec = g_act_vec, gate_up = gate_up)
    unsafe {
        if (kq_sb(down.fmt)) {
            f.quants = addr(hidden.k8[0])
            f.scales = addr(hidden.k8_scales[0])
            f.sums = addr(hidden.k8_sums[0])
        } else {
            f.quants = addr(hidden.q8[0])
            f.scales = addr(hidden.q8_scales[0])
        }
    }
    return f
}

def private one_fork_takes(w : CpuPlane) : bool =>
    kq_sb(w.fmt) ? w.packed : w.fmt == KqFmt.q8 ? (w.halves ? kernel_backend_has_rows16() : kernel_backend_has_rows()) : kernel_backend_has_b32_rows(w.fmt)

//! `one_fork_ffn_row` has kernels for part of a row of each of these planes, and their sizes cut into those parts: true for a model's life
def one_fork_ffn_takes(gate, up, down : CpuPlane) : bool {
    let sb = kq_sb(gate.fmt) || kq_sb(up.fmt) || kq_sb(down.fmt)
    return (one_fork_takes(gate) && one_fork_takes(up) && one_fork_takes(down)
        && down.d % (sb ? KQ_SB_ELEMS : KQ_B32_ELEMS) == 0l && gate.d % (kq_sb(down.fmt) ? KQ_SB_ELEMS : KQ_B32_ELEMS) == 0l)
}

//! ... and it can run now: the box's settings allow it, the job threads are in team mode, and the work is worth a fork. Asked ahead of each row
def one_fork_ffn_ok(gate, up, down : CpuPlane) : bool =>
    g_fused_decode && one_fork_ffn_takes(gate, up, down) && get_jobque_team_mode() && lanes_for_work(down.d * gate.d, g_gemv_lane_cap) > 1

//! The row in `gate_x` and `up_x`, the forms those planes read it in, through the block: into `out`, and added to `onto` unless that is null.
//! `stages` is room for two
def one_fork_ffn_row(var f : GatedFfn; gate_x, up_x : ChainActs; var out, onto : float?; var stages : array<int3>) {
    let hidden = f.gate.d
    let dim = f.down.d
    let to_down = kq_sb(f.down.fmt)
    let grain = to_down ? KQ_SB_ELEMS : KQ_B32_ELEMS     // a superblock is quantized whole
    let most0 = int(hidden / grain)
    let most1 = int(dim / KQ_B32_ELEMS)
    let n0 = chain_stage_chunks(most0, int(hidden), 2l * dim * hidden)
    let n1 = chain_stage_chunks(most1, int(dim), hidden * dim)
    stages[0] = int3(0, most0, n0)
    stages[1] = int3(0, most1, n1)
    count_parallel_dispatch(min(n0, most0) + min(n1, most1))
    unsafe {
        let gate = row_mul(f.gate, gate_x)
        let up = row_mul(f.up, up_x)
        let down = row_mul(f.down, ChainActs(xq = f.quants, xs = f.scales, xbs = f.sums))
        let act = f.act
        let vec = f.vec
        var gates = f.gate_up
        var ups = f.gate_up + hidden
        var quants = f.quants
        var scales = f.scales
        var sums = f.sums
        team_parallel_stages(stages) <| @(stage : int; jb : int; je : int) {   // nolint:PERF026,LINT019 - the dispatch takes a lambda; a step's hot path is seen from its caller
            unsafe {
                let part = stage == 0 ? grain : KQ_B32_ELEMS
                let r0 = int64(jb) * part
                let r1 = int64(je) * part
                if (stage == 0) {
                    mul_some(gate, gates, r0, r1)
                    mul_some(up, ups, r0, r1)
                    gate_rows(gates + r0, ups + r0, act, vec, r1 - r0, 0, 1)
                    if (to_down) {
                        quantize_q8_k_into_ptr(gates + r0, r1 - r0, quants, scales, sums, r0, r0 / KQ_SB_ELEMS, r0 / 16l)
                    } else {
                        quantize_q8_0_into_ptr(gates + r0, r1 - r0, quants, scales, r0, r0 / KQ_B32_ELEMS)
                    }
                } else {
                    mul_some(down, out, r0, r1)
                    if (onto != null) {
                        add_inplace(onto + r0, out + r0, r1 - r0)
                    }
                }
            }
        }
    }
}
