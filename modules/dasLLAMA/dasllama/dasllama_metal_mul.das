options gen2
options _comment_hygiene = true
options _dasllama_internal = true
options _metal_manual_dispatch = true   // binds a kernel by its table row: a driver of its own holds no `g_pso_*` slot

module dasllama_metal_mul shared public

require dasllama/dasllama_lint public
require metal/das_metal_boost public
require dasllama/dasllama_common   // the box profile's metal_* rows
require dasllama/dasllama_convert   // kq_transcode_units
require dasllama/dasllama_env   // g_env_metal: how long idle weights stay wired
require dasllama/dasllama_gguf   // kq_disk_bytes
require dasllama/dasllama_kqformat
require dasllama/dasllama_layout   // a scale plane's Metal form
require dasllama/dasllama_math   // reserve_resize
require dasllama/dasllama_metal_common   // pso_from_source
require dasllama/dasllama_metal_kernels public
require dasllama/dasllama_metal_prefill public
require dasllama/dasllama_metal_lens public   // race_stems
require dasllama/dasllama_metal_formats public
require dasllama/dasllama_metal_pick public
require daslib/apply
require strings   // find
require daslib/enum_trait
require dasllama/dasllama_mint_only public
require dasllama/dasllama_par

//! A Metal driver's own kernels, and the multiply every driver runs through them. Nothing here is shared between two drivers: a
//! `MetalKit` is the caller's, and so is every buffer. No call below asks a driver to know a format:
//!
//!     var k <- make_kit()
//!     kit_add_format(k, f)                                        // at load, for each format of the file
//!     bake_metal_plane(f, disk, weights, quants, scales)          // into the image, unless metal_reads_disk(f)
//!     let w = metal_plane(f, quants_at, scales_at, weights)
//!     let plan <- pick_mul(mul_ask(f, d, n, rows), box_picks(k))  // plan.missing: say it, missing_words has the words
//!     var enc = open_pass(gpu, k)                                 // one MetalPass a driver
//!     encode_muls(enc, k, plans, sites, n, x, scratch)            // scratch: mul_scratch(plan) bytes a site
//!     await_pass(gpu)                                             // or send_pass, and land(gpu.sent) later
//!
//! A new format is a `kq_desc` row, a new kernel a class with its `KernelRole`'s name.

struct MetalKernel {
    @do_not_delete pso : MetalComputePipeline?
    tgmem : uint64
}

//! a device, its queue and the pipelines a driver compiled at its load
struct MetalKit {
    @do_not_delete dev : MetalDevice?
    @do_not_delete queue : MetalCommandQueue?
    kernels : table<string; MetalKernel>
    err : string                //!< the first kernel that did not compile, with the compiler's words
    half_tiles : bool           //!< the compiler knows the tiles over half floats
    rows8 : bool                //!< the kernels of `MulForm.rows8` passed their probe here
    flash : bool                //!< the matrix unit's attention over a window passed its probe
    flash_asked : bool          //!< ... which runs once, where a pair of it is won: `attn_back_end`
}

//! The races and the probes say which kernels this GPU runs, each for its own: nothing here asks what GPU it is. The races' winners
//! come from the box's tune profile, applied ahead of this.
[arch(at="../ARCHITECTURE_GPU_PREFILL_GEMM.md#prefill-gemm-plain")]
def make_kit : MetalKit {
    var k = MetalKit(dev = metal_create_system_default_device())
    if (k.dev == null) {
        k.err = "this machine has no Metal device"
        return <- k
    }
    k.queue = metal_new_command_queue(k.dev)
    race_stems(kit_add, k, MetalHalfMulMmTH_metal_half_mulmm_th_msl)
    k.half_tiles = empty(k.err)
    k.err = ""
    announce_overrides()
    if (g_env_metal.rows_mt) {
        race_stems(kit_add, k, MetalRows8Probe_metal_rows8_probe_msl)
        k.rows8 = passes(k, "MetalRows8Probe_metal_rows8_probe", "rows of eight", @@rows8_passes)
    }
    return <- k
}

var private g_overrides_said = false

def private announce_overrides {
    return if (g_overrides_said)
    g_overrides_said = true
    for ((on, knob, what) in [(g_env_metal.rows_mt, "ROWS_MT", "a step of three rows and up stays off the matrix unit's eight-row kernels"),
                              (g_env_metal.rows_mm8, "ROWS_MM8", "a step of three to eight rows stays off the matrix unit's eight-row tiles"),
                              (g_env_metal.kq_half, "KQ_HALF", "two to eight rows are read as floats, whatever the box's race says")]) {
        if (!on) {
            to_log(LOG_WARNING, "dasLLAMA metal: DASLLAMA_METAL_{knob}=0 - {what}\n")
        }
    }
}

def private rows8_passes(var dev : MetalDevice?; var queue : MetalCommandQueue?; var pso : MetalComputePipeline?) : bool => rows8_probe(dev, queue, pso)

//! a kernel is written for one layout of the matrix unit's lanes, the GPU's own choice: it serves where it built and `probe` finds its sums right
def passes(var k : MetalKit; entry, whose : string;
           probe : function<(var dev : MetalDevice?; var queue : MetalCommandQueue?; var pso : MetalComputePipeline?) : bool>) : bool {
    var pso = (k.kernels?[entry] ?? MetalKernel()).pso
    let good = pso != null && invoke(probe, k.dev, k.queue, pso)
    if (!good) {
        let what = pso != null ? "did not pass their probe on this GPU" : "do not build here ({k.err})"
        to_log(LOG_WARNING, "SLOW PATH metal: the matrix unit's kernels for {whose} {what} - the other forms do the work\n")
    }
    k.err = ""
    return good
}

def finalize(var k : MetalKit) {
    for (p in values(k.kernels)) {
        metal_release(p.pso)
    }
    if (k.queue != null) {
        metal_release(k.queue)
    }
    if (k.dev != null) {
        metal_release(k.dev)
    }
    delete k.kernels
}

//! compile one kernel; spelled `race_stems(kit_add, k, <Class>_<kernel>_msl)`
def kit_add(var k : MetalKit; source, entry : string; fastmath : bool; tgmem : uint64) {
    return if (!empty(k.err) || key_exists(k.kernels, entry))
    var err = ""
    var pso = pso_from_source(k.dev, source, entry, fastmath, err)
    if (pso == null) {
        k.err = "{entry}: {err}"
        return
    }
    k.kernels[entry] = MetalKernel(pso = pso, tgmem = tgmem)
}

//! the all-queries attention's two kernels; false = this GPU does not build them or fails their probe, and the caller keeps the
//! tile form
[arch(at="../ARCHITECTURE_GPU_BATCH.md#metal-attn-all")]
def kit_add_all_queries(var k : MetalKit) : bool {
    return false if (!empty(k.err))
    race_stems(kit_add, k, metal_sq_attn_all_q_msl)
    race_stems(kit_add, k, metal_sq_attn_all_msl)
    let built = empty(k.err)
    k.err = ""
    return false if (!built)
    var table_pso = k.kernels["metal_sq_attn_all_q"].pso
    var sums_pso = k.kernels["metal_sq_attn_all"].pso
    return attn_all_probe(k.dev, k.queue, table_pso, sums_pso)
}

//! bytes of a buffer from an offset
struct MetalSpan {
    @do_not_delete buf : MetalBuffer?
    off : uint64
}

//! a handle, never memory das reads or writes: a const span's names the same buffer
def operator +(s : MetalSpan; bytes : uint64) : MetalSpan =>
    MetalSpan(buf = unsafe(reinterpret<MetalBuffer?>(s.buf)), off = s.off + bytes)

//! the kernel of the next dispatch; `tgmem` stands in for its own threadgroup bytes
def use_kernel(enc : MetalComputeEncoder?; k : MetalKit; entry : string; tgmem : uint64 = 0ul) {
    let ker = k.kernels?[entry] ?? MetalKernel()
    if (ker.pso == null) {
        panic("dasLLAMA metal: kernel {entry} was not compiled at load")
    }
    metal_set_pipeline(enc, ker.pso)
    let bytes = tgmem != 0ul ? tgmem : ker.tgmem
    if (bytes != 0ul) {
        metal_set_threadgroup_memory_length(enc, bytes, 0)
    }
}

def bind(enc : MetalComputeEncoder?; slot : int; s : MetalSpan) {
    metal_set_buffer(enc, s.buf, s.off, slot)
}

//! a uniform: a scalar or an args struct
def bind_value(enc : MetalComputeEncoder?; slot : int; v : auto(TT)) {
    var held = v
    metal_set_bytes(enc, unsafe(addr(held)), uint64(typeinfo sizeof(held)), slot)
}

//! a tuple's spans and uniforms into the slots from `slot` on
def bind(enc : MetalComputeEncoder?; slot : int; all : auto(TT)) {
    static_assert(typeinfo is_tuple(all), "bind takes a span or a tuple; a uniform alone goes by bind_value")
    var at = slot
    apply(all) $(_name, one) {
        static_if (typeinfo stripped_typename(one) == typeinfo stripped_typename(type<MetalSpan>)) {
            bind(enc, at++, one)
        } else {
            bind_value(enc, at++, one)
        }
    }
}

def private groups_of(n, per : int64) : uint => uint((n + per - 1l) / per)

//! `threads` a group over `items` in groups of `per`, by `rows` and `planes`
def go(enc : MetalComputeEncoder?; threads, items, per : int64; rows : int64 = 1l; planes : int64 = 1l) {
    metal_dispatch_threadgroups(enc, uint3(groups_of(items, per), uint(rows), uint(planes)), uint3(uint(threads), 1u, 1u))
}

//! what is encoded so far is written before what follows reads it
def fence(enc : MetalComputeEncoder?) {
    metal_memory_barrier(enc)
}

//! The command buffer being encoded and the ones sent before it. A driver keeps one, and takes `sent` away where a pass is waited
//! for later
struct MetalPass {
    @do_not_delete cb : MetalCommandBuffer?
    @do_not_delete enc : MetalComputeEncoder?
    @do_not_delete sent : array<MetalCommandBuffer?>
    @do_not_delete wired : MetalResidencySet?   //! what every pass keeps in memory a while longer; null = nothing
}

def finalize(var p : MetalPass) {
    land(p.sent)
    if (p.wired != null) {
        metal_release(p.wired)
        p.wired = null
    }
}

//! the encoder of the next buffer, until `send_pass`
def open_pass(var p : MetalPass; k : MetalKit) : MetalComputeEncoder? {
    p.cb = metal_new_command_buffer(k.queue)
    p.enc = metal_new_compute_encoder_concurrent(p.cb)
    if (p.wired != null && g_env_metal.heartbeat_s > 0) {
        metal_residency_set_heartbeat(p.wired, g_env_metal.heartbeat_s)
    }
    return p.enc
}

//! the GPU has it, and nobody waits yet
def send_pass(var p : MetalPass) {
    metal_end_encoding(p.enc)
    metal_release(p.enc)
    metal_commit(p.cb)
    p.sent |> push(p.cb)
    p.cb = null
    p.enc = null
}

def await_pass(var p : MetalPass) {
    send_pass(p)
    land(p.sent)
}

//! waits these buffers out; none is no wait
def land(var cbs : array<MetalCommandBuffer?>) {
    return if (empty(cbs))
    metal_wait_until_completed(cbs[length(cbs) - 1])
    var err = ""
    for (c in cbs) {
        if (metal_command_buffer_failed(c) && empty(err)) {
            err = metal_command_buffer_error(c)
        }
        metal_release(c)
    }
    cbs |> clear()
    if (!empty(err)) {
        panic("dasLLAMA metal: the GPU failed a pass: {err}")
    }
}

//! the threads of a group that norms a row of `n` values: the same kernel takes a row past its slab on a wider group
def norm_threads(n : int64) : int64 => n > ADD_RMS_MAX_DIM ? 1024l : 256l

//! `n` floats, a dispatch for each run the kernel's 32-bit count holds
def copy_row(enc : MetalComputeEncoder?; k : MetalKit; from, to : MetalSpan; n : int64) {
    use_kernel(enc, k, "metal_copy_row")
    var done = 0l
    while (done < n) {
        let run = min(n - done, 1l << 30l)
        bind(enc, 0, (from + uint64(done) * 4ul, to + uint64(done) * 4ul, uint(run)))
        go(enc, 256l, run, 256l)
        done += run
    }
}

//! what the box's races of a format crowned; one that was lost and one that never ran read the same here (`metal_tensor_raced` tells them apart)
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#kq-rows-crown")]
def private format_race(f : KqFmt) : FormatRace {
    var r : FormatRace
    r.few_half = g_env_metal.kq_half && metal_tensor_crowned(kq_half_crown(f))
    r.few_alone = metal_tensor_crowned("kq_rows_{f}")
    r.two_tile = metal_tensor_crowned("kq_mvb2_{f}_r2")
    r.tile_four = metal_tensor_crowned(few_tile_crown(f, 4l))
    r.tile_eight = metal_tensor_crowned(few_tile_crown(f, 8l))
    r.plain_tiles = f == KqFmt.q8 ? !box_has_matrix_unit() : !metal_tensor_crowned("kq_mulmm_{f}")
    return r
}

//! what this box measured, with the answers of the kit's own probes
def box_picks(k : MetalKit) : BoxPicks => box_picks(k.half_tiles, k.rows8)

//! ... with no kit yet: the defaults take both of a kit's probes as passed
def box_picks(half_tiles : bool = true; rows8 : bool = true) : BoxPicks {
    var box = BoxPicks(half_tiles = half_tiles, rows8 = rows8, few_tiles = g_env_metal.rows_mm8, split_q8_plain = metal_split_k_tgs_base(), split_kq_plain = metal_split_k_tgs_kq_base(),
        split_q8 = metal_split_k_tgs(), split_kq = metal_split_k_tgs_kq(), split_unpack = metal_split_k_tgs_hmm(),
        q8_narrow_rows = metal_q8_n32_rows(), tall_floor = metal_tall_floor(), unpack_min_grid = metal_devw_min_tgs(),
        half_min_rows = metal_cvt_min_rows(), tall = metal_tensor_crowned("hmm_tall"),
        unpack_bytes = uint64(metal_devw_small_panel_mb()) * 1048576ul)
    for (f in metal_formats()) {
        box.raced[int(f)] = format_race(f)
    }
    return box
}

//! the race of `f`'s tile of eight rows on the matrix unit against its walks, at `rows` rows
def private few_tile_crown(f : KqFmt; rows : int64) : string => "kq_tile{rows}_{f}"

//! a step's few rows have the choice: no kernel of the eight-row table takes them
def private has_few_tiles_race(f : KqFmt; box : BoxPicks) : bool {
    let has = mul_has(f)
    return f != KqFmt.q8 && has.tiles8 && !(box.rows8 && has.matrix8)
}

//! the rows the two races are run at: three rows and four go by the first, five to eight by the second
let private FEW_RACES = fixed_array(4l, 8l)

let private FEW_RACE_D = 8192l      //! the rows of a race's plane: two go side by side, as a step's gate and up do
let private FEW_RACE_N = 5120l
let private FEW_RACE_BYTES = 64l << 20l     //! the weights one arm reads, a pair of planes after another: more than the GPU's last-level cache keeps

def private few_plan(f : KqFmt; rows : int64; tiles : bool; box : BoxPicks) : MulPlan {
    var forced = box
    forced.few_tiles = tiles
    forced.raced[int(f)] |= FormatRace.tile_four | FormatRace.tile_eight
    return <- pick_mul(mul_ask(f, FEW_RACE_D, FEW_RACE_N, rows, true), forced)
}

def private few_race_planes(dev : MetalDevice?; f : KqFmt) : array<MetalPlane> {
    let blocks = FEW_RACE_D / KQ_SB_ELEMS * FEW_RACE_N
    let pair_bytes = 2l * blocks * int64(race_qu(f)) * 4l
    let planes = 2l * ((FEW_RACE_BYTES + pair_bytes - 1l) / pair_bytes)
    var out : array<MetalPlane>
    out |> reserve(planes)
    for (_ in range64(planes)) {
        var p = race_kq_planes(dev, int(blocks), race_qu(f), race_scale_form(f))
        out |> push(MetalPlane(fmt = f, w = MetalSpan(buf = p.bq), strips = MetalSpan(buf = p.bs), tail = MetalSpan(buf = p.bs, off = p.doff)))
    }
    return <- out
}

//! A step's rows by each pair of `planes`, a pair behind another, every pair into the same place of `y`: a plane's rows have room for the eight a tile writes
def private encode_few(enc : MetalComputeEncoder?; k : MetalKit; planes : array<MetalPlane>; plan : array<MulPlan>; y : MetalSpan; x : MulX; room : MetalSpan) {
    for (at in range(length(planes) / 2)) {
        if (at != 0) {
            fence(enc)
        }
        var inscope sites <- [for (i in range(2)); mul_site(planes[2 * at + i], FEW_RACE_D, y + uint64(int64(i) * ROWS_A_PASS * FEW_RACE_D) * 4ul, FEW_RACE_D)]
        encode_muls(enc, k, plan, sites, FEW_RACE_N, x, room)
    }
}

//! the `rows` rows a step has of each plane, one plane's behind the other's: a tile's rows past them are nobody's, and no comparison reads them
def private close_up(y : MetalBuffer?; rows : int64) {
    return if (rows == ROWS_A_PASS)
    unsafe {
        var at = reinterpret<float?>(metal_buffer_contents(y))
        for (r in range64(rows)) {
            memcpy(at + (rows + r) * FEW_RACE_D, at + (ROWS_A_PASS + r) * FEW_RACE_D, FEW_RACE_D * 4l)
        }
    }
}

//! a race before it is timed: a tile that does not build on this box has lost, and walks that do not leave the race not run
def untimed_race(family, walks_err, tile_err : string) : MetalTensorRaceResult {
    let lost = empty(walks_err) && !empty(tile_err)
    return MetalTensorRaceResult(family = family, winner = lost ? "simdgroup" : "", base_ms = -1.0lf, twin_ms = -1.0lf, note = lost ? tile_err : walks_err)
}

def private kit_add_cells(var k : MetalKit; f : KqFmt; roles : array<KernelRole>) {
    for (r in roles) {
        let c = kernel_cell(f, r)
        if (!empty(c.source)) {
            kit_add(k, c.source, c.entry, c.fastmath, c.tgmem)
        }
    }
}

//! A step's rows as the drivers multiply them (`encode_muls`), two planes at once: by the walks this box's other races chose, and in a tile of eight, at
//! each of `at` rows. The kernels are this race's own: what does not build here stops no other format's
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#kq-rows-crown")]
def private race_few_tiles(f : KqFmt; at : array<int64>; box : BoxPicks) : array<MetalTensorRaceResult> {
    var results : array<MetalTensorRaceResult>
    var k <- make_kit()
    kit_add_common(k)
    kit_add_cells(k, f, [KernelRole.row, KernelRole.row_short, KernelRole.row_slab, KernelRole.row_split, KernelRole.row_wide, KernelRole.two_tile,
        KernelRole.four, KernelRole.four_half, KernelRole.four_split, KernelRole.eight, KernelRole.eight_half, KernelRole.eight_split])
    let walks_err = k.err
    kit_add_cells(k, f, [KernelRole.tile8, KernelRole.split8])
    var planes <- few_race_planes(k.dev, f)
    var inscope floats <- race_x_f32(int(ROWS_A_PASS * FEW_RACE_N))
    var inscope halves <- [for (v in floats); float16(v)]
    var bx = metal_buffer_from(k.dev, uint64(long_length(floats)) * 4ul, unsafe(addr<void?>(floats[0])))
    var bh = metal_buffer_from(k.dev, uint64(long_length(halves)) * 2ul, unsafe(addr<void?>(halves[0])))
    let x = MulX(f32 = MetalSpan(buf = bx), half = MetalSpan(buf = bh))
    var by_walk = metal_new_buffer(k.dev, uint64(2l * ROWS_A_PASS * FEW_RACE_D) * 4ul)
    var by_tile = metal_new_buffer(k.dev, uint64(2l * ROWS_A_PASS * FEW_RACE_D) * 4ul)
    results |> reserve(length(at))
    for (rows in at) {
        var inscope walk <- [for (_ in range(2)); few_plan(f, rows, false, box)]
        var inscope tile <- [for (_ in range(2)); few_plan(f, rows, true, box)]
        var room = metal_new_buffer(k.dev, max(max(muls_scratch(walk), muls_scratch(tile)), 256ul))
        var r = untimed_race(few_tile_crown(f, rows), walks_err, k.err)
        if (empty(k.err)) {
            race_pair_ms(k.queue, 5, r.base_ms, r.twin_ms, $(enc) {
                encode_few(enc, k, planes, walk, MetalSpan(buf = by_walk), x, MetalSpan(buf = room))
            }, $(enc) {
                encode_few(enc, k, planes, tile, MetalSpan(buf = by_tile), x, MetalSpan(buf = room))
            })
            close_up(by_walk, rows)
            close_up(by_tile, rows)
            kq_race_verdict(r, by_walk, by_tile, int(2l * rows * FEW_RACE_D))
        }
        results |> push(r)
        metal_release(room)
    }
    for (p in planes) {
        release_handles(p.w.buf, p.strips.buf)
    }
    release_handles(bx, bh, by_walk, by_tile)
    delete k
    return <- results
}

//! The races of a step's three to eight rows, for every format that has them on this box. They time the walks and the cuts the other races chose, so they
//! run behind those, with their crowns and knees in place
def metal_few_tiles_race : array<MetalTensorRaceResult> {
    var results : array<MetalTensorRaceResult>
    var k <- make_kit()
    if (k.dev != null) {
        let box = box_picks(k)
        for (f in metal_formats()) {
            if (has_few_tiles_race(f, box)) {
                results |> push_from(race_few_tiles(f, [for (rows in FEW_RACES); rows], box))
            }
        }
    }
    delete k
    return <- results
}

//! At a load: runs the races of a step's three to eight rows of `formats` that the box's tune file does not name, as an older file does not. They hold for this
//! process, and `box` takes their winners
def settle_few_tiles(var box : BoxPicks; formats : array<KqFmt>) {
    return if (!g_env_metal.tensor || !tune_policy_keeps_crowns(tune_policy_env()))
    for (f in formats) {
        var inscope owed <- [for (rows in FEW_RACES); rows; where !metal_tensor_raced(few_tile_crown(f, rows))]
        continue if (empty(owed) || !has_few_tiles_race(f, box))
        for (r in race_few_tiles(f, owed, box)) {
            hold_race(r, "walks", "a tile")
        }
        box.raced[int(f)] = format_race(f)
    }
}

//! the box's own race crowned the matrix unit's q8 tiles; it says so of no other kernel
def box_has_matrix_unit : bool => metal_tensor_crowned("mulmm_q8")

//! the attention of a window's rows over many keys kept as `kv`, at a head of `head`: its kernels come for the matrix unit and for 8x8 simdgroup
//! matrices, and each pair has a race of its own (`attn_flash_won`)
[arch(at="../ARCHITECTURE_GPU_PREFILL_WINDOW.md#prefill-attn-flash")]
def attn_back_end(var k : MetalKit; kv : KVDtype; head : int64) : AttnSplitBackEnd {
    return AttnSplitBackEnd.simdgroup if (!empty(k.err) || !attn_flash_won(k.dev, k.queue, kv, head))
    if (!k.flash_asked) {
        k.flash_asked = true
        race_stems(kit_add, k, metal_attn_flash_msl)
        k.flash = passes(k, "metal_attn_flash", "a prompt's attention", @@attn_flash_probe)
    }
    return k.flash ? AttnSplitBackEnd.matrix_unit : AttnSplitBackEnd.simdgroup
}

//! the kernels every format's multiplies share
def private kit_add_common(var k : MetalKit) {
    if (k.half_tiles) {
        race_stems(kit_add, k, MetalHalfMulMmTH_metal_half_mulmm_th_msl)
        race_stems(kit_add, k, MetalHalfMulMmTH128_metal_half_mulmm_th_msl)
        race_stems(kit_add, k, MetalHalfMulMmTHSk_metal_half_mulmm_th_msl)
    }
    race_stems(kit_add, k, metal_half_rows_msl)
    race_stems(kit_add, k, MetalRows8Prep_metal_rows8_prep_msl)
    race_stems(kit_add, k, metal_sk_reduce_msl)
    race_stems(kit_add, k, metal_copy_row_msl)
}

//! ... and what a plane of half floats takes
def kit_add_halves(var k : MetalKit) {
    kit_add_common(k)
}

//! every kernel there is over planes of format `f`
def kit_add_format(var k : MetalKit; f : KqFmt) {
    if (!metal_serves(f) && empty(k.err)) {
        k.err = "no kernels multiply {f} planes"
    }
    kit_add_common(k)
    let raced = format_race(f)
    for (r in type<KernelRole>) {
        let c = kernel_cell(f, r)
        if (!empty(c.source) && role_runs(r, !raced.plain_tiles, raced.tile_four || raced.tile_eight, k.rows8)) {
            kit_add(k, c.source, c.entry, c.fastmath, c.tgmem)
        }
    }
}

//! the kernel of the next dispatch, by its place in the format table
def use_cell(enc : MetalComputeEncoder?; k : MetalKit; f : KqFmt; r : KernelRole) : KernelCell {
    let c = kernel_cell(f, r)
    if (empty(c.source)) {
        panic("dasLLAMA metal: {f} has no {r} kernel")
    }
    use_kernel(enc, k, c.entry)
    return c
}

//! A weight plane as the kernels bind it: its quants, its scales, and where the scales keep the superblocks' halves behind their
//! strips, those (`tail` = `strips` elsewhere). q8 is the GGUF's own blocks, all three spans the same bytes
struct MetalPlane {
    fmt : KqFmt
    w : MetalSpan
    strips : MetalSpan
    tail : MetalSpan
}

//! a plane of `weights` values: its blocks or quants at `w`, its scales at `scales`
def metal_plane(f : KqFmt; w, scales : MetalSpan; weights : int64) : MetalPlane {
    if (f == KqFmt.q8) {
        return MetalPlane(fmt = f, w = w + 0ul, strips = w + 0ul, tail = w + 0ul)
    }
    let tail_at = kq_sb(f) && kq_scale_d_tail(f) != 0l ? uint64(weights / KQ_SB_ELEMS * METAL_KQ_SCALE_ROW) : 0ul
    return MetalPlane(fmt = f, w = w + 0ul, strips = scales + 0ul, tail = scales + tail_at)
}

//! a plane of half floats, `pick_half_mul`'s: its rows and the values of a row are whole 64s
def metal_half_plane(w : MetalSpan) : MetalPlane => MetalPlane(w = w + 0ul, strips = w + 0ul, tail = w + 0ul)

//! the kernels bind the format's GGUF blocks as they lie: a plane of it is served from the mapped file, and `bake_metal_plane` has none
def metal_reads_disk(f : KqFmt) : bool => f == KqFmt.q8

//! the bytes of a baked plane of `weights` values: its quants, and its scales in their Metal form, a `book`'s as they are read
def metal_plane_bytes(f : KqFmt; weights : int64; book : bool = false) : tuple<quants : int64; scales : int64> {
    let scales = kq_sbytes(f, weights / kq_unit(f))
    return (quants = weights / kq_unit(f) * kq_qsb(f), scales = book ? scales : metal_kq_scale_form_bytes(f, scales))
}

//! a GGUF tensor's blocks at `disk` into the plane the kernels bind, on the job threads where there are any
[mint_only(description = "this converts a GGUF tensor's blocks into a Metal weight plane")]
def bake_metal_plane(f : KqFmt; disk : uint8 const?; weights : int64; var quants, scales : array<uint8>; book : bool = false) {
    let units = weights / kq_group_elems(f)
    let bytes = metal_plane_bytes(f, weights, book)
    let from = kq_disk_bytes(f, kq_group_elems(f))
    let q = kq_qsb(f) * kq_sgroup(f)
    let s = kq_sbytes(f, kq_sgroup(f))
    let moves = !book && metal_kq_scale_form_of(f) != KqScaleForm.kept
    quants |> reserve_resize(bytes.quants)
    scales |> reserve_resize(bytes.scales)
    var inscope rows : array<uint8>
    rows |> reserve_resize(moves ? units * s : 0l)
    unsafe {
        var qp = addr(quants[0])
        var sp = moves ? addr(rows[0]) : addr(scales[0])
        let piece = 1024l
        let pieces = int((units + piece - 1l) / piece)
        maybe_parallel_for(0, pieces, is_job_que_available() ? min(pieces, 64) : 1) $(p0, p1) {
            unsafe {
                kq_transcode_units(f, disk, qp, sp, int64(p0) * piece, min(int64(p1) * piece, units), from, q, s)
            }
        }
        if (moves) {
            metal_kq_scale_land(f, addr<uint8 const?>(rows[0]), units, 0l, scales)
        }
    }
}

//! the rows of x, in the forms the dispatch ahead wrote; a plan reads the one it named
struct MulX {
    f32 : MetalSpan
    half : MetalSpan
    grouped : MetalSpan         //!< `XForm.grouped8`: the table, and its sums
    sums : MetalSpan
}

//! one weight plane of a multiply and where its rows land
struct MulSite {
    w : MetalPlane              //!< `d` rows
    d : int64
    y : MetalSpan
    stride : int64              //!< floats from one output row to the next; a prefill window's is `d`
}

def mul_site(p : MetalPlane; d : int64; y : MetalSpan; stride : int64) : MulSite =>
    MulSite(w = MetalPlane(fmt = p.fmt, w = p.w + 0ul, strips = p.strips + 0ul, tail = p.tail + 0ul), d = d, y = y + 0ul, stride = stride)

//! the plane's spans from slot 0 on; the next free slot
def bind_plane(enc : MetalComputeEncoder?; p : MetalPlane) : int {
    if (p.fmt == KqFmt.q8) {
        bind(enc, 0, (p.w, p.w))
        return 2
    }
    bind(enc, 0, (p.tail, p.strips, p.w))
    return 3
}

//! ... in the order the kernels of one to eight rows take it: a 32-block format's quants lead
def private bind_walk(enc : MetalComputeEncoder?; p : MetalPlane) : int {
    return bind_plane(enc, p) if (!kq_dense_b32(p.fmt))
    bind(enc, 0, (p.w, p.strips))
    return 2
}

def private window_role(form : MulForm; half : bool) : KernelRole {
    if (form == MulForm.plain) return KernelRole.plain_tile
    if (form == MulForm.plain_split) return KernelRole.plain_split
    if (form == MulForm.tile128) return half ? KernelRole.tile128_half : KernelRole.tile128
    if (form == MulForm.tile8) return KernelRole.tile8
    if (form == MulForm.split8) return KernelRole.split8
    if (form == MulForm.split) return half ? KernelRole.split_half : KernelRole.split
    if (form == MulForm.split16) return half ? KernelRole.split16_half : KernelRole.split16
    return half ? KernelRole.tile_half : KernelRole.tile
}

def private unpacked_kernel(form : MulForm) : string {
    if (form == MulForm.unpack128) return "MetalHalfMulMmTH128_metal_half_mulmm_th"
    return form == MulForm.unpack_split ? "MetalHalfMulMmTHSk_metal_half_mulmm_th" : "MetalHalfMulMmTH_metal_half_mulmm_th"
}

def private encode_window(enc : MetalComputeEncoder?; k : MetalKit; p : MulPlan; q : MulPart; s : MulSite; n : int64; x : MulX;
                          unpacked, out : MetalSpan) {
    let half = p.x == XForm.half
    var slot = 1
    if (int(q.form) >= int(MulForm.unpack)) {
        use_kernel(enc, k, unpacked_kernel(q.form))
        bind(enc, 0, p.unpacked == 0ul ? s.w.w : unpacked)
    } else {
        use_cell(enc, k, s.w.fmt, window_role(q.form, half))
        slot = bind_plane(enc, s.w)
    }
    bind(enc, slot++, (half ? x.half : x.f32) + uint64(q.row0 * n) * (half ? 2ul : 4ul))
    bind(enc, slot++, out)
    bind_value(enc, slot++, uint(n))
    bind_value(enc, slot, uint(q.ways > 1l ? s.d : s.stride))
    let tile = q.form == MulForm.tile128 || q.form == MulForm.unpack128 ? 128l : q.form == MulForm.split16 ? 16l : q.rows == ROWS_A_PASS ? ROWS_A_PASS : 32l
    let cols = s.w.fmt == KqFmt.q8 && (q.form == MulForm.split || q.form == MulForm.split16 || q.form == MulForm.split8) ? 32l : 64l
    go(enc, 128l, q.rows, tile, s.d / cols, q.ways)
}

//! which of a format's kernels multiplies one row, by the shape
def private row_role(f : KqFmt; d, n : int64) : KernelRole {
    if (kq_dense_b32(f)) {
        return b32_wide_fits(d) ? KernelRole.row_wide : b32_narrow(d, n, 1l) ? KernelRole.row_split : KernelRole.row
    }
    if (has_kernel(f, KernelRole.row_short) && (n < 3072l || d <= 1024l)) return KernelRole.row_short
    if (has_kernel(f, KernelRole.row_slab) && metal_tensor_crowned("kq_gemv_{f}_f4")) return KernelRole.row_slab
    return KernelRole.row
}

def private encode_row(enc : MetalComputeEncoder?; k : MetalKit; q : MulPart; s : MulSite; n : int64; x : MulX) {
    let c = use_cell(enc, k, s.w.fmt, row_role(s.w.fmt, s.d, n))
    let slot = bind_walk(enc, s.w)
    bind(enc, slot, (x.f32 + uint64(q.row0 * n) * 4ul, s.y + uint64(q.row0 * s.stride) * 4ul, uint(n), uint(s.d)))
    go(enc, c.threads, s.d, c.per)
}

def private walk_role(f : KqFmt; d, n, rows : int64; form : MulForm; half : bool) : KernelRole {
    if (form == MulForm.rows2_tile) return KernelRole.two_tile
    let split = kq_dense_b32(f) && b32_narrow(d, n, rows)
    if (rows == 2l) return split ? KernelRole.two_split : half ? KernelRole.two_half : KernelRole.two
    if (rows <= 4l) return split ? KernelRole.four_split : half ? KernelRole.four_half : KernelRole.four
    return split ? KernelRole.eight_split : half ? KernelRole.eight_half : KernelRole.eight
}

//! two to eight rows in one walk of the weights
def private encode_walk(enc : MetalComputeEncoder?; k : MetalKit; q : MulPart; s : MulSite; n : int64; x : MulX) {
    let f = s.w.fmt
    let c = use_cell(enc, k, f, walk_role(f, s.d, n, q.rows, q.form, q.half))
    let slot = bind_walk(enc, s.w)
    bind(enc, slot, (q.half ? x.half + uint64(q.row0 * n) * 2ul : x.f32 + uint64(q.row0 * n) * 4ul, s.y + uint64(q.row0 * s.stride) * 4ul))
    if (f == KqFmt.q8) {
        bind_value(enc, slot + 2, Q8MvArgs(ndim = uint(n), ddim = uint(s.d), nrows = uint(q.rows), xs4 = uint(n / 4l), ys = uint(s.stride)))
    } else {
        let args = KqMvArgs(ndim = uint(n), ddim = uint(s.d), ys = uint(s.stride), nr = uint(q.rows))
        if (kq_dense_b32(f)) {
            bind(enc, slot + 2, (uint(n), uint(s.d), args))
        } else {
            bind_value(enc, slot + 2, args)
        }
    }
    go(enc, c.threads, s.d, c.per)
}

def private encode_eights(enc : MetalComputeEncoder?; k : MetalKit; p : MulPlan; q : MulPart; s : MulSite; n : int64; x : MulX) {
    let tiles = q.rows / ROWS_A_PASS
    use_cell(enc, k, s.w.fmt, KernelRole.matrix8)
    if (p.x == XForm.half) {
        bind(enc, 0, (s.w.tail, s.w.strips, x.half))
        bind(enc, 4, s.w.w)
    } else {
        bind(enc, 0, (s.w.strips, s.w.w, x.grouped))
        bind(enc, 4, x.sums)
    }
    bind(enc, 3, s.y)
    bind(enc, 5, (uint(n), uint(s.stride)))
    bind_value(enc, 19, uint(tiles))
    go(enc, 256l, s.d * tiles, 16l)
}

//! three to eight rows in one walk of the weights, on 8x8 simdgroup matrices
def private encode_plain_eight(enc : MetalComputeEncoder?; k : MetalKit; q : MulPart; s : MulSite; n : int64; x : MulX) {
    let c = use_cell(enc, k, s.w.fmt, KernelRole.plain8)
    let slot = bind_plane(enc, s.w)
    bind(enc, slot, (x.f32 + uint64(q.row0 * n) * 4ul, s.y + uint64(q.row0 * s.stride) * 4ul,
        Rows8MmaArgs(k = uint(n), rows = uint(s.d), toks = uint(q.rows), ys = uint(s.stride))))
    go(enc, c.threads, s.d, 16l)
}

//! `n` floats of `x` under `scale` into half floats at `to`
def encode_halves(enc : MetalComputeEncoder?; k : MetalKit; x, to : MetalSpan; n : int64; scale : float = 1.0) {
    use_kernel(enc, k, "metal_half_rows")
    bind(enc, 0, (x, to, gk_f16_rows_args(uint(n), scale)))
    go(enc, 64l, n / 4l, 64l)
}

//! x's f32 rows into the form the plan reads
def encode_convert(enc : MetalComputeEncoder?; k : MetalKit; p : MulPlan; rows, n : int64; x : MulX) {
    if (p.x == XForm.half) {
        encode_halves(enc, k, x.f32, x.half, rows * n)
    } elif (p.x == XForm.grouped8) {
        use_kernel(enc, k, "MetalRows8Prep_metal_rows8_prep")
        let tiled = round_up(rows, ROWS_A_PASS)
        bind(enc, 0, (x.f32, x.grouped, x.sums, uint(n), uint(tiled)))
        go(enc, 256l, n / 32l * tiled, 256l)
    }
}

def private encode_unpack(enc : MetalComputeEncoder?; k : MetalKit; s : MulSite; n : int64; into : MetalSpan) {
    if (!has_kernel(s.w.fmt, KernelRole.unpack)) {
        let c = use_cell(enc, k, s.w.fmt, KernelRole.unpack_tiles)
        let at = bind_plane(enc, s.w)
        bind(enc, at, into)                     // the slots of a multiply's x and y, which it does not touch
        bind(enc, at + 1, (into, uint(n), uint(s.d), into))
        go(enc, c.threads, n, 64l, s.d / 64l)
        return
    }
    use_cell(enc, k, s.w.fmt, KernelRole.unpack)
    let slot = bind_plane(enc, s.w)
    bind(enc, slot, into)
    let blocks = s.d * n / 32l
    bind_value(enc, slot + 1, CvtArgs(total = uint(blocks)))
    go(enc, 256l, blocks, 256l)
}

def private encode_reduce(enc : MetalComputeEncoder?; k : MetalKit; q : MulPart; s : MulSite; part, y : MetalSpan) {
    let quads = q.rows * s.d / 4l
    use_kernel(enc, k, "metal_sk_reduce")
    bind(enc, 0, (part, y,
        SkReduceArgs(total = uint(quads), ksplit = uint(q.ways), cols4 = s.stride > s.d ? uint(s.d / 4l) : 0u, ld4 = uint(s.stride / 4l))))
    go(enc, 64l, quads, 64l)
}

//! where site `i`'s unpacked weights start in the group's scratch; its partial sums follow them. The plans that cut their weights
//! share the room past every other's
def private scratch_at(plans : array<MulPlan>; i : int) : uint64 {
    var at = 0ul
    for (j in range(i)) {
        at += plans[j].slices == 1l ? mul_scratch(plans[j]) : 0ul
    }
    return at
}

//! One of the cut plans' two rooms, sized for the largest: one plan's sums are added up while another's piece is unpacked in it
struct private SliceRoom {
    unpacked : uint64
    bytes : uint64          //! ... and behind them the partial sums
}

def private slice_room(plans : array<MulPlan>) : SliceRoom {
    var r = SliceRoom()
    var partial = 0ul
    for (p in plans) {
        if (p.slices > 1l) {
            r.unpacked = max(r.unpacked, scratch_aligned(p.unpacked))
            partial = max(partial, scratch_aligned(p.partial))
        }
    }
    r.bytes = r.unpacked + partial
    return r
}

//! the scratch bytes one `encode_muls` over these plans takes
def muls_scratch(plans : array<MulPlan>) : uint64 => scratch_at(plans, length(plans)) + 2ul * slice_room(plans).bytes

//! there is a kernel for each
def muls_served(plans : array<MulPlan>) : bool {
    for (p in plans) {
        return false if (empty(p.parts))
    }
    return true
}

//! what the plans miss, by format
def note_missing(var gaps : table<KqFmt; MulHas>; plans : array<MulPlan>) {
    for (p in plans) {
        if (uint(p.missing) != 0u) {
            gaps[p.fmt] = (gaps?[p.fmt] ?? MulHas()) | p.missing
        }
    }
}

//! what a model of these formats goes the slow way for, a line each: a kernel one of them has none of
def missing_lines(formats : array<KqFmt>; gaps : table<KqFmt; MulHas>) : array<string> {
    var out : array<string>
    out |> reserve(length(formats) * 3)
    for (f in formats) {
        let name = format_name(f)
        for (why in missing_words(gaps?[f] ?? MulHas())) {
            out |> push("{name}: {why}")
        }
        if (!metal_fuses(f)) {
            out |> push("{name}: no fused kernels for one stream's step: every layer of it runs the separate ones")
        }
    }
    return <- out
}

def private part_out(p : MulPlan; q : MulPart; at : int; s : MulSite; partials : MetalSpan) : MetalSpan {
    return s.y + uint64(q.row0 * s.stride) * 4ul if (q.ways == 1l)
    var off = 0ul
    for (j in range(at)) {
        let o & = unsafe(p.parts[j])
        off += o.ways > 1l ? uint64(o.ways * o.rows) * uint64(s.d) * 4ul : 0ul
    }
    return partials + off
}

def private encode_parts(enc : MetalComputeEncoder?; k : MetalKit; p : MulPlan; s : MulSite; n : int64; x : MulX; unpacked, partials : MetalSpan) {
    for (q, j in p.parts, count()) {
        if (q.form == MulForm.gemv) {
            encode_row(enc, k, q, s, n, x)
        } elif (q.form == MulForm.rows2 || q.form == MulForm.rows2_tile || q.form == MulForm.walk) {
            encode_walk(enc, k, q, s, n, x)
        } elif (q.form == MulForm.rows8) {
            encode_eights(enc, k, p, q, s, n, x)
        } elif (q.form == MulForm.plain8) {
            encode_plain_eight(enc, k, q, s, n, x)
        } else {
            encode_window(enc, k, p, q, s, n, x, unpacked, part_out(p, q, j, s, partials))
        }
    }
}

def private encode_reduces(enc : MetalComputeEncoder?; k : MetalKit; p : MulPlan; s : MulSite; partials : MetalSpan) {
    for (q, j in p.parts, count()) {
        if (q.ways > 1l) {
            encode_reduce(enc, k, q, s, part_out(p, q, j, s, partials), s.y + uint64(q.row0 * s.stride) * 4ul)
        }
    }
}

//! the plane from its row `row` of `n` weights on; whole superblocks lie ahead of it
def private plane_from(p : MetalPlane; row, n : int64) : MetalPlane {
    let f = p.fmt
    if (metal_reads_disk(f)) {
        let at = uint64(kq_disk_bytes(f, row * n))
        return MetalPlane(fmt = f, w = p.w + at, strips = p.strips + at, tail = p.tail + at)
    }
    let units = row * n / kq_unit(f)
    let strips = kq_dense_b32(f) ? kq_sbytes(f, units) : units * metal_kq_scale_row(f)
    let halves = kq_dense_b32(f) ? 0l : units * kq_scale_d_tail(f)
    return MetalPlane(fmt = f, w = p.w + uint64(units * kq_qsb(f)), strips = p.strips + uint64(strips),
        tail = p.tail + uint64(halves != 0l ? halves : strips))
}

struct private Slice {
    plan : int
    s : MulSite
}

//! The plans that cut their weights, slice after slice through two rooms: while one multiplies, the next is unpacked beside it
//! and the partial sums of the one before are added up
def private encode_slices(enc : MetalComputeEncoder?; k : MetalKit; plans : array<MulPlan>; sites : array<MulSite>; n : int64; x : MulX;
                          scratch : MetalSpan) {
    var turns : array<Slice>
    turns |> reserve(long_length(plans) * MOST_SLICES)
    for (p, s, i in plans, sites, count()) {
        if (p.slices > 1l) {
            let d = s.d / p.slices
            for (c in range64(p.slices)) {
                turns |> push(Slice(plan = i, s = MulSite(w = plane_from(s.w, c * d, n), d = d, y = s.y + uint64(c * d) * 4ul, stride = s.stride)))
            }
        }
    }
    let room = slice_room(plans)
    let last = length(turns)
    for (step in range(last + 2)) {
        if (step > 0) {
            fence(enc)
        }
        if (step >= 1 && step <= last) {
            let own = scratch + uint64((step - 1) % 2) * room.bytes
            encode_parts(enc, k, plans[turns[step - 1].plan], turns[step - 1].s, n, x, own, own + room.unpacked)
        }
        if (step < last) {
            encode_unpack(enc, k, turns[step].s, n, scratch + uint64(step % 2) * room.bytes)
        }
        if (step >= 2) {
            encode_reduces(enc, k, plans[turns[step - 2].plan], turns[step - 2].s, scratch + uint64(step % 2) * room.bytes + room.unpacked)
        }
    }
}

//! Several planes over one x, side by side: `plans[i]` is `pick_mul`'s answer for `sites[i]` and its format. It fences
//! between its own steps; the caller fences ahead of it and after it. `scratch` holds `muls_scratch(plans)` bytes
def encode_muls(enc : MetalComputeEncoder?; k : MetalKit; plans : array<MulPlan>; sites : array<MulSite>; n : int64; x : MulX;
                scratch : MetalSpan) {
    var unpacks, reduces, cuts = false
    for (p, s, i in plans, sites, count()) {
        if (p.slices > 1l) {
            cuts = true
            continue
        }
        if (p.unpacked != 0ul) {
            encode_unpack(enc, k, s, n, scratch + scratch_at(plans, i))
            unpacks = true
        }
        reduces ||= p.partial != 0ul
    }
    if (unpacks) {
        fence(enc)
    }
    for (p, s, i in plans, sites, count()) {
        if (p.slices == 1l) {
            let own = scratch + scratch_at(plans, i)
            encode_parts(enc, k, p, s, n, x, own, own + scratch_aligned(p.unpacked))
        }
    }
    if (reduces) {
        fence(enc)
        for (p, s, i in plans, sites, count()) {
            if (p.slices == 1l) {
                encode_reduces(enc, k, p, s, scratch + scratch_at(plans, i) + scratch_aligned(p.unpacked))
            }
        }
    }
    if (cuts) {
        encode_slices(enc, k, plans, sites, n, x, scratch + scratch_at(plans, length(plans)))
    }
}

//! `rows` rows of a token table by the ids at `tok`, as floats into `x`, each value times `scale`
def encode_table_rows(enc : MetalComputeEncoder?; k : MetalKit; p : MetalPlane; tok, x : MetalSpan; dim, rows : int64; scale : float = 1.0) {
    let c = use_cell(enc, k, p.fmt, KernelRole.embed)
    var slot = 2
    if (kq_dense_b32(p.fmt)) {
        bind(enc, 0, (p.strips, p.w))
    } else {
        slot = bind_plane(enc, p)
    }
    bind(enc, slot, (tok, x))
    if (p.fmt == KqFmt.q8) {
        bind(enc, slot + 2, (uint(dim), scale))
    } elif (kq_dense_b32(p.fmt)) {
        bind_value(enc, slot + 2, EmbedB32Args(dim = uint(dim), escale = scale))
    } else {
        bind_value(enc, slot + 2, EmbedKqArgs(dim = uint(dim), nsb = uint(dim / KQ_SB_ELEMS), escale = scale))
    }
    go(enc, c.threads, p.fmt == KqFmt.q8 ? dim : dim / 16l, 64l, rows)
}

// ===== one row, fused: `metal_fuses` says which formats have these =====

let private NO_PLANE = 0xFFFFFFFFu

//! a fused kernel, its row stash cut to `n` values
def private use_fused(enc : MetalComputeEncoder?; k : MetalKit; f : KqFmt; r : KernelRole; n : int64) {
    let c = use_cell(enc, k, f, r)
    use_kernel(enc, k, c.entry, c.tgmem - uint64(KQ_FAT_MAX_N) * 4ul + uint64(n) * 4ul)
}

//! plane `i` of a fused multiply; where its scales' halves are, counted from its strips
def private bind_fused(enc : MetalComputeEncoder?; i : int; p : MetalPlane) : uint {
    bind(enc, i * 3, p.strips)
    if (kq_sb(p.fmt)) {
        bind(enc, i * 3 + 1, p.strips)
        bind(enc, i * 3 + 2, p.w)
    } else {
        bind(enc, i * 3 + 1, p.w)
    }
    return uint((p.tail.off - p.strips.off) / 2ul)
}

//! one row `x` normed under `norm` and multiplied by up to three planes of one format
def fused_norm(enc : MetalComputeEncoder?; k : MetalKit; x, norm : MetalSpan; n : int64; eps : float; sites : array<MulSite>) {
    use_fused(enc, k, sites[0].w.fmt, KernelRole.fused_norm, n)
    var starts, rows, tails : uint[3]
    var groups = 0l
    for (i in range(3)) {
        let here = i < length(sites)
        let s & = unsafe(sites[here ? i : 0])
        tails[i] = bind_fused(enc, i, s.w)
        bind(enc, 10 + i, s.y)
        starts[i] = here ? uint(groups) : NO_PLANE
        rows[i] = here ? uint(s.d) : 0u
        groups += here ? (s.d + 15l) / 16l : 0l
    }
    bind(enc, 9, x)
    bind(enc, 13, norm)
    bind_value(enc, 16, KqFatArgs(n = uint(n), eps = eps, rows0 = rows[0], rows1 = rows[1], rows2 = rows[2], tg1 = starts[1], tg2 = starts[2],
        dd0 = tails[0], dd1 = tails[1], dd2 = tails[2]))
    go(enc, 256l, groups, 1l)
}

//! one row `x` multiplied by `s`, the row at `to` added
def fused_add(enc : MetalComputeEncoder?; k : MetalKit; x, to : MetalSpan; n : int64; s : MulSite) {
    use_fused(enc, k, s.w.fmt, KernelRole.fused_add, n)
    var tail = 0u
    for (i in range(3)) {
        tail = bind_fused(enc, i, s.w)
        bind(enc, 10 + i, s.y)
    }
    bind(enc, 9, x)
    bind(enc, 14, to)
    bind_value(enc, 16, KqFatArgs(n = uint(n), rows0 = uint(s.d), tg1 = NO_PLANE, tg2 = NO_PLANE, dd0 = tail))
    go(enc, 256l, s.d, 16l)
}

//! one row `x` normed under `norm` (and kept at `normed`), then SiLU of its product by `gate` times its product by `up`, `d`
//! values at `y`; the two planes are of one format
def fused_gate(enc : MetalComputeEncoder?; k : MetalKit; x, norm, normed : MetalSpan; n : int64; eps : float; gate, up : MetalPlane; d : int64; y : MetalSpan) {
    use_fused(enc, k, gate.fmt, KernelRole.fused_gate, n)
    let gate_tail = bind_fused(enc, 0, gate)
    let up_tail = bind_fused(enc, 1, up)
    bind_fused(enc, 2, up)
    bind(enc, 9, (x, y))
    bind(enc, 13, norm)
    bind(enc, 15, (normed,
        KqFatArgs(n = uint(n), eps = eps, rows0 = uint(d), rows1 = uint(d), tg1 = NO_PLANE, tg2 = NO_PLANE, dd0 = gate_tail, dd1 = up_tail)))
    go(enc, 256l, d, 16l)
}
