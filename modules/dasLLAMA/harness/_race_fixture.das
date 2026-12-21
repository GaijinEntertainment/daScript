options gen2
options indenting = 4
options _dasllama_internal = true

module _race_fixture shared public

//! The timing-race scaffold the harness races share: the operand fill, the interleaved round loop, the unwritten-output
//! poison, the held-to-a-reference compare and its wording, the per-arm statistics, and the refusal
//! tally that decides the exit code.

require math
require daslib/strings_boost
require ../tests/_compares.das   // nan_fill: the suites' NaN sentinel, an element the walk leaves reading outside every bound
require ../../../utils/serverbench/_row_stats.das   // spread_of: the row statistic the served bench shares

typedef Held = tuple<diff : float; bound : float; ok : bool>

//! the rows a race reported and the arms or shapes it refused
struct RaceTally {
    rows : int
    bad : int
}

//! `count` operands off an LCG seeded by `salt`: (u - 0.5) x amp + bias, u on [0, 1) in 2^-16 steps; `stir` joins the step's increment
def race_fill(count, salt : int; amp, bias : float; stir : uint = 0u) : array<float> {
    var xa : array<float>
    xa |> reserve(count)
    xa |> resize(count)
    var st = uint(salt) * 2654435761u + 12345u
    for (i in range(count)) {
        st = st * 1664525u + 1013904223u + stir
        xa[i] = (float(int((st >> 9u) & 0xffffu)) / 65536.0 - 0.5) * amp + bias
    }
    return <- xa
}

//! the last `length(defaults)` command-line words as positive ints, the defaults where they are not that
def race_int_args(args : array<string>; defaults : array<int>) : array<int> {
    let n = length(defaults)
    var out <- [for (d in defaults); d]
    if (length(args) >= n && to_int(args[length(args) - n]) > 0) {
        for (i in range(n)) {
            out[i] = to_int(args[length(args) - n + i])
        }
    }
    return <- out
}

//! an attention race's layer: `heads` q heads of `hs` over `kvh` K/V heads, and the widths that follow
struct AttnRaceShape {
    heads : int
    hs : int
    kvh : int
    kv_dim : int    //! a K or V row's elements
    kv_mul : int    //! q heads a K/V head
    qd : int        //! a row's attention out
    qstride : int   //! the decode's [q | k | v] row
}

def attn_race_shape(heads, hs, kvh : int) : AttnRaceShape
    => AttnRaceShape(heads = heads, hs = hs, kvh = kvh, kv_dim = kvh * hs, kv_mul = heads / kvh, qd = heads * hs, qstride = heads * hs + 2 * kvh * hs)

//! `s` stepped by the 1664525 / 1013904223 LCG; answers its top 24 bits
def race_lcg(var s : uint&) : uint {
    s = s * 1664525u + 1013904223u
    return s >> 8u
}

//! whether `name` races under the comma list `list` (an arms or shapes knob): a listed word equal to it, or with `within`
//! a listed word inside it; an empty list races every name
def arm_wanted(list : string; name : string; within : bool = false) : bool {
    return true if (empty(list))
    for (w in split(list, ",")) {
        return true if (within ? find(name, w) >= 0 : w == name)
    }
    return false
}

//! `y` refilled with the NaN sentinel before an arm's walk
def poison(var y : array<float>) {
    nan_fill(y)
}

//! `rounds + warmup` rounds of every arm in turn, `before(i)` untimed ahead of each timed `arm(i)`;
//! the first `warmup` rounds are dropped. Answers each arm's round times in microseconds.
def time_rounds(narms, rounds, warmup : int; before : block<(i : int) : void>; arm : block<(i : int) : void>) : array<array<int>> {
    var times : array<array<int>>
    times |> resize(narms)
    for (round in range(rounds + warmup)) {
        for (i in range(narms)) {
            invoke(before, i)
            let t0 = ref_time_ticks()
            invoke(arm, i)
            let us = get_time_usec(t0)
            if (round >= warmup) {
                times[i] |> push(us)
            }
        }
    }
    return <- times
}

def time_rounds(narms, rounds, warmup : int; arm : block<(i : int) : void>) : array<array<int>> => <- time_rounds(narms, rounds, warmup, $(_i : int) {}, arm)

//! the largest difference of `got` from `want`, and the bound it answers to
def held(got : array<float>; want : array<float>; rel : float) : Held {
    var diff = 0.0
    var mag = 0.0
    var finite = true
    for (g, w in got, want) {
        finite &&= is_finite(g)
        diff = max(diff, abs(g - w))
        mag = max(mag, abs(w))
    }
    return (diff = diff, bound = rel * mag, ok = finite && diff <= rel * mag)
}

//! the compare as a row reads it; `region` names the elements held ("512 sampled elements")
def compare_words(h : Held; against : string; region : string) : string {
    if (h.diff == 0.0 && h.ok) {
        return "bit-exact vs {against} on {region}"
    }
    return "{h.ok ? "within" : "OUTSIDE"} {h.bound} of {against} on {region} (largest difference {h.diff})"
}

//! an arm's best, median (the upper middle) and population cv of its round times, in ms
def stats(us : array<int>) : RowSpread {
    var ms <- [for (u in us); float(u) / 1000.0]
    return spread_of(ms)
}

//! one shape's answer into the tally: its row count, or a refusal when it answered -1
def tally(var t : RaceTally; rows : int) {
    if (rows < 0) {
        t.bad++
    } else {
        t.rows += rows
    }
}

//! the race's exit code: 1, with the closing line, when it reported no row or refused anything
def race_exit(t : RaceTally; tool : string) : int {
    if (t.rows == 0 || t.bad > 0) {
        print("{tool}: {t.rows} rows, {t.bad} refusals - the run fails\n")
        return 1
    }
    return 0
}

//! the operand rows as the f16 mirror holds them, scaled
def half_of(src : array<float>; scale : float = 1.0) : array<float16> {
    var xa : array<float16>
    xa |> reserve(length(src))
    xa |> resize(length(src))
    for (d, s in xa, src) {
        d = float16(s * scale)
    }
    return <- xa
}
