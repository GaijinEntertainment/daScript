options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_cuda_pick shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gpu_knee   // the split rules the box's races price
require dasllama/dasllama_gpu_planes   // WINDOW_PAD
require dasllama/dasllama_kqformat

//! Which kernel multiplies a weight plane by some rows on an NVIDIA card: y = W * x. Arithmetic alone - no device, no model. The
//! answer also says which forms of x's rows it reads, and the launch ahead writes those.

//! the forms of x's rows, a buffer each
bitfield CudForms {
    floats
    q8              //!< Q8_0 rows: a scale every 32 values
    q8_sums         //!< ... and each 32's sum
    q8_lanes        //!< ... and the same rows in the order `CudForm.cores16` reads
    q8k             //!< Q8_K rows: a scale every 256 values
    q8k_lanes       //!< ... in that order
    half
    fp4             //!< four-bit floats, a scale every 16 values and one a row
}

enum CudForm {
    none            //!< nothing serves the ask
    gemv            //!< one row
    walk8           //!< a decode step's rows, one walk of the weights for every eight
    cores16         //!< ... on the tensor cores, a walk for every 16
    cores32         //!< ... for every 32
    bytes           //!< a prefill window on the int8 tensor cores
    bytes_split     //!< ... the sum cut into `ways`, a reduce after them
    fp4             //!< a prefill window on the FP4 tensor cores
    tiles           //!< a prefill window with the weights as half floats, the sum cut into `ways`, a reduce after them past one way
}

//! what the card is, and what its races measured
struct CudPicks {
    cores : int64                   //!< its SMs; 0 = not known, and only a window of fewer rows than a tile has splits
    tower : bool                    //!< the windows are a picture's rows: `tower_col` names their tile, and few of them split
    fp4 : bool                      //!< its tensor cores multiply FP4
    split_tiles : int64[KQ_FMT_COUNT]   //!< a format's cud_split_k_tgs, for a window of fewer rows than a tile has; 0 = it is never split
    split_bytes : int64              //!< cud_mmq_split_tgs
    use_bytes : int64 = 1l          //!< DASLLAMA_CUDA_MMQ: 0 no int8 or FP4 window, 1 the formats it won for on every card measured, 2 all
    cores_rows : int64 = 5l         //!< the fewest rows of a step the tensor cores take
    cores_narrow : bool = true      //!< ... from q8 rows of 256 values, not 1024
    cores32 : bool = true           //!< ... 32 a walk past 16
}

//! the kernels a format has, or those a plan went without
bitfield CudHas {
    cores           //!< `CudForm.cores16` and `cores32`
    bytes           //!< `CudForm.bytes`
    bytes_sums      //!< ... which reads the sums too
    bytes_unsure    //!< ... and lost to the tiles on a card
    fp4             //!< `CudForm.fp4`
    loose           //!< in `CudPlan.missing` alone: the rows are not whole 256s of values (512s with `bytes_sums`), so neither `fp4` nor `bytes` takes them
}

struct CudAsk {
    fmt : KqFmt
    has : CudHas                    //!< `cud_ask` fills it from the kernels there are
    d : int64                       //!< values out per row
    n : int64                       //!< values in per row
    rows : int64
    step : bool                     //!< a decode step's rows, a stream each; false = a prefill window's
}

struct CudPlan {
    fmt : KqFmt
    form : CudForm
    x : CudForms                    //!< what it reads
    rows : int64                    //!< a window's, padded to the tile: x and y have room for them
    tile : int64                    //!< the rows of one
    groups : int64                  //!< a window's workgroups
    ways : int64 = 1l
    share : int64                   //!< the values of a row one way sums
    partial : uint64                //!< bytes of the partial sums
    missing : CudHas                //!< the kernels this plan would have named, and there is none: it is a slower way
}

let CUD_ROW_UNIT = 64l              //!< a prompt's row is a multiple of this many values long, or of the format's block where that is longer
let private BYTES_SPAN = 256l        //!< the values a tensor core tile of bytes takes a step: a way sums whole ones
let private STEP_MOST = 64l         //!< the most rows of a step

def private padded(rows, tile : int64) : int64 => (rows + tile - 1l) / tile * tile

def private split_into(var p : CudPlan; ways, share, d : int64) {
    p.ways = ways
    p.share = ways > 1l ? share : 0l
    p.partial = ways > 1l ? uint64(ways * p.rows) * uint64(d) * 4ul : 0ul
}

def private pick_step(a : CudAsk; box : CudPicks; var p : CudPlan) {
    let sb = kq_sb(a.fmt)
    p.x.q8 = !sb
    p.x.q8k = sb
    p.form = a.rows == 1l ? CudForm.gemv : CudForm.walk8
    let floor = sb ? 2048l : box.cores_narrow ? 256l : 1024l
    return if (a.rows < box.cores_rows || a.n < floor)
    if (!a.has.cores) {
        p.missing.cores = true
        return
    }
    p.x.q8_lanes = !sb
    p.x.q8k_lanes = sb
    p.form = a.rows > 16l && box.cores32 ? CudForm.cores32 : CudForm.cores16
}

def private pick_bytes(a : CudAsk; box : CudPicks; var p : CudPlan) {
    p.form = CudForm.bytes
    p.x.q8 = true
    p.x.q8_sums = a.has.bytes_sums
    return if (a.fmt != KqFmt.q8)
    var ways = split_k_count(p.groups, a.n, SplitKnee(tgs = box.split_bytes, min_k = BYTES_SPAN, align = BYTES_SPAN, exact = false))
    while (ways > 1l && a.n % (ways * BYTES_SPAN) != 0l) {
        ways /= 2l
    }
    if (ways > 1l) {
        p.form = CudForm.bytes_split
        split_into(p, ways, a.n / ways, a.d)
        p.groups *= ways
    }
}

//! how many ways fill the card's workgroup slots, two an SM, with a grid this small
def private ways_wanted(tiles, slots : int64) : int64 => tiles * 2l <= slots ? slots / tiles : 1l

//! the tile of a tower's window of `rows` by `d`, `slots` workgroups at once: the fewest whole waves of them, a wave of each tile at
//! its own weight
[arch(at="../ARCHITECTURE_GPU_ASYMMETRIES_CUDA.md#cuda-cm2-column")]
def tower_col(d, rows, slots : int64) : int64 {
    return 32l if (rows <= 64l)
    return 128l if (rows <= 128l)
    return 256l if (slots == 0l)
    let at_32 = (cm2_tiles_at(d, rows, 32l) + slots - 1l) / slots * 6l
    let at_128 = (cm2_tiles_at(d, rows, 128l) + slots - 1l) / slots * 10l
    let at_256 = (cm2_tiles_at(d, rows, 256l) + slots - 1l) / slots * (rows % 256l == 0l ? 16l : 20l)
    return 256l if (at_256 < at_32 && at_256 < at_128)
    return at_32 < at_128 ? 32l : 128l
}

let TOWER_SPLIT_FILL = 4l           //!< a tower's window splits where its whole grid times this fits the card's slots

def private pick_tiles(a : CudAsk; box : CudPicks; var p : CudPlan) {
    let slots = 2l * box.cores
    p.form = CudForm.tiles
    p.x.half = true
    p.rows = padded(a.rows, 32l)
    p.tile = box.tower ? tower_col(a.d, a.rows, slots) : cm2_wave_col(a.d, p.rows, box.cores, slots)
    var ways, share = 1l
    let whole = box.tower && cm2_tiles_at(a.d, a.rows, p.tile) * TOWER_SPLIT_FILL > slots
    if (whole) {
        ways = 1l
    } elif (a.rows < 32l) {
        let short = short_split_pick(a.d, a.rows, a.n, 0l, LONG_MAX, box.split_tiles[int(a.fmt)])
        ways = short.nsplit
        share = short.ksplit
    } elif (box.cores > 0l) {
        var want = ways_wanted(cm2_tiles_at(a.d, p.rows, p.tile), slots)
        if (p.tile != 32l) {
            for (tile in [256l, 128l]) {
                want = ways_wanted(cm2_tiles_at(a.d, p.rows, tile), slots)
                if (want > 1l) {
                    p.tile = tile
                    break
                }
            }
        }
        ways = cm2_split_fit(a.n, want)
        share = cm2_chunk(a.n, ways)
    }
    split_into(p, ways, share, a.d)
    p.groups = cm2_tiles_at(a.d, p.rows, p.tile) * ways
}

def private pick_window(a : CudAsk; box : CudPicks; var p : CudPlan) {
    let fits_grid = a.rows > 32l && a.d % 128l == 0l
    let fits_whole = fits_grid && a.n % (a.has.bytes_sums ? 512l : 256l) == 0l
    let can_fp4 = a.has.fp4 && box.fp4 && box.use_bytes != 0l
    let can_bytes = a.has.bytes && box.use_bytes >= (a.has.bytes_unsure ? 2l : 1l)
    if (fits_whole && (can_fp4 || can_bytes)) {
        p.rows = padded(a.rows, WINDOW_PAD)
        p.tile = 128l
        p.groups = a.d / 128l * (p.rows / 128l)
        if (can_fp4) {
            p.form = CudForm.fp4
            p.x.fp4 = true
        } else {
            pick_bytes(a, box, p)
        }
        return
    }
    p.missing.loose = fits_grid && !fits_whole && (can_fp4 || can_bytes)
    p.missing.fp4 = fits_whole && a.has.fp4 && !box.fp4
    p.missing.bytes = fits_whole && !a.has.fp4 && !a.has.bytes
    pick_tiles(a, box, p)
}

//! the plan of one multiply; `CudForm.none` = nothing serves it
def pick_cud_mul(a : CudAsk; box : CudPicks) : CudPlan {
    var p = CudPlan(fmt = a.fmt, rows = a.rows)
    return p if (a.rows < 1l || a.d < 1l || a.n < 1l || a.n % row_unit(a.fmt, a.step ? 1l : CUD_ROW_UNIT) != 0l || !dev_serves(a.fmt))
    if (!a.step) {
        pick_window(a, box, p)
    } elif (a.rows <= STEP_MOST) {
        pick_step(a, box, p)
    }
    return p
}

//! what a missing kernel costs, in words
def cud_missing_words(m : CudHas) : array<string> {
    var out : array<string>
    out |> push("no tensor core kernel for a step of 5 rows and more: every 8 of them read all the weights again") if (m.cores)
    out |> push("no int8 kernel for a prompt: its weights are unpacked to half floats") if (m.bytes)
    out |> push("this card's tensor cores do not multiply FP4: a prompt's weights are unpacked to half floats") if (m.fp4)
    out |> push("some rows are not whole 256s of values (512s for some formats), as the int8 and FP4 kernels of a prompt take them: their weights are unpacked to half floats") if (m.loose)
    return <- out
}
