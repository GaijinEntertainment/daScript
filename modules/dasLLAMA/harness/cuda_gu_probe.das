options gen2
options stack = 524288
options persistent_heap
options _dasllama_internal = true

// The routed experts' gate + up + act on the CUDA home at one row, the 35B's shape (eight slots of 512 hidden rows over a
// 2048-wide feed): the split path - the gate GEMV, the up GEMV, the act and its requant - against the fused gate-up stamp,
// a format an arm pair, then the down GEMV over the hidden rows on the plain leaf (a Q8_K feed) and on the stamp that reads
// Q8_0 blocks. Each step reads the next of --ring weight copies, so past the card's L2 the planes come from VRAM as a routed
// step's do (a token picks other experts each step); --ring 1 is the cache-resident reading. Wall microseconds a step, the
// best of five rounds of --reps steps, every round closed by a sync. No output is compared: the kernel cells hold both paths.
//
//   bin/daslang -jit modules/dasLLAMA/harness/cuda_gu_probe.das -- [--reps 200] [--ring 24]

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_classes
require dasllama/dasllama_gpu_kernels_discrete   // GemvArgs, ActArgs
require dasllama/dasllama_kqformat
require ../tests/_vk_kq_fixtures.das             // kq_gemv_fix, kq_ws_plane, kq_ws_words
require daslib/clargs
require _cuda_time   // cuda_time_best
require math

[CommandLineArgs]
struct Args {
    @clarg_doc = "Steps a timed round"
    reps : int = 200
    @clarg_doc = "Weight copies the steps rotate through (1 = cache-resident)"
    ring : int = 24
    @clarg_short = "h"
    @clarg_doc = "Show this help and exit"
    help : bool
}

let K = 8        //! the slots a token routes
let NFE = 512    //! an expert's hidden rows
let DIM = 2048   //! the feed's width

//! slot r's (weight superblock, feed superblock) pair of a stack whose first slot sits `base` superblocks in: `d` rows of `nsb`
//! superblocks a slot, slot r's feed `xsb` superblocks past slot r - 1's
def private slot_regions(base, d, nsb, xsb : int) : array<uint> {
    var regs : array<uint>
    regs |> reserve(K * 2)
    for (r in range(K)) {
        regs |> push(uint(base + r * d * nsb))
        regs |> push(uint(r * xsb))
    }
    return <- regs
}

def private probe_fmt(fmt, reps, ring : int) {
    var s = g_cud.stream
    let name = "{kq_fmt_of_slot(fmt)}"
    if (!(cud_gemv_ensure(fmt) && cud_gemv_gu_fmt(fmt) && cud_gemv_gu_ensure(fmt) && cud_gemv_xb_ensure(fmt))) {
        print("{name}: a stamp did not build\n")
        return
    }
    let nsb = DIM / 256
    let rows = K * NFE
    var inscope wsh <- kq_ws_plane(fmt, kq_ws_words(fmt, 2 * rows * nsb), 3u, 91u, NFE * nsb)
    var f <- kq_gemv_fix(fmt, 2 * K, NFE, nsb, 4441u, wsh, nsb, 64, 23u, 17u, 0.5, 0.25, 5)   // the gate stack's slots, then the up stack's
    var inscope rg <- slot_regions(0, NFE, nsb, 0)
    var inscope ru <- slot_regions(rows * nsb, NFE, nsb, 0)
    var inscope wqs <- [for (_c in range(ring)); buf_upload(f.wqh, s)]
    var inscope wss <- [for (_c in range(ring)); buf_upload(f.wsh, s)]
    let xq = buf_upload(f.xqh, s)
    let xs = buf_upload(f.xsh, s)
    let prg = buf_upload(rg, s)
    let pru = buf_upload(ru, s)
    let yg = buf_fill(rows, 0.0, s)
    let yu = buf_fill(rows, 0.0, s)
    let oq = buf_fill(rows / 4, 0u, s)
    let os = buf_fill(rows / 32, 0.0, s)
    let zero = buf_fill(16, 0u, s)
    var pc = GemvArgs(n = uint(DIM), d = uint(NFE), nreg = uint(K), ybase = 0u)
    var pca = ActArgs(nelem = uint(rows), act = ACT_SILU, nblk = uint(rows / 32))
    var pck = ActArgs(nelem = uint(rows), act = ACT_SILU, nblk = uint(rows / 256))
    var pcg = GemvArgs(n = uint(DIM), d = uint(NFE), nreg = uint(K), ybase = 0u, lanes_per_row = gemv_lanes_per_row(fmt, int64(DIM)), act = ACT_SILU)
    let us_gemv = cuda_time_best(reps) $(i) {
        cud_gemv_enc(fmt, s, fixed_array(wqs[i % ring], wss[i % ring], prg, xq, xs, yg), pc, int64(rows))
    }
    let us_split = cuda_time_best(reps) $(i) {
        cud_gemv_enc(fmt, s, fixed_array(wqs[i % ring], wss[i % ring], prg, xq, xs, yg), pc, int64(rows))
        cud_gemv_enc(fmt, s, fixed_array(wqs[i % ring], wss[i % ring], pru, xq, xs, yu), pc, int64(rows))
        cud_actrq_enc(s, fixed_array(yg, yu, oq, os), false, pca, int64(rows))
    }
    let us_split_k = cuda_time_best(reps) $(i) {
        cud_gemv_enc(fmt, s, fixed_array(wqs[i % ring], wss[i % ring], prg, xq, xs, yg), pc, int64(rows))
        cud_gemv_enc(fmt, s, fixed_array(wqs[i % ring], wss[i % ring], pru, xq, xs, yu), pc, int64(rows))
        cud_actrq_enc(s, fixed_array(yg, yu, oq, os), true, pck, int64(rows))
    }
    let us_fused = cuda_time_best(reps) $(i) {
        cud_gemv_gu_enc(fmt, s, fixed_array(wqs[i % ring], wss[i % ring], prg, xq, xs, yg, pru, zero, zero, zero, oq, os), pcg, int64(rows / 32))
    }
    // the down stack: eight slots of DIM rows over the NFE-wide hidden rows, a slot's feed its own
    let dsb = NFE / 256
    let drows = K * DIM
    var inscope dsh <- kq_ws_plane(fmt, kq_ws_words(fmt, drows * dsb), 5u, 37u, DIM * dsb)
    var fd <- kq_gemv_fix(fmt, K, DIM, dsb, 977u, dsh, dsb, 64, 23u, 17u, 0.5, 0.25, 5)
    var inscope dreg <- slot_regions(0, DIM, dsb, dsb)
    var inscope dqs <- [for (_c in range(ring)); buf_upload(fd.wqh, s)]
    var inscope dss <- [for (_c in range(ring)); buf_upload(fd.wsh, s)]
    let pdr = buf_upload(dreg, s)
    let yd = buf_fill(drows, 0.0, s)
    var pcd = GemvArgs(n = uint(NFE), d = uint(DIM), nreg = uint(K), ybase = 0u)
    let us_down = cuda_time_best(reps) $(i) {
        cud_gemv_enc(fmt, s, fixed_array(dqs[i % ring], dss[i % ring], pdr, oq, os, yd), pcd, int64(drows))
    }
    let us_down_xb = cuda_time_best(reps) $(i) {
        cud_gemv_xb_enc(fmt, s, fixed_array(dqs[i % ring], dss[i % ring], pdr, oq, os, yd), pcd, int64(drows))
    }
    let mb = (long_length(f.wqh) + long_length(f.wsh)) * 4l * int64(ring) >> 20l
    print("{name}, {ring} copies ({mb} MB of gate and up planes): one GEMV {us_gemv} us | split gate+up+act (Q8_0) {us_split} us, (Q8_K) {us_split_k} us | fused {us_fused} us | down plain {us_down} us, down over Q8_0 {us_down_xb} us\n")
    for (b in fixed_array(xq, xs, prg, pru, yg, yu, oq, os, zero, pdr, yd)) {
        cuda_mem_free(b)
    }
    for (c in range(ring)) {
        cuda_mem_free(wqs[c])
        cuda_mem_free(wss[c])
        cuda_mem_free(dqs[c])
        cuda_mem_free(dss[c])
    }
    delete f
    delete fd
}

[export]
def main : int {
    var parsed <- parse_args(type<Args>)
    if (parsed |> is_err) {
        print("error: {parsed |> unwrap_err}\n")
        return 2
    }
    let a <- parsed |> move_unwrap
    if (a.help) {
        print_help(get_command_info(type<Args>), "cuda_gu_probe")
        return 0
    }
    if (!cud_init()) {
        print("no CUDA device\n")
        return 1
    }
    var failed <- cud_ensure_all()   // every stamp of the home: the act requants among them
    if (!empty(failed)) {
        print("{length(failed)} kernels did not build ({failed[0]} first)\n")
        return 1
    }
    delete failed
    print("routed gate + up + act at one row on the CUDA home: {K} slots of {NFE} rows over a {DIM}-wide feed, the best of 5 rounds of {a.reps} steps, wall us a step\n")
    for (fmt in fixed_array(int(KqFmt.k4), int(KqFmt.k5), int(KqFmt.k6), int(KqFmt.iq4xs), int(KqFmt.nv4))) {
        probe_fmt(fmt, a.reps, max(a.ring, 1))
    }
    cud_shutdown()
    return 0
}
