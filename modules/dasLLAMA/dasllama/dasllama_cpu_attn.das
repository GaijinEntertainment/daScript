options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_cpu_attn shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_attn_prefill   // attn_head_flash_d
require dasllama/dasllama_common   // attn_head_decode_d, kv_store_batch, KVRun, the box profile's thresholds
require dasllama/dasllama_convert   // requant_rows_ptr
require dasllama/dasllama_kqformat   // KQ_B32_ELEMS
require dasllama/dasllama_kv_codec   // tq4's rotation
require dasllama/dasllama_kv_dtype
require dasllama/dasllama_math
require dasllama/dasllama_par
require daslib/math_boost   // round_up
require math

//! Attention over one layer's keys and values in host memory, a stream's rows one after another in a place of their own:
//!
//!     var room <- cpu_attn_room(a, most_step, ctx)            // at load, the job threads up; most_step: a step's rows, a window's are bound by ctx
//!     put_kv(a, k, v, at, rows, keys, values, room)           // rows `at` and on
//!     attend_window(a, k, v, at, rows, q, room, y)            // a prompt's rows `at` and on, each over the keys up to its own
//!     attend_step(a, streams, rows, q, room, y)               // one row of each of several streams
//!     pack_row(a, k, v, at, rows, key, value)                 // row `at` of the `rows` that attend to each other, floats: a picture's
//!     attend_all(a, k, v, rows, q, room, y)                   // each of them over every one
//!
//! q, keys, values and y are floats, `heads * width` a row of q and y and `kv_heads * width` a row of keys and values; q and the keys
//! come with their positions already turned into them. tq4 keeps a head's row rotated: `put_kv`, `attend_window` and `attend_step` turn the
//! keys, the values and the q they are given in place: do not read them after the call.

struct CpuAttn {
    heads : int64
    kv_heads : int64
    width : int64                       //!< of a head
    scale : float                       //!< of a score: 1 / sqrt(width) as a rule
    keys : KVDtype
    values : KVDtype
}

def private keeps(dt : KVDtype; width : int64) : bool => dt != KVDtype.automatic && kv_head_fits(dt, width)

//! these kernels keep keys and values this way
def cpu_attn_serves(a : CpuAttn) : bool => keeps(a.keys, a.width) && keeps(a.values, a.width)

//! the bytes of one stream's keys, or values, of `rows` rows
def cpu_kv_bytes(a : CpuAttn; dt : KVDtype; rows : int64) : int64 => rows * kv_row_bytes(dt, a.kv_heads * a.width)

//! a row of a step: its stream's keys and values, and the place of the row among them
struct CpuAttnRow {
    @do_not_delete k : uint8?
    @do_not_delete v : uint8?
    at : int64
}

//! what the calls below work in; made once, with the job threads up
struct CpuAttnRoom {
    ctx : int64
    most : int64                        //!< rows of a step
    lanes : int
    @exact_size scores : array<float>   //!< `ctx` a lane
    @exact_size tile : array<float>     //!< a lane's packed tiles of a window
    @exact_size quants : array<int8>    //!< a step's q in 8 bits, where the keys are q8_0 or tq4
    @exact_size scales : array<float>
    @exact_size signs : array<float>    //!< of tq4's rotation of a head; empty = neither side is tq4
}

def private tile_floats(width : int64) : int64 => (2l * ATTN_FLASH_QT + 2l * ATTN_FLASH_KV + 1l) * width + ATTN_FLASH_QT * ATTN_FLASH_KV

def private q_in_quants(a : CpuAttn) : bool => a.keys == KVDtype.q8_0 || a.keys == KVDtype.tq4

def cpu_attn_room(a : CpuAttn; most_step, ctx : int64) : CpuAttnRoom {
    verify(cpu_attn_serves(a), "dasLLAMA: no CPU kernel attends over such keys and values")
    let q = q_in_quants(a) ? most_step * a.heads * a.width : 0l
    var room = CpuAttnRoom(ctx = ctx, most = most_step, lanes = get_dispatch_slot_bound())
    room.scores |> reserve_resize(int64(room.lanes) * ctx)
    room.tile |> reserve_resize(int64(room.lanes) * tile_floats(a.width))
    room.quants |> reserve_resize(q)
    room.scales |> reserve_resize(q / KQ_B32_ELEMS)
    if (a.keys == KVDtype.tq4 || a.values == KVDtype.tq4) {
        tq4_fill_signs(room.signs, a.width)
    }
    return <- room
}

//! `rows` rows of `heads` heads turned to tq4's basis, in place
def private turn_heads(var x : float?; rows, heads, width : int64; room : CpuAttnRoom) {
    unsafe {
        let signs = addr<float const?>(room.signs[0])
        maybe_parallel_for(rows * heads * width >= g_norm_par_threshold, 0, int(rows * heads), get_dispatch_lanes()) $(h0, h1) {
            unsafe {
                var from = x + int64(h0) * width
                tq4_basis_rows(from, int64(h1 - h0), width, width, signs, false)
            }
        }
    }
}

//! `rows` rows of keys and values into places `at` and on
def put_kv(a : CpuAttn; var k, v : uint8?; at, rows : int64; var keys, values : float?; room : CpuAttnRoom) {
    let run = KVRun(j0 = at, j1 = at + rows, row0 = at)
    if (a.keys == KVDtype.tq4) {
        turn_heads(keys, rows, a.kv_heads, a.width, room)
    }
    if (a.values == KVDtype.tq4) {
        turn_heads(values, rows, a.kv_heads, a.width, room)
    }
    kv_store_batch(k, v, a.keys, a.values, keys, values, unsafe(addr(run)), 1l, at, rows, a.kv_heads * a.width)
}

//! `n` rows of q, row `i` over every key of `streams[i]` up to its own place
def attend_step(a : CpuAttn; streams : CpuAttnRow const?; n : int64; var q : float?; var room : CpuAttnRoom; var y : float?) {
    let qd = a.heads * a.width
    let heads = a.heads
    var keys = 0l
    verify(room.lanes >= get_dispatch_slot_bound(), "dasLLAMA: the attention's room was made before the job threads were up")
    verify(n >= 1l && n <= room.most, "dasLLAMA: a step of more rows than the attention's room was made for")
    unsafe {
        for (i in range64(n)) {
            verify(streams[i].at < room.ctx, "dasLLAMA: a row past the context the attention's room was made for")
            keys += streams[i].at + 1l
        }
        if (a.keys == KVDtype.tq4) {
            turn_heads(q, n, heads, a.width, room)
        }
        let small = q_in_quants(a)
        var quants = small ? addr(room.quants[0]) : null
        var qscales = small ? addr(room.scales[0]) : null
        if (small) {
            requant_rows_ptr(false, q, qd, quants, qscales, null, 0, int(n))
        }
        let ap = addr(a)
        let ctx = room.ctx
        let back = a.values == KVDtype.tq4 ? addr<float const?>(room.signs[0]) : null
        var scores = addr(room.scores[0])
        let lanes = min(int(n * heads), lanes_for_work(2l * keys * a.width * heads, g_gemv_lane_cap))
        maybe_parallel_for_indexed(0, int(n * heads), lanes) $(slot, r0, r1) {
            unsafe {
                for (at in range64(int64(r0), int64(r1))) {
                    let i = at / heads
                    let h = at % heads
                    let count = streams[i].at + 1l
                    let run = KVRun(j0 = 0l, j1 = count, row0 = 0l)
                    attn_head_decode_d(scores + int64(slot) * ctx, y + i * qd, q + i * qd, small ? quants + i * qd : null, small ? qscales + i * qd / KQ_B32_ELEMS : null,
                        streams[i].k, streams[i].v, ap.keys, ap.values, addr(run), 1l, h * ap.width, h * ap.kv_heads / heads * ap.width, 0l, count,
                        ap.kv_heads * ap.width, ap.width, h, ap.scale, 0.0, null)
                    if (back != null) {
                        fwht_unsign_row(y + i * qd + h * ap.width, back, ap.width)
                    }
                }
            }
        }
    }
}

//! a prompt's `rows` rows of q, the first at place `at`: each over the keys up to its own place, 64 rows by 64 keys at a time
def attend_window(a : CpuAttn; k, v : uint8 const?; at, rows : int64; var q : float?; var room : CpuAttnRoom; var y : float?) {
    let heads = a.heads
    verify(room.lanes >= get_dispatch_slot_bound(), "dasLLAMA: the attention's room was made before the job threads were up")
    verify(at + rows <= room.ctx, "dasLLAMA: a window past the context the attention's room was made for")
    if (a.keys == KVDtype.tq4) {
        turn_heads(q, rows, heads, a.width, room)
    }
    unsafe {
        let ap = addr(a)
        let back = a.values == KVDtype.tq4 ? addr<float const?>(room.signs[0]) : null
        var tile = addr(room.tile[0])
        // narrow windows are decode-shaped: under the prefill threshold they lose every lane
        let par = rows <= ATTN_NARROW_NPOS || rows * (at + rows) * heads >= g_attn_par_threshold
        maybe_parallel_for_indexed(0, int(heads), par ? min(int(heads), get_dispatch_lanes()) : 1) $(slot, h0, h1) {
            unsafe {
                let w = ap.width
                var qt = tile + int64(slot) * tile_floats(w)
                var kt = qt + ATTN_FLASH_QT * w
                var vt = kt + ATTN_FLASH_KV * w
                var sums = vt + ATTN_FLASH_KV * w
                var row = sums + ATTN_FLASH_QT * w
                var scores = row + w
                let run = KVRun(j0 = 0l, j1 = at + rows, row0 = 0l)
                for (h in range64(int64(h0), int64(h1))) {
                    attn_head_flash_d(q, k, v, ap.keys, ap.values, y, qt, kt, vt, scores, sums, row, addr(run), 1l, rows, at, 0l, 0l, w, heads * w,
                        ap.kv_heads * w, h * ap.kv_heads / heads * w, h * w, ap.scale, false, 0l, 0.0, false, 0.0)
                    if (back != null) {
                        for (r in range64(rows)) {
                            fwht_unsign_row(y + (r * heads + h) * w, back, w)
                        }
                    }
                }
            }
        }
    }
}

//! the floats that the keys of `rows` rows take packed, and their values as many: whole tiles of 64 rows
def packed_floats(a : CpuAttn; rows : int64) : int64 => round_up(rows, ATTN_FLASH_KV) * a.kv_heads * a.width

//! the floats `key` and `value` of row `at` to its place among the packed ones of `rows` rows: a head's lie together, 64 rows to a tile, a tile of
//! keys on its side. The last row fills what is left of its tile up with zeros
def pack_row(a : CpuAttn; var k, v : float?; at, rows : int64; key, value : float const?) {
    let w = a.width
    let tiles = (rows + ATTN_FLASH_KV - 1l) / ATTN_FLASH_KV
    let place = at % ATTN_FLASH_KV
    unsafe {
        for (h in range64(a.kv_heads)) {
            let tile = (h * tiles + at / ATTN_FLASH_KV) * ATTN_FLASH_KV * w
            for (i in range64(w)) {
                k[tile + i * ATTN_FLASH_KV + place] = key[h * w + i]
                v[tile + place * w + i] = value[h * w + i]
            }
            for (r in range64(at + 1l == rows ? place + 1l : ATTN_FLASH_KV, ATTN_FLASH_KV)) {
                for (i in range64(w)) {
                    k[tile + i * ATTN_FLASH_KV + r] = 0.0
                    v[tile + r * w + i] = 0.0
                }
            }
        }
    }
}

//! `rows` rows of q, each over all `rows` keys that `pack_row` packed, those before its own place and those after; y may be q. A head's rows go to
//! the job threads 64 at a time, so more threads than heads all have work. A room for nothing else takes neither a step nor a context:
//! `cpu_attn_room(a, 0l, 0l)`
def attend_all(a : CpuAttn; var k, v : float?; rows : int64; q : float const?; var room : CpuAttnRoom; var y : float?) {
    let heads = a.heads
    let tiles = (rows + ATTN_FLASH_QT - 1l) / ATTN_FLASH_QT
    let units = int(heads * tiles)
    verify(room.lanes >= get_dispatch_slot_bound(), "dasLLAMA: the attention's room was made before the job threads were up")
    unsafe {
        let ap = addr(a)
        var tile = addr(room.tile[0])
        maybe_parallel_for_indexed(0, units, rows * rows * heads >= g_attn_par_threshold ? units : 1) $(slot, u0, u1) {
            unsafe {
                let w = ap.width
                var qt = tile + int64(slot) * tile_floats(w)
                var sums = qt + ATTN_FLASH_QT * w
                for (u in range64(int64(u0), int64(u1))) {
                    let h = u / tiles
                    let r = u % tiles * ATTN_FLASH_QT
                    let kv = h * ap.kv_heads / heads * packed_floats(*ap, rows) / ap.kv_heads
                    attn_head_flash_d(q + r * heads * w, null, null, KVDtype.f32, KVDtype.f32, y + r * heads * w, qt, k + kv, v + kv, sums + ATTN_FLASH_QT * w, sums, null, null, 0l,
                        min(ATTN_FLASH_QT, rows - r), r, 0l, rows, w, heads * w, 0l, 0l, h * w, ap.scale, false, 0l, 0.0, false, 0.0)
                }
            }
        }
    }
}
