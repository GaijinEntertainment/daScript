options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options persistent_heap
options _dasllama_internal = true

// The indexer's selection at a served step's shape, timed on the CUDA home over synthetic scores: `rows` rows of a plane of
// `cap` blocks, each seeing `seen` of them, the `keep` best kept. Microseconds a launch, the best of the chains, by the
// stamp - a bit a pass, two bits a pass, the histogram, the histogram on 1,024 threads - and for rows that keep every seen block, which search no bar: the
// launch's floor.
//
//   DASLLAMA_GPU=1 DASLLAMA_CUDA=1 bin/daslang -jit modules/dasLLAMA/harness/cuda_qsa_select_lab.das -- [--seen 4000] [--keep 512]

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_classes
require dasllama/dasllama_gpu_kernels_common   // GkQsaArgs, QSA_TOK_WORDS
require dasllama/dasllama_math   // reserve_resize
require daslib/clargs
require _cuda_time   // cuda_time_best, hashed
require math

[CommandLineArgs]
struct Args {
    @clarg_doc = "Rows a launch"
    rows : int = 16
    @clarg_doc = "Blocks a row's scores hold"
    cap : int = 16384
    @clarg_doc = "Blocks a row sees"
    seen : int = 4000
    @clarg_doc = "Blocks a row keeps"
    keep : int = 512
    @clarg_doc = "Launches a timed chain"
    reps : int = 64
    @clarg_short = "h"
    @clarg_doc = "Show this help and exit"
    help : bool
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
        print_help(get_command_info(type<Args>), "cuda_qsa_select_lab")
        return 0
    }
    let counts_ok = a.rows >= 1 && a.reps >= 1 && a.seen >= 1 && a.seen <= a.cap && a.keep >= 1 && a.keep <= a.cap
    if (a.cap <= 0 || a.cap % int(QSA_CAP_STEP) != 0 || !counts_ok) {
        print("--cap is a positive multiple of {QSA_CAP_STEP} blocks, the step a row's score blocks come in; --seen and --keep are 1 .. --cap; --rows and --reps are positive\n")
        return 2
    }
    if (!cud_init()) {
        print("no CUDA device\n")
        return 1
    }
    if (!(ensure_qsa_select_cls() && ensure_qsa_select_pairs_cls() && ensure_qsa_select_hist_cls() && ensure_qsa_select_wide_cls())) {
        print("kernels refused: {cuda_last_error()}\n")
        return 1
    }
    let ratio = 4
    var s = g_cud.stream
    var sc <- hashed_plane(int64(a.rows * a.cap), 1.0, 3u)
    for (v in sc) {
        v = abs(v)   // a score is never negative
    }
    let dsc = buf_upload(sc, s)
    let dmask = buf_fill(a.rows * a.cap / 32, 0u, s)
    let lw = (a.keep + 2 + 15) / 16 * 16   // a row's pick list: its count, its kept blocks, its tail block
    let dlist = buf_fill(a.rows * lw, 0u, s)
    print("{a.rows} rows of {a.cap} blocks, keep {a.keep}\n")
    for (seen in fixed_array(a.seen, a.keep)) {
        var toks : array<uint>
        toks |> resize(a.rows * int(QSA_TOK_WORDS))
        for (r in range(a.rows)) {
            toks[r * int(QSA_TOK_WORDS)] = uint(seen * ratio - 1)   // the row's position: it sees exactly `seen` blocks
        }
        let dtok = buf_upload(toks, s)
        let bufs = fixed_array(dsc, dtok, dmask)
        var pa = GkQsaArgs(ratio = uint(ratio), keep = uint(a.keep), cap = uint(a.cap), rows = uint(a.rows), wtok = 1u, lw = uint(lw))
        let names = fixed_array("a bit a pass", "two bits a pass", "the histogram", "the histogram on 1,024 threads, the pick lists written too")
        for (form in range(4)) {
            let us = cuda_time_best(a.reps) $(_i) {
                if (form == 0) {
                    enc_qsa_select_cls(s, bufs, pa, int64(a.rows))
                } elif (form == 1) {
                    enc_qsa_select_pairs_cls(s, bufs, pa, int64(a.rows))
                } elif (form == 2) {
                    enc_qsa_select_hist_cls(s, bufs, pa, int64(a.rows))
                } else {
                    enc_qsa_select_wide_cls(s, fixed_array(dsc, dtok, dmask, dlist), pa, int64(a.rows))
                }
            }
            print("{seen} seen blocks a row, {names[form]}: {us:.1f} us a launch\n")
        }
        cuda_mem_free(dtok)
        delete toks
    }
    cuda_mem_free(dsc)
    cuda_mem_free(dmask)
    cuda_mem_free(dlist)
    delete sc
    return 0
}
