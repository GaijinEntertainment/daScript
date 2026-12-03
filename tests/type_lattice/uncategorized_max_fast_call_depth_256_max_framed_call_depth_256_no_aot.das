options gen2
options max_fast_call_depth = 256
options max_framed_call_depth = 256
options no_aot     // the AOT emitter has no code for a wide vector value

require dastest/testing_boost public

var g_depth_seed = 1

//! the depth caps count interpreted calls, so the workers stay
//! interpreted under the JIT
[never_inline, no_jit]
def private framed_step(v : vint8; n : int) : vint8 {
    var next = v
    next[0] += n
    return next
}

[never_inline, no_jit]
def private fast_step(v : vint8; n : int) : int => v[0] + v[7] + n

[never_inline, no_jit]
def private framed_forever(v : vint8) : vint8 {
    var next = v
    next[0] += g_depth_seed
    return next if (next[0] > 300)
    return framed_forever(next)
}

[never_inline, no_jit]
def private fast_forever(v : vint8; n : int) : int =>
    n > 300 ? v[0] : fast_forever(v, n + g_depth_seed)

[test(description = "Under the call depth caps a wide call counts one level and gives it back: a long loop of framed and fast wide calls never reaches the cap, and recursion 300 deep through each stops with the cap's panic.")]
def test_wide_call_depth(t : T?) {
    var v : vint8
    for (i in range(8)) {
        v[i] = i
    }
    t |> run("a loop of calls stays under the cap") @(t : T?) {
        var acc = v
        var sum = 0
        for (_ in range(2000)) {
            acc = framed_step(acc, 1)
            sum += fast_step(v, 1)
        }
        t |> equal(acc[0], 2000)
        t |> equal(sum, 2000 * 8)
    }
    t |> run("framed recursion stops at the cap") @(t : T?) {
        var stopped = false
        try {
            let r = framed_forever(v)
            g_depth_seed += r[0]
        } recover {
            stopped = true
        }
        t |> success(stopped, "max_framed_call_depth panic")
        let after = framed_step(v, 5)
        t |> equal(after[0], 5)
    }
    t |> run("fast recursion stops at the cap") @(t : T?) {
        var stopped = false
        try {
            g_depth_seed += fast_forever(v, 0)
        } recover {
            stopped = true
        }
        t |> success(stopped, "max_fast_call_depth panic")
        t |> equal(fast_step(v, 2), 9)
    }
}
