options gen2
options stack = 524288
options _dasllama_internal = true   // the engine's trace and pool constants: an instrument, not a user of the facade

// The hot expert pool's offline instrument: a routed pick trace (`DASLLAMA_MOE_TRACE`, the host expert steps of a serving run -
// a layer, its rows, k expert ids and weights a row, a mark at each prompt that starts at position 0) replayed through a pool
// policy, per layer, at a slot count; the hit share of the decode picks, the placements, and a token wall modeled from the measured
// costs. A policy that wins here earns the live run; the live run's per-layer profile (DASLLAMA_GPU_PROF) is its cross-check.
//
//   daslang -jit modules/dasLLAMA/harness/hot_pool_sim.das -- <trace.moet> [--slots 32] [--policy heat|lru|lfu] [--decay 256]
//       [--hyst 2.0] [--swaps 1] [--fills 2] [--window-swaps 8] [--device-us 22000] [--miss-us 72] [--place-us 840] [--reset-per-seq]
//       [--async [--place-host-us 570] [--place-link-us 172]] [--per-layer]
//
// `--ring-mb N` replays the trace through the ring cache instead: one byte ring every layer shares, an expert landed at its
// head and the oldest entries run over, an entry worth keeping (`--carry`) copied forward on the device in place of the drop.
//       --ring-mb 5750 [--layer-kb a,b,...| --expert-kb 2476] [--carry none|decode|any|late [--late-rows 256]] [--blind]
//       [--lend-kb-row 900] [--swaps 0]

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

    @clarg_doc = "The token's device wall, us (the zen2's 5060 Ti: 22000 a plain token)"
    device_us : int = 22000

    @clarg_doc = "A miss's host expert sum, us (72 on the zen2)"
    miss_us : int = 72

    @clarg_doc = "A placement's gather + upload, us (840 on the zen2), on the token's path"
    place_us : int = 840

    @clarg_doc = "The async placement model instead: a placement costs `place-host-us` on the token's path (the host's layout gather; 0 with a device-layout mirror of the experts in host memory) and `place-link-us` of link time that overlaps the device's wall - the token is the longer of the compute path and the link's queue"
    async : bool = false

    @clarg_doc = "async: a placement's host work on the token's path, us (570 the layout gather; 0 with a device-layout mirror)"
    place_host_us : int = 570

    @clarg_doc = "async: a placement's link time, us (2.25 MB over PCIe 4.0 x8 at 13 GB/s: 172)"
    place_link_us : int = 172

    @clarg_doc = "Empty the pool at every sequence mark (a fresh process a prompt); default: the pool persists as the serving process does"
    reset_per_seq : bool = false

    @clarg_doc = "Print every layer's hit share"
    per_layer : bool = false

    @clarg_doc = "The ring cache instead of the per-layer pool: one ring of this many megabytes every layer shares (0 = the pool). An expert a decode step or a prompt window misses lands at the head; the oldest entries are run over. `--swaps` is then the misses a layer's decode step lands (0 = every one)"
    ring_mb : int = 0

    @clarg_doc = "ring: an expert's bytes in the ring, in KiB, every layer alike (the Flash-Next Coder's mean with its scale shadows: 2476)"
    expert_kb : int = 2476

    @clarg_doc = "ring: an expert's bytes a routed layer, in KiB, a comma list in layer order; replaces --expert-kb"
    layer_kb : string = ""

    @clarg_doc = "ring: which entries the head carries forward instead of dropping - none (first in, first out), decode (picked by a decode step since it landed or was last carried), any (picked by a decode step or a window), late (a decode step, or one of a window's last --late-rows rows)"
    carry : string = "decode"

    @clarg_doc = "ring, carry late: the rows at a window's end whose picks count"
    late_rows : int = 256

    @clarg_doc = "ring: a prompt window lands every expert of its layer, picked or not (the sweep issued ahead of the picks); default: the picked ones"
    blind : bool = false

    @clarg_doc = "ring: the ring's bytes a prompt window borrows for its scratch, KiB a row (the Flash-Next Coder: 900); they come back at the first decode step after it. 0 = the scratch lives outside the ring"
    lend_kb_row : int = 0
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

enum Carry {
    none
    decode
    any
    late
}

struct RingEntry {
    layer : int = -1
    expert : int
    bytes : int64
    landed : int   //! the step it landed at: a hit from the step after
    picked : bool  //! picked, by the carry rule's count, since it landed or was last carried
}

//! the ring cache: its entries in landing order from `tail`, each (layer, expert)'s entry, the bytes held and the cap in force
struct Ring {
    cap, cap_now, used : int64
    q : array<RingEntry>
    tail : int
    at : array<int>
    ne : int
    live : int
    bytes : array<int64>   //! [layers] an expert's bytes
    hits, picks, places, placed_bytes, carries, carried_bytes : int64
    window_need, window_have, window_bytes, window_layers : int64
    lent_max : int64
}

var g_carry = Carry.decode
var g_step = 0
var g_prot_a = -1   //! the layers a window is reading: their entries are never dropped
var g_prot_b = -1

def carry_of(word : string) : Carry {
    if (word == "none") {
        return Carry.none
    } elif (word == "decode") {
        return Carry.decode
    } elif (word == "any") {
        return Carry.any
    } elif (word == "late") {
        return Carry.late
    }
    panic("hot_pool_sim: --carry {word} is not none, decode, any or late")
}

//! the queue's dead head dropped once it is the longer half
def ring_compact(var R : Ring) {
    return if (R.tail < 8192 || R.tail * 2 < length(R.q))
    var q : array<RingEntry>
    q |> reserve(length(R.q) - R.tail + 1024)
    for (i in range(R.tail, length(R.q))) {
        continue if (R.q[i].layer < 0)
        R.at[R.q[i].layer * R.ne + R.q[i].expert] = length(q)
        q |> push(R.q[i])
    }
    R.q <- q
    R.tail = 0
}

//! room for `bytes` more under the cap in force: the oldest entries dropped, the kept ones carried to the head
def ring_room(var R : Ring; bytes : int64) {
    var carried = 0
    while (R.used + bytes > R.cap_now) {
        if (R.tail >= length(R.q)) {
            panic("hot_pool_sim: the ring of {R.cap_now >> 20l} MB holds no room for {bytes} bytes")
        }
        var e = R.q[R.tail]
        R.q[R.tail].layer = -1
        R.tail++
        continue if (e.layer < 0)
        let key = e.layer * R.ne + e.expert
        let prot = e.layer == g_prot_a || e.layer == g_prot_b
        if (prot || (e.picked && g_carry != Carry.none)) {
            if (carried > R.live) {
                panic("hot_pool_sim: the ring of {R.cap_now >> 20l} MB is all in use by the window's two layers")
            }
            carried++
            e.picked = false
            R.at[key] = length(R.q)
            R.q |> push(e)
            R.carries++
            R.carried_bytes += e.bytes
        } else {
            R.at[key] = -1
            R.used -= e.bytes
            R.live--
        }
    }
    ring_compact(R)
}

def ring_land(var R : Ring; layer, expert : int) {
    let bytes = R.bytes[layer]
    ring_room(R, bytes)
    R.at[layer * R.ne + expert] = length(R.q)
    R.q |> push(RingEntry(layer = layer, expert = expert, bytes = bytes, landed = g_step, picked = false))
    R.used += bytes
    R.live++
    R.places++
    R.placed_bytes += bytes
}

//! a decode step's picks of one layer: a hit is an entry landed before this step; the misses land, `--swaps` of them at most
def ring_decode_step(var R : Ring; layer : int; ids : array<int>; k : int) {
    g_step++
    g_prot_a = -1
    g_prot_b = -1
    R.cap_now = R.cap   // the prompt's scratch came back
    var budget = g_cfg.swaps > 0 ? g_cfg.swaps : k
    for (j in range(k)) {
        let at = R.at[layer * R.ne + ids[j]]
        if (at >= 0 && R.q[at].landed < g_step) {
            R.hits++
            R.q[at].picked = true
        }
    }
    R.picks += int64(k)
    for (j in range(k)) {
        break if (budget == 0)
        continue if (R.at[layer * R.ne + ids[j]] >= 0)
        ring_land(R, layer, ids[j])
        budget--
    }
}

//! a prompt window of `rows` rows on one layer: the ring lends the window's scratch, the layer's needed experts not in the ring land
def ring_window_step(var R : Ring; layer : int; ids : array<int>; rows, k : int) {
    g_step++
    g_prot_b = g_prot_a
    g_prot_a = layer
    let lent = int64(rows) * int64(g_cfg.lend_kb_row) * 1024l
    R.lent_max = max(R.lent_max, lent)
    R.cap_now = R.cap - lent
    var need : array<bool>
    need |> resize(R.ne)
    for (j in range(rows * k)) {
        need[ids[j]] = true
    }
    for (e in range(R.ne)) {
        continue if (!need[e] && !g_cfg.blind)
        R.window_need++
        if (R.at[layer * R.ne + e] >= 0) {
            R.window_have++
        } else {
            ring_land(R, layer, e)
            R.window_bytes += R.bytes[layer]
        }
    }
    R.window_layers++
    let first = g_carry == Carry.any ? 0 : (g_carry == Carry.late ? max(rows - g_cfg.late_rows, 0) : rows)
    for (j in range(first * k, rows * k)) {
        let at = R.at[layer * R.ne + ids[j]]
        if (at >= 0) {
            R.q[at].picked = true
        }
    }
    delete need
}

//! the trace through the ring cache, and its report
def run_ring(tr : Trace; cfg : Args) : int {
    var R : Ring
    R.ne = tr.ne
    R.cap = int64(cfg.ring_mb) << 20l
    R.cap_now = R.cap
    R.at |> resize(tr.layers * tr.ne)
    for (a in R.at) {
        a = -1
    }
    R.bytes |> resize(tr.layers)
    var listed <- split(cfg.layer_kb, ",")
    if (!empty(cfg.layer_kb) && length(listed) != tr.layers) {
        panic("hot_pool_sim: --layer-kb names {length(listed)} layers, the trace has {tr.layers}")
    }
    for (l in range(tr.layers)) {
        R.bytes[l] = int64(empty(cfg.layer_kb) ? cfg.expert_kb : to_int(listed[l])) * 1024l
    }
    var seqs = 0
    var tokens = 0l
    var first_routed = -1
    for (r in tr.recs) {
        if (r.layer == RDEC_TRACE_PROMPT_MARK) {
            seqs++
            continue
        }
        if (int64(r.rows) < RDEC_HOT_WINDOW_MIN) {
            for (row in range(r.rows)) {
                var inscope ids <- [for (j in range(tr.k)); r.ids[row * tr.k + j]]
                ring_decode_step(R, r.layer, ids, tr.k)
                if (first_routed < 0) {
                    first_routed = r.layer
                }
                tokens += r.layer == first_routed ? 1l : 0l
            }
        } else {
            ring_window_step(R, r.layer, r.ids, r.rows, tr.k)
        }
    }
    let steps = max(tokens, 1l)
    let misses = R.picks - R.hits
    var mean = 0l
    for (b in R.bytes) {
        mean += b
    }
    mean /= int64(tr.layers)
    let dec_places = R.places - (R.window_need - R.window_have)
    let path_us = double(cfg.device_us) + double(misses) * double(cfg.miss_us) / double(steps)
    let link_us = double(dec_places) * double(cfg.place_link_us) / double(steps)
    print("hot_pool_sim {cfg.trace}: {tr.layers} routed layers, {tr.ne} experts, k {tr.k}, {seqs} sequences, {tokens} decode tokens, {length(tr.recs)} records\n")
    let windows = cfg.blind ? "blind" : "picked"
    let landed = cfg.swaps > 0 ? "{cfg.swaps}" : "every"
    print("  ring {cfg.ring_mb} MB = {R.cap / mean} experts of {tr.layers * tr.ne} at the mean {mean >> 10l} KiB, carry {cfg.carry}, {windows} windows, lend {cfg.lend_kb_row} KiB a row (the most lent {R.lent_max >> 20l} MB), {landed} miss a layer's step landed\n")
    print("  decode picks on the device: {R.hits} of {R.picks} ({double(R.hits) * 100.0lf / double(max(R.picks, 1l)):.1f}%), {double(dec_places) / double(steps):.1f} placements a token\n")
    print("  modeled token: {max(path_us, link_us) / 1000.0lf:.1f} ms = max(device {double(cfg.device_us) / 1000.0lf:.1f} + misses {double(misses) * double(cfg.miss_us) / double(steps) / 1000.0lf:.1f}, link {link_us / 1000.0lf:.1f}) -> {1.0e6lf / max(path_us, link_us):.1f} tok/s\n")
    print("  windows: {R.window_have} of {R.window_need} needed experts already in the ring ({double(R.window_have) * 100.0lf / double(max(R.window_need, 1l)):.1f}%), {R.window_bytes / max(R.window_layers, 1l) >> 20l} MB landed a window layer (a whole layer {mean * int64(tr.ne) >> 20l} MB)\n")
    print("  carried forward on the device: {R.carries} entries, {R.carried_bytes >> 20l} MB in all\n")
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
    if (cfg.ring_mb > 0) {
        g_carry = carry_of(cfg.carry)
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
    let misses = picks - hits
    let steps = max(tokens, 1l)
    var per_token_us = double(cfg.device_us) + double(misses) * double(cfg.miss_us) / double(steps) + double(places) * double(cfg.place_us) / double(steps)
    var link_us = 0.0lf
    if (cfg.async) {
        let path_us = double(cfg.device_us) + double(misses) * double(cfg.miss_us) / double(steps) + double(places) * double(cfg.place_host_us) / double(steps)
        link_us = double(places) * double(cfg.place_link_us) / double(steps)
        per_token_us = max(path_us, link_us)
    }
    print("hot_pool_sim {cfg.trace}: {tr.layers} routed layers, {tr.ne} experts, k {tr.k}, {seqs} sequences, {tokens} decode tokens, {length(tr.recs)} records\n")
    print("  policy {cfg.policy} slots {cfg.slots} decay {cfg.decay} hyst {cfg.hyst} swaps {cfg.swaps} fills {cfg.fills} window-swaps {cfg.window_swaps}\n")
    print("  decode picks on the device: {hits} of {picks} ({double(hits) * 100.0lf / double(max(picks, 1l)):.1f}%), {places} placements ({double(places) / double(steps):.2f} a token); window rows {whits} of {wrows} ({double(whits) * 100.0lf / double(max(wrows, 1l)):.1f}%)\n")
    if (cfg.async) {
        print("  modeled token (async placements): {per_token_us / 1000.0lf:.1f} ms = max(device {double(cfg.device_us) / 1000.0lf:.1f} + misses {double(misses) * double(cfg.miss_us) / double(steps) / 1000.0lf:.1f} + placements' host {double(places) * double(cfg.place_host_us) / double(steps) / 1000.0lf:.1f}, link {link_us / 1000.0lf:.1f}) -> {1.0e6lf / per_token_us:.1f} tok/s\n")
    } else {
        print("  modeled token: {per_token_us / 1000.0lf:.1f} ms = device {double(cfg.device_us) / 1000.0lf:.1f} + misses {double(misses) * double(cfg.miss_us) / double(steps) / 1000.0lf:.1f} + placements {double(places) * double(cfg.place_us) / double(steps) / 1000.0lf:.1f} -> {1.0e6lf / per_token_us:.1f} tok/s\n")
    }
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
