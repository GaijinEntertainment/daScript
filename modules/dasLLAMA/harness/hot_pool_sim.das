options gen2
options stack = 524288
options _dasllama_internal = true   // the engine's trace and pool constants: an instrument, not a user of the facade

// The hot expert pool's offline instrument: a routed pick trace (`DASLLAMA_MOE_TRACE`, the host expert steps of a serving run -
// a layer, its rows, k expert ids and weights a row, a mark at each prompt that starts at position 0) replayed through a pool
// policy, per layer, at a slot count; the hit share of the decode picks, the placements, and the bytes they move over the link.
// It models no time: whether a landing overlaps the token's compute or waits on its path is the driver's, so what a hit share
// is worth only a live run says. A policy that wins here earns the live run; the live run's per-layer profile
// (DASLLAMA_GPU_PROF) is its cross-check.
//
//   daslang -jit modules/dasLLAMA/harness/hot_pool_sim.das -- <trace.moet> [--slots 32] [--policy heat|lru|lfu] [--decay 256]
//       [--hyst 2.0] [--swaps 1] [--fills 2] [--window-swaps 8] [--reset-per-seq] [--async] [--expert-kb 2476] [--per-layer]
//
// `--ring-shape FILE` replays the trace through the CUDA home's cache ring instead (dasllama_cuda_stream.das `CxfRing`), in
// the shape a serving run printed: FILE is that run's log under DASLLAMA_GPU_PROF, whose `ring geometry` lines give every
// lane's three byte rings, their window ends and each layer's expert bytes. A prompt takes the window ends and streams its
// layers' experts through the ring; a decode step offers its hottest misses, and the ring keeps or moves an older expert
// that is hotter than the offer.
//       --ring-shape server.log [--offers 2] [--slide-kb 16384] [--gain 0] [--decay 256] [--prompt-heat] [--blind]
//       [--no-window] [--land-steps 2] [--keep heat|none|all]

require daslib/clargs
require daslib/fio
require math
require strings
require daslib/strings_boost   // split: the per-layer sizes' list
require dasllama/dasllama_gpu_resident   // MOET_MAGIC, RDEC_TRACE_PROMPT_MARK, RDEC_HOT_WINDOW_MIN: the trace's and the pool's constants, one home
require daslib/cmp

enum Policy {
    heat   //! the shipped one: decaying pick counts, a swap under hysteresis
    lru   //! the least recently picked slot leaves, every miss placed within the budget
    lfu   //! pick counts with no decay
}


[CommandLineArgs]
struct Args {
    @clarg_positional
    @clarg_doc = "The trace file DASLLAMA_MOE_TRACE wrote"
    trace : string

    @clarg_doc = "Pool slots a routed layer"
    slots : int = 32

    @clarg_doc = "The replacement policy: heat (the shipped one: decaying pick counts, a swap under hysteresis), lru (the least recently picked slot leaves, every miss placed within the budget), lfu (pick counts with no decay)"
    policy : string = "heat"

    @clarg_doc = "heat: the routed rows between halvings of the pick counts"
    decay : int = 256

    @clarg_doc = "heat / lfu: a candidate swaps in only past this multiple of the victim's count, plus one"
    hyst : float = 2.0

    @clarg_doc = "Experts a decode step may swap into a full pool, a layer"
    swaps : int = 1

    @clarg_doc = "Experts a decode step may fill into free slots, a layer"
    fills : int = 2

    @clarg_doc = "Experts a window's step may swap into a full pool, a layer"
    window_swaps : int = 8

    @clarg_doc = "A placement serves from the step after the one that made it (a copy queued behind the step's own work); default: from the step that made it (a placement the step waits for)"
    async : bool = false

    @clarg_doc = "Empty the pool at every sequence mark (a fresh process a prompt); default: the pool persists as the serving process does"
    reset_per_seq : bool = false

    @clarg_doc = "Print every layer's hit share"
    per_layer : bool = false

    @clarg_doc = "An expert's bytes on the device, in KiB, every layer alike: what one placement of the pool moves over the link (the Flash-Next Coder's mean: 2145)"
    expert_kb : int = 2145

    @clarg_doc = "The cache ring instead of the per-layer pool: a serving run's log under DASLLAMA_GPU_PROF, whose `ring geometry` lines are the ring's shape"
    ring_shape : string = ""

    @clarg_doc = "ring: the misses a layer's decode step offers the ring, the hottest first"
    offers : int = 2

    @clarg_doc = "ring: the bytes one offer may move ahead of the gap before the ring refuses it, in KiB"
    slide_kb : int = 16384

    @clarg_doc = "ring: the heat an offer must have over an older expert to take its place"
    gain : float = 0.0

    @clarg_doc = "ring: a prompt's rows feed the heat as decode's do"
    prompt_heat : bool = false

    @clarg_doc = "ring: a prompt window of this many rows or more stays on the device - every expert of its layer lands, in runs of neighbours, the next layer's ahead of it; a shorter one of 32 rows or more is shared with the host, and the device's share of its picked experts lands"
    device_rows : int = 128

    @clarg_doc = "ring: the device's share of a shared window's picked experts, the most picked first, where the shape file's `rdec_meet` lines do not say it"
    meet_share : float = 0.6

    @clarg_doc = "ring: a prompt's window planes live outside the ring, which keeps its window ends through a prompt"
    no_window : bool = false

    @clarg_doc = "ring: the decode steps between an offer's landing and its first read"
    land_steps : int = 2

    @clarg_doc = "ring: which older experts an offer leaves in the ring - heat (the ones hotter than the offer, moved ahead of the gap), none (first in, first out), all (the ring never drops an expert for an offer)"
    keep : string = "heat"

    @clarg_doc = "ring: print a line every this many decode picks - the picks served and the experts landed since the last one, as the serving run's `hot expert pool:` lines count them (15360 there); 0 = none"
    series : int = 0
}

struct Rec {
    layer : int
    rows : int
    ids : array<int>
    w : array<float>
}

struct Trace {
    layers : int
    ne : int
    k : int
    recs : array<Rec>
}

def read_trace(path : string) : Trace {
    var tr : Trace
    var bytes : array<uint8>
    fopen(path, "rb") $(f) {
        if (f == null) {
            panic("hot_pool_sim: cannot open {path}")
        }
        bytes |> reserve(int64(fstat(f).size))
        bytes |> resize(int64(fstat(f).size))
        fread(f, bytes)
    }
    let n = long_length(bytes)
    unsafe {
        let base = addr<uint8?>(bytes[0])
        let magic = *reinterpret<int?>(base)
        if (magic != MOET_MAGIC) {
            panic("hot_pool_sim: {path} is not a MOET trace")
        }
        tr.layers = *reinterpret<int?>(base + 4l)
        tr.ne = *reinterpret<int?>(base + 8l)
        tr.k = *reinterpret<int?>(base + 12l)
        var off = 16l
        while (off + 8l <= n) {
            var r = Rec(layer = *reinterpret<int?>(base + off), rows = *reinterpret<int?>(base + off + 4l))
            off += 8l
            let cnt = int64(r.rows * tr.k)
            if (cnt > 0l) {
                break if (off + cnt * 8l > n)   // a flush the process never finished
                r.ids |> resize(cnt)
                r.w |> resize(cnt)
                memcpy(addr<void?>(r.ids[0]), reinterpret<void const?>(base + off), cnt * 4l)
                off += cnt * 4l
                memcpy(addr<void?>(r.w[0]), reinterpret<void const?>(base + off), cnt * 4l)
                off += cnt * 4l
            }
            tr.recs |> emplace(r)
        }
    }
    return <- tr
}

struct Layer {
    slot_of : array<int>     //! [ne] the expert's slot, -1 = host
    expert_of : array<int>   //! [slots] the slot's expert, -1 = free
    score : array<float>     //! [ne] higher stays
    rows : int
    nfree : int
    hits, picks, places, window_rows, window_hits : int64
}

var g_tick = 0
var g_cfg = Args()
var g_policy = Policy.heat

def layer_init(var L : Layer; ne, slots : int) {
    L.slot_of |> resize(ne)
    L.expert_of |> resize(slots)
    L.score |> resize(ne)
    for (i in range(ne)) {
        L.slot_of[i] = -1
        L.score[i] = 0.0
    }
    for (i in range(slots)) {
        L.expert_of[i] = -1
    }
    L.nfree = slots
    L.rows = 0
}

def note(var L : Layer; ids : array<int>; n, rows : int) {
    g_tick++
    for (j in range(n)) {
        let e = ids[j]
        if (g_policy == Policy.lru) {
            L.score[e] = float(g_tick)
        } else {
            L.score[e]++
        }
    }
    L.rows += rows
    if (g_policy == Policy.heat && L.rows >= g_cfg.decay) {
        L.rows = 0
        for (h in L.score) {
            h *= 0.5
        }
    }
}

//! the slot expert `e` may take: a free one, else the coldest slot not among the `n` protected picks, when the policy admits the swap
def slot_for(L : Layer; e : int; ids : array<int>; n : int) : int {
    if (L.nfree > 0) {
        return find_index(L.expert_of, -1)
    }
    var victim = -1
    for (sl in range(length(L.expert_of))) {
        let ex = L.expert_of[sl]
        continue if (find_index(ids, ex) >= 0 && find_index(ids, ex) < n)
        if (victim < 0 || L.score[ex] < L.score[L.expert_of[victim]]) {
            victim = sl
        }
    }
    return -1 if (victim < 0)
    if (g_policy == Policy.lru) {
        return victim
    }
    return L.score[e] > g_cfg.hyst * L.score[L.expert_of[victim]] + 1.0 ? victim : -1
}

def place(var L : Layer; e, slot : int) {
    let old = L.expert_of[slot]
    if (old >= 0) {
        L.slot_of[old] = -1
    } else {
        L.nfree--
    }
    L.expert_of[slot] = e
    L.slot_of[e] = slot
    L.places++
}

//! a decode step's picks: noted, placed under the step budgets, and counted as hits or misses - before the placements under
//! `--async`, where a placement lands for the step after, and after them otherwise
def decode_step(var L : Layer; ids : array<int>; k : int) {
    note(L, ids, k, 1)
    if (g_cfg.async) {
        for (j in range(k)) {
            L.hits += L.slot_of[ids[j]] >= 0 ? 1l : 0l
        }
    }
    var budget = L.nfree > 0 ? g_cfg.fills : g_cfg.swaps
    for (j in range(k)) {
        break if (budget == 0)
        let e = ids[j]
        continue if (L.slot_of[e] >= 0)
        let slot = slot_for(L, e, ids, k)
        continue if (slot < 0)
        place(L, e, slot)
        budget--
    }
    if (!g_cfg.async) {
        for (j in range(k)) {
            L.hits += L.slot_of[ids[j]] >= 0 ? 1l : 0l
        }
    }
    L.picks += int64(k)
}

def window_step(var L : Layer; ids : array<int>; n, rows : int) {
    note(L, ids, n, rows)
    var order <- [for (e in range(length(L.score))); e; where L.score[e] > 0.0 && L.slot_of[e] < 0]
    order |> sort() <| cmp_by(-L.score[_])
    var swaps = g_cfg.window_swaps
    for (e in order) {
        break if (L.nfree == 0 && swaps == 0)
        let filling = L.nfree > 0
        var inscope none : array<int>
        let slot = slot_for(L, e, none, 0)
        break if (slot < 0)
        place(L, e, slot)
        if (!filling) {
            swaps--
        }
    }
    for (j in range(n)) {
        L.window_hits += L.slot_of[ids[j]] >= 0 ? 1l : 0l
    }
    L.window_rows += int64(n)
}

enum Keep {
    heat   //! the shipped one: an older expert hotter than the offer moves ahead of the gap, a colder one leaves
    none   //! first in, first out
    all    //! an offer drops nothing: it lands in free room or not at all
}

//! a lane of the cache ring: three byte rings (gate, up, down), each with its window end
struct SimLane {
    full : int64[3]
    win : int64[3]
    low : bool[3]    //! the window end is the ring's low end
    unit : int64[3]  //! a landing's alignment
    lo : int64[3]    //! the bytes in use: [lo, cap), the window end left out while a prompt holds it
    cap : int64[3]
    head : int64[3]
    q : array<int>   //! the lane's live runs, the oldest at `q_at`
    q_at : int
}

struct SimRun {
    g : int
    e0 : int        //! experts [e0, e0 + n) of the group
    n : int
    off : int64[3]
    len : int64[3]
    stamp : int64   //! the window that last asked for it
    ready : int     //! the decode step it is read from
    lane : int
}

struct SimRing {
    lanes : array<SimLane>
    lane_of_g : array<int>
    qlen : array<int64>     //! [groups x 3] an expert's bytes a plane
    g_of_l : array<int>
    l_of_g : array<int>
    runs : array<SimRun>
    free : array<int>
    run_of : array<int>     //! [groups x ne] an expert's run, -1 = not in the ring
    ne : int
    serial : int64
    cur_g : int = -1
    held : bool
    heat : array<float>     //! [layers x ne] decaying pick counts
    rows : array<int>       //! [layers] the rows since the last halving
    tok_seq : int           //! decode tokens since the last prompt
    hits : int64[4]         //! decode picks served, by the token's place after its prompt: 1-64, 65-128, 129-256, later
    picks : int64[4]
    offers, landed, refused, slides, evicted : int64
    land_bytes, slide_bytes : int64
    holds, hold_gone : int64
    win_lands, win_found, win_slides, win_bytes : int64
    meet_dev : array<int>   //! the device's expert count of each shared window, in the serving run's order
    meet_at : int
    ser_hits, ser_picks, ser_placed : int64   //! since the last `--series` line
}

var g_step = 0
var g_keep = Keep.heat
var g_slide_budget = 0l

def keep_of(word : string) : Keep {
    if (word == "heat") {
        return Keep.heat
    } elif (word == "none") {
        return Keep.none
    } elif (word == "all") {
        return Keep.all
    }
    panic("hot_pool_sim: --keep {word} is not heat, none or all")
}

def sim_q_n(L : SimLane) : int => length(L.q) - L.q_at

def sim_q_pop(var L : SimLane) : int {
    let ri = L.q[L.q_at]
    L.q_at++
    if (L.q_at >= 4096 && L.q_at * 2 >= length(L.q)) {
        var q <- [for (i in range(L.q_at, length(L.q))); L.q[i]]
        delete L.q
        L.q <- q
        L.q_at = 0
    }
    return ri
}

//! whether `len` bytes fit at the write position of `lane`'s ring `k` ahead of the lane's oldest run (`cring_fits`)
def sim_fits(var R : SimRing; lane, k : int; len : int64) : bool {
    var L & = unsafe(R.lanes[lane])
    let unit = L.unit[k]
    var at = (L.head[k] + unit - 1l) / unit * unit
    if (sim_q_n(L) == 0) {
        L.head[k] = at + len > L.cap[k] ? L.lo[k] : at
        return true
    }
    let oldest = R.runs[L.q[L.q_at]].off[k]
    if (L.head[k] > oldest) {
        if (at + len <= L.cap[k]) {
            L.head[k] = at
            return true
        }
        L.head[k] = L.lo[k]
        at = L.lo[k]
    }
    return false if (at + len > oldest)
    L.head[k] = at
    return true
}

def sim_fits_all(var R : SimRing; lane : int; len : int64[3]) : bool {
    var fits = true
    for (k in range(3)) {
        let fk = sim_fits(R, lane, k, len[k])
        fits = fits && fk
    }
    return fits
}

def sim_evict(var R : SimRing; ri : int) {
    for (i in range(R.runs[ri].n)) {
        R.run_of[R.runs[ri].g * R.ne + R.runs[ri].e0 + i] = -1
    }
    R.free |> push(ri)
}

def sim_run_new(var R : SimRing; run : SimRun) : int {
    var ri = length(R.runs)
    if (!empty(R.free)) {
        ri = R.free[length(R.free) - 1]
        R.free |> pop()
        R.runs[ri] = run
    } else {
        R.runs |> push(run)
    }
    return ri
}

//! `lane`'s front run as a run of one expert: a wider run gives up its first, the rest keeps the front after it
def sim_front_single(var R : SimRing; lane : int) {
    var L & = unsafe(R.lanes[lane])
    let ri = L.q[L.q_at]
    return if (R.runs[ri].n == 1)
    var first = R.runs[ri]
    first.n = 1
    for (k in range(3)) {
        first.len[k] = R.qlen[first.g * 3 + k]
        R.runs[ri].off[k] += first.len[k]
        R.runs[ri].len[k] -= first.len[k]
    }
    R.runs[ri].e0++
    R.runs[ri].n--
    let fi = sim_run_new(R, first)
    R.run_of[first.g * R.ne + first.e0] = fi
    if (L.q_at == 0) {   // room ahead of the front
        var q : array<int>
        q |> resize(64 + length(L.q))
        for (i in range(length(L.q))) {
            q[64 + i] = L.q[i]
        }
        delete L.q
        L.q <- q
        L.q_at = 64
    }
    L.q_at--
    L.q[L.q_at] = fi
}

//! run `ri`, popped off its lane's queue front, moves to the write positions and is the newest again; the bytes moved
def sim_slide(var R : SimRing; ri : int) : int64 {
    var bytes = 0l
    let lane = R.runs[ri].lane
    for (k in range(3)) {
        if (!sim_fits(R, lane, k, R.runs[ri].len[k])) {
            panic("hot_pool_sim: a ring run does not slide into the room it leaves (lane {lane}, plane {k})")
        }
        let dst = R.lanes[lane].head[k]
        if (dst != R.runs[ri].off[k]) {
            bytes += R.runs[ri].len[k]
        }
        R.runs[ri].off[k] = dst
        R.lanes[lane].head[k] = dst + R.runs[ri].len[k]
    }
    R.lanes[lane].q |> push(ri)
    return bytes
}

//! experts [e0, e0 + n) of group `g` land at its lane's write positions as one run, the newest, read from step `ready`
def sim_land(var R : SimRing; g, e0, n, ready : int) : int {
    let lane = R.lane_of_g[g]
    var run = SimRun(g = g, e0 = e0, n = n, stamp = R.serial, ready = ready, lane = lane)
    for (k in range(3)) {
        run.len[k] = int64(n) * R.qlen[g * 3 + k]
        run.off[k] = R.lanes[lane].head[k]
        R.lanes[lane].head[k] += run.len[k]
    }
    let ri = sim_run_new(R, run)
    R.lanes[lane].q |> push(ri)
    for (i in range(n)) {
        R.run_of[g * R.ne + e0 + i] = ri
    }
    return ri
}

def sim_bytes(run : SimRun) : int64 => run.len[0] + run.len[1] + run.len[2]

//! whether the ring keeps expert `e` of group `g` against an offer at `heat`
def sim_keeps(R : SimRing; g, e : int; heat : float) : bool {
    if (g_keep == Keep.none) {
        return false
    } elif (g_keep == Keep.all) {
        return true
    }
    return R.heat[R.l_of_g[g] * R.ne + e] + g_cfg.gain > heat
}

//! whether an offer of `len` bytes a plane at `heat` would find its room inside the move budget (`cring_would_fit`)
def sim_would_fit(R : SimRing; lane : int; len : int64[3]; heat : float) : bool {
    let L & = unsafe(R.lanes[lane])
    return true if (sim_q_n(L) == 0)
    var need : int64[3]
    var short = false
    let front = R.runs[L.q[L.q_at]]
    for (k in range(3)) {
        let gap = L.head[k] > front.off[k] ? max(L.cap[k] - L.head[k], front.off[k] - L.lo[k]) : front.off[k] - L.head[k]
        need[k] = len[k] + L.unit[k] - gap
        short ||= need[k] > 0l
    }
    return true if (!short)
    var slide = 0l
    for (i in range(L.q_at, length(L.q))) {
        let run = R.runs[L.q[i]]
        for (j in range(run.n)) {
            if (sim_keeps(R, run.g, run.e0 + j, heat)) {
                slide += sim_bytes(run) / int64(run.n)
                return false if (slide > g_slide_budget)
                continue
            }
            short = false
            for (k in range(3)) {
                need[k] -= run.len[k] / int64(run.n)
                short ||= need[k] > 0l
            }
            return true if (!short)
        }
    }
    return false
}

//! room for a decode offer: the oldest runs leave the queue front until the gap holds it - a kept one moves to the write
//! position inside the budget, any other is dropped (`cring_room`, the decode arm)
def sim_room_offer(var R : SimRing; lane : int; len : int64[3]; heat : float) : bool {
    var budget = g_slide_budget
    while (!sim_fits_all(R, lane, len)) {
        var L & = unsafe(R.lanes[lane])
        if (sim_q_n(L) == 0) {
            panic("hot_pool_sim: lane {lane} of the ring is narrower than one expert")
        }
        sim_front_single(R, lane)
        let front = R.runs[L.q[L.q_at]]
        if (sim_keeps(R, front.g, front.e0, heat)) {
            budget -= sim_bytes(front)
            return false if (budget < 0l)
            let ri = sim_q_pop(L)
            R.slide_bytes += sim_slide(R, ri)
            R.slides++
            R.runs[ri].ready = g_step + g_cfg.land_steps
        } else {
            sim_evict(R, sim_q_pop(L))
            R.evicted++
        }
    }
    return true
}

//! room for a prompt window's landing: a run the running window or the one before asked for moves, any other is dropped
//! (`cring_room`, the window arm)
def sim_room_window(var R : SimRing; lane : int; len : int64[3]) {
    var spared = R.serial - 1l
    var slid = 0
    while (!sim_fits_all(R, lane, len)) {
        var L & = unsafe(R.lanes[lane])
        if (sim_q_n(L) == 0) {
            panic("hot_pool_sim: lane {lane} of the ring is narrower than one expert")
        }
        let ri = sim_q_pop(L)
        if (R.runs[ri].stamp < spared) {
            sim_evict(R, ri)
            slid = 0
            continue
        }
        R.slide_bytes += sim_slide(R, ri)
        R.win_slides++
        slid++
        if (slid > sim_q_n(L)) {
            if (spared == R.serial) {
                panic("hot_pool_sim: lane {lane} of the ring has no room beside the running window's experts")
            }
            spared = R.serial
            slid = 0
        }
    }
}

//! a prompt begins: every ring gives up its window end, the runs reaching into one leave
def sim_hold(var R : SimRing) {
    R.held = true
    R.holds++
    R.tok_seq = 0
    return if (g_cfg.no_window)
    let gone0 = R.hold_gone
    for (L in R.lanes) {
        var kept : array<int>
        for (i in range(L.q_at, length(L.q))) {
            let ri = L.q[i]
            var out = false
            for (k in range(3)) {
                out ||= L.low[k] ? R.runs[ri].off[k] < L.win[k] : R.runs[ri].off[k] + R.runs[ri].len[k] > L.full[k] - L.win[k]
            }
            if (out) {
                R.hold_gone += int64(R.runs[ri].n)
                sim_evict(R, ri)
            } else {
                kept |> push(ri)
            }
        }
        delete L.q
        L.q <- kept
        L.q_at = 0
        for (k in range(3)) {
            L.lo[k] = L.low[k] ? L.win[k] : 0l
            L.cap[k] = L.low[k] ? L.full[k] : L.full[k] - L.win[k]
            L.head[k] = clamp(L.head[k], L.lo[k], L.cap[k])
        }
    }
    if (g_cfg.series > 0) {
        var stay = 0
        for (L in R.lanes) {
            stay += sim_q_n(L)
        }
        print("  hold: {R.hold_gone - gone0} experts left, {stay} runs stay\n")
    }
}

def sim_release(var R : SimRing) {
    R.held = false
    for (L in R.lanes) {
        for (k in range(3)) {
            L.lo[k] = 0l
            L.cap[k] = L.full[k]
        }
    }
}

def sim_note(var R : SimRing; l : int; ids : array<int>; n, rows : int) {
    for (j in range(n)) {
        R.heat[l * R.ne + ids[j]]++
    }
    R.rows[l] += rows
    if (R.rows[l] >= g_cfg.decay) {
        R.rows[l] = 0
        for (e in range(R.ne)) {
            R.heat[l * R.ne + e] *= 0.5
        }
    }
}

//! a decode step's picks of layer `l`: a hit is a run read from this step or before; the hottest misses are offered
def sim_decode_step(var R : SimRing; l : int; ids : array<int>; k : int; first : bool) {
    if (R.held) {
        sim_release(R)
    }
    g_step++
    if (first) {
        R.tok_seq++
    }
    let bucket = R.tok_seq <= 64 ? 0 : (R.tok_seq <= 128 ? 1 : (R.tok_seq <= 256 ? 2 : 3))
    sim_note(R, l, ids, k, 1)
    let g = R.g_of_l[l]
    var miss : array<int>
    for (j in range(k)) {
        let ri = R.run_of[g * R.ne + ids[j]]
        if (ri >= 0 && R.runs[ri].ready <= g_step) {
            R.hits[bucket]++
            R.ser_hits++
        } else {
            miss |> push(ids[j])
        }
    }
    R.picks[bucket] += int64(k)
    R.ser_picks += int64(k)
    if (g_cfg.series > 0 && R.ser_picks >= int64(g_cfg.series)) {
        print("  series: {R.ser_hits} of {R.ser_picks} picks on the device ({double(R.ser_hits) * 100.0lf / double(R.ser_picks):.1f}%), {R.ser_placed} experts placed\n")
        R.ser_hits = 0l
        R.ser_picks = 0l
        R.ser_placed = 0l
    }
    let lane = R.lane_of_g[g]
    var len : int64[3]
    for (p in range(3)) {
        len[p] = R.qlen[g * 3 + p]
    }
    for (_o in range(g_cfg.offers)) {
        var best = -1
        for (j in range(length(miss))) {
            if (miss[j] >= 0 && (best < 0 || R.heat[l * R.ne + miss[j]] > R.heat[l * R.ne + miss[best]])) {
                best = j
            }
        }
        break if (best < 0)
        let e = miss[best]
        miss[best] = -1
        if (R.run_of[g * R.ne + e] >= 0) {   // on its way: the driver counts it placed
            R.ser_placed++
            continue
        }
        let heat = R.heat[l * R.ne + e]
        R.offers++
        if (g_cfg.series > 0 && (R.offers & 1023l) == 0l) {
            var live = 0
            for (L in R.lanes) {
                live += sim_q_n(L)
            }
            print("  ring decode - {R.offers} offers, {R.landed} landed, {R.refused} refused, {R.slides + R.win_slides} slides; {live} runs in the ring\n")
        }
        if (!sim_would_fit(R, lane, len, heat) || !sim_room_offer(R, lane, len, heat)) {
            R.refused++
            continue
        }
        sim_land(R, g, e, 1, g_step + g_cfg.land_steps)
        R.landed++
        R.ser_placed++
        R.land_bytes += len[0] + len[1] + len[2]
    }
    delete miss
}

def sim_window(var R : SimRing; g : int) {
    if (g != R.cur_g) {
        R.serial++
        R.cur_g = g
    }
}

//! every expert of group `g` in the ring for the running window: the ones not there land, neighbours as one run (`cring_layer`)
def sim_layer(var R : SimRing; g : int) {
    let lane = R.lane_of_g[g]
    var e = 0
    while (e < R.ne) {
        let ri = R.run_of[g * R.ne + e]
        if (ri >= 0) {
            R.runs[ri].stamp = R.serial
            R.win_found++
            e++
            continue
        }
        var n = 1
        while (n < 32 && e + n < R.ne && R.run_of[g * R.ne + e + n] < 0) {
            n++
        }
        var len : int64[3]
        for (p in range(3)) {
            len[p] = int64(n) * R.qlen[g * 3 + p]
        }
        sim_room_window(R, lane, len)
        sim_land(R, g, e, n, 0)
        R.win_lands += int64(n)
        R.win_bytes += len[0] + len[1] + len[2]
        e += n
    }
}

//! a prompt window of `rows` rows on layer `l`. Under 32 rows the host sums it and nothing streams. From `--device-rows` it
//! stays on the device: every expert of the layer is in the ring, the next layer's landing ahead. Between the two the device
//! and the host share it: the device's share of the picked experts lands, the most picked first
def sim_window_step(var R : SimRing; l : int; ids : array<int>; rows, k : int) {
    if (!R.held) {
        sim_hold(R)
    }
    if (g_cfg.prompt_heat) {
        sim_note(R, l, ids, rows * k, rows)
    }
    return if (int64(rows) < RDEC_HOT_WINDOW_MIN)
    let g = R.g_of_l[l]
    if (rows >= g_cfg.device_rows) {
        sim_window(R, g)
        sim_layer(R, g)
        if (g > 0) {
            sim_window(R, g - 1)
            sim_layer(R, g - 1)
        }
        return
    }
    sim_window(R, g)
    var need : array<int>
    need |> resize(R.ne)
    var picked = 0
    for (j in range(rows * k)) {
        picked += need[ids[j]] == 0 ? 1 : 0
        need[ids[j]]++
    }
    var order <- [for (e in range(R.ne)); e]
    order |> sort() <| cmp_by(-need[_], _)   // the driver's region order: the most picked first, ties by id
    var dev = int(float(picked) * g_cfg.meet_share)
    if (R.meet_at < length(R.meet_dev)) {
        dev = min(R.meet_dev[R.meet_at], picked)
        R.meet_at++
    }
    let lane = R.lane_of_g[g]
    var len : int64[3]
    for (p in range(3)) {
        len[p] = R.qlen[g * 3 + p]
    }
    for (i in range(dev)) {
        let e = order[i]
        let ri = R.run_of[g * R.ne + e]
        if (ri >= 0) {
            R.runs[ri].stamp = R.serial
            R.win_found++
            continue
        }
        sim_room_window(R, lane, len)
        sim_land(R, g, e, 1, 0)
        R.win_lands++
        R.win_bytes += len[0] + len[1] + len[2]
    }
    delete need
    delete order
}

//! the ring's shape off a serving run's log: its `ring geometry` lines
def read_shape(path : string; var R : SimRing; layers : int) {
    fopen(path, "rb") $(f) {
        panic("hot_pool_sim: cannot read {path}") if (f == null)
        while (!feof(f)) {
            let line = fgets(f)
            let meet = find(line, ": device ")
            if (meet >= 0 && find(line, "rdec_meet l") >= 0) {   // rdec_meet lL: device G experts ...
                var inscope m <- split(strip(slice(line, meet + 9)), " ")
                R.meet_dev |> push(to_int(m[0]))
                continue
            }
            let at = find(line, "ring geometry ")
            continue if (at < 0)
            var inscope w <- split(strip(slice(line, at + 14)), " ")
            if (w[0] == "lane" && length(w) >= 18) {   // lane L full a b c win a b c low x y z unit a b c
                var L = SimLane()
                for (k in range(3)) {
                    L.full[k] = to_int64(w[3 + k], false)
                    L.win[k] = to_int64(w[7 + k], false)
                    L.low[k] = w[11 + k] == "1"
                    L.unit[k] = to_int64(w[15 + k], false)
                    L.cap[k] = L.full[k]
                }
                R.lanes |> emplace(L)
            } elif (w[0] == "group" && length(w) >= 8) {   // group G lane L qlen a b c
                R.lane_of_g |> push(to_int(w[3]))
                for (k in range(3)) {
                    R.qlen |> push(to_int64(w[5 + k], false))
                }
            } elif (w[0] == "layer" && length(w) >= 4) {   // layer L group G
                let l = to_int(w[1])
                let g = to_int(w[3])
                if (l < layers && g >= 0) {
                    R.g_of_l[l] = g
                }
            }
        }
    }
    if (empty(R.lanes) || empty(R.lane_of_g)) {
        panic("hot_pool_sim: {path} holds no `ring geometry` lines - a serving run under DASLLAMA_GPU_PROF prints them")
    }
}

//! the decode picks the best fixed set of experts would serve: every lane filled with its most picked experts
def best_fixed(tr : Trace; R : SimRing) : double {
    var count : array<int64>
    count |> resize(tr.layers * tr.ne)
    var total = 0l
    for (r in tr.recs) {
        continue if (r.layer < 0 || r.rows != 1)
        for (j in range(tr.k)) {
            count[r.layer * tr.ne + r.ids[j]]++
        }
        total += int64(tr.k)
    }
    var order <- [for (i in range(tr.layers * tr.ne)); i]
    order |> sort() <| cmp_by(-count[_])
    var used : array<int64>
    used |> resize(length(R.lanes) * 3)
    var served = 0l
    for (i in order) {
        let g = R.g_of_l[i / tr.ne]
        let lane = R.lane_of_g[g]
        var fits = true
        var need : int64[3]
        for (k in range(3)) {
            let u = R.lanes[lane].unit[k]
            need[k] = (R.qlen[g * 3 + k] + u - 1l) / u * u
            fits &&= used[lane * 3 + k] + need[k] <= R.lanes[lane].full[k]
        }
        continue if (!fits)
        for (k in range(3)) {
            used[lane * 3 + k] += need[k]
        }
        served += count[i]
    }
    return double(served) * 100.0lf / double(max(total, 1l))
}

//! the trace through the cache ring, and its report
def run_ring(tr : Trace; cfg : Args) : int {
    var R = SimRing()
    R.ne = tr.ne
    R.g_of_l <- [for (l in range(tr.layers)); l]
    read_shape(cfg.ring_shape, R, tr.layers)
    let groups = length(R.lane_of_g)
    R.l_of_g |> resize(groups)
    for (l in range(tr.layers)) {
        if (R.g_of_l[l] >= groups) {
            panic("hot_pool_sim: the trace has {tr.layers} routed layers, the ring's shape {groups} groups")
        }
        R.l_of_g[R.g_of_l[l]] = l
    }
    R.run_of <- [for (_i in range(groups * tr.ne)); -1]
    R.heat |> resize(tr.layers * tr.ne)
    R.rows |> resize(tr.layers)
    g_slide_budget = int64(cfg.slide_kb) * 1024l
    var seqs = 0
    var tokens = 0l
    var first_routed = -1
    for (r in tr.recs) {
        if (r.layer == RDEC_TRACE_PROMPT_MARK) {
            seqs++
            continue
        }
        if (r.rows == 1) {
            if (first_routed < 0) {
                first_routed = r.layer
            }
            let first = r.layer == first_routed
            tokens += first ? 1l : 0l
            sim_decode_step(R, r.layer, r.ids, tr.k, first)
        } else {
            sim_window_step(R, r.layer, r.ids, r.rows, tr.k)
        }
    }
    let steps = max(tokens, 1l)
    var quant = 0l
    var window = 0l
    for (L in R.lanes) {
        for (k in range(3)) {
            quant += L.full[k]
            window += L.win[k]
        }
    }
    var live = 0
    for (L in R.lanes) {
        live += sim_q_n(L)
    }
    let hits = R.hits[0] + R.hits[1] + R.hits[2] + R.hits[3]
    let picks = R.picks[0] + R.picks[1] + R.picks[2] + R.picks[3]
    print("hot_pool_sim {cfg.trace}: {tr.layers} routed layers, {tr.ne} experts, k {tr.k}, {seqs} sequences, {tokens} decode tokens, {length(tr.recs)} records\n")
    let lent = cfg.no_window ? 0l : window >> 20l
    print("  ring {cfg.ring_shape}: {length(R.lanes)} lanes, quant rings {quant >> 20l} MB, {lent} MB of them a prompt's window; keep {cfg.keep}, {cfg.offers} offers a layer's step, move budget {cfg.slide_kb} KiB, gain {cfg.gain}, decay {cfg.decay}, {cfg.prompt_heat ? "the prompt feeds the heat" : "decode alone feeds the heat"}, a window of {cfg.device_rows} rows or more on the device\n")
    print("  decode picks on the device: {hits} of {picks} ({double(hits) * 100.0lf / double(max(picks, 1l)):.1f}%); the best fixed set of this trace: {best_fixed(tr, R):.1f}%\n")
    var names <- ["1-64", "65-128", "129-256", "later"]
    let by = build_string() $(var w) {
        for (b in range(4)) {
            if (R.picks[b] > 0l) {
                w |> write("{names[b]}: {double(R.hits[b]) * 100.0lf / double(R.picks[b]):.1f}%  ")
            }
        }
    }
    print("  by the token's place after its prompt: {by}\n")
    print("  over the link, decode: {double(R.offers) / double(steps):.1f} offers a token, {double(R.landed) / double(steps):.1f} landed ({double(R.land_bytes >> 20l) / double(steps):.0f} MB), {double(R.refused) / double(steps):.1f} refused\n")
    print("  moved on the card, decode: {double(R.slides) / double(steps):.1f} experts a token ({double(R.slide_bytes >> 20l) / double(steps):.0f} MB a token, the windows' moves among the bytes); dropped for an offer: {double(R.evicted) / double(steps):.1f} a token\n")
    print("  prompts: {R.holds}, {R.hold_gone / max(R.holds, 1l)} experts leave at a prompt's start; a prompt lands {R.win_lands / max(R.holds, 1l)} experts ({(R.win_bytes / max(R.holds, 1l)) >> 20l} MB) and finds {R.win_found / max(R.holds, 1l)} in the ring; {live} experts in the ring at the end\n")
    return 0
}

//! the `--policy` word as the enum; any other word is a usage error
def policy_of(word : string) : Policy {
    if (word == "heat") {
        return Policy.heat
    } elif (word == "lru") {
        return Policy.lru
    } elif (word == "lfu") {
        return Policy.lfu
    }
    panic("hot_pool_sim: --policy {word} is not heat, lru or lfu")
}

[export]
def main : int {
    var cfg = Args()
    let rc = parse_args_with_help(cfg, "hot_pool_sim")
    return rc if (rc >= 0)
    g_cfg = cfg
    g_policy = policy_of(cfg.policy)
    var tr <- read_trace(cfg.trace)
    if (!empty(cfg.ring_shape)) {
        g_keep = keep_of(cfg.keep)
        return run_ring(tr, cfg)
    }
    var layers : array<Layer>
    layers |> resize(tr.layers)
    for (L in layers) {
        layer_init(L, tr.ne, cfg.slots)
    }
    var seqs = 0
    var tokens = 0l
    var first_routed = -1   // the first routed layer the trace carries: a token is one decode record of it (a dense lead leaves layer 0 out)
    for (r in tr.recs) {
        if (r.layer == RDEC_TRACE_PROMPT_MARK) {
            seqs++
            if (cfg.reset_per_seq) {
                for (L in layers) {
                    layer_init(L, tr.ne, cfg.slots)
                }
            }
            continue
        }
        if (int64(r.rows) < RDEC_HOT_WINDOW_MIN) {
            for (row in range(r.rows)) {
                var inscope ids <- [for (j in range(tr.k)); r.ids[row * tr.k + j]]
                decode_step(layers[r.layer], ids, tr.k)
                if (first_routed < 0) {
                    first_routed = r.layer
                }
                tokens += r.layer == first_routed ? 1l : 0l
            }
        } else {
            window_step(layers[r.layer], r.ids, r.rows * tr.k, r.rows)
        }
    }
    var hits = 0l
    var picks = 0l
    var places = 0l
    var whits = 0l
    var wrows = 0l
    for (L in layers) {
        hits += L.hits
        picks += L.picks
        places += L.places
        whits += L.window_hits
        wrows += L.window_rows
    }
    let steps = max(tokens, 1l)
    print("hot_pool_sim {cfg.trace}: {tr.layers} routed layers, {tr.ne} experts, k {tr.k}, {seqs} sequences, {tokens} decode tokens, {length(tr.recs)} records\n")
    print("  policy {cfg.policy} slots {cfg.slots} decay {cfg.decay} hyst {cfg.hyst} swaps {cfg.swaps} fills {cfg.fills} window-swaps {cfg.window_swaps}\n")
    let landing = cfg.async ? "a placement serving from the next step" : "a placement serving its own step"
    print("  decode picks on the device: {hits} of {picks} ({double(hits) * 100.0lf / double(max(picks, 1l)):.1f}%), {landing}; window rows {whits} of {wrows} ({double(whits) * 100.0lf / double(max(wrows, 1l)):.1f}%)\n")
    print("  over the link: {places} placements, the windows' among them ({double(places) / double(steps):.1f} a decode token, {double(places) * double(cfg.expert_kb) / 1024.0lf / double(steps):.0f} MB a decode token at {cfg.expert_kb} KiB an expert)\n")
    if (cfg.per_layer) {
        let line = build_string() $(var w) {
            for (l in range(length(layers))) {
                let pct = layers[l].picks > 0l ? int(double(layers[l].hits) * 100.0lf / double(layers[l].picks)) : 0
                w |> write("{l}:{pct}% ")
            }
        }
        print("  per layer: {line}\n")
    }
    return 0
}
