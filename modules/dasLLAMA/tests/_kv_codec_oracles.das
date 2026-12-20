options gen2
options _dasllama_internal = true

// The K/V block codecs' CPU oracles and fixtures both homes' kernel cells read - the CPU cache's own codec (`kv_store_row` /
// `kv_load_row`, the tq4 batch rotations) over the cells' rows, the mirror bytes a store leaves, the staged rows with their
// edges. No device module: test_vulkan_kv_codec_kernels, _vk_codec_attn and test_cuda_kernels require it.

module _kv_codec_oracles shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_common
require dasllama/dasllama_kv_dtype
require dasllama/dasllama_gpu_kernels_discrete   // KV_TQ4_SIGNS, folded into SIGN_ROW; TokMeta, the store cells' token rows
require _compares
require dastest/testing_boost
require daslib/algorithm
require math

let MIRROR_FILL = 0xA5A5A5A5u
let MIRROR_FILL_BYTE = 0xA5u8
let ODD_LAYERBASE = 7     //! blocks before a layer's rows: odd, so its blocks start two bytes off a word
let NV4_LAYERBASE = 6     //! ... before an nvfp4 layer's: whole 64-element groups, as its driver holds every base, and off a 16-byte quad

//! the blocks before a layer's rows in a cell's mirror of `kv`
def layer_base(kv : KVDtype) : int => kv == KVDtype.nvfp4 ? NV4_LAYERBASE : ODD_LAYERBASE
let SLACK_BLOCKS = 1
let HALF_MAX = uint16(0x7BFF)   //! 65504, the largest finite half: where an f16 store clamps
let HALF_NAN_PAIR = 0x7E007E00u
let PAST_HALF_RANGE = 4.0e7   //! times a fixture's values: a block scale past 65504, which the device clamps
let PAST_HALF_VALUES = 3.0e4  //! times a fixture's values: dequantized values to 1e5 under a block scale inside the half range
let SIGN_ROW = KV_TQ4_SIGNS   //! tq4's sign row: the driver's own
let SH_MIRROR_POS = 21   //! the shadow arms' mirror: this many positions from block ODD_LAYERBASE, the pass over [SH_POS0, SH_POS0 + SH_ROWS)
let SH_POS0 = 5
let SH_ROWS = 13

def block_bytes(kv : KVDtype) : int => int(kv_unit_bytes(kv))

//! the mirror plane the CPU codec leaves: `MIRROR_FILL`, then row `r` of `staged` (in the stored basis) at block `blocks[r]`
def codec_want(kv : KVDtype; staged : array<float>; blocks : array<int>; mir_bytes, kvd : int) : array<uint8> {
    var want : array<uint8>
    want |> resize(mir_bytes)
    want |> fill(MIRROR_FILL_BYTE)
    for (r in range(length(blocks))) {
        kv_store_row(unsafe(addr<uint8?>(want[blocks[r] * block_bytes(kv)])), kv, int64(kvd), 0l, 0l, int64(kvd), unsafe(addr<float const?>(staged[r * kvd])))
    }
    return <- want
}

//! Every block scale of `bytes` the CPU stored as an infinite half, set to the half the device clamps it to; the count set.
def clamp_inf_scales(var bytes : array<uint8>; kv : KVDtype) : int {
    var clamped = 0
    for (b in range(length(bytes) / block_bytes(kv))) {
        let at = b * block_bytes(kv)
        let hi = uint(bytes[at + 1])
        if ((hi & 0x7Fu) == 0x7Cu && bytes[at] == 0u8) {
            bytes[at] = 0xFFu8
            bytes[at + 1] = uint8((hi & 0x80u) | 0x7Bu)
            clamped++
        }
    }
    return clamped
}

let KS_KVD = 96
let KS_ROWS = 3
let KS_POS_PER_REGION = 12
let KS_ROW_BLOCKS = KS_KVD / 32
let KS_REGION_BLOCKS = KS_POS_PER_REGION * KS_ROW_BLOCKS

//! a mirror plane of `blocks` blocks past the odd layer base and a slack block, to a whole word
def mirror_bytes(kv : KVDtype; blocks : int) : int => ((ODD_LAYERBASE + blocks + SLACK_BLOCKS) * block_bytes(kv) + 3) / 4 * 4

//! each block's largest magnitude on another element; V's row-1 middle block zero; K's last and V's first row-2 block past half
def ks_staged() : tuple<k : array<float>; v : array<float>> {
    var k <- row_fill(KS_ROWS * KS_KVD, 37, 11, 0.071, 3.3)
    var v <- row_fill(KS_ROWS * KS_KVD, 29, 5, 0.043, 2.0, 89)
    for (i in range(32)) {
        v[KS_KVD + 32 + i] = 0.0
        k[2 * KS_KVD + 64 + i] *= PAST_HALF_RANGE
        v[2 * KS_KVD + i] *= PAST_HALF_RANGE
    }
    k[5] = -9.25   // a negative block maximum: the quant reads -127
    return <- (k <- k, v <- v)
}

//! a block-codec store cell's rows: each side's staged rows, a token block a row, and the mirror block each row lands at
struct StoreRows {
    k, v : array<float>
    toks : array<TokMeta>
    blocks : array<int>
}

//! the store cells' three rows of `kvd` (whole blocks of `kv`) staged as `st`: the token stamp's at their token blocks'
//! positions over two regions, the window stamp's from `pos0`
def store_rows(kv : KVDtype; kvd : int; var st : tuple<k : array<float>; v : array<float>>; window : bool; pos0 : int) : StoreRows {
    let row_blocks = kvd / 32
    var toks : array<TokMeta>
    toks |> resize(KS_ROWS)
    toks[0].pos = 5u
    toks[1].pos = 2u
    toks[1].mirbase = uint(KS_POS_PER_REGION * row_blocks)
    toks[2].pos = 9u
    var blocks <- [for (r in range(KS_ROWS)); layer_base(kv) + (window ? (pos0 + r) * row_blocks : int(toks[r].mirbase) + int(toks[r].pos) * row_blocks)]
    return <- StoreRows(k <- st.k, v <- st.v, toks <- toks, blocks <- blocks)
}

let NV4_KS_KVD = 128   //! the nvfp4 store cell's row: two 64-element groups

//! the nvfp4 store cell's staged rows: each sub-block's largest magnitude on another element; V's row-1 second sub-block
//! zero; K's row-2 last sub-block past the scale range; K's first sub-block under a negative maximum
def nv4_ks_staged() : tuple<k : array<float>; v : array<float>> {
    var k <- row_fill(KS_ROWS * NV4_KS_KVD, 37, 11, 0.071, 3.3)
    var v <- row_fill(KS_ROWS * NV4_KS_KVD, 29, 5, 0.043, 2.0, 89)
    for (i in range(16)) {
        v[NV4_KS_KVD + 16 + i] = 0.0
        k[2 * NV4_KS_KVD + 112 + i] *= PAST_HALF_RANGE
    }
    k[5] = -9.25
    return <- (k <- k, v <- v)
}

//! the bytes of `want`'s rows - `row_bytes` from each of `blocks` - that are the mirror's fill byte
def private fill_bytes_stored(want : array<uint8>; blocks : array<int>; row_bytes : int) : int {
    var n = 0
    for (b in blocks) {
        for (i in range(row_bytes)) {
            n += want[b * block_bytes(KVDtype.nvfp4) + i] == MIRROR_FILL_BYTE ? 1 : 0
        }
    }
    return n
}

//! an nvfp4 store cell's compares on either home: the mirror bytes `got_k` / `got_v` the CPU cache's codec over `sr`'s rows,
//! every other byte at its fill; a sub-block past the scale range at 0x7E, an all-zero one at the scale floor, a negative maximum
def nv4_store_checks(t : T?; tag : string; sr : StoreRows; mir_bytes : int; got_k, got_v : array<uint8>) {
    let kv = KVDtype.nvfp4
    var want_k <- codec_want(kv, sr.k, sr.blocks, mir_bytes, NV4_KS_KVD)
    var want_v <- codec_want(kv, sr.v, sr.blocks, mir_bytes, NV4_KS_KVD)
    let row_bytes = int(kv_row_bytes(kv, int64(NV4_KS_KVD)))
    t |> equal(fill_bytes_stored(want_k, sr.blocks, row_bytes) + fill_bytes_stored(want_v, sr.blocks, row_bytes), 0,
        "{tag}: no byte the rows store is the fill's, so a byte the stamp skips keeps a value the rows never hold")
    check_exact(t, "{tag}, K vs the CPU cache's bytes", got_k, want_k)
    check_exact(t, "{tag}, V vs the CPU cache's bytes", got_v, want_v)
    let past = sr.blocks[2] * block_bytes(kv) + 36 + 32 + 3   // row 2's second group, its last sub-block's scale byte
    t |> equal(int(got_k[past]), 126, "{tag}: the K sub-block past the scale range saturates its scale byte at 0x7E")
    let zero = sr.blocks[1] * block_bytes(kv)   // row 1's first group
    t |> success(got_v[zero + 32 + 1] == 1u8 && got_v[zero + 8] == 0u8, "{tag}: V's all-zero sub-block stores the scale floor and zero nibbles")
    t |> equal(int(got_k[sr.blocks[0] * block_bytes(kv) + 2]) >> 4, 15, "{tag}: the sub-block's negative maximum is nibble -6")
    delete want_k
    delete want_v
}

//! tq4's sign row, as the CPU chain fills it
def tq4_sign_row() : array<float> {
    var signs : array<float>
    tq4_fill_signs(signs, SIGN_ROW)
    return <- signs
}

//! `n` rows of `stride` floats rotated head by head into tq4's basis, as the CPU chain rotates them
def tq4_rotated(rows_f : array<float>; n, stride, hs : int; signs : array<float>) : array<float> {
    var r := rows_f
    tq4_rotate_batch(r, int64(n), int64(stride), int64(hs), unsafe(addr<float const?>(signs[0])))
    return <- r
}

//! the CPU cache's bytes padded to a word past the last unit, and the rows the CPU dequant reads back: what the device attends over
def codec_mirror_of_stored(kv : KVDtype; stored : array<float>; n, kvd, base_units : int) : tuple<bytes : array<uint8>; deq : array<float>> {
    let unit_bytes = int(kv_unit_bytes(kv))
    let row_bytes = int(kv_row_bytes(kv, int64(kvd)))
    var bytes : array<uint8>
    bytes |> resize(((base_units * unit_bytes + n * row_bytes + 4 + 3) / 4) * 4)
    var deq : array<float>
    deq |> resize(n * kvd)
    var at = unsafe(addr<uint8?>(bytes[base_units * unit_bytes]))
    for (r in range(n)) {
        kv_store_row(at, kv, int64(kvd), int64(r), 0l, int64(kvd), unsafe(addr<float const?>(stored[r * kvd])))
        kv_load_row(at, kv, int64(kvd), int64(r), 0l, int64(kvd), unsafe(addr<float?>(deq[r * kvd])))
    }
    return <- (bytes <- bytes, deq <- deq)
}

//! a mirror's bytes past row `rows` of the layer `base_units` units in at 0xFF, a NaN scale under every codec, which a kernel that
//! saturates to halves decodes to an end of their range: a read of a row the pass does not hold reds the compares
def nan_past_rows(var bytes : array<uint8>; kv : KVDtype; base_units, rows, kvd : int) {
    for (i in range(base_units * int(kv_unit_bytes(kv)) + rows * int(kv_row_bytes(kv, int64(kvd))), length(bytes))) {
        bytes[i] = 0xFFu8
    }
}

//! the query as an nvfp4 decode stamp scores it: through the codec under `product` at whole 64-element heads, else as it arrives
def nv4_query_roundtrip(q : array<float>; hs : int; product : bool) : array<float> {
    var out := q
    return <- out if (!product || hs % 64 != 0)
    let n = long_length(q)
    var bytes : array<uint8>
    bytes |> resize(kv_row_bytes(KVDtype.nvfp4, n) + 4l)
    unsafe {
        kv_store_row(addr(bytes[0]), KVDtype.nvfp4, n, 0l, 0l, n, addr<float const?>(q[0]))
        kv_load_row(addr<uint8 const?>(bytes[0]), KVDtype.nvfp4, n, 0l, 0l, n, addr(out[0]))
    }
    delete bytes
    return <- out
}

//! the stamps and the CPU's `dot_q8q8kv` agree to this quantization of the query, not bit for bit to f32
def q8_query_roundtrip(q : array<float>) : array<float> {
    var out := q
    for (b in range(length(q) / 32)) {
        var amax = 0.0
        for (k in range(32)) {
            amax = max(amax, abs(q[b * 32 + k]))
        }
        let d = amax / 127.0
        let id = d != 0.0 ? 1.0 / d : 0.0
        for (k in range(32)) {
            out[b * 32 + k] = round(q[b * 32 + k] * id) * d
        }
    }
    return <- out
}
