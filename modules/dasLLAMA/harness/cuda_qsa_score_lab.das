options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options persistent_heap
options _dasllama_internal = true

// The indexer's scores at a served step's shape, timed on the CUDA home over synthetic planes: `rows` token rows, each
// scoring the `seen` pooled keys of its own region, over `layers` key planes taken in turn - a launch then reads keys no
// launch near it left in the card's cache, as a token step's indexer layers do. Microseconds a launch, the best of the
// chains, by the stamp - the keys as halves, the keys as FP8 bytes - at the asked `seen`, at a row that sees one
// workgroup's blocks (the launch's floor) and at a row that sees every block its context can reach - and for the FP8 keys
// by the launch: a row's whole score plane, or the context's blocks alone.
//
//   DASLLAMA_GPU=1 DASLLAMA_CUDA=1 bin/daslang -jit modules/dasLLAMA/harness/cuda_qsa_score_lab.das -- [--seen 7000] [--rows 16]

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_classes
require dasllama/dasllama_gpu_kernels_common   // GkQsaArgs, QSA_TOK_WORDS
require dasllama/dasllama_convert   // cvt_f32_to_f16_sat_array
require dasllama/dasllama_math   // reserve_resize
require daslib/fp4_cvt   // f32_to_ue4m3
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
    seen : int = 7000
    @clarg_doc = "Blocks a row's context can reach: the third form launches these alone"
    ctx_blocks : int = 8192
    @clarg_doc = "Key planes a timed chain takes in turn"
    layers : int = 10
    @clarg_doc = "Launches a timed chain"
    reps : int = 40
    @clarg_short = "h"
    @clarg_doc = "Show this help and exit"
    help : bool
}

//! the pooled keys of every region of every layer, one region's hashed keys copied to each: as halves and as FP8 bytes
def private score_key_planes(a : Args; var s : void?) : tuple<halves : uint64; bytes : uint64> {
    let hs = 128
    var kf <- hashed_plane(int64(a.cap * hs), 1.0, 7u)
    var k8 <- [for (v in kf); uint8(f32_to_ue4m3(abs(v)) | ((float_bits_to_uint(v) >> 31u) << 7u))]
    var k16 <- cvt_f32_to_f16_sat_array(kf)
    let region16 = buf_upload(k16, s)
    let region8 = buf_upload(k8, s)
    let region = long_length(kf)
    let slots = int64(a.layers * a.rows)
    let p16 = cud_dev_zeroed(slots * region * 2l)
    let p8 = cud_dev_zeroed(slots * region)
    for (slot in range64(slots)) {
        cuda_memcpy_dtod(p16 + uint64(slot * region * 2l), region16, uint64(region * 2l), s)
        cuda_memcpy_dtod(p8 + uint64(slot * region), region8, uint64(region), s)
    }
    cud_sync()
    cuda_mem_free(region16)
    cuda_mem_free(region8)
    delete kf
    delete k8
    delete k16
    return (halves = p16, bytes = p8)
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
        print_help(get_command_info(type<Args>), "cuda_qsa_score_lab")
        return 0
    }
    let counts_ok = a.rows >= 1 && a.layers >= 1 && a.reps >= 1 && a.seen >= 1 && a.seen <= a.cap && a.ctx_blocks >= 1 && a.ctx_blocks <= a.cap
    if (a.cap <= 0 || a.cap % int(QSA_CAP_STEP) != 0 || !counts_ok) {
        print("--cap is a positive multiple of {QSA_CAP_STEP} blocks, the step a row's score blocks come in; --seen and --ctx-blocks are 1 .. --cap; --rows, --layers and --reps are positive\n")
        return 2
    }
    if (!cud_init()) {
        print("no CUDA device\n")
        return 1
    }
    if (!(ensure_qsa_score_heads_cls() && ensure_qsa_score_heads_f8_cls() && ensure_qsa_score_mma_cls())) {
        print("kernels refused: {cuda_last_error()}\n")
        return 1
    }
    let hs = 128
    let nh = 4
    let prow = hs + nh * hs
    let ratio = 4
    var s = g_cud.stream
    let region_elems = int64(a.cap * hs)
    let planes = score_key_planes(a, s)
    let p16 = planes.halves
    let p8 = planes.bytes
    var yf <- hashed_plane(int64(a.rows * prow), 1.0, 91u)
    let dy = buf_upload(yf, s)
    let dscore = buf_fill(a.rows * a.cap, 0u, s)
    let wgs = int64((a.rows * a.cap * int(QSA_SCORE_HEAD_LANES) + 255) / 256)
    print("{a.rows} rows of {a.cap} blocks, {nh} heads of {hs}, {a.layers} key planes in turn, {wgs} workgroups a launch\n")
    for (seen in fixed_array(a.seen, 64, min(a.ctx_blocks, a.cap))) {
        var toks : array<uint>
        toks |> resize(a.rows * int(QSA_TOK_WORDS))
        for (r in range(a.rows)) {
            toks[r * int(QSA_TOK_WORDS)] = uint(seen * ratio - 1)   // the row's position: it sees exactly `seen` blocks
            toks[r * int(QSA_TOK_WORDS) + 3] = uint(r)              // ... of its own region
        }
        let dtok = buf_upload(toks, s)
        let names = fixed_array("halves", "FP8 bytes", "FP8 bytes, a launch of the context's blocks", "FP8 bytes on the f16 product, a launch of the context's blocks")
        for (form in range(4)) {
            let us = cuda_time_best(a.reps) $(i) {
                var pa = GkQsaArgs(hs = uint(hs), nh = uint(nh), prow = uint(prow), ratio = uint(ratio), cap = uint(a.cap), rows = uint(a.rows), wtok = 1u,
                    treg = 1u, mir_units = 1u, pstride = uint(region_elems), pbase = uint(int64(i % a.layers) * int64(a.rows) * region_elems), wscale = 1.0 / sqrt(float(hs)))
                if (form == 0) {
                    enc_qsa_score_heads_cls(s, fixed_array(dy, dtok, p16, dscore), pa, wgs)
                } elif (form == 1) {
                    enc_qsa_score_heads_f8_cls(s, fixed_array(dy, dtok, p8, dscore), pa, wgs)
                } elif (form == 2) {
                    enc_qsa_score_heads_f8_cls(s, fixed_array(dy, dtok, p8, dscore), pa, int64(a.rows * ((min(a.ctx_blocks, a.cap) + 63) / 64)))
                } else {
                    enc_qsa_score_mma_cls(s, fixed_array(dy, dtok, p8, dscore), pa, int64(a.rows * ((min(a.ctx_blocks, a.cap) + int(QSA_SCORE_MMA_KEYS) - 1) / int(QSA_SCORE_MMA_KEYS))))
                }
            }
            print("{seen} seen blocks a row, the keys as {names[form]}: {us:.1f} us a launch\n")
        }
        cuda_mem_free(dtok)
        delete toks
    }
    for (b in fixed_array(p16, p8, dy, dscore)) {
        cuda_mem_free(b)
    }
    delete yf
    return 0
}
