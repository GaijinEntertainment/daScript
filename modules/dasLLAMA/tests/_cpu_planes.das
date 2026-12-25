options gen2
options _dasllama_internal = true

module _cpu_planes shared public

require dastest/testing_boost public
require _compares public   // mismatch_exact, first_mismatch
require math

// What the cells of the CPU drivers' platform share. A compare here carries its own control.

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

//! every row of `n` values within `bar`; the control: against the row beside, one is ten times as far
def near(t : T?; got, want : array<float>; n : int64; bar : float; what : string) {
    let far = worst_row(got, want, n)
    t |> success(long_length(got) == long_length(want) && far < bar, "{what}: a row is {far} out")
    let beside = worst_row(got, want, n, 1l)
    t |> success(beside > 10.0 * bar && beside < INFINITE_DIFF, "{what}, the control: a row is {beside} from the one beside")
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
