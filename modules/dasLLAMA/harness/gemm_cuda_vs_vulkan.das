options gen2
options _dasllama_internal = true
options stack = 524288

// The window chain's tiles on both discrete homes of one card, the same planes: the Vulkan class kernel through the hazard
// rail and the CUDA class kernel through its launch rail - the Q8_0 cm2 l and m tiles (the window's batch GEMM) at a
// llama-1B prefill window's shapes (512 rows by the projection and FFN widths; the llama-8B's under `--only ...,8b`), the
// superblock cm2 tiles (the K-quants and the three 4-bit lattices, NVFP4 among them), the int8 MMQ leaves (Q8_0, Q4_K, IQ4_XS,
// Q4_0, IQ4_NL and the four per-32 formats) and the FP4 rung's nv4 leaf at the same shapes, the cm2 flash tile at head 64
// over the same window (32 heads, kv width 512) and the decode
// attention's split and unsplit forms - the time a dispatch and the rate it makes.
// INT8 EXPERT LEAVES: `--only moe8` races the MMQ template's expert leaves against the f16 m tiles at the Flash-Next Coder's
// expert planes, CUDA alone - the same planes and schedule, the int8 arm over the f16 rows requantized; each arm's time and
// rate, and the widest difference of the two outputs.
// ATTRIBUTION SWEEP: `--only moe[,<fmt>]` races the expert tiles instead: the s and m (or e) columns over a schedule of many
// regions, each its own expert plane, at gemma-4-26B-A4B's expert shapes - timing-only on both homes, no output compared,
// the figures attribute the routed block's gap between the homes and never stand as parity.
// Baseline: each MMQ arm against its CPU reference under its leaf's bound (per element, or relative to the region's largest
// magnitude for the min-term leaves). Compare region: 64 sampled outputs, token (s x 7919) % 512
// and row (s x 104729 + 13) % d for s < 64. Every Vulkan and CUDA tile, flash and decode-attention arm is timing-only.
// The arms of a race run in turn, one round of each (a round: one submit of DISPATCHES dispatches); each arm drops 2 warmup
// rounds, and every number is its best round after them, in microseconds a dispatch. A CUDA tile, MMQ or flash arm alternates
// two output planes between consecutive dispatches.
//   DASLLAMA_GPU=1 daslang -jit modules/dasLLAMA/harness/gemm_cuda_vs_vulkan.das

require vulkan
require vulkan/vulkan_boost
require dasllama/dasllama_vulkan_common
require dasllama/dasllama_vulkan_classes
require dasllama/dasllama_cuda_classes
require dasllama/dasllama_gpu_tier
require ../tests/_vk_kq_fixtures.das
require ../tests/_fp4_feed.das   // fp4_feed_rows, fp4_feed_value
require ../tests/_mmq_ref.das   // the MMQ leaves' CPU references, the kernel cells' own
require ../tests/_vkd_oracles.das   // sched_shape / sched_oracle: the ladder schedule the FP4 expert chain reads
require _cuda_probe_fixture
require daslib/strings_boost
require daslib/math_bits   // uint_bits_to_float: the nv4 fixture plane's per-tensor factor word
require math
require dasllama/dasllama_kqformat

let ROUNDS = 10
let WARMUPS = 2
let DISPATCHES = 20
let MMQ_REL_BOUND = 1.0e-3   //! the MMQ kernel cell's bar (`test_cud_q8_mmq`): relative to the larger magnitude, floored at 1
let MIN_TERM_MMQ_REL_BOUND = 2.0e-3   //! the min-term leaves' (Q4_K, Q5_1; `test_cud_k4_mmq`, the f16 tiles' `TILE_BAR`): relative to the compare region's largest magnitude
let ROWS = 512
let FA_HEADS = 32
let FA_HS = 64
let FA_KVD = 512
let FA_QD = FA_HEADS * FA_HS

struct Planes {
    wq : array<uint>
    ws : array<uint>
    sched : array<uint>
    xf : array<uint>
    wgs : int
    rows : int   //! the activation rows the schedule covers (the y plane's height)
    map_off : int   //! the per-workgroup map's word offset in the schedule plane, past its region records
}

def planes(k, d, tc : int) : Planes {
    var p = Planes(rows = ROWS, map_off = 2 * 4)
    q8_plane(d * (k / 32), 1u, 17u, 1u, 991u, p.wq, p.ws)
    p.xf <- ws_plane((ROWS + int(TILE_READ_SLACK)) * k / 2, 3u, 5u)
    var sr <- two_region_sched(ROWS, 0, 0, tc, (d + 127) / 128, 0)
    p.sched <- sr.words
    p.wgs = sr.wgs
    return <- p
}

def tflops(k, d : int; us : double) : double => tflops(ROWS, k, d, us)

def tflops(rows, k, d : int; us : double) : double => 2.0lf * double(rows) * double(k) * double(d) / us / 1.0e6lf

//! why a cm2 stamp's Vulkan arm refuses, "" when it runs; `armed` is the stamp's ensure, which arms the device the mode is
//! read off
def cm2_why(armed : bool) : string {
    return VK_CLASS_REFUSED if (!armed)
    return "no cm2 device" if (g_gpu == null || g_gpu.coopmat_mode != COOPMAT_CM2)
    return ""
}

def cu_why(armed : bool) : string => armed ? "" : CU_CLASS_REFUSED

//! one race of a tile over `p`'s planes: the Vulkan arm unless `vk_why` refuses it, its dispatches over the descriptor set
//! `mk_set` binds and `vk_enc` encodes from, and the CUDA arm unless `cu_why_` refuses it, its launches over the launch set
//! `cu_enc` launches from
def race_tile(p : Planes; d : int; vk_why, cu_why_ : string;
              mk_set : block<(bufs : uint64 const[5]; sizes : int64 const[5]; bits : uint const[5]) : VkDescriptorSet>;
              vk_enc : block<(cmd : VkCommandBuffer; var hz : VkHaz; var set_ : VkDescriptorSet) : void>;
              cu_enc : block<(bufs : uint64 const[5]) : void>) : RaceRow {
    var vbufs : uint64[5]
    var raw : VkCommandBuffer
    if (vk_why == "") {
        vbufs = fixed_array(dev_upload(p.wq), dev_upload(p.ws), dev_upload(p.sched), dev_upload(p.xf), make_device_buf(int64(p.rows) * int64(d) * 4l))
        let sizes = fixed_array(long_length(p.wq) * 4l, long_length(p.ws) * 4l, long_length(p.sched) * 4l, long_length(p.xf) * 4l, int64(p.rows) * int64(d) * 4l)
        var set_ = invoke(mk_set, vbufs, sizes, fixed_array(0u, 0u, 0u, 0u, 1u))
        raw = record_arm() $(cmd : VkCommandBuffer; var hz : VkHaz) {
            for (_i in range(DISPATCHES)) {
                invoke(vk_enc, cmd, hz, set_)
            }
        }
    }
    var cbufs, calt : uint64[5]
    if (cu_why_ == "") {
        let s = g_cud.stream
        cbufs = fixed_array(buf_upload(p.wq, s), buf_upload(p.ws, s), buf_upload(p.sched, s), buf_upload(p.xf, s), buf_fill(p.rows * d, 0.0, s))
        calt = fixed_array(cbufs[0], cbufs[1], cbufs[2], cbufs[3], buf_fill(p.rows * d, 0.0, s))
    }
    let row = race(ROUNDS, WARMUPS, DISPATCHES, vk_why, raw, cu_why_) $(i) {
        invoke(cu_enc, (i & 1) == 0 ? cbufs : calt)
    }
    if (vk_why == "") {
        for (b in vbufs) {
            destroy_device_buf(b)
        }
    }
    if (cu_why_ == "") {
        cuda_mem_free(cbufs)
        cuda_mem_free(calt[4])
    }
    return row
}

//! the Q8_0 tile race at the column `tc` (256: the l tile, 128: the m tile)
def race_q8_tile(p : Planes; k, d, tc : int) : RaceRow {
    let l = tc == 256
    var pc = BatchArgs(n = uint(k), d = uint(d), map_off = uint(p.map_off))
    let wgs = int64(p.wgs)
    let vk_why = cm2_why(l ? dasllama_vulkan_classes::ensure_q8_batch_cm2l_cls() : dasllama_vulkan_classes::ensure_q8_batch_cm2m_cls())
    let cuw = cu_why(l ? dasllama_cuda_classes::ensure_q8_batch_cm2l_cls() : dasllama_cuda_classes::ensure_q8_batch_cm2m_cls())
    return race_tile(p, d, vk_why, cuw,
        $(bufs; sizes; bits) { return l ? set_q8_batch_cm2l_cls(bufs, sizes, bits) : set_q8_batch_cm2m_cls(bufs, sizes, bits); },
        $(cmd : VkCommandBuffer; var hz : VkHaz; var set_ : VkDescriptorSet) {
            if (l) {
                dasllama_vulkan_classes::enc_q8_batch_cm2l_cls(cmd, hz, set_, pc, wgs)
            } else {
                dasllama_vulkan_classes::enc_q8_batch_cm2m_cls(cmd, hz, set_, pc, wgs)
            }
        },
        $(bufs) {
            if (l) {
                dasllama_cuda_classes::enc_q8_batch_cm2l_cls(g_cud.stream, bufs, pc, wgs)
            } else {
                dasllama_cuda_classes::enc_q8_batch_cm2m_cls(g_cud.stream, bufs, pc, wgs)
            }
        })
}

//! a K-quant plane pair of `d` rows of `k` elements in the device layout, hashed, with the f16 activation panel and the schedule
def kq_tile_planes(fmt, k, d, tc : int) : Planes {
    var p = Planes(rows = ROWS, map_off = 2 * 4)
    let nsb = k / 256
    p.wq <- kq_dev_wq_plane(fmt, d * nsb, 1u, uint(fmt) * 77777u)
    p.ws <- kq_ws_plane(fmt, kq_ws_words(fmt, d * nsb), 1u, uint(fmt) * 13u)
    p.xf <- ws_plane((ROWS + int(TILE_READ_SLACK)) * k / 2, 3u, 5u)
    var sr <- two_region_sched(ROWS, 0, 0, tc, (d + 127) / 128, 0)
    p.sched <- sr.words
    p.wgs = sr.wgs
    return <- p
}

//! a per-32 plane pair of `d` rows of `k` elements (the format's quant words a block, a scale word a block or a half of one), hashed,
//! with the f16 activation panel and the column's schedule
def b32_tile_planes(fmt, k, d, tc : int) : Planes {
    var p = Planes(rows = ROWS, map_off = 2 * 4)
    let nb = k / 32
    let f = kq_fmt_of_slot(fmt)
    p.wq <- hashed_words(d * nb * int(kq_qsb(f) / 4l), 1u, uint(fmt) * 77777u)
    p.ws <- ws_plane((d * nb * int(kq_ssb(f)) + 3) / 4, 1u, uint(fmt) * 13u)
    p.xf <- ws_plane((ROWS + int(TILE_READ_SLACK)) * k / 2, 3u, 5u)
    var sr <- two_region_sched(ROWS, 0, 0, tc, (d + 127) / 128, 0)
    p.sched <- sr.words
    p.wgs = sr.wgs
    return <- p
}

//! `nreg` regions of `rows_per` rows, region r over its own weight block r x `wblk_stride` and its own rows, in one map:
//! the expert schedule's shape - every piece its own expert plane
def moe_sched(nreg, rows_per, wblk_stride, ttile, wtiles : int) : tuple<words : array<uint>; wgs : int> {
    let wgs = int(sched_region_wgs(int64(rows_per), int64(ttile), int64(wtiles))) * nreg
    var words : array<uint>
    words |> resize(4 * nreg + wgs)
    var inscope blks <- [for (r in range(nreg)); int64(r * wblk_stride)]
    var inscope row0s <- [for (r in range(nreg)); int64(r * rows_per)]
    var inscope cnts <- [for (_r in range(nreg)); int64(rows_per)]
    let wrote = sched_regions(unsafe(addr(words[0])), blks, row0s, cnts, int64(ttile), int64(wtiles))
    assert(wrote == int64(wgs), "the expert schedule's map is sized by its own rule")
    return <- (words <- words, wgs = wgs)
}

//! `nreg` expert planes of `d` rows of `k` elements in a format's device layout (superblock or per-32), one hashed plane pair,
//! the activation panel over every region's rows and the schedule at the column `ttile`
def moe_planes(fmt, k, d, nreg, rows_per, ttile : int) : Planes {
    var p = Planes(rows = nreg * rows_per, map_off = 4 * nreg)
    let f = kq_fmt_of_slot(fmt)
    let sb = kq_sb(fmt)
    let nb = k / (sb ? 256 : 32)
    let blocks = d * nb
    if (sb) {
        p.wq <- kq_dev_wq_plane(fmt, nreg * blocks, 1u, uint(fmt) * 77777u)
        p.ws <- kq_ws_plane(fmt, kq_ws_words(fmt, nreg * blocks), 1u, uint(fmt) * 13u)
    } else {
        p.wq <- hashed_words(nreg * blocks * int(kq_qsb(f) / 4l), 1u, uint(fmt) * 77777u)
        p.ws <- ws_plane((int(kq_sbytes(f, int64(nreg * blocks))) + 3) / 4, 1u, uint(fmt) * 13u)
    }
    p.xf <- ws_plane((p.rows + int(TILE_READ_SLACK)) * k / 2, 3u, 5u)
    var sr <- moe_sched(nreg, rows_per, blocks, ttile, (d + 127) / 128)
    p.sched <- sr.words
    p.wgs = sr.wgs
    return <- p
}

//! one int8 expert leaf against its format's f16 m tile (CUDA alone), the same planes and the same schedule of `nreg` buckets of
//! `rows_per` rows, a bucket an expert plane: each arm's time and rate, and the widest difference of the two outputs over
//! every bucket as a share of the f16 output's largest magnitude (the int8 feed is the f16 rows requantized, so the two agree
//! to the requant's error and no closer), the int8 arm's largest relative error against the dense leaves' CPU reference over a
//! sample a bucket
def moe8_report(fmt, k, d, nreg, rows_per : int) : int {
    let name = "{kq_fmt_of_slot(fmt)}"
    let cuw = cu_why(cud_cm2_ensure(fmt, CUD_CM2_TC_M))
    if (cuw != "" || !cud_mmq_moe_ensure(fmt)) {
        let why = cuw != "" ? cuw : CU_CLASS_REFUSED
        print("{name} moe8 k {k} d {d} cuda refused: {why}\n")
        return 0
    }
    var inscope p <- moe_planes(fmt, k, d, nreg, rows_per, 128)
    let iq3_row = fmt == int(KqFmt.iq3s4) || fmt == int(KqFmt.iq3xxs)
    let by_rows = iq3_row || fmt == int(KqFmt.iq2s)   // no integer reference: the engine's dequant of the device row
    if (iq3_row) {   // an iq3 scale row's word 0 is d alone: the dequant reads its high half as scale bits, the kernels do not
        for (sb in range(length(p.ws) / 2)) {
            p.ws[sb * 2] &= 0xFFFFu
        }
    }
    var inscope m <- mmq_planes(p, k, p.rows + int(TILE_READ_SLACK))
    let cs = g_cud.stream
    let ny = p.rows * d
    var fb = fixed_array(buf_upload(p.wq, cs), buf_upload(p.ws, cs), buf_upload(p.sched, cs), buf_upload(p.xf, cs), buf_fill(ny, 0.0, cs))
    let fb_alt = fixed_array(fb[0], fb[1], fb[2], fb[3], buf_fill(ny, 0.0, cs))
    var inscope ident <- [for (b in range(p.rows + int(TILE_READ_SLACK))); uint(b)]   // the probe's rows stand in bucket order: a mapped leaf reads them through the identity
    var ib = fixed_array(fb[0], fb[1], buf_upload(m.xq, cs), buf_upload(m.xs, cs), buf_fill(ny, 0.0, cs), fb[2], buf_upload(ident, cs))
    let ib_alt = fixed_array(ib[0], ib[1], ib[2], ib[3], buf_fill(ny, 0.0, cs), ib[5], ib[6])
    var pcf = BatchArgs(n = uint(k), d = uint(d), map_off = uint(p.map_off))
    var pci = MmqArgs(n = uint(k), d = uint(d), map_off = uint(p.map_off))
    let wgs = int64(p.wgs)
    let shape = pad_right("{name} k {k} d {d} x{nreg}r{rows_per}", 34, ' ')
    var measured = 0
    let frow = cuda_rounds(ROUNDS, WARMUPS, DISPATCHES) $(i) {
        cud_cm2_enc(fmt, CUD_CM2_TC_M, g_cud.stream, (i & 1) == 0 ? fb : fb_alt, pcf, wgs)
    }
    measured += report_cuda("{shape} f16 m ", frow, "timing-only", "TFLOP/s") $(us) => tflops(p.rows, k, d, us)
    let irow = cuda_rounds(ROUNDS, WARMUPS, DISPATCHES) $(i) {
        cud_mmq_moe_enc(fmt, g_cud.stream, (i & 1) == 0 ? ib : ib_alt, pci, wgs)
    }
    cud_sync()
    let yf <- buf_download(fb[4], ny, type<float>)
    let yi <- buf_download(ib[4], ny, type<float>)
    var ymax = 0.0
    var dmax = 0.0
    for (a, b in yf, yi) {
        ymax = max(ymax, abs(a))
        dmax = max(dmax, abs(a - b))
    }
    let is_b32 = mmq_is_b32(fmt) || fmt == int(KqFmt.q20)   // Q2_0 has an expert leaf and no dense one
    let as_bytes = is_b32 || by_rows
    let cpu_checked = !as_bytes || nreg <= 32   // a byte-plane reference reads the small schedule's planes alone
    var inscope wq_bytes : array<uint8>
    var inscope ws_bytes : array<uint8>
    if (as_bytes && cpu_checked) {
        wq_bytes <- word_plane_bytes(p.wq)
        ws_bytes <- word_plane_bytes(p.ws)
    }
    var err = cpu_checked ? 0.0 : -1.0
    for (smp in range(cpu_checked ? 64 : 0)) {   // a sample a bucket in turn: its own plane's row, one of its own rows
        let r = smp % nreg
        let tok = r * rows_per + (smp * 7919) % rows_per
        let row = (smp * 104729 + 13) % d
        var want = 0.0
        if (is_b32) {
            want = b32_mmq_ref(kq_fmt_of_slot(fmt), wq_bytes, ws_bytes, m.xq, m.xs, k, tok, r * d + row)
        } elif (by_rows) {
            want = dev_row_mmq_ref(kq_fmt_of_slot(fmt), wq_bytes, ws_bytes, m.xq, m.xs, k, tok, r * d + row)
        } else {
            want = sb_mmq_ref(fmt, p.wq, p.ws, m.xq, m.xs, k, tok, r * d + row)
        }
        let got = yi[tok * d + row]
        err = max(err, abs(got - want) / max(1.0, max(abs(got), abs(want))))
    }
    let f16_diff = dmax / max(ymax, 1.0e-30)
    measured += report_cuda("{shape} int8  ", irow, "max rel err vs cpu {err}; widest difference from the f16 tile {f16_diff} of its largest output {ymax}", "TFLOP/s") $(us) => tflops(p.rows, k, d, us)
    cuda_mem_free(fb)
    cuda_mem_free(fb_alt[4])
    for (b in [ib[2], ib[3], ib[4], ib_alt[4], ib[6]]) {
        cuda_mem_free(b)
    }
    return measured
}

//! the int8 expert leaves' race (`--only moe8`) at the Flash-Next Coder's expert planes - 640 hidden rows over a 2560-wide feed, the
//! gate and up stacks' IQ4_XS and the down stack's per-32 IQ4_NL - over 32 buckets of 128 rows (every tile whole) and over a
//! 4096-row window's 256 buckets of 160 rows (a bucket two tiles, the second a quarter full)
def race_moe8_rows : int {
    var measured = 0
    print("the int8 expert leaves against the f16 m tiles at the Flash-Next Coder's expert shapes, a region an expert plane\n")
    for (col in [(nreg = 32, rows_per = 128), (nreg = 256, rows_per = 160)]) {
        for (gu in [KqFmt.iq4xs, KqFmt.iq3s4, KqFmt.iq3xxs, KqFmt.iq2s]) {
            measured += moe8_report(int(gu), 2560, 640, col.nreg, col.rows_per)
        }
        measured += moe8_report(int(KqFmt.iq4nl32), 640, 2560, col.nreg, col.rows_per)
        measured += moe8_report(int(KqFmt.q20), 640, 2560, col.nreg, col.rows_per)
    }
    return measured
}

//! the expert tiles at gemma-4-26B-A4B's expert planes (128 experts, 8 routed: a 512-row window's 4096 bucket rows) on each home's
//! s column (128 regions of 32 rows) and m column (32 regions of 128 rows; the e column on the formats that stamp one), the
//! window's k4 gate/up and q51 down formats and the IQ3_XXS file's iq3xxs stacks
def race_moe_rows(only : table<string; void>) : int {
    var measured = 0
    print("the expert tiles at gemma-4-26B-A4B's expert shapes, a region an expert plane\n")
    let arms <- [(fmt = int(KqFmt.k4), e = false, k = 2816, d = 704), (fmt = int(KqFmt.q51), e = false, k = 704, d = 2816),
        (fmt = int(KqFmt.iq3xxs), e = true, k = 2816, d = 704)]   // the down site's 704 is no superblock multiple: the file's down stacks are per-32
    for (arm in arms) {
        if (!key_exists(only, "{kq_fmt_of_slot(arm.fmt)}") && length(only) > 1) continue
        for (col in [(tc = 32, nreg = 128, rows_per = 32), (tc = 128, nreg = 32, rows_per = 128)]) {
            var p <- moe_planes(arm.fmt, arm.k, arm.d, col.nreg, col.rows_per, col.tc)
            let e_col = col.tc == 128 && arm.e
            let row = race_kq_tile(arm.fmt, p, arm.k, arm.d, e_col ? int(CM2_TC_E) : col.tc)
            let name = col.tc == 32 ? "s" : (e_col ? "e" : "m")
            let shape = pad_right("{kq_fmt_of_slot(arm.fmt)} {name} k {arm.k} d {arm.d} x{col.nreg}", 28, ' ')
            measured += report_race(shape, row, "TFLOP/s") $(us) => tflops(p.rows, arm.k, arm.d, us)
            delete p
        }
    }
    return measured
}

//! a K-quant or per-32 tile race at the column `tc` (256: the l tile, 128: the m tile, 32: the s tile, `CM2_TC_E`: the e column)
def race_kq_tile(fmt : int; p : Planes; k, d, tc : int) : RaceRow {
    let tci = tc == int(CM2_TC_E) ? CUD_CM2_TC_E : (tc == 256 ? CUD_CM2_TC_L : (tc == 128 ? CUD_CM2_TC_M : CUD_CM2_TC_S))
    var pc = BatchArgs(n = uint(k), d = uint(d), map_off = uint(p.map_off))
    let wgs = int64(p.wgs)
    let vk_why = cm2_why(cm2_cls_ensure(fmt, int64(tc)))
    let cuw = cu_why(cud_cm2_ensure(fmt, tci))
    return race_tile(p, d, vk_why, cuw,
        $(bufs; sizes; bits) { return cm2_cls_set(fmt, int64(tc), bufs, sizes, bits); },
        $(cmd : VkCommandBuffer; var hz : VkHaz; var set_ : VkDescriptorSet) { cm2_cls_enc(fmt, int64(tc), cmd, hz, set_, pc, wgs); },
        $(bufs) { cud_cm2_enc(fmt, tci, g_cud.stream, bufs, pc, wgs); })
}

struct MmqPlanes {
    xq : array<uint>    //! the activation quants, a byte an element, [token][k]
    xs : array<float>   //! a scale a 32-block a token
    xsum : array<float> //! a block's scale x the sum of its quants (a min-term leaf's feed: Q4_K, Q5_1)
}

def xf_at(p : Planes; e : int) : float {
    let v = unpackHalf2x16(p.xf[e / 2])
    return (e & 1) == 0 ? v.x : v.y
}

//! the int8 activation panel off the f16 one: a 32-block's scale is its largest magnitude over 127, the quants rounded to it
def mmq_planes(p : Planes; k : int; rows : int = ROWS) : MmqPlanes {
    var m : MmqPlanes
    let nb = k / 32
    m.xq |> reserve(rows * (k / 4))
    m.xq |> resize(rows * (k / 4))
    m.xs |> reserve(rows * nb)
    m.xs |> resize(rows * nb)
    m.xsum |> reserve(rows * nb)
    m.xsum |> resize(rows * nb)
    for (tok in range(rows)) {
        for (b in range(nb)) {
            var amax = 0.0
            for (i in range(32)) {
                amax = max(amax, abs(xf_at(p, tok * k + b * 32 + i)))
            }
            let sc = amax / 127.0
            m.xs[tok * nb + b] = sc
            let inv = sc > 0.0 ? 1.0 / sc : 0.0
            var qsum = 0
            for (i in range(32)) {
                let e = tok * k + b * 32 + i
                let q = clamp(roundi(xf_at(p, e) * inv), -127, 127)
                qsum += q
                m.xq[e / 4] |= uint(q & 255) << uint((e % 4) * 8)
            }
            m.xsum[tok * nb + b] = sc * float(qsum)
        }
    }
    return <- m
}

def ws_at(p : Planes; i : int) : float {
    let v = unpackHalf2x16(p.ws[i / 2])
    return (i & 1) == 0 ? v.x : v.y
}

//! the reference: every block's int32 dot scaled by its weight and activation scales
def mmq_ref(p : Planes; m : MmqPlanes; k, tok, row : int) : float {
    let nb = k / 32
    var acc = 0.0
    for (b in range(nb)) {
        var dot = 0
        for (i in range(32)) {
            dot += word_i8_at(p.wq, (row * nb + b) * 32 + i) * word_i8_at(m.xq, tok * k + b * 32 + i)
        }
        acc += float(dot) * ws_at(p, row * nb + b) * m.xs[tok * nb + b]
    }
    return acc
}

def mmq_is_b32(fmt : int) : bool => fmt == int(KqFmt.q51) || fmt == int(KqFmt.q4032) || fmt == int(KqFmt.q5032) || fmt == int(KqFmt.iq4nl32)

//! the MMQ arm's report line for the leaf of `fmt` (Q8_0, a superblock or a per-32 leaf): its largest relative error over the compare region, then its rounds when inside the leaf's bound, else the miss and no time; 1 when it measured
def mmq_report(shape : string; p : Planes; m : MmqPlanes; k, d, fmt : int) : int {
    if (!cud_mmq_ensure(fmt)) {
        print("{shape} cuda refused: {CU_CLASS_REFUSED}\n")
        return 0
    }
    let is_k4 = fmt == int(KqFmt.k4)
    let is_sb_leaf = fmt == int(KqFmt.iq4xs) || fmt == int(KqFmt.q40) || fmt == int(KqFmt.iq4nl)
    let is_b32 = mmq_is_b32(fmt)
    let has_min_term = is_k4 || fmt == int(KqFmt.q51)
    let cs = g_cud.stream
    var bufs = fixed_array(buf_upload(p.wq, cs), buf_upload(p.ws, cs), buf_upload(m.xq, cs), buf_upload(m.xs, cs), buf_fill(ROWS * d, 0.0, cs), buf_upload(m.xsum, cs))
    var pc = MmqArgs(n = uint(k), d = uint(d), rows = uint(ROWS))
    let wgs = dasllama_cuda_classes::mmq_wgs(int64(d), int64(ROWS))
    cud_mmq_enc(fmt, g_cud.stream, bufs, pc, wgs)
    cud_sync()
    let y <- buf_download(bufs[4], ROWS * d, type<float>)
    let b32_wq_bytes <- word_plane_bytes(p.wq)
    let b32_ws_bytes <- word_plane_bytes(p.ws)
    var wants : float[64]
    var ymax = 1.0
    for (s in range(64)) {
        let tok = (s * 7919) % ROWS
        let row = (s * 104729 + 13) % d
        if (is_b32) {
            wants[s] = b32_mmq_ref(kq_fmt_of_slot(fmt), b32_wq_bytes, b32_ws_bytes, m.xq, m.xs, k, tok, row)
        } else {
            wants[s] = is_k4 ? k4_mmq_ref(p.wq, p.ws, m.xq, m.xs, k, tok, row) : (is_sb_leaf ? sb_mmq_ref(fmt, p.wq, p.ws, m.xq, m.xs, k, tok, row) : mmq_ref(p, m, k, tok, row))
        }
        ymax = max(ymax, abs(wants[s]))
    }
    // no min term: exact int dots under f32 scales, a per-element bound; a min term is f16-staged, so the f16 tiles' bound, relative to the region's largest magnitude
    let bound = has_min_term ? MIN_TERM_MMQ_REL_BOUND : MMQ_REL_BOUND
    var err = 0.0
    for (s in range(64)) {
        let got = y[((s * 7919) % ROWS) * d + (s * 104729 + 13) % d]
        err = max(err, abs(got - wants[s]) / (has_min_term ? ymax : max(1.0, max(abs(got), abs(wants[s])))))
    }
    if (!(err <= bound)) {
        cuda_mem_free(bufs)
        print("{shape} cuda MISS: max rel err {err} > {bound}\n")
        return 0
    }
    let alt = fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], buf_fill(ROWS * d, 0.0, cs), bufs[5])
    let row = cuda_rounds(ROUNDS, WARMUPS, DISPATCHES) $(i) {
        cud_mmq_enc(fmt, g_cud.stream, (i & 1) == 0 ? bufs : alt, pc, wgs)
    }
    cuda_mem_free(bufs)
    cuda_mem_free(alt[4])
    return report_cuda(shape, row, "bounded vs cpu: max rel err {err} <= {bound}", "TFLOP/s") $(us) => tflops(k, d, us)
}

//! the FP4 tensor rung's arm (CUDA alone): the nv4 leaf over the panel quantized into the FP4 feed, its largest relative error against the e2m1 x UE4M3 reference, then its rounds; 1 when it measured
def fp4_mmq_report(shape : string; p : Planes; k, d : int) : int {
    if (!dasllama_cuda_classes::ensure_nv4_mmq()) {
        print("{shape} cuda refused: {CU_CLASS_REFUSED}\n")
        return 0
    }
    var inscope xrows <- [for (e in range(ROWS * k)); xf_at(p, e)]
    var inscope feed <- fp4_feed_rows(xrows, ROWS, k)
    let cs = g_cud.stream
    var bufs = fixed_array(buf_upload(p.wq, cs), buf_upload(p.ws, cs), buf_upload(feed.xq, cs), buf_upload(feed.xsw, cs), buf_upload(feed.xrs, cs), buf_fill(ROWS * d, 0.0, cs))
    var pc = MmqFp4Args(n = uint(k), d = uint(d), rows = uint(ROWS), wblk = 0u)
    let wgs = dasllama_cuda_classes::mmq_wgs(int64(d), int64(ROWS))
    dasllama_cuda_classes::enc_nv4_mmq(g_cud.stream, bufs, pc, wgs)
    cud_sync()
    let y <- buf_download(bufs[5], ROWS * d, type<float>)
    let plane_scale = uint_bits_to_float(p.ws[0])
    var err = 0.0
    for (s in range(64)) {
        let tok = (s * 7919) % ROWS
        let row = (s * 104729 + 13) % d
        let want = nv4_mmq_ref(p.wq, feed, k, tok, row, plane_scale)
        let got = y[tok * d + row]
        err = max(err, abs(got - want) / max(1.0, max(abs(got), abs(want))))
    }
    if (!(err <= MMQ_REL_BOUND)) {
        cuda_mem_free(bufs)
        print("{shape} cuda MISS: max rel err {err} > {MMQ_REL_BOUND}\n")
        return 0
    }
    let alt = fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], buf_fill(ROWS * d, 0.0, cs))
    let row = cuda_rounds(ROUNDS, WARMUPS, DISPATCHES) $(i) {
        dasllama_cuda_classes::enc_nv4_mmq(g_cud.stream, (i & 1) == 0 ? bufs : alt, pc, wgs)
    }
    cuda_mem_free(bufs)
    cuda_mem_free(alt[5])
    return report_cuda(shape, row, "bounded vs cpu: max rel err {err} <= {MMQ_REL_BOUND}", "TFLOP/s") $(us) => tflops(k, d, us)
}

//! the FP4 expert chain's arm (CUDA alone, `--only nv4moe`), timing-only: the nv4 expert stamps over the ladder schedule at Qwen3.6-35B-A3B's 256 experts, `rows_per` rows a bucket (16 spreads a 512-row window, 64 puts a 2048-row window's buckets on the m column alone), the s and m dispatches as one round, then each alone; 1 when the arm measured
def fp4_moe_report(k, d, rows_per : int) : int {
    if (!dasllama_cuda_classes::ensure_nv4_fp4_mmq_moe() || !dasllama_cuda_classes::ensure_nv4_fp4_mmq_moe_s()) {
        print("nv4 moe k {k} d {d} cuda refused: {CU_CLASS_REFUSED}\n")
        return 0
    }
    let ne = 256
    let nk = ne * rows_per
    let nsb = k / 256
    let eblocks = d * nsb
    let wt = (d + 127) / 128
    var inscope idx <- [for (r in range(nk)); uint(r % ne)]
    let sh = sched_shape(nk, ne, wt, wt)
    let bases = fixed_array(0u, uint(eblocks), 0u, uint(eblocks), 0u, uint(eblocks))
    var inscope inv, s1, s3, s2 : array<uint>
    sched_oracle(idx, ne, wt, wt, sh, bases, inv, s1, s3, s2)
    var inscope p <- moe_planes(int(KqFmt.nv4), k, d, ne, rows_per, 128)   // the planes alone: the ladder schedule above replaces its tile schedule
    let xn = (nk + int(TILE_READ_SLACK)) * k
    var inscope xrows : array<float>
    xrows |> reserve(xn)   // past the comprehension's unreserved growth cap at the 2048-row window's shapes
    xrows |> resize(xn)
    for (e in range(xn)) {
        xrows[e] = unpackHalf2x16(p.xf[e / 2])[e & 1]
    }
    var inscope feed <- fp4_feed_rows(xrows, nk + int(TILE_READ_SLACK), k)
    let cs = g_cud.stream
    var bufs = fixed_array(buf_upload(p.wq, cs), buf_upload(p.ws, cs), buf_upload(feed.xq, cs), buf_upload(feed.xsw, cs), buf_upload(feed.xrs, cs), buf_fill(nk * d, 0.0, cs), buf_upload(s1, cs))
    let alt = fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], buf_fill(nk * d, 0.0, cs), bufs[6])
    var pcs = MmqFp4Args(n = uint(k), d = uint(d), rows = 0u, wblk = 0u, map_off = uint(sh.map_off))
    var pcm = MmqFp4Args(n = uint(k), d = uint(d), rows = 0u, wblk = 0u, map_off = uint(sh.map_off_mgu))
    let wgs_s = int64(sh.bound_gu)
    let wgs_m = int64(sh.bound_mgu)
    var measured = 0
    for (col in ["s+m", "s", "m"]) {
        let row = cuda_rounds(ROUNDS, WARMUPS, DISPATCHES) $(i) {
            if (col != "s") {
                dasllama_cuda_classes::enc_nv4_fp4_mmq_moe(g_cud.stream, (i & 1) == 0 ? bufs : alt, pcm, wgs_m)
            }
            if (col != "m") {
                dasllama_cuda_classes::enc_nv4_fp4_mmq_moe_s(g_cud.stream, (i & 1) == 0 ? bufs : alt, pcs, wgs_s)
            }
        }
        let shape = pad_right("nv4 moe {col} k {k} d {d} x{ne}r{rows_per}", 30, ' ')
        measured += report_cuda(shape, row, "timing-only", "TFLOP/s") $(us) => tflops(nk, k, d, us)
    }
    cuda_mem_free(bufs)
    cuda_mem_free(alt[5])
    return measured
}

//! the window's deltanet scan (CUDA alone, `--only dnscan`), timing-only: the per-token stamp against the chunked one, one layer's scan a dispatch at Qwen3.6-35B-A3B's geometry (16 key heads, 32 value heads of 128), 512 and 2048 rows, unit-scale rows, no captures
def race_dn_scan_rows() : int {
    if (!dasllama_cuda_classes::ensure_dn_scan_cls() || !dasllama_cuda_classes::ensure_dn_scan_chunk_cls()) {
        print("dn scan cuda refused: {CU_CLASS_REFUSED}\n")
        return 0
    }
    print("the window's deltanet scan (CUDA alone): the per-token stamp against the chunked tensor-core one, Qwen3.6-35B-A3B's heads at ds 128 and 64, the two stamps alternated over two passes, the o rows on two alternating planes\n")
    let nkh = 16
    let nvh = 32
    var measured = 0
    for (cell in [(ds = 128, npos = 512), (ds = 128, npos = 2048), (ds = 64, npos = 512)]) {
        let ds = cell.ds
        let npos = cell.npos
        let kd = nkh * ds
        let di = nvh * ds
        let cd = 2 * kd + di
        var inscope conv : array<float>
        conv |> resize(npos * cd)
        for (i in range(npos * cd)) {
            conv[i] = (float((i * 19) % 79) * 0.025 - 0.9) * 0.15
        }
        var inscope st <- [for (i in range(nvh * ds * ds)); (float((i * 7) % 23) - 11.0) * 0.004]
        let beta_off = 16
        let g_off = beta_off + npos * nvh
        let a_off = g_off + npos * nvh
        let dt_off = a_off + nvh
        var inscope sm : array<float>
        sm |> resize(dt_off + nvh)
        for (i in range(npos * nvh)) {
            sm[beta_off + i] = float((i * 13) % 17) * 0.06 - 0.5
            sm[g_off + i] = float((i * 11) % 29) * 0.04 - 0.6
        }
        for (i in range(nvh)) {
            sm[a_off + i] = -0.4 - float(i % 8) * 0.05
            sm[dt_off + i] = 0.05 * float(i % 4)
        }
        let cs = g_cud.stream
        var inscope nocap <- [0u, 0u]
        var bufs = fixed_array(buf_upload(conv, cs), buf_upload(st, cs), buf_upload(sm, cs), buf_fill(npos * di, 0.0, cs), buf_upload(nocap, cs), buf_fill(16, 0.0, cs))
        let alt = fixed_array(bufs[0], bufs[1], bufs[2], buf_fill(npos * di, 0.0, cs), bufs[4], bufs[5])
        var pcs = DnScanArgs(npos = uint(npos), cd = uint(cd), kd = uint(kd), nvh = uint(nvh), nkh = uint(nkh), ds = uint(ds),
            beta_off = uint(beta_off), g_off = uint(g_off), a_off = uint(a_off), dt_off = uint(dt_off), o_off = 0u, di = uint(di))
        for (sweep in range(2)) {
            for (chunk in fixed_array(false, true)) {
                let row = cuda_rounds(ROUNDS, WARMUPS, 4) $(i) {
                    if (chunk) {
                        dasllama_cuda_classes::enc_dn_scan_chunk_cls(g_cud.stream, (i & 1) == 0 ? bufs : alt, pcs, dn_scan_chunk_wgs(int64(nvh), int64(ds), DNC_V))
                    } else {
                        dasllama_cuda_classes::enc_dn_scan_cls(g_cud.stream, (i & 1) == 0 ? bufs : alt, pcs, dn_scan_wgs(int64(nvh), int64(ds)))
                    }
                }
                measured += report_cuda(pad_right("dn scan {chunk ? "chunk" : "token"} ds {ds} rows {npos} p{sweep}", 34, ' '), row, "timing-only", "") $(us) => us
            }
        }
        cuda_mem_free(bufs)
        cuda_mem_free(alt[3])
    }
    return measured
}

def race_fp4_moe_rows() : int {
    var measured = 0
    print("the nv4 expert pieces on the FP4 tensor rung over the ladder schedule (CUDA alone), Qwen3.6-35B-A3B's expert shapes\n")
    for (site in [(k = 2048, d = 768), (k = 768, d = 2048)]) {
        for (rows_per in [16, 32, 64, 128]) {   // off and on the s (32) and m (128) tile multiples
            measured += fp4_moe_report(site.k, site.d, rows_per)
        }
    }
    return measured
}

struct FaPlanes {
    q : array<float>
    kh : array<uint>   //! the f16 mirror planes as half pairs
    vh : array<uint>
    wgs : int
}

def fa_planes : FaPlanes {
    var p : FaPlanes
    p.q |> resize(ROWS * FA_QD)
    for (i in range(ROWS * FA_QD)) {
        p.q[i] = float((i * 7919) % 2001 - 1000) / 1000.0
    }
    let mir_rows = ROWS + int(TILE_READ_SLACK)
    p.kh <- ws_plane(mir_rows * FA_KVD / 2, 3u, 5u)
    p.vh <- ws_plane(mir_rows * FA_KVD / 2, 11u, 13u)
    p.wgs = FA_HEADS * ((ROWS + 63) / 64)
    return <- p
}

def fa_args : FaArgs => FaArgs(rows = uint(ROWS), w0 = 0u, qd = uint(FA_QD), kvd = uint(FA_KVD), kv_mul = uint(FA_HEADS / (FA_KVD / FA_HS)),
    kvbase = 0u, scale = 0.125, qstride = uint(FA_QD), qhs = uint(FA_HS), window = 0u, cap = 0.0, sinkoff = 0u, row0 = 0u, ring = 0u)

//! the flash tile's useful work: the causal half of QK^T and PV over the window
def fa_tflops(us : double) : double => 2.0lf * 2.0lf * double(FA_HEADS) * double(ROWS) * double(ROWS) / 2.0lf * double(FA_HS) / us / 1.0e6lf

def race_fa(p : FaPlanes) : RaceRow {
    var pc = fa_args()
    let wgs = int64(p.wgs)
    let vk_why = cm2_why(fa_stamp_ensure(false, int64(FA_HS), false, false, false, true))
    let cuw = cu_why(dasllama_cuda_classes::ensure_fa_cm2_h64_f16_cls())
    var vbufs : uint64[4]
    var raw : VkCommandBuffer
    if (vk_why == "") {
        vbufs = fixed_array(dev_upload(p.q), dev_upload(p.kh), dev_upload(p.vh), make_device_buf(int64(ROWS) * int64(FA_QD) * 2l))
        var set_ = fa_stamp_set(false, vbufs,
            fixed_array(long_length(p.q) * 4l, long_length(p.kh) * 4l, long_length(p.vh) * 4l, int64(ROWS) * int64(FA_QD) * 2l),
            fixed_array(0u, 0u, 0u, 1u))
        raw = record_arm() $(cmd : VkCommandBuffer; var hz : VkHaz) {
            for (_i in range(DISPATCHES)) {
                fa_stamp_enc(false, int64(FA_HS), false, false, false, true, cmd, hz, set_, pc, wgs)
            }
        }
    }
    var cbufs, calt : uint64[4]
    if (cuw == "") {
        let s = g_cud.stream
        cbufs = fixed_array(buf_upload(p.q, s), buf_upload(p.kh, s), buf_upload(p.vh, s), buf_fill(ROWS * FA_QD / 2, 0.0, s))
        calt = fixed_array(cbufs[0], cbufs[1], cbufs[2], buf_fill(ROWS * FA_QD / 2, 0.0, s))
    }
    let row = race(ROUNDS, WARMUPS, DISPATCHES, vk_why, raw, cuw) $(i) {
        dasllama_cuda_classes::enc_fa_cm2_h64_f16_cls(g_cud.stream, (i & 1) == 0 ? cbufs : calt, pc, wgs)
    }
    if (vk_why == "") {
        for (b in vbufs) {
            destroy_device_buf(b)
        }
    }
    if (cuw == "") {
        cuda_mem_free(cbufs)
        cuda_mem_free(calt[3])
    }
    return row
}

let DA_KEYS = 1024   //! the keys a token step attends: a served prompt's depth, not the bench's short one

struct DaPlanes {
    q : array<float>
    kh : array<uint>
    vh : array<uint>
    tok : array<uint>    //! TokMeta: pos, cnt, the rest zero
    part : array<float>  //! the split pieces, the arrival counters past them at rest
    nsplit : int
    cntoff : int
    wgs : int
}

def da_planes(nsplit : int) : DaPlanes {
    var p : DaPlanes
    p.q |> resize(FA_QD)
    for (i in range(FA_QD)) {
        p.q[i] = float((i * 7919) % 2001 - 1000) / 1000.0
    }
    let mir_rows = DA_KEYS + int(TILE_READ_SLACK)
    p.kh <- ws_plane(mir_rows * FA_KVD / 2, 3u, 5u)
    p.vh <- ws_plane(mir_rows * FA_KVD / 2, 11u, 13u)
    p.tok <- [uint(DA_KEYS - 1), uint(DA_KEYS), 0u, 0u, 0u, 0u, 0u, 0u]
    p.nsplit = nsplit
    p.cntoff = FA_HEADS * nsplit * (FA_HS + 2)
    p.part |> resize(p.cntoff + FA_HEADS)
    p.wgs = int(da_attn_row_wgs(int64(FA_HEADS), int64(FA_HEADS / (FA_KVD / FA_HS)), int64(nsplit)))
    return <- p
}

def da_args(p : DaPlanes) : DaAttnArgs => DaAttnArgs(kvd = uint(FA_KVD), hs = uint(FA_HS), kv_mul = uint(FA_HEADS / (FA_KVD / FA_HS)),
    kbase = 0u, vbase = 0u, scale = 0.125, qstride = uint(FA_HS), gated = 0u, window = 0u, cap = 0.0, nsplit = uint(p.nsplit),
    rqk = DA_RQ_Q8, sinkoff = 0u, rowwg = uint(p.wgs), qrow = uint(FA_QD), cntoff = uint(p.cntoff), ring = 0u)

def race_da(p : DaPlanes) : RaceRow {
    var pc = da_args(p)
    let wgs = int64(p.wgs)
    let vk_why = dasllama_vulkan_classes::ensure_da_attn_f16_cls() ? "" : VK_CLASS_REFUSED
    let cuw = cu_why(dasllama_cuda_classes::ensure_da_attn_f16_cls())
    var vbufs : uint64[8]
    var raw : VkCommandBuffer
    if (vk_why == "") {
        vbufs = fixed_array(dev_upload(p.q), dev_upload(p.kh), dev_upload(p.vh), make_device_buf(int64(FA_QD) * 4l), dev_upload(p.tok),
            dev_upload(p.part), make_device_buf(int64(FA_QD)), make_device_buf(int64(FA_QD / 32) * 4l))
        var set_ = set_da_attn_f16_cls(vbufs,
            fixed_array(int64(FA_QD) * 4l, long_length(p.kh) * 4l, long_length(p.vh) * 4l, int64(FA_QD) * 4l, 32l, long_length(p.part) * 4l, int64(FA_QD), int64(FA_QD / 32) * 4l),
            fixed_array(0u, 0u, 0u, 1u, 0u, 1u, 2u, 2u))
        raw = record_arm() $(cmd : VkCommandBuffer; var hz : VkHaz) {
            for (_i in range(DISPATCHES)) {
                dasllama_vulkan_classes::enc_da_attn_f16_cls(cmd, hz, set_, pc, wgs)
            }
        }
    }
    var cbufs : uint64[8]
    if (cuw == "") {
        let s = g_cud.stream
        cbufs = fixed_array(buf_upload(p.q, s), buf_upload(p.kh, s), buf_upload(p.vh, s), buf_fill(FA_QD, 0.0, s), buf_upload(p.tok, s),
            buf_upload(p.part, s), buf_fill(FA_QD / 4, 0u, s), buf_fill(FA_QD / 32, 0.0, s))
    }
    let row = race(ROUNDS, WARMUPS, DISPATCHES, vk_why, raw, cuw) $(_i) {
        dasllama_cuda_classes::enc_da_attn_f16_cls(g_cud.stream, cbufs, pc, wgs)
    }
    if (vk_why == "") {
        for (b in vbufs) {
            destroy_device_buf(b)
        }
    }
    if (cuw == "") {
        cuda_mem_free(cbufs)
    }
    return row
}

//! the q8 cm2 l and m tiles over the window shapes, both homes; the rows measured
def race_q8_rows(shapes : array<tuple<k : int; d : int>>) : int {
    var measured = 0
    print("q8 cm2 tiles over {ROWS} rows, one card, both discrete homes: the best of {ROUNDS} rounds of {DISPATCHES} dispatches after {WARMUPS} warmup rounds, us a dispatch\n")
    for (tc in [256, 128]) {
        for (s in shapes) {
            var p <- planes(s.k, s.d, tc)
            let row = race_q8_tile(p, s.k, s.d, tc)
            measured += report_race(pad_right("{tc == 256 ? "l" : "m"} k {s.k} d {s.d}", 24, ' '), row, "TFLOP/s") $(us) => tflops(s.k, s.d, us)
            delete p
        }
    }
    return measured
}

//! the superblock formats' cm2 l and m tiles - every format of the list, or the ones `only` names; the rows measured
def race_sb_rows(shapes : array<tuple<k : int; d : int>>; only : table<string; void>) : int {
    var measured = 0
    print("superblock cm2 tiles (the Q4_K_M file's formats; the three 4-bit lattices - Q4_0, IQ4_NL, NVFP4; the 2-bit lattice - Q2_K, TQ2_0; TQ1_0; IQ2_XXS and the 1-bit grid - IQ1_S, IQ1_M)\n")
    for (fmt in fixed_array(int(KqFmt.k4), int(KqFmt.k6), int(KqFmt.q40), int(KqFmt.iq4nl), int(KqFmt.nv4), int(KqFmt.k2), int(KqFmt.tq2), int(KqFmt.tq1),
            int(KqFmt.iq2xxs), int(KqFmt.iq1s), int(KqFmt.iq1m))) {
        if (!empty(only) && !key_exists(only, "{kq_fmt_of_slot(fmt)}")) continue
        for (tc in [256, 128]) {
            for (s in shapes) {
                var p <- kq_tile_planes(fmt, s.k, s.d, tc)
                let row = race_kq_tile(fmt, p, s.k, s.d, tc)
                let shape = pad_right("{kq_fmt_of_slot(fmt)} {tc == 256 ? "l" : "m"} k {s.k} d {s.d}", 24, ' ')
                measured += report_race(shape, row, "TFLOP/s") $(us) => tflops(s.k, s.d, us)
                delete p
            }
        }
    }
    return measured
}

//! the superblock int8 GEMMs (CUDA alone) and the nv4 leaf on the FP4 tensor rung - every listed format, or the ones `only` names; the rows measured
def race_sb_mmq_rows(shapes : array<tuple<k : int; d : int>>; only : table<string; void>) : int {
    var measured = 0
    print("the superblock int8 GEMMs (CUDA alone): the decode in the weight stage, Q4_K's min term, the codebooks, Q4_0's offset\n")
    for (fmt in fixed_array(int(KqFmt.k4), int(KqFmt.iq4xs), int(KqFmt.q40), int(KqFmt.iq4nl))) {
        if (!empty(only) && !key_exists(only, "{kq_fmt_of_slot(fmt)}")) continue
        for (s in shapes) {
            var p <- kq_tile_planes(fmt, s.k, s.d, 128)
            var m <- mmq_planes(p, s.k)
            measured += mmq_report(pad_right("{kq_fmt_of_slot(fmt)} mmq k {s.k} d {s.d}", 24, ' '), p, m, s.k, s.d, fmt)
            delete m
            delete p
        }
    }
    if (empty(only) || key_exists(only, "nv4")) {
        print("the nv4 leaf on the FP4 tensor rung (CUDA alone): raw e2m1 on both sides under the block-scaled mma\n")
        for (s in shapes) {
            var p <- kq_tile_planes(int(KqFmt.nv4), s.k, s.d, 128)
            measured += fp4_mmq_report(pad_right("nv4 fp4 mmq k {s.k} d {s.d}", 24, ' '), p, s.k, s.d)
            delete p
        }
    }
    return measured
}

[export]
def main {
    let only <- only_arms()
    let llama8b_shapes = key_exists(only, "8b")
    let shapes <- [(k = llama8b_shapes ? 4096 : 2048, d = llama8b_shapes ? 4096 : 2048), (k = llama8b_shapes ? 4096 : 2048, d = llama8b_shapes ? 14336 : 8192), (k = llama8b_shapes ? 14336 : 8192, d = llama8b_shapes ? 4096 : 2048)]
    var measured = 0
    if (key_exists(only, "nv4moe")) {
        measured += race_fp4_moe_rows()
        cud_shutdown()
        require_measured(measured)
        return
    }
    if (key_exists(only, "dnscan")) {
        measured += race_dn_scan_rows()
        cud_shutdown()
        require_measured(measured)
        return
    }
    if (key_exists(only, "moe8")) {
        measured += race_moe8_rows()
        cud_shutdown()
        require_measured(measured)
        return
    }
    if (key_exists(only, "moe")) {
        dasllama_vulkan_classes::ensure_q8_batch_cm2l_cls()   // arms the device the format picks read their mode off
        measured += race_moe_rows(only)
        cud_shutdown()
        require_measured(measured)
        return
    }
    if (!empty(only)) {
        dasllama_vulkan_classes::ensure_q8_batch_cm2l_cls()   // arms the device the format picks read their mode off
        measured += race_sb_rows(shapes, only)
        measured += race_sb_mmq_rows(shapes, only)
        cud_shutdown()
        require_measured(measured)
        return
    }
    measured += race_q8_rows(shapes)
    measured += race_sb_rows(shapes, only)
    print("per-32 cm2 tiles (the Q5_1 file's format)\n")
    for (fmt in fixed_array(int(KqFmt.q51))) {
        for (tc in [256, 128, 32]) {
            for (s in shapes) {
                var p <- b32_tile_planes(fmt, s.k, s.d, tc)
                let row = race_kq_tile(fmt, p, s.k, s.d, tc)
                let shape = pad_right("{kq_fmt_of_slot(fmt)} {tc == 256 ? "l" : (tc == 128 ? "m" : "s")} k {s.k} d {s.d}", 24, ' ')
                measured += report_race(shape, row, "TFLOP/s") $(us) => tflops(s.k, s.d, us)
                delete p
            }
        }
    }
    print("the int8 GEMM (CUDA alone), the baseline arm\n")
    for (s in shapes) {
        var p <- planes(s.k, s.d, 128)
        var m <- mmq_planes(p, s.k)
        measured += mmq_report(pad_right("mmq k {s.k} d {s.d}", 24, ' '), p, m, s.k, s.d, int(KqFmt.q8))
        delete m
        delete p
    }
    measured += race_sb_mmq_rows(shapes, only)
    print("the per-32 int8 GEMMs (CUDA alone): Q5_1's min term, Q4_0 and Q5_0's offsets in the codes, IQ4_NL's codebook\n")
    for (fmt in fixed_array(int(KqFmt.q51), int(KqFmt.q4032), int(KqFmt.q5032), int(KqFmt.iq4nl32))) {
        for (s in shapes) {
            var p <- b32_tile_planes(fmt, s.k, s.d, 128)
            var m <- mmq_planes(p, s.k)
            measured += mmq_report(pad_right("{kq_fmt_of_slot(fmt)} mmq k {s.k} d {s.d}", 24, ' '), p, m, s.k, s.d, fmt)
            delete m
            delete p
        }
    }
    var fp <- fa_planes()
    let fa_row = race_fa(fp)
    measured += report_race("flash h64 f16, {FA_HEADS} heads x {ROWS} rows:", fa_row, "TFLOP/s") $(us) => fa_tflops(us)
    delete fp
    for (ns in [1, 3, 8]) {
        var dp <- da_planes(ns)
        let da_row = race_da(dp)
        measured += report_race("decode attention h64 f16, {FA_HEADS} heads over {DA_KEYS} keys in {ns} piece(s) ({dp.wgs} workgroups):", da_row)
        delete dp
    }
    cud_shutdown()
    require_measured(measured)
}
