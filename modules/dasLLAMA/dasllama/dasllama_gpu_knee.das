options gen2
options _dasllama_internal = true
//! The short window's form rules both GPU homes serve and race (`ARCHITECTURE_GPU_PREFILL_GEMM.md#prefill-split-k`): the
//! split-K rule a knee sizes, and the pricing that turns a mint's rung timings into the knob. Pure host arithmetic - each
//! home times its own stamps and hands the times here, so the rule a window serves and the rule its race prices are one.
module dasllama_gpu_knee shared public
require dasllama/dasllama_lint public
require dasllama/dasllama_env
require dasllama/dasllama_lever
require dasllama/dasllama_kqformat
require dasllama/dasllama_gpu_math public   // SplitKnee, split_k_share: the share arithmetic the cm2 chunk is
require math
require daslib/strings_boost   // join, split
require daslib/strings_convert   // try_to_int64
require strings

//! whether a site whose tile grid is `tiles` workgroups takes the split: the grid is at most half the knee's target
def split_k_on(tiles, kdim : int64; knee : SplitKnee) : bool => knee.tgs > 0l && kdim > 0l && tiles * 2l <= knee.tgs

//! the split count: doubling from one while the grid times the count stays at or under the target, up to eight, each share
//! a whole number of `align` chunks (`split_k_share`) and at least `min_k` deep
def split_k_ways(tiles, kdim : int64; knee : SplitKnee) : int64 {
    var nsk = 1l
    while (nsk < 8l && tiles * nsk * 2l <= knee.tgs && split_k_share(kdim, nsk * 2l, knee) != 0l && kdim / (nsk * 2l) >= knee.min_k) {
        nsk *= 2l
    }
    return nsk
}

//! the count a site of `tiles` workgroups splits its K into: `split_k_ways` where the split engages, one way where it does not
def split_k_count(tiles, kdim : int64; knee : SplitKnee) : int64 => split_k_on(tiles, kdim, knee) ? split_k_ways(tiles, kdim, knee) : 1l

//! The short window's split on the s column (`ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-short-split`): the rule above under the home's
//! raced knee `tgs`, over the role's grid and its co-running roles' `sib_tiles`, each share whole 256-wide chunks with the last
//! one short, the partial planes within `scratch_bytes`; the column is the s column's 32
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-short-split")]
def short_split_pick(d, cnt, n, sib_tiles, scratch_bytes, tgs : int64) : tuple<tc : int64; nsplit : int64; ksplit : int64> {
    let knee = SplitKnee(tgs = tgs, min_k = 256l, align = 256l, exact = false)
    var sk = split_k_count(cm2_tiles_at(d, cnt, 32l) + sib_tiles, n, knee)
    while (sk > 1l && sk * cnt * d * 4l > scratch_bytes) {
        sk /= 2l
    }
    return (tc = 32l, nsplit = sk, ksplit = sk > 1l ? split_k_share(n, sk, knee) : 0l)
}

//! The rung table both homes race the q8 knee on - a 2048-deep site over five widths - and the K-quant knee's - a 5120-deep site
//! (a 27B's model width) to a 34816-wide one - and the split counts a rung times
let KNEE_Q8_K = 2048l
let KNEE_Q8_WIDTHS = fixed_array(1024l, 2048l, 4096l, 8192l, 16384l)
//! ... and five widths of models' planes, as deep as a 9B's: their grids lie between that table's, where a knee read off it alone cuts them short,
//! and a deeper site gains from more ways
let KNEE_MODEL_K = 4096l
let KNEE_MODEL_WIDTHS = fixed_array(3584l, 5120l, 6144l, 12288l, 17408l)
let KNEE_KQ_K = 5120l
let KNEE_KQ_WIDTHS = fixed_array(2048l, 4096l, 8192l, 17408l, 34816l)
let KNEE_WAYS = fixed_array(2l, 4l, 8l)
let KNEE_MULS = fixed_array(2l, 4l, 8l, 16l)   //! the knobs a rung offers the pricing: its grid times each

//! the `KneeRung.split` slot of a way count: two, four and eight ways
def knee_way_index(nsk : int64) : int => nsk == 2l ? 0 : (nsk == 4l ? 1 : 2)

//! The discrete homes' race shape: a window's rows - one short of the s column's 32, which takes the tile's partial store, and the full
//! tile a driver that pads its windows runs - in turn from step to step, the steps one timed run issues, the best of the rounds,
//! and the weight copies a rung walks - past the card's last-level cache, so a rung reads its weights as a window does (the
//! Metal race keeps its own `KNEE_RING_BYTES` and 32-row site in `dasllama_metal_kernels`)
let KNEE_S_ROWS = fixed_array(31l, 32l)
let KNEE_S_MOST = 32l
let KNEE_MMQ_ROWS = 128l   //! the CUDA MMQ split race's window: one token tile, the leaf's emptiest grid a width
let KNEE_STEPS = 24
let KNEE_STEPS_FEWEST = 4
let KNEE_RUN_NS = 3000000l     //! ... of steps recorded ahead, as few as fill this: the launch and the wait around a run cost some hundredths of it
let KNEE_ROUNDS = 7
let KNEE_DISCRETE_RING_BYTES = 192l << 20l
let KNEE_IDLE_NS = 500000000l   //! a card no race has timed an arm on for so long may have left its working clock
let KNEE_BURN_NS = 300000000l   //! ... and takes this much untimed work to be back at it
var private g_knee_timed_at = 0l        //! the host clock when the last arm was timed; 0 = none yet

//! two untimed rounds of each arm, and on a card at rest as many as fill `KNEE_BURN_NS`
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-short-split")]
def private knee_burn(whole : block<() : void>; split : block<() : void>) {
    let at_rest = g_knee_timed_at == 0l || get_time_nsec(g_knee_timed_at) > KNEE_IDLE_NS   // clock: control - whether the card is worked first
    let start = ref_time_ticks()   // clock: control - the end of that work
    var rounds = 0
    while (rounds < 2 || (at_rest && get_time_nsec(start) < KNEE_BURN_NS)) {   // clock: control - as above
        invoke(whole)
        invoke(split)
        rounds++
    }
}

//! how many steps fill `KNEE_RUN_NS` where `KNEE_STEPS_FEWEST` of them take `ns`, an even count since steps take two row counts in turn
def knee_steps_in(ns : int64) : int {
    let pairs = (KNEE_RUN_NS * int64(KNEE_STEPS_FEWEST) / max(ns, 1l) + 1l) / 2l
    return int(clamp(pairs * 2l, int64(KNEE_STEPS_FEWEST), int64(KNEE_STEPS)))
}

//! the steps of a timed run on a card at its working clock, by the best of `KNEE_ROUNDS` runs of `KNEE_STEPS_FEWEST`: `run` issues
//! those and waits
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-short-split")]
def knee_steps_of(run : block<() : void>) : int {
    knee_burn(run, run)
    var best = LONG_MAX
    for (_r in range(KNEE_ROUNDS)) {
        let start = ref_time_ticks()   // clock: control - how long the timed runs are
        invoke(run)
        best = min(best, get_time_nsec(start))   // clock: control - as above
    }
    g_knee_timed_at = ref_time_ticks()   // clock: control - what `knee_burn` counts the idle time from
    return knee_steps_in(best)
}

//! both arms' best host wall a step - `whole` and `split` each issue `steps` steps and wait for them - timed in turn, a
//! round of each, over `KNEE_ROUNDS` rounds after the untimed ones, so drift between the arms' rounds prices neither
def knee_arms_us(steps : int; whole : block<() : void>; split : block<() : void>) : tuple<b : double; t : double> {
    knee_burn(whole, split)
    var b = -1.0lf
    var t = -1.0lf
    for (_r in range(KNEE_ROUNDS)) {
        let t0 = ref_time_ticks()
        invoke(whole)
        let us0 = double(get_time_usec(t0)) / double(steps)
        b = b < 0.0lf ? us0 : min(b, us0)
        let t1 = ref_time_ticks()
        invoke(split)
        let us1 = double(get_time_usec(t1)) / double(steps)
        t = t < 0.0lf ? us1 : min(t, us1)
    }
    g_knee_timed_at = ref_time_ticks()   // clock: control - what `knee_burn` counts the idle time from
    return (b = b, t = t)
}

//! ... of `KNEE_STEPS` steps
def knee_arms_us(whole : block<() : void>; split : block<() : void>) : tuple<b : double; t : double> => knee_arms_us(KNEE_STEPS, whole, split)

//! a rung's synthetic q8 planes, word by word: hashed quants a copy `copy` of the ring, one small finite f16 scale in both
//! halves, and f16 activation pairs over a 64-step ramp
def knee_q8_word(i, copy : uint) : uint => tts_hash_u32(i + copy * 0x10001u) & 0x3F3F3F3Fu
let KNEE_Q8_SCALE_WORD = 0x1C001C00u
def knee_xf_word(i : uint) : uint {
    let h = 0x2C00u + i % 64u
    return h | (h << 16u)
}

//! every knob `knee_pick` prices over `widths` - each rung's grid `tiles_of(n)` times each of `KNEE_MULS`
def knee_candidates(widths : int64[5]; tiles_of : block<(n : int64) : int64>) : array<int64> {
    var out : array<int64>
    out |> reserve(length(widths) * length(KNEE_MULS))
    for (n in widths) {
        for (mul in KNEE_MULS) {
            out |> push(invoke(tiles_of, n) * mul)
        }
    }
    return <- out
}

//! A knee that is none: a short window is cut as the home cuts a full one
let KNEE_AS_FULL = 1l

//! One split-K rung a knee race timed: a site of `tiles` workgroups over `kdim`, its whole tile and its split stamp at two,
//! four and eight ways (a negative time: the way the race skipped), and as the home cuts a full window (negative: it has no rule for one)
struct KneeRung {
    tiles : int64
    kdim : int64
    base : double
    split : double[3]
    full : double = -1.0lf
}

//! One family's rungs over `widths` at depth `kdim`, one for each of `roles`, how many sites of the width a step issues together:
//! a rung's grid is `tiles_of(n)` for each of them and its times `time(n, nsk, together)` - the whole tile and the split at `nsk`
//! ways, each arm's best - at every count of `KNEE_WAYS` whose share `shape` admits (whole chunks, at least `min_k` deep); the
//! others read negative, a way the pricing never takes. `full_ways(n, together)` is how many ways the home cuts a full window of
//! the site, timed where no other arm is it; 0 = it has no rule for one. `open(n)` builds the width's planes before its first timing and `close()`
//! releases them after its last
def knee_rungs(widths : int64[5]; kdim : int64; shape : SplitKnee; roles : array<int64>; tiles_of : block<(n : int64) : int64>;
               full_ways : block<(n, together : int64) : int64>; open : block<(n : int64) : void>; close : block<() : void>;
               time : block<(n, nsk, together : int64) : tuple<b : double; t : double>>) : array<KneeRung> {
    var rungs : array<KneeRung>
    rungs |> reserve(length(widths) * length(roles))
    for (n in widths) {
        invoke(open, n)
        for (together in roles) {
            var rung = KneeRung(tiles = invoke(tiles_of, n) * together, kdim = kdim, base = -1.0lf)
            for (wi, nsk in range(3), KNEE_WAYS) {
                rung.split[wi] = -1.0lf
                continue if (split_k_share(kdim, nsk, shape) == 0l || kdim / nsk < shape.min_k)
                let pr = invoke(time, n, nsk, together)
                rung.base = rung.base < 0.0lf ? pr.b : min(rung.base, pr.b)
                rung.split[wi] = pr.t
            }
            let ways = invoke(full_ways, n, together)
            if (ways == 1l || ways == 2l || ways == 4l || ways == 8l) {
                rung.full = ways == 1l ? rung.base : rung.split[knee_way_index(ways)]
            } elif (ways > 0l) {
                let pr = invoke(time, n, ways, together)
                rung.base = min(rung.base, pr.b)
                rung.full = pr.t
            }
            rungs |> push(rung)
        }
        invoke(close)
    }
    return <- rungs
}

//! ... of steps of one site
def knee_rungs(widths : int64[5]; kdim : int64; shape : SplitKnee; tiles_of : block<(n : int64) : int64>;
               open : block<(n : int64) : void>; close : block<() : void>;
               time : block<(n, nsk : int64) : tuple<b : double; t : double>>) : array<KneeRung> =>
    <- knee_rungs(widths, kdim, shape, [1l], tiles_of, $(_n, _together : int64) => 0l, open, close, $(n, nsk, _together : int64) => invoke(time, n, nsk))

//! `knee_rungs` over planes that outlive the widths (the Metal race's)
def knee_rungs(widths : int64[5]; kdim : int64; shape : SplitKnee; tiles_of : block<(n : int64) : int64>;
               time : block<(n, nsk : int64) : tuple<b : double; t : double>>) : array<KneeRung> =>
    <- knee_rungs(widths, kdim, shape, tiles_of, $(_n : int64) {}, $ {}, time)

//! The CUDA MMQ split's knee race: the rung table (`KNEE_Q8_WIDTHS` at `KNEE_Q8_K`) under the s column's share rule, a width's
//! synthetic site built by `make_site` before its rungs and freed by `release` after them, each rung's grid `tiles_of` and its two
//! arms' times `times`, priced by `knee_pick` under `tag` in microseconds. Returns the knob; the home gates the race and sets it
def knee_q8_race(tag : string; tiles_of : block<(d : int64) : int64>; make_site : block<(d : int64) : void>; release : block<() : void>;
                 times : block<(d, nsk : int64) : tuple<b : double; t : double>>) : int64 {
    let shape = SplitKnee(min_k = 256l, align = 256l, exact = false)
    var rungs <- knee_rungs(KNEE_Q8_WIDTHS, KNEE_Q8_K, shape, tiles_of, make_site, release, times)
    let tgs = knee_pick(rungs, shape, tag, "us")
    delete rungs
    return tgs
}

//! the s column's tiles over a site `d` rows of weights wide
def knee_short_tiles(d : int64) : int64 => cm2_tiles_at(d, KNEE_S_MOST, 32l)

//! The discrete homes' short window race: the rungs of `knee_q8_race` and those of `KNEE_MODEL_WIDTHS`, each for steps of `roles`
//! sites, and two more knees for them all to price: `slots`, where the split fills the card's workgroup slots, and `KNEE_AS_FULL`,
//! where `full_ways(d, k, together)` says how the home cuts a full 32-row window. A rung is priced by the part of its whole tile's time: in microseconds the widest sites, which no knee splits, would hide
//! what the narrow ones gain
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-short-split")]
def knee_short_race(tag : string; slots : int64; roles : array<int64>; full_ways : block<(d, k, together : int64) : int64>; make_site : block<(d, k : int64) : void>; release : block<() : void>;
                    times : block<(d, k, nsk, together : int64) : tuple<b : double; t : double>>) : int64 {
    let shape = SplitKnee(min_k = 256l, align = 256l, exact = false)
    var inscope rungs : array<KneeRung>
    for (widths, k in [KNEE_Q8_WIDTHS, KNEE_MODEL_WIDTHS], [KNEE_Q8_K, KNEE_MODEL_K]) {
        var inscope some <- knee_rungs(widths, k, shape, roles, $(d : int64) => knee_short_tiles(d),
            $(d, together : int64) => invoke(full_ways, d, k, together), $(d : int64) { invoke(make_site, d, k); }, release,
            $(d, nsk, together : int64) => invoke(times, d, k, nsk, together))
        rungs |> push_from(some)
    }
    log_rungs(rungs, tag, "us")
    for (r in rungs) {
        for (ways in r.split) {
            ways /= r.base
        }
        r.full /= r.base
        r.base = 1.0lf
    }
    return knee_price(rungs, shape, slots)
}

//! A raced knob's setter: a value under `floor` is refused with a warning naming the setter, the stored value standing; true = taken
def set_raced_knob(var g : int64&; v, floor : int64; name : string) : bool {
    if (v < floor) {
        to_log(LOG_WARNING, "dasLLAMA: {name}({v}) out of range - keeping {g}\n")
        return false
    }
    g = v
    return true
}

//! the knob the rungs' times pick: each candidate prices every rung at the ways `split_k_ways` gives it under `shape` (its
//! share floor and chunk), and the cheapest total wins - a candidate under 1% of the whole-tile total keeps the tiles whole (0).
//! Every arm's time logs on a line of its own, `timing-only` - no arm's output is read back - in the home's `unit`
def knee_pick(rungs : array<KneeRung>; shape : SplitKnee; tag : string; unit : string = "ms") : int64 {
    log_rungs(rungs, tag, unit)
    return knee_price(rungs, shape, 0l)
}

def private log_rungs(rungs : array<KneeRung>; tag, unit : string) {
    for (r in rungs) {
        to_log(LOG_INFO, "{tag} rung {r.tiles} tiles K {r.kdim}: whole {r.base} {unit} timing-only\n")
        for (wi, nsk in range(3), KNEE_WAYS) {
            continue if (r.split[wi] < 0.0lf)
            to_log(LOG_INFO, "{tag} rung {r.tiles} tiles K {r.kdim}: split x{nsk} {r.split[wi]} {unit} timing-only\n")
        }
        if (r.full >= 0.0lf) {
            to_log(LOG_INFO, "{tag} rung {r.tiles} tiles K {r.kdim}: as a full window {r.full} {unit} timing-only\n")
        }
    }
}

//! `knee_pick`'s pricing. `own_knee` is a candidate too, one the home names itself, priced ahead of the rungs'; 0 = none. So is
//! `KNEE_AS_FULL`, which costs a rung with no time of its own for it the whole tile's
def knee_price(rungs : array<KneeRung>; shape : SplitKnee; own_knee : int64) : int64 {
    var inscope knees <- [KNEE_AS_FULL, own_knee]       // one of 0 costs what the whole tiles do, and is not taken
    knees |> reserve(2 + length(rungs) * length(KNEE_MULS))
    for (r in rungs) {
        for (mul in KNEE_MULS) {
            knees |> push(r.tiles * mul)
        }
    }
    var best = 0l
    var best_cost = knee_cost(rungs, shape, 0l)
    for (knee in knees) {
        let cost = knee_cost(rungs, shape, knee)
        if (cost < best_cost * 0.99lf) {
            best_cost = cost
            best = knee
        }
    }
    return best
}

//! what the rungs take together under the knee `tgs`
def private knee_cost(rungs : array<KneeRung>; shape : SplitKnee; tgs : int64) : double {
    let knee = SplitKnee(tgs = tgs, min_k = shape.min_k, align = shape.align)
    var cost = 0.0lf
    for (q in rungs) {
        let w = split_k_count(q.tiles, q.kdim, knee)
        let wi = knee_way_index(w)
        let other = tgs == KNEE_AS_FULL ? q.full : (w == 1l ? q.base : q.split[wi])
        cost += other < 0.0lf ? q.base : other
    }
    return cost
}

//! One cutoff rung: at a site of size `x` (a grid, a row count) the current form took `base` and the other form `alt`
struct CutRung {
    x : int64
    base : double
    alt : double
}

//! The cutoff the rungs' times pick for a form taken on one side of it: `alt_from` true takes the other form at `x >= cut`,
//! false at `x <= cut`. Every rung's `x` is a candidate and the cheapest total wins, where it beats the base-only total by 1%;
//! otherwise `off` (the cutoff that keeps every rung on the current form).
def knee_cut_pick(rungs : array<CutRung>; alt_from : bool; off : int64; tag : string) : int64 {
    var base_total = 0.0lf
    for (r in rungs) {
        base_total += r.base
        to_log(LOG_INFO, "{tag} rung: x {r.x}: current {r.base} ms, other {r.alt} ms\n")
    }
    var best = off
    var best_cost = -1.0lf
    for (c in rungs) {
        var cost = 0.0lf
        for (q in rungs) {
            let alt = alt_from ? q.x >= c.x : q.x <= c.x
            cost += alt ? q.alt : q.base
        }
        if (best_cost < 0.0lf || cost < best_cost) {
            best_cost = cost
            best = c.x
        }
    }
    return best_cost >= 0.0lf && best_cost < base_total * 0.99lf ? best : off
}

//! the most rows, up to `most`, that take no longer the second way, where fewer do not either: halved in on. 0 = none do. `us(rows)` = the times both ways
def rows_that_pay(most : int64; us : block<(rows : int64) : tuple<b : double; t : double>>) : int64 {
    var least = 0l
    var past = most + 1l
    while (past - least > 1l) {
        let rows = (least + past) / 2l
        let took = invoke(us, rows)
        if (took.t <= took.b) {
            least = rows
        } else {
            past = rows
        }
    }
    return least
}

//! A home's card, and what was raced on it beside the shared picks
struct CardRaces {
    live : string               //!< the card this process drives, as its home names it; "" until a race or a model asks
    on : string                 //!< the one they were raced on; "" = none
    tgs : table<int; int64>     //!< each format's short-window knee but Q8_0's, raced over that format's own planes
    few_rows : table<string; int64>     //!< up to how many rows a window of a model multiplies as a step does, by its driver's name for the model
}

//! `k` is of `card` from here on: what another one raced is none of its
def private races_on(var k : CardRaces; card : string) {
    return if (k.on == card)
    k.tgs |> clear()
    k.few_rows |> clear()
    k.on = clone_string(card)
}

def private drive_card(var k : CardRaces; card : string) {
    k.live = card
    races_on(k, card)
}

//! a race's or a profile's results hold: they name no card, no card is up, or it is the one they were raced on
def private hold_here(k : CardRaces; raced_on : string) : bool => empty(raced_on) || empty(k.live) || raced_on == k.live

//! `k` as a profile holds it: "k4-256,iq4xs-512", a selection the sidecar exchange takes
def private knee_list(k : CardRaces) : tuple<list : string; on : string> =>
    (list = join([for (i in range(KQ_FMT_COUNT)); "{kq_fmt_of_slot(i)}-{k.tgs?[i] ?? 0l}"; where key_exists(k.tgs, i)], ","), on = k.on)

//! `blk` over the "name-number" items of a profile's `list`; a number it cannot read is -1, which no setter takes
def private each_named(list : string; blk : block<(name : string; v : int64) : void>) {
    for (item in split(list, ",")) {
        var inscope words <- split(item, "-")
        if (length(words) == 2) {
            invoke(blk, words[0], try_to_int64(words[1]) ?? -1l)
        }
    }
}

//! the knees of a profile's `list`, raced on the card `on`, into `k`, whose own stand; none where this process drives another
def private read_knees(var k : CardRaces; list, on : string) {
    return if (empty(on) || !hold_here(k, on))
    races_on(k, on)
    each_named(list) $(name, v) {
        var f : KqFmt
        if (kq_fmt_of_name(name, f) && !key_exists(k.tgs, int(f))) {
            set_knee(k, f, v)
        }
    }
}

def private set_knee(var k : CardRaces; f : KqFmt; v : int64) {
    if (v >= 0l) {
        k.tgs |> insert(int(f), v)
    }
}

def private knee_raced(k : CardRaces; f : KqFmt) : bool => f == KqFmt.q8 || key_exists(k.tgs, int(f))

def private take_knees(var k : CardRaces) : CardRaces {
    var own <- k
    k.live = own.live
    k.on = own.on
    return <- own
}

let private VK_SPLIT_K_TGS_UNRACED = 128l

//! The Vulkan home's two picks as they are stored, and what is known of them
struct VkBoxPicks {
    split_k : int64 = VK_SPLIT_K_TGS_UNRACED
    alt : int64
    raced_on : string           //!< the card they were raced on, as `vk_card` names it; "" = none on record
    raced_here : bool           //!< by this process's own race
}

var private g_vk_box = VkBoxPicks()
var private g_vk_knees : CardRaces

def vk_box_picks : VkBoxPicks => g_vk_box

//! `VkBoxPicks()` = as in a process that has raced none and read no profile
def put_vk_box_picks(p : VkBoxPicks) {
    g_vk_box = p
}

def set_vk_card(card : string) {
    drive_card(g_vk_knees, card)
}

def vk_live_card : string => g_vk_knees.live

//! another card's picks, or another driver's or build's, read as unraced
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-alt-stamps")]
def vk_picks_hold : bool => hold_here(g_vk_knees, g_vk_box.raced_on)

//! the races of the Vulkan home have not run on this card, over these kernels
[arch(at="../ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-alt-stamps")]
def vk_picks_unraced : bool => empty(g_vk_box.raced_on) || !vk_picks_hold()

var private g_vk_picks_used : function<() : bool>

//! `used` tells from here on whether a model on the card goes by the picks; answers what told it before
def set_vk_picks_used(used : function<() : bool>) : function<() : bool> {
    let old = g_vk_picks_used
    g_vk_picks_used = used
    return old
}

//! this process raced them, or a model on the card goes by them: a profile applied now does not change them
def vk_picks_settled : bool => g_vk_box.raced_here || (g_vk_picks_used != null && invoke(g_vk_picks_used))

//! both races of the Vulkan home have run, on `card`
def vk_picks_ran(card : string) {
    set_vk_card(card)
    g_vk_box.raced_on = card
    g_vk_box.raced_here = true
}

def vk_knee_list : tuple<list : string; on : string> => knee_list(g_vk_knees)

def read_vk_knees(list, on : string) {
    read_knees(g_vk_knees, list, on)
}

//! The Vulkan short window's split-K knee (`ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-short-split`): a window the s column serves
//! whose tile grid, its co-running roles' included, is at most half this many workgroups splits its K; the default
//! serves a box that was never raced. 0 leaves those windows whole. Raced by the mint or a load (`vk_split_knee_race`); read at every pick.
def set_vk_split_k_tgs(v : int64) {
    set_raced_knob(g_vk_box.split_k, v, 0l, "set_vk_split_k_tgs")
}

def vk_split_k_tgs : int64 => vk_picks_hold() ? g_vk_box.split_k : VK_SPLIT_K_TGS_UNRACED

//! ... raced over Q8_0's planes. Each other format has a knee of its own, raced at the first load on this card that has it
def set_vk_split_k_tgs(f : KqFmt; v : int64) {
    if (f == KqFmt.q8) {
        set_vk_split_k_tgs(v)
    } else {
        set_knee(g_vk_knees, f, v)
    }
}

def vk_split_raced(f : KqFmt) : bool => knee_raced(g_vk_knees, f)

//! Q8_0's where the format was not raced
def vk_split_k_tgs(f : KqFmt) : int64 => f == KqFmt.q8 ? vk_split_k_tgs() : g_vk_knees.tgs?[int(f)] ?? vk_split_k_tgs()

//! up to how many rows a window of `model`, as its driver names it, multiplies as a step does on this card; -1 = no race of it is on record
def vk_few_rows(model : string) : int64 => g_vk_knees.few_rows?[model] ?? -1l

def set_vk_few_rows(model : string; rows : int64) {
    if (rows >= 0l) {
        g_vk_knees.few_rows |> insert(clone_string(model), rows)
    }
}

//! ... of every model on record, as a profile holds them: "0x1f-16,0x2e-9", a selection the sidecar exchange takes
def vk_few_rows_list : string {
    var inscope all <- [for (model, rows in keys(g_vk_knees.few_rows), values(g_vk_knees.few_rows)); "{model}-{rows}"]
    sort(all)
    return join(all, ",")
}

//! those of a profile's `list`, raced on the card `on`; what this process raced stands
def read_vk_few_rows(list, on : string) {
    return if (empty(on) || !hold_here(g_vk_knees, on))
    races_on(g_vk_knees, on)
    each_named(list) $(model, rows) {
        if (!key_exists(g_vk_knees.few_rows, model)) {
            set_vk_few_rows(model, rows)
        }
    }
}

//! the formats' own knees, which are then none, and the card they are of: a test cell puts them back (`put_vk_splits`)
def take_vk_splits : CardRaces => <- take_knees(g_vk_knees)

def put_vk_splits(var own : CardRaces) {
    delete g_vk_knees
    g_vk_knees <- own
}

//! The alternate stamps the Vulkan home's class slots serve on this box (`ARCHITECTURE_GPU_VULKAN_GEMM.md#vk-alt-stamps`), a
//! bit a slot: a set bit builds the slot's pipeline from its alternate's words in place of the class's own. Raced by the mint
//! or a load (`vk_alt_stamp_race`); read at every pipeline build. 0 serves every class its own stamp.
def set_vk_alt_stamps(v : int64) {
    set_raced_knob(g_vk_box.alt, v, 0l, "set_vk_alt_stamps")
}

def vk_alt_stamps : int64 => vk_picks_hold() ? g_vk_box.alt : 0l

let VK_ALT_Q8_GEMV = 0   //! the q8 decode GEMV's load-ahead stamp
let VK_ALT_KHR_ROT = 1   //! every format's KHR window tile with its K walk rotated a weight tile
let VK_ALT_DN_TOKEN = 2   //! the window's deltanet scan on the per-token stamp (`dn_scan_cls`) in place of the chunked one
let VK_ALT_Q8_AR_ROT = 3  //! the q8 decode GEMV that carries the residual step, every row's K walk rotated by its index (`q8_gemv_ar_rot_cls`)
let VK_ALT_MMQ_GU_M = 4   //! the routed block's gate and up m pieces on the int8 tile (`<format>_batch_mmq_cls`)
let VK_ALT_MMQ_GU_S = 5   //! ... their s pieces (`<format>_batch_mmqs_cls`)
let VK_ALT_MMQ_DN_M = 6   //! the routed block's down m pieces on the int8 tile
let VK_ALT_MMQ_DN_S = 7   //! ... its s pieces
let VK_ALT_FA_TFIRST = 8  //! every KHR flash stamp over float K/V rows with its workgroups tile-first (`fa_khr_<stamp>_tf_cls`)
let VK_ALT_EGU_SPLIT = 9  //! the one-row step's routed gate and up on their own dispatches, in place of the fused gate-up leaf
let VK_ALT_N_ROT = 10     //! the N-column GEMV leaves' rotated twins over a plane whose quant rows sit a power of two apart
let VK_ALT_B32_RMAJOR = 11   //! the N-row step's routed down GEMV on a per-32 plane with a region's rows together, in place of the regions interleaved a row at a time

let PF_IGPU_KEY_ELEMS = 32_000_000_000l   //! an integrated GPU's cap on a prefill window's rows x keys x key-row width: under it a layer's attention is a short job on the 8060S
let PF_IGPU_ROWS_STEP = 256l              //! the step a window comes down in, and its floor: a whole l column of the window tiles

//! the rows of a prefill window on an integrated GPU, `np` the driver's window, `keys0` the positions before it, `kvd` the
//! model's widest key row: `np` down in `PF_IGPU_ROWS_STEP` rows until the window's rows x the keys they attend x `kvd` is
//! under `cap` (`PF_IGPU_KEY_ELEMS` unless the knob names another; none at 0 or under). A layer's attention over a window is one
//! dispatch, so one job, and a driver's watchdog resets the device under a job that runs past it
def pf_igpu_window_rows(np, keys0, kvd : int64; cap : int64 = PF_IGPU_KEY_ELEMS) : int64 {
    return np if (cap <= 0l)
    var rows = np
    while (rows > PF_IGPU_ROWS_STEP && rows * (keys0 + rows) * kvd > cap) {
        rows -= PF_IGPU_ROWS_STEP
    }
    return rows
}

let VK_VENDOR_AMD = 0x1002u   //! `VkPhysicalDeviceProperties.vendorID` of an AMD device, under either of its drivers

//! whether a device of `vendor` serves the tile-first flash stamps with no race: an AMD device reads one key head's slice of
//! every K/V row for as long as one head's tiles run, and whole rows where the heads of a tile run together
def vk_alt_fa_by_vendor(vendor : uint) : bool => vendor == VK_VENDOR_AMD

//! whether a device of `vendor` serves the one-row routed gate and up split with no race: an AMD device reads the two
//! planes faster as two GEMVs than through the fused leaf
def vk_alt_egu_by_vendor(vendor : uint) : bool => vendor == VK_VENDOR_AMD

//! whether a device of `vendor` serves the N-column leaves' rotated twins with no race: an AMD device's rows of a
//! workgroup collide where they read one column a power of two apart at once
def vk_alt_nrot_by_vendor(vendor : uint) : bool => vendor == VK_VENDOR_AMD

//! whether a device of `vendor` walks the N-row step's routed down GEMV region-major with no race
def vk_alt_b32_by_vendor(vendor : uint) : bool => vendor == VK_VENDOR_AMD

//! whether a device of `vendor` serves the q8 GEMV's load-ahead stamp with no race
def vk_alt_gemv_by_vendor(vendor : uint) : bool => vendor == VK_VENDOR_AMD

//! the routed block's columns an AMD device serves on the int8 tiles: the gate and up pieces whole, the down's s pieces
let VK_ALT_MMQ_AMD = (1l << int64(VK_ALT_MMQ_GU_M)) | (1l << int64(VK_ALT_MMQ_GU_S)) | (1l << int64(VK_ALT_MMQ_DN_S))

//! the alternates a device of `vendor` serves by its own rule, with no race and no device check: the load-ahead and the
//! rotated residual GEMV, the tile-first flash stamps, the split routed gate-up, the rotated N-column leaves and the
//! region-major routed down GEMV on an AMD device, none elsewhere
def vk_alt_rule_bits(vendor : uint) : int64 {
    let gemv = vk_alt_gemv_by_vendor(vendor) ? (1l << int64(VK_ALT_Q8_GEMV)) | (1l << int64(VK_ALT_Q8_AR_ROT)) : 0l
    let egu = vk_alt_egu_by_vendor(vendor) ? 1l << int64(VK_ALT_EGU_SPLIT) : 0l
    let nrot = (vk_alt_nrot_by_vendor(vendor) ? 1l << int64(VK_ALT_N_ROT) : 0l) | (vk_alt_b32_by_vendor(vendor) ? 1l << int64(VK_ALT_B32_RMAJOR) : 0l)
    return gemv | egu | nrot | (vk_alt_fa_by_vendor(vendor) ? 1l << int64(VK_ALT_FA_TFIRST) : 0l)
}

let VK_DRAFT_ROWS_AMD = 98_304l   //! the classifier rows an AMD device's drafts score: the token ids under 32,768 + 65,536

//! the classifier rows a device of `vendor` scores a speculative draft over with no ask (0 = the whole vocabulary)
def vk_draft_rows_by_vendor(vendor : uint) : int64 => vendor == VK_VENDOR_AMD ? VK_DRAFT_ROWS_AMD : 0l

//! what `DASLLAMA_DRAFT_ROWS` says
[lever]
def draft_rows_said : string {
    return g_env_gpu.draft_rows
}

let private DRAFT_ROWS_OWN = -1l
let private DRAFT_ROWS_UNREAD = -2l

//! `said` as the count of the lowest token ids a draft is picked from: 0 = every one, -1 = the home's own count, -2 = it says none of these
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#vk-draft-rows")]
def draft_rows_named(said : string) : int64 {
    return DRAFT_ROWS_OWN if (empty(said) || said == "auto")
    return 0l if (said == "all")
    let rows = try_to_int64(said) ?? 0l
    return rows > 0l ? rows : DRAFT_ROWS_UNREAD
}

//! ... as it stands now, for a home that is up: a load refused the rest
def draft_rows_asked : int64 => max(draft_rows_named(draft_rows_said()), DRAFT_ROWS_OWN)

let private DRAFT_ROWS_OLD_NAMES = fixed_array("DASLLAMA_VK_DRAFT_ROWS", "DASLLAMA_METAL_DRAFT_ROWS")   //! the settings this one took the place of
var private g_draft_rows_told = false

//! why no model loads under `DASLLAMA_DRAFT_ROWS` as it stands, "" = one may. A setting it took the place of is named, once a process
def refuse_draft_rows : string {
    if (!g_draft_rows_told) {
        g_draft_rows_told = true
        for (name in DRAFT_ROWS_OLD_NAMES) {
            if (env_is_set(name)) {
                to_log(LOG_WARNING, "dasLLAMA: {name} is read no more, DASLLAMA_DRAFT_ROWS is the setting for every GPU home: auto, all, or a number of token ids\n")
            }
        }
    }
    let said = draft_rows_said()
    return "" if (draft_rows_named(said) != DRAFT_ROWS_UNREAD)
    return "DASLLAMA_DRAFT_ROWS={said} names no token ids to draft from: it takes auto (the home's own number), all (every id) or a number of 1 or more"
}

//! the classifier rows a draft scores of `vocab`: the ask's where 0 or more, else the device's; 0 or `vocab` and past scores every row
def draft_rows_of(ask, device, vocab : int64) : int64 {
    let rows = ask >= 0l ? ask : device
    return rows > 0l && rows < vocab ? rows : vocab
}

//! `home`'s line on a load: a draft scores `rows` of `vocab`
def say_draft_rows(home : string; rows, vocab : int64) {
    let said = draft_rows_said()
    if (rows < vocab || said != "auto") {
        to_log(LOG_INFO, "dasLLAMA {home}: a draft scores the classifier's lowest {rows} of {vocab} rows (DASLLAMA_DRAFT_ROWS={said}; all = every row)\n")
    }
}

let private UNDRAFTED = -1.0e30   //! a landed draft row's logit past the draft cut: the device scored no such row

//! a draft's landed row with its logits past the lowest `cut` marked as never proposed: an earlier step's stand there
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#vk-draft-rows")]
def mark_undrafted(var logits : array<float>; cut, vocab : int64) {
    for (i in range64(cut, vocab)) {
        logits[i] = UNDRAFTED
    }
}

//! the int8 columns a device of `vendor` serves with no race: `VK_ALT_MMQ_AMD` on AMD, none elsewhere
def vk_alt_mmq_by_vendor(vendor : uint) : int64 => vendor == VK_VENDOR_AMD ? VK_ALT_MMQ_AMD : 0l

//! the q8 decode GEMV shapes the alternate-stamp race times, a column count over a row count: a narrow, a model-width and two
//! wide inputs at a model width's rows, and a wide output
let ALT_Q8_GEMV_N = fixed_array(1024l, 2048l, 4096l, 8192l, 2048l)
let ALT_Q8_GEMV_D = fixed_array(2048l, 2048l, 2048l, 2048l, 8192l)

//! the window shapes the race times the KHR tile's rotated walk at, a K over a row count at `ALT_KHR_ROWS` token rows: K
//! 2048, where the planes' row stride puts a column of every row a power of two apart on every device the walk answers,
//! under a model-width and a wide row count
let ALT_KHR_N = fixed_array(2048l, 2048l)
let ALT_KHR_D = fixed_array(2048l, 8192l)
let ALT_KHR_ROWS = 512l

//! the recurrent site the race times the window's two scan stamps at: this many rows of `ALT_DN_KEY_HEADS` key heads over
//! `ALT_DN_VALUE_HEADS` value heads, a head `ALT_DN_HEAD` wide
let ALT_DN_ROWS = 512l
let ALT_DN_KEY_HEADS = 16l
let ALT_DN_VALUE_HEADS = 32l
let ALT_DN_HEAD = 128l

let CUD_SPLIT_K_TGS_UNRACED = 64l   //! the knee an unraced box keeps

//! The CUDA picks a race of this process or the box's profile has set. A profile written where the home was not raced has every knob at its
//! default: its waves are 0, which no race leaves
bitfield CudPicked {
    split_k
    wave
    wave_blk
    masked
    mmq
    raced_here      //!< by this process's own race, which a profile applied later does not change
}

let ALL_CUD_PICKED = CudPicked.split_k | CudPicked.wave | CudPicked.wave_blk | CudPicked.masked | CudPicked.mmq

//! The CUDA home's five picks as they are stored, and what is known of them: one race's or one profile's, never some of each
struct CudBoxPicks {
    split_k : int64 = CUD_SPLIT_K_TGS_UNRACED
    wave : int64
    wave_blk : int64
    masked : int64
    mmq : int64
    raced_on : string           //!< the card, its compiler and its kernels' sources, as `cud_card` names them; "" = none on record
    raced_nvrtc : int64         //!< the NVRTC they were raced under, as the driver reads its version (13040 is 13.4); 0 = none on record
    on_record : CudPicked       //!< `CudPicked()` = as in a process that has raced none and read no profile
}

var private g_cud_box = CudBoxPicks()

def cud_box_picks : CudBoxPicks => g_cud_box

//! `CudBoxPicks()` = as in a process that has raced none and read no profile
def put_cud_box_picks(p : CudBoxPicks) {
    g_cud_box = p
}

//! a setter of a CUDA pick: `v` stored and the pick on record where it is `least` or more; a refused one changes neither
def private set_cud_pick(var g : int64&; pick : CudPicked; v, least : int64; name : string) {
    if (set_raced_knob(g, v, 0l, name)) {
        g_cud_box.on_record = v >= least ? g_cud_box.on_record | pick : g_cud_box.on_record & ~pick
    }
}

//! every race of the CUDA home has run, on `card`: one whose kernels the card lacks leaves its pick as it stood, and is not run again
def cud_picks_ran(card : string) {
    set_cud_card(card)
    g_cud_box.raced_on = card
    g_cud_box.on_record = ALL_CUD_PICKED | CudPicked.raced_here
}

//! the picks a race or the box's profile has set
def cud_picks_on_record : CudPicked => g_cud_box.on_record

def set_cud_picks_on_record(v : CudPicked) {
    g_cud_box.on_record = v
}

var private g_cud_live_nvrtc = 0l   //! the NVRTC this process compiles with; 0 until the CUDA home's device is up

//! the NVRTC the box's CUDA picks were raced under; 0 = none on record
def set_cud_raced_nvrtc(v : int64) {
    set_raced_knob(g_cud_box.raced_nvrtc, v, 0l, "set_cud_raced_nvrtc")
}

def cud_raced_nvrtc : int64 => g_cud_box.raced_nvrtc

//! the CUDA home names the NVRTC it compiles with, once its device is up
def set_cud_live_nvrtc(v : int64) {
    g_cud_live_nvrtc = v
}

def cud_live_nvrtc : int64 => g_cud_live_nvrtc

var private g_cud_knees : CardRaces

def set_cud_card(card : string) {
    drive_card(g_cud_knees, card)
}

def cud_live_card : string => g_cud_knees.live

//! the box's CUDA picks are this compiler's: no NVRTC recorded, no device up yet, or the recorded NVRTC is the live one; and this card's, where both are known
[arch(at="../ARCHITECTURE_GPU_CUDA_ATTN_WAVE.md#cuda-attn-wave")]
def cud_picks_hold : bool => ((g_cud_box.raced_nvrtc == 0l || g_cud_live_nvrtc == 0l || g_cud_box.raced_nvrtc == g_cud_live_nvrtc)
    && hold_here(g_cud_knees, g_cud_box.raced_on))

def cud_knee_list : tuple<list : string; on : string> => knee_list(g_cud_knees)

def read_cud_knees(list, on : string) {
    read_knees(g_cud_knees, list, on)
}

//! The CUDA short window's split-K knee, the Vulkan knob's twin over the CUDA home's own stamps: a window the s column serves
//! whose tile grid is at most half this many blocks splits its K; 0 leaves those windows whole. Raced by the mint or a load
//! (`cud_split_knee_race`); read at every pick. The default serves a box that was never raced.
def set_cud_split_k_tgs(v : int64) {
    set_cud_pick(g_cud_box.split_k, CudPicked.split_k, v, 0l, "set_cud_split_k_tgs")
}

def cud_split_k_tgs : int64 => cud_picks_hold() ? g_cud_box.split_k : CUD_SPLIT_K_TGS_UNRACED

//! ... raced over Q8_0's planes. Each other format has a knee of its own, raced at the first load on this card that has it
def set_cud_split_k_tgs(f : KqFmt; v : int64) {
    if (f == KqFmt.q8) {
        set_cud_split_k_tgs(v)
    } else {
        set_knee(g_cud_knees, f, v)
    }
}

def cud_split_raced(f : KqFmt) : bool => knee_raced(g_cud_knees, f)

//! Q8_0's where the format was not raced
def cud_split_k_tgs(f : KqFmt) : int64 => f == KqFmt.q8 ? cud_split_k_tgs() : g_cud_knees.tgs?[int(f)] ?? cud_split_k_tgs()

//! the formats' own knees, which are then none, and the card they are of: a test cell puts them back (`put_cud_splits`)
def take_cud_splits : CardRaces => <- take_knees(g_cud_knees)

def put_cud_splits(var own : CardRaces) {
    delete g_cud_knees
    g_cud_knees <- own
}

//! The CUDA decode attention's wave over a float mirror (f16, f32), in workgroups a row; 0 = unraced.
def set_cud_attn_wave(v : int64) {
    set_cud_pick(g_cud_box.wave, CudPicked.wave, v, 1l, "set_cud_attn_wave")
}

def cud_attn_wave : int64 => cud_picks_hold() ? g_cud_box.wave : 0l

//! ... and over a block-codec mirror (q8_0, tq4, nvfp4), whose stamps carry more work a workgroup
def set_cud_attn_wave_blk(v : int64) {
    set_cud_pick(g_cud_box.wave_blk, CudPicked.wave_blk, v, 1l, "set_cud_attn_wave_blk")
}

def cud_attn_wave_blk : int64 => cud_picks_hold() ? g_cud_box.wave_blk : 0l

let CUD_FA_MASKED_F16 = 1l       //! `cud_fa_masked_fp4`: the f16 stamp over the shadow won this card's race
let CUD_FA_MASKED_PRODUCT = 2l   //! ... the e2m1 product stamp over the K mirror did

//! The masked wide tile's form over an nvfp4 mirror on this card, a `CUD_FA_MASKED_*` value; 0 = unraced, the f16 stamp.
def set_cud_fa_masked_fp4(v : int64) {
    set_cud_pick(g_cud_box.masked, CudPicked.masked, v, 0l, "set_cud_fa_masked_fp4")
}

def cud_fa_masked_fp4 : int64 => cud_picks_hold() ? g_cud_box.masked : 0l

//! The Q8_0 MMQ leaf's split grid in blocks (`crd_mmq_split`); 0 = unraced, and every site walks its width whole.
def set_cud_mmq_split_tgs(v : int64) {
    set_cud_pick(g_cud_box.mmq, CudPicked.mmq, v, 0l, "set_cud_mmq_split_tgs")
}

def cud_mmq_split_tgs : int64 => cud_picks_hold() ? g_cud_box.mmq : 0l

//! a race of the home has not run: one pick or more is not on record, or they do not hold
[arch(at="../ARCHITECTURE_GPU_CUDA_ATTN_WAVE.md#cuda-attn-wave")]
def cud_picks_unraced : bool => (g_cud_box.on_record & ALL_CUD_PICKED) != ALL_CUD_PICKED || !cud_picks_hold()

//! the key pieces a row of `row_wgs` workgroups takes under `wave`: the most whose workgroups stay inside it, `cap` at most
def attn_wave_nsplit(wave, row_wgs, cap : int64) : int64 => clamp(wave / max(row_wgs, 1l), 1l, cap)
