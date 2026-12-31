options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_vulkan_mul shared public

require dasllama/dasllama_env   // PF_ROWS_WIDE
require dasllama/dasllama_lint public
require dasllama/dasllama_gpu_kernels_common   // GkAddRmsArgs
require dasllama/dasllama_gpu_kernels_discrete
require dasllama/dasllama_common   // keep_vulkan_races
require dasllama/dasllama_gpu_knee
require dasllama/dasllama_gpu_math   // ar_epilogue_wgs
require dasllama/dasllama_gpu_planes public
require dasllama/dasllama_gpu_rail   // RailBuf
require dasllama/dasllama_gpu_tier   // plan_room
require dasllama/dasllama_gemm_schema   // dev_rows_bytes
require dasllama/dasllama_kqformat
require dasllama/dasllama_vulkan_classes public
require dasllama/dasllama_vulkan_common public
require daslib/math_boost   // round_up
require daslib/strings_boost   // join
require math
require vulkan

//! A Vulkan driver's weights on the card, and the multiply every driver records over them: `dasllama_cuda_mul`'s calls, for a
//! command being recorded in place of a stream. A place in card memory is a `RailBuf`: a buffer, a stretch of it, and the bit that
//! tells two launches they meet there, from which the barriers come. No call asks a driver to know a format:
//!
//!     var k <- make_vul_kit(2048l)                                // the card, the rows of a prefill window
//!     let lay <- lay_dev_planes(sizes, VUL_SLAB)                  // where each plane goes
//!     var w <- vul_weights(lay.slabs, lay.bytes)                  // a buffer for each slab
//!     put_vul_plane(w, lay.planes[i], quants, scales)             // `bake_dev_plane`'s bytes
//!     let m <- vul_mul(k, w, [q, v])                              // planes that multiply one x, at load
//!     land_vul_kit(k)                                             // after the last of them
//!     refuse_mul(k, m, 8l), refuse_norm(n)                        // why they cannot be served, "" = they can
//!     let to = take_x(b, rows, n, mul_forms(m, run))              // room for x in the forms the pass reads
//!     var s = VulCmd(raw = raw, h = cmd_open(raw, true))
//!     norm_rows(s, x, VUL_NONE, norm, n, run, eps, forms, to)     // the launch ahead writes those forms
//!     run_mul(s, k, m, run, to, ys, scratch)                      // scratch: mul_scratch(k, m) bytes, one for all
//!
//! A model on the card does all of it but the first call inside `vk_as(k.own) $ { ... }`, whatever buffers it makes beside included:
//! those are then its own, go with the kit, and outlive a drop of the shared engine's model.
//!
//! A pass recorded at load and thrown away makes every kernel it needs; `s.gone` then names those the card would not take, `s.slow`
//! those of them that others do the work of.

let VUL_SLAB = 1_073_741_824ul      //!< the most of one buffer weights go in: every card binds and allocates as much. An image is laid out for it: its `ImageKind` names it
let VUL_NONE = RailBuf()

//! a command being recorded
struct VulCmd {
    raw : VkCommandBuffer
    h : VkHaz
    gone : table<string>            //!< kernels the card did not take: their launches are not in the command
    slow : table<string>            //!< ... and those whose work more launches do
}

def private ready(var s : VulCmd; made : bool; kernel : string; f : KqFmt = KqFmt.q8) : bool {
    if (!made) {
        s.gone |> insert("{f} {kernel}")
    }
    return made
}

//! whether one launch does what `kernel` would, or several do
def private fused(var s : VulCmd; made : bool; kernel : string) : bool {
    if (!made) {
        s.slow |> insert("the card takes no kernel for {kernel} in one launch: several do it")
    }
    return made
}

//! card memory for weights, a buffer for each slab
struct VulWeights {
    bufs : array<uint64>
    ends : array<uint64>            //!< where slab i ends in the layout; it starts where the one ahead does
}

def finalize(var w : VulWeights) {
    if (g_gpu != null) {
        for (b in w.bufs) {
            release_device_buf(b)
        }
    }
    delete w.bufs
    delete w.ends
}

//! room for `bytes` cut at `slabs`; no buffers = the card has not that much
def vul_weights(slabs : array<uint64>; bytes : uint64) : VulWeights {
    var w = VulWeights()
    w.bufs |> reserve(length(slabs))
    w.ends |> reserve(length(slabs))
    for (at, i in slabs, count()) {
        let end = i + 1 < length(slabs) ? slabs[i + 1] : bytes
        let buf = make_device_buf(int64(max(end - at, 256ul)), [soft = true, weights = true])
        if (buf == 0ul) {
            delete w
            return <- w
        }
        w.bufs |> push(buf)
        w.ends |> push(end)
    }
    return <- w
}

//! the slab byte `at` of the layout is in
def slab_of(w : VulWeights; at : uint64) : int {
    for (end, i in w.ends, count()) {
        if (at < end) return i
    }
    panic("dasLLAMA vulkan: byte {int64(at)} is past the weights")
}

//! `bytes` from `at` of the layout
def seat_of(w : VulWeights; at : uint64; bytes : int64) : RailBuf {
    let i = slab_of(w, at)
    return RailBuf(dev = w.bufs[i], bytes = bytes, off = int64(at - (i > 0 ? w.ends[i - 1] : 0ul)))
}

//! a load's: what a step feeds goes by a call buffer
[cold_path]
def put_bytes(to : RailBuf; from : uint8 const?) {
    upload_region_at(to.dev, to.off, from, to.bytes)
}

typedef PlaneSeats = tuple<quants : RailBuf; scales : RailBuf>

def plane_seats(w : VulWeights; p : DevPlane) : PlaneSeats {
    let bytes = dev_rows_bytes(p.fmt, p.n, p.d)
    return (quants = seat_of(w, p.quants, bytes.q), scales = seat_of(w, p.scales, bytes.s))
}

//! a baked plane's bytes onto the card
def put_vul_plane(w : VulWeights; p : DevPlane; quants, scales : uint8 const?) {
    let to = plane_seats(w, p)
    put_bytes(to.quants, quants)
    put_bytes(to.scales, scales)
}

//! the card and the small tables the multiplies' launches read
struct VulKit {
    err : string                    //!< why the card does not serve; "" = it does
    window : int64                  //!< the most rows of a prefill window
    split_most : int64              //!< the most bytes of partial sums a multiply takes
    words : array<uint>             //!< the table, until it is on the card
    @do_not_delete own : VkOwned?   //!< all its model has on the card: made with the kit, gone with it
    raced : int                     //!< the races this kit had to run
    knees : int64[KQ_FMT_COUNT]     //!< how a format's short windows split (`vk_split_k_tgs`), which `settle_split` fills in
    settled : uint64                //!< a bit a format whose knee it has
    maps : array<int64>             //!< for every 32 rows a window may have, the workgroups its launches take; once landed, the word their map starts at
    tables : RailBuf
}

let private LINE_WORDS = 64l            //!< a launch reads the table from a whole one of these: 256 bytes, the most a card asks an offset to be a multiple of

def private padded_words(words : int64) : int64 => round_up(words, LINE_WORDS)

//! a tile's record for every 32 rows a window may have: its first block, its first row, its rows
def private record_of(rows : int64) : int64 => rows / 32l - 1l

//! the words of a plane that is a launch's own: block 0 of it, block 0 of x
def private pair_at(k : VulKit) : int64 => padded_words(k.window / 32l * 4l)

//! a counter the fused residual step counts its workgroups with, and leaves at zero
def private count_at(k : VulKit) : int64 => pair_at(k) + LINE_WORDS

def private line_of(k : VulKit; word : int64) : RailBuf => RailBuf(dev = k.tables.dev, bytes = LINE_WORDS * 4l, off = word * 4l)

let VUL_RACE_ROOM = 2ul * uint64(KNEE_DISCRETE_RING_BYTES)

//! the card has `room` bytes free for a race's planes; false = it has not, and the next model asks again
def private room_to_race(room : uint64) : bool {
    return true if (vul_plan_room() >= room)
    to_log(LOG_WARNING, "SLOW PATH vulkan: the card has no {room >> 20ul} MB free to race its picks in, the defaults serve\n")
    return false
}

//! the card's shared picks raced and on record; false = no `room` for it or a model that goes by them, and they read as they did
def vul_race_picks(room : uint64 = VUL_RACE_ROOM) : bool {
    if (vk_picks_in_use()) {
        to_log(LOG_WARNING, "SLOW PATH vulkan: another model on the card goes by its picks, so their race waits for a load with none beside it; the defaults serve\n")
        return false
    }
    return false if (!room_to_race(room))
    vk_race_picks()
    return true
}

//! `vk_split_knee_race` of `f`; false = the card has no `room` for it, and `vk_split_k_tgs` answers with Q8_0's
def vul_race_split_of(f : KqFmt; room : uint64 = VUL_RACE_ROOM) : bool {
    return false if (!room_to_race(room))
    vk_aside() {
        set_vk_split_k_tgs(f, vk_split_knee_race(f))
    }
    to_log(LOG_INFO, "dasLLAMA vulkan: short-window knee of {f} is {vk_split_k_tgs(f)}\n")
    return true
}

def make_vul_kit(window : int64) : VulKit {
    var k = VulKit(window = padded_rows(window))
    let absent = vulkan_absent()
    if (!empty(absent) || !vk_moe_init()) {
        k.err = "no Vulkan card came up{empty(absent) ? "" : ": "}{absent}"
        return <- k
    }
    if (g_gpu.storage_align > LINE_WORDS * 4l) {
        k.err = "the card reads buffers from every {g_gpu.storage_align} bytes, and planes stand on every {LINE_WORDS * 4l}"
        return <- k
    }
    if (vk_picks_unraced() && vul_race_picks()) {
        k.raced++
    }
    k.own = vk_new_owner()
    vk_as(k.own) $ {
        kq_grid_dev()
    }
    k.split_most = min(cm2_split_bytes(), vk_max_storage_range())
    if (cm2_splitk_env() > 1l) {
        to_log(LOG_INFO, "dasLLAMA vulkan: DASLLAMA_CM2_SPLITK={cm2_splitk_env()} is taken as far as {k.split_most >> 10l} KB of partial sums go\n")
    }
    k.maps |> resize(k.window / 32l)
    k.words |> resize(count_at(k) + LINE_WORDS)
    for (i in range64(k.window / 32l)) {
        k.words[i * 4l + 2l] = uint((i + 1l) * 32l)
    }
    return <- k
}

//! the settings that name kernels a prompt's rows or a step's are multiplied with, "" = none is set: a race of the two is then theirs and not the card's
def vul_multiply_settings : string {
    let swaps = vk_kernel_settings()
    return join([for (name, set in [swaps, "DASLLAMA_VK_ALT_STAMPS", "DASLLAMA_CM2_TILE", "DASLLAMA_CM2_SPLITK"],
        [!empty(swaps), vk_alt_pinned(), cm2_tile_env() > 0l, cm2_splitk_env() > 0l]); name; where set], ", ")
}

//! the card memory a driver may plan with now, once the device is up: what the OS and the card's own budget leave, less a reserve
def vul_plan_room : uint64 {
    let pinned = gpu_want_vram_mb() > 0l
    let room = plan_room(carved_budget(), pinned, pinned ? (budget = 0l, usage = 0l, adapter_dedicated = 0l, adapter_shared = 0l) : vk_os_memory_now())
    return uint64(max(room.usable - g_gpu.own_dev_bytes, 0l))
}

def finalize(var k : VulKit) {
    vk_drop_owner(k.own)
    delete k.words
    delete k.maps
}

//! the table onto the card: no multiply is recorded before it, and none is made after it. "" = it is there
def land_vul_kit(var k : VulKit) : string {
    if (k.raced > 0) {
        let set = vk_kernel_settings()
        say_load_races("vulkan", k.raced, empty(set) ? keep_vulkan_races() : "", set)
    }
    var words = long_length(k.words)
    for (m in k.maps) {
        words += m
    }
    k.words |> reserve(words)
    for (m, i in k.maps, count()) {
        let groups = m
        m = long_length(k.words)
        k.words |> resize(m + groups)
        for (g in range64(groups)) {
            k.words[m + g] = uint(i)
        }
    }
    vk_as(k.own) $ {
        k.tables = RailBuf(dev = make_device_buf(words * 4l, [soft = true]), bytes = words * 4l)
        if (k.tables.dev != 0ul) {
            put_bytes(k.tables, unsafe(addr<uint8 const?>(k.words[0])))
        }
    }
    return "no room for the multiplies' tables" if (k.tables.dev == 0ul)
    delete k.words
    return ""
}

//! planes that multiply the same rows of `n` values; `join.pairs` stand at word `pairs` of the kit's table
struct VulMul {
    n : int64
    planes : array<DevPlane>
    seats : array<PlaneSeats>
    join : DevJoin
    whole : PlaneSeats              //!< the joined planes', all of them
    pairs : int64
    steps_only : bool               //!< no prompt's window is multiplied: what only a window needs is not raced, laid out or asked for
}

def private join_planes(var k : VulKit; var m : VulMul) {
    m.join <- join_dev_planes(m.planes)
    return if (empty(m.join.pairs))
    m.whole = m.seats[m.join.first]
    for (s in m.seats) {
        m.whole.quants.bytes = max(m.whole.quants.bytes, s.quants.off + s.quants.bytes - m.whole.quants.off)
        m.whole.scales.bytes = max(m.whole.scales.bytes, s.scales.off + s.scales.bytes - m.whole.scales.off)
    }
    m.pairs = long_length(k.words)
    k.words |> push_from(m.join.pairs)
    k.words |> resize(padded_words(long_length(k.words)))
}

//! the short windows of `f` go by the race of its own tile, run now where none of this card's is on record
def private settle_split(var k : VulKit; f : KqFmt) {
    let bit = 1ul << uint64(int(f))
    return if ((k.settled & bit) != 0ul)
    k.settled |= bit
    if (g_gpu.coopmat_mode == COOPMAT_CM2 && !vk_split_raced(f) && vul_race_split_of(f)) {
        k.raced++
    }
    k.knees[int(f)] = vk_split_k_tgs(f)
}

//! made at load, before `land_vul_kit`. `steps_only` = by a model that gives these planes no prompt's window, only steps
def vul_mul(var k : VulKit; w : VulWeights; planes : array<DevPlane>; steps_only : bool = false) : VulMul {
    var m = VulMul(n = planes[0].n, planes := planes, seats <- [for (p in planes); plane_seats(w, p)], steps_only = steps_only)
    join_planes(k, m)
    return <- m if (steps_only)
    for (p in planes) {
        settle_split(k, p.fmt)
    }
    each_run(window_rows(k.window)) $(run) {
        for (i in range(length(planes))) {
            let p = window_plan(k, m, i, run)
            let at = record_of(p.rows)
            k.maps[at] = max(k.maps[at], p.groups)
        }
    }
    return <- m
}

//! how a plane multiplies a window's rows
struct private VulWindow {
    half : bool                     //!< by the matrix cores, over halves; else by the integer units, over quants
    rows : int64                    //!< the rows of x the launch multiplies: the window's, up to whole 32s
    groups : int64
    tile : int64                    //!< the matrix tile's rows of x
    ways : int64                    //!< shares x's values are cut in, each summed on its own
    share : int64
    kernel : int                   //!< the Q8_0 kernel over quants
    cores : bool                   //!< Q4_0's over quants is the one on matrix cores
}

def private window_plan(k : VulKit; m : VulMul; i : int; run : MulRun) : VulWindow {
    let p & = unsafe(m.planes[i])
    let f = int(p.fmt)
    var w = VulWindow(half = pf_f16_feed(f), rows = round_up(run.rows, 32l), ways = 1l)
    if (w.half) {
        var beside = 0l
        for (q, j in m.planes, count()) {
            beside += j != i ? cm2_tiles(q.d, w.rows) : 0l
        }
        let pick = cm2_gemm_pick(p.d, w.rows, p.n, beside, k.split_most, k.knees[f], true)
        w.tile = pick.tc
        w.ways = pick.nsplit
        w.share = pick.ksplit
        w.groups = cm2_tiles_at(p.d, w.rows, w.tile) * w.ways
        return w
    }
    let edge = batch_tile_edges(f, p.d, w.rows)
    w.kernel = q8_batch_cls_variant(edge.tile, q8_batch_aligned(p.d, w.rows))
    w.cores = kq_batch_q40cm(f)
    w.groups = (p.d + edge.td - 1l) / edge.td * ((w.rows + edge.tc - 1l) / edge.tc)
    return w
}

//! what a window of these rows multiplies by: windows of one way take the same kernels and bindings
def window_way(k : VulKit; m : VulMul; run : MulRun) : string =>
    join([for (i in range(length(m.planes))); way_of(window_plan(k, m, i, run))], " ")

def private way_of(w : VulWindow) : string => "{w.half}:{w.tile}:{w.ways}:{w.kernel}:{w.cores}"

//! forms rows of x are read in
bitfield VulForms {
    floats
    q8
    q8k
    half
}

def private form_of(f : KqFmt; step : bool) : VulForms => !step && pf_f16_feed(int(f)) ? VulForms.half : kq_sb(f) ? VulForms.q8k : VulForms.q8

//! the forms of x the planes read
def mul_forms(m : VulMul; run : MulRun) : VulForms {
    var forms : VulForms
    for (p in m.planes) {
        forms |= form_of(p.fmt, run.step)
    }
    return forms
}

//! the bytes of partial sums any window of these planes takes
def mul_scratch(k : VulKit; m : VulMul) : int64 {
    return 0l if (m.steps_only)
    var bytes = 0l
    each_run(window_rows(k.window)) $(run) {
        for (p, i in m.planes, count()) {
            let w = window_plan(k, m, i, run)
            bytes = max(bytes, w.ways > 1l ? w.ways * w.rows * p.d * 4l : 0l)
        }
    }
    return bytes
}

def private window_ensure(f : KqFmt; w : VulWindow) : bool {
    return cm2_cls_ensure(int(f), w.tile) && (w.ways == 1l || ensure_splitk_reduce_cls()) if (w.half)
    return f == KqFmt.q8 ? q8_batch_cls_ensure(w.kernel) : kq_batch_cls_ensure(int(f), w.cores)
}

//! "" = there is a kernel for every plane, a step of up to `step` rows and any window
def refuse_mul(k : VulKit; m : VulMul; step : int64) : string {
    for (p, s, i in m.planes, m.seats, count()) {
        if (!dev_serves(p.fmt)) return "no Vulkan kernels multiply {p.fmt} weights"
        let unit = kq_unit(kq_sb(p.fmt))
        if (p.n % unit != 0l) return "no Vulkan kernel multiplies rows of {p.n} values by {p.fmt} weights: they go by whole {unit}s"
        if (!vk_range_ok(max(s.quants.bytes, m.whole.quants.bytes))) return "a plane of {s.quants.bytes} bytes is more than the card's kernels reach"
        if (!gemv_cls_ensure(int(p.fmt)) || (step > 1l && !gemv_cls_ensure_n(int(p.fmt), step))) return "the card takes no kernel that multiplies a step's rows by {p.fmt} weights"
        var windows = true
        each_run(window_rows(m.steps_only ? 0l : k.window)) $(run) {        // a window's tile goes by its rows
            windows = windows && window_ensure(p.fmt, window_plan(k, m, i, run))
        }
        if (!windows) return "the card takes no kernel that multiplies a prompt's rows by {p.fmt} weights"
    }
    return ""
}

//! "" = rows of the token table `w` can be read
def refuse_table(f : KqFmt; w : PlaneSeats) : string {
    if (!vk_range_ok(w.quants.bytes)) return "a token table of {w.quants.bytes} bytes is more than the card's kernels reach"
    return emb_cls_ensure(int(f)) ? "" : "the card takes no kernel that reads {f} token rows"
}

//! "" = the card norms rows of `n` values: its kernels keep a whole row in shared memory
def refuse_norm(n : int64) : string {
    let most = row_slab_dim(g_gpu.max_wg_bytes)
    return n > most ? "no Vulkan kernel norms rows of {n} values on this card: up to {most} are normed" : ""
}

//! what a model goes the slow way for on this card, a line each; `s` recorded a pass of every kind
def missing_lines(s : VulCmd) : array<string> {
    var out <- [for (what in keys(s.slow)); what]
    if (!pf_f16_feed(int(KqFmt.q8))) {
        out |> push("the card has no matrix cores its kernels run on: a prompt is multiplied by its integer units")
    } elif (g_gpu.coopmat_mode == COOPMAT_MM && khr_row_stride(0l) == 0l) {
        out |> push("the card takes no kernel that leaves gaps between a prompt's rows: they meet in its cache")
    }
    return <- out
}

//! rows a multiply reads, in the forms the launch ahead wrote
struct VulX {
    floats : RailBuf
    q8 : RailBuf
    q8_scales : RailBuf
    q8k : RailBuf
    q8k_scales : RailBuf
    half : RailBuf
    half_stride : int64             //!< halves from one row to the next
}

//! hands out 256-byte lines of one buffer, each stretch with a bit of its own while there are bits; with no buffer it only counts
struct VulBump {
    dev : uint64
    bytes : int64
    taken : int
}

def take(var b : VulBump; bytes : int64) : RailBuf {
    let r = RailBuf(dev = b.dev, bytes = int64(image_line(uint64(max(bytes, 1l)))), bit = 1u << uint(b.taken % 32), off = b.bytes)
    b.bytes += r.bytes
    b.taken++
    return r
}

def take_floats(var b : VulBump; rows, n : int64) : RailBuf => take(b, rows * n * 4l)

//! `rows` rows of a place from row `at`, `bytes` each
def rows_at(r : RailBuf; at, rows, bytes : int64) : RailBuf => RailBuf(dev = r.dev, bytes = rows * bytes, bit = r.bit, off = r.off + at * bytes)

//! `bytes` from one place to another between two launches
def carry(var s : VulCmd; from, to : RailBuf; bytes : int64) {
    vhz_dep(s.raw, s.h, from.bit, to.bit, true)
    cmd_copy_range(s.raw, from.dev, from.off, to.dev, to.off, bytes)
}

//! x is held as floats too where a form of it is made from them
def private through_floats(x : VulX; forms : VulForms; n : int64) : bool => forms.floats || forms.q8k || (forms.half && x.half_stride != n)

let private Q8_VALUES = kq_elems(KqFmt.q8)      //!< the values one scale of a row in quants stands for
let private Q8K_VALUES = kq_elems(KqFmt.k4)     //!< ... and one of a superblock's

//! Room for `rows` rows of `n` values in each of `forms`, and for the floats the others are made from. `apart` leaves a gap between
//! rows of halves on a card whose kernels read a row a thread: rows a whole page apart meet in its cache
def take_x(var b : VulBump; rows, n : int64; forms : VulForms; apart : bool = false) : VulX {
    var x = VulX(half_stride = apart ? khr_row_stride(n) : n)
    if (through_floats(x, forms, n)) {
        x.floats = take_floats(b, rows, n)
    }
    if (forms.q8) {
        x.q8 = take(b, rows * n)
        x.q8_scales = take_floats(b, rows, n / Q8_VALUES)
    }
    if (forms.q8k) {
        x.q8k = take(b, rows * n)
        x.q8k_scales = take_floats(b, rows, n / Q8K_VALUES)
    }
    if (forms.half) {
        x.half = take(b, (rows + WINDOW_PAD) * x.half_stride * 2l)
    }
    return x
}

//! x's floats into its other `forms`
def convert_rows(var s : VulCmd; x : VulX; forms : VulForms; n : int64; run : MulRun) {
    let values = run.rows * n
    let groups = rq_wgs(false, values)
    if (forms.half) {
        var pc = gk_f16_rows_args(uint(values))
        if (x.half_stride == n) {
            if (ready(s, ensure_tower_clamp_cvt_cls(), "halves")) {
                var at = seat_tower_clamp_cvt_cls(fixed_array(x.floats, x.half))
                enc_tower_clamp_cvt_cls(s.raw, s.h, at, pc, groups)
            }
        } elif (ready(s, ensure_tower_clamp_cvt_s_cls(), "halves apart")) {
            pc.rown = uint(n)
            pc.hxs = uint(x.half_stride)
            var at = seat_tower_clamp_cvt_s_cls(fixed_array(x.floats, x.half))
            enc_tower_clamp_cvt_s_cls(s.raw, s.h, at, pc, groups)
        }
    }
    if (forms.q8 && ready(s, ensure_cls_dn_rq(), "rows")) {
        var at = seat_rq_cls(fixed_array(x.floats, x.q8, x.q8_scales))
        rq_enc(s.raw, s.h, at, false, 0l, values)
    }
    if (forms.q8k && ready(s, ensure_cls_q8k_rq(), "superblock rows")) {
        var at = seat_rq_cls(fixed_array(x.floats, x.q8k, x.q8k_scales))
        rq_enc(s.raw, s.h, at, true, 0l, values)
    }
}

//! the forms of one row a launch norms and stores without a second one
def private norm_one_row(var s : VulCmd; x, more, norm : RailBuf; var pc : GkAddRmsArgs; forms : VulForms; to : VulX) : bool {
    var quants = forms
    quants.floats = false
    if (quants == VulForms.q8) {
        if (!forms.floats) {
            norm_to_q8(s, x, more, norm, pc, 1l, to)
        } elif (ready(s, ensure_cls_ar_rqx(), "norm to rows and floats")) {
            var at = seat_cls_ar_rqx(fixed_array(x, more, norm, to.q8, to.q8_scales, to.floats))
            enc_cls_ar_rqx(s.raw, s.h, at, pc, 1l)
        }
        return true
    }
    return false if (quants != VulForms.q8k)
    if (forms.floats) {
        if (ready(s, ensure_cls_ar_rqkx(), "norm to superblock rows and floats")) {
            var at = seat_cls_ar_rqkx(fixed_array(x, more, norm, to.q8k, to.q8k_scales, to.floats))
            enc_cls_ar_rqkx(s.raw, s.h, at, pc, 1l)
        }
    } elif (ready(s, ensure_cls_ar_rqk(), "norm to superblock rows")) {
        var at = seat_cls_ar_rqk(fixed_array(x, more, norm, to.q8k, to.q8k_scales))
        enc_cls_ar_rqk(s.raw, s.h, at, pc, 1l)
    }
    return true
}

def private norm_to_q8(var s : VulCmd; x, more, norm : RailBuf; var pc : GkAddRmsArgs; rows : int64; to : VulX) {
    return if (!ready(s, ensure_cls_ar_rq_b(), "norm to rows"))
    var at = seat_cls_ar_rq_b(fixed_array(x, more, norm, to.q8, to.q8_scales))
    enc_cls_ar_rq_b(s.raw, s.h, at, pc, rows)
}

//! The rows at `x` take those at `more` onto them (`VUL_NONE` = nothing), and their root-mean-square norm under the weights at
//! `norm` goes `to` each of `forms`
def norm_rows(var s : VulCmd; x, more, norm : RailBuf; n : int64; run : MulRun; eps : float; forms : VulForms; to : VulX) {
    let adds = more.dev != 0ul
    var pc = GkAddRmsArgs(dim = uint(n), add_on = adds ? 1u : 0u, eps = eps, ascale = 1.0)
    var from = adds ? more : x
    return if (run.rows == 1l && norm_one_row(s, x, from, norm, pc, forms, to))
    if (through_floats(to, forms, n)) {
        if (ready(s, ensure_cls_ar(), "norm to floats")) {
            var at = seat_cls_ar(fixed_array(x, from, norm, to.floats))
            enc_cls_ar(s.raw, s.h, at, pc, run.rows)
        }
        convert_rows(s, to, forms, n, run)
        return
    }
    if (forms.q8) {
        norm_to_q8(s, x, from, norm, pc, run.rows, to)
        pc.add_on = 0u
        from = x
    }
    if (forms.half && ready(s, ensure_cls_ar_f16_b(), "norm to halves")) {
        var at = seat_cls_ar_f16_b(fixed_array(x, from, norm, to.half))
        enc_cls_ar_f16_b(s.raw, s.h, at, pc, run.rows)
    }
}

//! act(gate) * up, `n` values a row, `to` each of `forms`; `act` an `ACT_*` code
def gate_rows(var s : VulCmd; gate, up : RailBuf; act : uint; n : int64; run : MulRun; forms : VulForms; to : VulX) {
    verify(!forms.floats && (!forms.half || to.half_stride == n), "gate_rows: no kernel stores a gated row as floats, or halves apart")
    let values = run.rows * n
    var pc = ActArgs(nelem = uint(values), act = act)
    if (forms.half && ready(s, ensure_actf16_cls(), "gate to halves")) {
        var at = seat_actf16_cls(fixed_array(gate, up, to.half))
        enc_actf16_cls(s.raw, s.h, at, pc, rq_wgs(false, values))
    }
    if (forms.q8 && ready(s, ensure_q8_actrq_cls(), "gate to rows")) {
        var at = seat_actrq_cls(fixed_array(gate, up, to.q8, to.q8_scales))
        actrq_enc(s.raw, s.h, at, false, pc, values)
    }
    if (forms.q8k && ready(s, ensure_q8k_actrq_cls(), "gate to superblock rows")) {
        var at = seat_actrq_cls(fixed_array(gate, up, to.q8k, to.q8k_scales))
        actrq_enc(s.raw, s.h, at, true, pc, values)
    }
}

//! where a plane's output rows go
struct VulY {
    at : RailBuf
    from : int64                    //!< the float of `at` a step's first row starts at; a window's is 0
    stride : int64                  //!< floats from one row to the next; a window's is the plane's `d`
}

def private step_launch(var s : VulCmd; k : VulKit; f : KqFmt; w : PlaneSeats; n, pairs, pieces, piece : int64; run : MulRun; x : VulX; y : VulY) {
    let several = run.rows > 1l
    return if (!ready(s, several ? gemv_cls_ensure_n(int(f), run.rows) : gemv_cls_ensure(int(f)), "step", f))
    let sb = kq_sb(f)
    let at = fixed_array(w.quants, w.scales, line_of(k, pairs), sb ? x.q8k : x.q8, sb ? x.q8k_scales : x.q8_scales, y.at)
    var pc = GemvArgs(n = uint(n), d = uint(piece), nreg = uint(pieces), ybase = uint(y.from), ncols = uint(run.rows), ystride = uint(y.stride))
    var bound = several ? gemv_cls_seat_n(int(f), at) : gemv_cls_seat(int(f), at)
    gemv_enc(int(f), s.raw, s.h, bound, pc, pieces * piece)
}

def private window_launch(var s : VulCmd; k : VulKit; m : VulMul; i : int; run : MulRun; x : VulX; y, scratch : RailBuf) {
    let p & = unsafe(m.planes[i])
    let w & = unsafe(m.seats[i])
    let f = int(p.fmt)
    let plan = window_plan(k, m, i, run)
    return if (!ready(s, window_ensure(p.fmt, plan), "window", p.fmt))
    var pc = BatchArgs(n = uint(p.n), d = uint(p.d), map_off = uint(k.maps[record_of(plan.rows)]))
    if (plan.half) {
        pc.ksplit = uint(plan.share)
        pc.xs = x.half_stride != p.n ? uint(x.half_stride) : 0u
        pc.tm = plan.rows > PF_ROWS_WIDE ? 1u : 0u
        var at = cm2_cls_seat(f, plan.tile, fixed_array(w.quants, w.scales, k.tables, x.half, plan.ways > 1l ? scratch : y))
        cm2_cls_enc(f, plan.tile, s.raw, s.h, at, pc, plan.groups)
        if (plan.ways > 1l) {
            var sums = seat_splitk_reduce_cls(fixed_array(scratch, y))
            splitk_reduce_enc(s.raw, s.h, sums, plan.rows * p.d, plan.ways)
        }
        return
    }
    let sb = kq_sb(p.fmt)
    let seats = fixed_array(w.quants, w.scales, k.tables, sb ? x.q8k : x.q8, sb ? x.q8k_scales : x.q8_scales, y)
    if (p.fmt == KqFmt.q8) {
        var at = q8_batch_cls_seat(plan.kernel, seats)
        q8_batch_cls_enc(plan.kernel, s.raw, s.h, at, pc, plan.groups)
    } else {
        var at = kq_batch_cls_seat_for(f, plan.cores, seats)
        kq_batch_cls_enc_for(f, plan.cores, s.raw, s.h, at, pc, plan.groups)
    }
}

//! each plane's output rows start where the one's ahead end: one launch writes them all
def private side_by_side(m : VulMul; ys : array<VulY>) : bool {
    var from = ys[0].from
    for (p, y in m.planes, ys) {
        return false if (y.at.dev != ys[0].at.dev || y.at.off != ys[0].at.off || y.from != from || y.stride != ys[0].stride)
        from += p.d
    }
    return true
}

//! Every plane of `m` times the rows of `x`, `ys[i]` the output of plane i. A window writes whole tiles: `y` has room for
//! `padded_rows`. `scratch` holds `mul_scratch(k, m)` bytes, and is free after the call for the next
def run_mul(var s : VulCmd; k : VulKit; m : VulMul; run : MulRun; x : VulX; ys : array<VulY>; scratch : RailBuf) {
    if (run.step && !empty(m.join.pairs) && side_by_side(m, ys)) {
        step_launch(s, k, m.planes[0].fmt, m.whole, m.n, m.pairs, long_length(m.join.pairs) / 2l, m.join.piece, run, x, ys[0])
        return
    }
    verify(run.step || !m.steps_only, "run_mul: a prompt's window over planes made for steps alone")
    for (p, w, y, i in m.planes, m.seats, ys, count()) {
        if (run.step) {
            step_launch(s, k, p.fmt, w, p.n, pair_at(k), 1l, p.d, run, x, y)
        } else {
            verify(y.from == 0l && y.stride == p.d, "run_mul: a window's rows start at a place of their own, one after another")
            window_launch(s, k, m, i, run, x, y.at, scratch)
        }
    }
}

//! `gated`'s two planes, the gate's and the up's, times the rows of `x`, and act(gate) * up `to` each of `forms`: one launch where
//! there is a kernel for it, else the products land at `gate` and `up`
def run_gated(var s : VulCmd; k : VulKit; gated : VulMul; act : uint; run : MulRun; x : VulX; gate, up : RailBuf; forms : VulForms; to : VulX; scratch : RailBuf) {
    let g & = unsafe(gated.planes[0])
    let u & = unsafe(gated.planes[1])
    if (run.step && g.fmt == KqFmt.q8 && u.fmt == KqFmt.q8 && forms == VulForms.q8 && g.d % Q8_VALUES == 0l) {
        let several = run.rows > 1l
        if (fused(s, several ? q8_gemv_gu_n_ensure(run.rows) : ensure_q8_gemv_gu_n1_cls(), "a step's gate and up")) {
            let gs & = unsafe(gated.seats[0])
            let us & = unsafe(gated.seats[1])
            let at = fixed_array(gs.quants, gs.scales, us.quants, us.scales, x.q8, x.q8_scales, to.q8, to.q8_scales)
            var pc = GuNArgs(n = uint(g.n), d = uint(g.d), act = act, ncols = uint(run.rows))
            if (several) {
                var bound = q8_gemv_gu_n_seat(at)
                q8_gemv_gu_n_enc(s.raw, s.h, bound, pc, g.d / Q8_VALUES)
            } else {
                var bound = seat_q8_gemv_gu_n1_cls(at)
                enc_q8_gemv_gu_n1_cls(s.raw, s.h, bound, pc, g.d / Q8_VALUES)
            }
            return
        }
    }
    run_mul(s, k, gated, run, x, [VulY(at = gate, stride = g.d), VulY(at = up, stride = u.d)], scratch)
    gate_rows(s, gate, up, act, g.d, run, forms, to)
}

//! The rows of `v` times `m`'s one plane, onto the rows at `x`, then `x` normed under `norm` `to` each of `forms`; the product is
//! left at `y`
def run_mul_onto(var s : VulCmd; k : VulKit; m : VulMul; run : MulRun; v : VulX; y, x, norm : RailBuf; eps : float; forms : VulForms; to : VulX; scratch : RailBuf) {
    let p & = unsafe(m.planes[0])
    if (run.step && run.rows == 1l && p.fmt == KqFmt.q8 && forms == VulForms.q8 && fused(s, ensure_q8_gemv_ar_cls(), "a step's product, sum and norm")) {
        let w & = unsafe(m.seats[0])
        var at = seat_q8_gemv_ar_cls(fixed_array(w.quants, w.scales, v.q8, v.q8_scales, y, x, norm, to.q8, to.q8_scales, line_of(k, count_at(k))))
        var pc = GemvArArgs(n = uint(p.n), d = uint(p.d), add_on = 1u, eps = eps, ascale = 1.0)
        enc_q8_gemv_ar_cls(s.raw, s.h, at, pc, ar_epilogue_wgs(p.d, g_gpu.rows_per_wg))
        return
    }
    run_mul(s, k, m, run, v, [VulY(at = y, stride = p.d)], scratch)
    norm_rows(s, x, y, norm, p.d, run, eps, forms, to)
}

//! `rows` rows of the token table `w`, `n` values each, by the ids at `tok`, as floats at `x`, each value times `scale`
def table_rows(var s : VulCmd; k : VulKit; f : KqFmt; w : PlaneSeats; tok, x : RailBuf; rows, n : int64; scale : float = 1.0) {
    return if (!ready(s, emb_cls_ensure(int(f)), "token table", f))
    var at = emb_cls_seat(int(f), w.quants, w.scales, tok, k.tables, x)
    emb_cls_enc(int(f), s.raw, s.h, at, rows, n, 0l, scale)
}
