options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options persistent_heap
options _dasllama_internal = true

// A routed layer's token router at a served step's shape, timed on the CUDA home over synthetic planes: `ne` expert rows of
// `dim` halves against `rows` token rows, over `layers` routers taken in turn - a dispatch then reads rows no dispatch near
// it left in the card's cache, as a token step's forty routed layers do. Microseconds a step's router, the best of the
// chains, by the form: the eight-column tile's launches, the token router's one launch, and the rows rounded to halves
// then the f16 tensor tile's product (the prompt window's pair).
//
//   DASLLAMA_GPU=1 DASLLAMA_CUDA=1 bin/daslang -jit modules/dasLLAMA/harness/cuda_router_lab.das -- [--ne 256] [--rows 16] [--layers 40]

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_classes
require dasllama/dasllama_gpu_kernels_common   // GkRouterArgs
require dasllama/dasllama_gpu_kernels_discrete   // GEMV_COL_TILE
require dasllama/dasllama_gpu_math   // each_col_tile
require dasllama/dasllama_convert   // cvt_f32_to_f16_sat_array
require dasllama/dasllama_math   // reserve_resize
require daslib/clargs
require _cuda_time   // cuda_time_best, hashed
require math

[CommandLineArgs]
struct Args {
    @clarg_doc = "Expert rows a router"
    ne : int = 256
    @clarg_doc = "A row's width"
    dim : int = 2048
    @clarg_doc = "Token rows a step, 9 to 16"
    rows : int = 16
    @clarg_doc = "Routers a timed chain takes in turn"
    layers : int = 40
    @clarg_doc = "Rounds of the routers a timed chain makes"
    reps : int = 4
    @clarg_short = "h"
    @clarg_doc = "Show this help and exit"
    help : bool
}

def private hashed_plane(n : int64; amp : float; seed : uint) : array<float> {
    var a : array<float>
    a |> reserve_resize(n)
    for (i in range64(n)) {
        a[i] = hashed(uint(i) + seed, amp)
    }
    return <- a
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
        print_help(get_command_info(type<Args>), "cuda_router_lab")
        return 0
    }
    if (!cud_init()) {
        print("no CUDA device\n")
        return 1
    }
    if (!(ensure_router_gemv_half_cls() && ensure_tok_router_half_cls() && ensure_tok_router_half_256_cls() && ensure_tok_router_mma_cls() && ensure_f16_gemm_cm2_cls() && ensure_tower_clamp_cvt_cls())) {
        print("kernels refused: {cuda_last_error()}\n")
        return 1
    }
    let rows = clamp(a.rows, int(GEMV_COL_TILE) + 1, 16)
    let layers = max(a.layers, 1)
    var s = g_cud.stream
    var wh <- hashed_plane(int64(layers) * int64(a.ne) * int64(a.dim), 0.5, 5u)
    var w16 <- cvt_f32_to_f16_sat_array(wh)
    var xh <- hashed_plane(int64(rows) * int64(a.dim), 1.0, 9u)
    let dw = buf_upload(w16, s)
    let dx = buf_upload(xh, s)
    let dlog = buf_fill(rows * a.ne, 0.0, s)
    let bufs = fixed_array(dw, dx, dlog, dx)
    print("{a.ne} expert rows of {a.dim} halves against {rows} token rows, {layers} routers in turn\n")
    let names = fixed_array("eight columns a launch, two launches", "the token router at 512 threads a row", "the token router at 256 threads a row", "the token router on the f16 product")
    for (form in range(4)) {
        let us = cuda_time_best(a.reps * layers) $(i) {
            var pc = GkRouterArgs(ne = uint(a.ne), dim = uint(a.dim), woff = uint((i % layers) * a.ne * a.dim), obase = 0u, ncols = uint(rows))
            if (form == 1) {
                enc_tok_router_half_cls(s, fixed_array(dw, dx, dlog), pc, int64(a.ne))
            } elif (form == 2) {
                enc_tok_router_half_256_cls(s, fixed_array(dw, dx, dlog), pc, int64(a.ne))
            } elif (form == 3) {
                enc_tok_router_mma_cls(s, fixed_array(dw, dx, dlog), pc, int64((a.ne + 15) / 16))
            } else {
                each_col_tile(pc, uint(rows), GEMV_COL_TILE) $ {
                    enc_router_gemv_half_cls(s, bufs, pc, int64(a.ne))
                }
            }
        }
        print("{names[form]}: {us:.1f} us a step's router\n")
    }
    let dxf = buf_fill(rows * a.dim / 2, 0u, s)
    let ust = cuda_time_best(a.reps * layers) $(i) {
        var pcc = gk_f16_rows_args(uint(rows * a.dim))
        enc_tower_clamp_cvt_cls(s, fixed_array(dx, dxf), pcc, rq_wgs(false, int64(rows * a.dim)))
        var pg = F16GemmArgs(n = uint(a.dim), d = uint(a.ne), rows = uint(rows), ystride = uint(a.ne))
        enc_f16_gemm_cm2_cls(s, fixed_array(dw + uint64((i % layers) * a.ne * a.dim) * 2ul, dxf, dlog), pg, f16_gemm_cm2_wgs(int64(rows), int64(a.ne)))
    }
    print("the rows as halves, then the f16 tile: {ust:.1f} us a step's router\n")
    cuda_mem_free(dxf)
    for (b in [dw, dx, dlog]) {
        cuda_mem_free(b)
    }
    delete wh
    delete w16
    delete xh
    return 0
}
