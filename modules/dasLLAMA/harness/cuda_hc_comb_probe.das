options gen2
options stack = 524288
options persistent_heap
options _dasllama_internal = true

// The hyper-connection scatter (`hc_comb_cls`) on the CUDA home alone, at a prompt window's shape: --rows rows of --hc
// streams of --dim, its three forms - a plain block's rows, a routed block's sums, a routed block's sums with the shared
// expert's row at its sigmoid gate. Microseconds a launch on the host wall, the best of five chains of --reps launches:
// what the kernel costs with nothing queued ahead of it.
//
//   bin/daslang -jit modules/dasLLAMA/harness/cuda_hc_comb_probe.das -- [--rows 4090] [--dim 2560] [--hc 4] [--reps 20]

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_classes
require dasllama/dasllama_gpu_kernels_common   // GkHcCombArgs
require _cuda_time                             // cuda_time_best
require daslib/clargs
require math

[CommandLineArgs]
struct Args {
    @clarg_doc = "The window's rows"
    rows : int = 4090
    @clarg_doc = "The model's width"
    dim : int = 2560
    @clarg_doc = "The streams"
    hc : int = 4
    @clarg_doc = "Launches a timed chain"
    reps : int = 20
    @clarg_doc = "Print this help"
    help : bool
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
        print_help(get_command_info(type<Args>), "cuda_hc_comb_probe")
        return 0
    }
    if (!cud_init()) {
        print("no CUDA device\n")
        return 1
    }
    var s = g_cud.stream
    let hcd = a.hc * a.dim
    let res = buf_fill(a.rows * hcd, 0.5, s)
    let outr = buf_fill(a.rows * a.dim, 0.25, s)
    let inj = buf_fill(a.rows * a.hc, 0.125, s)
    let acc = buf_fill(a.rows * a.dim, 0.75, s)
    let logits = buf_fill(a.rows * 8, 0.1, s)
    let wgs = (int64(hcd) * int64(a.rows) + 255l) / 256l
    if (!ensure_hc_comb_cls()) {
        print("the stamp did not build\n")
        return 1
    }
    for (form in range(3)) {
        var pcc = GkHcCombArgs(dim = uint(a.dim), hc = uint(a.hc), moe_on = form > 0 ? 1u : 0u, sh_on = form > 1 ? 1u : 0u,
            gated = form > 1 ? 1u : 0u, rows = uint(a.rows), row0 = 0u, lstride = 8u)
        let us = cuda_time_best(a.reps) $(_i) {
            enc_hc_comb_cls(s, fixed_array(res, outr, inj, acc, logits), pcc, wgs)
        }
        let name = form == 0 ? "a plain block's rows" : (form == 1 ? "a routed block's sums" : "a routed block's sums and its gated shared row")
        print("hc_comb {a.rows} rows x {a.hc} streams x {a.dim}: {name}: {us} us a launch\n")
    }
    for (b in fixed_array(res, outr, inj, acc, logits)) {
        cuda_mem_free(b)
    }
    return 0
}
