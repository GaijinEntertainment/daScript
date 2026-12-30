options gen2
options _dasllama_internal = true

module _cpu_planes shared public

require dastest/testing_boost public
require _compares public   // mismatch_exact, first_mismatch
require _mul_planes public   // random_blocks
require dasllama/dasllama_core   // with_dasllama_jobque
require dasllama/dasllama_common   // the box profile's thresholds
require dasllama/dasllama_cpu_mul public
require math

// What the cells of the CPU drivers' platform share. A compare here carries its own control.

struct CpuMade {
    file : FileBlocks
    @exact_size quants : array<uint8>
    @exact_size scales : array<uint8>
    w : CpuPlane
}

def cpu_made(box : CpuBox; f : KqFmt; d, n : int64; scale : float = 1.0) : CpuMade {
    var m = CpuMade(file <- random_blocks(f, d, n, uint(d) + uint(f)))
    unsafe {
        bake_cpu_plane(box, f, addr<uint8 const?>(m.file.disk[0]), d, n, m.quants, m.scales)
        m.w = cpu_plane(box, f, d, n, addr<uint8 const?>(m.quants[0]), addr<uint8 const?>(m.scales[0]), scale)
    }
    return <- m
}

//! `blk` with the job threads up, on the kernels this box picks; the ones that were picked before are back after it
def with_cpu_box(blk : block<(box : CpuBox) : void>) {
    let seat = kernel_backend_seat()
    with_dasllama_jobque() {
        invoke(blk, cpu_box())
    }
    restore_kernel_backend(seat)
}

//! `blk` with every loop of the CPU drivers' platform on the job threads, or on the caller's alone
def with_threads(on : bool; blk : block<void>) {
    let was = (g_attn_par_threshold, g_requant_par_threshold, g_kv_store_par_threshold, g_norm_par_threshold, g_act_par_threshold, g_embed_par_threshold)
    let bar = on ? 1l : 1l << 60l
    set_attn_par_threshold(bar)
    set_requant_par_threshold(bar)
    set_kv_store_par_threshold(bar)
    set_norm_par_threshold(bar)
    set_act_par_threshold(bar)
    set_embed_par_threshold(bar)
    invoke(blk)
    set_attn_par_threshold(was._0)
    set_requant_par_threshold(was._1)
    set_kv_store_par_threshold(was._2)
    set_norm_par_threshold(was._3)
    set_act_par_threshold(was._4)
    set_embed_par_threshold(was._5)
}

//! bit for bit; the control: against the value beside, many are not
def same(t : T?; got, want : array<auto(TT)>; what : string) {
    t |> equal(mismatch_exact(got, want), 0, "{what}: values that differ, the first at {first_mismatch(got, want)}")
    let n = length(want) - 1
    let beside = mismatch_exact(got, want, 0, 1, n)
    t |> success(beside > n / 4, "{what}, the control: {beside} of {n} differ from the value beside")
}

//! the size of the difference over the size of what it should be, of the worst row of `n` values; `on` holds a row against one further on
def private worst_row(got, want : array<float>; n : int64; on : int64 = 0l) : float {
    let rows = long_length(want) / n
    var far = 0.0
    for (r in range64(rows)) {
        var diff, size = 0.0
        for (i in range64(n)) {
            let w = want[(r + on) % rows * n + i]
            diff += (got[r * n + i] - w) * (got[r * n + i] - w)
            size += w * w
        }
        far = max(far, nan_wide_diff(sqrt(diff / size), 0.0))
    }
    return far
}

//! every row of `n` values within `bar`; the control: against the row beside, one is `apart` times as far
def near(t : T?; got, want : array<float>; n : int64; bar : float; what : string; apart : float = 10.0) {
    let far = worst_row(got, want, n)
    t |> success(long_length(got) == long_length(want) && far < bar, "{what}: a row is {far} out")
    let beside = worst_row(got, want, n, 1l)
    t |> success(beside > apart * bar && beside < INFINITE_DIFF, "{what}, the control: a row is {beside} from the one beside")
}

//! `arm` panics
def panics(t : T?; what : string; arm : block<void>) {
    var ended = false
    try {
        invoke(arm)
        ended = true
    } recover {
        pass
    }
    t |> success(!ended, "{what}: a panic expected")
}
