options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_metal_pick shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_kqformat

//! Which kernel form multiplies a weight plane by some rows on a Metal box with a matrix unit: y = W * x. Arithmetic alone - no
//! device, no model. A driver asks before it encodes, since the answer says which form of x the dispatch ahead has to write.

//! what the multiply reads x as
enum XForm {
    f32
    half        //!< f16 rows
    grouped8    //!< the eight-row table and its block sums (`MetalRows8T`)
}

enum MulForm {
    none        //!< nothing serves the ask
    gemv        //!< one row
    rows2       //!< two rows, one walk of the weights
    rows8       //!< three to eight rows on the matrix unit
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
    tall : bool = true
    split_q8 : int64 = 256l         //!< metal_split_k_tgs
    split_kq : int64 = 2048l        //!< metal_split_k_tgs_kq
    split_unpack : int64 = 64l      //!< metal_split_k_tgs_hmm
    q8_narrow_rows : int64 = 64l    //!< metal_q8_n32_rows
    tall_floor : int64 = 64l        //!< metal_tall_floor
    unpack_min_grid : int64 = 64l   //!< metal_devw_min_tgs
    half_min_rows : int64 = 256l    //!< metal_cvt_min_rows
    unpack_bytes : uint64 = 33554432ul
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
    unpacked : uint64           //!< bytes of the weights unpacked ahead of the parts
    partial : uint64            //!< bytes of the partial sums
    missing : MulHas            //!< the kernels this plan would have named, and the format has none of: the parts are a slower way
}

let TILES8_MIN_ROWS = 5l        //!< fewer rows are one walk's: it reads the weights once for four
let ROWS_A_PASS = 8l            //!< the most streams one decode pass multiplies

def private split_on(tiles, tgs : int64) : bool => tiles * 2l <= tgs

def private split_ways(tiles, n, tgs, min_k : int64) : int64 {
    var w = 1l
    while (w < 8l && tiles * w * 2l <= tgs && n % (w * 2l * 64l) == 0l && n / (w * 2l) >= min_k) {
        w *= 2l
    }
    return w
}

def private unpack_serves(a : MulAsk; mp : int64; box : BoxPicks) : bool =>
    (mp >= (a.fmt == KqFmt.q8 ? 2048l : 384l) && uint64(a.d) * uint64(a.n) * 2ul <= box.unpack_bytes
        && mp / 32l * (a.d / 64l) >= box.unpack_min_grid)

def private put(var p : MulPlan; form : MulForm; row0, rows, d : int64; ways : int64 = 1l) {
    p.parts |> push(MulPart(form = form, row0 = row0, rows = rows, ways = ways))
    if (ways > 1l) {
        p.partial += uint64(ways * rows) * uint64(d) * 4ul
    }
}

def private pick_unpacked(a : MulAsk; mp, tall_rows : int64; box : BoxPicks; var p : MulPlan) {
    p.unpacked = uint64(a.d) * uint64(a.n) * 2ul
    if (tall_rows > 0l) {
        put(p, MulForm.unpack128, 0l, tall_rows, a.d)
    }
    return if (mp == tall_rows)
    let grid = (mp - tall_rows) / 32l * (a.d / 64l)
    if (split_on(grid, box.split_unpack)) {
        put(p, MulForm.unpack_split, tall_rows, mp - tall_rows, a.d, split_ways(grid, a.n, box.split_unpack, 256l))
    } else {
        put(p, MulForm.unpack, tall_rows, mp - tall_rows, a.d)
    }
}

def private pick_window(a : MulAsk; half : bool; box : BoxPicks; var p : MulPlan) {
    let q8 = a.fmt == KqFmt.q8
    let mp = (a.rows + 31l) / 32l * 32l
    let grid = mp / 32l * (a.d / 64l)
    let tall = box.tall && mp >= 128l && mp / 128l * (a.d / 64l) >= box.tall_floor
    let tall_rows = tall ? mp / 128l * 128l : 0l
    let kq_split = !q8 && split_on(grid, box.split_kq)
    if (half && !kq_split && unpack_serves(a, mp, box)) {
        if (a.has.unpack) {
            pick_unpacked(a, mp, tall_rows, box, p)
            return
        }
        p.missing.unpack = true
    }
    if (q8 && tall_rows > 0l) {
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
        let short = a.rows <= 16l
        put(p, short ? MulForm.split16 : MulForm.split, 0l, short ? 16l : mp, a.d, ways)
        return
    }
    put(p, MulForm.tile, 0l, mp, a.d)
}

//! the plan of one multiply; no part = nothing serves it
def pick_mul(a : MulAsk; box : BoxPicks) : MulPlan {
    var p = MulPlan(fmt = a.fmt)
    return <- p if (a.rows < 1l || a.d % 64l != 0l || a.n % 256l != 0l)
    if (a.rows == 1l) {
        put(p, MulForm.gemv, 0l, 1l, a.d)
    } elif (a.decode) {
        return <- p if (a.rows > ROWS_A_PASS)
        if (a.rows == 2l) {
            p.x = a.has.two_half && a.x_free ? XForm.half : XForm.f32
            put(p, MulForm.rows2, 0l, 2l, a.d)
        } elif (a.has.matrix8) {
            p.x = a.has.matrix8_half ? XForm.half : XForm.grouped8
            p.convert = !a.x_free
            put(p, MulForm.rows8, 0l, ROWS_A_PASS, a.d)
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

//! the scratch one multiply takes, each piece on a 256-byte line
def mul_scratch(p : MulPlan) : uint64 => (p.unpacked + 255ul & ~255ul) + (p.partial + 255ul & ~255ul)
