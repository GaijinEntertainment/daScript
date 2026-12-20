options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options persistent_heap
options _dasllama_internal = true

// A prompt window's indexer chunk at depth, timed on the CUDA home over synthetic planes: `rows` window rows, the last of
// them seeing `blocks` pooled keys, over `layers` key planes taken in turn - a launch then reads keys no launch near it
// left in the card's cache, as a window's indexer layers do. Microseconds a launch, the best of the chains: the query
// heads' fragment launch, the score launch (the keys read once for the chunk's rows), each launch of the selection in
// parts over those scores, and a window's four selection launches together.
//
//   DASLLAMA_GPU=1 DASLLAMA_CUDA=1 bin/daslang -jit modules/dasLLAMA/harness/cuda_qsa_window_lab.das -- [--rows 66] [--blocks 245000]

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_classes
require dasllama/dasllama_gpu_kernels_common   // GkQsaArgs, QSA_TOK_WORDS
require dasllama/dasllama_gpu_math   // QSA_CAP_STEP
require dasllama/dasllama_convert   // cvt_f32_to_f16_sat_array
require daslib/fp4_cvt   // f32_to_ue4m3
require daslib/math_bits   // float_bits_to_uint
require daslib/clargs
require _cuda_time   // cuda_time_best, hashed_plane
require math

[CommandLineArgs]
struct Args {
    @clarg_doc = "Rows a chunk"
    rows : int = 66
    @clarg_doc = "Blocks the chunk's last row sees"
    blocks : int = 245000
    @clarg_doc = "Blocks a row keeps"
    keep : int = 512
    @clarg_doc = "Key planes a timed chain takes in turn"
    layers : int = 4
    @clarg_doc = "Launches a timed chain"
    reps : int = 20
    @clarg_short = "h"
    @clarg_doc = "Show this help and exit"
    help : bool
}

//! the selection in parts over the scores in `bufs`: each launch's microseconds, then a window's four together
def private selection_times(var s : void?; bufs5 : uint64 const[5]; var pa : GkQsaArgs; parts : int64; reps : int; pairs : double) {
    let bufs = qsa_select_parts_bindings(bufs5)
    let rows = int64(pa.rows)
    let grid = rows * parts
    var total = 0.0lf
    for (stage in range(1, 6)) {
        cud_qsa_select_parts_enc(s, bufs5, pa, rows, parts)   // the scratch as the stage finds it in a chain
        let us = cuda_time_best(reps) $(_i) {
            if (stage == 1) {
                enc_qsa_selp1_cls(s, bufs, pa, grid)
            } elif (stage == 2) {
                enc_qsa_selp2_cls(s, bufs, pa, grid)
            } elif (stage == 3) {
                enc_qsa_selp3_cls(s, bufs, pa, grid)
            } elif (stage == 4) {
                enc_qsa_selp4_cls(s, bufs, pa, rows)
            } else {
                enc_qsa_selp5_cls(s, bufs, pa, grid)
            }
        }
        total += stage == 5 ? 0.0lf : us
        let what = stage == 5 ? "5, the pick lists (a token step's alone)" : "{stage}"
        print("the selection's launch {what}: {us:.1f} us\n")
    }
    let chain_us = cuda_time_best(reps) $(_i) {
        cud_qsa_select_parts_enc(s, bufs5, pa, rows, parts, false)
    }
    print("the selection's four launches, a window's: {chain_us:.1f} us a chain ({total:.1f} us summed a launch), {chain_us * 1.0e6lf / pairs:.1f} ps a (row, block)\n")
}

[export, cold_path]
def main : int {
    let parsed <- parse_args(type<Args>)
    if (parsed |> is_err) {
        print("error: {parsed |> unwrap_err}\n")
        return 2
    }
    let a = parsed |> unwrap
    if (a.help) {
        print_help(get_command_info(type<Args>), "cuda_qsa_window_lab")
        return 0
    }
    if (a.rows < 1 || a.blocks < 1 || a.keep < 1 || a.layers < 1 || a.reps < 1) {
        print("--rows, --blocks, --keep, --layers and --reps are positive\n")
        return 2
    }
    if (!cud_init()) {
        print("no CUDA device\n")
        return 1
    }
    let hs = 128
    let nh = 4
    let ratio = 4
    let step = int(QSA_CAP_STEP)
    let cap = (a.blocks + step) / step * step
    let parts = qsa_select_parts_of(int64(a.blocks), int64(cap))
    if (!(ensure_qsa_score_rows_cls() && ensure_qsa_query_frag_cls() && qsa_select_parts_fits(int64(cap), parts))) {
        print("the kernels do not serve {a.blocks} blocks a row ({parts} parts): {cuda_last_error()}\n")
        return 1
    }
    var s = g_cud.stream
    let region = int64(cap) * int64(hs)
    var kf <- hashed_plane(region, 1.0, 7u)
    var k8 <- [for (v in kf); uint8(f32_to_ue4m3(abs(v)) | ((float_bits_to_uint(v) >> 31u) << 7u))]
    let region8 = buf_upload(k8, s)
    let p8 = cud_dev_zeroed(int64(a.layers) * region)
    for (layer in range64(int64(a.layers))) {
        cuda_memcpy_dtod(p8 + uint64(layer * region), region8, uint64(region), s)
    }
    cud_sync()
    cuda_mem_free(region8)
    var qf <- hashed_plane(int64(a.rows * nh * hs), 1.0, 91u)
    var q16 <- cvt_f32_to_f16_sat_array(qf)
    let dq = buf_upload(q16, s)
    var no_toks : array<uint>
    no_toks |> push(0u)
    let dtok = buf_upload(no_toks, s)
    let lw = (a.keep + 2 + 15) / 16 * 16
    let dscore = cud_dev_zeroed(int64(a.rows) * int64(cap) * 4l)
    let dmask = cud_dev_zeroed(int64(a.rows) * int64(cap) / 8l)
    let dlist = cud_dev_zeroed(int64(a.rows * lw) * 4l)
    let dscr = cud_dev_zeroed(int64(a.rows) * int64(QSA_SELP_WORDS) * 4l)
    var pa = GkQsaArgs(hs = uint(hs), nh = uint(nh), prow = uint(hs + nh * hs), ratio = uint(ratio), keep = uint(a.keep), cap = uint(cap),
        rows = uint(a.rows), wtok = 0u, pos0 = uint(a.blocks * ratio - a.rows), lw = uint(lw), wscale = 1.0 / sqrt(float(hs)))
    print("{a.rows} rows that see {a.blocks} blocks of {cap}, {nh} heads of {hs}, {parts} parts a row, {a.layers} key planes in turn\n")
    let frags = int64((a.rows * nh + 15) / 16)
    let dqf = cud_dev_zeroed(frags * QSA_FRAG_BYTES)
    let frag_us = cuda_time_best(a.reps) $(_i) {
        enc_qsa_query_frag_cls(s, fixed_array(dq, dqf), pa, frags)
    }
    print("the query heads in fragment order: {frag_us:.1f} us a launch of {frags} fragments\n")
    let score_us = cuda_time_best(a.reps) $(i) {
        enc_qsa_score_rows_cls(s, fixed_array(dqf, p8 + uint64(int64(i % a.layers) * region), dscore), pa, qsa_score_rows_wgs(int64(cap), int64(a.rows), int64(nh)))
    }
    let pairs = double(a.rows) * double(a.blocks)
    print("the scores: {score_us:.1f} us a launch, {score_us * 1.0e6lf / pairs:.1f} ps a (row, block), {pairs * double(nh * hs) / score_us / 1.0e6lf:.1f}e12 products a second\n")
    selection_times(s, fixed_array(dscore, dtok, dmask, dlist, dscr), pa, parts, a.reps, pairs)
    for (b in fixed_array(p8, dq, dqf, dtok, dscore, dmask, dlist, dscr)) {
        cuda_mem_free(b)
    }
    delete kf
    delete k8
    delete qf
    delete q16
    delete no_toks
    return 0
}
