options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_metal_pick shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_kqformat
require dasllama/dasllama_metal_shapes   // DEVW_SCRATCH_ROWS
require daslib/math_boost   // round_up

//! Which kernel form multiplies a weight plane by some rows on a Metal box, by what its races and probes said: y = W * x. Arithmetic
//! alone - no device, no model. A driver asks before it encodes, since the answer says which form of x the dispatch ahead has to write.

//! what the multiply reads x as; the f32 rows are there beside any other form of a window
enum XForm {
    f32
    half        //!< f16 rows
    grouped8    //!< the eight-row table and its block sums (`MetalRows8T`)
}

enum MulForm {
    none        //!< nothing serves the ask
    gemv        //!< one row
    rows2       //!< two rows, one walk of the weights
    rows2_tile  //!< ... a format's other walk, over f32 rows, where the box's race crowned it
    rows8       //!< three rows and up on the matrix unit, in tiles of eight
    walk        //!< three to eight rows, one walk of the weights
    tile8       //!< eight-row tiles
    split8      //!< ... the sum cut into `ways`
    tile        //!< 32-row tiles
    tile128     //!< 128-row tiles
    split       //!< 32-row tiles, the sum cut into `ways`, a reduce after them past one way
    split16     //!< ... for a window of at most 16 rows
    plain8      //!< off the matrix unit: three to eight rows on 8x8 simdgroup matrices
    plain       //!< ... 32-row tiles
    plain_split //!< ... the sum cut into `ways`
    unpack      //!< the weights to f16 first, 32-row tiles
    unpack128   //!< ... 128-row tiles
    unpack_split
}

//! what this box's races of one format's kernels crowned
bitfield FormatRace {
    few_half        //!< two to eight rows are read as f16 where they are there so
    few_alone       //!< ... else each row is multiplied by itself, `MulForm.gemv`
    two_tile        //!< ... else two by two, `MulForm.rows2_tile`
    plain_tiles     //!< the tiles of 8x8 simdgroup matrices, `MulForm.plain`, over the matrix unit's, `tile8` to `split16`
}

//! which tiles take a window's rows through a stack of experts
enum ExpertTiles {
    unit        //!< the matrix unit's, `KernelRole.expert_tile` to `expert_rest32`
    unit_few    //!< ... while an expert has few rows (`metal_moe_kq_twin_pick`), past that the plain ones
    plain       //!< those of 8x8 simdgroup matrices, `KernelRole.expert_plain`
}

//! what this box measured (the tune profile's `metal_*` rows, and the probes of `make_kit`)
struct BoxPicks {
    rows8 : bool = true             //!< its probe passed `MulForm.rows8`
    half_tiles : bool = true        //!< the tiles that read unpacked weights build here
    few_tiles : bool = true         //!< a step's few rows may go in the matrix unit's tiles of eight
    tall : bool = true              //!< the box's race crowned the 128-row tiles
    split_q8 : int64 = 256l         //!< metal_split_k_tgs
    split_kq : int64 = 2048l        //!< metal_split_k_tgs_kq
    split_unpack : int64 = 64l      //!< metal_split_k_tgs_hmm
    split_q8_plain : int64 = 256l   //!< metal_split_k_tgs_base
    split_kq_plain : int64 = 2048l  //!< metal_split_k_tgs_kq_base
    q8_narrow_rows : int64 = 64l    //!< metal_q8_n32_rows
    tall_floor : int64 = 64l        //!< metal_tall_floor
    unpack_min_grid : int64 = 64l   //!< metal_devw_min_tgs
    half_min_rows : int64 = 256l    //!< metal_cvt_min_rows
    unpack_bytes : uint64 = 33554432ul      //!< metal_devw_small_panel_mb: the most one unpacked piece of the weights takes
    tall_kq_bytes : uint64 = 100663296ul    //!< a k plane whose f16 form takes this many goes in 128-row tiles as it lies
    raced : FormatRace[KQ_FMT_COUNT]
    experts : ExpertTiles[KQ_FMT_COUNT]
    one_tile_rows : uint[KQ_FMT_COUNT]      //!< a bit a row count, one row's the lowest: a step of so many goes in one tile, not by walks and eights (`step_rung`)
    few_in_window_tile : uint[KQ_FMT_COUNT] //!< ... of three to eight rows, where that tile is a window's, of thirty-two rows
}

//! the special forms some formats have a kernel for
bitfield MulHas {
    unpack          //!< the weights to f16
    matrix8         //!< `MulForm.rows8`
    matrix8_half    //!< ... over f16 rows, not the eight-row table
    tiles8          //!< `MulForm.tile8` and `split8`
    two_half        //!< two rows over f16 rows
    two_tile        //!< `MulForm.rows2_tile`
    walk_half       //!< `MulForm.walk` over f16 rows
    plain8          //!< `MulForm.plain8`, where it passes the walk
}

struct MulAsk {
    fmt : KqFmt
    has : MulHas                //!< `mul_ask` fills it from the kernels there are
    d : int64                   //!< values out per row
    n : int64                   //!< values in per row
    rows : int64
    decode : bool               //!< the rows are streams, one each; false = a prefill window
    x_free : bool = true        //!< the dispatch ahead writes any form at no cost; false = x is f32 and a conversion is a dispatch
    halves : bool               //!< a window's x is there in half floats alone
}

struct MulPart {
    form : MulForm
    row0 : int64
    rows : int64                //!< padded to the form's tile
    ways : int64 = 1l
    half : bool                 //!< `rows2` and `walk`: over x's f16 rows
}

struct MulPlan {
    fmt : KqFmt
    x : XForm
    convert : bool              //!< x is f32 and takes a dispatch of its own into `x` first
    parts : array<MulPart>      //!< in order, they cover every row; none = not served
    slices : int64 = 1l         //!< past one, the weights' rows are cut into as many equal slices, and each goes through every part
    unpacked : uint64           //!< bytes of the weights unpacked ahead of the parts, one slice's; 0 = none: a plane of half floats is read as it lies
    partial : uint64            //!< bytes of the partial sums, one slice's
    missing : MulHas            //!< the kernels this plan would have named, and the format has none of: the parts are a slower way
}

let Q8_TILE8_MIN_D = 256l       //!< a smaller q8 plane's few rows go to `MulForm.plain8`
let ROWS_A_PASS = 8l            //!< the rows of a tile of eight, and the most a walk of the weights takes
let METAL_STEP_ROWS = 32l             //!< the most decode rows of one multiply

let MOST_SLICES = 32l            //!< the most pieces a plane is unpacked in
let FEW_ROWS_BITS = (1u << uint(ROWS_A_PASS)) - 1u     //!< of `BoxPicks.one_tile_rows`: eight rows and fewer

//! the bit of so many rows of a step in the box's lists of them
def row_bit(rows : int64) : uint => 1u << uint(rows - 1l)

//! the rows a step's scratch has room for where up to `rows` go together: past eight of them, or where a race of this box had as many or fewer go so in
//! some format, a multiply writes a window's whole tile
def step_room(rows : int64; box : BoxPicks) : int64 {
    return METAL_STEP_ROWS if (rows > ROWS_A_PASS)
    let up_to = row_bit(rows + 1l) - 1u
    for (bits in box.few_in_window_tile) {
        return METAL_STEP_ROWS if ((bits & up_to) != 0u)
    }
    return ROWS_A_PASS
}

//! the box's race of the format's tiles crowned the matrix unit's
def unit_tiles(f : KqFmt; box : BoxPicks) : bool => !box.raced[int(f)].plain_tiles

//! the rows8 kernels take three rows and up of a step here
def takes_rows8(has : MulHas; box : BoxPicks) : bool => box.rows8 && has.matrix8

def private split_on(tiles, tgs : int64) : bool => tiles * 2l <= tgs

def private split_ways(tiles, n, tgs, min_k : int64) : int64 {
    var w = 1l
    while (w < 8l && tiles * w * 2l <= tgs && n % (w * 2l * 64l) == 0l && n / (w * 2l) >= min_k) {
        w *= 2l
    }
    return w
}

//! how many slices the weights are unpacked in; 0 = the window is short for it, or the weights do not cut into pieces that fit
[arch(at="../ARCHITECTURE_GPU_PREFILL_GEMM.md#devw-panel-knees")]
def private unpack_slices(a : MulAsk; mp : int64; box : BoxPicks) : int64 {
    let q8 = a.fmt == KqFmt.q8
    let unit = unit_tiles(a.fmt, box)
    let must = a.halves && !unit        // the plain tiles read floats
    return 0l if (!must && mp < (!unit ? DEVW_SCRATCH_ROWS : q8 ? 2048l : 384l))
    let bytes = uint64(a.d) * uint64(a.n) * 2ul
    let whole_fits = bytes <= box.unpack_bytes + (mp >= 2048l ? box.unpack_bytes / 2ul : 0ul)
    var slices = bytes <= box.unpack_bytes || (q8 && whole_fits) ? 1l : 0l
    for (c in range64(2l, MOST_SLICES + 1l)) {
        break if (slices != 0l)
        if (a.d % (c * 64l) == 0l && bytes / uint64(c) <= box.unpack_bytes) {
            slices = c
        }
    }
    if (slices == 0l && whole_fits) {
        slices = 1l
    }
    return must || (slices > 0l && mp / 32l * (a.d / slices / 64l) >= box.unpack_min_grid) ? slices : 0l
}

def private put(var p : MulPlan; form : MulForm; row0, rows, d : int64; ways : int64 = 1l; half : bool = false) {
    p.parts |> push(MulPart(form = form, row0 = row0, rows = rows, ways = ways, half = half))
    if (ways > 1l) {
        p.partial += uint64(ways * rows) * uint64(d) * 4ul
    }
}

//! the 128-row tiles of a big plane go ahead of its unpacking
[arch(at="../ARCHITECTURE_GPU_PREFILL_GEMM.md#prefill-gemm-ladder")]
def private tall_first(f : KqFmt) : bool => f == KqFmt.k4 || f == KqFmt.k5 || f == KqFmt.k6

def private tall_rows_of(mp, d : int64; box : BoxPicks) : int64 =>
    box.tall && mp >= 128l && mp / 128l * (d / 64l) >= box.tall_floor ? mp / 128l * 128l : 0l

def private pick_unpacked(a : MulAsk; mp, slices : int64; box : BoxPicks; var p : MulPlan) {
    let d = a.d / slices
    let tall_rows = tall_rows_of(mp, d, box)
    p.slices = slices
    p.unpacked = uint64(d) * uint64(a.n) * 2ul
    if (tall_rows > 0l) {
        put(p, MulForm.unpack128, 0l, tall_rows, d)
    }
    return if (mp == tall_rows)
    let grid = (mp - tall_rows) / 32l * (d / 64l)
    if (split_on(grid, box.split_unpack)) {
        put(p, MulForm.unpack_split, tall_rows, mp - tall_rows, d, split_ways(grid, a.n, box.split_unpack, 256l))
    } else {
        put(p, MulForm.unpack, tall_rows, mp - tall_rows, d)
    }
}

//! the box's raced threadgroup count for the format's tiles: a window's sums are cut into ways while twice its tiles fit under it
def private split_knee(a : MulAsk; box : BoxPicks) : int64 {
    return a.fmt == KqFmt.q8 ? box.split_q8 : box.split_kq if (unit_tiles(a.fmt, box))
    return a.fmt == KqFmt.q8 ? box.split_q8_plain : box.split_kq_plain
}

//! the rows past whole tiles that go by themselves, where a tile of padding would cost more; 0 = they fill up a tile
[arch(at="../ARCHITECTURE_GPU_PREFILL_GEMM.md#gemv-tail-peel")]
def private left_over(a : MulAsk; box : BoxPicks) : int64 {
    let rest = a.rows % 32l
    let grid = (a.rows + 31l) / 32l * (a.d / 64l)
    let most = !unit_tiles(a.fmt, box) ? (a.has.plain8 ? ROWS_A_PASS : 2l) : split_on(grid, split_knee(a, box)) ? 1l : 2l
    return a.rows > 32l && rest <= most ? rest : 0l
}

def private pick_tiles(a : MulAsk; rows : int64; half : bool; box : BoxPicks; var p : MulPlan) {
    let q8 = a.fmt == KqFmt.q8
    let mp = (rows + 31l) / 32l * 32l
    let grid = mp / 32l * (a.d / 64l)
    let tall_kq = !q8 && half && box.tall && mp >= 128l && uint64(a.d) * uint64(a.n) * 2ul >= box.tall_kq_bytes
    let tall_rows = q8 ? tall_rows_of(mp, a.d, box) : tall_kq ? mp / 128l * 128l : 0l
    let kq_split = !q8 && !tall_kq && split_on(grid, box.split_kq)
    let slices = half && !kq_split && !(tall_kq && tall_first(a.fmt)) ? unpack_slices(a, mp, box) : 0l
    if (slices > 0l) {
        if (a.has.unpack) {
            pick_unpacked(a, mp, slices, box, p)
            return
        }
        p.missing.unpack = true
    }
    if (tall_rows > 0l) {
        put(p, MulForm.tile128, 0l, tall_rows, a.d)
        if (mp > tall_rows) {
            put(p, MulForm.tile, tall_rows, mp - tall_rows, a.d)
        }
        return
    }
    let q8_split = q8 && split_on(grid, box.split_q8)
    if (kq_split || q8_split || (q8 && mp <= box.q8_narrow_rows)) {
        let ways = (kq_split ? split_ways(grid, a.n, box.split_kq, 256l)
            : (q8_split ? split_ways(grid * 2l, a.n, box.split_q8, 128l) : 1l))
        let short = rows <= 16l
        put(p, short ? MulForm.split16 : MulForm.split, 0l, short ? 16l : mp, a.d, ways)
        return
    }
    put(p, MulForm.tile, 0l, mp, a.d)
}

//! this box multiplies two rows of `f` as halves
def reads_halves(f : KqFmt; has : MulHas; box : BoxPicks) : bool => has.two_half && box.raced[int(f)].few_half

//! two to eight rows from `row0` on by walks of the weights, as the box's races of the format have them; `half` = x is there in f16
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#kq-rows-crown")]
def private put_few(a : MulAsk; row0, rows : int64; half : bool; box : BoxPicks; var p : MulPlan) {
    let raced = box.raced[int(a.fmt)]
    let whole = rows == 2l ? MulForm.rows2 : MulForm.walk
    if (half) {
        p.x = XForm.half
        put(p, whole, row0, rows, a.d, 1l, true)
    } elif (!raced.few_alone && !(raced.two_tile && a.has.two_tile)) {
        put(p, whole, row0, rows, a.d)
    } else {
        var at = 0l
        while (at < rows) {
            let n = raced.few_alone ? 1l : min(rows - at, 2l)
            put(p, n == 2l ? MulForm.rows2_tile : MulForm.gemv, row0 + at, n, a.d)
            at += n
        }
    }
}

//! The row count whose race says how `rows` of a step go. The rows past whole eights go by a kernel for one row, for two, for up to four or for up to eight,
//! so each of these has a race; where they take `passes` of a row or two each, every count has; where the rows8 kernels take them (`by_rows8`), they go as eight
def step_rung(rows : int64; by_rows8, passes : bool) : int64 {
    let eights = (rows - 1l) / ROWS_A_PASS * ROWS_A_PASS
    let rest = rows - eights
    return eights + (by_rows8 || (rest > 4l && !passes) ? ROWS_A_PASS : rest > 2l && !passes ? 4l : rest)
}

//! ... and the bits (`row_bit`) such a race speaks for
def step_rung_bits(rung : int64; by_rows8, passes : bool) : uint {
    var bits = 0u
    for (rows in range64(3l, METAL_STEP_ROWS + 1l)) {
        if (step_rung(rows, by_rows8, passes) == rung) {
            bits |= row_bit(rows)
        }
    }
    return bits
}

//! the box's races have few rows of `f` go in passes of a row or two, each reading the weights
def in_passes(f : KqFmt; box : BoxPicks) : bool => box.raced[int(f)].few_alone || box.raced[int(f)].two_tile

//! the box's race of so many rows crowned one tile over them all
def private goes_in_one_tile(f : KqFmt; rows : int64; box : BoxPicks) : bool => (box.one_tile_rows[int(f)] & row_bit(rows)) != 0u

//! ... three to eight rows, a window's tile
def private goes_in_window_tile(f : KqFmt; rows : int64; box : BoxPicks) : bool => (box.few_in_window_tile[int(f)] & row_bit(rows)) != 0u

//! three to eight rows that no rows8 kernel takes go in one tile of eight on the matrix unit
def private few_take_a_tile(a : MulAsk; box : BoxPicks) : bool {
    return false if (!box.few_tiles || !a.has.tiles8)
    return a.d >= Q8_TILE8_MIN_D && unit_tiles(a.fmt, box) if (a.fmt == KqFmt.q8)     // in q8 that tile has no race: `step_races`
    return goes_in_one_tile(a.fmt, a.rows, box)
}

//! one row to eight from row `row0` of the plan's on, or a step's every row where the rows8 kernels take them; each is a stream's or a short window's
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#kq-rows-crown")]
def private pick_few(a : MulAsk; row0 : int64; box : BoxPicks; var p : MulPlan) {
    let walk_half = a.x_free && box.raced[int(a.fmt)].few_half
    if (a.rows == 1l) {
        put(p, MulForm.gemv, row0, 1l, a.d)
        return
    }
    if (a.rows == 2l) {
        put_few(a, row0, 2l, walk_half && a.has.two_half, box, p)
        return
    }
    if (takes_rows8(a.has, box)) {
        p.x = a.has.matrix8_half ? XForm.half : XForm.grouped8
        p.convert = !a.x_free
        put(p, MulForm.rows8, row0, round_up(a.rows, ROWS_A_PASS), a.d)
        return
    }
    p.missing.matrix8 = box.rows8
    if (few_take_a_tile(a, box)) {
        let ways = split_ways(a.d / (a.fmt == KqFmt.q8 ? 32l : 64l), a.n, box.split_kq, 256l)
        put(p, ways > 1l ? MulForm.split8 : MulForm.tile8, row0, ROWS_A_PASS, a.d, ways)
    } elif (!box.rows8 && a.has.plain8) {
        put(p, MulForm.plain8, row0, a.rows, a.d)
    } else {
        p.missing.plain8 = !box.rows8
        put_few(a, row0, a.rows, walk_half && a.has.walk_half, box, p)
    }
}

//! the rows past a window's tiles
def private put_rest(a : MulAsk; rest : int64; box : BoxPicks; var p : MulPlan) {
    if (rest == 1l) {
        put(p, MulForm.gemv, a.rows - rest, rest, a.d)
    } elif (rest == 2l) {
        put_few(a, a.rows - rest, rest, p.x == XForm.half && reads_halves(a.fmt, a.has, box), box, p)
    } elif (rest > 2l) {
        put(p, MulForm.plain8, a.rows - rest, rest, a.d)
    }
}

def private pick_window(a : MulAsk; box : BoxPicks; var p : MulPlan) {
    let half = a.x_free || (a.rows + 31l) / 32l * 32l >= box.half_min_rows
    p.x = half ? XForm.half : XForm.f32
    p.convert = half && !a.x_free
    let rest = left_over(a, box)
    pick_tiles(a, a.rows - rest, half, box, p)
    put_rest(a, rest, box, p)
}

//! a window's rows by the tiles off the matrix unit: they read floats, those over unpacked weights halves
[arch(at="../ARCHITECTURE_GPU_PREFILL_GEMM.md#gemv-tail-peel")]
def private pick_plain_window(a : MulAsk; box : BoxPicks; var p : MulPlan) {
    if (!a.halves && a.rows <= ROWS_A_PASS) {
        var walks = box
        walks.rows8 = false         // a window's x is never laid out in the eight-row table
        pick_few(a, 0l, walks, p)
        return
    }
    let rest = left_over(a, box)
    let mp = round_up(a.rows - rest, 32l)
    let free = a.halves || a.x_free || mp >= box.half_min_rows      // a conversion of its own pays from so many rows
    let slices = box.half_tiles && free ? unpack_slices(a, mp, box) : 0l
    if (slices > 0l && a.has.unpack) {
        p.x = XForm.half
        p.convert = !a.x_free
        pick_unpacked(a, mp, slices, box, p)
    } else {
        p.missing.unpack = slices > 0l
        let knee = split_knee(a, box)
        let grid = mp / 32l * (a.d / 64l)
        let ways = split_on(grid, knee) ? split_ways(grid, a.n, knee, a.fmt == KqFmt.q8 ? 128l : 256l) : 1l
        put(p, ways > 1l ? MulForm.plain_split : MulForm.plain, 0l, mp, a.d, ways)
    }
    put_rest(a, rest, box, p)
}

//! a window's rows, or a step's, by the tiles this box's race of the format chose
def private pick_tiled(a : MulAsk; box : BoxPicks; var p : MulPlan) {
    if (unit_tiles(a.fmt, box)) {
        pick_window(a, box, p)
    } else {
        pick_plain_window(a, box, p)
    }
}

//! a step's rows: in one tile where the box's race has it so, else by the rows8 kernels, one reading of the weights for them all, else
//! by eights, a reading each
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#kq-rows-crown")]
def private pick_step(a : MulAsk; box : BoxPicks; var p : MulPlan) {
    if (a.rows > ROWS_A_PASS && goes_in_one_tile(a.fmt, a.rows, box)) {
        pick_tiled(a, box, p)
    } elif (a.rows <= ROWS_A_PASS && goes_in_window_tile(a.fmt, a.rows, box)) {
        p.missing.matrix8 = box.rows8 && !a.has.matrix8
        p.missing.plain8 = !box.rows8 && !a.has.plain8
        var tile = a
        tile.rows = METAL_STEP_ROWS
        pick_tiled(tile, box, p)
    } elif (a.rows <= ROWS_A_PASS || takes_rows8(a.has, box)) {
        pick_few(a, 0l, box, p)
    } else {
        var eight = a
        for (nth in range64((a.rows + ROWS_A_PASS - 1l) / ROWS_A_PASS)) {
            let row0 = nth * ROWS_A_PASS
            eight.rows = min(a.rows - row0, ROWS_A_PASS)
            pick_few(eight, row0, box, p)
        }
    }
}

//! some kernel multiplies `d` rows of `n` weights: whole 64s of rows, whole 256s in a row
def metal_takes(d, n : int64) : bool => d > 0l && d % 64l == 0l && n > 0l && n % 256l == 0l

//! each reads the weights once for all its rows
def read_once(plans : array<MulPlan>) : bool {
    for (p in plans) {
        return false if (length(p.parts) != 1)
    }
    return true
}

//! `ROWS_A_PASS` rows of a decode cost well under as many steps: where the matrix unit's tiles lost, a k row costs near a step unless a tile or
//! a walk over halves won its race
def rows_share(f : KqFmt; has : MulHas; box : BoxPicks) : bool {
    let raced = box.raced[int(f)]
    return (unit_tiles(f, box) || takes_rows8(has, box) || has.plain8 || (has.walk_half && raced.few_half)
        || (box.few_tiles && has.tiles8 && goes_in_one_tile(f, ROWS_A_PASS, box)) || goes_in_window_tile(f, ROWS_A_PASS, box))
}

//! the plan of one multiply; no part = nothing serves it
def pick_mul(a : MulAsk; box : BoxPicks) : MulPlan {
    var p = MulPlan(fmt = a.fmt)
    return <- p if (a.rows < 1l || !metal_takes(a.d, a.n))
    if (a.rows == 1l) {
        put(p, MulForm.gemv, 0l, 1l, a.d)
    } elif (a.decode) {
        return <- p if (a.rows > METAL_STEP_ROWS)
        pick_step(a, box, p)
    } else {
        pick_tiled(a, box, p)
    }
    return <- p
}

//! ... over a plane that is half floats already: `rows` rows of a window, `d` and `n` whole 64s
def pick_half_mul(d, n, rows : int64; box : BoxPicks) : MulPlan {
    var p = MulPlan(x = XForm.half, convert = true)
    return <- p if (!box.half_tiles)
    pick_unpacked(MulAsk(d = d, n = n, rows = rows), round_up(rows, 32l), 1l, box, p)
    p.unpacked = 0ul
    return <- p
}

//! why nothing here multiplies by half floats, for a refusal to say; "" = something does
def refuse_halves(box : BoxPicks) : string =>
    box.half_tiles ? "" : "half floats are multiplied by Metal's tensor operations, which this system has not: macOS 26 brings them"

//! the bytes a piece of a scratch takes: the next one starts 256 apart
def scratch_aligned(bytes : uint64) : uint64 => round_up(bytes, 256ul)

//! the scratch one multiply takes; a cut plan's slices take turns in two rooms
def mul_scratch(p : MulPlan) : uint64 => (scratch_aligned(p.unpacked) + scratch_aligned(p.partial)) * (p.slices > 1l ? 2ul : 1ul)
