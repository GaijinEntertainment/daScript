options gen2
options persistent_heap
options _dasllama_internal = true
options loop_unroll_cost = 0   // the lab's select stamp below is kernel source: the emitter gets loops as written
options _function_length = 0   // main is one flat ladder: a case's planes, then every arm checked and timed on them

// QSA MASK RACE - a prefill window's rows past the indexer's dense line at Flash-Next's attention shape (24 q heads of 256
// over two K/V heads, the f16 mirror's rows), each attending over its picks: 512 kept blocks of four cells and the unfinished
// block's cells. Arms:
//   gather - the engine's path (`pf_enc_qsa_attend`): a chunk of 256 rows at a time, the select's lists (the engine's
//            `MetalQsaSelect` stamp), the gather's Q pass, the gather stamp (`MetalSqAttnGatherF16`, 8 pieces) and the combine
//   flash  - the engine's one-pass window flash (`MetalAttnFlash`) over the same rows and every key: the floor of a masked form
//   bias   - a chunk at a time: the select's bit masks, a bias plane built off them (`QsaBiasT`'s contract), the flash adding it
//   bits   - every chunk's bit masks, then one flash over every row testing a row's mask bit in its key loop
//   skip   - `bits`, and a 16-key step no row of the flash's 32-row tile picked is not read
// The masked flashes are the engine's flash source (`metal_attn_flash_msl`) patched at three sites (`flash_src`), the helpers
// they call in qsa_mask_race.metal. The bit masks come off `MetalQsaPickT` with LIST off, stamped here. The `p_*` arms time a
// part alone. Every answering arm is held to a host oracle (double accumulation over each sampled row's picked cells) and the
// masked arms to `gather` over every row; NaN rows ride ahead of and behind the rows, NaN keys past the deepest.
// A timed figure is one command buffer of the whole arm, the arms interleaved a round, BURN rounds dropped then ROUNDS timed:
// the median and the cv (a cv past 3% voids the figure).
//
//   bin/daslang -jit modules/dasLLAMA/harness/qsa_mask_race.das -- [check] [case=<name,..>] [picks=uniform|recent|both]
//                                                                  [arms=<name,..>] [rounds=N] [unguarded]

require daslib/cmp
require daslib/fio
require daslib/strings_boost
require math
require daslib/math_bits
require daslib/typemacro_boost
require metal/msl_shader
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_common
require dasllama/dasllama_math
require dasllama/dasllama_gpu_math
require dasllama/dasllama_gpu_kernels_common
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_rail
require dasllama/dasllama_metal_lens
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_metal_prefill
require _race_fixture
require _metal_race_fixture
require ../../../utils/serverbench/_row_stats.das

let HS = 256
let NH = 24
let KVH = 2
let KVD = KVH * HS
let QD = NH * HS
let KV_MUL = NH / KVH
let RATIO = 4
let KEEP = 512
let TOPK = KEEP * RATIO
let CHUNK = 256      //! `PF_QSA_CHUNK_ROWS`: the score plane's 16 MiB holds more rows at every case's depth
let PIECES = 8l      //! `metal_qsa_gather_pieces(qsa_dense_rows, PF_QSA_PIECES = 8)`
let LEAD = 3         //! NaN rows ahead of and behind the rows in the queries and the outputs
let KV_PAD = 64      //! NaN keys past the deepest
let ORACLE_ROWS = 12
let HELD_REL = 0.02
let BURN = 2

var g_lab_pso_mask : MetalComputePipeline?   //! the stamp's builder global; the race dispatches its pipeline by hand

//! The select's bit masks: `MetalQsaPickT` with LIST off, a threadgroup of 1024 a row as the engine's list stamp
[metal_dispatch(name = "enc_lab_qsa_mask", pso = "g_lab_pso_mask", tgmem = "lab_qsa_mask_msl_tgmem", tg = 1024, grid = "nrows",
    params = "nrows : int64")]
class LabQsaMask : MetalQsaPickT {
    override WG = 1024u
    override LIST = false

    [metal_kernel(name = "lab_qsa_mask_msl")]
    def lab_qsa_mask {
        qsa_pick_body()
    }
}

struct Case {
    name : string
    p0 : int     //! the first row's position
    rows : int
}

def private cases() : array<Case> {
    return <- [Case(name = "c4k", p0 = 2051, rows = 1815), Case(name = "c8k", p0 = 4096, rows = 4096),
               Case(name = "c12k", p0 = 8192, rows = 4096), Case(name = "c16k", p0 = 12288, rows = 4096),
               Case(name = "c20k", p0 = 16384, rows = 4096), Case(name = "c34k", p0 = 30000, rows = 4096)]
}

let ARMS <- ["gather", "flash", "bias", "bits", "skip", "p_sel_list", "p_sel_bits", "p_bias_build", "p_gather_att", "p_flash_bias",
             "p_flash_bits", "p_flash_skip"]

struct Pipes {
    sel : MetalComputePipeline?
    mask : MetalComputePipeline?
    gq : MetalComputePipeline?
    gat : MetalComputePipeline?
    comb : MetalComputePipeline?
    flash : MetalComputePipeline?
    fbias : MetalComputePipeline?
    fbits : MetalComputePipeline?
    fskip : MetalComputePipeline?
    bbuild : MetalComputePipeline?
}

//! a case's planes on the device and the host copies the oracle reads
struct Planes {
    c : Case
    nk : int
    cap : int
    mw : int
    lw : int
    nch : int
    qf : array<float>
    kh : array<float16>
    vh : array<float16>
    bq : MetalBuffer?
    bqh : MetalBuffer?
    bk : MetalBuffer?
    bv : MetalBuffer?
    bsc : MetalBuffer?
    lists : array<MetalBuffer?>
    bmask : MetalBuffer?
    bbias : MetalBuffer?
    gqt : MetalBuffer?
    gpart : MetalBuffer?
    brt : MetalBuffer?
    bref : MetalBuffer?
    bo : MetalBuffer?
    bsink : MetalBuffer?
}

struct LabMask {
    mw : uint
    kvlen : uint
    ratio : uint
    qoff : uint
}

struct LabBias {
    rows : uint
    kvlen : uint
    ratio : uint
    pos0 : uint
    mw : uint
    mrow0 : uint
}

def private nan_f() : float => uint_bits_to_float(0x7FC00000u)

//! `src` with `from` replaced by `to`, which must occur exactly once; `ok` false otherwise
def private patch_once(src, from, to : string; var ok : bool&) : string {
    let at = find(src, from)
    if (at < 0 || find(src, from, at + 1) >= 0) {
        print("flash_src: the patch site is not unique or missing: {from}\n")
        ok = false
        return src
    }
    return slice(src, 0, at) + to + slice(src, at + length(from))
}

//! The masked flash of `form` ("bias", "bits", "skip"): the engine's flash source with the lab's helpers after its AttnArgs
//! struct, three more bindings, the mask caches ahead of the key loop, and the key test patched - `bias` adds the row's bias
//! to a key's score, `bits` drops a key whose block the row sees whole and its mask does not keep (a lane's four keys
//! tested off one cached word a step), `skip` also starts each step at the next one some row of the tile keeps. Every other
//! line is the engine's.
def private flash_src(form, lab : string; var ok : bool&) : string {
    var s = metal_attn_flash_msl
    s = patch_once(s, "uint rows8_kq(uint lane);", "#define LAB_FLASH 1\n{lab}\nuint rows8_kq(uint lane);", ok)
    s = patch_once(s, "kernel void metal_attn_flash(", "kernel void lab_flash(", ok)
    s = patch_once(s, "constant AttnFlashArgs& ka [[buffer(4)]],",
        "constant AttnFlashArgs& ka [[buffer(4)]],\n        device const uint* qmask [[buffer(5)]],\n        device const float* qbias [[buffer(6)]],\n        constant LabMask& lm [[buffer(7)]],", ok)
    s = patch_once(s, "uint nb = walk_begin;",
        "uint nb = walk_begin;\n    uint lab_cw[2] = \{0u, 0u\};\n    uint lab_cwi[2] = \{0xffffffffu, 0xffffffffu\};\n    uint lab_tw = 0u;\n    uint lab_twi = 0xffffffffu;", ok)
    let test = "if (((((key > lim[i]) || (key < nb)) || (key < jlo[i])) || (key >= walk_end))) \{"
    if (form == "bias") {
        s = patch_once(s, test, "val += lab_bias(qbias, lm, lim[i], key);\n                {test}", ok)
    } else {
        s = patch_once(s, "float m = -1e+30f;", "float m = -1e+30f;\n            uint lab_keep = lab_lane_keep(qmask, lm, lim[i], kb + kc, lab_cw[i], lab_cwi[i]);", ok)
        s = patch_once(s, test, "if (((((key > lim[i]) || (key < nb)) || (key < jlo[i])) || (key >= walk_end)) || ((lab_keep >> uint(j)) & 1u) == 0u) \{", ok)
    }
    if (form == "skip") {
        let kb = "uint kb = ((((nb + 16u) <= walk_end) || ((ka.ring > 0u) && (walk_end > ka.ring))) ? nb : (walk_end - 16u));"
        s = patch_once(s, kb, "nb = lab_next(qmask, lm, tile0, ka.qrows, nb, walk_end - 1u, lane, lab_tw, lab_twi);\n        if (nb >= walk_end) \{\n            break;\n        \}\n        {kb}", ok)
    }
    return s
}

def private release_planes(var p : Planes) {
    for (b in [p.bq, p.bqh, p.bk, p.bv, p.bsc, p.bmask, p.bbias, p.gqt, p.gpart, p.brt, p.bref, p.bo, p.bsink]) {
        metal_release(b)
    }
    for (b in p.lists) {
        metal_release(b)
    }
    p.lists |> clear()
}

//! the scores of row `r` (position `pos`) into `sc`: u on [0, 1) a seen block, and under `recent` 1 more for the most recent
//! quarter of the seen blocks, so the picks fill that quarter first
def private fill_scores(var sc : float?; cap, r, pos : int; recent : bool) {
    let seen = (pos + 1) / RATIO
    let lo = seen - seen / 4
    var st = uint(r) * 2654435761u + 977u
    unsafe {
        for (b in range(cap)) {
            if (b < seen) {
                st = st * 1664525u + 1013904223u
                sc[r * cap + b] = float(st >> 8u) / 16777216.0 + (recent && b >= lo ? 1.0 : 0.0)
            } else {
                sc[r * cap + b] = -1.0
            }
        }
    }
}

def private poison_buf(buf : MetalBuffer?; count : int) {
    unsafe {
        var ph = reinterpret<uint?>(metal_buffer_contents(buf))
        for (i in range(count)) {
            ph[i] = 0x7FC00000u
        }
    }
}

def private make_planes(dev : MetalDevice?; c : Case; recent : bool) : Planes {
    var p = Planes(c = c)
    p.nk = c.p0 + c.rows
    p.cap = (p.nk / RATIO + 32) / 32 * 32                 //! `qsa_score_cap` of the segment's keys
    p.mw = p.cap / 32
    p.lw = (TOPK / RATIO + 2 + 15) / 16 * 16               //! `qsa_list_words`
    p.nch = (c.rows + CHUNK - 1) / CHUNK
    let scale = 1.0 / sqrt(float(HS))
    p.qf <- race_fill(c.rows * QD, 1, 16.0, 0.0, 3u)
    p.kh <- half_of(race_fill(p.nk * KVD, 2, 1.0, 0.0, 7u))
    p.vh <- half_of(race_fill(p.nk * KVD, 3, 1.0, 0.0, 11u))
    let qrows = c.rows + 2 * LEAD
    p.bq = metal_buffer_from(dev, uint64(qrows) * uint64(QD) * 4ul, null)
    p.bqh = metal_buffer_from(dev, uint64(qrows) * uint64(QD) * 2ul, null)
    unsafe {
        var pq = reinterpret<float?>(metal_buffer_contents(p.bq))
        var ph = reinterpret<float16?>(metal_buffer_contents(p.bqh))
        for (i in range(qrows * QD)) {
            let r = i / QD - LEAD
            let v = r >= 0 && r < c.rows ? p.qf[r * QD + i % QD] : nan_f()
            pq[i] = v
            ph[i] = float16(v * scale)   //! the flash's twin: the halves under the softmax scale
        }
    }
    p.bk = metal_buffer_from(dev, uint64(p.nk + KV_PAD) * uint64(KVD) * 2ul, null)
    p.bv = metal_buffer_from(dev, uint64(p.nk + KV_PAD) * uint64(KVD) * 2ul, null)
    unsafe {
        var pk = reinterpret<float16?>(metal_buffer_contents(p.bk))
        var pv = reinterpret<float16?>(metal_buffer_contents(p.bv))
        memcpy(pk, addr(p.kh[0]), int64(p.nk * KVD) * 2l)
        memcpy(pv, addr(p.vh[0]), int64(p.nk * KVD) * 2l)
        for (i in range(p.nk * KVD, (p.nk + KV_PAD) * KVD)) {
            pk[i] = float16(nan_f())
            pv[i] = float16(nan_f())
        }
    }
    p.bsc = metal_buffer_from(dev, uint64(c.rows) * uint64(p.cap) * 4ul, null)
    var sc = unsafe(reinterpret<float?>(metal_buffer_contents(p.bsc)))
    for (r in range(c.rows)) {
        fill_scores(sc, p.cap, r, c.p0 + r, recent)
    }
    p.lists <- [for (_ in range(p.nch)); metal_buffer_from(dev, uint64(CHUNK * p.lw) * 4ul, null)]
    p.bmask = metal_buffer_from(dev, uint64(c.rows * p.mw) * 4ul, null)
    p.bbias = metal_buffer_from(dev, uint64(CHUNK) * uint64(p.nk) * 4ul, null)
    p.gqt = metal_buffer_from(dev, uint64(attn_gather_q_halves(int64(CHUNK), int64(KVH), int64(HS))) * 2ul, null)
    p.gpart = metal_buffer_from(dev, uint64(attn_d_part_floats(int64(CHUNK), int64(NH), int64(HS), PIECES)) * 4ul, null)
    p.brt = route_table_buffer(dev, [for (r in range(c.rows)); RouteAt(cnt = int64(c.p0 + r + 1))])
    p.bref = metal_buffer_from(dev, uint64(qrows) * uint64(QD) * 4ul, null)
    p.bo = metal_buffer_from(dev, uint64(qrows) * uint64(QD) * 4ul, null)
    var ones <- [for (_ in range(NH * 2)); 1.0]
    p.bsink = metal_buffer_from(dev, uint64(NH * 2 * 4), unsafe(addr<void?>(ones[0])))
    delete ones
    return <- p
}

//! the select over chunk `ch`'s rows: the lists (the engine's stamp, a chunk's list plane from row 0) or the bit masks (the
//! window's mask plane at the chunk's rows)
def private enc_select(enc : MetalComputeEncoder?; pp : Pipes; p : Planes; ch : int; list : bool) {
    let r0 = ch * CHUNK
    let n = min(CHUNK, p.c.rows - r0)
    var pa = GkQsaArgs(ratio = uint(RATIO), keep = uint(KEEP), rows = uint(n), pos0 = uint(p.c.p0 + r0), cap = uint(p.cap),
        lw = uint(p.lw), row0 = list ? 0u : uint(r0))
    metal_set_pipeline(enc, list ? pp.sel : pp.mask)
    metal_set_buffer(enc, p.bsc, uint64(r0) * uint64(p.cap) * 4ul, 0)
    metal_set_buffer(enc, list ? p.lists[ch] : p.bmask, 0ul, 2)
    metal_set_bytes(enc, unsafe(addr<void?>(pa)), uint64(typeinfo sizeof(pa)), 3)
    metal_set_threadgroup_memory_length(enc, (list ? metal_qsa_select_msl_tgmem : lab_qsa_mask_msl_tgmem), 0)
    metal_dispatch_threadgroups(enc, uint3(uint(n), 1u, 1u), uint3(1024u, 1u, 1u))
}

//! the gather's Q pass, the gather and the combine over chunk `ch`'s lists into `bout`, as `pf_enc_qsa_attend` encodes them
def private enc_gather(enc : MetalComputeEncoder?; pp : Pipes; p : Planes; ch : int; bout : MetalBuffer?) {
    let r0 = ch * CHUNK
    let n = int64(min(CHUNK, p.c.rows - r0))
    var ga = SqAttnTileArgs(lay = 0u, layr = 0ul, kstride = uint(KVD), nheads = uint(NH), kv_mul = uint(KV_MUL), hs = uint(HS),
        scale = 1.0 / sqrt(float(HS)), qstride = uint(QD), qhs = 0u, gated = 0u, np = uint(PIECES), lw = uint(p.lw), ratio = uint(RATIO))
    var cka = SqAttnCombDArgs(nchmax = uint(PIECES), nheads = uint(NH * 2), hs = uint(HS / 2), hass = 0u, hdiv = 2u)
    let xoff = uint64(LEAD + r0) * uint64(QD) * 4ul
    let rtoff = uint64(r0) * ROUTE_ROW_BYTES
    enc_attn_gather_q_c_pso(enc, pp.gq, p.bq, xoff, p.gqt, ga, int64(NH), n)
    enc_attn_gather16_c_pso(enc, pp.gat, p.bk, p.bv, p.bq, p.gpart, p.brt, rtoff, ga, p.gqt, p.lists[ch], PIECES, int64(KVH), n)
    enc_attncombd_c_pso(enc, pp.comb, p.gpart, bout, xoff, p.brt, rtoff, cka, p.bsink, int64(NH * 2), n)
}

//! the bias plane of chunk `ch`'s rows off their masks, `kvlen` keys a row: the chunk's last row's keys
def private enc_bias_build(enc : MetalComputeEncoder?; pp : Pipes; p : Planes; ch : int) {
    let r0 = ch * CHUNK
    let n = min(CHUNK, p.c.rows - r0)
    let kvlen = p.c.p0 + r0 + n
    var lb = LabBias(rows = uint(n), kvlen = uint(kvlen), ratio = uint(RATIO), pos0 = uint(p.c.p0 + r0), mw = uint(p.mw), mrow0 = uint(r0))
    metal_set_pipeline(enc, pp.bbuild)
    metal_set_buffer(enc, p.bmask, 0ul, 0)
    metal_set_buffer(enc, p.bbias, 0ul, 1)
    metal_set_bytes(enc, unsafe(addr<void?>(lb)), uint64(typeinfo sizeof(lb)), 2)
    metal_dispatch_threadgroups(enc, uint3(uint((int64(n) * int64(kvlen) + 255l) / 256l), 1u, 1u), uint3(256u, 1u, 1u))
}

//! a flash over rows `[r0, r0 + n)`: the engine's (`pso` = pp.flash) or a masked one, the masks from row r0, the bias plane
//! (`kvlen` keys a row) the chunk's
def private enc_flash(enc : MetalComputeEncoder?; pso : MetalComputePipeline?; p : Planes; r0, n, kvlen : int; masked : bool; bout : MetalBuffer?) {
    var ka = attn_flash_whole_args(AttnArgs(qd = uint(QD), kv_dim = uint(KVD), head_size = uint(HS), kv_mul = uint(KV_MUL),
        npos = uint(p.c.p0 + r0 + n), np32 = uint((p.c.p0 + r0 + n + 63) / 64 * 64), scale = 1.0, qoff = uint(p.c.p0 + r0), qrows = uint(n)))
    metal_set_pipeline(enc, pso)
    metal_set_buffer(enc, p.bqh, uint64(LEAD + r0) * uint64(QD) * 2ul, 0)
    metal_set_buffer(enc, p.bk, 0ul, 1)
    metal_set_buffer(enc, p.bv, 0ul, 2)
    metal_set_buffer(enc, bout, uint64(LEAD + r0) * uint64(QD) * 4ul, 3)
    metal_set_bytes(enc, unsafe(addr<void?>(ka)), uint64(typeinfo sizeof(ka)), 4)
    if (masked) {
        var lm = LabMask(mw = uint(p.mw), kvlen = uint(kvlen), ratio = uint(RATIO), qoff = uint(p.c.p0 + r0))
        metal_set_buffer(enc, p.bmask, uint64(r0) * uint64(p.mw) * 4ul, 5)
        metal_set_buffer(enc, p.bbias, 0ul, 6)
        metal_set_bytes(enc, unsafe(addr<void?>(lm)), uint64(typeinfo sizeof(lm)), 7)
    }
    metal_set_threadgroup_memory_length(enc, metal_attn_flash_msl_tgmem, 0)
    metal_dispatch_threadgroups(enc, uint3(uint((n + 31) / 32), uint(NH), 1u), uint3(128u, 1u, 1u))
}

//! arm `name` encoded whole over the case's rows into `bout`
def private enc_arm(enc : MetalComputeEncoder?; pp : Pipes; p : Planes; name : string; bout : MetalBuffer?) {
    let rows = p.c.rows
    for (ch in range(p.nch)) {
        let r0 = ch * CHUNK
        let n = min(CHUNK, rows - r0)
        if (name == "gather") {
            enc_select(enc, pp, p, ch, true)
            enc_gather(enc, pp, p, ch, bout)
        } elif (name == "bias") {
            enc_select(enc, pp, p, ch, false)
            enc_bias_build(enc, pp, p, ch)
            enc_flash(enc, pp.fbias, p, r0, n, p.c.p0 + r0 + n, true, bout)
        } elif (name == "bits" || name == "skip" || name == "p_sel_bits") {
            enc_select(enc, pp, p, ch, false)
        } elif (name == "p_sel_list") {
            enc_select(enc, pp, p, ch, true)
        } elif (name == "p_bias_build") {
            enc_bias_build(enc, pp, p, ch)
        } elif (name == "p_gather_att") {
            enc_gather(enc, pp, p, ch, bout)
        } elif (name == "p_flash_bias") {
            enc_flash(enc, pp.fbias, p, r0, n, p.c.p0 + r0 + n, true, bout)
        }
    }
    if (name == "flash") {
        enc_flash(enc, pp.flash, p, 0, rows, 0, false, bout)
    } elif (name == "bits" || name == "p_flash_bits") {
        enc_flash(enc, pp.fbits, p, 0, rows, 0, true, bout)
    } elif (name == "skip" || name == "p_flash_skip") {
        enc_flash(enc, pp.fskip, p, 0, rows, 0, true, bout)
    }
}

//! row `r`'s attention over its picked cells, every head, in double: the list's kept blocks whole, its unfinished block's
//! cells up to the row
def private oracle_row(p : Planes; r : int; lst : array<uint>) : array<float> {
    let pos = p.c.p0 + r
    let seen = (pos + 1) / RATIO
    var cells : array<int>
    cells |> reserve(TOPK + RATIO)
    let cnt = int(lst[0])
    for (i in range(cnt)) {
        let b = int(lst[1 + i])
        let last = b < seen ? b * RATIO + RATIO - 1 : pos
        for (cl in range(b * RATIO, last + 1)) {
            cells |> push(cl)
        }
    }
    var out : array<float>
    out |> resize(QD)
    var s : array<double>
    s |> resize(length(cells))
    let scale = 1.0lf / sqrt(double(HS))
    for (h in range(NH)) {
        let kvo = (h / KV_MUL) * HS
        var m = -1.0e300lf
        for (j, cl in range(length(cells)), cells) {
            var acc = 0.0lf
            let kr = cl * KVD + kvo
            for (d in range(HS)) {
                acc += double(p.qf[r * QD + h * HS + d]) * double(float(p.kh[kr + d]))
            }
            s[j] = acc * scale
            m = max(m, s[j])
        }
        var tot = 0.0lf
        for (j in range(length(cells))) {
            s[j] = exp(s[j] - m)
            tot += s[j]
        }
        for (d in range(HS)) {
            var o = 0.0lf
            for (j, cl in range(length(cells)), cells) {
                o += s[j] * double(float(p.vh[cl * KVD + kvo + d]))
            }
            out[h * HS + d] = float(o / tot)
        }
    }
    delete s
    delete cells
    return <- out
}

//! row `r`'s list off the device
def private list_of(p : Planes; r : int) : array<uint> {
    var out : array<uint>
    out |> resize(p.lw)
    unsafe {
        memcpy(addr(out[0]), reinterpret<uint?>(metal_buffer_contents(p.lists[r / CHUNK])) + (r % CHUNK) * p.lw, int64(p.lw) * 4l)
    }
    return <- out
}

//! row `r`'s outputs from `buf`
def private row_of(buf : MetalBuffer?; r : int) : array<float> {
    var out : array<float>
    out |> resize(QD)
    unsafe {
        memcpy(addr(out[0]), reinterpret<float?>(metal_buffer_contents(buf)) + (LEAD + r) * QD, int64(QD) * 4l)
    }
    return <- out
}

//! the host's top-`KEEP` blocks of row `r`'s seen scores, ascending
def private host_picks(p : Planes; r : int) : array<int> {
    let seen = (p.c.p0 + r + 1) / RATIO
    var idx <- [for (b in range(seen)); b]
    unsafe {
        let sc = reinterpret<float?>(metal_buffer_contents(p.bsc)) + r * p.cap
        sort(idx) <| cmp_by(-sc[_])
    }
    idx |> resize(min(KEEP, seen))
    sort(idx)
    return <- idx
}

struct Diff {
    absd : float
    mag : float
    bad : int   //! non-finite elements in the rows, or a sentinel row written
}

//! `buf`'s rows against `ref`'s rows (every row), and the sentinel rows ahead and behind left NaN
def private diff_rows(p : Planes; buf, ref : MetalBuffer?) : Diff {
    var d = Diff()
    let qrows = p.c.rows + 2 * LEAD
    unsafe {
        let pg = reinterpret<float?>(metal_buffer_contents(buf))
        let pr = ref != null ? reinterpret<float?>(metal_buffer_contents(ref)) : pg
        for (i in range(qrows * QD)) {
            let r = i / QD - LEAD
            let g = pg[i]
            if (r < 0 || r >= p.c.rows) {
                d.bad += is_nan(g) ? 0 : 1
            } elif (!is_finite(g)) {
                d.bad++
            } elif (ref != null) {
                d.absd = max(d.absd, abs(g - pr[i]))
                d.mag = max(d.mag, abs(pr[i]))
            }
        }
    }
    return d
}


//! The select checked: the lists against the host's top blocks on the sampled rows `orows`, the masks against the lists on
//! every row; and the share of the flash's steps the skip form passes
def private check_select(p : Planes; orows : array<int>) : bool {
    let c = p.c
    var list_bad = 0
    for (r in orows) {
        var inscope lst <- list_of(p, r)
        var inscope hp <- host_picks(p, r)
        let seen = (c.p0 + r + 1) / RATIO
        let tail = (c.p0 + r + 1) % RATIO != 0
        var bad = int(lst[0]) != length(hp) + (tail ? 1 : 0)
        for (i in range(length(hp))) {
            bad = bad || int(lst[1 + i]) != hp[i]
        }
        bad = bad || (tail && int(lst[1 + length(hp)]) != seen)
        list_bad += bad ? 1 : 0
    }
    var mask_bad = 0
    let pm = unsafe(reinterpret<uint?>(metal_buffer_contents(p.bmask)))
    for (r in range(c.rows)) {
        var inscope lst <- list_of(p, r)
        let seen = (c.p0 + r + 1) / RATIO
        var nset = 0
        var bad = false
        unsafe {
            for (b in range(seen)) {
                nset += ((pm[r * p.mw + b / 32] >> uint(b % 32)) & 1u) != 0u ? 1 : 0
            }
            for (i in range(min(seen, KEEP))) {
                let b = int(lst[1 + i])
                bad = bad || ((pm[r * p.mw + b / 32] >> uint(b % 32)) & 1u) == 0u
            }
            for (w in range(seen / 32 + 1, p.mw)) {
                bad = bad || pm[r * p.mw + w] != 0u
            }
        }
        mask_bad += bad || nset != min(seen, KEEP) ? 1 : 0
    }
    //! the skip form's steps passed: a tile's whole steps under its first row's unfinished block no row of it keeps
    var steps = 0.0lf
    var passed = 0.0lf
    for (tile in range((c.rows + 31) / 32)) {
        let t0 = tile * 32
        let tgl = c.p0 + min(t0 + 31, c.rows - 1)
        let below = (c.p0 + t0 + 1) / RATIO * RATIO
        var nb = 0
        while (nb <= tgl) {
            steps++
            if (nb + 16 <= below && nb + 15 <= tgl) {
                var any = 0u
                for (r in range(t0, min(t0 + 32, c.rows))) {
                    any |= (unsafe(pm[r * p.mw + nb / 128]) >> uint((nb / 4) % 32)) & 15u
                }
                passed += any == 0u ? 1.0lf : 0.0lf
            }
            nb += 16
        }
    }
    print("select: lists vs host top-{KEEP} on {length(orows)} rows: {list_bad} differ; masks vs lists on {c.rows} rows: {mask_bad} differ; the skip passes {passed * 100.0lf / steps:.1f}% of the flash's steps\n")
    return list_bad == 0 && mask_bad == 0
}

//! Every answering arm run once into the NaN-poisoned outputs and held: to the oracle on the sampled rows `orows`, the masked
//! arms to the gather's answer (`p.bref`, already run) on every row, every arm's sentinel rows left NaN. Answers the arms held
def private check_arms(queue : MetalCommandQueue?; pp : Pipes; p : Planes; orows : array<int>) : int {
    var inscope want : array<array<float>>
    want |> reserve(length(orows))
    for (r in orows) {
        var inscope lst <- list_of(p, r)
        want |> emplace(oracle_row(p, r, lst))
    }
    var err = ""
    var held_n = 0
    print("arm\tvs oracle ({length(orows)} rows): absdiff rel\tvs gather (every row): absdiff rel\tbad\n")
    for (name in ["gather", "flash", "bias", "bits", "skip"]) {
        let gather = name == "gather"
        let bout = gather ? p.bref : p.bo
        if (!gather) {
            poison_buf(p.bo, (p.c.rows + 2 * LEAD) * QD)
            with_compute_encoder(queue, err) $(enc) {
                enc_arm(enc, pp, p, name, p.bo)
            }
        }
        var oabs = 0.0
        var omag = 0.0
        for (r, w in orows, want) {
            var inscope got <- row_of(bout, r)
            for (g, x in got, w) {
                oabs = max(oabs, abs(g - x))
                omag = max(omag, abs(x))
            }
        }
        let d = diff_rows(p, bout, gather ? null : p.bref)
        let orel = oabs / max(omag, 1e-30)
        let grel = d.absd / max(d.mag, 1e-30)
        let held_ok = name == "flash" ? d.bad == 0 : (orel <= HELD_REL && grel <= HELD_REL && d.bad == 0)
        print("{name}\t{oabs:.3e} {orel:.3e}\t{d.absd:.3e} {grel:.3e}\t{d.bad}\t{held_ok ? "ok" : "BAD"}{name == "flash" ? " (every key: not the picks' answer)" : ""}\n")
        held_n += held_ok ? 1 : 0
    }
    return held_n
}

//! The arms of `arm_list` timed: one command buffer an arm, the arms interleaved a round, BURN rounds dropped then `rounds`
//! timed; a row an arm, its median, cv and cost per million (row, key) pairs. Answers the arms reported, -1 on a failed buffer
def private time_arms(queue : MetalCommandQueue?; pp : Pipes; p : Planes; arm_list : string; rounds : int; dense_pairs, picked_pairs : double) : int {
    var inscope names <- [for (a in ARMS); a; where arm_wanted(arm_list, a)]
    var inscope per : array<array<float>>
    per |> resize(length(names))
    var failed = false
    for (round in range(BURN + rounds)) {
        for (a, ai in names, range(length(names))) {
            let m = chain_ms(queue, 1) $(enc; _i) {
                enc_arm(enc, pp, p, a, p.bo)
            }
            failed = failed || m < 0.0lf
            if (round >= BURN) {
                per[ai] |> push(float(m))
            }
        }
    }
    if (failed) {
        print("timing: REFUSED: a timed command buffer failed\n")
        return -1
    }
    print("arm\tmedian ms\tcv %\tms / M dense pairs\tms / M picked pairs\n")
    for (a, ai in names, range(length(names))) {
        let s = spread_of(per[ai])
        let md = double(s.median)
        print("{a}\t{s.median:.3f}\t{s.cv:.2f}{s.cv > 3.0 ? " VOID" : ""}\t{md / (dense_pairs / 1e6lf):.4f}\t{md / (picked_pairs / 1e6lf):.4f}\n")
    }
    return length(names)
}

//! Every pipeline the race dispatches: the engine's stamps from their sources, the lab's mask select (its bit write bounded
//! by the row's words unless `unguarded`), the masked flashes and the bias build
def private build_pipes(dev : MetalDevice?; lab : string; unguarded : bool; var err : string&) : Pipes {
    var ok = true
    //! the stamp's bit branch writes a word for every thread (WG x words a row) whatever `cap / 32` is: a row under 32768
    //! blocks overlaps the next rows' words, so the race's masks take the write the row's words bound
    var msl_mask = lab_qsa_mask_msl
    if (!unguarded) {
        msl_mask = patch_once(msl_mask, "picks[((mb + (tid * words)) + w)] = word;",
            "if (((tid * words) + w) < (pa.cap / 32u)) \{ picks[((mb + (tid * words)) + w)] = word; \}", ok)
    }
    var pp = Pipes(
        sel = pso_from_source(dev, metal_qsa_select_msl, metal_qsa_select_msl_entry, metal_qsa_select_msl_fastmath, err),
        mask = pso_from_source(dev, msl_mask, lab_qsa_mask_msl_entry, lab_qsa_mask_msl_fastmath, err),
        gq = pso_from_source(dev, metal_sq_attn_gather_q_msl, metal_sq_attn_gather_q_msl_entry, metal_sq_attn_gather_q_msl_fastmath, err),
        gat = pso_from_source(dev, metal_sq_attn_gather_msl, metal_sq_attn_gather_msl_entry, metal_sq_attn_gather_msl_fastmath, err),
        comb = pso_from_source(dev, metal_sq_attn_comb_d_msl, metal_sq_attn_comb_d_msl_entry, metal_sq_attn_comb_d_msl_fastmath, err),
        flash = pso_from_source(dev, metal_attn_flash_msl, metal_attn_flash_msl_entry, metal_attn_flash_msl_fastmath, err),
        fbias = pso_from_source(dev, flash_src("bias", lab, ok), "lab_flash", metal_attn_flash_msl_fastmath, err),
        fbits = pso_from_source(dev, flash_src("bits", lab, ok), "lab_flash", metal_attn_flash_msl_fastmath, err),
        fskip = pso_from_source(dev, flash_src("skip", lab, ok), "lab_flash", metal_attn_flash_msl_fastmath, err),
        bbuild = pso_from_source(dev, lab, "lab_bias_build", true, err))
    if (!ok) {
        pp.sel = null
    }
    return pp
}

def private pipes_ok(pp : Pipes) : bool => (pp.sel != null && pp.mask != null && pp.gq != null && pp.gat != null && pp.comb != null
    && pp.flash != null && pp.fbias != null && pp.fbits != null && pp.fskip != null && pp.bbuild != null)

struct Args {
    check_only : bool
    case_list : string
    arm_list : string
    picks : string = "both"
    rounds : int = 15
    unguarded : bool
}

def private parse_args() : Args {
    var a = Args()
    for (w in get_command_line_arguments()) {
        if (w == "check") {
            a.check_only = true
        } elif (w == "unguarded") {
            a.unguarded = true
        } elif (starts_with(w, "case=")) {
            a.case_list = slice(w, 5)
        } elif (starts_with(w, "arms=")) {
            a.arm_list = slice(w, 5)
        } elif (starts_with(w, "picks=")) {
            a.picks = slice(w, 6)
        } elif (starts_with(w, "rounds=")) {
            a.rounds = to_int(slice(w, 7))
        }
    }
    return a
}

[export]
def main : int {
    var tally_ = RaceTally()
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let args = parse_args()
        let check_only = args.check_only
        let case_list = args.case_list
        let arm_list = args.arm_list
        let picks = args.picks
        let rounds = args.rounds
        let unguarded = args.unguarded
        var dev = metal_create_system_default_device()
        var queue = metal_new_command_queue(dev)
        var err = ""
        let pp = build_pipes(dev, fread("modules/dasLLAMA/harness/qsa_mask_race.metal"), unguarded, err)
        if (!pipes_ok(pp)) {
            print("qsa_mask_race: REFUSED: a pipeline did not build ({err})\n")
            tally(tally_, -1)
            return race_exit(tally_, "qsa_mask_race")
        }
        var inscope modes <- [for (m in [false, true]); m; where picks == "both" || (picks == "recent") == m]
        for (c in cases()) {
            continue if (!arm_wanted(case_list, c.name))
            for (recent in modes) {
                var p <- make_planes(dev, c, recent)
                var dense_pairs = 0.0lf
                var picked_pairs = 0.0lf
                for (r in range(c.rows)) {
                    let pos = c.p0 + r
                    dense_pairs += double(pos + 1)
                    picked_pairs += double(TOPK + (pos + 1) % RATIO)
                }
                print("\n== {c.name} {recent ? "recent" : "uniform"}: {c.rows} rows at {c.p0}..{c.p0 + c.rows - 1}, cap {p.cap}, {p.nch} chunks, {dense_pairs / 1e6lf:.1f} M dense pairs, {picked_pairs / 1e6lf:.2f} M picked pairs\n")
                //! the reference: the gather's answer, the lists and the masks
                poison_buf(p.bref, (c.rows + 2 * LEAD) * QD)
                with_compute_encoder(queue, err) $(enc) {
                    enc_arm(enc, pp, p, "gather", p.bref)
                    enc_arm(enc, pp, p, "p_sel_bits", p.bref)
                }
                var inscope orows <- [for (i in range(ORACLE_ROWS)); i == 0 ? 0 : i == 1 ? min(CHUNK, c.rows - 1) : i == ORACLE_ROWS - 1 ? c.rows - 1 : (i * 7919 + 13) % c.rows]
                tally(tally_, check_select(p, orows) ? 1 : -1)
                let held_n = check_arms(queue, pp, p, orows)
                tally(tally_, held_n == 5 ? held_n : -1)
                if (!check_only) {
                    tally(tally_, time_arms(queue, pp, p, arm_list, rounds, dense_pairs, picked_pairs))
                }
                release_planes(p)
            }
        }
    } else {
        print("qsa_mask_race: das_metal is not built on this platform\n")
    }
    return race_exit(tally_, "qsa_mask_race")
}
