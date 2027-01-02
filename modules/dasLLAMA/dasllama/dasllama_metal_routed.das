options gen2
options _comment_hygiene = true
options _dasllama_internal = true
options _metal_manual_dispatch = true   // binds a kernel by its table row: a driver of its own holds no `g_pso_*` slot

module dasllama_metal_routed shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gpu_kernels_common   // the args of the router, the pick and the sum
require dasllama/dasllama_gpu_math   // topk_depth
require dasllama/dasllama_kqformat
require dasllama/dasllama_env   // g_env_metal
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_metal_memory public
require dasllama/dasllama_metal_mul public
require dasllama/dasllama_metal_prefill   // a window's knee, padding and tall tiles
require dasllama/dasllama_metal_shapes   // MOE_STACK_MOST
require dasllama/dasllama_weight_file   // wide_of
require math

//! Rows through a layer's routed experts on Metal: each row goes through the few its router scores highest, and through one that
//! every row shares and the row's own gate lets in. A window's rows are put in expert order and multiplied in tiles; a few rows
//! go as they lie, by kernels that look each row's experts up. The caller has the buffers and the plans:
//!
//!     why = refuse_routed(s, f)                                   // at load; f: a layer's formats
//!     kit_add_routed(k, s, f, box)                                // beside kit_add_format for each of the shared expert's formats
//!     let room = lay_routed(bump, s, most_rows, true, plain_downs(f, box))    // one for the windows, one for the steps
//!     let plans <- routed_plans(s, f, rows, false, box)           // routed_scratch(plans) bytes of scratch
//!     encode_routed_window(enc, k, s, e, plans, x, rows, room, box, scratch, y)

struct RoutedShape {
    experts : int64
    picked : int64          //!< experts a row goes through
    dim : int64
    hidden : int64          //!< an expert's own width
    shared_hidden : int64
}

struct RoutedFormats {
    gate : KqFmt
    up : KqFmt
    down : KqFmt
    shared_gate : KqFmt
    shared_up : KqFmt
    shared_down : KqFmt
}

//! a layer's; `gate`, `up` and `down` have the rows of one expert after another's
struct MetalExperts {
    router : MetalSpan      //!< half floats: a row an expert, then the shared expert's gate's, then rows up to a whole 64
    gate : MetalPlane
    up : MetalPlane
    down : MetalPlane
    shared_gate : MetalPlane
    shared_up : MetalPlane
    shared_down : MetalPlane
}

def routed_formats(e : MetalExperts) : RoutedFormats =>
    RoutedFormats(gate = e.gate.fmt, up = e.up.fmt, down = e.down.fmt, shared_gate = e.shared_gate.fmt, shared_up = e.shared_up.fmt, shared_down = e.shared_down.fmt)

let private MOST_PICKED = 64l
let private TILE = 32l
let private TALL_TILE = 128l
let private COLUMNS = 64l               //!< the values out one group of a tile's kernel makes
let private ROUTER_EIGHTS = 8l          //!< from so many rows on the router reads its weights once for eight: fewer go faster by a reading each

def private router_rows(s : RoutedShape) : int64 => wide_of(s.experts + 1l)

//! the most places a window's rows take in expert order, each expert's rounded up to whole tiles
def private ordered_rows(s : RoutedShape; rows : int64) : int64 => pf_moe_padded_rows(rows * s.picked, s.experts)

def private wide_select(s : RoutedShape) : bool => topk_depth(s.experts) > 1

//! the run's settings let several of an expert's multiplies go in one launch in this format
def private fuses(f : KqFmt) : bool => metal_kq_fat_mode() >= 1 && (!moe_gu_aff_fmt(f) || g_env_metal.moe_aff_pair)

//! the kernel that takes rows through their experts' gate and up in one launch; `expert_row` = there is none, and each goes by itself
def private gate_role(f : RoutedFormats) : KernelRole {
    if (f.gate != f.up || !fuses(f.gate)) return KernelRole.expert_row
    if (has_kernel(f.gate, KernelRole.expert_gate_slab) && slab_crowned(f.gate)) return KernelRole.expert_gate_slab
    return has_kernel(f.gate, KernelRole.expert_gate) ? KernelRole.expert_gate : KernelRole.expert_row
}

//! ... and that sums what the experts make with the shared one's
def private down_role(f : RoutedFormats) : KernelRole {
    if (!fuses(f.down)) return KernelRole.expert_row
    if (f.shared_down == f.down && has_kernel(f.down, KernelRole.expert_down)) return KernelRole.expert_down
    return f.shared_down == KqFmt.q8 && has_kernel(f.down, KernelRole.expert_down_q8) ? KernelRole.expert_down_q8 : KernelRole.expert_row
}

//! the most rows `encode_routed_fused` takes through experts of these formats; 0 = none
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#metal-fat-chain")]
def routed_fused_rows(s : RoutedShape; f : RoutedFormats) : int64 {
    return 0l if (f.shared_gate != f.shared_up || s.dim > KQ_FAT_MAX_N || gate_role(f) == KernelRole.expert_row || down_role(f) == KernelRole.expert_row)
    return metal_fused_rows(f.shared_gate)
}

def private takes_pairs(s : RoutedShape; f : RoutedFormats; rows : int64) : bool =>
    g_env_metal.moe_row_tiles && has_kernel(f.down, KernelRole.expert_pairs) && moe_row_tiles_shape(rows, s.experts, s.picked, s.hidden, s.dim)

//! `rows` rows' experts can be left out for those past a count the GPU finds, `kept` of `encode_routed_rows`
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-device-depth")]
def routed_keeps(s : RoutedShape; f : RoutedFormats; rows : int64) : bool =>
    gate_role(f) == KernelRole.expert_gate && has_kernel(f.gate, KernelRole.expert_gate_kept) && takes_pairs(s, f, rows)

//! why no kernels take rows through experts of this shape in these formats; "" = they do
def refuse_routed(s : RoutedShape; f : RoutedFormats) : string {
    if (s.experts > TOPK_EXPERTS_MAX) return "{s.experts} experts a layer: {TOPK_EXPERTS_MAX} at most are served"
    if (s.picked < 1l || s.picked > s.experts) return "a row goes through {s.picked} of {s.experts} experts"
    if (s.picked > MOST_PICKED) return "a row goes through {s.picked} experts: {MOST_PICKED} at most are served"
    let across = max(COLUMNS, max(kq_group_elems(f.gate), kq_group_elems(f.up)))
    let inside = max(COLUMNS, kq_group_elems(f.down))
    if (s.dim % across != 0l || s.hidden % inside != 0l) return "experts of {s.hidden} by {s.dim}: in these formats only whole {inside}s by whole {across}s are served"
    if (!metal_takes(s.shared_hidden, s.dim) || !metal_takes(s.dim, s.shared_hidden)) return "a shared expert of {s.shared_hidden} by {s.dim}: no Metal kernel multiplies by it"
    if (s.experts * s.dim * s.hidden > MOE_STACK_MOST) return "{s.experts} experts of {s.hidden} by {s.dim}: {MOE_STACK_MOST} weights a stack at most are served"
    for (x, what in [f.gate, f.up, f.down], ["gate", "up", "down"]) {
        if (!metal_serves(x) || !has_kernel(x, KernelRole.expert_row) || !has_kernel(x, KernelRole.expert_tile)) return "no Metal kernels take rows through the {what} weights of experts in {format_name(x)}"
    }
    return ""
}

def private rest_words(f : KqFmt) : string => "experts in {format_name(f)}: no kernel takes a prompt's rows past an expert's whole 128s at once, they go by tiles of 32"

//! what a step or a prompt goes the slow way for, a line each
def routed_slow_paths(s : RoutedShape; f : RoutedFormats) : array<string> {
    var out : array<string>
    let experts = "experts in {format_name(f.gate)}, {format_name(f.up)} and {format_name(f.down)}"
    if (gate_role(f) == KernelRole.expert_row) {
        let why = fuses(f.gate) ? "no kernel takes a row" : "DASLLAMA_METAL_KQ_FAT or DASLLAMA_METAL_MOE_AFF_PAIR keeps a row from going"
        out |> push("{experts}: {why} through their gate and up at once, a step runs one after another")
    }
    for (x in [f.gate, f.up, f.down]) {
        if (!has_kernel(x, KernelRole.expert_rest) && has_kernel(x, KernelRole.expert_tile128) && find_index(out, rest_words(x)) < 0) {
            out |> push(rest_words(x))
        }
    }
    if (!takes_pairs(s, f, 2l)) {
        let own = "each row of a step reads its own"
        out |> push(!g_env_metal.moe_row_tiles ? "DASLLAMA_METAL_MOE_ROW_TILES=0: an expert's last weights are not read once for two rows of a step, {own}"
            : !has_kernel(f.down, KernelRole.expert_pairs) ? "experts' last weights in {format_name(f.down)}: no kernel reads an expert's once for two rows of a step, {own}"
            : "{s.experts} experts of {s.hidden} by {s.dim}, {s.picked} a row: the kernel that reads an expert's last weights once for two rows of a step takes no such shape, {own}")
    }
    if (down_role(f) == KernelRole.expert_row) {
        out |> push("{experts}, the shared one's last weights in {format_name(f.shared_down)}: no kernel multiplies and sums what they make at once, a step runs one after another")
    }
    return <- out
}

//! the kernels a driver with experts of these formats runs, but for those of the shared expert's own multiplies; `box` is set to the plain tiles where the matrix unit's do not build
def kit_add_routed(var k : MetalKit; s : RoutedShape; f : RoutedFormats; var box : BoxPicks) {
    race_stems(kit_add, k, metal_moe_router_half_msl)
    race_stems(kit_add, k, metal_moe_router_half_b_msl)
    if (routed_fused_rows(s, f) > 0l) {
        race_stems(kit_add, k, metal_moe_router_half_n_msl)
    }
    if (wide_select(s)) {
        race_stems(kit_add, k, MetalMoeSelect512_metal_moe_select_msl)
    } else {
        race_stems(kit_add, k, MetalMoeSelect_metal_moe_select_msl)
    }
    race_stems(kit_add, k, metal_moe_bucket_msl)
    race_stems(kit_add, k, metal_moe_gather_x_msl)
    race_stems(kit_add, k, metal_moe_combine_sh_msl)
    race_stems(kit_add, k, metal_moe_reduce_sh_msl)
    race_stems(kit_add, k, MetalMoeTiles_metal_moe_tiles_msl)
    race_stems(kit_add, k, MetalSwiglu_metal_ew2_msl)
    race_stems(kit_add, k, MetalSwigluHX_metal_ew2_msl)
    race_stems(kit_add, k, MetalSwigluHXT_metal_ew2_msl)
    race_stems(kit_add, k, MetalSwigluHXB_metal_ew2_msl)
    race_stems(kit_add, k, MetalSwigluB_metal_ew2_msl)
    for (x in [f.gate, f.up, f.down]) {
        kit_add_expert_format(k, x, box)
    }
}

//! the plans of the multiplies that go by the weights' own rows, and which tiles take a window's rows through their experts
struct RoutedPlans {
    rows : int64
    short : bool                    //!< a window of so few rows that it takes the way of a step's
    first : array<MulPlan>          //!< the shared expert's gate and up, then a window's router where the GPU has half float tiles
    last : array<MulPlan>
    gate_on_unit : bool             //!< the matrix unit's tiles multiply by the gate's weights, else the plain ones
    up_on_unit : bool
    down_on_unit : bool
}

//! whether a window's `rows` rows go through experts in format `f` in the matrix unit's tiles, else in the plain ones
def private on_unit(s : RoutedShape; f : KqFmt; rows : int64; box : BoxPicks) : bool {
    let tiles = box.experts[int(f)]
    return tiles == ExpertTiles.unit || tiles == ExpertTiles.unit_few && metal_moe_kq_twin_pick(false, rows, s.picked, s.experts)
}

//! whether windows of some length multiply by the experts' down weights in plain tiles: those read floats, so the room keeps the gated rows as floats
def plain_downs(f : RoutedFormats; box : BoxPicks) : bool => box.experts[int(f.down)] != ExpertTiles.unit

//! `rows` rows of a window go through a step's kernels in the window's own room: what they make ends ahead of the rows it is made of
def private fits_short(s : RoutedShape; rows : int64) : bool => rows * s.picked * s.dim * 4l <= ordered_rows(s, max(rows, TILE)) * (s.dim * 2l + s.hidden * 4l)

def routed_plans(s : RoutedShape; f : RoutedFormats; rows : int64; decode : bool; box : BoxPicks) : RoutedPlans {
    var p = RoutedPlans(rows = rows, short = !decode && rows <= pf_moe_gemv_knee() && fits_short(s, rows),
        gate_on_unit = on_unit(s, f.gate, rows, box), up_on_unit = on_unit(s, f.up, rows, box), down_on_unit = on_unit(s, f.down, rows, box),
        first <- [for (x in [f.shared_gate, f.shared_up]); pick_mul(mul_ask(x, s.shared_hidden, s.dim, rows, decode), box)],
        last <- [pick_mul(mul_ask(f.shared_down, s.dim, s.shared_hidden, rows, decode), box)])
    if (!decode && !p.short && box.half_tiles) {
        p.first |> emplace(pick_half_mul(router_rows(s), s.dim, rows, box))
    }
    return <- p
}

def routed_scratch(p : RoutedPlans) : uint64 => max(muls_scratch(p.first), muls_scratch(p.last))

//! what a pass's rows are worked on in
struct RoutedRoom {
    logits : MetalSpan              //!< a row's experts', then its shared gate's
    picks : MetalSpan               //!< a row's experts, best first, then what each weighs
    counts : MetalSpan              //!< expert order: how many rows an expert has, where they start, the pick at each place, and each pick's place
    starts : MetalSpan
    order : MetalSpan
    place : MetalSpan
    fed : MetalSpan                 //!< half floats: the rows in that order
    gate : MetalSpan
    up : MetalSpan
    hidden : MetalSpan              //!< half floats
    made : MetalSpan
    pairs : MetalSpan
    shared_rows : MulX
    shared_up : MetalSpan
    shared_made : MetalSpan
}

//! ... of `rows` rows at most, a window's or a step's; `plain` = `plain_downs` of a layer's formats
def lay_routed(var b : MetalBump; s : RoutedShape; rows : int64; window : bool; plain : bool = false) : RoutedRoom {
    var w : RoutedRoom
    let picks = rows * s.picked
    w.logits = take_floats(b, rows, router_rows(s))
    w.picks = take_floats(b, rows, 2l * s.picked)
    w.shared_rows = take_rows(b, rows, s.shared_hidden, !window)
    w.shared_up = take_floats(b, rows, s.shared_hidden)
    w.shared_made = take_floats(b, rows, s.dim)
    w.pairs = take(b, uint64(min(rows, MOE_UN_MAX_ROWS) * s.picked) * 16ul)
    if (!window) {
        w.gate = take_floats(b, picks, s.hidden)
        w.up = take_floats(b, picks, s.hidden)
        w.made = take_floats(b, picks, s.dim)
        return w
    }
    let places = ordered_rows(s, max(rows, TILE))
    w.counts = take_floats(b, 1l, s.experts + 1l)
    w.starts = take_floats(b, 1l, s.experts + 1l)
    w.order = take_floats(b, 1l, places)
    w.place = take_floats(b, 1l, picks)
    w.hidden = take(b, uint64(places) * uint64(s.hidden) * 2ul)
    if (plain) {
        w.gate = take_floats(b, places, s.hidden)
    }
    // `made` lies over `fed`, `up` and a `gate` that is there for the matrix unit: its down tiles read `hidden` alone, and a short window's `gate` starts
    // past the few rows its `made` takes (`fits_short`)
    let fork = b.at
    w.fed = take(b, uint64(places) * uint64(s.dim) * 2ul)
    w.up = take_floats(b, places, s.hidden)
    if (!plain) {
        w.gate = take_floats(b, places, s.hidden)
    }
    let end = b.at
    b.at = fork
    w.made = take_floats(b, places, s.dim)
    b.at = max(b.at, end)
    return w
}

// ===== the router =====

def private encode_picks(enc : MetalComputeEncoder?; k : MetalKit; s : RoutedShape; room : RoutedRoom; rows, stride : int64) {
    use_kernel(enc, k, wide_select(s) ? "MetalMoeSelect512_metal_moe_select" : "MetalMoeSelect_metal_moe_select")
    bind(enc, 0, (room.logits, room.picks, room.picks, GkTopKArgs(ne = uint(s.experts), k = uint(s.picked), norm = 1u, lstride = uint(stride))))
    go(enc, 32l, rows, 1l)
}

//! `rows` normed rows by the router's and the shared gate's rows
def private encode_scores(enc : MetalComputeEncoder?; k : MetalKit; s : RoutedShape; e : MetalExperts; x : MetalSpan; rows : int64; room : RoutedRoom) {
    let eights = rows >= ROUTER_EIGHTS
    let args = moe_router_args(s.experts + 1l, s.dim, rows)
    use_kernel(enc, k, eights ? "metal_moe_router_half_b" : "metal_moe_router_half")
    bind(enc, 0, (e.router, x, room.logits))
    bind(enc, 4, (x, args))
    if (eights) {
        go(enc, 128l, s.experts + 1l, 4l, (rows + 7l) / 8l)
    } else {
        go(enc, 256l, s.experts + 1l, 1l, rows)
    }
}

// ===== rows as they lie, each expert looked up =====

def private blocks_of(f : KqFmt; d, n : int64) : uint => uint(d * n / kq_unit(f))

def private gate_args(s : RoutedShape; f : KqFmt) : MoeGemvArgs =>
    MoeGemvArgs(ndim = uint(s.dim), ddim = uint(s.hidden), eplane = blocks_of(f, s.hidden, s.dim), ss = uint(2l * s.picked), bxs = uint(s.dim), bys = uint(s.picked * s.hidden))

def private down_args(s : RoutedShape; f : KqFmt) : MoeGemvArgs =>
    MoeGemvArgs(ndim = uint(s.hidden), ddim = uint(s.dim), eplane = blocks_of(f, s.dim, s.hidden), xs = uint(s.hidden), ss = uint(2l * s.picked),
        bxs = uint(s.picked * s.hidden), bys = uint(s.picked * s.dim))

//! every row by the rows of one stack that its experts have
def private encode_stack(enc : MetalComputeEncoder?; k : MetalKit; s : RoutedShape; p : MetalPlane; args : MoeGemvArgs; x, y : MetalSpan; rows : int64; room : RoutedRoom) {
    let d = int64(args.ddim)
    let wide = get_metal_b32_moe_wide() && has_kernel(p.fmt, KernelRole.expert_row_wide) && b32_wide_fits(d)
    let slab = has_kernel(p.fmt, KernelRole.expert_row_slab) && slab_crowned(p.fmt)
    let c = use_cell(enc, k, p.fmt, wide ? KernelRole.expert_row_wide : slab ? KernelRole.expert_row_slab : KernelRole.expert_row)
    let at = bind_walk(enc, p)
    bind(enc, at, (x, y, args))
    bind(enc, at + 4, room.picks)
    let per = c.per > 0l ? c.per : clamp(int64(g_env_metal.gemv_tg), 1l, 32l)      // q8's group is what the run's setting says
    go(enc, c.threads > 0l ? c.threads : per * 32l, d, per, s.picked, rows)
}

//! what `rows` rows' experts make of them under their gate, into `room.gate`
def private encode_gates(enc : MetalComputeEncoder?; k : MetalKit; s : RoutedShape; e : MetalExperts; x : MetalSpan; rows : int64; room : RoutedRoom; kept : MetalSpan = MetalSpan()) {
    let args = gate_args(s, e.gate.fmt)
    let role = gate_role(routed_formats(e))
    if (role != KernelRole.expert_row) {
        let c = use_cell(enc, k, e.gate.fmt, kept.buf == null ? role : KernelRole.expert_gate_kept)
        let at = bind_walk(enc, e.gate)
        bind(enc, at, (x, room.gate, args))
        if (kept.buf != null) {
            bind(enc, at + 3, kept)
        }
        bind(enc, at + 4, room.picks)
        bind_walk(enc, e.up, at + 5)
        go(enc, c.threads, s.hidden, c.per, s.picked, rows)
        fence(enc)
        return
    }
    encode_stack(enc, k, s, e.gate, args, x, room.gate, rows, room)
    encode_stack(enc, k, s, e.up, gate_args(s, e.up.fmt), x, room.up, rows, room)
    fence(enc)
    use_kernel(enc, k, "MetalSwiglu_metal_ew2")
    let n = rows * s.picked * s.hidden
    bind(enc, 0, (room.gate, room.up, uint(n)))
    go(enc, 64l, n, 64l)
    fence(enc)
}

//! ... and of those rows, summed by weight with the shared expert's, into `y`, or onto it (`add`)
def private encode_sums(enc : MetalComputeEncoder?; k : MetalKit; s : RoutedShape; e : MetalExperts; role : KernelRole; rows : int64; room : RoutedRoom; y : MetalSpan; add : bool = false) {
    var args = down_args(s, e.down.fmt)
    args.bys = uint(s.dim)
    args.nsh = uint(s.shared_hidden)
    args.gstr = uint(s.experts + 1l)
    args.goff = uint(s.experts)
    args.yadd = add ? 1u : 0u
    let c = use_cell(enc, k, e.down.fmt, role)
    let at = bind_walk(enc, e.down)
    bind(enc, at, (room.gate, y, args))
    bind(enc, at + 4, room.picks)
    let after = bind_walk(enc, e.shared_down, at + 5)
    bind(enc, after, (room.shared_rows.f32, room.logits, room.picks))
    go(enc, c.threads, s.dim, c.per, rows)
    fence(enc)
}

//! the rows of `room.gate` two at a time by the expert they picked
def private encode_pairs(enc : MetalComputeEncoder?; k : MetalKit; s : RoutedShape; e : MetalExperts; rows : int64; room : RoutedRoom; kept : MetalSpan) {
    let args = MoeTilesArgs(ne = uint(s.experts), nr = uint(rows), k = uint(s.picked), ss = uint(2l * s.picked), nfe = uint(s.hidden), dim = uint(s.dim),
        eplane = blocks_of(e.down.fmt, s.dim, s.hidden), xs = uint(s.hidden), bxs = uint(s.picked * s.hidden))
    use_kernel(enc, k, "MetalMoeTiles_metal_moe_tiles")
    bind(enc, 0, (room.picks, room.pairs, args))
    if (kept.buf != null) {
        bind(enc, 3, kept)
    } else {
        bind_value(enc, 3, uint(rows))
    }
    go(enc, 256l, 1l, 1l)
    fence(enc)
    let c = use_cell(enc, k, e.down.fmt, KernelRole.expert_pairs)
    bind(enc, 0, (e.down.w, e.down.strips, room.gate, room.made, room.pairs, args))
    go(enc, c.threads, s.dim, c.per, rows * s.picked)
}

def private sum_args(s : RoutedShape; stride : int64) : GkMoeCombArgs => moe_comb_args(s.dim, s.picked, stride, s.experts)

//! what a step's rows make, `room.gate` and the shared expert's activated rows being there, into `y`
def private encode_downs(enc : MetalComputeEncoder?; k : MetalKit; s : RoutedShape; e : MetalExperts; plans : RoutedPlans; rows : int64; room : RoutedRoom; scratch, y, kept : MetalSpan) {
    let f = routed_formats(e)
    let role = down_role(f)
    let pairs = takes_pairs(s, f, rows)
    if (role != KernelRole.expert_row && !pairs) {
        encode_sums(enc, k, s, e, role, rows, room, y)
        return
    }
    var inscope site <- [mul_site(e.shared_down, s.dim, room.shared_made, s.dim)]
    encode_muls(enc, k, plans.last, site, s.shared_hidden, room.shared_rows, scratch)
    if (pairs) {
        encode_pairs(enc, k, s, e, rows, room, kept)
    } else {
        encode_stack(enc, k, s, e.down, down_args(s, e.down.fmt), room.gate, room.made, rows, room)
    }
    fence(enc)
    use_kernel(enc, k, "metal_moe_combine_sh")
    bind(enc, 0, y)
    bind(enc, 2, (room.picks, room.made, room.shared_made, room.logits, sum_args(s, s.experts + 1l)))
    go(enc, 256l, s.dim, 256l, rows)
    fence(enc)
}

//! the shared expert's rows under their gate, in the form its last multiply reads
def private encode_shared_gate(enc : MetalComputeEncoder?; k : MetalKit; s : RoutedShape; form : XForm; rows : int64; room : RoutedRoom) {
    let grouped = form == XForm.grouped8
    use_kernel(enc, k, grouped ? "MetalSwigluHXT_metal_ew2" : form == XForm.half ? "MetalSwigluHX_metal_ew2" : "MetalSwiglu_metal_ew2")
    bind(enc, 0, (room.shared_rows.f32, room.shared_up, uint(rows * s.shared_hidden)))
    if (form != XForm.f32) {
        bind(enc, 4, room.shared_rows.half)
    }
    if (grouped) {
        bind(enc, 8, (uint(s.shared_hidden), room.shared_rows.grouped, room.shared_rows.sums))
    }
    go(enc, 64l, rows * s.shared_hidden, 64l)
}

//! A few rows, normed at `x` in the forms so many are multiplied in, through their experts into `y`: a step's rows, or a short window's. Of those past
//! `kept`, a count the GPU reads (`routed_keeps`), nothing is asked: what they leave in `y` is not theirs
[arch(at="../ARCHITECTURE_GPU_MTP_ACCEPT.md#dflash-device-depth")]
def encode_routed_rows(enc : MetalComputeEncoder?; k : MetalKit; s : RoutedShape; e : MetalExperts; plans : RoutedPlans; x : MulX; rows : int64; room : RoutedRoom; scratch, y : MetalSpan;
                       kept : MetalSpan = MetalSpan()) {
    encode_scores(enc, k, s, e, x.f32, rows, room)
    let at_once = gates_at_once(e.shared_gate.fmt, e.shared_up.fmt, rows)
    if (at_once) {
        encode_gate_up(enc, k, e.shared_gate, e.shared_up, s.shared_hidden, s.dim, x.f32, room.shared_rows.f32)
    } else {
        var inscope sites <- [mul_site(e.shared_gate, s.shared_hidden, room.shared_rows.f32, s.shared_hidden), mul_site(e.shared_up, s.shared_hidden, room.shared_up, s.shared_hidden)]
        encode_muls(enc, k, plans.first, sites, s.dim, x, scratch)
    }
    fence(enc)
    encode_picks(enc, k, s, room, rows, s.experts + 1l)
    if (!at_once) {
        encode_shared_gate(enc, k, s, plans.last[0].x, plans.rows, room)
    }
    fence(enc)
    encode_gates(enc, k, s, e, x.f32, rows, room, kept)
    encode_downs(enc, k, s, e, plans, rows, room, scratch, y, kept)
}

//! `routed_fused_rows` rows or fewer through experts: `x` is not normed, its norm `norm` rides the multiplies that read it, and what the experts make
//! is added onto it; `normed` is left the normed rows
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE.md#metal-fat-chain")]
def encode_routed_fused(enc : MetalComputeEncoder?; k : MetalKit; s : RoutedShape; e : MetalExperts; x, norm, normed : MetalSpan; eps : float; rows : int64; room : RoutedRoom) {
    fused_gate(enc, k, x, norm, normed, s.dim, eps, e.shared_gate, e.shared_up, s.shared_hidden, room.shared_rows.f32, rows)
    var args = moe_router_args(s.experts + 1l, s.dim, rows)
    args.norm_on = 1u
    args.eps = eps
    use_kernel(enc, k, "metal_moe_router_half_n")
    bind(enc, 0, (e.router, x, room.logits, norm))
    bind(enc, 4, (x, args))
    go(enc, 256l, s.experts + 1l, 1l, rows)
    fence(enc)
    encode_picks(enc, k, s, room, rows, s.experts + 1l)
    fence(enc)
    encode_gates(enc, k, s, e, normed, rows, room)
    encode_sums(enc, k, s, e, down_role(routed_formats(e)), rows, room, x, true)
}

// ===== a window's rows, in expert order =====

//! what the up tiles do with the gate's rows as they store theirs
struct private GatedStore {
    on : bool
    gate : MetalSpan
    hidden : MetalSpan
}

//! each expert's rows of `x` by its own `d` rows of `n` weights, in plain tiles; `x` = floats, a window's as they lie (`look_up`) or in expert order
def private encode_plain_tiles(enc : MetalComputeEncoder?; k : MetalKit; s : RoutedShape; p : MetalPlane; d, n : int64; x, y : MetalSpan; rows : int64; look_up : bool; room : RoutedRoom) {
    use_cell(enc, k, p.fmt, KernelRole.expert_plain)
    bind_plane(enc, p)
    bind(enc, 3, (x, y, moe_mm_ka(p.fmt, n, d, s.picked, look_up)))
    bind(enc, 7, (room.counts, room.starts, room.order))
    go(enc, 128l, (rows + TILE - 1l) / TILE, 1l, d / COLUMNS, s.experts)
}

//! ... in the matrix unit's; `x` = half floats in expert order, `rows` = the window's
def private encode_tiles(enc : MetalComputeEncoder?; k : MetalKit; s : RoutedShape; p : MetalPlane; d, n : int64; x, y : MetalSpan; rows : int64; tall : bool;
                         room : RoutedRoom; store : GatedStore) {
    let rest = kit_has(k, p.fmt, KernelRole.expert_rest) ? KernelRole.expert_rest : KernelRole.expert_rest32
    let whole = tall ? rows / TALL_TILE : 0l
    var inscope roles <- [tall ? rest : KernelRole.expert_tile]
    if (whole > 0l) {
        roles |> push(KernelRole.expert_tile128)
    }
    for (role in roles) {
        use_cell(enc, k, p.fmt, role)
        let at = bind_plane(enc, p)
        bind(enc, at, (x, y))
        if (p.fmt == KqFmt.q8) {
            bind(enc, 5, (moe_mm_ka(p.fmt, n, d, s.picked, false), room.counts, room.starts))
        } else {
            bind(enc, at + 2, (uint(n), uint(d), room.counts, room.starts, store.on ? store.gate : y, store.on ? store.hidden : x, store.on ? 1u : 0u))
        }
        let tiles = role == KernelRole.expert_tile128 ? whole : role == KernelRole.expert_rest ? 1l : role == KernelRole.expert_rest32 ? TALL_TILE / TILE : (rows + TILE - 1l) / TILE
        go(enc, 128l, tiles, 1l, d / COLUMNS, s.experts)
    }
}

//! the rows' experts' own work: `x` in expert order, by gate and up, and what that gives by down
def private encode_ordered(enc : MetalComputeEncoder?; k : MetalKit; s : RoutedShape; e : MetalExperts; plans : RoutedPlans; x : MetalSpan; rows : int64; tall : bool; room : RoutedRoom) {
    let picks = uint(rows * s.picked)
    use_kernel(enc, k, "metal_moe_bucket")
    bind(enc, 0, (room.picks, room.starts, room.order, room.place, picks, uint(s.picked), room.counts, uint(s.experts)))
    go(enc, 256l, s.experts + 1l, 1l)
    fence(enc)
    let places = ordered_rows(s, rows)
    if (plans.gate_on_unit || plans.up_on_unit) {
        use_kernel(enc, k, "metal_moe_gather_x")
        bind(enc, 0, (room.order, x, room.fed, MoeGxArgs(dim = uint(s.dim), nk = uint(s.picked), ne = uint(s.experts), total = picks)))
        go(enc, 256l, places, 1l)
        fence(enc)
    }
    if (plans.gate_on_unit) {
        encode_tiles(enc, k, s, e.gate, s.hidden, s.dim, room.fed, room.gate, rows, tall, room, GatedStore())
    } else {
        encode_plain_tiles(enc, k, s, e.gate, s.hidden, s.dim, x, room.gate, rows, true, room)
    }
    let gated = plans.up_on_unit && plans.down_on_unit && e.up.fmt != KqFmt.q8
    if (gated) {
        fence(enc)
    }
    if (plans.up_on_unit) {
        encode_tiles(enc, k, s, e.up, s.hidden, s.dim, room.fed, room.up, rows, tall, room, GatedStore(on = gated, gate = room.gate + 0ul, hidden = room.hidden + 0ul))
    } else {
        encode_plain_tiles(enc, k, s, e.up, s.hidden, s.dim, x, room.up, rows, true, room)
    }
    fence(enc)
    if (!gated) {
        use_kernel(enc, k, plans.down_on_unit ? "MetalSwigluHXB_metal_ew2" : "MetalSwigluB_metal_ew2")
        bind(enc, 0, (room.gate, room.up, uint(places * s.hidden)))
        if (plans.down_on_unit) {
            bind(enc, 4, room.hidden)
        }
        bind(enc, 5, (room.starts + uint64(s.experts) * 4ul, uint(s.hidden)))
        go(enc, 64l, places * s.hidden, 64l)
        fence(enc)
    }
    if (plans.down_on_unit) {
        encode_tiles(enc, k, s, e.down, s.dim, s.hidden, room.hidden, room.made, rows, tall, room, GatedStore())
    } else {
        encode_plain_tiles(enc, k, s, e.down, s.dim, s.hidden, room.gate, room.made, rows, false, room)
    }
}

//! A window's `rows` rows, normed at `x` as floats and halves, through their experts into `y`
def encode_routed_window(enc : MetalComputeEncoder?; k : MetalKit; s : RoutedShape; e : MetalExperts; plans : RoutedPlans; x : MulX; rows : int64; room : RoutedRoom; box : BoxPicks;
                         scratch, y : MetalSpan) {
    if (plans.short) {
        encode_routed_rows(enc, k, s, e, plans, x, rows, room, scratch, y)
        return
    }
    let halves = length(plans.first) > 2        // the router is a multiply beside the shared expert's two
    let stride = halves ? router_rows(s) : s.experts + 1l
    var inscope sites <- [mul_site(e.shared_gate, s.shared_hidden, room.shared_rows.f32, s.shared_hidden), mul_site(e.shared_up, s.shared_hidden, room.shared_up, s.shared_hidden)]
    if (halves) {
        var router = mul_site(metal_half_plane(e.router), stride, room.logits, stride)
        sites |> emplace(router)
    } else {
        encode_scores(enc, k, s, e, x.f32, rows, room)
    }
    encode_muls(enc, k, plans.first, sites, s.dim, x, scratch)
    fence(enc)
    encode_picks(enc, k, s, room, rows, stride)
    encode_shared_gate(enc, k, s, plans.last[0].x, plans.rows, room)
    fence(enc)
    var inscope last <- [mul_site(e.shared_down, s.dim, room.shared_made, s.dim)]
    encode_muls(enc, k, plans.last, last, s.shared_hidden, room.shared_rows, scratch)
    encode_ordered(enc, k, s, e, plans, x.f32, rows, box.tall && pf_moe_tall_enough(rows * s.picked, s.experts), room)
    fence(enc)
    use_kernel(enc, k, "metal_moe_reduce_sh")
    bind(enc, 0, (y, room.place, room.picks, room.made, room.shared_made, room.logits, sum_args(s, stride)))
    go(enc, 256l, s.dim, 256l, rows)
    fence(enc)
}
