options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_metal_pick shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_kqformat
require daslib/math_boost   // round_up

//! Which kernel form multiplies a weight plane by some rows on a Metal box with a matrix unit: y = W * x. Arithmetic alone - no
//! device, no model. A driver asks before it encodes, since the answer says which form of x the dispatch ahead has to write.

//! what the multiply reads x as; the f32 rows are there beside any other form of a window
enum XForm {
    f32
    half        //!< f16 rows
    grouped8    //!< the eight-row table and its block sums (`MetalRows8T`)
}

enum MulForm {
    none        //!< nothing serves the ask
    gemv        //!< one row
    rows2       //!< two rows, one walk of the weights; past a window's tiles it reads x's f32 rows, as `gemv` does anywhere
    rows8       //!< three rows and up on the matrix unit, in tiles of eight
    walk        //!< three to eight rows, one walk of the weights
    tile8       //!< eight-row tiles
    split8      //!< ... the sum cut into `ways`
    tile        //!< 32-row tiles
    tile128     //!< 128-row tiles
    split       //!< 32-row tiles, the sum cut into `ways`, a reduce after them past one way
    split16     //!< ... for a window of at most 16 rows
    unpack      //!< the weights to f16 first, 32-row tiles
    unpack128   //!< ... 128-row tiles
    unpack_split
}

//! what this box measured (the tune profile's `metal_*` rows)
struct BoxPicks {
    tall : bool = true              //!< the box's race crowned the 128-row tiles
    split_q8 : int64 = 256l         //!< metal_split_k_tgs
    split_kq : int64 = 2048l        //!< metal_split_k_tgs_kq
    split_unpack : int64 = 64l      //!< metal_split_k_tgs_hmm
    q8_narrow_rows : int64 = 64l    //!< metal_q8_n32_rows
    tall_floor : int64 = 64l        //!< metal_tall_floor
    unpack_min_grid : int64 = 64l   //!< metal_devw_min_tgs
    half_min_rows : int64 = 256l    //!< metal_cvt_min_rows
    unpack_bytes : uint64 = 33554432ul      //!< metal_devw_small_panel_mb: the most one unpacked piece of the weights takes
    tall_kq_bytes : uint64 = 100663296ul    //!< a k plane whose f16 form takes this many goes in 128-row tiles as it lies
}

//! the special forms some formats have a kernel for
bitfield MulHas {
    unpack          //!< the weights to f16
    matrix8         //!< `MulForm.rows8`
    matrix8_half    //!< ... over f16 rows, not the eight-row table
    tiles8          //!< `MulForm.tile8` and `split8`, where they pass the walk
    two_half        //!< two rows over f16 rows
    walk_half       //!< `MulForm.walk` over f16 rows
}

struct MulAsk {
    fmt : KqFmt
    has : MulHas                //!< `mul_ask` fills it from the kernels there are
    d : int64                   //!< values out per row
    n : int64                   //!< values in per row
    rows : int64
    decode : bool               //!< the rows are streams, one each; false = a prefill window
    x_free : bool = true        //!< the dispatch ahead writes any form at no cost; false = x is f32 and a conversion is a dispatch
}

struct MulPart {
    form : MulForm
    row0 : int64
    rows : int64                //!< padded to the form's tile
    ways : int64 = 1l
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

let TILES8_MIN_ROWS = 5l        //!< fewer rows are one walk's: it reads the weights once for four
let ROWS_A_PASS = 8l            //!< the decode rows every format multiplies in one pass
let TILED_ROWS = 32l            //!< ... and those of a format with `MulHas.matrix8`: tiles of `ROWS_A_PASS` in one reading of the weights
let MOST_SLICES = 32l            //!< the most pieces a plane is unpacked in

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
    return 0l if (mp < (q8 ? 2048l : 384l))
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
    return slices > 0l && mp / 32l * (a.d / slices / 64l) >= box.unpack_min_grid ? slices : 0l
}

def private put(var p : MulPlan; form : MulForm; row0, rows, d : int64; ways : int64 = 1l) {
    p.parts |> push(MulPart(form = form, row0 = row0, rows = rows, ways = ways))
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

//! the rows past whole tiles that go by themselves, where a tile of padding would cost more; 0 = they fill up a tile
[arch(at="../ARCHITECTURE_GPU_PREFILL_GEMM.md#gemv-tail-peel")]
def private left_over(a : MulAsk; box : BoxPicks) : int64 {
    let rest = a.rows % 32l
    let grid = (a.rows + 31l) / 32l * (a.d / 64l)
    let most = split_on(grid, a.fmt == KqFmt.q8 ? box.split_q8 : box.split_kq) ? 1l : 2l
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

def private pick_window(a : MulAsk; half : bool; box : BoxPicks; var p : MulPlan) {
    let rest = left_over(a, box)
    pick_tiles(a, a.rows - rest, half, box, p)
    if (rest > 0l) {
        put(p, rest == 1l ? MulForm.gemv : MulForm.rows2, a.rows - rest, rest, a.d)
    }
}

//! some kernel multiplies `d` rows of `n` weights: whole 64s of rows, whole 256s in a row
def metal_takes(d, n : int64) : bool => d > 0l && d % 64l == 0l && n > 0l && n % 256l == 0l

//! the most rows of a decode one multiply takes
def decode_rows(has : MulHas) : int64 => has.matrix8 ? TILED_ROWS : ROWS_A_PASS

//! the plan of one multiply; no part = nothing serves it
def pick_mul(a : MulAsk; box : BoxPicks) : MulPlan {
    var p = MulPlan(fmt = a.fmt)
    return <- p if (a.rows < 1l || !metal_takes(a.d, a.n))
    if (a.rows == 1l) {
        put(p, MulForm.gemv, 0l, 1l, a.d)
    } elif (a.decode) {
        return <- p if (a.rows > decode_rows(a.has))
        if (a.rows == 2l) {
            p.x = a.has.two_half && a.x_free ? XForm.half : XForm.f32
            put(p, MulForm.rows2, 0l, 2l, a.d)
        } elif (a.has.matrix8) {
            p.x = a.has.matrix8_half ? XForm.half : XForm.grouped8
            p.convert = !a.x_free
            put(p, MulForm.rows8, 0l, round_up(a.rows, ROWS_A_PASS), a.d)
        } elif (a.has.tiles8 && a.rows >= TILES8_MIN_ROWS) {
            p.missing.matrix8 = true
            let ways = split_ways(a.d / 64l, a.n, box.split_kq, 256l)
            put(p, ways > 1l ? MulForm.split8 : MulForm.tile8, 0l, ROWS_A_PASS, a.d, ways)
        } else {
            p.x = a.has.walk_half && a.x_free ? XForm.half : XForm.f32
            p.missing.matrix8 = true
            put(p, MulForm.walk, 0l, a.rows, a.d)
        }
    } else {
        let half = a.x_free || (a.rows + 31l) / 32l * 32l >= box.half_min_rows
        p.x = half ? XForm.half : XForm.f32
        p.convert = half && !a.x_free
        pick_window(a, half, box, p)
    }
    return <- p
}

//! ... over a plane that is half floats already: `rows` rows of a window, `d` and `n` whole 64s
def pick_half_mul(d, n, rows : int64; box : BoxPicks) : MulPlan {
    var p = MulPlan(x = XForm.half, convert = true)
    pick_unpacked(MulAsk(d = d, n = n, rows = rows), round_up(rows, 32l), 1l, box, p)
    p.unpacked = 0ul
    return <- p
}

//! the bytes a piece of a scratch takes: the next one starts 256 apart
def scratch_aligned(bytes : uint64) : uint64 => round_up(bytes, 256ul)

//! the scratch one multiply takes; a cut plan's slices take turns in two rooms
def mul_scratch(p : MulPlan) : uint64 => (scratch_aligned(p.unpacked) + scratch_aligned(p.partial)) * (p.slices > 1l ? 2ul : 1ul)
