options gen2
options stack = 524288
options persistent_heap
options _dasllama_internal = true

// The routed experts' gate + up + act on the CUDA home at one row, the 35B's shape (eight slots of 512 hidden rows over a
// 2048-wide feed), a format a row of arms:
//   split  - the gate GEMV, the up GEMV, the act and its Q8_0 requant: three launches
//   merged - one GEMV over the gate regions then the up regions as one list of rows, then the act requant: two launches
//   fused  - the fused gate-up stamp: one launch
// and the down GEMV over the hidden rows on the plain leaf (a Q8_K feed) and on the stamp that reads Q8_0 blocks.
// DEVICE time: an arm's --ring steps are captured as ONE CUDA graph, each step over the next weight copy, so a graph launch
// runs them back to back with no host launch between and past the card's L2 the planes come from VRAM as a routed step's
// do; the figure is microseconds a step between two stream events around --reps graph launches, the best of five rounds.
// --ring 1 is the cache-resident reading. No output is compared: the kernel cells hold every path.
//
//   bin/daslang -jit modules/dasLLAMA/harness/cuda_gu_probe.das -- [--reps 20] [--ring 24]

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_classes
require dasllama/dasllama_gpu_kernels_discrete   // GemvArgs, ActArgs
require dasllama/dasllama_kqformat
require ../tests/_vk_kq_fixtures.das             // kq_gemv_fix, kq_ws_plane, kq_ws_words
require daslib/clargs
require math

[CommandLineArgs]
struct Args {
    @clarg_doc = "Graph launches a timed round"
    reps : int = 20
    @clarg_doc = "Steps a graph holds, each over its own weight copy (1 = cache-resident)"
    ring : int = 24
    @clarg_short = "h"
    @clarg_doc = "Show this help and exit"
    help : bool
}

let K = 8        //! the slots a token routes
let NFE = 512    //! an expert's hidden rows
let DIM = 2048   //! the feed's width
let ROUNDS = 5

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

//! `ring` steps of an arm as one captured graph, timed on the device: microseconds a step, the best of `ROUNDS` rounds of `reps` launches
def private graph_us(reps, ring : int; step : block<(c : int) : void>) : double {
    var s = g_cud.stream
    invoke(step, 0)   // one plain step first: whatever a launch uploads on its first use (the grid codebooks) lands outside the capture
    cud_sync()
    let g = cuda_graph_capture(s) {
        for (c in range(ring)) {
            invoke(step, c)
        }
    }
    if (g == null) {
        print("the graph did not capture: {cuda_last_error()}\n")
        return -1.0lf
    }
    var best = 1.0e30lf
    for (round in range(ROUNDS + 1)) {
        let ms = cud_time_ms() {
            for (_i in range(reps)) {
                cuda_graph_launch(g, s)
            }
        }
        if (round > 0) {   // the first round warms the kernels and the planes
            best = min(best, double(ms) * 1000.0lf / double(reps * ring))
        }
    }
    cuda_graph_destroy(g)
    return best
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
    var inscope rgu <- [for (i in range(K * 4)); i < K * 2 ? rg[i] : ru[i - K * 2]]   // the gate regions, then the up regions: one list of rows
    var inscope wqs <- [for (_c in range(ring)); buf_upload(f.wqh, s)]
    var inscope wss <- [for (_c in range(ring)); buf_upload(f.wsh, s)]
    let xq = buf_upload(f.xqh, s)
    let xs = buf_upload(f.xsh, s)
    let prg = buf_upload(rg, s)
    let pru = buf_upload(ru, s)
    let prgu = buf_upload(rgu, s)
    let ygu = buf_fill(2 * rows, 0.0, s)   // the gate rows, then the up rows
    let yg = ygu
    let yu = ygu + uint64(rows * 4)
    let oq = buf_fill(rows / 4, 0u, s)
    let os = buf_fill(rows / 32, 0.0, s)
    let zero = buf_fill(16, 0u, s)
    var pc = GemvArgs(n = uint(DIM), d = uint(NFE), nreg = uint(K), ybase = 0u)
    var pc2 = GemvArgs(n = uint(DIM), d = uint(NFE), nreg = uint(2 * K), ybase = 0u)
    var pca = ActArgs(nelem = uint(rows), act = ACT_SILU, nblk = uint(rows / 32))
    var pcg = GemvArgs(n = uint(DIM), d = uint(NFE), nreg = uint(K), ybase = 0u, lanes_per_row = gemv_lanes_per_row(fmt, int64(DIM)), act = ACT_SILU)
    let us_gemv = graph_us(reps, ring) $(c) {
        cud_gemv_enc(fmt, s, fixed_array(wqs[c], wss[c], prg, xq, xs, yg), pc, int64(rows))
    }
    let us_act = graph_us(reps, ring) $(_c) {
        cud_actrq_enc(s, fixed_array(yg, yu, oq, os), false, pca, int64(rows))
    }
    let us_split = graph_us(reps, ring) $(c) {
        cud_gemv_enc(fmt, s, fixed_array(wqs[c], wss[c], prg, xq, xs, yg), pc, int64(rows))
        cud_gemv_enc(fmt, s, fixed_array(wqs[c], wss[c], pru, xq, xs, yu), pc, int64(rows))
        cud_actrq_enc(s, fixed_array(yg, yu, oq, os), false, pca, int64(rows))
    }
    let us_merged = graph_us(reps, ring) $(c) {
        cud_gemv_enc(fmt, s, fixed_array(wqs[c], wss[c], prgu, xq, xs, ygu), pc2, int64(2 * rows))
        cud_actrq_enc(s, fixed_array(yg, yu, oq, os), false, pca, int64(rows))
    }
    let us_fused = graph_us(reps, ring) $(c) {
        cud_gemv_gu_enc(fmt, s, fixed_array(wqs[c], wss[c], prg, xq, xs, yg, pru, zero, zero, zero, oq, os), pcg, int64(rows / 32))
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
    let us_down = graph_us(reps, ring) $(c) {
        cud_gemv_enc(fmt, s, fixed_array(dqs[c], dss[c], pdr, oq, os, yd), pcd, int64(drows))
    }
    let us_down_xb = graph_us(reps, ring) $(c) {
        cud_gemv_xb_enc(fmt, s, fixed_array(dqs[c], dss[c], pdr, oq, os, yd), pcd, int64(drows))
    }
    let mb = (long_length(f.wqh) + long_length(f.wsh)) * 4l * int64(ring) >> 20l
    print("{name}, {ring} copies ({mb} MB of gate and up planes), device us a step: one GEMV {us_gemv} | act {us_act} | split {us_split} | merged {us_merged} | fused {us_fused} | down plain {us_down}, over Q8_0 {us_down_xb}\n")
    for (b in fixed_array(xq, xs, prg, pru, prgu, ygu, oq, os, zero, pdr, yd)) {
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
    print("routed gate + up + act at one row on the CUDA home: {K} slots of {NFE} rows over a {DIM}-wide feed; a graph of the ring's steps, the best of {ROUNDS} rounds of {a.reps} launches\n")
    for (fmt in fixed_array(int(KqFmt.k4), int(KqFmt.k5), int(KqFmt.k6), int(KqFmt.iq4xs), int(KqFmt.nv4))) {
        probe_fmt(fmt, a.reps, max(a.ring, 1))
    }
    cud_shutdown()
    return 0
}
