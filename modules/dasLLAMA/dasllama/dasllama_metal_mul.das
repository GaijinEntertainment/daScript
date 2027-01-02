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
                              (g_env_metal.rows_mm8, "ROWS_MM8", "a step's rows, three to eight of them and each eight of more, stay off the matrix unit's eight-row tiles"),
                              (g_env_metal.kq_half, "KQ_HALF", "two to eight rows, and each eight of a step of more, are read as floats, whatever the box's race says")]) {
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

//! `land` for a step or a round: the thread asks whether the GPU is done until it is. One that sleeps is woken late, and a chip with little else to do
//! slows its GPU down meanwhile (DASLLAMA_METAL_WAIT_SPIN)
def land_step(var cbs : array<MetalCommandBuffer?>) {
    if (g_env_metal.wait_spin && !empty(cbs)) {
        metal_spin_until_done(cbs[length(cbs) - 1])
    }
    land(cbs)
}

//! waits these buffers out; none is no wait
def land(var cbs : array<MetalCommandBuffer?>) {
    let err = landed(cbs)
    if (!empty(err)) {
        panic("dasLLAMA metal: the GPU failed a pass: {err}")
    }
}

//! waits `cbs` out and lets them go; returns what the GPU says of the first that failed, "" = none did
def private landed(var cbs : array<MetalCommandBuffer?>) : string {
    return "" if (empty(cbs))
    metal_wait_until_completed(cbs[length(cbs) - 1])
    var err = ""
    for (c in cbs) {
        if (metal_command_buffer_failed(c) && empty(err)) {
            err = metal_command_buffer_error(c)
        }
        metal_release(c)
    }
    cbs |> clear()
    return err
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
    r.plain_tiles = f == KqFmt.q8 ? !box_has_matrix_unit() : !metal_tensor_crowned("kq_mulmm_{f}")
    return r
}

//! the box's race of a format's experts, and where it ran none, that of its plain multiply. A format whose race was lost still goes in the matrix unit's
//! tiles while an expert has few rows: the unit takes eight or sixteen of them in less than a tile's time. q8 has a race for any number of rows alone
[arch(at="../ARCHITECTURE_GPU_PREFILL_MOE.md#prefill-moe-kq-twin-pick")]
def private expert_race(f : KqFmt) : ExpertTiles {
    let own = "moe_mulmm_{f}"
    if (metal_tensor_crowned(own)) return ExpertTiles.unit
    if (f == KqFmt.q8) return ExpertTiles.plain
    return !metal_tensor_raced(own) && metal_tensor_crowned("kq_mulmm_{f}") ? ExpertTiles.unit : ExpertTiles.unit_few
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
        box.experts[int(f)] = half_tiles ? expert_race(f) : ExpertTiles.plain
        read_step_races(f, box)
    }
    return box
}

//! a race of so many rows of a step, by one tile and by what takes eight; `window` = of three to eight, in a window's tile, not the matrix unit's of eight
struct StepRace {
    rows : int64
    window : bool
}

//! The race's name. It is against what the eights go by, so a run whose settings take a kernel from them has races of its own names: a tune file keeps
//! both, and neither run goes by the other's
def step_tile_crown(f : KqFmt; race : StepRace; rows_mt, rows_mm8, kq_half : bool) : string
    => "kq_{race.window ? "window" : "tile"}{race.rows}_{f}{rows_mt ? "" : "_no_rows_mt"}{rows_mm8 ? "" : "_no_rows_mm8"}{kq_half ? "" : "_no_kq_half"}"

//! ... under this run's settings
def step_tile_crown(f : KqFmt; race : StepRace) : string => step_tile_crown(f, race, g_env_metal.rows_mt, g_env_metal.rows_mm8, g_env_metal.kq_half)

def step_tile_crown(f : KqFmt; rows : int64) : string => step_tile_crown(f, StepRace(rows = rows))

//! the counts from `least` to `most` rows of a step of `f` that have races of their own here (`step_rung`)
def private raced_counts(f : KqFmt; box : BoxPicks; least, most : int64) : array<int64> {
    let by_rows8 = takes_rows8(mul_has(f), box)
    return <- [for (rows in range64(least, most + 1l)); rows; where rows == step_rung(rows, by_rows8, in_passes(f, box))]
}

//! The races a step of `f` has here, in the order they run. Up to eight rows: the matrix unit's tile of eight against walks, but not in q8, where the rows8
//! kernels take them, or with the unit off; then a window's tile against the winner. More: a window's tile against what takes eight
def step_races(f : KqFmt; box : BoxPicks) : array<StepRace> {
    let has = mul_has(f)
    let eights = g_env_metal.tensor && f != KqFmt.q8 && has.tiles8 && !takes_rows8(has, box)
    let few <- raced_counts(f, box, 3l, ROWS_A_PASS)
    var races <- [for (rows in few); StepRace(rows = rows); where eights]
    races |> push_from([for (rows in few); StepRace(rows = rows, window = true)], [for (rows in raced_counts(f, box, ROWS_A_PASS + 1l, METAL_STEP_ROWS)); StepRace(rows = rows)])
    return <- races
}

//! the rows whose race crowned one tile, as `BoxPicks.one_tile_rows` has them, or `few_in_window_tile`
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#kq-rows-crown")]
def private step_tiles_won(f : KqFmt; box : BoxPicks; window : bool) : uint {
    var bits = 0u
    for (rows in raced_counts(f, box, 3l, window ? ROWS_A_PASS : METAL_STEP_ROWS)) {
        if (metal_tensor_crowned(step_tile_crown(f, StepRace(rows = rows, window = window)))) {
            bits |= step_rung_bits(rows, takes_rows8(mul_has(f), box), in_passes(f, box))
        }
    }
    return bits
}

//! the winners of the races of a step's rows of `f`, into `box`, whose own races and probes say which of them there are
def private read_step_races(f : KqFmt; var box : BoxPicks) {
    box.one_tile_rows[int(f)] = step_tiles_won(f, box, false)
    box.few_in_window_tile[int(f)] = step_tiles_won(f, box, true)
}

//! `planes` planes of `d` x `n` weights that a step multiplies side by side
struct RaceSite {
    d : int64
    n : int64
    planes : int = 1
    x_free : bool = true        //!< false = its x is held as floats: a conversion is a dispatch of the step's
}

//! What a step multiplies, a layer's and the vocabulary's: a table too wide to cut along its rows' values, a gate and an up side by side, an output whose
//! x the step has as floats alone, and the keys and values, side by side and narrow. None is more weights than another's plane has, so one plane serves for
//! any. The widest is the first, so that no row `pack_rows` moves overlaps its new place
let private RACE_SITES = fixed_array(RaceSite(d = 81920l, n = 512l), RaceSite(d = 8192l, n = 5120l, planes = 2), RaceSite(d = 5120l, n = 8192l, x_free = false),
    RaceSite(d = 512l, n = 5120l, planes = 2))
let private RACE_WEIGHTS = 8192l * 5120l
let private RACE_BYTES = 64l << 20l     //! the least weights one arm reads, in whole sets of the sites' planes: more than the GPU's last-level cache keeps

//! a site in a race: its rows in every form a kernel reads, where its products go, and its planes' plans
struct private RaceStage {
    site : RaceSite = RaceSite()
    x : MulX = MulX()
    y_off : uint64              //!< bytes into the products
    eights : array<MulPlan>
    tile : array<MulPlan>
}

//! the plans of a site's planes in an arm of `race`: `tile` = the one tile
def race_plans(f : KqFmt; site : RaceSite; race : StepRace; tile : bool; box : BoxPicks) : array<MulPlan> {
    var forced = box
    let bit = row_bit(race.rows)
    forced.few_in_window_tile[int(f)] = race.window && tile ? bit : 0u
    if (!race.window) {
        forced.few_tiles ||= tile
        forced.one_tile_rows[int(f)] = tile ? forced.one_tile_rows[int(f)] | bit : forced.one_tile_rows[int(f)] & ~bit
    }
    return <- [for (_ in range(site.planes)); pick_mul(mul_ask(f, site.d, site.n, race.rows, true, site.x_free), forced)]
}

//! the planes a race walks, whole sets of its sites'
def private ring_planes(f : KqFmt) : int64 {
    var planes = 0l
    var bytes = 0l
    for (s in RACE_SITES) {
        planes += int64(s.planes)
        bytes += int64(s.planes) * race_weight_bytes(f, s.d, s.n)
    }
    return (RACE_BYTES + bytes - 1l) / bytes * planes
}

//! one site's multiplies, and ahead of them the conversion of an x that is there as floats alone; without one the fence stays, so both arms wait alike
def private encode_stage(enc : MetalComputeEncoder?; k : MetalKit; s : RaceStage; sites : array<MulSite>; plans : array<MulPlan>; rows : int64; room : MetalSpan) {
    if (!s.site.x_free) {
        if (plans[0].convert) {
            encode_convert(enc, k, plans[0], rows, s.site.n, s.x)
        }
        fence(enc)
    }
    encode_muls(enc, k, plans, sites, s.site.n, s.x, room)
}

//! the sites' multiplies of a step, one site behind another, every set of planes into the same place of `y`
[arch(at="../ARCHITECTURE_MEASUREMENT_KERNEL_RACE.md#kernel-race-fidelity")]
def private encode_race(enc : MetalComputeEncoder?; k : MetalKit; planes : array<MetalPlane>; stages : array<RaceStage>; tile : bool; rows : int64; y, room : MetalSpan) {
    var at = 0
    while (at < length(planes)) {
        for (s in stages) {
            if (at != 0) {
                fence(enc)
            }
            var inscope sites <- [for (i in range(s.site.planes));
                mul_site(planes[at + i], s.site.d, y + s.y_off + uint64(int64(i) * METAL_STEP_ROWS * s.site.d) * 4ul, s.site.d)]
            if (tile) {
                encode_stage(enc, k, s, sites, s.tile, rows, room)
            } else {
                encode_stage(enc, k, s, sites, s.eights, rows, room)
            }
            at += s.site.planes
        }
    }
}

//! moves the `rows` rows a step has of each plane together, past what a tile writes beyond them; the floats there are
def private pack_rows(y : MetalBuffer?; stages : array<RaceStage>; rows : int64) : int64 {
    var to = 0l
    unsafe {
        var at = reinterpret<float?>(metal_buffer_contents(y))
        for (s in stages) {
            for (i in range64(s.site.planes)) {
                let from = int64(s.y_off / 4ul) + i * METAL_STEP_ROWS * s.site.d
                for (r in range64(from == to ? 0l : rows)) {
                    memcpy(at + to + r * s.site.d, at + from + r * s.site.d, s.site.d * 4l)
                }
                to += rows * s.site.d
            }
        }
    }
    return to
}

//! a race before it is timed: a tile of eight that alone does not build on this box has lost, and any other kernel that does not leaves the race not run
def untimed_race(family, kit_err, tile_err : string) : MetalTensorRaceResult {
    let lost = empty(kit_err) && !empty(tile_err)
    return MetalTensorRaceResult(family = family, winner = lost ? "simdgroup" : "", base_ms = -1.0lf, twin_ms = -1.0lf, note = lost ? tile_err : kit_err)
}

//! room for `METAL_STEP_ROWS` rows of `n` floats in every form a kernel reads, the first two forms filled
def private race_x(dev : MetalDevice?; n : int64) : MulX {
    let count = METAL_STEP_ROWS * n
    var inscope floats <- race_x_f32(int(count))
    var inscope halves <- race_x_f16(int(count))
    let values = uint64(count)
    return MulX(f32 = MetalSpan(buf = metal_buffer_from(dev, values * 4ul, unsafe(addr<void?>(floats[0])))),
        half = MetalSpan(buf = metal_buffer_from(dev, values * 2ul, unsafe(addr<void?>(halves[0])))),
        grouped = MetalSpan(buf = metal_new_buffer(dev, values * 2ul)), sums = MetalSpan(buf = metal_new_buffer(dev, values * 4ul)))
}

//! a step's own dispatch ahead writes the eight-row table beside the floats where x is free: the race has it there before it is timed
def private fill_tables(k : MetalKit; stages : array<RaceStage>; rows : int64) {
    var inscope gpu = MetalPass()
    var enc = open_pass(gpu, k)
    for (s in stages) {
        if (s.site.x_free && s.eights[0].x == XForm.grouped8) {
            encode_convert(enc, k, s.eights[0], round_up(rows, ROWS_A_PASS), s.site.n, s.x)
        }
    }
    await_pass(gpu)
}

//! A step's rows as the drivers multiply them (`encode_muls`): by what takes eight and by one tile over them all, in each of `races`. The kernels are this
//! race's own: what does not build here stops no other format's
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#kq-rows-crown")]
def race_step_tiles(f : KqFmt; races : array<StepRace>; given : BoxPicks) : array<MetalTensorRaceResult> {
    var results : array<MetalTensorRaceResult>
    results |> reserve(length(races))
    var box = given
    var k <- make_kit()
    kit_add_format(k, f, false)
    let kit_err = k.err
    kit_add_eights(k, f)
    let few_err = empty(kit_err) ? k.err : ""       // the tile of eight's own: the races of more rows do without it
    box.few_tiles &&= empty(few_err)
    var inscope stages : array<RaceStage>
    stages |> reserve(length(RACE_SITES))
    var y_floats = 0l
    for (s in RACE_SITES) {
        stages |> emplace(RaceStage(site = s, x = race_x(k.dev, s.n), y_off = uint64(y_floats) * 4ul))
        y_floats += int64(s.planes) * METAL_STEP_ROWS * s.d
    }
    var ring <- plane_ring(k.dev, f, RACE_WEIGHTS, ring_planes(f))
    var inscope planes <- [for (p in ring); MetalPlane(fmt = f, w = MetalSpan(buf = p.bq), strips = MetalSpan(buf = p.bs), tail = MetalSpan(buf = p.bs, off = p.doff))]
    var by_eight = metal_new_buffer(k.dev, uint64(y_floats) * 4ul)
    var by_tile = metal_new_buffer(k.dev, uint64(y_floats) * 4ul)
    for (race in races) {
        let rows = race.rows
        var scratch = 256ul
        for (s in stages) {
            s.eights <- race_plans(f, s.site, race, false, box)
            s.tile <- race_plans(f, s.site, race, true, box)
            scratch = max(scratch, max(muls_scratch(s.eights), muls_scratch(s.tile)))
        }
        var room = metal_new_buffer(k.dev, scratch)
        var r = untimed_race(step_tile_crown(f, race), kit_err, rows <= ROWS_A_PASS && !race.window ? few_err : "")
        if (empty(r.note)) {
            fill_tables(k, stages, rows)
            race_pair_ms(k.queue, 5, r.base_ms, r.twin_ms, $(enc) {
                encode_race(enc, k, planes, stages, false, rows, MetalSpan(buf = by_eight), MetalSpan(buf = room))
            }, $(enc) {
                encode_race(enc, k, planes, stages, true, rows, MetalSpan(buf = by_tile), MetalSpan(buf = room))
            })
            pack_rows(by_eight, stages, rows)
            kq_race_verdict(r, by_eight, by_tile, int(pack_rows(by_tile, stages, rows)))
        }
        if (r.winner == "tensor" && !race.window) {
            box.one_tile_rows[int(f)] |= step_rung_bits(rows, takes_rows8(mul_has(f), box), in_passes(f, box))      // the longer races' eights go in the tile of eight where it won
        }
        results |> push(r)
        metal_release(room)
    }
    knee_ring_release(ring)
    for (s in stages) {
        release_handles(s.x.f32.buf, s.x.half.buf, s.x.grouped.buf, s.x.sums.buf)
    }
    release_handles(by_eight, by_tile)
    delete k
    return <- results
}

//! The races of a step's rows in `formats`. They time the forms, the walks and the cuts the other races chose, so they run behind those, with their crowns and
//! knees in place
def metal_step_tiles_race(formats : array<KqFmt>) : array<MetalTensorRaceResult> {
    var results : array<MetalTensorRaceResult>
    var k <- make_kit()
    if (k.dev != null) {
        let box = box_picks(k)
        for (f in formats) {
            results |> push_from(race_step_tiles(f, step_races(f, box), box))
        }
    }
    delete k
    return <- results
}

//! At a load: runs the races of a step's rows of `formats` that the tune file in force does not name, and keeps them there where it may (`keep_held_races`).
//! `box` takes their winners
[arch(at="../ARCHITECTURE_MEASUREMENT_FAT_START.md#box-runtime-file")]
def settle_step_tiles(var box : BoxPicks; formats : array<KqFmt>) {
    return if (!tune_policy_keeps_crowns(tune_policy_env()))
    var ran = 0
    for (f in formats) {
        var inscope owed <- [for (race in step_races(f, box)); race; where !metal_tensor_raced(step_tile_crown(f, race))]
        continue if (empty(owed))
        for (r in race_step_tiles(f, owed, box)) {
            ran += hold_race(r, "up to eight rows at a time", "one tile") ? 1 : 0
        }
        read_step_races(f, box)
    }
    keep_load_races(ran)
}

//! The name of a model's race of a step of so many rows, by the fused kernels and by separate ones, which are the crowned side. `model` = its family, formats,
//! width and layers; the settings that take a kernel from either side are in the name too
def fused_race_name(model : string; rows : int64) : string {
    let by & = unsafe(g_env_metal)
    let marks = "{by.tensor ? "" : "_no_unit"}{by.kq_half ? "" : "_no_kq_half"}{by.moe_aff_pair ? "" : "_no_aff_pair"}{by.moe_row_tiles ? "" : "_no_row_tiles"}"
    let sizes = by.rowgrid_rows == 2 && by.gemv_tg == 4 ? "" : "_grid{by.rowgrid_rows}_tg{by.gemv_tg}"
    return "apart{rows}_{model}{get_metal_b32_moe_wide() ? "" : "_no_wide"}{marks}{sizes}"
}

//! the GPU's milliseconds from the first start to the last end of what was sent in `p`, waited out; -1 = some of it failed
def private sent_ms(var p : MetalPass) : double {
    let last = p.sent[length(p.sent) - 1]
    metal_wait_until_completed(last)
    let ms = (metal_command_buffer_gpu_end_time(last) - metal_command_buffer_gpu_start_time(p.sent[0])) * 1000.0lf
    return empty(landed(p.sent)) ? ms : -1.0lf
}

let private RACED_PAIRS = 5                 //! timed steps a side

//! One step of each side in turn, in the driver's own passes: what the fused kernels save is fences, and `race_pair_ms`'s encoder has none to save. The
//! fused side is the one in use. `fails` = its step did not run through, and there is no result
def private race_fused(name : string; var p : MetalPass; step : block<(fused : bool) : void>) : tuple<race : MetalTensorRaceResult; fails : bool> {
    var r = MetalTensorRaceResult(family = name)
    var fails = false
    race_pairs_ms(RACED_PAIRS, r.base_ms, r.twin_ms) $(apart) {
        invoke(step, !apart)
        let ms = sent_ms(p)
        fails ||= ms < 0.0lf && !apart
        return ms
    }
    if (r.base_ms < 0.0lf) {
        r.note = "a step failed"
    } else {
        r.winner = r.twin_ms < r.base_ms ? "tensor" : "simdgroup"
    }
    return (race = r, fails = fails)
}

//! At a load: the counts of rows, up to `most`, at which a step of this model goes by the fused kernels, a bit each (`row_bit`). `step` sends such a step in
//! `p`, one way or the other. What the tune file in force does not name is raced and kept; where nothing is to be raced, it is every count
[arch(at="../ARCHITECTURE_MEASUREMENT_FAT_START.md#box-runtime-file")]
def settle_fused(var p : MetalPass; model : string; most : int64; step : block<(rows : int64; fused : bool) : void>) : uint {
    var bits = 0u
    var ran = 0
    for (rows in range64(1l, most + 1l)) {
        let name = fused_race_name(model, rows)
        var fails = false
        if (!metal_tensor_raced(name) && tune_policy_keeps_crowns(tune_policy_env())) {
            let r = race_fused(name, p, $(fused) => invoke(step, rows, fused))
            fails = r.fails
            ran += hold_race(r.race, fails ? "separate ones" : "the fused kernels", "separate ones") ? 1 : 0
        }
        if (!fails && !metal_tensor_crowned(name)) {
            bits |= row_bit(rows)
        }
    }
    keep_load_races(ran)
    return bits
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

//! the matrix unit's tile of eight rows, whole and cut
def private kit_add_eights(var k : MetalKit; f : KqFmt) {
    for (r in [KernelRole.tile8, KernelRole.split8]) {
        let c = kernel_cell(f, r)
        if (!empty(c.source)) {
            kit_add(k, c.source, c.entry, c.fastmath, c.tgmem)
        }
    }
}

//! the kernels that multiply planes of format `f`, but for those over a stack of experts (`kit_add_expert_format`); `eights` = the matrix unit's tile of eight rows too, where the box has a use for it
def kit_add_format(var k : MetalKit; f : KqFmt; eights : bool = true) {
    if (!metal_serves(f) && empty(k.err)) {
        k.err = "no kernels multiply {f} planes"
    }
    kit_add_common(k)
    let raced = format_race(f)
    var box = BoxPicks(rows8 = k.rows8)
    box.raced[int(f)] = raced
    let few_tile_won = (step_tiles_won(f, box, false) & FEW_ROWS_BITS) != 0u
    for (r in type<KernelRole>) {
        continue if (r == KernelRole.tile8 || r == KernelRole.split8 || is_expert_role(r))
        let c = kernel_cell(f, r)
        if (!empty(c.source) && role_runs(r, !raced.plain_tiles, few_tile_won, k.rows8)) {
            kit_add(k, c.source, c.entry, c.fastmath, c.tgmem)
        }
    }
    if (eights && role_runs(KernelRole.tile8, !raced.plain_tiles, few_tile_won, k.rows8)) {
        kit_add_eights(k, f)
    }
}

//! the kit has the kernel: it is there for the format, was asked for, and built
def kit_has(k : MetalKit; f : KqFmt; r : KernelRole) : bool {
    let c = kernel_cell(f, r)
    return !empty(c.source) && key_exists(k.kernels, c.entry)
}

//! adds a kernel that has another to do its work where it does not build; whether it did
def private kit_try(var k : MetalKit; f : KqFmt; r : KernelRole; other : string) : bool {
    return false if (!empty(k.err))
    let c = kernel_cell(f, r)
    return false if (empty(c.source))
    kit_add(k, c.source, c.entry, c.fastmath, c.tgmem)
    return true if (empty(k.err))
    to_log(LOG_WARNING, "SLOW PATH metal: {k.err} - {other}\n")
    k.err = ""
    return false
}

//! the matrix unit's tiles of a stack of experts; false = they do not build here
def private kit_add_expert_tiles(var k : MetalKit; f : KqFmt) : bool {
    let other = "experts in {f} go in the plain tiles"
    return false if (!kit_try(k, f, KernelRole.expert_tile, other) || !kit_try(k, f, KernelRole.expert_tile128, other))
    return g_metal_moe_rem_wide && kit_try(k, f, KernelRole.expert_rest, "an expert's last rows go in tiles of 32") || kit_try(k, f, KernelRole.expert_rest32, other)
}

//! the kernels that multiply a stack of experts' planes, `dasllama_metal_routed`'s, by the tiles the box's races picked; `box` is set to the plain ones where
//! the matrix unit's do not build
def kit_add_expert_format(var k : MetalKit; f : KqFmt; var box : BoxPicks) {
    if (box.experts[int(f)] != ExpertTiles.plain && !kit_add_expert_tiles(k, f)) {
        box.experts[int(f)] = ExpertTiles.plain
    }
    for (r in type<KernelRole>) {
        let plain = r == KernelRole.expert_plain
        continue if (!is_expert_role(r) || int(r) >= int(KernelRole.expert_tile) && !plain || plain && box.experts[int(f)] == ExpertTiles.unit)
        let c = kernel_cell(f, r)
        if (!empty(c.source)) {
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

//! the plane's spans from slot `at` on; the next free slot
def bind_plane(enc : MetalComputeEncoder?; p : MetalPlane; at : int = 0) : int {
    if (p.fmt == KqFmt.q8) {
        bind(enc, at, (p.w, p.w))
        return at + 2
    }
    bind(enc, at, (p.tail, p.strips, p.w))
    return at + 3
}

//! ... in the order the kernels of one to eight rows take it: a 32-block format's quants lead
def bind_walk(enc : MetalComputeEncoder?; p : MetalPlane; at : int = 0) : int {
    return bind_plane(enc, p, at) if (!kq_dense_b32(p.fmt))
    bind(enc, at, (p.w, p.strips))
    return at + 2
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
    let half = p.x == XForm.half && q.form != MulForm.tile8 && q.form != MulForm.split8     // those two read floats, whatever a plan's other parts read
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

//! the box's race crowned the staged-grid form of the format's one-row walk
def slab_crowned(f : KqFmt) : bool => metal_tensor_crowned("kq_gemv_{f}_f4")

//! which of a format's kernels multiplies one row, by the shape
def private row_role(f : KqFmt; d, n : int64) : KernelRole {
    if (kq_dense_b32(f)) {
        return b32_wide_fits(d) ? KernelRole.row_wide : b32_narrow(d, n, 1l) ? KernelRole.row_split : KernelRole.row
    }
    let short = f == KqFmt.q8 ? n <= GEMV_SG_MAX_N : n < 3072l || d <= 1024l
    if (short && has_kernel(f, KernelRole.row_short)) return KernelRole.row_short
    if (has_kernel(f, KernelRole.row_slab) && slab_crowned(f)) return KernelRole.row_slab
    return KernelRole.row
}

def private encode_row(enc : MetalComputeEncoder?; k : MetalKit; q : MulPart; s : MulSite; n : int64; x : MulX) {
    let c = use_cell(enc, k, s.w.fmt, row_role(s.w.fmt, s.d, n))
    let slot = bind_walk(enc, s.w)
    bind(enc, slot, (x.f32 + uint64(q.row0 * n) * 4ul, s.y + uint64(q.row0 * s.stride) * 4ul, uint(n), uint(s.d)))
    go(enc, c.threads, s.d, c.per)
}

//! one kernel takes so many rows through a gate and an up of these formats, to silu(gate) x up
def gates_at_once(gate, up : KqFmt; rows : int64) : bool => rows == 1l && gate == up && has_kernel(gate, KernelRole.row_gate)

//! ... `d` values of a row at `x` into `y`
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#metal-layer-enc")]
def encode_gate_up(enc : MetalComputeEncoder?; k : MetalKit; gate, up : MetalPlane; d, n : int64; x, y : MetalSpan) {
    let c = use_cell(enc, k, gate.fmt, n <= GEMV_SG_MAX_N ? KernelRole.row_gate_short : KernelRole.row_gate)
    bind_plane(enc, gate)
    bind(enc, 2, (x, y, uint(n), uint(d)))
    bind_plane(enc, up, 6)
    bind_value(enc, 8, 0u)      // the act: silu
    go(enc, c.threads, d, c.per)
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
        let fused = metal_fused_rows(f)
        if (fused < 2l) {
            let why = metal_kq_fat_mode() < 3 ? "DASLLAMA_METAL_KQ_FAT keeps the fused kernels from" : "no fused kernels for"
            out |> push("{name}: {why} {fused == 1l ? "two rows of a step or a round" : "a step of one row or two"}: every layer of it runs the separate ones")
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

// ===== one row, or a few, fused: `metal_fused_rows` says how many a format has these for =====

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

//! `rows` rows at `x` by up to three planes of one format, each row by itself: a launch's groups go over the rows and over the planes', eight
//! weight rows a group. What else the role reads or writes is bound ahead of this
def private encode_grid(enc : MetalComputeEncoder?; k : MetalKit; r : KernelRole; x : MetalSpan; n : int64; eps : float; sites : array<MulSite>; rows : int64) {
    let c = use_cell(enc, k, sites[0].w.fmt, r)
    let one = r == KernelRole.rows_gate         // the gate's rows and the up's make one
    var starts, made, strides : uint[3]
    var groups = 0l
    for (i in range(3)) {
        let here = i < length(sites)
        let s & = unsafe(sites[here ? i : 0])
        bind_fused(enc, i, s.w)
        bind(enc, 10 + i, s.y)
        let goes = here && (i == 0 || !one)
        starts[i] = goes ? uint(groups) : NO_PLANE
        made[i] = here ? uint(s.d) : 0u
        strides[i] = uint(s.stride)
        groups += goes ? (s.d + KQ_RG_ROWS_TG - 1l) / KQ_RG_ROWS_TG : 0l
    }
    bind(enc, 9, x)
    bind_value(enc, 16, KqRowGridArgs(n = uint(n), eps = eps, xr = uint(rows), rows0 = made[0], rows1 = made[1], rows2 = made[2], tg1 = starts[1], tg2 = starts[2],
        ys0 = strides[0], ys1 = strides[1], ys2 = strides[2]))
    go(enc, c.threads, rows, 1l, groups)
}

//! `rows` rows at `x`, normed already, by up to three planes of one format (`metal_rows_apart`)
[arch(at="../ARCHITECTURE_GPU_QUANT_PLANES.md#metal-row-grid-gemv")]
def rows_apart(enc : MetalComputeEncoder?; k : MetalKit; x : MetalSpan; n : int64; sites : array<MulSite>; rows : int64) {
    encode_grid(enc, k, KernelRole.rows_apart, x, n, 0.0, sites, rows)
}

//! `rows` rows at `x`, each normed under `norm` and multiplied by up to three planes of one format
def fused_norm(enc : MetalComputeEncoder?; k : MetalKit; x, norm : MetalSpan; n : int64; eps : float; sites : array<MulSite>; rows : int64 = 1l) {
    if (rows > 1l) {
        bind(enc, 13, norm)
        encode_grid(enc, k, KernelRole.rows_norm, x, n, eps, sites, rows)
        return
    }
    use_fused(enc, k, sites[0].w.fmt, KernelRole.fused_norm, n)
    var starts, made, tails : uint[3]
    var groups = 0l
    for (i in range(3)) {
        let here = i < length(sites)
        let s & = unsafe(sites[here ? i : 0])
        tails[i] = bind_fused(enc, i, s.w)
        bind(enc, 10 + i, s.y)
        starts[i] = here ? uint(groups) : NO_PLANE
        made[i] = here ? uint(s.d) : 0u
        groups += here ? (s.d + 15l) / 16l : 0l
    }
    bind(enc, 9, x)
    bind(enc, 13, norm)
    bind_value(enc, 16, KqFatArgs(n = uint(n), eps = eps, rows0 = made[0], rows1 = made[1], rows2 = made[2], tg1 = starts[1], tg2 = starts[2],
        dd0 = tails[0], dd1 = tails[1], dd2 = tails[2]))
    go(enc, 256l, groups, 1l)
}

//! `rows` rows at `x` multiplied by `s`, each added to its row at `to`
def fused_add(enc : MetalComputeEncoder?; k : MetalKit; x, to : MetalSpan; n : int64; s : MulSite; rows : int64 = 1l) {
    if (rows > 1l) {
        bind(enc, 14, to)
        var inscope sites <- [mul_site(s.w, s.d, s.y, s.stride)]
        encode_grid(enc, k, KernelRole.rows_add, x, n, 0.0, sites, rows)
        return
    }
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

//! `rows` rows at `x`, each normed under `norm` (and kept at `normed`), then SiLU of its product by `gate` times its product by `up`, `d`
//! values a row at `y`; the two planes are of one format
def fused_gate(enc : MetalComputeEncoder?; k : MetalKit; x, norm, normed : MetalSpan; n : int64; eps : float; gate, up : MetalPlane; d : int64; y : MetalSpan; rows : int64 = 1l) {
    if (rows > 1l) {
        bind(enc, 13, norm)
        bind(enc, 15, normed)
        var inscope sites <- [mul_site(gate, d, y, d), mul_site(up, d, y, d)]
        encode_grid(enc, k, KernelRole.rows_gate, x, n, eps, sites, rows)
        return
    }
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
