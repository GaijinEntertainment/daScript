options gen2
options persistent_heap
options indenting = 4
options _dasllama_internal = true
options stack = 524288

// The CUDA kernel home's cells: the shared GEMV, GEMM, flash and codec bodies stamped under
// [cuda_kernel] / [cuda_dispatch] against the same CPU oracles the Vulkan cells hold them to.
// Model-free; every cell but the closing leak gate skips without a CUDA device and NVRTC, and the
// per-format cells (the kq cm2 tiles, the kq and per-32 GEMVs, the token-table gathers, the Q8_K
// feeds), the biased act twins, the deltanet family, the rows tensor leaf, the one-launch mixer and
// the mx4 and nv4 FP4 leaves over the expert schedule also skip without the dasVulkan module, whose
// cells carry their oracles and fixtures - the routing cell's bucket-schedule arms register a skip
// of their own there; the rows tensor leaf and the one-launch mixer also skip on a device whose
// tensor rung's stamps do not build (`ensure_q8_rows_mma`, `hc_mix_one_grid_cap`); the FP4 leaves,
// and the nvfp4 K/V cells (the store, the shadow, the decode attention's stamps, the window tiles'
// product stamps) whose stamp's text is an FP4-rung one, also skip on a card below compute
// capability 120 (`FP4_RUNG_SM`), which compiles no kernel for such a text; and the deltanet
// family's chunked form where its stamp does not compile (the compile gate reds that); the n-gram
// gather's table past 4 GiB where the card has no table's bytes free past a GiB, or refuses the
// block; the indexer's selection in parts where `DASLLAMA_CUDA_ALT` has bit 32 clear
// (`CUD_ALT_QSA_SELECT_PARTS`: the driver keeps one workgroup a row) or its five stamps do not load;
// and a far cell - a mirror or a key plane whose rows sit past 4 GiB or 2^32 elements - where the
// card has no room for its plane beside 512 MiB (`far_plane`). The leak gate never skips.

require dastest/testing_boost public
require math
require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_classes
require dasllama/dasllama_cuda_classes_rows   // the rows tensor leaf's family
require dasllama/dasllama_cuda_decode
require daslib/shader_lingua_franca
require _kernel_oracles
require _vk_kq_fixtures
require dasllama/dasllama_gpu_tier
require _compares
require _attn_oracle
require ?vulkan _vkd_oracles   // the kq oracle runs the Vulkan leaves' decodes on the CPU
require dasllama/dasllama_math
require daslib/math_bits   // nolint:STYLE030,LINT019 — the word hashes of the CUDA cells, inside the vulkan arm alone
require daslib/jobque_boost   // the worker-thread cell: a context of its own on another thread
require daslib/fio   // sleep: the wait for a worker context's end to land
require daslib/strings_boost   // split: the arm child's records
require _child_run   // the cache folder knob is read at init: the arm cell's home is a child's
require dasllama/dasllama_kqformat
require dasllama/dasllama_gpu_math   // ue4m3_half_f32 - the nv4 MMQ cell's reference scales
require dasllama/dasllama_gpu_knee   // cud_split_k_tgs: the short-window pick cell pins the knee
require _fp4_feed   // the FP4 feed kernels' CPU oracle
require _mmq_ref   // the MMQ leaves' CPU references, shared with the GEMM race
require _moe_routing_oracles   // the routed block's routing kernels' fixtures and oracles, the Vulkan kernel file's too
require dasllama/dasllama_common   // MoeGate: the routing cells' select oracle takes the softmax router
require dasllama/dasllama_gemm_schema   // nolint:STYLE029,LINT019 — the schedule widths, read only inside the vulkan arm
require dasllama/dasllama_convert   // nolint:STYLE029,LINT019 — the plane converters: the vulkan arm's, the f16 router cell's rows
require dasllama/dasllama_gpu_kernels_discrete
require _kv_codec_oracles
require dasllama/dasllama_kv_dtype
require dasllama/dasllama_env   // the wide flash tile's knob
require daslib/f16_cvt
require daslib/algorithm
require dasllama/dasllama_common

let Y_SENTINEL = 12345.0   //! a row the GEMV never stores keeps it
let private Q8_GEMV_BAR = Bar(rel = 1e-3, poison_of_max = true, poison = 2.0, poison_abs = 1.0)   //! the q8 GEMV and MMQ cells' bar: 1e-3 of the larger magnitude floored at 1
let private TILE_BAR = Bar(kind = BarKind.rel_of_max, rel = 2e-3, abs_floor = 2e-3, poison_of_max = true, poison = 2.0, poison_abs = 1.0)   //! the f16 tiles reassociate: 2e-3 of the plane's largest magnitude floored at 1

//! `nreg` regions of `d` rows, `nb` blocks a row over the ramp scale plane, the activation scales `(i % 5) x 0.125 - 0.25`
def q8_fix(nreg, d, nb : int) : GemvFix {
    var wsh <- ramp_ws_plane(nreg * d * nb)
    return <- gemv_fix(nreg, d, nb, 8, 55u, wsh, nb, 8, 17u, 9u, -0.25, 0.125, 5)
}

//! the device buffers of a fixture in the GEMV classes' binding order, the output under the sentinel
def q8_upload(f : GemvFix; rows : int) : uint64[6] =>
    fixed_array(buf_upload(f.wqh, g_cud.stream), buf_upload(f.wsh, g_cud.stream), buf_upload(f.regs, g_cud.stream), buf_upload(f.xqh, g_cud.stream), buf_upload(f.xsh, g_cud.stream), buf_fill(rows, Y_SENTINEL, g_cud.stream))

def q8_gemv_run(t : T?; nreg, d, nb : int) {
    let n = nb * 32
    let rows = nreg * d
    var f <- q8_fix(nreg, d, nb)
    var y_ref : array<float>
    y_ref |> resize(rows)
    var rec <- [0u, 0u, 1u, 0u]   // one record of one activation row: the regions' weight rows lie end to end
    q8_gemm_oracle(f.wqh, f.wsh, f.xqh, f.xsh, rec, 1, n, rows, y_ref)
    var bufs = q8_upload(f, rows)
    var pc = GemvArgs(n = uint(n), d = uint(d), nreg = uint(nreg), ybase = 0u)
    let before = cud_kernel_coverage_of("q8_gemv_cls_cuda")
    enc_q8_gemv_cls(g_cud.stream, bufs, pc, cud_gemv_wgs(int64(rows), 0u))
    t |> success(cud_sync(), "q8 GEMV n {n} d {d} x {nreg}: the launch completes ({cuda_last_error()})")
    t |> equal(cud_kernel_coverage_of("q8_gemv_cls_cuda"), before + 1, "the census counts the launch")
    var y <- buf_download(bufs[5], rows, type<float>)
    cuda_mem_free(bufs)
    var stale = 0
    for (v in y) {
        if (v == Y_SENTINEL) {
            stale++
        }
    }
    t |> equal(stale, 0, "q8 GEMV n {n} d {d} x {nreg}: every row stored")
    check_rows(t, "q8 GEMV n {n} d {d} x {nreg} vs the CPU oracle", y, y_ref, Q8_GEMV_BAR, 1)
    delete y
    delete y_ref
    delete rec
    delete f
}

let private NAN_HALVES_FILL = 0x7Eu8   //! a fill byte two of which make a half that is a NaN

//! why a stamp of the FP4 tensor rung is absent: the rung, on a card the home arms below it; `absent` on any other
def private fp4_stamp_skip(absent : string) : string {
    return "the FP4 tensor rung needs compute capability {FP4_RUNG_SM}: this card is {g_cud.sm}" if (g_cud.sm > 0 && g_cud.sm < FP4_RUNG_SM)
    return absent
}

[test(description = "The CUDA q8 GEMV class kernel stores every row and matches the CPU q8 oracle within 1e-3 of the larger magnitude on one, two and three interleaved regions with partial blocks, and the launch census counts it.")]
def test_cud_q8_gemv(t0 : T?) {
    t0 |> run("CUDA q8 GEMV class kernel == the CPU oracle") <| @(t : T?) {
        if (!ensure_q8_gemv_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        q8_gemv_run(t, 2, 3, 16)      // the Vulkan cell's shape: six rows, two regions, a partial block
        q8_gemv_run(t, 1, 200, 64)    // many blocks, a partial last one
        q8_gemv_run(t, 3, 5, 8)       // three regions interleaved a row at a time
    }
}

//! the first measurement: the q8 GEMV at a llama-1B projection's shape, event-timed over repeated launches
[test(description = "The q8 GEMV at the llama-1B 2048 x 2048 projection shape matches the CPU oracle on its warm-up launch, then logs a positive event-timed rate over 50 launches.")]
def test_cud_q8_gemv_rate(t0 : T?) {
    t0 |> run("CUDA q8 GEMV at n 2048 d 2048: a rate, logged") <| @(t : T?) {
        if (!ensure_q8_gemv_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        let nb = 64
        let d = 2048
        let n = nb * 32
        var f <- q8_fix(1, d, nb)
        var bufs = q8_upload(f, d)
        var pc = GemvArgs(n = uint(n), d = uint(d), nreg = 1u, ybase = 0u)
        let wgs = cud_gemv_wgs(int64(d), 0u)
        enc_q8_gemv_cls(g_cud.stream, bufs, pc, wgs)   // the warm-up: the first launch pays the context's setup
        t |> success(cud_sync(), "the warm-up completes")
        var y <- buf_download(bufs[5], d, type<float>)
        var y_ref : array<float>
        y_ref |> resize(d)
        var rec <- [0u, 0u, 1u, 0u]
        q8_gemm_oracle(f.wqh, f.wsh, f.xqh, f.xsh, rec, 1, n, d, y_ref)
        check_rows(t, "the warm-up's rows at the rate shape vs the CPU oracle", y, y_ref, Q8_GEMV_BAR, 1)
        delete rec
        delete y_ref
        delete y
        let reps = 50
        let ms = cud_time_ms() {
            for (_i in range(reps)) {
                enc_q8_gemv_cls(g_cud.stream, bufs, pc, wgs)
            }
        }
        let bytes = double(d) * double(n) * (1.0lf + 2.0lf / 32.0lf) + double(n) * (1.0lf + 4.0lf / 32.0lf)
        let per = ms / float(reps)
        let gbs = float(bytes / double(per) / 1.0e6lf)
        to_log(LOG_WARNING, "cuda q8 GEMV n {n} d {d} on {g_cud.name}: {per} ms a launch, {gbs} GB/s of weights\n")
        t |> success(per > 0.0, "the timing reads")
        cuda_mem_free(bufs)
        delete f
    }
}

let TILE_D = 160            //! the tile cells' weight rows: one full 128-tile and a 32-row remainder (the Vulkan cells' shape)
let TILE_ROWS0 = 300        //! the two regions' rows: whole tiles and an edge each
let TILE_ROWS1 = 260

var private g_cud_k16_roundings = 0   //! `cud_k16_roundings`, read once a process

//! how many times this card rounds the l tile's f16 accumulator in one 16-deep step: the q8 l tile over `k16_probe_planes`
[arch(at="../ARCHITECTURE_GPU_SHARED_GEMM.md#cm2-tile-body")]
def private cud_k16_roundings() : int {
    return g_cud_k16_roundings if (g_cud_k16_roundings != 0)
    let d = K16_PROBE_D
    let rows = K16_PROBE_ROWS
    var inscope p <- k16_probe_planes(int(TILE_READ_SLACK))
    let wgs = (rows / 256) * ((d + 127) / 128)
    var inscope sched <- one_region_words(rows, wgs)
    var s = g_cud.stream
    var bufs = fixed_array(buf_upload(p.wq, s), buf_upload(p.ws, s), buf_upload(sched, s), buf_upload(p.xf, s), buf_fill(rows * d, Y_SENTINEL, s))
    var pc = BatchArgs(n = uint(K16_PROBE_K), d = uint(d), map_off = 4u)
    enc_q8_batch_cm2l_cls(s, bufs, pc, int64(wgs))
    cud_sync()
    var inscope y <- buf_download(bufs[4], rows * d, type<float>)
    cuda_mem_free(bufs)
    let read = k16_roundings_of(y)
    g_cud_k16_roundings = read.roundings
    to_log(LOG_WARNING, "cuda home: the l tile sums 2048 + 1 + 1 whole at {read.kept} of {K16_PROBE_K - 2} positions - {read.roundings} rounding(s) of its f16 accumulator a 16-deep step; the accumulation bars scale by it\n")
    return g_cud_k16_roundings
}

//! the l tile's accumulation bar on this card: `TILE_BAR` for one rounding a 16-deep step, twice it for two
def private l_tile_bar() : Bar {
    var bar = TILE_BAR
    bar.rel *= float(cud_k16_roundings())
    return bar
}

//! the cm2 l tile over two regions of activation rows against the f16-feed oracle: `k` the reduction width
[arch(at="../ARCHITECTURE_GPU_SHARED_GEMM.md#cm2-tile-body")]
def q8_cm2l_run(t : T?; k : int; wq_seed, ws_seed, xf_mul, xf_add : uint) {
    let d = TILE_D
    let rows = TILE_ROWS0 + TILE_ROWS1
    var wqh, wsh : array<uint>
    q8_plane(2 * d * (k / 32), 1u, wq_seed, 1u, ws_seed, wqh, wsh)
    var xfh <- ws_plane((rows + int(TILE_READ_SLACK)) * k / 2, xf_mul, xf_add)
    let tail = 2
    var sr <- two_region_sched(TILE_ROWS0, TILE_ROWS1, d * (k / 32), 256, (d + 127) / 128, tail)
    let wgs = sr.wgs
    var sched <- sr.words
    for (w in range(wgs, wgs + tail)) {
        sched[8 + w] = SCHED_NONE
    }
    var y_ref : array<float>
    y_ref |> resize(rows * d)
    q8f16_gemm_oracle(wqh, wsh, xfh, sched, 2, k, d, y_ref)
    let s = g_cud.stream
    var bufs = fixed_array(buf_upload(wqh, s), buf_upload(wsh, s), buf_upload(sched, s), buf_upload(xfh, s), buf_fill(rows * d, Y_SENTINEL, s))
    var pc = BatchArgs(n = uint(k), d = uint(d), map_off = uint(2 * 4))
    enc_q8_batch_cm2l_cls(g_cud.stream, bufs, pc, int64(wgs + tail))
    t |> success(cud_sync(), "q8 cm2 l tile k {k}: the launch completes ({cuda_last_error()})")
    var y <- buf_download(bufs[4], rows * d, type<float>)
    cuda_mem_free(bufs)
    var stale = 0
    for (v in y) {
        if (v == Y_SENTINEL) {
            stale++
        }
    }
    t |> equal(stale, 0, "q8 cm2 l tile k {k}: every row stored")
    check_rows(t, "q8 cm2 l tile k {k} vs the f16-feed oracle", y, y_ref, l_tile_bar(), d)
    delete y
    delete y_ref
    delete sched
    delete xfh
    delete wqh
    delete wsh
}

//! the column `tc`'s tile of format `fmt` split along K through the reduce against the whole-K oracle: one region of `rows` rows
//! against a `d` x `n` plane in `nsplit` 256-aligned chunks, the last short where K does not divide; the s column takes the f16
//! operand bar (`cm_bar`), the l column the tile bar. The chunk depth does not enter either bar: the tiles accumulate in f32
//! (`coopmatWgAcc_f32_64x64`), so a chunk's sum and the reduce's sum of chunks reassociate the same f32 terms (an error of order
//! K . 2^-24 of the sum of magnitudes, under the bars' floor at every K here), and what the bars cover is the operand rounding -
//! every x and w rounded to f16 once, each product within 2^-10 of exact, the same at every depth. The partials plane carries
//! the tile's row footprint past the region (the s tile covers 32 rows at 31, the l tile 256 at 300), sentinel-filled and
//! asserted untouched: a broken row guard writes there before it writes past the buffer
def cm2_split_run(t : T?; tag : string; fmt, tc, rows, d, n, nsplit : int; wqh, wsh : array<uint>; xf_add : uint;
                  oracle : function<(wq : array<uint>; wsu : array<uint>; xf : array<uint>; recs : array<uint>; nrec, n, d : int; var y : array<float>) : void>) {
    let ck = int(cm2_chunk(int64(n), int64(nsplit)))
    t |> success(ck > 0 && ck % 256 == 0 && ck < n, "{tag}: K {n} splits {nsplit} ways in 256-aligned chunks ({ck} deep)")
    return if (ck <= 0)
    let cols = tc == CUD_CM2_TC_S ? 32 : 256
    let rows_pad = ((rows + cols - 1) / cols) * cols
    let slack = (rows_pad - rows) * d
    var xfh <- ws_plane((rows + int(TILE_READ_SLACK)) * n / 2, 3u, xf_add)
    let wgs = (rows_pad / cols) * ((d + 127) / 128) * nsplit
    var sched <- one_region_words(rows, wgs)
    var y_ref : array<float>
    y_ref |> resize(rows * d)
    invoke(oracle, wqh, wsh, xfh, sched, 1, n, d, y_ref)
    var s = g_cud.stream
    var bufs = fixed_array(buf_upload(wqh, s), buf_upload(wsh, s), buf_upload(sched, s), buf_upload(xfh, s), buf_fill(rows * d * nsplit + slack, Y_SENTINEL, s))
    let y = buf_fill(rows * d, Y_SENTINEL, s)
    var pc = BatchArgs(n = uint(n), d = uint(d), map_off = 4u, ksplit = uint(ck))
    cud_cm2_enc(fmt, tc, s, bufs, pc, int64(wgs))
    var pr = SkRedArgs(nelem = uint(rows * d), k = uint(nsplit), ybase = 0u)
    enc_splitk_reduce_cls(s, fixed_array(bufs[4], y), pr, splitk_reduce_wgs(int64(rows * d)))
    t |> success(cud_sync(), "{tag} split {nsplit} ways at k {n}: the launches complete ({cuda_last_error()})")
    var got <- buf_download(y, rows * d, type<float>)
    var inscope parts <- buf_download(bufs[4], rows * d * nsplit + slack, type<float>)
    cuda_mem_free(bufs)
    cuda_mem_free(y)
    check_rows(t, "{tag} split {nsplit} ways at k {n} + the reduce vs the whole-K oracle", got, y_ref, tc == CUD_CM2_TC_S ? cm_bar(y_ref) : l_tile_bar(), d)
    if (slack > 0) {
        var inscope kept <- [for (_i in range(slack)); Y_SENTINEL]
        check_exact(t, "{tag} split {nsplit} ways: the {rows_pad - rows} rows of the tile's footprint past the region keep the partials' sentinel", copy_span(parts, rows * d * nsplit, slack), kept)
    }
    delete got
    delete y_ref
    delete sched
    delete xfh
}

//! the q8 tile of column `tc` split along K at `rows` rows: the dense window's split on the l column, the short window's on the s column
def q8_split_run(t : T?; tc, rows, k, nsplit : int) {
    var wqh, wsh : array<uint>
    q8_plane(TILE_D * (k / 32), 1u, 17u, 1u, 991u, wqh, wsh)
    cm2_split_run(t, "q8 cm2 {tc == CUD_CM2_TC_S ? "s" : "l"} tile", int(KqFmt.q8), tc, rows, TILE_D, k, nsplit, wqh, wsh, 5u, @@q8f16_gemm_oracle)
    delete wqh
    delete wsh
}

//! what a worker thread's context saw of the device, carried back without a string (a string crossing contexts is a pointer into the worker's heap)
struct WorkerBind {
    ok : bool
    rebound : bool
    free_ : uint64
    clean : bool
}

//! a worker thread's own context reaches the device: its `[init]` made the device on the creating thread, and the tier's entry
//! gate binds the calling thread at EVERY entry - a ready device's too - so after the thread's binding is dropped the next entry
//! binds again and the free-memory query (the plan's budget) answers as on the main thread; an entry that only answers "ready"
//! leaves the thread unbound and the query reads nothing
[test(description = "A worker thread's context binds the CUDA device at every tier entry: with the thread's binding dropped, the ready device binds again and the free-memory query reads nonzero with the driver's error clear.")]
def test_cud_worker_thread_binds(t0 : T?) {
    t0 |> run("a worker thread's context binds the CUDA device on every entry: dropped from the thread, the ready device binds again and the free-memory query answers") <| @(t : T?) {
        if (!cud_init()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        let main_free = cuda_device_free_memory()
        t |> success(main_free > 0ul, "the main thread reads the device's free memory ({main_free} bytes)")
        var saw = WorkerBind()
        with_channel(1) $(ch) {
            new_thread() <| @capture(= ch) {
                let ok = cud_init()
                cuCtxSetCurrent(null)   // the thread's binding dropped: a ready device's next entry must bind again
                let rebound = cud_init()
                let free_ = cuda_device_free_memory()
                ch |> push_clone(WorkerBind(ok = ok, rebound = rebound, free_ = free_, clean = empty(cuda_last_error())))
                ch |> notify_and_release
            }
            ch |> join()
            ch |> for_each_clone() $(w : WorkerBind#) {
                saw = WorkerBind(ok = w.ok, rebound = w.rebound, free_ = w.free_, clean = w.clean)
            }
        }
        t |> success(saw.ok, "the worker's context initializes the tier")
        t |> success(saw.rebound, "the ready device's entry answers on the unbound thread")
        t |> success(saw.free_ > 0ul && saw.clean, "the worker's thread reads the device's free memory after the rebind ({saw.free_} bytes, the driver's last error {saw.clean ? "clear" : "set"})")
    }
}

[test(description = "The q8 cm2 s tile split two and four ways along K (the last chunk short at K 1280) and reduced matches the whole-K f16-feed oracle at 31 rows, the tile footprint past the region left at the sentinel.")]
def test_cud_q8_cm2s_split(t0 : T?) {
    t0 |> run("CUDA q8 cm2 s-tile split in two and four k chunks + the reduce == the f16-feed CPU oracle: the short window's form") <| @(t : T?) {
        if (!ensure_q8_batch_cm2s_cls() || !ensure_splitk_reduce_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        q8_split_run(t, CUD_CM2_TC_S, 31, 1024, 2)
        q8_split_run(t, CUD_CM2_TC_S, 31, 2048, 4)
        q8_split_run(t, CUD_CM2_TC_S, 31, 1280, 2)   // the last chunk short: 1280 in two 256-aligned shares is 768 and 512
    }
}

//! every format's s column split along K at 31 rows - the short window's form on every plane the window admits - against the
//! format's own oracle: the Vulkan short-split cell's rows (a per-32 row's K off the 256 grid splits in two, its last chunk short)
[test(description = "Every per-format cm2 s column compiles and, split along K at 31 rows and reduced, matches its format's own CPU oracle at the f16 operand bar, the tile footprint past the region left at the sentinel.")]
def test_cud_cm2s_short_split_family(t0 : T?) {
    t0 |> run("CUDA s column split along K under 32 rows == the CPU oracle, every per-format tile row") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q8_batch_cm2s_cls() || !ensure_splitk_reduce_cls()) {
                t |> skip("no CUDA device with NVRTC")
                return
            }
            var tiles <- fmt_tile_rows()
            for (row in tiles) {
                let fmt = int(row.fmt)
                t |> success(cud_cm2_ensure(fmt, CUD_CM2_TC_S), "{row.fmt} s column: the leaf compiles")
                var wqh, wsh : array<uint>
                fmt_tile_planes(row, wqh, wsh)
                cm2_split_run(t, "{row.fmt} s column", fmt, CUD_CM2_TC_S, 31, TILE_CELL_D, row.n, fmt_split_ways(row.n), wqh, wsh, row.xf_add, row.oracle)
                delete wqh
                delete wsh
            }
            delete tiles
        } else {
            t |> skip("dasVulkan not present: the per-format oracles live with the Vulkan cells")
        }
    }
}


[test(description = "The CUDA cm2 pick under 32 rows keeps the s column whole with the split knee off and splits it by the shared rule on it (32x4x256, 32x2x768), while a full 32-row column takes the wave model's pick whatever the knee.")]
def test_cud_short_window_pick(t0 : T?) {
    t0 |> run("the CUDA window pick under the s column's rows: whole off the knee, split by the shared rule on it") <| @(t : T?) {
        if (!ensure_q8_batch_cm2s_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        let saved = cud_split_k_tgs()
        set_cud_split_k_tgs(0l)
        t |> equal(pick_str(cud_cm2_pick(1024l, 31l, 1024l)), "32x1x0", "the short window off its knee: the s column whole - knee 0 leaves those windows whole, never the wave model's split")
        set_cud_split_k_tgs(256l)
        t |> equal(pick_str(cud_cm2_pick(1024l, 31l, 1024l)), "32x4x256", "... on it the shared rule splits the 8-block grid into four 256-deep chunks")
        t |> equal(pick_str(cud_cm2_pick(1024l, 31l, 1536l)), "32x2x768", "a 1536-deep K stops doubling where the next share would leave the 256-wide chunks")
        let full = pick_str(cud_cm2_pick(1024l, 32l, 1024l))
        t |> equal(cud_cm2_pick(1024l, 32l, 1024l).tc, 32l, "a full column is the wave model's whatever the knee: the s column, split by the card's block slots")
        set_cud_split_k_tgs(0l)
        t |> equal(pick_str(cud_cm2_pick(1024l, 32l, 1024l)), full, "... the same pick with the knee off: the short rule stops under 32 rows, the full column is the wave model's")
        set_cud_split_k_tgs(saved)
    }
}

[test(description = "The q8 cm2 l tile split in two K chunks (576 as 512 + 64, and 2048) and reduced matches the whole-K f16-feed oracle at the tile bar over 300 rows, the tile footprint past the region left at the sentinel.")]
def test_cud_q8_cm2l_split(t0 : T?) {
    t0 |> run("CUDA q8 cm2 l-tile split in two k chunks + the reduce == the f16-feed CPU oracle") <| @(t : T?) {
        if (!ensure_q8_batch_cm2l_cls() || !ensure_splitk_reduce_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        q8_split_run(t, CUD_CM2_TC_L, TILE_ROWS0, 576, 2)   // the two-chunk split of the Vulkan cell's K: 512 and 64 deep
        q8_split_run(t, CUD_CM2_TC_L, TILE_ROWS0, 2048, 2)
    }
}

[test(description = "The q8 cm2 l tile over two scheduled regions of 300 and 260 rows at K 576 stores every row and matches the f16-feed CPU oracle within 2e-3 of the plane's largest magnitude.")]
def test_cud_q8_cm2l_batch(t0 : T?) {
    t0 |> run("CUDA q8 cm2 l-tile class kernel == the f16-feed CPU oracle") <| @(t : T?) {
        if (!ensure_q8_batch_cm2l_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        q8_cm2l_run(t, 576, 17u, 991u, 3u, 5u)   // the Vulkan cell's shape: K off the 256 lattice, a 64-deep tail
    }
}

//! the q8 MMQ leaf whole or split in `pieces` and reduced, against the scaled int32-dot reference; a split's first plane misses it
def private q8_mmq_cell(t : T?; k, d, rows, pieces : int) {
    let nb = k / 32
    var wq, ws : array<uint>
    q8_plane(d * nb, 1u, 17u, 1u, 991u, wq, ws)
    var xq <- hashed_words(rows * k / 4, 7u, 3u)
    var xs <- row_fill(rows * nb, 1, 0, 0.125, 0.25, 5)
    let s = g_cud.stream
    var pc = MmqArgs(n = uint(k), d = uint(d), rows = uint(rows))
    var bufs = fixed_array(buf_upload(wq, s), buf_upload(ws, s), buf_upload(xq, s), buf_upload(xs, s), buf_fill(pieces * rows * d, Y_SENTINEL, s))
    let yb = pieces > 1 ? buf_fill(rows * d, Y_SENTINEL, s) : bufs[4]   // a split's reduce lands apart from its partial planes
    if (pieces > 1) {
        pc.ksplit = uint(k / pieces)
        enc_q8_mmq_sk(g_cud.stream, bufs, pc, mmq_wgs(int64(d), int64(rows)) * int64(pieces))
        var pr = SkRedArgs(nelem = uint(rows * d), k = uint(pieces), ybase = 0u)
        enc_splitk_reduce_cls(g_cud.stream, fixed_array(bufs[4], yb), pr, splitk_reduce_wgs(int64(rows * d)))
    } else {
        enc_q8_mmq(g_cud.stream, bufs, pc, mmq_wgs(int64(d), int64(rows)))
    }
    t |> success(cud_sync(), "mmq in {pieces} piece(s): the launches complete ({cuda_last_error()})")
    var y <- buf_download(yb, rows * d, type<float>)
    var part0 <- buf_download(bufs[4], rows * d, type<float>)   // the first piece's plane (the whole product where nothing splits)
    cuda_mem_free(bufs)
    if (pieces > 1) {
        cuda_mem_free(yb)
    }
    var want : array<float>
    want |> resize(rows * d)
    for (tok in range(rows)) {
        for (row in range(d)) {
            var acc = 0.0
            for (blk in range(nb)) {
                var dot = 0
                for (i in range(32)) {
                    let wi = (row * nb + blk) * 32 + i
                    let xi = tok * k + blk * 32 + i
                    let wb = int((wq[wi / 4] >> uint((wi % 4) * 8)) & 255u)
                    let xb = int((xq[xi / 4] >> uint((xi % 4) * 8)) & 255u)
                    dot += (wb >= 128 ? wb - 256 : wb) * (xb >= 128 ? xb - 256 : xb)
                }
                let wsi = row * nb + blk
                let v = unpackHalf2x16(ws[wsi / 2])
                acc += float(dot) * ((wsi & 1) == 0 ? v.x : v.y) * xs[tok * nb + blk]
            }
            want[tok * d + row] = acc
        }
    }
    check_rows(t, pieces > 1 ? "q8 MMQ at K {k} split in {pieces}, reduced, vs the block-scaled reference" : "q8 MMQ vs the block-scaled reference", y, want, Q8_GEMV_BAR, d)
    if (pieces > 1) {
        var far = 0
        var top = 0.0
        for (w in want) {
            top = max(top, abs(w))
        }
        var worst = 0.0
        var worst_at = 0
        for (i in range(rows * d)) {
            let diff = abs(part0[i] - want[i])
            far += diff > Q8_GEMV_BAR.rel * top ? 1 : 0
            if (diff > worst) {
                worst = diff
                worst_at = i
            }
        }
        let worst_elem = element_at(worst_at, Shape(row_width = d))
        to_log(LOG_INFO, "q8 MMQ at K {k} in {pieces}: the first piece's plane alone, {far} of {rows * d} elements past the bar, the largest difference {worst} at {worst_elem}\n")
        t |> success(far > rows * d / 2, "control: the first piece's plane alone is not the product ({far} of {rows * d} elements past the bar, the largest difference {worst} at {worst_elem})")
    }
    delete y
    delete part0
    delete want
    delete wq
    delete ws
    delete xq
    delete xs
}

[test(description = "The MMQ-shaped q8 int8 GEMM at K 768 over 256 weight rows and 256 tokens matches the block-scaled CPU reference (each block's exact int32 dot times its two scales) within 1e-3 of the larger magnitude.")]
def test_cud_q8_mmq(t0 : T?) {
    t0 |> run("CUDA MMQ-shaped q8 GEMM == the block-scaled CPU reference") <| @(t : T?) {
        if (!ensure_q8_mmq()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        q8_mmq_cell(t, 768, 256, 256, 1)   // twelve 64-wide steps, three scale groups of four: the two-deep ring wraps five times
    }
}

[test(description = "Once the CUDA home's device is up, the knee module holds the NVRTC this process compiles with - the version the box's raced picks are checked against")]
def test_cud_live_nvrtc_is_recorded(t : T?) {
    if (!ensure_q8_mmq()) {
        t |> skip("no CUDA device with NVRTC")
        return
    }
    t |> success(cud_live_nvrtc() != 0l, "the device's NVRTC is on record: {cud_live_nvrtc()}")
}

[test(description = "The q8 MMQ leaf with its reduction split among partial planes and reduced matches the block-scaled CPU reference at the leaf's bar: K 2048 in two pieces and in four, and K 1536 in two pieces of 768 (a piece an odd count of the 256-wide pairs of steps one load of a row's weight scales serves), each over 256 weight rows and 256 tokens; the first piece's plane alone is past the bar on most elements.")]
def test_cud_q8_mmq_split(t0 : T?) {
    t0 |> run("CUDA q8 MMQ leaf split in k pieces + the reduce == the block-scaled CPU reference") <| @(t : T?) {
        if (!ensure_q8_mmq_sk() || !ensure_splitk_reduce_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        q8_mmq_cell(t, 2048, 256, 256, 2)
        q8_mmq_cell(t, 2048, 256, 256, 4)
        let odd_k = 1536
        t |> equal(odd_k / 2 % 256, 0, "K {odd_k} in two: a piece of whole 256-wide pairs of steps")
        t |> equal(odd_k / 2 / 256 % 2, 1, "... an odd count of them ({odd_k / 2 / 256})")
        q8_mmq_cell(t, odd_k, 256, 256, 2)
    }
}

//! a UE4M3 scale word of four codes in [0x30, 0x40) - values 0.5 .. 2 at the eighth, every product short and dyadic
def private nv4_test_scale_word(i : int) : uint {
    var w = 0u
    for (s in range(4)) {
        w |= (0x30u + uint((i * 4 + s * 3 + i / 7) % 16)) << uint(s * 8)
    }
    return w
}

//! `units` hashed nv4 device units of 36 words: the scale quads four test strip words a unit
def private nv4_test_units(units : int; mul, add : uint) : array<uint> {
    var wq <- hashed_words(units * 36, mul, add)
    nv4_scale_quads(wq, units) $(i) => nv4_test_scale_word(i)
    return <- wq
}

//! `experts` nv4 expert planes' scale plane of `sbs` superblocks each: the plane's own factor a superblock
def private nv4_expert_site_words(experts, sbs : int; scales : float[3]) : array<uint>
    => <- [for (sb in range(experts * sbs)); float_bits_to_uint(scales[sb / sbs])]

//! the expert cells' slot rows: the buckets' rows interleaved until each count is spent
def private fp4_moe_bucket_idx(counts : int[3]) : array<uint> {
    var left = counts
    var idx : array<uint>
    idx |> reserve(counts[0] + counts[1] + counts[2])
    var r = 0
    while (length(idx) < counts[0] + counts[1] + counts[2]) {
        let e = r % 3
        if (left[e] > 0) {
            idx |> push(uint(e))
            left[e]--
        }
        r++
    }
    return <- idx
}

//! the NVFP4 leaf on the FP4 tensor rung: the nv4 device units (eight nibble quads in the file's pairing, then the sixteen UE4M3 strip codes as four words; the factor a word a unit in the scale plane) against an FP4 feed in the same (k, k + 8) pairing, the reference each element's e2m1 x UE4M3 on both sides under the row scale and the site scale
[test(description = "The NVFP4 MMQ leaf on the FP4 tensor rung over the nv4 device units matches the e2m1 x UE4M3 CPU reference under each token's row scale and the site scale, within 1e-3 of the larger magnitude, at four superblocks a row and at one.")]
def test_cud_nv4_mmq(t0 : T?) {
    t0 |> run("CUDA NVFP4 GEMM on the FP4 tensor rung == the e2m1 x UE4M3 CPU reference under the row scales and the site scale") <| @(t : T?) {
        if (!ensure_nv4_mmq()) {
            t |> skip(fp4_stamp_skip("no CUDA device with NVRTC"))
            return
        }
        for (k in fixed_array(1024, 256)) {   // four superblocks (four steps, the two-deep ring wraps twice), then one: a step with none to read ahead
            let d = 256
            let rows = 256
            let nsb = k / 256
            let site_scale_v = 0.75
            var inscope wq <- nv4_test_units(d * nsb, 1u, 23u)
            var inscope ws <- nv4_expert_site_words(1, d * nsb, fixed_array(site_scale_v, 0.0, 0.0))
            var xq <- hashed_words(rows * k / 8, 5u, 7u)
            var xs : array<uint>
            xs |> resize(rows * k / 64)
            for (i in range(rows * k / 64)) {
                xs[i] = nv4_test_scale_word(i + 3)
            }
            var xr <- [for (tok in range(rows)); 0.5 + 0.125 * float(tok % 7)]
            let s = g_cud.stream
            var bufs = fixed_array(buf_upload(wq, s), buf_upload(ws, s), buf_upload(xq, s), buf_upload(xs, s), buf_upload(xr, s), buf_fill(rows * d, Y_SENTINEL, s))
            var pc = MmqFp4Args(n = uint(k), d = uint(d), rows = uint(rows), wblk = 0u)
            enc_nv4_mmq(g_cud.stream, bufs, pc, mmq_wgs(int64(d), int64(rows)))
            t |> success(cud_sync(), "nv4 mmq k {k}: the launch completes ({cuda_last_error()})")
            var inscope y <- buf_download(bufs[5], rows * d, type<float>)
            cuda_mem_free(bufs)
            var feed <- Fp4Feed(xq <- xq, xsw <- xs, xrs <- xr)
            var inscope want <- [for (i in range(rows * d)); nv4_mmq_ref(wq, feed, k, i / d, i % d, site_scale_v)]
            check_rows(t, "nv4 MMQ on the FP4 rung, k {k}, vs the e2m1 x UE4M3 reference", y, want, Q8_GEMV_BAR, d)
            delete feed
        }
    }
}

//! the Q4_K leaf over the engine's repacked superblocks (element i the low nibble, i + 16 the high; five scale words a superblock) against the GEMV's fold of each block: xs x (d sc dot - dmin mn qsum)
[test(description = "The Q4_K MMQ leaf over four repacked superblocks matches the CPU per-block fold xs x (d sc dot - dmin mn qsum) at the f16 tiles' bar, its min terms f16-staged and folded in two groups of sixteen blocks.")]
def test_cud_k4_mmq(t0 : T?) {
    t0 |> run("CUDA MMQ-shaped Q4_K GEMM == the block-scaled CPU reference") <| @(t : T?) {
        if (!ensure_k4_mmq()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        let k = 1024   // four superblocks: the scale rows hand over three times, the min terms fold in two groups of sixteen blocks
        let d = 256
        let rows = 256
        let nsb = k / 256
        let nb = k / 32
        var wq <- hashed_words(d * nsb * 32, 11u, 5u)   // eight uint4 a superblock
        var ws : array<uint>
        ws |> resize(d * nsb * 5)
        for (sb in range(d * nsb)) {
            ws[sb * 5] = packHalf2x16(float2(0.002 + 0.001 * float(sb % 7), 0.0005 + 0.0003 * float(sb % 5)))
            for (g in range(8)) {
                let sc = uint((sb * 3 + g * 7) % 64)
                let mn = uint((sb * 5 + g * 11) % 64)
                ws[sb * 5 + 1 + g / 4] |= sc << uint((g % 4) * 8)
                ws[sb * 5 + 3 + g / 4] |= mn << uint((g % 4) * 8)
            }
        }
        var xq <- hashed_words(rows * k / 4, 7u, 3u)
        var xs <- row_fill(rows * nb, 1, 0, 0.125, 0.25, 5)
        var xsum <- q8_block_sums(xq, xs, rows, k)
        let s = g_cud.stream
        var bufs = fixed_array(buf_upload(wq, s), buf_upload(ws, s), buf_upload(xq, s), buf_upload(xs, s), buf_fill(rows * d, Y_SENTINEL, s), buf_upload(xsum, s))
        var pc = MmqArgs(n = uint(k), d = uint(d), rows = uint(rows))
        enc_k4_mmq(g_cud.stream, bufs, pc, mmq_wgs(int64(d), int64(rows)))
        t |> success(cud_sync(), "k4 mmq: the launch completes ({cuda_last_error()})")
        let y <- buf_download(bufs[4], rows * d, type<float>)
        cuda_mem_free(bufs)
        let want <- [for (i in range(rows * d)); k4_mmq_ref(wq, ws, xq, xs, k, i / d, i % d)]
        check_rows(t, "k4 MMQ vs the block-scaled reference", y, want, TILE_BAR, d)   // the min terms are f16-staged: the f16 tiles' bar, not the Q8 leaf's per-element one
    }
}

//! one min-term-free superblock leaf over the Q4_K nibble tiling - IQ4_XS (the codebook; a two-word row of d and the scales' bits), Q4_0 (the nibbles less eight; the d-pair row) or IQ4_NL (the codebook; the d-pair row) - against xs x scale x dot a block
def private cud_sb_mmq_run(t : T?; f : KqFmt) {
    let k = 1024   // four superblocks: the scale rows hand over three times
    let d = 256
    let rows = 256
    let nsb = k / 256
    let nb = k / 32
    let two_word_scales = f == KqFmt.iq4xs
    var wq <- hashed_words(d * nsb * 32, 17u, 9u + uint(f))   // eight uint4 a superblock
    var ws <- hashed_words(d * nsb * (two_word_scales ? 2 : 5), 5u, 23u)   // IQ4_XS: the scale bits hashed, d in the first word's low half; else four words of d pairs and a pad
    for (sb in range(d * nsb)) {
        if (two_word_scales) {
            ws[sb * 2] = (ws[sb * 2] & 0xFFFF0000u) | (packHalf2x16(float2(0.002 + 0.001 * float(sb % 7), 0.0)) & 0xFFFFu)
        } else {
            for (j in range(4)) {
                ws[sb * 5 + j] = packHalf2x16(float2(0.002 + 0.001 * float((sb + 2 * j) % 7), 0.0015 + 0.001 * float((sb + 2 * j + 1) % 5)))
            }
            ws[sb * 5 + 4] = 0u
        }
    }
    var xq <- hashed_words(rows * k / 4, 7u, 3u)
    var xs <- row_fill(rows * nb, 1, 0, 0.125, 0.25, 5)
    var s = g_cud.stream
    let bufs = fixed_array(buf_upload(wq, s), buf_upload(ws, s), buf_upload(xq, s), buf_upload(xs, s), buf_fill(rows * d, Y_SENTINEL, s))
    var pc = MmqArgs(n = uint(k), d = uint(d), rows = uint(rows))
    let wgs = mmq_wgs(int64(d), int64(rows))
    var bufs6 = fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], 0ul)
    cud_mmq_enc(int(f), s, bufs6, pc, wgs)
    t |> success(cud_sync(), "{f} mmq: the launch completes ({cuda_last_error()})")
    let y <- buf_download(bufs[4], rows * d, type<float>)
    cuda_mem_free(bufs)
    let want <- [for (i in range(rows * d)); sb_mmq_ref(int(f), wq, ws, xq, xs, k, i / d, i % d)]
    check_rows(t, "{f} MMQ vs the block-scaled reference", y, want, Q8_GEMV_BAR, d)
}

[test(description = "The min-term-free superblock MMQ leaves IQ4_XS, Q4_0 and IQ4_NL at K 1024 each match the block-scaled CPU reference (xs x scale x the block dot) within 1e-3 of the larger magnitude.")]
def test_cud_sb_mmq(t0 : T?) {
    t0 |> run("CUDA MMQ-shaped superblock GEMMs without a min term (IQ4_XS, Q4_0, IQ4_NL) == the block-scaled CPU reference") <| @(t : T?) {
        if (!(ensure_iq4xs_mmq() && ensure_q40_mmq() && ensure_iq4nl_mmq())) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        for (f in [KqFmt.iq4xs, KqFmt.q40, KqFmt.iq4nl]) {
            cud_sb_mmq_run(t, f)
        }
    }
}

//! one per-32 leaf against the engine's own per-32 dequant dotted with the activation quants: Q5_1's m through the f16-staged correction (the f16 tiles' bar), Q4_0, Q5_0 and IQ4_NL per element
def private cud_b32_mmq_run(t : T?; f : KqFmt) {
    let fmt = int(f)
    let k = 1024   // thirty-two blocks a row: the min term's two groups of sixteen
    let d = 256
    let rows = 256
    let nb = k / 32
    let qwords = int(kq_qsb(f) / 4l)
    var wq <- hashed_words(d * nb * qwords, 19u, uint(fmt) * 31u)
    // the scale plane in the format's form: Q5_1 a d | m word a block, the others two d halves a word
    var ws <- (f == KqFmt.q51
        ? [for (b in range(d * nb)); packHalf2x16(float2(0.002 * float(1 + b % 7), 0.001 * float(b % 5) - 0.002))]
        : [for (j in range(d * nb / 2)); packHalf2x16(float2(0.002 * float(1 + (2 * j) % 7), 0.002 * float(1 + (2 * j + 1) % 7)))])
    var xq <- hashed_words(rows * k / 4, 7u, 3u)
    var xs <- row_fill(rows * nb, 1, 0, 0.125, 0.25, 5)
    var xsum <- q8_block_sums(xq, xs, rows, k)
    var s = g_cud.stream
    var bufs = fixed_array(buf_upload(wq, s), buf_upload(ws, s), buf_upload(xq, s), buf_upload(xs, s), buf_fill(rows * d, Y_SENTINEL, s), buf_upload(xsum, s))
    var pc = MmqArgs(n = uint(k), d = uint(d), rows = uint(rows))
    let wgs = mmq_wgs(int64(d), int64(rows))
    cud_mmq_enc(int(f), s, bufs, pc, wgs)
    t |> success(cud_sync(), "{f} mmq: the launch completes ({cuda_last_error()})")
    let y <- buf_download(bufs[4], rows * d, type<float>)
    cuda_mem_free(bufs)
    let kqb <- word_plane_bytes(wq)
    let ksb <- word_plane_bytes(ws)
    let want <- [for (i in range(rows * d)); b32_mmq_ref(f, kqb, ksb, xq, xs, k, i / d, i % d)]
    check_rows(t, "{f} MMQ vs the dequantized reference", y, want, f == KqFmt.q51 ? TILE_BAR : Q8_GEMV_BAR, d)
}

[test(description = "The per-32 MMQ leaves Q5_1, Q4_0, Q5_0 and IQ4_NL match the engine's own per-32 dequant dotted with the activation quants, per element at 1e-3, Q5_1 at the f16 tiles' bar for its f16-staged m term.")]
def test_cud_b32_mmq(t0 : T?) {
    t0 |> run("CUDA MMQ-shaped per-32 GEMMs (Q5_1, Q4_0, Q5_0, IQ4_NL) == the dequantized CPU reference") <| @(t : T?) {
        if (!(ensure_q51_mmq() && ensure_q4032_mmq() && ensure_q5032_mmq() && ensure_iq4nl32_mmq())) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        for (f in [KqFmt.q51, KqFmt.q4032, KqFmt.q5032, KqFmt.iq4nl32]) {
            cud_b32_mmq_run(t, f)
        }
    }
}

//! the elements of `y` from `from` on that no longer hold `Y_SENTINEL`
def private sentinel_misses(y : array<float>; from : int) : int {
    var n = 0
    for (k in range(from, length(y))) {
        n += y[k] == Y_SENTINEL ? 0 : 1
    }
    return n
}

//! one MMQ expert leaf (`MmqT` under `MOE`) over packed buckets of 20, 150 and 300 rows, a bucket its own plane: one under a
//! tile, one whose part-full second tile runs into the next bucket's rows, one whose third does, past the last into the
//! sentinel rows; a mapped leaf reads its token rows in another order through its row map
def private cud_mmq_moe_cell(t : T?; f : KqFmt; k : int) {   // nolint:STYLE037 - one cell: the leaf kind picks the planes and the reference, the launch and compare share them
    let fmt = int(f)
    let d = 256
    let ne = 3
    let nk = 470
    let superblocks = kq_sb(f)
    let nibble_tiled = f == KqFmt.iq4xs   // the integer reference's tiling; the other superblock leaves compare with the dequantized rows
    let nb = k / 32
    let units = superblocks ? d * (k / 256) : d * nb   // an expert plane in the schedule's units: superblocks, or 32-blocks
    var inscope cnts <- [20l, 150l, 300l]
    var inscope row0s <- [0l, 20l, 170l]
    var inscope blks <- [for (e in range(ne)); int64(e * units)]
    let wtiles = int64(d / 128)
    var wgs = 0l
    for (c in cnts) {
        wgs += sched_region_wgs(c, 128l, wtiles)
    }
    var inscope sched : array<uint>
    sched |> resize(4 * ne + int(wgs) + 2)
    let wrote = sched_regions(unsafe(addr(sched[0])), blks, row0s, cnts, 128l, wtiles)
    t |> equal(wrote, wgs, "{f} MMQ expert leaf: the schedule's map is the buckets' tiles")
    sched[4 * ne + int(wgs)] = SCHED_NONE   // two workgroups past the map's bound do nothing
    sched[4 * ne + int(wgs) + 1] = SCHED_NONE
    var inscope wq <- (superblocks ? hashed_words(ne * units * int(kq_dev_qsb(f) / 4l), 17u, 9u + uint(fmt))
        : hashed_words(ne * units * int(kq_qsb(f) / 4l), 19u, uint(fmt) * 31u))
    let row_words = superblocks ? int(kq_dev_ssb(f) / 4l) : 0   // two, or IQ2_S's five: d, then sixteen strip bytes
    var inscope ws <- (superblocks ? hashed_words(ne * units * row_words, 5u, 23u)
        : [for (j in range(ne * units / 2)); packHalf2x16(float2(0.002 * float(1 + (2 * j) % 7), 0.002 * float(1 + (2 * j + 1) % 7)))])
    if (superblocks) {
        let high = nibble_tiled ? 0xFFFF0000u : 0u   // IQ4_XS's scale high bits ride word 0; an iq3 row's word 0 is d alone
        for (sb in range(ne * units)) {
            ws[sb * row_words] = (ws[sb * row_words] & high) | (packHalf2x16(float2(0.002 + 0.001 * float(sb % 7), 0.0)) & 0xFFFFu)
            for (j in range(1, row_words == 5 ? 5 : 1)) {   // IQ2_S's strip bytes in a file's range, 2 ls + 1 <= 31
                ws[sb * 5 + j] &= 0x1F1F1F1Fu
            }
        }
    }
    let xrows = nk + int(TILE_READ_SLACK)
    var inscope xq <- hashed_words(xrows * k / 4, 7u, 3u)
    var inscope xs <- row_fill(xrows * nb, 1, 0, 0.125, 0.25, 5)
    let mapped = cud_mmq_moe_mapped(fmt)
    var inscope rowmap <- [for (b in range(xrows)); uint(mapped && b < nk ? (b * 37 + 11) % nk : b)]
    var s = g_cud.stream
    let yrows = nk + 128
    var bufs = fixed_array(buf_upload(wq, s), buf_upload(ws, s), buf_upload(xq, s), buf_upload(xs, s), buf_fill(yrows * d, Y_SENTINEL, s), buf_upload(sched, s), buf_upload(rowmap, s))
    var pc = MmqArgs(n = uint(k), d = uint(d), map_off = uint(4 * ne))
    cud_mmq_moe_enc(fmt, s, bufs, pc, wgs + 2l)
    t |> success(cud_sync(), "{f} MMQ expert leaf: the launch completes ({cuda_last_error()})")
    var inscope y <- buf_download(bufs[4], yrows * d, type<float>)
    cuda_mem_free(bufs)
    t |> equal(sentinel_misses(y, nk * d), 0, "{f} MMQ expert leaf: the rows past the last bucket keep their sentinel (the store's row guard)")
    y |> resize(nk * d)
    var inscope wq_bytes <- !nibble_tiled ? word_plane_bytes(wq) : array<uint8>()
    var inscope ws_bytes <- !nibble_tiled ? word_plane_bytes(ws) : array<uint8>()
    var inscope wrows <- (superblocks && !nibble_tiled) ? dev_rows_f32(f, wq_bytes, ws_bytes, k, ne * d) : array<float>()
    var inscope want : array<float>
    want |> reserve(nk * d)
    for (b in range(nk)) {
        let e = b < 20 ? 0 : (b < 170 ? 1 : 2)
        for (col in range(d)) {
            let tok = int(rowmap[b])
            let row = e * d + col
            if (nibble_tiled) {
                want |> push(sb_mmq_ref(fmt, wq, ws, xq, xs, k, tok, row))
            } elif (superblocks) {
                want |> push(rows_mmq_ref(wrows, xq, xs, k, tok, row))
            } else {
                want |> push(b32_mmq_ref(f, wq_bytes, ws_bytes, xq, xs, k, tok, row))
            }
        }
    }
    check_rows(t, "{f} MMQ expert leaf at K {k} vs the block-scaled reference (every row of the three buckets)", y, want, Q8_GEMV_BAR, d)
}

[test(description = "The MMQ expert leaves - IQ4_XS and iq3s4 at K 1024 and IQ3_XXS and IQ2_S at K 768, their token rows through a row map, and per-32 IQ4_NL and Q2_0 at K 640, an odd count of k128 steps - over three packed buckets of 20, 150 and 300 rows, a bucket its own plane, match the CPU reference on every bucket row (the dense leaves' integer reference, or the engine's dequant of the device rows for the grid leaves); the rows past the last bucket keep the sentinel.")]
def test_cud_mmq_moe(t0 : T?) {
    t0 |> run("CUDA MMQ leaves over the expert schedule (IQ4_XS, iq3s4, IQ3_XXS, IQ2_S, per-32 IQ4_NL, Q2_0) == the block-scaled CPU reference: packed buckets, part-full tiles, an odd step count, sentinel workgroups") <| @(t : T?) {
        if (!(ensure_iq4xs_mmq_moe() && ensure_iq4nl32_mmq_moe() && ensure_iq3s4_mmq_moe() && ensure_iq3xxs_mmq_moe() && ensure_iq2s_mmq_moe() && ensure_q20_mmq_moe())) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        cud_mmq_moe_cell(t, KqFmt.iq4xs, 1024)
        cud_mmq_moe_cell(t, KqFmt.iq4nl32, 640)
        cud_mmq_moe_cell(t, KqFmt.iq3s4, 1024)
        cud_mmq_moe_cell(t, KqFmt.iq3xxs, 768)
        cud_mmq_moe_cell(t, KqFmt.iq2s, 768)
        cud_mmq_moe_cell(t, KqFmt.q20, 640)
    }
}

//! the FP4 expert leaf on both schedule columns against the CPU reference: buckets of 20, 150, 300 rows packed by the CPU ladder twin (s alone, its tile running into the next bucket; one m and a 22-row s, its tile running into the next bucket; two m and a partial m, the last tile running past the window into a sentinel tail), the pieces' row counts asserted, the m column dispatched before the s one as the window does, so a store past its rows reds the neighbour it lands in or the tail - the store's row guard on both columns; d 320 (its column guard), two sentinel m workgroups; nv4 k 768 under a site scale a plane (a tile reading another plane's factor reds its bucket), mx4 k 2880 (the k tail)
def private fp4_moe_ladder_cell(t : T?; nv4 : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let stamped = nv4 ? ensure_nv4_fp4_mmq_moe() && ensure_nv4_fp4_mmq_moe_s() : ensure_mx4_fp4_mmq_moe() && ensure_mx4_fp4_mmq_moe_s()
        if (!stamped) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        if (g_cud.sm < FP4_RUNG_SM) {
            t |> skip("the FP4 tensor rung needs compute capability {FP4_RUNG_SM}: this card is {g_cud.sm}")
            return
        }
        let n = nv4 ? 768 : 2880
        let nb = n / 32
        let nsb = n / 256
        let d = 320
        let ne = 3
        let wt = (d + 127) / 128
        var idx <- fp4_moe_bucket_idx(fixed_array(20, 150, 300))
        let nk = length(idx)
        let sh = sched_shape(nk, ne, wt, wt)
        let expert_blocks = uint(nv4 ? d * nsb : d * nb)   // the schedule's base in the plane's units: superblocks, or 32-blocks
        let bases = fixed_array(0u, expert_blocks, 0u, expert_blocks, 0u, expert_blocks)
        var inv, s1, s3, s2 : array<uint>
        sched_oracle(idx, ne, wt, wt, sh, bases, inv, s1, s3, s2)
        let piece_rows = "{int(s1[2])} {int(s1[4 + 2])} {int(s1[ne * 4 + 2])} {int(s1[(ne + 1) * 4 + 2])}"
        t |> equal(piece_rows, "20 22 128 300", "the ladder's pieces: s rows of the first two buckets, then the m rows of the last two")
        s1 |> push(SCHED_NONE)   // the m map is the plane's last: two workgroups past its bound
        s1 |> push(SCHED_NONE)
        let site_scales = fixed_array(0.75, 1.5, 1.0)
        var wq <- nv4 ? nv4_test_units(ne * d * nsb, 1u, 23u) : hashed_words(ne * d * nb * 4, 53u, 977u)
        var ws <- nv4 ? nv4_expert_site_words(ne, d * nsb, site_scales) : mx4_scale_words(ne * d * nb)
        let xrows = nk + int(TILE_READ_SLACK)
        var inscope src <- row_fill(xrows * n, 37, 0, 0.09, 4.2, 101)
        var inscope feed <- nv4 ? fp4_feed_rows(src, xrows, n) : mx4_feed_rows(src, xrows, n)
        var s = g_cud.stream
        var bufs = fixed_array(buf_upload(wq, s), buf_upload(ws, s), buf_upload(feed.xq, s), buf_upload(feed.xsw, s), buf_upload(feed.xrs, s), buf_fill((nk + int(SCHED_M_ROWS)) * d, Y_SENTINEL, s), buf_upload(s1, s))
        var pcs = MmqFp4Args(n = uint(n), d = uint(d), rows = 0u, wblk = 0u, map_off = uint(sh.map_off))
        var pcm = MmqFp4Args(n = uint(n), d = uint(d), rows = 0u, wblk = 0u, map_off = uint(sh.map_off_mgu))
        if (nv4) {
            enc_nv4_fp4_mmq_moe(s, bufs, pcm, int64(sh.bound_mgu + 2))
            enc_nv4_fp4_mmq_moe_s(s, bufs, pcs, int64(sh.bound_gu))
        } else {
            enc_mx4_fp4_mmq_moe(s, bufs, pcm, int64(sh.bound_mgu + 2))
            enc_mx4_fp4_mmq_moe_s(s, bufs, pcs, int64(sh.bound_gu))
        }
        let tag = nv4 ? "nv4" : "mx4"
        t |> success(cud_sync(), "{tag} FP4 leaf over the schedule's s and m columns: the launches complete ({cuda_last_error()})")
        var y <- buf_download(bufs[5], (nk + int(SCHED_M_ROWS)) * d, type<float>)
        cuda_mem_free(bufs)
        t |> equal(sentinel_misses(y, nk * d), 0, "{nv4 ? "nv4" : "mx4"} FP4 leaf: the rows past the window's last bucket keep their sentinel (the m tile's row guard)")
        y |> resize(nk * d)
        var starts <- [for (e in range(ne)); bucket_start(idx, e)]
        var want : array<float>
        want |> reserve(nk * d)
        for (b in range(nk)) {
            var e = ne - 1
            while (e > 0 && b < starts[e]) {
                e--
            }
            for (col in range(d)) {
                want |> push(nv4 ? nv4_mmq_ref(wq, feed, n, b, e * d + col, site_scales[e]) : mx4_fp4_mmq_ref(wq, ws, feed, e * int(expert_blocks), n, b, col))
            }
        }
        check_rows(t, "{tag} FP4 leaf over the schedule vs the e2m1 x {nv4 ? "UE4M3" : "UE8M0"} reference (every bucket row of the three buckets)", y, want, Q8_GEMV_BAR, d)
        delete want
        delete y
        delete idx
        delete inv
        delete s1
        delete s3
        delete s2
        delete wq
        delete ws
        delete starts
    } else {
        t |> skip("dasVulkan not present: the schedule oracle lives with the Vulkan cells")
    }
}

[test(description = "The nv4 FP4 expert leaf over the CPU schedule twin's s and m columns (buckets of 20, 150, 300 rows) matches the e2m1 x UE4M3 reference under each expert's site scale, the rows past the window kept at the sentinel.")]
def test_cud_nv4_fp4_mmq_moe(t0 : T?) {
    t0 |> run("CUDA nv4 FP4 leaf over the expert schedule's s and m columns == the e2m1 x UE4M3 reference under each expert's site scale: packed buckets, the row and column guards, sentinel workgroups") <| @(t : T?) {
        fp4_moe_ladder_cell(t, true)
    }
}

[test(description = "The mx4 FP4 expert leaf over the schedule's s and m columns at K 2880 (a k tail) matches the e2m1 x UE8M0 reference on every row of three packed buckets, the rows past the window kept at the sentinel.")]
def test_cud_mx4_fp4_mmq_moe(t0 : T?) {
    t0 |> run("CUDA mx4 FP4 leaf over the expert schedule's s and m columns == the e2m1 x UE8M0 reference: packed buckets, the k tail at 2880, the row and column guards, sentinel workgroups") <| @(t : T?) {
        fp4_moe_ladder_cell(t, false)
    }
}

//! the K-quant cm2 tiles (the shared decode-in-load templates) on the l, m and s columns against the Vulkan cells' per-format oracles,
//! over the Vulkan cells' hashed planes and two regions of activation rows (whole tiles and an edge each)
[test(description = "Every superblock format's kq cm2 tile on the l, m and s columns (mx4 on s and e alone) compiles and matches the Vulkan cells' per-format CPU oracle over two scheduled regions at the coopmat f16-operand bar.")]
def test_cud_kq_cm2_family(t0 : T?) {
    t0 |> run("CUDA kq cm2 l/m/s tiles == the CPU oracle (every superblock format; mx4 on its s and e columns alone)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q8_batch_cm2l_cls()) {
                t |> skip("no CUDA device with NVRTC")
                return
            }
            let d = TILE_CELL_D
            let rows = TILE_CELL_ROWS0 + TILE_CELL_ROWS1
            let tail = 2
            var tiles <- fmt_tile_rows()
            for (row in tiles) {
                let fmt = int(row.fmt)
                var wqh, wsh : array<uint>
                fmt_tile_planes(row, wqh, wsh)
                var xfh <- ws_plane((rows + int(TILE_READ_SLACK)) * row.n / 2, 3u, row.xf_add)
                var tcs <- row.fmt == KqFmt.mx4 ? [CUD_CM2_TC_S, CUD_CM2_TC_E] : [CUD_CM2_TC_L, CUD_CM2_TC_M, CUD_CM2_TC_S]
                for (tc in tcs) {
                    t |> success(cud_cm2_ensure(fmt, tc), "{row.fmt} cm2 tile {tc}: the leaf compiles")
                    let rows_per_wg = tc == CUD_CM2_TC_L ? 256 : (tc == CUD_CM2_TC_S ? 32 : 128)
                    var sr <- two_region_sched(TILE_CELL_ROWS0, TILE_CELL_ROWS1, d * (row.n / row.blk_k), rows_per_wg, (d + 127) / 128, tail)
                    let wgs = sr.wgs
                    var sched <- sr.words
                    for (w in range(wgs, wgs + tail)) {
                        sched[8 + w] = SCHED_NONE
                    }
                    var y_ref : array<float>
                    y_ref |> resize(rows * d)
                    invoke(row.oracle, wqh, wsh, xfh, sched, 2, row.n, d, y_ref)
                    var s = g_cud.stream
                    var bufs = fixed_array(buf_upload(wqh, s), buf_upload(wsh, s), buf_upload(sched, s), buf_upload(xfh, s), buf_fill(rows * d, Y_SENTINEL, s))
                    var pc = BatchArgs(n = uint(row.n), d = uint(d), map_off = uint(2 * 4))
                    cud_cm2_enc(fmt, tc, s, bufs, pc, int64(wgs + tail))
                    let tag = "{row.fmt} cm2 {tc == CUD_CM2_TC_L ? "l" : (tc == CUD_CM2_TC_M ? "m" : (tc == CUD_CM2_TC_S ? "s" : "e"))} tile"
                    t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
                    var y <- buf_download(bufs[4], rows * d, type<float>)
                    cuda_mem_free(bufs)
                    check_rows(t, "{tag} vs the CPU oracle", y, y_ref, cm_bar(y_ref), d)
                    delete y
                    delete y_ref
                    delete sched
                }
                delete tcs
                delete xfh
                delete wqh
                delete wsh
            }
            delete tiles
        } else {
            t |> skip("dasVulkan not present: the per-format oracles live with the Vulkan cells")
        }
    }
}

//! the K-quant decode GEMV family (the shared `KqGemvLeafT` leaves) against the Vulkan cell's CPU oracle, every superblock
//! format at the three lane splits, 256, 512 and 5120 wide - the Vulkan cell's shapes
[test(description = "Every kq GEMV leaf (all 19 superblock formats) compiles and matches the Vulkan cell's CPU oracle at 256, 512 and 5120 wide under the subgroup, 16- and 8-lane row splits, within 2e-3 under a poison control.")]
def test_cud_kq_gemv_family(t0 : T?) {
    t0 |> run("CUDA kq GEMV leaves == the CPU oracle (all 19 formats)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q8_gemv_cls()) {
                t |> skip("no CUDA device with NVRTC")
                return
            }
            let rows_per_region = 3
            let nreg = 2
            let rows = nreg * rows_per_region
            for (fmt in kq_leaf_fmts()) {
                t |> success(cud_gemv_ensure(fmt), "fmt {fmt}: the leaf compiles")
                for (nsb in fixed_array(1, 2, 20)) {
                    let ws_words_n = kq_ws_words(fmt, rows * nsb)
                    var inscope wsh <- kq_ws_plane(fmt, ws_words_n, 1u, uint(fmt) * 13u, rows_per_region * nsb)   //! a region a plane: its own site scale
                    var f <- kq_gemv_fix(fmt, nreg, rows_per_region, nsb, uint(fmt) * 77777u, wsh, nsb, 64, 31u, 5u, 0.5, 0.25, 7)
                    var inscope y_ref <- kq_gemv_oracle(fmt, f.wqh, f.wsh, f.xqh, f.xsh, f.regs, nsb * 256, rows_per_region, nreg)
                    var s = g_cud.stream
                    var bufs = fixed_array(buf_upload(f.wqh, s), buf_upload(f.wsh, s), buf_upload(f.regs, s), buf_upload(f.xqh, s), buf_upload(f.xsh, s), buf_fill(rows, Y_SENTINEL, s))
                    for (lanes_per_row in fixed_array(0u, 16u, 8u)) {
                        cuda_mem_free(bufs[5])
                        bufs[5] = buf_fill(rows, Y_SENTINEL, s)   // a lane split that stores no row leaves the sentinel, not the last split's rows
                        var pc = GemvArgs(n = uint(nsb * 256), d = uint(rows_per_region), nreg = uint(nreg), ybase = 0u, lanes_per_row = lanes_per_row)
                        cud_gemv_cls_enc(fmt, s, bufs, pc, cud_gemv_wgs(int64(rows), lanes_per_row))
                        t |> success(cud_sync(), "fmt {fmt} n {nsb * 256}: the launch completes ({cuda_last_error()})")
                        var inscope y <- buf_download(bufs[5], rows, type<float>)
                        let lanes = lanes_per_row == 0u ? g_cud.subgroup_size : int64(lanes_per_row)
                        check_rows(t, "fmt {fmt} n {nsb * 256} at {lanes} lanes per row vs the CPU oracle", y, y_ref, BAR_APPROX_CTRL, 1)
                    }
                    cuda_mem_free(bufs)
                    delete f
                }
            }
        } else {
            t |> skip("dasVulkan not present: the kq oracle runs its leaves on the CPU")
        }
    }
}

//! the formats this home stamps the fused routed gate-up shell for, and the superblock GEMV over a Q8_0 feed
let private CUD_GU_FMTS = fixed_array(int(KqFmt.k4), int(KqFmt.k5), int(KqFmt.k6), int(KqFmt.iq4xs), int(KqFmt.nv4))

//! one shape of the fused gate-up stamp of `fmt`: `nreg` slots of `d` hidden rows over an `nsb`-superblock feed, a slot a plane;
//! `oracle` holds the gate rows to the CPU oracle too (a shape of few rows: among thousands one cancels to near zero)
def private gu_case(t : T?; fmt, d, nreg, nsb : int; oracle : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let rows = nreg * d
        let nblk = rows / 32
        let n = nsb * 256
        let tag = "{kq_fmt_of_slot(fmt)} gu {nreg} x {d} over {n}"
        var inscope wsh <- kq_ws_plane(fmt, kq_ws_words(fmt, 2 * rows * nsb), 3u, 91u, d * nsb)
        var f <- kq_gemv_fix(fmt, 2 * nreg, d, nsb, 4441u, wsh, nsb, 64, 23u, 17u, 0.5, 0.25, 5)   // the gate stack's slots, then the up stack's
        var inscope rg <- [for (i in range(nreg * 2)); f.regs[i]]
        var inscope ru <- [for (i in range(nreg * 2)); f.regs[nreg * 2 + i]]
        var inscope y_g <- kq_gemv_oracle(fmt, f.wqh, f.wsh, f.xqh, f.xsh, rg, n, d, nreg)
        var s = g_cud.stream
        let bufs = fixed_array(buf_upload(f.wqh, s), buf_upload(f.wsh, s), buf_upload(rg, s), buf_upload(ru, s), buf_upload(f.xqh, s), buf_upload(f.xsh, s),
            buf_fill(rows, Y_SENTINEL, s), buf_fill(rows, Y_SENTINEL, s), buf_fill(rows, Y_SENTINEL, s),
            buf_fill(rows / 4, I8_SENTINEL_BITS, s), buf_fill(nblk, NAN_SENTINEL_BITS, s), buf_fill(rows / 4, I8_SENTINEL_BITS, s), buf_fill(nblk, NAN_SENTINEL_BITS, s),
            buf_fill(16, 0u, s))
        let wq = bufs[0]
        let ws = bufs[1]
        let prg = bufs[2]
        let pru = bufs[3]
        let xq = bufs[4]
        let xs = bufs[5]
        let yg = bufs[6]       // the fused run's gate rows
        let yg2 = bufs[7]      // the split path's gate rows
        let yu = bufs[8]       // ... and its up rows
        let oq = bufs[9]
        let os = bufs[10]
        let oq2 = bufs[11]
        let os2 = bufs[12]
        let none = bufs[13]    // the bias planes and the slot experts a superblock stamp never reads
        var pcg = GemvArgs(n = uint(n), d = uint(d), nreg = uint(nreg), ybase = 0u, lanes_per_row = gemv_lanes_per_row(fmt, int64(n)), act = ACT_GELU)
        cud_gemv_gu_enc(fmt, s, fixed_array(wq, ws, prg, xq, xs, yg, pru, none, none, none, oq, os), pcg, int64(nblk))
        t |> success(cud_sync(), "{tag}: the fused launch completes ({cuda_last_error()})")
        var inscope y <- buf_download(yg, rows, type<float>)
        if (oracle) {
            check_rows(t, "{tag}: the gate rows vs the CPU oracle", y, y_g, BAR_APPROX_CTRL, 1)
        }
        var pc = GemvArgs(n = uint(n), d = uint(d), nreg = uint(nreg), ybase = 0u)
        var pca = ActArgs(nelem = uint(rows), act = ACT_GELU, nblk = uint(nblk))
        cud_gemv_enc(fmt, s, fixed_array(wq, ws, prg, xq, xs, yg2), pc, int64(rows))
        cud_gemv_enc(fmt, s, fixed_array(wq, ws, pru, xq, xs, yu), pc, int64(rows))
        cud_actrq_enc(s, fixed_array(yg2, yu, oq2, os2), false, pca, int64(rows))
        t |> success(cud_sync(), "{tag}: the split path's launches complete ({cuda_last_error()})")
        var inscope y2 <- buf_download(yg2, rows, type<float>)
        let badg = mismatch_exact(y, y2)
        t |> success(badg == 0, "{tag}: the gate rows are the gate GEMV's bit for bit ({badg} of {rows} differ)")
        var inscope q1 <- buf_download(oq, rows / 4, type<uint>)
        var inscope s1 <- buf_download(os, nblk, type<uint>)
        var inscope q2 <- buf_download(oq2, rows / 4, type<uint>)
        var inscope s2 <- buf_download(os2, nblk, type<uint>)
        let unwritten = words_at(q1, I8_SENTINEL_BITS)
        t |> success(unwritten.n == 0, "{tag}: the fused run writes every quant word ({unwritten.n} left at the sentinel, the first at {unwritten.at})")
        let dq = words_differ(q1, q2)
        let dsc = words_differ(s1, s2)
        t |> success(dq.n == 0 && dsc.n == 0, "{tag}: the hidden rows are the split path's word for word ({dq.n} of {rows / 4} quant words and {dsc.n} of {nblk} scales differ, the first at {dq.at} / {dsc.at})")
        cud_actrq_enc(s, fixed_array(yu, yg2, oq2, os2), false, pca, int64(rows))   // the control: the act over the two rows swapped - dots in the thousands, a row and its opposite-signed partner tell the orders apart
        t |> success(cud_sync(), "{tag}: the control's launch completes ({cuda_last_error()})")
        var inscope q3 <- buf_download(oq2, rows / 4, type<uint>)
        let dctl = words_differ(q1, q3)
        t |> success(dctl.n > 0, "{tag}: the act over the up rows in the gate's place differs ({dctl.n} quant words): the word compare tells two hidden rows apart")
        cuda_mem_free(bufs)
        delete f
    }
}

[test(description = "The fused routed gate-up stamp (Q4_K, Q5_K, Q6_K, IQ4_XS, NVFP4) lands its gate rows bit for bit the gate GEMV's - within 2e-3 of the CPU oracle under a poison control at 3 slots of 64 rows - and the activated hidden rows' Q8_0 blocks word for word the split path's (two GEMVs and the act requant) there and at 8 slots of 512, the act over the two rows swapped differing.")]
def test_cud_kq_gemv_gu(t0 : T?) {
    t0 |> run("CUDA fused kq gate + up + act == the split path, its gate rows the CPU oracle") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!(ensure_q8_gemv_cls() && ensure_q8_actrq_cls())) {
                t |> skip("no CUDA device with NVRTC")
                return
            }
            for (fmt in CUD_GU_FMTS) {
                if (!(cud_gemv_gu_fmt(fmt) && cud_gemv_gu_ensure(fmt) && cud_gemv_ensure(fmt))) {
                    t |> failure("{kq_fmt_of_slot(fmt)}: the fused gate-up stamp or its GEMV leaf did not build on a live device")
                    continue
                }
                gu_case(t, fmt, 64, 3, 11, true)    // two blocks a slot over the 26B's routed feed
                gu_case(t, fmt, 512, 8, 8, false)   // the 35B's routed step
            }
        } else {
            t |> skip("dasVulkan not present: the kq oracle runs its leaves on the CPU")
        }
    }
}

//! one width of the superblock GEMV of `fmt` over a Q8_0 feed: two regions of three rows over `nsb` superblocks
def private xb_case(t : T?; fmt, nsb : int) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let d = 3
        let nreg = 2
        let rows = nreg * d
        let n = nsb * 256
        let tag = "{kq_fmt_of_slot(fmt)} over a Q8_0 feed, n {n}"
        var inscope wsh <- kq_ws_plane(fmt, kq_ws_words(fmt, rows * nsb), 1u, uint(fmt) * 13u, d * nsb)
        var f <- kq_gemv_fix(fmt, nreg, d, nsb, uint(fmt) * 77777u, wsh, nsb, 64, 31u, 5u, 0.5, 0.25, 7)
        var inscope xs_eq <- [for (i in range(nsb * 8)); f.xsh[i / 8]]
        var inscope xs_blk <- [for (i in range(nsb * 8)); f.xsh[i / 8] * (0.5 + 0.25 * float(i % 8))]
        var inscope xs_first <- [for (j in range(nsb)); xs_blk[j * 8]]
        var inscope y_ref : array<float>
        y_ref |> resize(rows)
        for (b in range(8)) {   // the oracle a block at a time: every other block's quants zero, the block's own scale the superblock's
            var inscope xq_b <- [for (w, i in f.xqh, count()); (i % 64) / 8 == b ? w : 0u]
            var inscope xs_b <- [for (j in range(nsb)); xs_blk[j * 8 + b]]
            var inscope y_b <- kq_gemv_oracle(fmt, f.wqh, f.wsh, xq_b, xs_b, f.regs, n, d, nreg)
            for (acc, v in y_ref, y_b) {
                acc += v
            }
        }
        var s = g_cud.stream
        let bufs = fixed_array(buf_upload(f.wqh, s), buf_upload(f.wsh, s), buf_upload(f.regs, s), buf_upload(f.xqh, s),
            buf_upload(f.xsh, s), buf_upload(xs_eq, s), buf_upload(xs_blk, s), buf_upload(xs_first, s),
            buf_fill(rows, Y_SENTINEL, s), buf_fill(rows, Y_SENTINEL, s), buf_fill(rows, Y_SENTINEL, s), buf_fill(rows, Y_SENTINEL, s))
        var pc = GemvArgs(n = uint(n), d = uint(d), nreg = uint(nreg), ybase = 0u)
        cud_gemv_enc(fmt, s, fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], bufs[8]), pc, int64(rows))       // the plain leaf over the Q8_K feed
        cud_gemv_xb_enc(fmt, s, fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[5], bufs[9]), pc, int64(rows))    // the same scales a block
        cud_gemv_xb_enc(fmt, s, fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[6], bufs[10]), pc, int64(rows))   // a scale a block
        cud_gemv_enc(fmt, s, fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[7], bufs[11]), pc, int64(rows))      // the control
        t |> success(cud_sync(), "{tag}: the launches complete ({cuda_last_error()})")
        var inscope y_plain <- buf_download(bufs[8], rows, type<float>)
        var inscope y_eq <- buf_download(bufs[9], rows, type<float>)
        var inscope y_blk <- buf_download(bufs[10], rows, type<float>)
        var inscope y_first <- buf_download(bufs[11], rows, type<float>)
        let unstored = sentinel_rows(y_eq)
        t |> success(unstored.n == 0, "{tag}: every row stored ({unstored.n} at the sentinel, the first at {unstored.at})")
        let bad = mismatch_exact(y_eq, y_plain)
        t |> success(bad == 0, "{tag}: under scales equal across each superblock the rows are the plain leaf's bit for bit ({bad} of {rows} differ)")
        check_rows(t, "{tag}: a scale a block vs the CPU oracle summed a block at a time", y_blk, y_ref, BAR_APPROX_CTRL, 1)
        let off = mismatch_approx(y_first, y_blk)
        t |> success(off > 0, "{tag}: the plain leaf under each superblock's first scale sits outside the bar ({off} of {rows} rows): the block scales are read")
        cuda_mem_free(bufs)
        delete f
    }
}

[test(description = "The superblock GEMV over a Q8_0 feed (Q4_K, Q5_K, Q6_K, IQ4_XS, NVFP4) reads a scale a 32-block at 256, 512 and 5120 wide: under scales equal across each superblock its rows are the plain leaf's bit for bit, under scales that differ block to block they match the CPU oracle summed a block at a time within 2e-3 under a poison control, and the plain leaf's rows under a superblock's first scale sit outside that bar.")]
def test_cud_kq_gemv_xb(t0 : T?) {
    t0 |> run("CUDA kq GEMV over a Q8_0 feed == the plain leaf under equal scales, the CPU oracle a block at a time") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q8_gemv_cls()) {
                t |> skip("no CUDA device with NVRTC")
                return
            }
            for (fmt in CUD_GU_FMTS) {
                if (!(cud_gemv_xb_fmt(fmt) && cud_gemv_xb_ensure(fmt) && cud_gemv_ensure(fmt))) {
                    t |> failure("{kq_fmt_of_slot(fmt)}: the Q8_0-feed stamp or the plain leaf did not build on a live device")
                    continue
                }
                for (nsb in fixed_array(1, 2, 20)) {
                    xb_case(t, fmt, nsb)
                }
            }
        } else {
            t |> skip("dasVulkan not present: the kq oracle runs its leaves on the CPU")
        }
    }
}

let private BAR_APPROX_CTRL = Bar(rel = APPROX_REL, poison_of_max = true, poison_abs = 0.5)   //! the Vulkan cells' approximate bar with its poison control

//! the words of two device planes that differ, and the first such word (-1 where none)
def private words_differ(a, b : array<uint>) : tuple<n : int; at : int> {
    var n = 0
    var at = -1
    for (i in range(min(length(a), length(b)))) {
        if (a[i] != b[i]) {
            at = at < 0 ? i : at
            n++
        }
    }
    return (n = n + abs(length(a) - length(b)), at = at)
}

//! the words of `a` equal to `w`, and the first such word (-1 where none)
def private words_at(a : array<uint>; w : uint) : tuple<n : int; at : int> {
    var n = 0
    var at = -1
    for (v, i in a, count()) {
        if (v == w) {
            at = at < 0 ? i : at
            n++
        }
    }
    return (n = n, at = at)
}

//! the words of `got` still holding the sentinel `init` set there - every nonzero word of `init` is one the run writes - and the
//! first such word (-1 where none)
def private sentinels_left(got, init : array<uint>) : tuple<n : int; at : int> {
    var n = 0
    var at = -1
    for (i in range(min(length(got), length(init)))) {
        if (init[i] != 0u && got[i] == init[i]) {
            at = at < 0 ? i : at
            n++
        }
    }
    return (n = n, at = at)
}

//! the rows of `y` still at `Y_SENTINEL`, and the first such row (-1 where none)
def private sentinel_rows(y : array<float>) : tuple<n : int; at : int> {
    var n = 0
    var at = -1
    for (v, i in y, count()) {
        if (v == Y_SENTINEL) {
            at = at < 0 ? i : at
            n++
        }
    }
    return (n = n, at = at)
}

//! the rows tensor leaf's three feed planes for `nc` token rows of `n` - Q8_0 blocks under `q8`, else Q8_K superblocks: every
//! word a feed-writing requant writes at its sentinel (-128 quant bytes, NaN scales and block sums), the token slots past `nc`
//! zero; a Q8_0 feed's block sums all zero, since it writes none
def private feed_planes_filled(n, nc : int; q8 : bool) : tuple<fq : array<uint>; fs : array<uint>; fm : array<uint>> {
    let nb = n / 32
    let units = q8 ? nb : n / 256
    var fq <- [for (_i in range(n * 4)); 0u]
    var fs <- [for (_i in range(units * 16)); 0u]
    var fm <- [for (_i in range(nb * 16)); 0u]
    for (c in range(min(nc, 16))) {
        let slot = int(gk_feed_slot(uint(c)))
        for (blk in range(nb)) {
            for (w in range(8)) {   // a word holds four consecutive quants of one block and token row
                fq[int(gk_feed_byte(uint(blk), uint(c), uint(w * 4))) / 4] = I8_SENTINEL_BITS
            }
            if (!q8) {
                fm[blk * 16 + slot] = NAN_SENTINEL_BITS
            }
        }
        for (u in range(units)) {
            fs[u * 16 + slot] = NAN_SENTINEL_BITS
        }
    }
    return (fq <- fq, fs <- fs, fm <- fm)
}

//! the CPU oracle of the N-column GEMV over `nreg` regions of `d` weight rows (`wregs`: the regions' weight bases at its even
//! words) at `nc` token rows of `n`, the requant's rows `xq` / `xs`: element c x rows + r the dot of weight row r with token row c
def private gemv_n_oracle(fmt : KqFmt; wq, ws, xq : array<uint>; xs : array<float>; wregs : array<uint>; n, d, nreg, nc : int) : array<float> {
    var y : array<float>
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let rows = nreg * d
        if (fmt == KqFmt.q8) {   // the regions' weight rows lie end to end: one record, every token row
            y |> resize(nc * rows)
            var inscope rec <- [0u, 0u, uint(nc), 0u]
            q8_gemm_oracle(wq, ws, xq, xs, rec, 1, n, rows, y)
            return <- y
        }
        y |> reserve(nc * rows)
        for (c in range(nc)) {
            var inscope regs <- [for (i in range(nreg * 2)); (i & 1) == 0 ? wregs[i] : uint(c * (n / 256))]
            var inscope yc <- kq_gemv_oracle(int(fmt), wq, ws, xq, xs, regs, n, d, nreg)
            y |> push_from(yc)
        }
    }
    return <- y
}

//! the bar a GEMV leaf holds to its CPU oracle: the q8 GEMV cells' for Q8_0, the kq family cell's for the superblock formats
def private oracle_bar(fmt : KqFmt) : Bar => fmt == KqFmt.q8 ? Q8_GEMV_BAR : BAR_APPROX_CTRL

//! the N-column GEMV against its one-column form, two NVRTC modules under fast math: either may contract a term's `acc += xs * f`
//! into an FMA, which moves that step by half an ulp of the product and each later partial by its re-rounding - per term at most
//! 2^-23 of the row's largest partial; over a row's n / 32 terms, with a factor of four for a partial past the plane's largest row
def private gemv_fma_bar(n : int) : Bar
    => Bar(kind = BarKind.rel_of_max, rel = float(n / 32) * 4.0 * 1.1920929e-7, poison_of_max = true, poison = 2.0, poison_abs = 1.0)

//! one leaf format's weight planes over `rows` weight rows `n` wide: hashed quant words, and the scale plane - an f16 scale a
//! Q8_0 block (two a word), a superblock format's device scale rows
def private leaf_weight_planes(fmt : KqFmt; n, rows : int; salt : uint) : tuple<wq : array<uint>; ws : array<uint>> {
    let q8 = fmt == KqFmt.q8
    let nb = n / 32
    let nsb = n / 256
    var wq <- (q8 ? hashed_words(rows * nb * 8, 1u, uint(fmt) * salt + 3u) : kq_dev_wq_plane(int(fmt), rows * nsb, 1u, uint(fmt) * salt + 3u))
    var ws <- (q8 ? [for (i in range((rows * nb + 1) / 2)); 0x10001u * (0x2C00u + (uint(i) * 37u) % 0x3FFu)]
        : kq_ws_plane(int(fmt), kq_ws_words(int(fmt), rows * nsb), 1u, uint(fmt) * 13u))
    return (wq <- wq, ws <- ws)
}

//! the routed step's sharing count (`MoeShareT`) over the pick slots' experts `ids`, `nslots` of them asked: the distinct
//! experts and the slots it lands
def private moe_share_count(var s : void?; ids : array<uint>; nslots : int) : tuple<distinct : uint; slots : uint> {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let de = buf_upload(ids, s)
        let ds = buf_fill(2, 0xFFFFFFFFu, s)
        var pc = MoeShareArgs(nslots = uint(nslots))
        enc_moe_share_cls(s, fixed_array(de, ds), pc, 1l)
        cud_sync()
        var inscope w <- buf_download(ds, 2, type<uint>)
        cuda_mem_free(de)
        cuda_mem_free(ds)
        return (distinct = w[0], slots = w[1])
    } else {
        return (distinct = 0u, slots = 0u)
    }
}

[test(description = "The routed step's sharing count lands the distinct experts among a step's pick slots and the slot count: one slot, 64 slots over 13 experts, 256 slots of one expert, 200 slots all distinct, and 300 slots asked counted over the workgroup's 256; one slot moved to a fresh expert counts one more (the control).")]
def test_cud_moe_share(t0 : T?) {
    t0 |> run("CUDA sharing count == the distinct experts among the step's slots") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_moe_share_cls()) {
                t |> skip("no CUDA device with NVRTC")
                return
            }
            var s = g_cud.stream
            for (c in fixed_array((n = 1, m = 1), (n = 64, m = 13), (n = 256, m = 1), (n = 200, m = 1000), (n = 300, m = 1000))) {
                var inscope ids <- [for (i in range(c.n)); uint(i % c.m) * 3u + 5u]
                let got = moe_share_count(s, ids, c.n)
                let counted = min(c.n, int(MOE_SHARE_SLOTS))
                t |> equal(got.distinct, uint(min(c.m, counted)), "{c.n} slots over {c.m} experts: the distinct experts among the {counted} slots counted")
                t |> equal(got.slots, uint(c.n), "{c.n} slots over {c.m} experts: the slots asked land beside the count")
            }
            var inscope ids <- [for (i in range(64)); uint(i % 13) * 3u + 5u]
            ids[63] = 9999u
            t |> equal(moe_share_count(s, ids, 64).distinct, 14u, "the control: one slot on a fresh expert counts one more")
        } else {
            t |> skip("dasVulkan not present: the cell's fixtures are the Vulkan cells'")
        }
    }
}

//! One format's rows tensor leaf at `nc` token rows over `nreg` regions of `d` weight rows, `n` wide (a Q8_0 row whole 32-blocks,
//! its last superblock short where `n` is off 256): the rows requantized on the device by the stamp that writes the leaf's feed
//! beside them (`OUT_FEED`) and held to the CPU oracle, that feed the re-lay's over the same rows word for word, the leaf's rows
//! the N-column GEMV's over the same planes within the approx bar, a row one column off outside it
def private rows_mma_case(t : T?; var s : void?; fmt : KqFmt; n, d, nc : int; nreg : int = 2) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let q8 = fmt == KqFmt.q8
        let leaf_ok = cud_rows_mma_ensure(int(fmt))
        let feed_ok = q8 ? ensure_cls_dn_rq_feed() : ensure_cls_q8k_rq_feed()
        verify(leaf_ok && feed_ok && cud_gemv_ensure(int(fmt)), "a leaf format's stamps must compile on a device that compiled the Q8_0 leaf")
        let nsb = n / 256
        let nb = n / 32
        let xunit = q8 ? 32 : 256
        let wunits = q8 ? nb : nsb                   // the plane units a weight row spans
        var inscope wp <- leaf_weight_planes(fmt, n, nreg * d, 77777u)
        var inscope regs <- [for (i in range(nreg * 2)); (i & 1) == 0 ? uint((i / 2) * d * wunits) : 0u]
        var inscope xf <- row_fill(nc * n, 29, 0, 0.004, 1.9, 977)
        let tag = "the rows leaf, {fmt} at {nc} rows of {n} over {nreg} x {d} weight rows"
        let dwq = buf_upload(wp.wq, s)
        let dws = buf_upload(wp.ws, s)
        let dregs = buf_upload(regs, s)
        let dxf = buf_upload(xf, s)
        let fq_words = n * 4
        let fs_n = (q8 ? nb : nsb) * 16
        let fm_n = nb * 16
        // the producer's feed and the re-lay's, each under the sentinel where the run writes it: a token row past `nc` is zero in both
        var inscope fill <- feed_planes_filled(n, nc, q8)
        var feeds : uint64[2][3]
        for (k in range(2)) {
            feeds[k][0] = buf_upload(fill.fq, s)
            feeds[k][1] = buf_upload(fill.fs, s)
            feeds[k][2] = buf_upload(fill.fm, s)
        }
        let dxq = buf_fill(nc * n / 4, I8_SENTINEL_BITS, s)
        let dxs = buf_fill(nc * n / xunit, NAN_SENTINEL, s)
        var pcq = RqArgs(inbase = 0u, nblk = uint(nc * n / xunit), lo = 0.0, hi = 0.0, feed_units = uint(n / xunit))
        if (q8) {
            enc_cls_dn_rq_feed(s, fixed_array(dxf, dxq, dxs, feeds[0][0], feeds[0][1], feeds[0][2]), pcq, rq_wgs(false, int64(nc * n)))
        } else {
            enc_cls_q8k_rq_feed(s, fixed_array(dxf, dxq, dxs, feeds[0][0], feeds[0][1], feeds[0][2]), pcq, rq_wgs(true, int64(nc * n)))
        }
        cud_rows_mma_relay_enc(int(fmt), s, fixed_array(dxq, dxs, feeds[1][0], feeds[1][1], feeds[1][2]), int64(n), uint(nc))
        let rows = nreg * d
        let y_gemv = buf_fill(nc * rows, Y_SENTINEL, s)
        let y_leaf = buf_fill(nc * rows, Y_SENTINEL, s)
        var pc = GemvArgs(n = uint(n), d = uint(d), nreg = uint(nreg), ybase = 0u, ncols = uint(nc), ystride = uint(rows))
        cud_gemv_enc(int(fmt), s, fixed_array(dwq, dws, dregs, dxq, dxs, y_gemv), pc, int64(rows))
        cud_rows_mma_enc(int(fmt), s, fixed_array(dwq, dws, dregs, feeds[0][0], feeds[0][1], y_leaf, feeds[0][2]), pc, rows_mma_wgs(int64(rows)))
        t |> success(cud_sync(), "{tag}: the launches complete ({cuda_last_error()})")
        let planes = fixed_array("quants", "scales", "block sums")
        let words = fixed_array(fq_words, fs_n, fm_n)
        for (k in range(q8 ? 2 : 3)) {   // a Q8_0 feed carries no sums
            var inscope fa <- buf_download(feeds[0][k], words[k], type<uint>)
            var inscope fb <- buf_download(feeds[1][k], words[k], type<uint>)
            let df = words_differ(fa, fb)
            t |> success(df.n == 0, "{tag}: the feed's {planes[k]} the requant wrote are the re-lay's word for word ({df.n} of {words[k]} differ, the first at {df.at})")
            let left = sentinels_left(fa, k == 0 ? fill.fq : (k == 1 ? fill.fs : fill.fm))
            t |> equal(left.n, 0, "{tag}: every word of the feed's {planes[k]} the requant writes moved off the sentinel ({left.n} left, the first at {left.at})")
            var set = 0
            for (w in fa) {
                set += w != 0u ? 1 : 0
            }
            t |> success(set > 0, "{tag}: the feed's {planes[k]} are written (a plane of zeros would pass the compare)")
        }
        var inscope yg <- buf_download(y_gemv, nc * rows, type<float>)
        var inscope yl <- buf_download(y_leaf, nc * rows, type<float>)
        var inscope xq_h <- buf_download(dxq, nc * n / 4, type<uint>)
        var inscope xs_h <- buf_download(dxs, nc * n / xunit, type<float>)
        float_requant_held(t, "{tag}: the requant's rows", xf, xq_h, xs_h, !q8)
        var inscope y_ref <- gemv_n_oracle(fmt, wp.wq, wp.ws, xq_h, xs_h, regs, n, d, nreg, nc)
        check_rows(t, "{tag}: the N-column GEMV's rows against the CPU oracle", yg, y_ref, oracle_bar(fmt), rows)
        check_rows(t, "{tag}: every row against the N-column GEMV's over the same planes", yl, yg, BAR_APPROX_CTRL, rows)
        if (nc > 1) {   // a leaf that stored its columns one off would land outside the bar
            var inscope shifted <- [for (i in range(nc * rows)); yg[(i + rows) % (nc * rows)]]
            check_exceeds(t, "{tag}: the rows against the GEMV's one token row off (the control)", yl, shifted, BAR_APPROX)
        }
        for (b in [dwq, dws, dregs, dxf, dxq, dxs, y_gemv, y_leaf]) {
            cuda_mem_free(b)
        }
        for (k in range(2)) {
            cuda_mem_free(feeds[k])
        }
    }
}

//! One format's rows tensor leaf past sixteen token rows: `nc` rows of `n` over two regions of `d` weight rows, the rows
//! requantized on the device in one launch that writes every feed set beside them and held to the CPU oracle, then the leaf in tiles of sixteen columns
//! and in tiles of thirty-two (`cud_rows_mma_tiles_enc`), each over feed sets its own re-lay wrote, and once more off the
//! requant's sets. Both forms' rows are the N-column GEMV's over the same planes within the approx bar - the GEMV's the CPU
//! oracle's - a row one column off outside it; the two forms' rows are equal bit for bit, a column's sum taking the same
//! products in the same order in either, and so are the rows read off the requant's sets
def private rows_mma_wide_case(t : T?; var s : void?; fmt : KqFmt; n, d, nc : int) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let q8 = fmt == KqFmt.q8
        let nreg = 2
        verify(cud_rows_mma_ensure32(int(fmt)) && (q8 ? ensure_cls_dn_rq_feed() : ensure_cls_q8k_rq_feed()) && cud_gemv_ensure(int(fmt)),
            "a leaf format's stamps must compile on a device that compiled the Q8_0 leaf")
        let xunit = q8 ? 32 : 256
        let wunits = n / xunit
        var inscope wp <- leaf_weight_planes(fmt, n, nreg * d, 77777u)
        var inscope regs <- [for (i in range(nreg * 2)); (i & 1) == 0 ? uint((i / 2) * d * wunits) : 0u]
        var inscope xf <- row_fill(nc * n, 29, 0, 0.004, 1.9, 977)
        let tag = "the rows leaf past sixteen rows, {fmt} at {nc} rows of {n} over {nreg} x {d} weight rows"
        let dwq = buf_upload(wp.wq, s)
        let dws = buf_upload(wp.ws, s)
        let dregs = buf_upload(regs, s)
        let dxf = buf_upload(xf, s)
        let dxq = buf_fill(nc * n / 4, I8_SENTINEL_BITS, s)
        let dxs = buf_fill(nc * n / xunit, NAN_SENTINEL, s)
        let sets = int(rows_mma_feed_sets(int64(nc)))
        let fb = rows_mma_feed_set_bytes(int64(n))
        let rows = nreg * d
        var feeds : uint64[3][3]   // the re-lay's sets under the sixteen-column tiles, under the thirty-two-column ones, and the requant's own
        var ys : uint64[3]
        for (k in range(3)) {
            feeds[k][0] = buf_fill(sets * int(fb.q) / 4, I8_SENTINEL_BITS, s)
            feeds[k][1] = buf_fill(sets * int(fb.s) / 4, NAN_SENTINEL, s)
            feeds[k][2] = buf_fill(sets * int(fb.m) / 4, NAN_SENTINEL, s)
            ys[k] = buf_fill(nc * rows, Y_SENTINEL, s)
        }
        var pcq = RqArgs(inbase = 0u, nblk = uint(nc * n / xunit), lo = 0.0, hi = 0.0, feed_units = uint(n / xunit))
        let made = fixed_array(dxf, dxq, dxs, feeds[2][0], feeds[2][1], feeds[2][2])   // the rows' quants and every feed set of them, one launch
        if (q8) {
            enc_cls_dn_rq_feed(s, made, pcq, rq_wgs(false, int64(nc * n)))
        } else {
            enc_cls_q8k_rq_feed(s, made, pcq, rq_wgs(true, int64(nc * n)))
        }
        let y_gemv = buf_fill(nc * rows, Y_SENTINEL, s)
        var pc = GemvArgs(n = uint(n), d = uint(d), nreg = uint(nreg), ybase = 0u, ncols = uint(nc), ystride = uint(rows))
        cud_gemv_enc(int(fmt), s, fixed_array(dwq, dws, dregs, dxq, dxs, y_gemv), pc, int64(rows))
        for (k in range(2)) {
            cud_rows_mma_tiles_enc(int(fmt), s, dwq, dws, dregs, dxq, dxs, ys[k], feeds[k], pc, true, k == 1)
        }
        cud_rows_mma_tiles_enc(int(fmt), s, dwq, dws, dregs, dxq, dxs, ys[2], feeds[2], pc, false, true)   // off the sets the requant wrote: no re-lay
        t |> success(cud_sync(), "{tag}: the launches complete ({cuda_last_error()})")
        t |> equal(int(pc.ncols), nc, "{tag}: the tiles leave the site's row count as they found it")
        var inscope yg <- buf_download(y_gemv, nc * rows, type<float>)
        var inscope y16 <- buf_download(ys[0], nc * rows, type<float>)
        var inscope y32 <- buf_download(ys[1], nc * rows, type<float>)
        var inscope ymade <- buf_download(ys[2], nc * rows, type<float>)
        var inscope xq_h <- buf_download(dxq, nc * n / 4, type<uint>)
        var inscope xs_h <- buf_download(dxs, nc * n / xunit, type<float>)
        float_requant_held(t, "{tag}: the requant's rows", xf, xq_h, xs_h, !q8)
        var inscope y_ref <- gemv_n_oracle(fmt, wp.wq, wp.ws, xq_h, xs_h, regs, n, d, nreg, nc)
        check_rows(t, "{tag}: the N-column GEMV's rows against the CPU oracle", yg, y_ref, oracle_bar(fmt), rows)
        check_rows(t, "{tag}: the sixteen-column tiles' rows against the N-column GEMV's", y16, yg, BAR_APPROX_CTRL, rows)
        check_rows(t, "{tag}: the thirty-two-column tiles' rows against the N-column GEMV's", y32, yg, BAR_APPROX_CTRL, rows)
        check_exact(t, "{tag}: the thirty-two-column tiles' rows against the sixteen-column tiles', bit for bit", y32, y16)
        check_exact(t, "{tag}: the leaf off the feed sets the requant wrote beside its rows against the re-lay's rows, bit for bit", ymade, y32)
        var inscope shifted <- [for (i in range(nc * rows)); yg[(i + rows) % (nc * rows)]]
        check_exceeds(t, "{tag}: the thirty-two-column rows against the GEMV's one token row off (the control)", y32, shifted, BAR_APPROX)
        for (b in [dwq, dws, dregs, dxf, dxq, dxs, y_gemv, ys[0], ys[1], ys[2]]) {
            cuda_mem_free(b)
        }
        for (k in range(3)) {
            cuda_mem_free(feeds[k])
        }
    }
}

//! the gate / up act's feed-writing requant at `nc` token rows of `n` - into Q8_K superblocks, or under `q8` into Q8_0 blocks:
//! its rows the plain act requant's word for word and the CPU oracle's, its feed the re-lay's over those rows word for word
def private act_feed_case(t : T?; var s : void?; n, nc : int; q8 : bool = false) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        verify(ensure_q8k_actrq_feed_cls() && ensure_q8k_actrq_cls() && ensure_rows_mma_relay() && ensure_q8_actrq_feed_cls() && ensure_q8_actrq_cls()
            && ensure_rows_mma_relay_q8(), "the act requants' stamps must compile on a device that compiled the leaf")
        let nsb = q8 ? n / 32 : n / 256   // the scale units a row holds: a Q8_0 feed's blocks, a Q8_K feed's superblocks
        var inscope gh <- row_fill(nc * n, 31, 0, 0.004, 1.7, 911)
        var inscope uh <- row_fill(nc * n, 17, 0, 0.003, 1.1, 733)
        let dg = buf_upload(gh, s)
        let du = buf_upload(uh, s)
        let fq_words = n * 4
        let words = fixed_array(fq_words, nsb * 16, (n / 32) * 16)
        var inscope fill <- feed_planes_filled(n, nc, q8)
        var feeds : uint64[2][3]
        var xq, xs : uint64[2]
        for (k in range(2)) {
            feeds[k][0] = buf_upload(fill.fq, s)
            feeds[k][1] = buf_upload(fill.fs, s)
            feeds[k][2] = buf_upload(fill.fm, s)
            xq[k] = buf_fill(nc * n / 4, I8_SENTINEL_BITS, s)
            xs[k] = buf_fill(nc * nsb, NAN_SENTINEL, s)
        }
        var pca = ActArgs(nelem = uint(nc * n), act = ACT_SILU, nblk = uint(nc * nsb), elem0 = 0u, ubase = 0u, feed_units = uint(nsb))
        var pcr = RowsMmaRelayArgs(n = uint(n), ncols = uint(nc))
        if (q8) {
            enc_q8_actrq_feed_cls(s, fixed_array(dg, du, xq[0], xs[0], feeds[0][0], feeds[0][1], feeds[0][2]), pca, rq_wgs(false, int64(nc * n)))
            enc_q8_actrq_cls(s, fixed_array(dg, du, xq[1], xs[1]), pca, rq_wgs(false, int64(nc * n)))
            enc_rows_mma_relay_q8(s, fixed_array(xq[1], xs[1], feeds[1][0], feeds[1][1], feeds[1][2]), pcr, rows_mma_feed_wgs(int64(n)))
        } else {
            enc_q8k_actrq_feed_cls(s, fixed_array(dg, du, xq[0], xs[0], feeds[0][0], feeds[0][1], feeds[0][2]), pca, rq_wgs(true, int64(nc * n)))
            enc_q8k_actrq_cls(s, fixed_array(dg, du, xq[1], xs[1]), pca, rq_wgs(true, int64(nc * n)))
            enc_rows_mma_relay(s, fixed_array(xq[1], xs[1], feeds[1][0], feeds[1][1], feeds[1][2]), pcr, rows_mma_feed_wgs(int64(n)))
        }
        let tag = "the act's feed-writing requant into {q8 ? "Q8_0" : "Q8_K"} at {nc} rows of {n}"
        t |> success(cud_sync(), "{tag}: the launches complete ({cuda_last_error()})")
        var inscope qa <- buf_download(xq[0], nc * n / 4, type<uint>)
        var inscope qb <- buf_download(xq[1], nc * n / 4, type<uint>)
        var inscope sa <- buf_download(xs[0], nc * nsb, type<uint>)
        var inscope sb <- buf_download(xs[1], nc * nsb, type<uint>)
        let dq = words_differ(qa, qb)
        let ds = words_differ(sa, sb)
        t |> success(dq.n == 0 && ds.n == 0,
            "{tag}: its rows and scales are the plain act requant's word for word ({dq.n} quant words differ, the first at {dq.at}; {ds.n} scales, the first at {ds.at})")
        let lq = words_at(qa, I8_SENTINEL_BITS)
        let ls = words_at(sa, NAN_SENTINEL_BITS)
        t |> success(lq.n == 0 && ls.n == 0, "{tag}: every quant and scale word moved off the sentinel ({lq.n} quant words left, the first at {lq.at}; {ls.n} scales, the first at {ls.at})")
        var inscope sf <- buf_download(xs[0], nc * nsb, type<float>)
        var inscope q_ref : array<uint>
        var inscope s_ref : array<float>
        actrq_oracle(gh, uh, nc * n, !q8, ACT_SILU, q_ref, s_ref)
        requant_rows_held(t, "{tag}: its rows", qa, sf, q_ref, s_ref, q8 ? 32 : 256, false)
        let planes = fixed_array("quants", "scales", "block sums")
        for (k in range(q8 ? 2 : 3)) {   // a Q8_0 feed carries no sums
            var inscope fa <- buf_download(feeds[0][k], words[k], type<uint>)
            var inscope fb <- buf_download(feeds[1][k], words[k], type<uint>)
            let df = words_differ(fa, fb)
            t |> success(df.n == 0, "{tag}: the feed's {planes[k]} are the re-lay's word for word ({df.n} of {words[k]} differ, the first at {df.at})")
            let left = sentinels_left(fa, k == 0 ? fill.fq : (k == 1 ? fill.fs : fill.fm))
            t |> equal(left.n, 0, "{tag}: every word of the feed's {planes[k]} the requant writes moved off the sentinel ({left.n} left, the first at {left.at})")
            var set = 0
            for (w in fa) {
                set += w != 0u ? 1 : 0
            }
            t |> success(set > 0, "{tag}: the feed's {planes[k]} are written")
        }
        for (b in [dg, du]) {
            cuda_mem_free(b)
        }
        for (k in range(2)) {
            cuda_mem_free(feeds[k])
            cuda_mem_free(xq[k])
            cuda_mem_free(xs[k])
        }
    }
}

//! One format's N-column GEMV at `nc` token rows over `nreg` regions of `d` weight rows, `n` wide, against its one-column form a
//! token row at a time over the same planes: every row within `gemv_fma_bar` (a column's sum is the one-column form's term for
//! term, each side free to contract a term into an FMA), the one-column rows against the CPU oracle, the rows of the next token
//! row outside the bar as the control. `d` odd leaves a region's last row group short, `nc` past eight a
//! second column tile
def private gemv_n_case(t : T?; var s : void?; fmt : KqFmt; n, d, nc, nreg : int) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        verify(cud_gemv_ensure(int(fmt)), "a format's GEMV stamps must compile on a device that compiled the home's")
        let q8 = fmt == KqFmt.q8
        let nsb = n / 256
        let nb = n / 32
        let xunit = q8 ? 32 : 256
        let wunits = q8 ? nb : nsb
        var inscope wp <- leaf_weight_planes(fmt, n, nreg * d, 55001u)
        let rows = nreg * d
        let tag = "the N-column GEMV, {fmt} at {nc} rows of {n} over {nreg} x {d} weight rows"
        var inscope xf <- row_fill(nc * n, 23, 0, 0.004, 1.9, 977)
        let dwq = buf_upload(wp.wq, s)
        let dws = buf_upload(wp.ws, s)
        let dxf = buf_upload(xf, s)
        let dxq = buf_fill(nc * n / 4, I8_SENTINEL_BITS, s)
        let dxs = buf_fill(nc * n / xunit, NAN_SENTINEL, s)
        var pcq = RqArgs(inbase = 0u, nblk = uint(nc * n / xunit), lo = 0.0, hi = 0.0)
        if (q8) {
            enc_cls_dn_rq(s, fixed_array(dxf, dxq, dxs), pcq, rq_wgs(false, int64(nc * n)))
        } else {
            enc_cls_q8k_rq(s, fixed_array(dxf, dxq, dxs), pcq, rq_wgs(true, int64(nc * n)))
        }
        let y_n = buf_fill(nc * rows, Y_SENTINEL, s)
        let y_1 = buf_fill(nc * rows, Y_SENTINEL, s)
        // the N-column form's regions, then a set a token row: that row's activation units as the regions' x base
        var inscope regs <- [for (i in range((nc + 1) * nreg * 2));
            uint((i & 1) == 0 ? ((i / 2) % nreg) * d * wunits : max(i / (nreg * 2) - 1, 0) * (n / xunit))]
        let dregs = buf_upload(regs, s)
        var pc = GemvArgs(n = uint(n), d = uint(d), nreg = uint(nreg), ybase = 0u, ncols = uint(nc), ystride = uint(rows))
        cud_gemv_enc(int(fmt), s, fixed_array(dwq, dws, dregs, dxq, dxs, y_n), pc, int64(rows))
        for (c in range(nc)) {
            var pc1 = GemvArgs(n = uint(n), d = uint(d), nreg = uint(nreg), ybase = uint(c * rows), ncols = 1u, ystride = 0u)
            cud_gemv_enc(int(fmt), s, fixed_array(dwq, dws, dregs + uint64((c + 1) * nreg * 8), dxq, dxs, y_1), pc1, int64(rows))
        }
        t |> success(cud_sync(), "{tag}: the launches complete ({cuda_last_error()})")
        var inscope yn <- buf_download(y_n, nc * rows, type<float>)
        var inscope y1 <- buf_download(y_1, nc * rows, type<float>)
        let left = sentinel_rows(yn)
        t |> equal(left.n, 0, "{tag}: every row of every token row is written ({left.n} left at the sentinel, the first at {left.at})")
        var inscope xq_h <- buf_download(dxq, nc * n / 4, type<uint>)
        var inscope xs_h <- buf_download(dxs, nc * n / xunit, type<float>)
        var inscope y_ref <- gemv_n_oracle(fmt, wp.wq, wp.ws, xq_h, xs_h, regs, n, d, nreg, nc)
        check_rows(t, "{tag}: the one-column form's rows against the CPU oracle", y1, y_ref, oracle_bar(fmt), rows)
        check_rows(t, "{tag}: every row against the one-column form's", yn, y1, gemv_fma_bar(n), rows)
        var inscope shifted <- [for (i in range(nc * rows)); y1[(i + rows) % (nc * rows)]]
        check_exceeds(t, "{tag}: the rows against the next token row's (the control)", yn, shifted, gemv_fma_bar(n))
        for (b in [dwq, dws, dregs, dxf, dxq, dxs, y_n, y_1]) {
            cuda_mem_free(b)
        }
    }
}

[test(description = "The N-column decode GEMV of Q8_0, Q4_K, Q5_K, Q6_K, NVFP4 and IQ4_XS planes reads the one-column GEMV's rows within one FMA contraction a term (two NVRTC modules under fast math) at 2, 3, 4, 5, 8 and 11 token rows - the four-column stamps, the eight-column ones and a second column tile - over three regions of 21 weight rows (a short last row group) at widths of 512, 2048 and 5120, the one-column rows the CPU oracle's within its bar, the next token row's rows outside the bar as the control.")]
def test_cud_gemv_n_cols(t0 : T?) {
    t0 |> run("CUDA N-column GEMV == the one-column GEMV a token row at a time, within an FMA contraction a term") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!cud_gemv_ensure(int(KqFmt.q8))) {
                t |> skip("no CUDA device with NVRTC")
                return
            }
            var failed <- cud_ensure_all()   // the N-column GEMV stamps have no ensure of their own
            t |> success(empty(failed), "every stamp of the home compiles ({failed})")
            delete failed
            var s = g_cud.stream
            for (fmt in fixed_array(KqFmt.q8, KqFmt.k4, KqFmt.k5, KqFmt.k6, KqFmt.nv4, KqFmt.iq4xs)) {
                for (nc in fixed_array(2, 3, 4, 5, 8, 11)) {
                    gemv_n_case(t, s, fmt, 2048, 21, nc, 3)
                }
                gemv_n_case(t, s, fmt, 512, 21, 4, 3)    // sixteen blocks a row: eight lanes a row group
                gemv_n_case(t, s, fmt, 5120, 7, 8, 2)    // the 27B's width, a whole subgroup a row group
                gemv_n_case(t, s, fmt, 5120, 1, 3, 5)    // one row a region: every group short
            }
        } else {
            t |> skip("dasVulkan not present: the cell's fixtures are the Vulkan cells'")
        }
    }
}

[test(description = "The rows tensor leaf of every format it stamps (nine: Q8_0, Q4_K, Q5_K, Q6_K, NVFP4, Q4_0, IQ4_NL, IQ4_XS, IQ3_S4) reads the N-column GEMV's rows within 2e-3 at 1, 5, 8 and 16 token rows over two regions whose rows a tile straddles - the Q8_0 member also at rows of 2880 over ten regions, of 1056, whose last superblock is short, of 512 and of 256, a block a warp, and of 5120 over 1664 weight rows on its big-plane stamp - the token rows one off outside the bar, the N-column GEMV's rows the CPU oracle's; past sixteen token rows - every format at 24 and 32, the Q8_0, Q4_K and NVFP4 members at 17, 33, 48 and 64, the Q8_0 member at 40 rows of 512 - the leaf in tiles of sixteen columns and in tiles of thirty-two reads the N-column GEMV's rows within the same bar, the two tile forms equal bit for bit, the leaf off the feed sets a requant wrote beside its rows in one launch the same bits, and the rows one token row off outside the bar; the rows a feed-writing requant writes (the float rows', the gate / up act's into Q8_K and into Q8_0) the CPU oracle's at each case's shape - the float rows' Q8_K requant exactly, the others a quant within one step - and the feed it writes beside them is the re-lay's word for word, every word it writes moved off its sentinel.")]
def test_cud_rows_mma(t0 : T?) {
    t0 |> run("CUDA rows tensor leaf == the N-column GEMV, its feed the re-lay's") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q8_rows_mma()) {
                t |> skip("no CUDA device with the tensor rung's NVRTC stamps")
                return
            }
            var failed <- cud_ensure_all()   // the N-column GEMV stamps the cell compares against have no ensure of their own
            t |> success(empty(failed), "every stamp of the home compiles ({failed})")
            delete failed
            var s = g_cud.stream
            var leaves = 0
            for (slot in range(KQ_FMT_COUNT)) {
                continue if (!cud_rows_mma_stamped(slot))
                leaves++
                for (nc in fixed_array(1, 5, 8, 16)) {
                    rows_mma_case(t, s, kq_fmt_of_slot(slot), 2048, 20, nc)   // twenty rows a region: a sixteen-row tile straddles the two, the last is partial
                }
            }
            t |> equal(leaves, 9, "the leaf's formats: Q8_0, Q4_K, Q5_K, Q6_K, NVFP4, Q4_0, IQ4_NL, IQ4_XS and IQ3_S4")
            rows_mma_case(t, s, KqFmt.k4, 5120, 24, 8)   // the 27B's width: twenty superblocks, a warp's blocks past one turn
            rows_mma_case(t, s, KqFmt.q8, 5120, 1664, 8)   // the Q8_0 leaf's big-plane stamp (one scale load a turn): two regions past 16 MB
            rows_mma_case(t, s, KqFmt.q8, 2880, 22, 16, 10)   // gpt-oss's merged q/k/v: ninety blocks - a last superblock of two - over ten regions
            rows_mma_case(t, s, KqFmt.q8, 1056, 20, 8)   // thirty-three blocks, a last superblock of one
            rows_mma_case(t, s, KqFmt.q8, 512, 20, 16)   // the 35B's shared expert width: sixteen blocks, two a warp
            rows_mma_case(t, s, KqFmt.q8, 256, 20, 8)   // the Q8_0 floor: a block a warp
            rows_mma_wide_case(t, s, KqFmt.q8, 512, 20, 40)
            for (slot in range(KQ_FMT_COUNT)) {
                continue if (!cud_rows_mma_stamped(slot))
                for (nc in fixed_array(24, 32)) {
                    rows_mma_wide_case(t, s, kq_fmt_of_slot(slot), 2048, 20, nc)
                }
            }
            for (wide in fixed_array((fmt = KqFmt.q8, n = 5120), (fmt = KqFmt.k4, n = 2048), (fmt = KqFmt.nv4, n = 2048))) {
                for (nc in fixed_array(17, 33, 48, 64)) {   // a lone row past a tile, a tile of thirty-two and one of one, three sets, four
                    rows_mma_wide_case(t, s, wide.fmt, wide.n, 20, nc)
                }
            }
            act_feed_case(t, s, 2048, 8)
            act_feed_case(t, s, 2048, 13)
            act_feed_case(t, s, 2112, 13, true)   // gemma-4-26B's dense hidden: sixty-six Q8_0 blocks a row
        } else {
            t |> skip("dasVulkan not present: the cell's fixtures are the Vulkan cells'")
        }
    }
}

//! a mixer plane of the cell: `leaf_weight_planes`' quants under block scales near `scale`, small enough that the low-rank
//! rows and the gates sit off their activations' flats; a Q4_K plane's dmin at 7.5 d, which centres its weights on zero
def private mix_planes(fmt : KqFmt; n, rows : int; salt : uint; scale : float) : tuple<wq : array<uint>; ws : array<uint>> {
    var wp <- leaf_weight_planes(fmt, n, rows, salt)
    if (fmt == KqFmt.q8) {
        for (w, i in wp.ws, count()) {
            w = f32_to_f16(scale * (1.0 + float(i % 7) * 0.05)) | (f32_to_f16(scale * (1.0 + float(i % 5) * 0.07)) << 16u)
        }
    } else {
        for (sb in range(length(wp.ws) / 5)) {
            wp.ws[sb * 5] = f32_to_f16(scale * (1.0 + float(sb % 7) * 0.05)) | (f32_to_f16(scale * 7.5) << 16u)
        }
    }
    return <- wp
}

//! the mixer forms' bar, of the rows' largest: 1e-2. The one launch quantizes a stream ahead of its norm and the CPU oracle
//! norms and sums in double, so at a rounding tie a feed quant of either lands a step off the chain's and moves that row's
//! outputs; a row with no such quant holds `HC_MIX_TIE_FREE`
let private HC_MIX_BAR = Bar(kind = BarKind.rel_of_max, rel = 1e-2, abs_floor = 1e-2, poison_of_max = true, poison = 2.0, poison_abs = 1.0)
let private HC_MIX_TIE_FREE = 1.0e-4
let private HC_MIX_EPS = 1.0e-6   //! the mixer cells' norm floor

//! a mixer cell's site: its shape, its planes' first units past a lead of other weight rows, its device planes and the host
//! planes they hold - the oracle's operands
struct private HcMixSite {
    dim, hc, lr, nr : int
    head : bool
    up_fmt : KqFmt
    dblk, ublk : int
    dres, dgam, dwij, ddq, dds, duq, dus : uint64
    res, gam, wij : array<float>
    dn_wq, dn_ws, up_wq, up_ws : array<uint>
}

//! the site's planes onto the device: the streams, two sites' gamma and scatter rows with the first NaN (the site reads its
//! own), a Q8_0 down plane and the up plane in `up_fmt`, each behind three other weight rows
def private hc_mix_site(var s : void?; dim, hc, lr, nr : int; head : bool; up_fmt : KqFmt) : HcMixSite {
    let hcd = hc * dim
    let lead = 3
    let upk = up_fmt != KqFmt.q8
    var dn <- mix_planes(KqFmt.q8, hcd, lead + lr, 4111u, 0.0005)
    var up <- mix_planes(up_fmt, lr, lead + hcd, 4222u, (upk ? 0.001 : 0.003) * (256.0 / float(lr)))
    var res <- row_fill(max(nr, 16) * hcd, 31, 7, 0.004, 1.9, 977)
    var gam <- [for (i in range(2 * hcd)); i < hcd ? NAN_SENTINEL : 0.75 + float(i % 53) * 0.01]
    var wij <- [for (i in range(2 * hc * hcd)); i < hc * hcd ? NAN_SENTINEL : (float((i * 7) % 41) - 20.0) * 0.001]
    let dev = fixed_array(buf_upload(res, s), buf_upload(gam, s), buf_upload(wij, s), buf_upload(dn.wq, s), buf_upload(dn.ws, s), buf_upload(up.wq, s), buf_upload(up.ws, s))
    return <- HcMixSite(dim = dim, hc = hc, lr = lr, nr = nr, head = head, up_fmt = up_fmt, dblk = lead * (hcd / 32), ublk = lead * (lr / (upk ? 256 : 32)),
        dres = dev[0], dgam = dev[1], dwij = dev[2], ddq = dev[3], dds = dev[4], duq = dev[5], dus = dev[6],
        res <- res, gam <- gam, wij <- wij, dn_wq <- dn.wq, dn_ws <- dn.ws, up_wq <- up.wq, up_ws <- up.ws)
}

//! `n` float weights of a mixer plane from its unit `unit0`, its rows end to end: a Q8_0 block's quants under its f16 scale, a
//! Q4_K superblock's d sc q - dmin mn off its scale row (d | dmin, the sc bytes, the mn bytes), a block's low nibbles its first
//! sixteen quants
def private mix_plane_weights(fmt : KqFmt; wq, ws : array<uint>; unit0, n : int) : array<float> {
    var w : array<float>
    w |> reserve(n)
    w |> resize(n)
    if (fmt == KqFmt.q8) {
        for (v, i in w, count()) {
            let blk = unit0 + i / 32
            v = float(byte_s8(wq, blk * 32 + i % 32)) * half_at(ws, blk)
        }
        return <- w
    }
    for (v, i in w, count()) {
        let sb = unit0 + i / 256
        let e = i % 256
        let g = e / 32
        let dm = unpackHalf2x16(ws[sb * 5])
        let sh = uint((g % 4) * 8)
        let q = (byte_u8(wq, sb * 128 + g * 16 + e % 16) >> (((e % 32) / 16) * 4)) & 0xF
        v = dm.x * float((ws[sb * 5 + 1 + g / 4] >> sh) & 0xFFu) * float(q) - dm.y * float((ws[sb * 5 + 3 + g / 4] >> sh) & 0xFFu)
    }
    return <- w
}

//! the dot of `n` elements of `a` from `a0` and of `b` from `b0`, in double
def private dot_d(a : array<float>; a0 : int; b : array<float>; b0, n : int) : double {
    var acc = 0.0lf
    for (i in range(n)) {
        acc += double(a[a0 + i]) * double(b[b0 + i])
    }
    return acc
}

//! silu(`lo` / `hc`) of a low-rank sum, in double
def private hc_mix_act(lo : double; hc : int) : float {
    let v = lo / double(hc)
    return float(v * sigmoid_d(v))
}

//! row `r` of the site's streams, each under its rms norm and its gammas in the CPU `rmsnorm`'s (x . inv) . w order
def private hc_mix_normed(c : HcMixSite; r : int) : array<float> {
    let hcd = c.hc * c.dim
    var xn : array<float>
    xn |> resize(hcd)
    for (st in range(c.hc)) {
        let at = r * hcd + st * c.dim
        let inv = float(1.0lf / sqrt(dot_d(c.res, at, c.res, at, c.dim) / double(c.dim) + double(HC_MIX_EPS)))
        for (j in range(c.dim)) {
            xn[st * c.dim + j] = (c.res[at + j] * inv) * c.gam[hcd + st * c.dim + j]
        }
    }
    return <- xn
}

//! A mixer site's CPU oracle in the chain's order, its sums in double: each row's normed streams (`hc_mix_normed`), the scatter
//! dots over them, the normed row on its Q8_0 steps through the down plane, silu(lo / hc) on its Q8_0 steps through the up
//! plane, the streams' mean under the sigmoid of those gates. The block input rows and the logits (none at a head site)
def private hc_mix_oracle(c : HcMixSite) : tuple<xb : array<float>; inj : array<float>> {
    let hcd = c.hc * c.dim
    var inscope wd <- mix_plane_weights(KqFmt.q8, c.dn_wq, c.dn_ws, c.dblk, c.lr * hcd)
    var inscope wu <- mix_plane_weights(c.up_fmt, c.up_wq, c.up_ws, c.ublk, hcd * c.lr)
    var xb, inj : array<float>
    xb |> reserve(c.nr * c.dim)
    inj |> reserve(c.head ? 0 : c.nr * c.hc)
    for (r in range(c.nr)) {
        var inscope xn <- hc_mix_normed(c, r)
        for (k in range(c.head ? 0 : c.hc)) {
            inj |> push(float(dot_d(c.wij, (c.hc + k) * hcd, xn, 0, hcd)))
        }
        var inscope xq <- q8_query_roundtrip(xn)
        var inscope lo <- [for (wr in range(c.lr)); hc_mix_act(dot_d(wd, wr * hcd, xq, 0, hcd), c.hc)]
        var inscope loq <- q8_query_roundtrip(lo)
        for (j in range(c.dim)) {
            var mean = 0.0lf
            for (st in range(c.hc)) {
                let e = st * c.dim + j
                mean += double(xn[e]) * sigmoid_d(dot_d(wu, e * c.lr, loq, 0, c.lr))
            }
            xb |> push(float(mean / double(c.hc)))
        }
    }
    return (xb <- xb, inj <- inj)
}

//! the chain's rows `xb` and scatter logits `inj` held to the site's CPU oracle: the rows at the mixer forms' bar, the oracle's
//! half a row on outside it; the logits - an f32 sum of hc x dim terms against the sum in double - at the approximate bar
def private hc_mix_chain_held(t : T?; c : HcMixSite; xb, inj : array<float>; tag : string) {
    var inscope want <- hc_mix_oracle(c)
    check_rows(t, "{tag}: the chain's rows against the CPU oracle", xb, want.xb, HC_MIX_BAR, c.dim)
    var inscope off_rows <- [for (i in range(c.nr * c.dim)); want.xb[(i + c.dim / 2) % (c.nr * c.dim)]]
    check_exceeds(t, "{tag}: the chain's rows against the oracle's half a row on (the control)", xb, off_rows, HC_MIX_BAR)
    if (!c.head) {
        check_rows(t, "{tag}: the chain's scatter logits against the CPU oracle", inj, want.inj, BAR_APPROX_CTRL, c.hc)
    }
}

//! the chain of launches over the site: the grouped norm, the scatter logits, the Q8_0 requant, the down GEMV, the low-rank
//! activation's requant, the up GEMV - under a Q4_K up plane that format's GEMV over the same Q8_0 feed, a row a launch -
//! and the gated mean. Its block input rows and logits, the gates held off the sigmoid's flats
def private hc_mix_chain_rows(t : T?; var s : void?; c : HcMixSite; tag : string) : tuple<xb : array<float>; inj : array<float>> {
    let hcd = c.hc * c.dim
    let nr = c.nr
    let q8 = int(KqFmt.q8)
    let dregs_d = buf_upload([uint(c.dblk), 0u], s)
    let dxn = buf_fill(nr * hcd, Y_SENTINEL, s)
    let dxq = buf_fill(nr * hcd / 4, I8_SENTINEL_BITS, s)
    let dxs = buf_fill(nr * hcd / 32, NAN_SENTINEL, s)
    let dlo = buf_fill(nr * c.lr, Y_SENTINEL, s)
    let dloq = buf_fill(nr * c.lr / 4, I8_SENTINEL_BITS, s)
    let dlos = buf_fill(nr * c.lr / 32, NAN_SENTINEL, s)
    let dgate = buf_fill(nr * hcd, Y_SENTINEL, s)
    let xb_c = buf_fill(nr * c.dim, Y_SENTINEL, s)
    let inj_c = buf_fill(nr * c.hc, Y_SENTINEL, s)
    var pcn = GkHcNormArgs(dim = uint(c.dim), hc = uint(c.hc), woff = uint(hcd), row0 = 0u, eps = HC_MIX_EPS)
    enc_hc_norm_cls(s, fixed_array(c.dres, dxn, c.dgam), pcn, int64(c.hc * nr))
    if (!c.head) {
        var pci = GkRouterArgs(ne = uint(c.hc), dim = uint(hcd), woff = uint(c.hc * hcd), obase = 0u, norm_on = 0u, nwoff = 0u, eps = HC_MIX_EPS, ncols = uint(nr))
        cud_router_enc_cols(false, s, fixed_array(c.dwij, dxn, inj_c, c.dgam), pci, int64(c.hc))
    }
    var pcq = RqArgs(inbase = 0u, nblk = uint(nr * hcd / 32), lo = 0.0, hi = 0.0)
    enc_cls_dn_rq(s, fixed_array(dxn, dxq, dxs), pcq, rq_wgs(false, int64(nr * hcd)))
    var pcd = GemvArgs(n = uint(hcd), d = uint(c.lr), nreg = 1u, ybase = 0u, ncols = uint(nr), ystride = uint(c.lr))
    cud_gemv_enc(q8, s, fixed_array(c.ddq, c.dds, dregs_d, dxq, dxs, dlo), pcd, int64(c.lr))
    var pcl = HcLoArgs(nblk = uint(c.lr * nr / 32), inv_hc = 1.0 / float(c.hc))
    enc_hc_lo_rq_cls(s, fixed_array(dlo, dloq, dlos), pcl, rq_wgs(false, int64(c.lr * nr)))
    var inscope up_regs <- hc_mix_chain_up(s, c, dloq, dlos, dgate)
    var pcm = GkHcMixArgs(dim = uint(c.dim), hc = uint(c.hc), rows = uint(nr))
    enc_hc_mix_cls(s, fixed_array(dxn, dgate, xb_c), pcm, int64((c.dim * nr + 255) / 256))
    t |> success(cud_sync(), "{tag}: the chain's launches complete ({cuda_last_error()})")
    var xc <- buf_download(xb_c, nr * c.dim, type<float>)
    var ic <- buf_download(inj_c, nr * c.hc, type<float>)
    var inscope gate <- buf_download(dgate, nr * hcd, type<float>)
    var open_gates = 0
    for (v in gate) {
        open_gates += abs(v) < 4.0 ? 1 : 0
    }
    t |> success(open_gates * 2 > nr * hcd, "{tag}: over half of the chain's gates sit off the sigmoid's flats ({open_gates} of {nr * hcd}), so the up product shows in the rows")
    for (b in up_regs) {
        cuda_mem_free(b)
    }
    for (b in [dregs_d, dxn, dxq, dxs, dlo, dloq, dlos, dgate, xb_c, inj_c]) {
        cuda_mem_free(b)
    }
    return (xb <- xc, inj <- ic)
}

//! the chain's up product into `dgate`: the N-column Q8_0 GEMV, or a superblock plane's GEMV over the Q8_0 feed a row a
//! launch (the feed form the one launch multiplies; a row's feed starts at its first superblock). The region records it made
def private hc_mix_chain_up(var s : void?; c : HcMixSite; dloq, dlos, dgate : uint64) : array<uint64> {
    let hcd = c.hc * c.dim
    var regs : array<uint64>
    if (c.up_fmt == KqFmt.q8) {
        regs |> push(buf_upload([uint(c.ublk), 0u], s))
        var pcu = GemvArgs(n = uint(c.lr), d = uint(hcd), nreg = 1u, ybase = 0u, ncols = uint(c.nr), ystride = uint(hcd))
        cud_gemv_enc(int(KqFmt.q8), s, fixed_array(c.duq, c.dus, regs[0], dloq, dlos, dgate), pcu, int64(hcd))
        return <- regs
    }
    verify(cud_gemv_xb_ensure(int(c.up_fmt)), "a superblock format's Q8_0-feed GEMV must compile on a device that compiled the home's")
    regs |> reserve(c.nr)
    for (r in range(c.nr)) {
        regs |> push(buf_upload([uint(c.ublk), uint(r * (c.lr / 256))], s))
        var pc1 = GemvArgs(n = uint(c.lr), d = uint(hcd), nreg = 1u, ybase = uint(r * hcd), ncols = 1u, ystride = 0u)
        cud_gemv_xb_enc(int(c.up_fmt), s, fixed_array(c.duq, c.dus, regs[r], dloq, dlos, dgate), pc1, int64(hcd))
    }
    return <- regs
}

//! the rows of `got`, `width` wide, wholly within `tol` of `want`'s - a NaN on either side is outside - and the largest
//! difference of any row with its element
def private rows_within(got, want : array<float>; width : int; tol : float) : tuple<rows : int; worst : float; at : int> {
    var rows = 0
    var worst = 0.0
    var at = 0
    for (r in range(length(got) / width)) {
        let d = span_maxdiff(got, want, r * width, r * width, width)
        rows += d.diff <= tol ? 1 : 0
        if (d.diff > worst) {
            worst = d.diff
            at = r * width + d.at
        }
    }
    return (rows = rows, worst = worst, at = at)
}

//! the one launch's rows `xl` held to the chain's `xc`: every row at the mixer forms' bar, the chain's half a row on outside
//! it, and at least half of the rows tie-free - none of them against the chain's half a row on
def private hc_mix_one_rows_held(t : T?; gtag : string; xl, xc : array<float>; dim : int) {
    let nr = length(xc) / dim
    check_rows(t, "{gtag}: the rows against the chain's", xl, xc, HC_MIX_BAR, dim)
    var inscope shifted <- [for (i in range(nr * dim)); xc[(i + dim / 2) % (nr * dim)]]
    check_exceeds(t, "{gtag}: the rows against the chain's half a row on (the control)", xl, shifted, HC_MIX_BAR)
    let near = rows_within(xl, xc, dim, HC_MIX_TIE_FREE)
    let worst = "the largest difference {near.worst} at row {near.at / dim} col {near.at % dim}"
    to_log(LOG_INFO, "{gtag}: {near.rows} of {nr} rows within {HC_MIX_TIE_FREE} of the chain's, {worst}\n")
    t |> success(near.rows * 2 >= nr, "{gtag}: at least half of the rows are the chain's within 1e-4 ({near.rows} of {nr}, {worst}): a row off them holds a feed quant a step off at a rounding tie")
    let far = rows_within(xl, shifted, dim, HC_MIX_TIE_FREE)
    t |> equal(far.rows, 0, "{gtag}: no row is within 1e-4 of the chain's half a row on (the control, its values held finite above)")
}

//! the one launch over the site on a grid of `grid` blocks, held to the chain's rows `xc` and logits `ic`. Its feed scratch
//! starts at its sentinel, so a feed a pass did not write - and every feed of the rows past the count - reads -128 quants under
//! a NaN scale; its counters `dcnt` are as the launch before left them
def private hc_mix_one_grid(t : T?; var s : void?; c : HcMixSite; grid : int64; dcnt : uint64; xc, ic : array<float>; tag : string) {
    let hcd = c.hc * c.dim
    let nr = c.nr
    let gtag = "{tag}, a grid of {grid}"
    let dsq = buf_fill(int(hc_mix_one_words(int64(c.dim), int64(c.hc), int64(c.lr))), I8_SENTINEL_BITS, s)
    let dsf = buf_fill(int(hc_mix_one_floats(int64(c.dim), int64(c.hc), int64(c.lr))), NAN_SENTINEL, s)
    let xb_o = buf_fill((nr + 1) * c.dim, Y_SENTINEL, s)
    let inj_o = buf_fill((nr + 1) * c.hc, Y_SENTINEL, s)
    var pco = HcMixOneArgs(dim = uint(c.dim), hc = uint(c.hc), lr = uint(c.lr), rows = uint(nr), nctas = uint(grid), woff = uint(hcd),
        ioff = c.head ? 0u : uint(c.hc * hcd), inj_on = c.head ? 0u : 1u, dblk = uint(c.dblk), ublk = uint(c.ublk), eps = HC_MIX_EPS)
    hc_mix_one_rows_enc(int(c.up_fmt), s, fixed_array(c.dres, c.dgam, c.dwij, c.ddq, c.dds, c.duq, c.dus, dsq, dsf, dcnt, inj_o, xb_o), pco, grid)
    t |> equal(int(pco.rows), nr, "{gtag}: the tiles leave the site's row count as they found it")
    t |> success(cud_sync(), "{gtag}: the launch completes ({cuda_last_error()})")
    var inscope xo <- buf_download(xb_o, (nr + 1) * c.dim, type<float>)
    var inscope io <- buf_download(inj_o, (nr + 1) * c.hc, type<float>)
    var inscope cnt <- buf_download(dcnt, int(HC_MIX_ONE_COUNTERS), type<uint>)
    var counted = 0u
    for (w in cnt) {
        counted |= w
    }
    t |> equal(counted, 0u, "{gtag}: the meets' counters read zero after the launch and no meet stalled")
    var inscope xl <- [for (i in range(nr * c.dim)); xo[i]]
    hc_mix_one_rows_held(t, gtag, xl, xc, c.dim)
    var past = 0
    for (i in range(nr * c.dim, (nr + 1) * c.dim)) {
        past += xo[i] != Y_SENTINEL ? 1 : 0
    }
    t |> equal(past, 0, "{gtag}: the row past the count keeps its sentinel")
    var stored = 0
    for (i in range(c.head ? 0 : nr * c.hc, (nr + 1) * c.hc)) {
        stored += io[i] != Y_SENTINEL ? 1 : 0
    }
    t |> equal(stored, 0, "{gtag}: the logits past the count, and every logit of a head site, keep their sentinel")
    if (!c.head) {
        var inscope il <- [for (i in range(nr * c.hc)); io[i]]
        check_rows(t, "{gtag}: the scatter logits against the chain's", il, ic, HC_MIX_BAR, c.hc)
    }
    for (b in [dsq, dsf, xb_o, inj_o]) {
        cuda_mem_free(b)
    }
}

//! The one-launch mixer site against the chain of launches it replaces, the chain held to the site's CPU oracle: `nr` rows of
//! `hc` streams of `dim` at low rank `lr`, on the driver's grid and then on a grid of five blocks (several tiles a block) over
//! the counters the first launch cleared. A head site reads no scatter rows of its own and stores no logits
def private hc_mix_one_case(t : T?; var s : void?; dim, hc, lr, nr : int; head : bool; up_fmt : KqFmt = KqFmt.q8) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let tag = "the one-launch mixer, {nr} rows of {hc} x {dim} at low rank {lr}, a {up_fmt} up plane{head ? ", a head site" : ""}"
        var inscope c <- hc_mix_site(s, dim, hc, lr, nr, head, up_fmt)
        var inscope chain <- hc_mix_chain_rows(t, s, c, tag)
        hc_mix_chain_held(t, c, chain.xb, chain.inj, tag)
        let dcnt = buf_fill(int(HC_MIX_ONE_COUNTERS), 0u, s)
        let own = min(hc_mix_one_grid_cap(), hc_mix_one_tiles(int64(dim), int64(hc), int64(lr)))
        t |> success(own > 0l && hc_mix_one_stamped(int(KqFmt.q8), int(up_fmt)), "{tag}: the site's formats have a stamp, its grid cap read off the loaded functions")
        for (grid in fixed_array(own, 5l)) {
            hc_mix_one_grid(t, s, c, grid, dcnt, chain.xb, chain.inj, tag)
        }
        for (b in [c.dres, c.dgam, c.dwij, c.ddq, c.dds, c.duq, c.dus, dcnt]) {
            cuda_mem_free(b)
        }
    }
}

[test(description = "The one-launch mixer site (CuHcMixOneQ8) reads the chain of launches it replaces - the grouped norm, the scatter logits, the Q8_0 requant, the down GEMV, the low-rank activation's requant, the up GEMV and the gated mean - within 1e-2 of the rows' largest, at least half of the rows within 1e-4 (a row off them holds a feed quant a step off at a rounding tie) and none within 1e-4 of the chain's half a row on, the chain's rows held to the site's CPU oracle within the same 1e-2 (the oracle's half a row on outside it) and its scatter logits within 2e-3: at 1, 5 and 16 rows of 4 streams of 2048 at low rank 256, at 9 rows of 4 streams of 2560 at low rank 320 (a stream of eighty blocks, a low rank of ten), at 2 rows of 3 streams of 256 at low rank 64, at 16 rows of one stream, and on a head site, which stores no logits; past a launch's sixteen rows - at 17, 32 and 40 rows of the first site and 20 of a head site, a launch every sixteen rows over one feed scratch and one set of counters (`hc_mix_one_rows_enc`), 17 rows over a Q4_K up plane - the same compares; and over a Q4_K up plane, whose min term rides the up feed's block sums, at 1, 7 and 16 rows of the same site, on a head site and at a low rank of 512, against that format's GEMV over the same Q8_0 feed. Each on the driver's grid and then on a grid of five blocks over the counters the first launch cleared, each launch's feed scratch at its sentinel (-128 quants under NaN scales, the feeds of the rows past the count among them), the planes behind a lead of other weight rows and a NaN site ahead of the gamma and scatter rows; the row past the count keeps its sentinel, the counters read zero after each launch, and the chain's rows half a row on are outside the bar as the control.")]
def test_cud_hc_mix_one(t0 : T?) {
    t0 |> run("CUDA one-launch mixer site == the chain of launches it replaces") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (hc_mix_one_grid_cap() <= 0l) {
                t |> skip("no CUDA device with the tensor rung's NVRTC stamps")
                return
            }
            var failed <- cud_ensure_all()   // the chain's N-column GEMV stamps have no ensure of their own
            t |> success(empty(failed), "every stamp of the home compiles ({failed})")
            delete failed
            var s = g_cud.stream
            for (nr in fixed_array(1, 5, 16)) {
                hc_mix_one_case(t, s, 2048, 4, 256, nr, false)
            }
            hc_mix_one_case(t, s, 2048, 4, 256, 4, true)
            hc_mix_one_case(t, s, 2560, 4, 320, 9, false)   // Flash-Next's site: a warp's blocks past one turn in every pass
            hc_mix_one_case(t, s, 256, 3, 64, 2, false)     // three streams: the fourth's loads redo the third's
            hc_mix_one_case(t, s, 512, 1, 256, 16, false)
            for (nr in fixed_array(17, 32, 40)) {   // past a launch's sixteen rows: a tile of one row, two whole tiles, two and a half
                hc_mix_one_case(t, s, 2048, 4, 256, nr, false)
            }
            hc_mix_one_case(t, s, 2048, 4, 256, 20, true)
            for (nr in fixed_array(1, 7, 16)) {
                hc_mix_one_case(t, s, 2048, 4, 256, nr, false, KqFmt.k4)   // the Qwen4-35B K-quant files' site
            }
            hc_mix_one_case(t, s, 2048, 4, 256, 2, true, KqFmt.k4)
            hc_mix_one_case(t, s, 2048, 4, 256, 17, false, KqFmt.k4)
            hc_mix_one_case(t, s, 2560, 4, 512, 5, false, KqFmt.k4)   // a low rank of two superblocks
        } else {
            t |> skip("dasVulkan not present: the cell's fixtures are the Vulkan cells'")
        }
    }
}

//! a per-32 GEMV cell's shape: the Vulkan cell's two widths, quant words a block, the plane seeds
struct private B32Cell {
    f : KqFmt
    n0, n1, qwords, wq_seed, xq_mul, xq_add : int
}

//! the per-32 formats' scalar dot of one row (the Vulkan cells' row oracles)
def private b32_row_oracle(f : KqFmt; wq, ws, xq : array<uint>; xs : array<float>; wb0, nb : int) : float {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (f == KqFmt.q51) return q51_gemv_row_oracle(wq, ws, xq, xs, wb0, nb)
        if (f == KqFmt.iq4nl32) return iq4nl32_gemv_row_oracle(wq, ws, xq, xs, wb0, nb)
        if (f == KqFmt.q4032) return q4032_gemv_row_oracle(wq, ws, xq, xs, wb0, nb)
        if (f == KqFmt.mx4) return mx4_gemv_row_oracle(wq, ws, xq, xs, wb0, nb)
        if (f == KqFmt.q20 || f == KqFmt.q10) return lowbit_gemv_row_oracle(f, wq, ws, xq, xs, wb0, nb)
        return q5032_gemv_row_oracle(wq, ws, xq, xs, wb0, nb)
    } else {
        return 0.0
    }
}

//! the per-32 decode GEMVs (the shared `Blk32GemvRunT` leaves) against the engine's scalar dots at the Vulkan cells' widths - a
//! subgroup a row, a lane a block over Q8_0 activations, two regions of three rows
[test(description = "The per-32 GEMV leaves (Q5_1, IQ4_NL, Q4_0, Q5_0, Q2_0, Q1_0, and mx4 up to gpt-oss's 2880) match the engine's scalar row dot at two widths each over two regions of three rows, within 2e-3 under a poison control.")]
def test_cud_b32_gemv_family(t0 : T?) {
    t0 |> run("CUDA per-32 GEMV leaves == the scalar dot's float order (q51, iq4nl32, q4032, q5032, q20, q10, and mx4 at gpt-oss's 2880)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_q8_gemv_cls()) {
                t |> skip("no CUDA device with NVRTC")
                return
            }
            let d = 3
            let nreg = 2
            let rows = nreg * d
            for (c in [B32Cell(f = KqFmt.q51, n0 = 704, n1 = 1408, qwords = 5, wq_seed = 61, xq_mul = 19, xq_add = 7),
                       B32Cell(f = KqFmt.iq4nl32, n0 = 640, n1 = 1280, qwords = 4, wq_seed = 67, xq_mul = 23, xq_add = 5),
                       B32Cell(f = KqFmt.q4032, n0 = 640, n1 = 896, qwords = 4, wq_seed = 71, xq_mul = 29, xq_add = 5),
                       B32Cell(f = KqFmt.q5032, n0 = 896, n1 = 1408, qwords = int(KQ_Q5032_QWORDS), wq_seed = 73, xq_mul = 31, xq_add = 5),
                       B32Cell(f = KqFmt.q20, n0 = 1408, n1 = 2048, qwords = int(KQ_Q20_QWORDS), wq_seed = 79, xq_mul = 37, xq_add = 5),
                       B32Cell(f = KqFmt.q10, n0 = 1408, n1 = 2048, qwords = int(KQ_Q10_QWORDS), wq_seed = 89, xq_mul = 37, xq_add = 5),
                       B32Cell(f = KqFmt.mx4, n0 = 704, n1 = 2880, qwords = 4, wq_seed = 53, xq_mul = 19, xq_add = 7)]) {   // mx4: 22 blocks a row, then gpt-oss's 90 - three lane passes, the last partial
                let fmt = int(c.f)
                t |> success(cud_gemv_ensure(fmt), "{c.f}: the leaf compiles")
                for (n in [c.n0, c.n1]) {
                    let nb = n / 32
                    var inscope wsh <- blk32_scale_plane(c.f, rows * nb)
                    var fx <- gemv_fix(nreg, d, nb, c.qwords, uint(c.wq_seed), wsh, nb, 8, uint(c.xq_mul), uint(c.xq_add), 0.25, 0.125, 5)
                    var inscope y_ref : array<float>
                    y_ref |> resize(rows)
                    for (r in range(nreg)) {
                        for (row in range(d)) {
                            y_ref[r * d + row] = b32_row_oracle(c.f, fx.wqh, fx.wsh, fx.xqh, fx.xsh, r * d * nb + row * nb, nb)
                        }
                    }
                    var s = g_cud.stream
                    var bufs = fixed_array(buf_upload(fx.wqh, s), buf_upload(fx.wsh, s), buf_upload(fx.regs, s), buf_upload(fx.xqh, s), buf_upload(fx.xsh, s), buf_fill(rows, Y_SENTINEL, s))
                    var pc = GemvArgs(n = uint(n), d = uint(d), nreg = uint(nreg), ybase = 0u)
                    cud_gemv_cls_enc(fmt, s, bufs, pc, cud_gemv_wgs(int64(rows), 0u))
                    t |> success(cud_sync(), "{c.f} n {n}: the launch completes ({cuda_last_error()})")
                    var inscope y <- buf_download(bufs[5], rows, type<float>)
                    check_rows(t, "{c.f} GEMV at n {n} against the scalar dot", y, y_ref, BAR_APPROX_CTRL, FLAT_ROWS)
                    cuda_mem_free(bufs)
                    delete fx
                }
            }
        } else {
            t |> skip("dasVulkan not present: the per-32 oracles live with the Vulkan cells")
        }
    }
}

//! `rows` table rows of `n` gathered on the device off the plane pair at block `wblk0` through the format's gather leaf
def private cud_gather_rows(t : T?; fmt : int; wq, ws, ids : array<uint>; xh : array<float>; n, wblk0 : int; escale : float) : array<float> {
    var s = g_cud.stream
    let rows = length(ids)
    let bufs = fixed_array(buf_upload(wq, s), buf_upload(ws, s), buf_upload(ids, s), buf_upload(xh, s), buf_fill(rows * n, Y_SENTINEL, s))
    cud_emb_enc(fmt, s, bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], int64(rows), int64(n), int64(wblk0), escale)
    t |> success(cud_sync(), "{kq_fmt_of_slot(fmt)} gather: the launch completes ({cuda_last_error()})")
    var y <- buf_download(bufs[4], rows * n, type<float>)
    cuda_mem_free(bufs)
    return <- y
}

//! the token-table gathers: every superblock format's `KqEmb<Fmt>` leaf against the class lane decode (the Vulkan cell's oracle),
//! and the per-32 leaves against the engine's plane dequant - four rows, three ids off a five-row table past a one-row lead, one `EMB_ID_HOST` row copying the host's staged row
[test(description = "The token-table gathers of all 19 superblock formats and 6 per-32 formats match their oracles on three ids past a one-row lead plus a host-staged row within 2e-3.")]
def test_cud_emb_family(t0 : T?) {   // nolint:STYLE038,LINT019 - one flat arm per gather stamp (every kq leaf and the q8), a split would hide the arm list; the body sits under the CUDA module
    t0 |> run("CUDA token-table gather leaves == the oracles (19 superblock formats, 6 per-32 ones)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_emb_gather_cls()) {
                t |> skip("no CUDA device with NVRTC")
                return
            }
            let vocab = 5
            let lead = 1
            let escale = 1.5
            var inscope ids <- [3u, 0u, EMB_ID_HOST, 4u]
            let rows = length(ids)
            let nsb = 2
            let n = nsb * 256
            var inscope xh <- row_fill(rows * n, 7, 3, 0.01, -0.5)
            for (fmt in kq_leaf_fmts()) {
                t |> success(cud_emb_ensure(fmt), "{kq_fmt_of_slot(fmt)}: the gather leaf compiles")
                var inscope wq <- kq_dev_wq_plane(fmt, (vocab + lead) * nsb, 1u, uint(fmt) * 9973u)
                var inscope ws <- kq_ws_plane(fmt, kq_ws_words(fmt, (vocab + lead) * nsb), 1u, uint(fmt) * 17u)
                var inscope y_ref <- emb_gather_oracle(fmt, wq, ws, ids, xh, n, uint(lead * nsb), escale)
                var inscope y <- cud_gather_rows(t, fmt, wq, ws, ids, xh, n, lead * nsb, escale)
                check_rows(t, "{kq_fmt_of_slot(fmt)} token-table gather against the class lane decode", y, y_ref, BAR_APPROX_CTRL, n)
            }
            for (f in [KqFmt.q51, KqFmt.iq4nl32, KqFmt.q4032, KqFmt.q5032, KqFmt.q20, KqFmt.q10]) {
                let n32 = kq_grouped_b32(f) ? 128 : 96   // three 32-blocks a row; a grouped member's rows are whole groups, four blocks
                let nb = n32 / 32
                var inscope xh32 <- row_fill(rows * n32, 7, 3, 0.01, -0.5)
                let fmt = int(f)
                t |> success(cud_emb_ensure(fmt), "{f}: the gather leaf compiles")
                let totblk = (vocab + lead) * nb
                let qwords = int(kq_qsb(f) / 4l)
                var inscope wq <- hashed_words(totblk * qwords, 1u, uint(f) * 9973u)
                var inscope ws <- blk32_scale_plane(f, totblk)
                var inscope kqb <- [for (i in range(totblk * qwords * 4)); uint8((wq[i / 4] >> uint((i % 4) * 8)) & 0xFFu)]
                var inscope ksb <- [for (i in range(length(ws) * 4)); uint8((ws[i / 4] >> uint((i % 4) * 8)) & 0xFFu)]
                var inscope y_ref : array<float>
                y_ref |> resize(rows * n32)
                for (r in range(rows)) {
                    if (ids[r] == EMB_ID_HOST) {
                        for (e in range(n32)) {
                            y_ref[r * n32 + e] = xh32[r * n32 + e]
                        }
                        continue
                    }
                    var inscope blk : array<float>
                    blk |> resize(32)
                    for (b in range(nb)) {
                        dequant_b32_plane_block(f, kqb, ksb, int64((lead + int(ids[r])) * nb + b), blk, 0l)
                        for (e in range(32)) {
                            y_ref[r * n32 + b * 32 + e] = blk[e] * escale
                        }
                    }
                }
                var inscope y <- cud_gather_rows(t, fmt, wq, ws, ids, xh32, n32, lead * nb, escale)
                check_rows(t, "{f} token-table gather against the engine's plane dequant", y, y_ref, BAR_APPROX_CTRL, n32)
            }
        } else {
            t |> skip("dasVulkan not present: the gather oracle runs the Vulkan leaves' decodes on the CPU")
        }
    }
}

//! the E-series pre-step's finish (`CuPleFinish`, a `GkPleFinish` stamp, the Vulkan cell's fixture): three layers' slices of 256
//! over two rows in place, side = (side + pnorm . rms(proj)) / sqrt(2) against the CPU form at the approx bar; the slices read as
//! one row miss it, the control
[test(description = "ple_finish rewrites six 256-wide side slices in place to (side + pnorm x rms-normed proj) / sqrt 2 within 2e-3 of the CPU finish a slice at a time, one norm over every slice the control that misses.")]
def test_cud_ple_finish(t0 : T?) {
    t0 |> run("ple_finish: the side rows == the CPU finish a slice at a time") <| @(t : T?) {
        if (!ensure_ple_finish_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        let ple = 256
        let nsl = 6
        let eps = 1e-6
        let ascale = 1.0 / sqrt(2.0)
        var inscope a <- row_fill(ple * nsl, 13, 0, 0.06, 3.0, 89)
        var inscope x <- row_fill(ple * nsl, 37, 0, 0.11, 5.0, 101)
        var inscope w <- row_fill(ple, 1, 0, 0.05, 0.0, 17)
        var inscope want, flat : array<float>
        want |> resize(ple * nsl)
        flat |> resize(ple * nsl)
        var sall = 0.0
        for (v in a) {
            sall += v * v
        }
        let finv = 1.0 / sqrt(sall / float(ple * nsl) + eps)
        for (r in range(nsl)) {
            var sa = 0.0
            for (k in range(ple)) {
                sa += a[r * ple + k] * a[r * ple + k]
            }
            let ainv = 1.0 / sqrt(sa / float(ple) + eps)
            for (k in range(ple)) {
                want[r * ple + k] = (x[r * ple + k] + w[k] * a[r * ple + k] * ainv) * ascale
                flat[r * ple + k] = (x[r * ple + k] + w[k] * a[r * ple + k] * finv) * ascale
            }
        }
        check_exceeds(t, "ple_finish: the slice norms differ from one norm over every slice (the control)", want, flat, BAR_EXACT)
        var s = g_cud.stream
        var bufs = fixed_array(buf_upload(a, s), buf_upload(w, s), buf_upload(x, s))
        var pc = GkPleFinArgs(ple = uint(ple), eps = eps)
        enc_ple_finish_cls(s, bufs, pc, int64(nsl))
        t |> success(cud_sync(), "ple_finish: the launch completes ({cuda_last_error()})")
        var inscope got <- buf_download(bufs[2], ple * nsl, type<float>)
        cuda_mem_free(bufs)
        check_rows(t, "ple_finish against the CPU finish a slice at a time", got, want, BAR_APPROX_CTRL, ple)
        t |> success(moved_off(got, x, 0, BAR_APPROX), "ple_finish: the finish moved element 0 off its input past the bar (the in-place compare's control)")
    }
}

//! the f16 router-form GEMV stamps (the E-series projection's rows): the pairs stamp at an even dim and the halfword stamp at an odd
//! one, ne rows at a row base, three columns in one dispatch under the output scale (`yscale`), against the CPU dot at the approx
//! bar; the sentinel past the last column stands, a poisoned output the control; the half-x arm's column 1 past the half's range is its control
[test(description = "The f16 router GEMV stamps (pairs at dim 1536, halfword at odd dim 1537, and the routed layers' pairs under an x rounded to a half with a column past the half's range) match the CPU dot, the token router's two stamps over thirteen columns in one launch, of 32 rows over three columns at a row base and an output base under yscale within 2e-3, the sentinel outside kept.")]
def test_cud_router_gemv_f16(t0 : T?) {
    for (spec in [(dim = 1536, hw = false, half_x = false, ncols = 3), (dim = 1537, hw = true, half_x = false, ncols = 3), (dim = 1536, hw = false, half_x = true, ncols = 3),
            (dim = 1536, hw = false, half_x = true, ncols = 13), (dim = 1536, hw = false, half_x = false, ncols = 13),   // thirteen columns: the token router's two stamps, short of their sixteen
            (dim = 1536, hw = false, half_x = true, ncols = 17), (dim = 1536, hw = false, half_x = false, ncols = 17),   // past a launch's sixteen: a tile of one row
            (dim = 1536, hw = false, half_x = true, ncols = 40), (dim = 1536, hw = false, half_x = false, ncols = 40)]) {   // two tiles and a half
        t0 |> run("router_gemv_f16{spec.hw ? "_hw" : ""}{spec.half_x ? " under a half x" : ""} (dim {spec.dim}) == the CPU dot at a row base, an output base and {spec.ncols} columns") <| @(t : T?) {
            if (!(spec.half_x ? ensure_router_gemv_half_cls() && ensure_tok_router_half_cls() && ensure_tok_router_half_256_cls() : (spec.hw ? ensure_router_gemv_f16_hw_cls() : ensure_router_gemv_f16_cls() && ensure_tok_router_cls() && ensure_tok_router_256_cls()))) {
                t |> skip("no CUDA device with NVRTC")
                return
            }
            let dim = spec.dim
            let ne = 32
            let ncols = spec.ncols
            let layer1_woff = ne * dim
            let obase = 16
            let out_n = obase + ncols * ne + 8
            var inscope wh <- hash_fill(layer1_woff + ne * dim, 4242u, 1000u, 500.0, 1.0)
            var inscope xh <- hash_fill(ncols * dim, 99u, 1000u, 500.0, 1.0)
            if (spec.half_x) {
                for (i in range(dim, 2 * dim)) {
                    xh[i] *= 1.0e6
                }
            }
            var inscope w16 <- cvt_f32_to_f16_sat_array(wh)
            let wide = ncols > 8   // the token router's stamps: no output scale, as the driver calls them
            let yscale = wide ? 1.0 : 1.0 / sqrt(float(dim))
            var inscope want <- tok_router_want(w16, xh, layer1_woff, ne, dim, obase, ncols, out_n, spec.half_x, yscale)
            var s = g_cud.stream
            var bufs = fixed_array(buf_upload(w16, s), buf_upload(xh, s), buf_fill(out_n, Y_SENTINEL, s), buf_upload(xh, s))
            var pc = GkRouterArgs(ne = uint(ne), dim = uint(dim), woff = uint(layer1_woff), obase = uint(obase), ncols = uint(ncols), yscale = wide ? 0.0 : yscale)
            t |> equal(tok_router_takes(pc), wide && cud_alt(CUD_ALT_TOK_ROUTER), "the token router takes the dispatches past the GEMV's column tile, where its alt bit is on")
            if (spec.half_x) {
                cud_router_half_enc_cols(s, bufs, pc, int64(ne))
            } elif (spec.hw) {
                enc_router_gemv_f16_hw_cls(s, bufs, pc, int64(ne))
            } elif (wide) {
                tok_router_rows_enc(false, s, fixed_array(bufs[0], bufs[1], bufs[2]), pc, int64(ne))
            } else {
                enc_router_gemv_f16_cls(s, bufs, pc, int64(ne))
            }
            let tag = spec.half_x ? "router_gemv_half" : (spec.hw ? "router_gemv_f16_hw" : "router_gemv_f16")
            t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
            var inscope got <- buf_download(bufs[2], out_n, type<float>)
            cuda_mem_free(bufs)
            check_rows(t, "{tag} against the CPU dot over {ncols} columns, the sentinel outside them", got, want, BAR_APPROX_CTRL, out_n)
        }
    }
}

//! the small f16 x f16 GEMM on the cm2 tile (`CuF16GemmCm2`, the template both discrete homes stamp): the Vulkan cell's direct arm
//! at its four shapes against the f32 dot of the same f16 values, the header under the output base kept
[test(description = "The small f16 GEMM on the cm2 tile matches the f32 dot of the same f16 values within 2e-5 of the largest magnitude on five shapes up to an E2B projection window, the header and the tile footprint past the rows kept at the sentinel.")]
def test_cud_f16_gemm(t0 : T?) {
    t0 |> run("the small f16 GEMM on the cm2 tile (the E-series projection's window form) == the f32 dot, direct") <| @(t : T?) {
        if (!ensure_f16_gemm_cm2_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        for (shape in [(tag = "ba-like", d = 32, n = 512, rows = 70), (tag = "router-like", d = 200, n = 1024, rows = 130),
                       (tag = "odd router", d = 61, n = 512, rows = 41), (tag = "rel plane, ragged d, short K", d = 2495, n = 64, rows = 37),
                       (tag = "E2B projection, a whole window", d = 8960, n = 1536, rows = 512)]) {
            let d = shape.d
            let n = shape.n
            let rows = shape.rows
            let ybase = 16   // the rows land past a header the kernel must leave alone
            var inscope wh, xh : array<float16>
            wh |> resize(d * n)
            xh |> resize(rows * n)
            for (i in range(d * n)) {
                wh[i] = float16(float((i * 7) % 61) * 0.02 - 0.6)
            }
            for (i in range(rows * n)) {
                xh[i] = float16(float((i * 11) % 53) * 0.03 - 0.8)
            }
            var inscope ref : array<float>
            ref |> resize(rows * d)
            for (p in range(rows)) {
                for (e in range(d)) {
                    var acc = 0.0
                    for (kk in range(n)) {
                        acc += float(xh[p * n + kk]) * float(wh[e * n + kk])
                    }
                    ref[p * d + e] = acc
                }
            }
            // both operands are f16-exact, so every product is exact in f32 and the arms differ by f32 reassociation over K alone
            let bar = Bar(kind = BarKind.rel_of_max, rel = 2e-5, poison = 8e-5, poison_of_max = true)
            // the tile grid's footprint: 128-row by 128-column tiles, so a broken guard writes rows up to `rows_pad` and columns up to `d_pad` at the row stride - the plane carries that far past the rows, sentinel-filled and asserted untouched
            let rows_pad = ((rows + 127) / 128) * 128
            let d_pad = ((d + 127) / 128) * 128
            let total = ybase + (rows_pad - 1) * d + d_pad
            var s = g_cud.stream
            var bufs = fixed_array(buf_upload(wh, s), buf_upload(xh, s), buf_fill(total, NAN_SENTINEL, s))
            var pc = F16GemmArgs(n = uint(n), d = uint(d), rows = uint(rows), woff = 0u, ybase = uint(ybase), ystride = uint(d), ksplit = 0u)
            enc_f16_gemm_cm2_cls(s, bufs, pc, f16_gemm_cm2_wgs(int64(rows), int64(d)))
            t |> success(cud_sync(), "f16 GEMM {shape.tag}: the launch completes ({cuda_last_error()})")
            var inscope y <- buf_download(bufs[2], total, type<float>)
            cuda_mem_free(bufs)
            var inscope header_bits <- [for (i in range(ybase)); float_bits_to_uint(y[i])]
            var inscope sentinel_bits <- [for (_i in range(ybase)); NAN_SENTINEL_BITS]
            check_exact(t, "f16 GEMM {shape.tag}: the {ybase} words under the base stay the sentinel", header_bits, sentinel_bits)
            var inscope got <- copy_span(y, ybase, rows * d)
            check_rows(t, "f16 GEMM {shape.tag}: {rows} x {d} over K {n} vs the f32 dot", got, ref, bar, d)
            let past = total - ybase - rows * d
            if (past > 0) {
                var inscope past_bits <- [for (i in range(past)); float_bits_to_uint(y[ybase + rows * d + i])]
                var inscope past_sentinel <- [for (_i in range(past)); NAN_SENTINEL_BITS]
                check_exact(t, "f16 GEMM {shape.tag}: the {past} words of the tile grid's footprint past the rows keep the sentinel", past_bits, past_sentinel)
            }
        }
    }
}

let private I8_SENTINEL_BITS = 0x80808080u   //! a Q8 quant plane's fill: -128 in every byte, a value no requant produces

let private QBYTE_BAR = Bar(abs_floor = 1.0, poison = 3.0)   //! a requant byte within one step of the oracle's; the poison three steps off

//! the quant words' signed bytes as floats: the requant compares hold them byte by byte
def private qbyte_values(words : array<uint>) : array<float> => <- [for (i in range(length(words) * 4)); float(int8((words[i / 4] >> uint((i % 4) * 8)) & 0xFFu))]

//! a requant's quants `q` and scales `sc` against the CPU oracle's, `blk` quants a scale: bit-exact (`exact`), else a quant
//! within one step and the scales within the approx bar
def private requant_rows_held(t : T?; tag : string; q : array<uint>; sc : array<float>; q_ref : array<uint>; s_ref : array<float>; blk : int; exact : bool) {
    check_rows(t, "{tag}: the quants vs the CPU oracle (a row a block)", qbyte_values(q), qbyte_values(q_ref), exact ? BAR_EXACT : QBYTE_BAR, blk)
    check_rows(t, "{tag}: the scales vs the CPU oracle (a row a block)", sc, s_ref, exact ? BAR_EXACT : BAR_APPROX_CTRL, 1)
}

//! the requant `q` / `sc` of the f32 rows `src` against `requant_oracle`'s: a Q8_K requant (`q8k`) bit-exact, a Q8_0 one within
//! a quant step
def private float_requant_held(t : T?; tag : string; src : array<float>; q : array<uint>; sc : array<float>; q8k : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        var inscope q_ref : array<uint>
        var inscope s_ref : array<float>
        requant_oracle(src, 0, length(src), q8k, q_ref, s_ref)
        requant_rows_held(t, tag, q, sc, q_ref, s_ref, q8k ? 256 : 32, q8k)
    }
}

//! the Q8_K requant of f32 rows: amax is order-free, the pack deterministic - exact
def private cud_feed_rq(t : T?; var s : void?; sent : float) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let nsb = 4
        let nelem = nsb * 256
        var src <- row_fill(nelem, 61, 0, 0.05, 2.8, 113)
        var bufs = fixed_array(buf_upload(src, s), buf_fill(nelem / 4, sent, s), buf_fill(nsb, NAN_SENTINEL, s))
        var pc = RqArgs(inbase = 0u, nblk = uint(nsb), lo = 0.0, hi = 0.0)
        enc_cls_q8k_rq(s, bufs, pc, rq_wgs(true, int64(nelem)))
        t |> success(cud_sync(), "q8k requant: the launch completes ({cuda_last_error()})")
        var q <- buf_download(bufs[1], nelem / 4, type<uint>)
        var sc <- buf_download(bufs[2], nsb, type<float>)
        float_requant_held(t, "q8k requant", src, q, sc, true)
        cuda_mem_free(bufs)
        delete src
        delete q
        delete sc
    }
}

//! the act + requant into a down plane's feed, Q8_K (`q8k`) or Q8_0
def private cud_feed_actrq(t : T?; var s : void?; sent : float; q8k : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let nelem = 1024
        let nblk = q8k ? nelem / 256 : nelem / 32
        var gh <- row_fill(nelem, 29, 0, 0.21, 6.0, 61)
        var uh <- row_fill(nelem, 11, 0, 0.17, 4.0, 47)
        var bufs = fixed_array(buf_upload(gh, s), buf_upload(uh, s), buf_fill(nelem / 4, sent, s), buf_fill(nblk, NAN_SENTINEL, s))
        var pc = ActArgs(nelem = uint(nelem), act = ACT_SILU, nblk = uint(nblk), elem0 = 0u)
        if (q8k) {
            enc_q8k_actrq_cls(s, bufs, pc, rq_wgs(true, int64(nelem)))
        } else {
            enc_q8_actrq_cls(s, bufs, pc, rq_wgs(false, int64(nelem)))
        }
        let tag = q8k ? "q8k actrq" : "q8 actrq"
        t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
        var q <- buf_download(bufs[2], nelem / 4, type<uint>)
        var sc <- buf_download(bufs[3], nblk, type<float>)
        var q_ref : array<uint>
        var s_ref : array<float>
        actrq_oracle(gh, uh, nelem, q8k, ACT_SILU, q_ref, s_ref)
        requant_rows_held(t, tag, q, sc, q_ref, s_ref, nelem / nblk, false)
        cuda_mem_free(bufs)
        delete gh
        delete uh
        delete q
        delete sc
        delete q_ref
        delete s_ref
    }
}

//! the biased act twins (`ActRqBT` Q8_0 / Q8_K, `ActF16T` BIASED) over four rows of experts `rex`, the second of two bias layers bound (`gboff`); the oracle is the unbiased act over the host-biased rows, the unbiased oracle each form's control
def private cud_act_biased_arm(t : T?; var s : void?; act : uint; q8k : bool; f16 : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let brow = 256
        let nrows = 4
        let nelem = brow * nrows
        let ne = 6
        let nblk = q8k ? nelem / 256 : nelem / 32
        var gh <- row_fill(nelem, 29, 0, 0.21, 6.0, 61)
        var uh <- row_fill(nelem, 11, 0, 0.17, 4.0, 47)
        var gbh <- row_fill(2 * ne * brow, 37, 0, 0.09, 0.8, 31)
        var ubh <- row_fill(2 * ne * brow, 43, 0, 0.07, 0.6, 23)
        var rex <- [for (i in range(nrows)); uint(fixed_array(1, 4, 0, 5)[i])]
        let boff = ne * brow   // the second layer's rows
        var gb_in <- [for (i in range(nelem)); gh[i] + gbh[boff + int(rex[i / brow]) * brow + i % brow]]
        var ub_in <- [for (i in range(nelem)); uh[i] + ubh[boff + int(rex[i / brow]) * brow + i % brow]]
        var pc = ActArgs(nelem = uint(nelem), act = act, nblk = uint(nblk), elem0 = 0u, bias_on = 1u, gboff = uint(boff), brow = uint(brow))
        let tag = "{f16 ? "f16" : (q8k ? "q8k" : "q8")} biased act{act == ACT_OAI ? " under the clamped swiglu" : ""}"
        if (f16) {
            var bufs = fixed_array(buf_upload(gh, s), buf_upload(uh, s), buf_fill(nelem / 2, NAN_SENTINEL_BITS, s), buf_upload(gbh, s), buf_upload(ubh, s), buf_upload(rex, s))
            enc_actf16_b_cls(s, bufs, pc, rq_wgs(false, int64(nelem)))
            t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
            var hw <- buf_download(bufs[2], nelem / 2, type<uint>)
            var got <- [for (i in range(nelem)); half_at(hw, i)]
            var want <- [for (i in range(nelem)); float(float16(act_mul_ref(gb_in[i], ub_in[i], act)))]
            var ctrl <- [for (i in range(nelem)); float(float16(act_mul_ref(gh[i], uh[i], act)))]
            check_rows(t, "{tag} vs the CPU act over the host-biased rows, as halves", got, want, Bar(rel = 2e-3, abs_floor = 2e-3 * logits_maxabs(want)), brow)
            check_exceeds(t, "{tag} control: the unbiased act", got, ctrl, Bar(rel = 2e-3, abs_floor = 2e-3 * logits_maxabs(want)))
            cuda_mem_free(bufs)
            delete hw
            delete got
            delete want
            delete ctrl
        } else {
            var bufs = fixed_array(buf_upload(gh, s), buf_upload(uh, s), buf_fill(nelem / 4, I8_SENTINEL_BITS, s), buf_fill(nblk, NAN_SENTINEL, s), buf_upload(gbh, s), buf_upload(ubh, s), buf_upload(rex, s))
            if (q8k) {
                enc_q8k_actrq_b_cls(s, bufs, pc, rq_wgs(true, int64(nelem)))
            } else {
                enc_q8_actrq_b_cls(s, bufs, pc, rq_wgs(false, int64(nelem)))
            }
            t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
            var q <- buf_download(bufs[2], nelem / 4, type<uint>)
            var sc <- buf_download(bufs[3], nblk, type<float>)
            var q_ref, q_ctrl : array<uint>
            var s_ref, s_ctrl : array<float>
            actrq_oracle(gb_in, ub_in, nelem, q8k, act, q_ref, s_ref)
            actrq_oracle(gh, uh, nelem, q8k, act, q_ctrl, s_ctrl)
            requant_rows_held(t, "{tag} over the host-biased rows", q, sc, q_ref, s_ref, nelem / nblk, false)
            check_exceeds(t, "{tag} control: the unbiased oracle's scales", sc, s_ctrl, BAR_APPROX_CTRL)
            cuda_mem_free(bufs)
            delete q
            delete sc
            delete q_ref
            delete q_ctrl
            delete s_ref
            delete s_ctrl
        }
        delete gh
        delete uh
        delete gbh
        delete ubh
        delete rex
        delete gb_in
        delete ub_in
    }
}

[test(description = "The gpt-oss biased act twins (Q8_0 and Q8_K requant, and f16) under silu and the clamped swiglu match the CPU act over the host-biased rows (quants within one step, scales and halves at 2e-3), the unbiased act a control that misses.")]
def test_cud_act_biased(t0 : T?) {
    t0 |> run("CUDA biased act twins (gpt-oss) == the CPU act over the host-biased rows: the Q8_0 and Q8_K requant forms and the f16 form, under silu and the clamped swiglu") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!(ensure_q8_actrq_b_cls() && ensure_q8k_actrq_b_cls() && ensure_actf16_b_cls())) {
                t |> skip("no CUDA device with NVRTC")
                return
            }
            var s = g_cud.stream
            cud_act_biased_arm(t, s, ACT_OAI, false, false)
            cud_act_biased_arm(t, s, ACT_OAI, true, false)
            cud_act_biased_arm(t, s, ACT_OAI, false, true)
            cud_act_biased_arm(t, s, ACT_SILU, false, false)
            cud_act_biased_arm(t, s, ACT_SILU, false, true)
        } else {
            t |> skip("dasVulkan not present: the act oracles live with the Vulkan cells")
        }
    }
}

//! the fused residual step + requant, the Q8_K stamp (`q8k`) or the Q8_0 one
def private cud_feed_ar(t : T?; var s : void?; sent : float; q8k : bool) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        let dim = 1024
        let eps = 1e-5
        let ascale = 1.25
        var x <- row_fill(dim, 37, 0, 0.09, 4.2, 101)
        var a <- row_fill(dim, 13, 0, 0.06, 2.6, 89)
        var w <- row_fill(dim, 1, 0, 0.04, -0.5, 17)
        let nblk = q8k ? dim / 256 : dim / 32
        var bufs = fixed_array(buf_upload(x, s), buf_upload(a, s), buf_upload(w, s), buf_fill(dim / 4, sent, s), buf_fill(nblk, NAN_SENTINEL, s))
        var pc = GkAddRmsArgs(dim = uint(dim), add_on = 1u, eps = eps, ascale = ascale)
        if (q8k) {
            enc_cls_ar_rqk(s, bufs, pc, 1l)
        } else {
            enc_cls_ar_rq_b(s, bufs, pc, 1l)
        }
        let tag = q8k ? "cls_ar_rqk" : "cls_ar_rq_b"
        t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
        var q <- buf_download(bufs[3], dim / 4, type<uint>)
        var sc <- buf_download(bufs[4], nblk, type<float>)
        var xg <- buf_download(bufs[0], dim, type<float>)
        var x_ref, y_ref : array<float>
        x_ref |> resize(dim)
        y_ref |> resize(dim)
        for (i in range(dim)) {
            x_ref[i] = (x[i] + a[i]) * ascale
        }
        rmsnorm(y_ref, x_ref, w, int64(dim), eps)
        var q_ref : array<uint>
        var s_ref : array<float>
        requant_oracle(y_ref, 0, dim, q8k, q_ref, s_ref)
        requant_rows_held(t, tag, q, sc, q_ref, s_ref, dim / nblk, false)
        check_rows(t, "{tag}'s residual row, updated in place, vs the CPU oracle", xg, x_ref, BAR_APPROX_CTRL, FLAT_ROWS)
        t |> success(moved_off(xg, x, 0, BAR_APPROX), "{tag}: the residual row moved off its input")
        cuda_mem_free(bufs)
        delete x
        delete a
        delete w
        delete q
        delete sc
        delete xg
        delete x_ref
        delete y_ref
        delete q_ref
        delete s_ref
    }
}

let private FEED_WORD_SENTINEL = 0xFFFFFFFFu   //! an FP4 feed plane's fill: every scale code the format's NaN, which no finite strip takes, every nibble -6 (the compare asserts its CPU feed holds no such word)

//! the feed planes of `rows` rows of `k` (`bufs[2..4]`: nibbles, codes, row scales) put back under their sentinels before a run
def private fp4_feed_refill(var bufs : uint64[5]; rows, k : int) {
    let s = g_cud.stream
    cuda_mem_free(fixed_array(bufs[2], bufs[3], bufs[4]))
    bufs[2] = buf_fill(rows * k / 8, FEED_WORD_SENTINEL, s)
    bufs[3] = buf_fill(rows * k / 64, FEED_WORD_SENTINEL, s)
    bufs[4] = buf_fill(rows, NAN_SENTINEL, s)
}

//! the nibble and code words of `q` / `sw` off `ref`'s: the count and the first index off (-1 where none is; the code words count past the nibble words)
def private fp4_feed_words_off(q, sw : array<uint>; ref : Fp4Feed) : tuple<off : int; first : int> {
    let fq = first_mismatch(q, ref.xq)
    let fs = first_mismatch(sw, ref.xsw)
    return (off = mismatch_exact(q, ref.xq) + mismatch_exact(sw, ref.xsw), first = fq >= 0 ? fq : (fs >= 0 ? length(q) + fs : -1))
}

//! the FP4 feed planes of `rows` rows of `k` read back against the CPU feed: nibble and code words off by count (at most `allowed`),
//! the count and the first word off logged, the CPU feed with `allowed + 1` words flipped past the allowance (the count's control);
//! the row scales at the approx bar
def private fp4_feed_compare(t : T?; tag : string; bufs : uint64[5]; qi, si, ri : int; ref : Fp4Feed; rows, k : int; allowed : int) {
    var q <- buf_download(bufs[qi], rows * k / 8, type<uint>)
    var sw <- buf_download(bufs[si], rows * k / 64, type<uint>)
    var rs <- buf_download(bufs[ri], rows, type<float>)
    t |> success(find_index(ref.xq, FEED_WORD_SENTINEL) < 0 && find_index(ref.xsw, FEED_WORD_SENTINEL) < 0, "{tag}: the CPU feed holds no word of the fill, so the fill is a sentinel")
    let o = fp4_feed_words_off(q, sw, ref)
    to_log(LOG_INFO, "{tag}: {o.off} of {length(q) + length(sw)} nibble / code words off the CPU feed, the first at word {o.first}\n")
    t |> success(o.off <= allowed, "{tag}: {o.off} nibble / code words off the CPU feed (at most {allowed}), the first at word {o.first}")
    var poisoned := ref
    for (i in range(min(2 * allowed + 1, length(poisoned.xq)))) {   // at most `allowed` of these words were off: flipping them leaves at least `allowed + 1` off
        poisoned.xq[i] ^= 1u
    }
    t |> success(fp4_feed_words_off(q, sw, poisoned).off > allowed, "{tag}: the count's control - the CPU feed with {2 * allowed + 1} words flipped lands past the allowance")
    check_rows(t, "{tag}: the row scales vs the CPU feed", rs, ref.xrs, BAR_APPROX_CTRL, 1)
    delete poisoned
    delete q
    delete sw
    delete rs
}

//! the FP4 feed kernels against the CPU feed: a float plane's rows bit for bit (the kernel is `precise`), the gate / up pair through the act (its fast-math exponential rounds a few strips' code or nibble the other way), the fused residual step + norm + feed
[test(description = "The FP4 feed kernels match the CPU feed: fp4_rows bit for bit, the silu gate/up feed and the fused residual + rmsnorm feed within one nibble or code word in 800, row scales at 2e-3, under a flipped-word count control.")]
def test_cud_fp4_feeds(t0 : T?) {
    t0 |> run("CUDA FP4 feed kernels (fp4_rows, fp4_actrows, cls_ar_fp4_b) == the CPU feed") <| @(t : T?) {
        if (!ensure_fp4_rows() || !ensure_fp4_actrows() || !ensure_cls_ar_fp4_b()) {
            t |> skip(fp4_stamp_skip("no CUDA device with NVRTC"))
            return
        }
        var s = g_cud.stream
        let rows = 6
        let k = 2048
        var inscope src <- row_fill(rows * k, 37, 0, 0.09, 4.2, 101)
        var inscope ref <- fp4_feed_rows(src, rows, k)
        var bufs = fixed_array(buf_upload(src, s), 0ul, buf_fill(rows * k / 8, FEED_WORD_SENTINEL, s), buf_fill(rows * k / 64, FEED_WORD_SENTINEL, s), buf_fill(rows, NAN_SENTINEL, s))
        var pc = Fp4RowsArgs(k = uint(k), inbase = 0u)
        enc_fp4_rows(s, fixed_array(bufs[0], bufs[2], bufs[3], bufs[4]), pc, int64(rows))
        t |> success(cud_sync(), "fp4_rows: the launch completes ({cuda_last_error()})")
        fp4_feed_compare(t, "fp4_rows", bufs, 2, 3, 4, ref, rows, k, 0)
        cuda_mem_free(bufs[0])
        fp4_feed_refill(bufs, rows, k)
        var inscope gh <- row_fill(rows * k, 29, 0, 0.21, 6.0, 61)
        var inscope uh <- row_fill(rows * k, 11, 0, 0.17, 4.0, 47)
        var inscope act <- [for (i in range(rows * k)); gk_act_mul(gh[i], uh[i], ACT_SILU)]
        var inscope aref <- fp4_feed_rows(act, rows, k)
        bufs[0] = buf_upload(gh, s)
        bufs[1] = buf_upload(uh, s)
        var pca = Fp4RowsArgs(k = uint(k), inbase = 0u, act = ACT_SILU)
        enc_fp4_actrows(s, fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4]), pca, int64(rows))
        t |> success(cud_sync(), "fp4_actrows: the launch completes ({cuda_last_error()})")
        fp4_feed_compare(t, "fp4_actrows", bufs, 2, 3, 4, aref, rows, k, rows * k / 800)
        cuda_mem_free(bufs[0])
        cuda_mem_free(bufs[1])
        fp4_feed_refill(bufs, rows, k)
        let eps = 1e-5
        let ascale = 1.25
        var inscope x <- row_fill(rows * k, 37, 0, 0.09, 4.2, 101)
        var inscope a <- row_fill(rows * k, 13, 0, 0.06, 2.6, 89)
        var inscope w <- row_fill(k, 1, 0, 0.04, -0.5, 17)
        var inscope y_ref : array<float>
        y_ref |> resize(rows * k)
        for (r in range(rows)) {
            var inscope xr <- [for (i in range(k)); (x[r * k + i] + a[r * k + i]) * ascale]
            var inscope yr : array<float>
            yr |> resize(k)
            rmsnorm(yr, xr, w, int64(k), eps)
            for (i in range(k)) {
                y_ref[r * k + i] = yr[i]
            }
        }
        var inscope nref <- fp4_feed_rows(y_ref, rows, k)
        bufs[0] = buf_upload(x, s)
        bufs[1] = buf_upload(a, s)
        let wb = buf_upload(w, s)
        var pcn = GkAddRmsArgs(dim = uint(k), add_on = 1u, eps = eps, ascale = ascale)
        enc_cls_ar_fp4_b(s, fixed_array(bufs[0], bufs[1], wb, bufs[2], bufs[3], bufs[4]), pcn, int64(rows))
        t |> success(cud_sync(), "cls_ar_fp4_b: the launch completes ({cuda_last_error()})")
        fp4_feed_compare(t, "cls_ar_fp4_b", bufs, 2, 3, 4, nref, rows, k, rows * k / 800)
        cuda_mem_free(wb)
        cuda_mem_free(bufs)
    }
}

//! the FP4 expert leaf's admission: mx4 on the 64 lattice (gpt-oss's 2880 over 2880), nv4 on the 256 lattice with no expert bias rows (the 35B-A3B's 2048 over 768); a width off its lattice, a biased nv4 stack and a q40 stack keep the cm2 tiles
[test(description = "crd_moe_mmq_fits admits mx4 on the 64 lattice and unbiased nv4 on the 256 lattice (gpt-oss 2880 x 2880, the 35B-A3B 2048 x 768) and refuses an off-lattice width, a biased nv4 stack and a q40 stack.")]
def test_cud_moe_mmq_fits(t : T?) {
    t |> run("moe_mmq_fits: the gate/up and down reduction widths on each stamp's lattice") @(t : T?) {
        let mx4 = int(KqFmt.mx4)
        let nv4 = int(KqFmt.nv4)
        t |> equal(true, crd_moe_mmq_fits(mx4, 2880l, 2880l, true))
        t |> equal(true, crd_moe_mmq_fits(mx4, 2048l, 768l, false))
        t |> equal(false, crd_moe_mmq_fits(mx4, 2912l, 2880l, false))
        t |> equal(false, crd_moe_mmq_fits(mx4, 2880l, 2912l, false))
        t |> equal(false, crd_moe_mmq_fits(mx4, 2880l, 2896l, false))
        t |> equal(true, crd_moe_mmq_fits(nv4, 2048l, 768l, false))
        t |> equal(false, crd_moe_mmq_fits(nv4, 2048l, 768l, true))
        t |> equal(false, crd_moe_mmq_fits(nv4, 2880l, 2880l, false))
        t |> equal(false, crd_moe_mmq_fits(nv4, 2880l, 768l, false))   // the dim off the 256 lattice alone
        t |> equal(false, crd_moe_mmq_fits(nv4, 2048l, 1408l, false))
        t |> equal(false, crd_moe_mmq_fits(int(KqFmt.q40), 2048l, 768l, false))
    }
}

//! mx4_rows bit for bit with the CPU feed (the kernel is `precise`); mx4_actrows and its biased twin (each row's expert's gate and up bias added first) allowed a few strips the act's fast-math exponential rounds the other way
[test(description = "The MXFP4 feed kernels at gpt-oss's 2880 match the CPU feed: mx4_rows bit for bit, mx4_actrows and its biased twin within one word in 800, the biased output landing past that allowance off the unbiased feed as the control.")]
def test_cud_mx4_feeds(t0 : T?) {
    t0 |> run("CUDA MXFP4 feed kernels (mx4_rows, mx4_actrows, mx4_actrows_b) == the CPU feed") <| @(t : T?) {
        if (!ensure_mx4_rows() || !ensure_mx4_actrows() || !ensure_mx4_actrows_b()) {
            t |> skip(fp4_stamp_skip("no CUDA device with NVRTC"))
            return
        }
        var s = g_cud.stream
        let rows = 6
        let k = 2880   // gpt-oss's width: 45 k64 words a row
        var inscope src <- row_fill(rows * k, 37, 0, 0.09, 4.2, 101)
        var inscope ref <- mx4_feed_rows(src, rows, k)
        var bufs = fixed_array(buf_upload(src, s), 0ul, buf_fill(rows * k / 8, FEED_WORD_SENTINEL, s), buf_fill(rows * k / 64, FEED_WORD_SENTINEL, s), buf_fill(rows, NAN_SENTINEL, s))
        var pc = Fp4RowsArgs(k = uint(k), inbase = 0u)
        enc_mx4_rows(s, fixed_array(bufs[0], bufs[2], bufs[3], bufs[4]), pc, int64(rows))
        t |> success(cud_sync(), "mx4_rows: the launch completes ({cuda_last_error()})")
        fp4_feed_compare(t, "mx4_rows", bufs, 2, 3, 4, ref, rows, k, 0)
        cuda_mem_free(bufs[0])
        fp4_feed_refill(bufs, rows, k)
        var inscope gh <- row_fill(rows * k, 29, 0, 0.21, 6.0, 61)
        var inscope uh <- row_fill(rows * k, 11, 0, 0.17, 4.0, 47)
        var inscope act <- [for (i in range(rows * k)); gk_act_mul(gh[i], uh[i], ACT_OAI)]
        var inscope aref <- mx4_feed_rows(act, rows, k)
        bufs[0] = buf_upload(gh, s)
        bufs[1] = buf_upload(uh, s)
        var pca = Fp4RowsArgs(k = uint(k), inbase = 0u, act = ACT_OAI)
        enc_mx4_actrows(s, fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4]), pca, int64(rows))
        t |> success(cud_sync(), "mx4_actrows: the launch completes ({cuda_last_error()})")
        fp4_feed_compare(t, "mx4_actrows", bufs, 2, 3, 4, aref, rows, k, rows * k / 800)
        fp4_feed_refill(bufs, rows, k)
        let ne = 3
        let gboff = 2 * ne * k   // the third layer's rows in a [layers x ne x k] bias plane
        var inscope gb <- row_fill(3 * ne * k, 5, 0, 0.3, 1.0, 19)
        var inscope ub <- row_fill(3 * ne * k, 7, 0, 0.2, -0.7, 23)
        var inscope rex <- [for (r in range(rows)); uint((r * 2 + 1) % ne)]
        var inscope bact <- [for (i in range(rows * k)); gk_act_mul(gh[i] + gb[gboff + int(rex[i / k]) * k + i % k], uh[i] + ub[gboff + int(rex[i / k]) * k + i % k], ACT_OAI)]
        var inscope bref <- mx4_feed_rows(bact, rows, k)
        let gbb = buf_upload(gb, s)
        let ubb = buf_upload(ub, s)
        let rxb = buf_upload(rex, s)
        var pcb = Fp4RowsArgs(k = uint(k), inbase = 0u, act = ACT_OAI, gboff = uint(gboff))
        enc_mx4_actrows_b(s, fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], gbb, ubb, rxb), pcb, int64(rows))
        t |> success(cud_sync(), "mx4_actrows_b: the launch completes ({cuda_last_error()})")
        let allowed = rows * k / 800
        fp4_feed_compare(t, "mx4_actrows_b", bufs, 2, 3, 4, bref, rows, k, allowed)
        var inscope bq <- buf_download(bufs[2], rows * k / 8, type<uint>)
        var inscope bsw <- buf_download(bufs[3], rows * k / 64, type<uint>)
        let unb = fp4_feed_words_off(bq, bsw, aref)
        t |> success(unb.off > allowed, "the control: the biased feed lands {unb.off} words off the unbiased CPU feed, past the {allowed} the compare allows - a kernel that dropped the biases fails it")
        cuda_mem_free(gbb)
        cuda_mem_free(ubb)
        cuda_mem_free(rxb)
        cuda_mem_free(bufs[0])
        cuda_mem_free(bufs[1])
        cuda_mem_free(bufs[2])
        cuda_mem_free(bufs[3])
        cuda_mem_free(bufs[4])
    }
}

//! the Q8_K feed kernels of a K-quant layer - the plain requant of f32 rows, the act + requant into a K-quant down plane's feed,
//! the fused residual step + requant - against the Vulkan cells' CPU oracles, the Q8_0 stamps beside them
[test(description = "The Q8_K and Q8_0 feed kernels match the Vulkan cells' CPU oracles: the plain Q8_K requant bit for bit, the silu act + requant and the fused residual + rmsnorm + requant within one quant step, scales at 2e-3.")]
def test_cud_q8k_feeds(t0 : T?) {
    t0 |> run("CUDA Q8_K feed kernels (cls_q8k_rq, q8k_actrq_cls, cls_ar_rqk) == the CPU oracle") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_cls_q8k_rq() || !ensure_q8k_actrq_cls() || !ensure_cls_ar_rqk() || !ensure_cls_ar_rq_b() || !ensure_q8_actrq_cls()) {
                t |> skip("no CUDA device with NVRTC")
                return
            }
            var s = g_cud.stream
            let sent = uint_bits_to_float(I8_SENTINEL_BITS)
            cud_feed_rq(t, s, sent)
            for (q8k in fixed_array(true, false)) {
                cud_feed_actrq(t, s, sent, q8k)
                cud_feed_ar(t, s, sent, q8k)
            }
        } else {
            t |> skip("dasVulkan not present: the oracles live with the Vulkan cells")
        }
    }
}

[test(description = "The words copy kernel carries 1000 and 1003 words (a quad-lane run and a three-word tail) from a mapped host block through the device to another mapped block bit for bit, the four words past n keeping their poison.")]
def test_cud_words_copy(t0 : T?) {
    t0 |> run("CUDA words copy: a mapped host block in, the device, a mapped host block out") <| @(t : T?) {
        if (!ensure_words_copy()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        // 1000 words ride the quad lane alone; 1003 leave a three-word tail for the word lane; four words of slack past n
        // hold the poison either way
        for (n in [1000, 1003]) {
            let slack = n + 4
            let inb = cuda_mem_alloc_host_mapped(uint64(slack * 4))
            let outb = cuda_mem_alloc_host_mapped(uint64(slack * 4))
            t |> success(inb.host != null && outb.host != null && inb.dev != 0ul && outb.dev != 0ul, "n {n}: the mapped blocks allocate ({cuda_last_error()})")
            var inscope words <- hashed_words(slack, 3u, 11u)
            unsafe {
                memcpy(inb.host, addr<void?>(words[0]), int64(slack * 4))
                var o = reinterpret<uint?>(outb.host)
                for (i in range(slack)) {
                    o[i] = 0xDEADBEEFu
                }
            }
            let dev = buf_fill(slack, 0xDEADBEEFu, g_cud.stream)
            var pc = WordsArgs(n = uint(n))
            enc_words_copy(g_cud.stream, fixed_array(inb.dev, dev), pc, words_copy_wgs(int64(n)))
            enc_words_copy(g_cud.stream, fixed_array(dev, outb.dev), pc, words_copy_wgs(int64(n)))
            t |> success(cud_sync(), "n {n}: the launches complete ({cuda_last_error()})")
            var inscope got : array<uint>
            got |> resize(n)
            var past = 0
            unsafe {
                let o = reinterpret<uint?>(outb.host)
                for (i in range(n)) {
                    got[i] = o[i]
                }
                for (i in range(n, slack)) {
                    past += o[i] == 0xDEADBEEFu ? 0 : 1
                }
            }
            var inscope want <- copy_span(words, 0, n)
            check_exact(t, "n {n}: the words back through the device", got, want)
            t |> equal(past, 0, "n {n}: the words past n keep their poison ({past} of 4 written)")
            cuda_mem_free(dev)
            cuda_mem_free_host(inb.host)
            cuda_mem_free_host(outb.host)
        }
    }
}

//! the Vulkan cell's fixture: a partial 64-tile of rows at a nonzero window base, the f16 mirror's slack rows poisoned
def fa_h64_run(t : T?; window : int) {
    fa_run(t, 64, window)
}

//! the driver's flash ladder (`cud_fa_enc`) twice over the same rows: the f32 store into `bufs[3]`, the f16 one into `o16`;
//! under `narrow` the 16-row stamps of head 512 or 256 themselves, the ladder handing a whole pass there to the wide tile
def private fa_launch(t : T?; hs : int; gated, sink : bool; bufs : uint64[4]; o16 : uint64; sinkh : array<float>; var pc : FaArgs; wgs : int64; narrow : bool) {
    var s = g_cud.stream
    let psink = sink ? buf_upload(sinkh, s) : 0ul
    let bufs16 = fixed_array(bufs[0], bufs[1], bufs[2], o16)
    if (narrow && hs == 512) {
        enc_fa_khr_h512_cls(s, bufs, pc, wgs)
        enc_fa_khr_h512_f16_cls(s, bufs16, pc, wgs)
    } elif (narrow && gated) {
        enc_fa_cm2_h256_g_cls(s, bufs, pc, wgs)
        enc_fa_cm2_h256_g_f16_cls(s, bufs16, pc, wgs)
    } elif (narrow) {
        enc_fa_cm2_h256_cls(s, bufs, pc, wgs)
        enc_fa_cm2_h256_f16_cls(s, bufs16, pc, wgs)
    } else {
        cud_fa_enc(s, int64(hs), gated, false, sink, bufs, psink, pc, wgs)
        cud_fa_enc(s, int64(hs), gated, true, sink, bufs16, psink, pc, wgs)
    }
    if (sink) {
        t |> success(cud_sync(), "fa h{hs} sink: the launches land before the sink plane goes ({cuda_last_error()})")
        cuda_mem_free(psink)
    }
}

//! the flash tile at head `hs` (64, 96, 128 or 256), f32 and f16 out, against the CPU attention oracle; under `gated` the q rows carry [q | gate] a head (the h256 `G` stamps); under `sink` a per-head sink logit inside the scaled scores' range (the gpt-oss h64 stamps)
def fa_run(t : T?; hs, window : int; gated : bool = false; sink : bool = false; cap : float = 0.0; narrow : bool = false; rows : int = 77) {
    let nheads = 4
    let kv_mul = 2
    let w0 = 64
    let scale = 0.125
    var sinkh <- sink ? [for (hh in range(nheads)); 0.45 * float(hh) - 0.3] : array<float>()
    let qd = nheads * hs
    let qhs = gated ? 2 * hs : hs
    let qrow = nheads * qhs
    let kvd = (nheads / kv_mul) * hs
    let kpos = w0 + rows
    let kpad = kpos + int(RDEC_MIR_SLACK_ROWS)
    // the softcap fixture's wide q and k values (the Vulkan cell's): the scaled scores run past the cap, so the cap is load-bearing
    var qh <- row_fill(rows * qrow, 41, 0, cap != 0.0 ? 0.25 : 0.05, cap != 0.0 ? 9.0 : 1.8, 73)
    var kh <- row_fill(kpos * kvd, 17, 0, cap != 0.0 ? 0.15 : 0.03, cap != 0.0 ? 7.0 : 1.4, 97)
    var vh <- row_fill(kpos * kvd, 53, 0, 0.04, 1.7, 89)
    var kh16, vh16 : array<float16>
    kh16 |> resize(kpad * kvd)
    vh16 |> resize(kpad * kvd)
    for (i in range(kpad * kvd)) {   // the slack rows past the keys carry a large finite value: a probability not exactly zero would drag it in
        kh16[i] = float16(i < kpos * kvd ? kh[i] : 10000.0)
        vh16[i] = float16(i < kpos * kvd ? vh[i] : 10000.0)
    }
    let s = g_cud.stream
    var bufs = fixed_array(buf_upload(qh, s), buf_upload(kh16, s), buf_upload(vh16, s), buf_fill(rows * qd, Y_SENTINEL, s))
    let o16 = buf_fill(rows * qd, HALF_NAN, s)
    var pc = FaArgs(rows = uint(rows), w0 = uint(w0), qd = uint(qd), kvd = uint(kvd), kv_mul = uint(kv_mul), kvbase = 0u, scale = scale,
        qstride = uint(qrow), qhs = uint(qhs), window = uint(window), cap = cap, sinkoff = 0u, row0 = 0u, ring = 0u)
    let wgs = fa_stamp_wgs(cud_fa_khr(int64(hs)), int64(nheads), int64(rows))
    fa_launch(t, hs, gated, sink, bufs, o16, sinkh, pc, wgs, narrow)
    let cap_tag = cap != 0.0 ? " softcap {cap}" : ""
    let tag = "fa h{hs}{gated ? " gated" : ""}{sink ? " sink" : ""}{cap_tag}{narrow ? " 16-row arm" : ""} window {window}"
    t |> success(cud_sync(), "{tag}: the launches complete ({cuda_last_error()})")
    var y <- buf_download(bufs[3], rows * qd, type<float>)
    var y16 <- buf_download(o16, rows * qd, type<float16>)
    cuda_mem_free(bufs)
    cuda_mem_free(o16)
    var y_ref <- fa_oracle(qh, kh, vh, rows, w0, nheads, hs, kv_mul, kvd, scale, window, gated, sinkh, cap)
    check_rows(t, "{tag} vs the CPU attention oracle", y, y_ref, TILE_BAR, qd, hs)
    // the f16 twin's store rounds at 2^-11 = 4.9e-4 of the element, under the 2e-3 of the plane's largest the f32 tile's reassociation already takes
    var y16f <- [for (h in y16); float(h)]
    check_rows(t, "{tag}: the f16-out twin vs the CPU attention oracle", y16f, y_ref, TILE_BAR, qd, hs)
    if (gated || sink || cap != 0.0) {   // the ungated (sink-free, uncapped) oracle is the control the rows must miss
        let nosink : array<float>
        var qplain <- q_halves(qh, rows, nheads, hs, qhs)
        var y_plain <- fa_oracle(qplain, kh, vh, rows, w0, nheads, hs, kv_mul, kvd, scale, window, false, nosink)
        check_exceeds(t, "{tag}: the rows land off the {gated ? "ungated" : (sink ? "sink-free" : "uncapped")} oracle", y, y_plain, Bar(rel = 2e-3, abs_floor = 2e-3 * logits_maxabs(y_plain)))
        delete qplain
        delete y_plain
    }
    delete sinkh
    delete y16f
    delete y
    delete y16
    delete y_ref
    delete qh
    delete kh
    delete vh
    delete kh16
    delete vh16
}

[test(description = "The cm2 flash tile at head 64, f32 and f16 out, matches fa_oracle within 2e-3 of the plane's largest magnitude whole and under a 40-key window, and the gpt-oss sink stamps match it under a per-head sink logit, off the sink-free control.")]
def test_cud_fa_h64(t0 : T?) {
    t0 |> run("CUDA cm2 flash tile at head 64, f32 and f16 out == the CPU attention oracle, whole and under a 40-key window; the sink stamps (gpt-oss) seeded with a per-head sink logit, whole and under the window") <| @(t : T?) {
        if (!(ensure_fa_cm2_h64_cls() && ensure_fa_cm2_h64_f16_cls() && ensure_fa_cm2_h64_sink_cls() && ensure_fa_cm2_h64_sink_f16_cls())) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        fa_h64_run(t, 0)
        fa_h64_run(t, 40)
        fa_run(t, 64, 0, false, true)
        fa_run(t, 64, 40, false, true)
    }
}

//! one nvfp4 store arm: the token stamp (rows at their token blocks' positions, two regions) or the window stamp (rows from
//! `pos0`), the mirror bytes against the CPU cache's own codec, every byte outside the stored rows left at its fill; under
//! `plane` the token rows' regions start past 4 GiB of it
def private cud_nv4_store_arm(t : T?; window : bool; plane : uint64 = 0ul) {
    let kv = KVDtype.nvfp4
    let pos0 = 4
    var st <- nv4_ks_staged()
    var sr <- store_rows(kv, NV4_KS_KVD, st, window, pos0)
    let tag = "kv_nv4_store{window ? "_b rows from pos0" : " rows at their token positions"}{far_place(plane)}"
    let mir_bytes = mirror_bytes(kv, 2 * KS_POS_PER_REGION * NV4_KS_KVD / 32)
    var fill <- [for (_i in range(mir_bytes / 4)); MIRROR_FILL]
    var s = g_cud.stream
    var toks := sr.toks
    toks_move(toks, far_units_at(kv, plane))
    let mir = store_mirror_binds(plane, fill)
    let bufs = fixed_array(buf_upload(sr.k, s), buf_upload(sr.v, s), mir.k, mir.v, buf_upload(toks, s))
    delete toks
    var pa = KvQStoreArgs(kvd = uint(NV4_KS_KVD), rows = uint(KS_ROWS), layerbase = uint(layer_base(kv)), pos0 = uint(pos0))
    let wgs = kv_store_wgs(int64(NV4_KS_KVD * KS_ROWS))
    if (window) {
        enc_kv_nv4_store_b_cls(s, fixed_array(bufs[0], bufs[1], bufs[2], bufs[3]), pa, wgs)
    } else {
        enc_kv_nv4_store_cls(s, bufs, pa, wgs)
    }
    t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
    far_store_fill(t, tag, kv, plane, mir_bytes)
    var got_k <- buf_download(store_read_at(kv, plane, mir.k), mir_bytes, type<uint8>)
    var got_v <- buf_download(store_read_at(kv, plane, mir.v), mir_bytes, type<uint8>)
    nv4_store_checks(t, tag, sr, mir_bytes, got_k, got_v)
    mirror_cell_free([bufs[0], bufs[1], bufs[4]], plane, mir.k, mir.v)
    delete got_k
    delete got_v
    delete fill
    delete sr
}

//! a store cell's K and V binds: a plane of `fill` each, or under `plane` the far region's two (V `FAR_HALF_ROOM` after K)
def private store_mirror_binds(plane : uint64; fill : array<uint>) : tuple<k : uint64; v : uint64> {
    var s = g_cud.stream
    return (k = plane, v = plane + FAR_HALF_ROOM) if (plane != 0ul)
    return (k = buf_upload(fill, s), v = buf_upload(fill, s))
}

//! where a store cell reads a side's mirror back: the side's bind `own`, under `plane` at `kv`'s far region of it
def private store_read_at(kv : KVDtype; plane, own : uint64) : uint64
    => plane == 0ul ? own : own + far_bytes_of(kv)

//! a far store cell's control: the bytes a 32-bit byte offset reaches in `plane` keep their fill; with no plane, no check
def private far_store_fill(t : T?; tag : string; kv : KVDtype; plane : uint64; mir_bytes : int) {
    return if (plane == 0ul)
    var inscope near <- buf_download(plane + far_bytes_of(kv) - FAR_WRAP, mir_bytes + int(FAR_HALF_ROOM), type<uint8>)
    var inscope kept <- [for (_i in range(length(near))); MIRROR_FILL_BYTE]
    check_exact(t, "{tag}: the bytes a 32-bit byte offset reaches against their fill", near, kept)
}

//! every row of `toks` `units` further into the mirror
def private toks_move(var toks : array<TokMeta>; units : uint) {
    for (tk in toks) {
        tk.mirbase += units
    }
}

//! a mirror cell's planes freed: `others`, and the K and V binds - each its own block, or under `plane` that one block
def private mirror_cell_free(others : array<uint64>; plane, k, v : uint64) {
    for (b in others) {
        cuda_mem_free(b)
    }
    if (plane != 0ul) {
        cuda_mem_free(plane)
    } else {
        cuda_mem_free(k)
        cuda_mem_free(v)
    }
}

//! the q8_0 token store again at regions whose bytes start past 4 GiB of one plane; a skip where the card has no room
def private cud_q8_store_far(t : T?) {
    let plane = far_attn_plane(t, "kv_q8_store rows at regions past 4 GiB of the mirror", KVDtype.q8_0)
    if (plane != 0ul) {
        cud_q8_store_arm(t, false, plane)
    }
}

//! one q8_0 store arm: the token stamp (rows at their token blocks' positions, two regions) or the window stamp (rows from
//! `pos0`), the mirror bytes against the CPU cache's own codec, every byte outside the stored rows left at its fill
def private cud_q8_store_arm(t : T?; window : bool; plane : uint64 = 0ul) {
    let kv = KVDtype.q8_0
    let pos0 = 4
    let tag = (window ? "kv_q8_store_b rows from pos0" : "kv_q8_store rows at their token positions") + far_place(plane)
    var st <- ks_staged()
    var sr <- store_rows(kv, KS_KVD, st, window, pos0)
    let wgs = kv_store_wgs(int64(KS_ROW_BLOCKS * KS_ROWS * 32))
    let mir_bytes = mirror_bytes(kv, 2 * KS_REGION_BLOCKS)
    var fill <- [for (_i in range(mir_bytes / 4)); MIRROR_FILL]
    var s = g_cud.stream
    var toks := sr.toks
    toks_move(toks, far_units_at(kv, plane))
    let mir = store_mirror_binds(plane, fill)
    let bufs = fixed_array(buf_upload(sr.k, s), buf_upload(sr.v, s), mir.k, mir.v, buf_upload(toks, s))
    delete toks
    var pa = KvQStoreArgs(kvd = uint(KS_KVD), rows = uint(KS_ROWS), layerbase = uint(ODD_LAYERBASE), pos0 = uint(pos0))
    if (window) {
        enc_kv_q8_store_b_cls(s, fixed_array(bufs[0], bufs[1], bufs[2], bufs[3]), pa, wgs)
    } else {
        enc_kv_q8_store_cls(s, bufs, pa, wgs)
    }
    t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
    var want_k <- codec_want(kv, sr.k, sr.blocks, mir_bytes, KS_KVD)
    var want_v <- codec_want(kv, sr.v, sr.blocks, mir_bytes, KS_KVD)
    t |> equal(clamp_inf_scales(want_k, kv), 1, "{tag}: the K fixture's one block past the half range reaches the scale clamp")
    t |> equal(clamp_inf_scales(want_v, kv), 1, "{tag}: the V fixture's one block past the half range reaches the scale clamp")
    far_store_fill(t, tag, kv, plane, mir_bytes)
    var got_k <- buf_download(store_read_at(kv, plane, mir.k), mir_bytes, type<uint8>)
    var got_v <- buf_download(store_read_at(kv, plane, mir.v), mir_bytes, type<uint8>)
    check_exact(t, "{tag}, K vs the CPU cache's bytes (a scale past the half range clamped)", got_k, want_k)
    check_exact(t, "{tag}, V vs the CPU cache's bytes (a scale past the half range clamped)", got_v, want_v)
    t |> equal(int(int8(got_k[sr.blocks[0] * block_bytes(kv) + 2 + 5])), -127, "{tag}: the block's negative maximum quantizes to -127")
    mirror_cell_free([bufs[0], bufs[1], bufs[4]], plane, mir.k, mir.v)
    delete want_k
    delete want_v
    delete got_k
    delete got_v
    delete fill
    delete sr
}

[test(description = "The q8_0 K/V store at token rows and at window rows writes the CPU cache codec's mirror bytes bit for bit, a block scale past the half range clamped and every byte outside the stored rows left at its fill; the token rows again at regions whose bytes start past 4 GiB of the mirror, the bytes a 32-bit byte offset would reach left at their fill.")]
def test_cud_q8_kv_store(t0 : T?) {
    t0 |> run("CUDA q8_0 K/V store == the CPU cache's bytes, at token rows and at window rows; a block scale past the half range clamped") <| @(t : T?) {
        if (!ensure_kv_q8_store_cls() || !ensure_kv_q8_store_b_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        cud_q8_store_arm(t, false)
        cud_q8_store_arm(t, true)
        cud_q8_store_far(t)
    }
}

[test(description = "The nvfp4 K/V store at token rows and at window rows writes the CPU cache codec's mirror bytes bit for bit - a sub-block past the scale range saturated at 0x7E, an all-zero sub-block at the scale floor - and every byte outside the stored rows left at its fill.")]
def test_cud_nv4_kv_store(t0 : T?) {
    t0 |> run("CUDA nvfp4 K/V store == the CPU cache's bytes, at token rows and at window rows") <| @(t : T?) {
        if (!ensure_kv_nv4_store_cls() || !ensure_kv_nv4_store_b_cls()) {
            t |> skip("no CUDA device with NVRTC and the e2m1 converts")
            return
        }
        cud_nv4_store_arm(t, false)
        cud_nv4_store_arm(t, true)
    }
}

let private FAR_ROOM_BYTES = 536_870_912ul   //! the device memory a far cell leaves free beside its plane
let private FAR_V_BYTES = 14_400ul           //! where a far rope cell's V rows start in its K rows' plane: whole 16-byte words, past the K rows' mirror
let private FAR_WRAP = 4_294_967_296ul       //! what a 32-bit offset drops

//! a far cell's plane, `bytes` of `fill`; 0 after a skip where the card has no room for it beside `FAR_ROOM_BYTES`, or refuses it
def private far_plane(t : T?; what : string; bytes : uint64; fill : uint8) : uint64 {
    if (cuda_device_free_memory() < bytes + FAR_ROOM_BYTES) {
        t |> skip("{what}: a plane of {int64(bytes) >> 20l} MiB with {int64(FAR_ROOM_BYTES) >> 20l} MiB to spare is more than the card has free")
        return 0ul
    }
    let plane = cuda_mem_alloc(bytes)
    if (plane == 0ul) {
        t |> skip("{what}: the card refused a plane of {int64(bytes) >> 20l} MiB ({cuda_last_error()})")
        return 0ul
    }
    cuda_memset_d8(plane, fill, bytes, g_cud.stream)
    return plane
}

//! the nvfp4 token store again at regions whose bytes start past 4 GiB of one plane; a skip where the card has no room
def private cud_nv4_store_far(t : T?) {
    let plane = far_attn_plane(t, "kv_nv4_store rows at regions past 4 GiB of the mirror", KVDtype.nvfp4)
    if (plane != 0ul) {
        cud_nv4_store_arm(t, false, plane)
    }
}

[test(description = "The nvfp4 K/V token store lands its rows at regions whose bytes start past 4 GiB of the mirror plane, the CPU cache codec's bytes bit for bit, and leaves the bytes a 32-bit byte offset would reach at their fill.")]
def test_cud_nv4_kv_store_far(t0 : T?) {
    t0 |> run("CUDA nvfp4 K/V store past 4 GiB of the mirror == the CPU cache's bytes") <| @(t : T?) {
        if (!ensure_kv_nv4_store_cls()) {
            t |> skip("no CUDA device with NVRTC and the e2m1 converts")
            return
        }
        cud_nv4_store_far(t)
    }
}

//! one shadow arm: `SH_MIRROR_POS` positions of `kvd` in the mirror from block `ODD_LAYERBASE`, the pass over positions
//! [SH_POS0, SH_POS0 + SH_ROWS) against the CPU dequant rounded to half and clamped, the rows outside the pass left at their NaN fill
def private cud_shadow_arm(t : T?; kv : KVDtype; kvd : int) {
    let tq4 = kv == KVDtype.tq4
    let nv4 = kv == KVDtype.nvfp4
    let tag = tq4 ? "kv_tq4_shadow" : (nv4 ? "kv_nv4_shadow" : "kv_q8_shadow")
    var kf <- row_fill(SH_MIRROR_POS * kvd, 37, 11, 0.071, 3.3)
    var vf <- row_fill(SH_MIRROR_POS * kvd, 29, 5, 0.043, 2.0, 89)
    for (i in range(32)) {
        kf[SH_POS0 * kvd + i] *= PAST_HALF_VALUES
    }
    var km <- codec_mirror_of_stored(kv, kf, SH_MIRROR_POS, kvd, layer_base(kv))
    var vm <- codec_mirror_of_stored(kv, vf, SH_MIRROR_POS, kvd, layer_base(kv))
    let halves = SH_MIRROR_POS * kvd
    var nanfill <- [for (_i in range(halves / 2)); HALF_NAN_PAIR]
    var s = g_cud.stream
    let bufs = fixed_array(buf_upload(km.bytes, s), buf_upload(vm.bytes, s), buf_upload(nanfill, s), buf_upload(nanfill, s))
    var pa = KvQShadowArgs(kvd = uint(kvd), pos0 = uint(SH_POS0), rows = uint(SH_ROWS), layerbase = uint(layer_base(kv)))
    let wgs = int64((kvd / 32 * SH_ROWS + 255) / 256)
    if (tq4) {
        enc_kv_tq4_shadow_cls(s, bufs, pa, wgs)
    } elif (nv4) {
        enc_kv_nv4_shadow_cls(s, bufs, pa, wgs)
    } else {
        enc_kv_q8_shadow_cls(s, bufs, pa, wgs)
    }
    t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
    var got_k <- buf_download(bufs[2], halves, type<uint16>)
    var got_v <- buf_download(bufs[3], halves, type<uint16>)
    var want_k, want_v : array<uint16>
    want_k |> resize(halves)
    want_v |> resize(halves)
    want_k |> fill(HALF_NAN)
    want_v |> fill(HALF_NAN)
    var clamped = 0
    for (i in range(SH_POS0 * kvd, (SH_POS0 + SH_ROWS) * kvd)) {
        want_k[i] = uint16(f32_to_f16(clamp(km.deq[i], -65504.0, 65504.0)))
        want_v[i] = uint16(f32_to_f16(clamp(vm.deq[i], -65504.0, 65504.0)))
        clamped += (uint(want_k[i]) & 0x7FFFu) == uint(HALF_MAX) ? 1 : 0
    }
    if (nv4) {
        t |> equal(clamped, 0, "{tag}: an nvfp4 value is 6 x 448 at most, inside the half range - no half reads the clamp")
    } else {
        t |> success(clamped > 0, "{tag}: the fixture's block past the half range reaches the clamp ({clamped} halves at 65504)")
    }
    check_exact(t, "{tag} K rows vs the CPU dequant as halves, clamped to the half range", got_k, want_k)
    check_exact(t, "{tag} V rows vs the CPU dequant as halves", got_v, want_v)
    cuda_mem_free(bufs)
    delete got_k
    delete got_v
    delete want_k
    delete want_v
    delete nanfill
    delete kf
    delete vf
    delete km
    delete vm
}

[test(description = "The q8_0 and tq4 mirrors' f16 shadow pass writes the CPU dequant rounded to half and clamped at 65504 bit for bit over its rows, the rows outside the pass left at their NaN fill.")]
def test_cud_kv_shadow(t0 : T?) {
    t0 |> run("CUDA block-codec mirror's f16 shadow == the CPU dequant rounded to half and clamped, bit for bit, the rows outside the pass left alone") <| @(t : T?) {
        if (!ensure_kv_q8_shadow_cls() || !ensure_kv_tq4_shadow_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        cud_shadow_arm(t, KVDtype.q8_0, 96)
        cud_shadow_arm(t, KVDtype.tq4, 128)
    }
}

[test(description = "The nvfp4 mirror's f16 shadow pass writes the CPU dequant as halves bit for bit over its rows - every value exact in a half - the rows outside the pass left at their NaN fill.")]
def test_cud_nv4_kv_shadow(t0 : T?) {
    t0 |> run("CUDA nvfp4 mirror's f16 shadow == the CPU dequant as halves, bit for bit, the rows outside the pass left alone") <| @(t : T?) {
        if (!ensure_kv_nv4_shadow_cls()) {
            t |> skip("no CUDA device with NVRTC and the e2m1 converts")
            return
        }
        cud_shadow_arm(t, KVDtype.nvfp4, 192)
        cud_shadow_arm(t, KVDtype.nvfp4, 128)
    }
}

//! the block-codec row stamp of `kv` over `bufs`: the sink stamp under `sinks`, nvfp4's pick-list stamp over the list plane
//! `qlst` where one is bound, the two-head slab under `g2`, nvfp4's product stamp under `product`
def private cud_blk_attn_launch(t : T?; tag : string; kv : KVDtype; g2, product : bool; sinks : array<float>; qlst : uint64; bufs : uint64[8]; pa : DaAttnArgs; rowwg : int64) {
    var s = g_cud.stream
    var pc = pa
    if (!empty(sinks)) {
        let psink = buf_upload(sinks, s)
        let sbufs = fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], bufs[5], bufs[6], bufs[7], psink)
        if (kv == KVDtype.nvfp4) {
            enc_da_attn_nv4_sink_cls(s, sbufs, pc, rowwg)
        } else {
            enc_da_attn_q8_sink_cls(s, sbufs, pc, rowwg)
        }
        t |> success(cud_sync(), "{tag}: the launch lands before the sink plane goes ({cuda_last_error()})")
        cuda_mem_free(psink)
    } elif (qlst != 0ul) {
        let qbufs = fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], bufs[5], bufs[6], bufs[7], qlst)
        if (product) {
            enc_da_attn_nv4m_qsa_cls(s, qbufs, pc, rowwg)
        } else {
            enc_da_attn_nv4_qsa_cls(s, qbufs, pc, rowwg)
        }
    } elif (kv == KVDtype.nvfp4 && g2) {
        enc_da_attn_nv4_g2_cls(s, bufs, pc, rowwg)
    } elif (product) {
        enc_da_attn_nv4m_cls(s, bufs, pc, rowwg)
    } elif (kv == KVDtype.nvfp4) {
        enc_da_attn_nv4_cls(s, bufs, pc, rowwg)
    } elif (g2) {
        enc_da_attn_q8_g2_cls(s, bufs, pc, rowwg)
    } else {
        enc_da_attn_q8_cls(s, bufs, pc, rowwg)
    }
    t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
}

let private DA_QSA_RATIO = 4   //! the pick-list arms' cells an indexer block
let private FAR_HALF_ROOM = 2_097_152ul   //! a far attention cell's room for one side's mirror: V starts this far after K, whole 16-byte words
let private FAR_BYTES = 4_320_000_000l    //! where a far block-codec region starts, at the least: past what a 32-bit byte offset holds

//! the units ahead of a far region of `kv`: its bytes start past `FAR_BYTES`, on a 16-byte word as a region's do (eight
//! units of any block codec are whole words)
def private far_units_of(kv : KVDtype) : int => (int(FAR_BYTES / int64(block_bytes(kv))) / 8 + 1) * 8

//! the bytes ahead of a far region of `kv`
def private far_bytes_of(kv : KVDtype) : uint64 => uint64(far_units_of(kv)) * uint64(block_bytes(kv))

//! a far attention cell's plane - K's mirror `far_units_of(kv)` units in, V's `FAR_HALF_ROOM` after it; 0 after a skip
def private far_attn_plane(t : T?; tag : string; kv : KVDtype) : uint64
    => far_plane(t, tag, far_bytes_of(kv) + 2ul * FAR_HALF_ROOM, MIRROR_FILL_BYTE)

//! what a far cell's tag ends on
def private far_place(plane : uint64) : string => plane != 0ul ? ", its region past 4 GiB of the mirror" : ""

//! the units a cell's rows' region sits at: `kv`'s far region under `plane`, the mirror's head with none
def private far_units_at(kv : KVDtype; plane : uint64) : uint => plane != 0ul ? uint(far_units_of(kv)) : 0u

//! `k` and `v`, each side's mirror - bytes or halves - at a plane's far region: K's at `at`, V's `FAR_HALF_ROOM` after it
def private far_attn_put(t : T?; tag : string; at : uint64; k, v : array<auto(TT)>) {
    var s = g_cud.stream
    let kn = uint64(long_length(k)) * uint64(typeinfo sizeof(type<TT>))
    let vn = uint64(long_length(v)) * uint64(typeinfo sizeof(type<TT>))
    let put = (kn <= FAR_HALF_ROOM && vn <= FAR_HALF_ROOM && cuda_memcpy_htod(at, unsafe(addr<void?>(k[0])), kn, s)
        && cuda_memcpy_htod(at + FAR_HALF_ROOM, unsafe(addr<void?>(v[0])), vn, s))
    t |> success(put, "{tag}: both mirrors land at the far region ({cuda_last_error()})")
}

//! a decode attention cell's K and V binds: each side's own upload of its mirror, or under `plane` the far region's
//! planes with both mirrors put there
def private attn_mirror_binds(t : T?; tag : string; kv : KVDtype; plane : uint64; k, v : array<uint8>) : tuple<k : uint64; v : uint64> {
    var s = g_cud.stream
    return (k = buf_upload(k, s), v = buf_upload(v, s)) if (plane == 0ul)
    far_attn_put(t, tag, plane + far_bytes_of(kv), k, v)
    return (k = plane, v = plane + FAR_HALF_ROOM)
}

//! a block-codec decode attention arm again over a region whose bytes start past 4 GiB of one plane; a skip where the
//! card has no room for it
def private cud_blk_attn_far(t : T?; kv : KVDtype; nsplit : int = 1; product : bool = true; qsa : bool = false) {
    let plane = far_attn_plane(t, "a decode attention arm of {kv} past 4 GiB of the mirror", kv)
    if (plane != 0ul) {
        cud_blk_attn_arm(t, nheads = 8, kv_mul = 4, nsplit = nsplit, kv = kv, product = product, qsa = qsa, plane = plane)
    }
}

//! a decode attention cell's eight planes freed: every one its own block, or under `plane` the K and V binds that one block
def private attn_planes_free(bufs : uint64[8]; plane : uint64) {
    for (i in range(8)) {
        if (plane == 0ul || (i != 1 && i != 2)) {
            cuda_mem_free(bufs[i])
        }
    }
    if (plane != 0ul) {
        cuda_mem_free(plane)
    }
}

//! the row's list plane over `keys` cells - its entry count, then every whole block but one of three, then the unfinished
//! block, `qsa_lw` words as the decode driver sizes them - and the cells the pick-list stamp walks in order, the unfinished
//! block's cells past the row's own position dropped; with no `qsa`, no plane and every cell
def private da_walk(keys : int; qsa : bool) : tuple<words : array<uint>; cells : array<int>> {
    var words : array<uint>
    if (!qsa) {
        return <- (words <- words, cells <- [for (c in range(keys)); c])
    }
    var cells : array<int>
    words |> resize((keys / DA_QSA_RATIO + 2 + 15) / 16 * 16)
    var n = 0
    for (b in range((keys + DA_QSA_RATIO - 1) / DA_QSA_RATIO)) {
        if (b % 3 != 1 || (b + 1) * DA_QSA_RATIO > keys) {
            words[1 + n] = uint(b)
            n++
            cells |> push_from([for (c in range(b * DA_QSA_RATIO, min((b + 1) * DA_QSA_RATIO, keys))); c])
        }
    }
    words[0] = uint(n)
    return <- (words <- words, cells <- cells)
}

//! rows `cells` of `rows`, `kvd` floats each, in order
def private rows_at(rows : array<float>; cells : array<int>; kvd : int) : array<float> => <- [for (i in range(length(cells) * kvd)); rows[cells[i / kvd] * kvd + i % kvd]]

//! every head's CPU attention row of `q` over the first `keys` rows of `kk` and `vv`, under `sinks` where it holds a logit a head
def private heads_oracle(q, kk, vv : array<float>; nheads, kv_mul, hs, keys : int; scale : float; sinks : array<float>) : array<float> {
    let kvd = nheads / kv_mul * hs
    var y : array<float>
    y |> resize(nheads * hs)
    for (hh in range(nheads)) {
        attn_row_oracle(q, hh * hs, kk, 0, vv, 0, kvd, hh, hs, kv_mul, keys, scale, y, hh * hs, 0, 0.0, !empty(sinks), empty(sinks) ? 0.0 : sinks[hh])
    }
    return <- y
}

//! the block-codec decode attention of one row over `kv`'s mirror against the CPU attention over the rows the CPU codec reads
//! back - a pick-list arm (`qsa`) the listed cells alone, in order -, off the controls: the rows before their quantization (the
//! same rows with no sink under `sink`), under `qsa` the first keys in order, and on nvfp4 the query in the other stamp's form;
//! `product` asks nvfp4's product stamp where the slab has one
def private cud_blk_attn_arm(t : T?; nheads, kv_mul : int; sink : bool = false; nsplit : int = 1; kv : KVDtype = KVDtype.q8_0; hs : int = 64;
                             product : bool = true; qsa : bool = false; plane : uint64 = 0ul) {
    let g2 = !sink && da_slab_is_g2(int64(kv_mul))   // the sink stamp is the four-head slab's
    let nv4m = product && kv == KVDtype.nvfp4 && !sink && !g2
    let kvd = nheads / kv_mul * hs
    let qd = nheads * hs
    let keys = qsa ? 450 : 300   // past the 256-key chunk, so the running max rescales; under eight pieces of 64 the last pieces are empty
    let base = layer_base(kv)
    let pieces = nsplit > 1 ? " in {nsplit} pieces" : ""
    let tag = "da_attn_{kv == KVDtype.nvfp4 ? (nv4m ? "nv4m" : "nv4") : "q8"}{sink ? "_sink" : (g2 ? "_g2" : "")}{qsa ? "_qsa" : ""} {nheads} heads over {nheads / kv_mul} of {hs}, {keys} keys{pieces}{far_place(plane)}"
    var q <- row_fill(qd, 41, 3, 0.05, 1.8, 73)
    for (i in range(qd)) {   // an irregular factor an element: the query's q8_0 quant off a regular ramp is a coin flip between two f32 orders
        q[i] *= 1.0 + 0.011 * float((i * 7919) % 97) / 97.0
    }
    var kf <- row_fill(keys * kvd, 17, 5, 0.03, 1.4)
    var vf <- row_fill(keys * kvd, 53, 7, 0.04, 1.7, 89)
    var km <- codec_mirror_of_stored(kv, kf, keys, kvd, base)
    var vm <- codec_mirror_of_stored(kv, vf, keys, kvd, base)
    var walk <- da_walk(keys, qsa)
    let walked = length(walk.cells)
    if (qsa) {
        t |> success(walked > 256 && walked < keys, "{tag}: the list walks {walked} cells, past one 256-key chunk and short of every cell")
    }
    var inscope kq <- rows_at(km.deq, walk.cells, kvd)
    var inscope vq <- rows_at(vm.deq, walk.cells, kvd)
    var qrt <- kv == KVDtype.nvfp4 ? nv4_query_roundtrip(q, hs, nv4m) : q8_query_roundtrip(q)
    let scale = 1.0 / sqrt(float(hs))
    var sinks <- sink ? sink_logits(qrt, kq, nheads, hs, kv_mul, walked, kvd, scale) : array<float>()
    var y_ref <- heads_oracle(qrt, kq, vq, nheads, kv_mul, hs, walked, scale, sinks)
    var inscope kfq <- rows_at(kf, walk.cells, kvd)
    var inscope vfq <- rows_at(vf, walk.cells, kvd)
    var y_ctrl <- sink ? heads_oracle(qrt, kq, vq, nheads, kv_mul, hs, walked, scale, array<float>()) : heads_oracle(qrt, kfq, vfq, nheads, kv_mul, hs, walked, scale, array<float>())
    var toks <- [TokMeta(pos = uint(keys - 1), cnt = uint(keys), mirbase = far_units_at(kv, plane))]
    let rowwg = da_attn_row_wgs(int64(nheads), int64(kv_mul), int64(nsplit))
    let cntoff = nheads * nsplit * (hs + 2)   // the split form's partials, the arrival counters past them (the driver's `attn_cnt_off` at one row)
    var pa = DaAttnArgs(kvd = uint(kvd), hs = uint(hs), kv_mul = uint(kv_mul), kbase = uint(base), vbase = uint(base), scale = scale,
        qstride = uint(hs), gated = 0u, window = 0u, cap = 0.0, nsplit = uint(nsplit), rqk = DA_RQ_NONE, sinkoff = 0u, rowwg = uint(rowwg),
        qrow = uint(qd), cntoff = uint(cntoff), ring = 0u)
    if (qsa) {
        pa.qsa_ratio = uint(DA_QSA_RATIO)
        pa.qsa_lw = uint(length(walk.words))
    }
    var s = g_cud.stream
    let mir = attn_mirror_binds(t, tag, kv, plane, km.bytes, vm.bytes)
    let bufs = fixed_array(buf_upload(q, s), mir.k, mir.v, buf_fill(qd, Y_SENTINEL, s), buf_upload(toks, s),
        buf_fill(cntoff + 64, 0.0, s), buf_fill(64, 0.0, s), buf_fill(64, 0.0, s))
    let qlst = qsa ? buf_upload(walk.words, s) : 0ul
    cud_blk_attn_launch(t, tag, kv, g2, nv4m, sinks, qlst, bufs, pa, rowwg)
    var y <- buf_download(bufs[3], qd, type<float>)
    let bar = Bar(rel = 1e-4, poison_of_max = true, poison_abs = 0.5)
    check_rows(t, "{tag} vs the CPU attention over the dequantized rows", y, y_ref, bar, qd)
    check_exceeds(t, "{tag} control: the attention over the {sink ? "same rows with no sink" : "rows before their quantization"}", y, y_ctrl, bar)
    if (qsa) {
        var inscope y_first <- heads_oracle(qrt, km.deq, vm.deq, nheads, kv_mul, hs, walked, scale, array<float>())
        check_exceeds(t, "{tag} control: the attention over the first {walked} keys in order", y, y_first, bar)
    }
    if (kv == KVDtype.nvfp4 && !sink) {
        var inscope q_other <- nv4_query_roundtrip(q, 64, !nv4m)
        var inscope y_other <- heads_oracle(q_other, kq, vq, nheads, kv_mul, hs, walked, scale, array<float>())
        check_exceeds(t, "{tag} control: the attention under the query's other form", y, y_other, bar)
    }
    attn_planes_free(bufs, plane)
    if (qsa) {
        cuda_mem_free(qlst)
    }
    delete sinks
    delete y
    delete y_ref
    delete y_ctrl
    delete toks
    delete qrt
    delete walk
    delete km
    delete vm
    delete kf
    delete vf
    delete q
}

[test(description = "The q8_0 decode attention stamps (four- and two-head slabs, the eight-piece split form, the gpt-oss sink stamp) match the CPU attention over the dequantized mirror rows at 300 keys within 1e-4, off the unquantized or sink-free control, the four-head stamp again over a region whose bytes start past 4 GiB of the mirror.")]
def test_cud_q8_da_attn(t0 : T?) {
    t0 |> run("CUDA decode attention's q8_0 stamps == the CPU attention over the dequantized mirror rows, the four-head and the two-head slab, and the sink stamp (gpt-oss) under a per-head sink logit") <| @(t : T?) {
        if (!(ensure_da_attn_q8_cls() && ensure_da_attn_q8_g2_cls() && ensure_da_attn_q8_sink_cls())) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        cud_blk_attn_arm(t, nheads = 8, kv_mul = 4)
        cud_blk_attn_arm(t, nheads = 4, kv_mul = 2)
        cud_blk_attn_arm(t, nheads = 8, kv_mul = 4, nsplit = 8)   // the split form: eight pieces, the last-arriving one combining
        cud_blk_attn_arm(t, nheads = 8, kv_mul = 8, sink = true)
        cud_blk_attn_arm(t, nheads = 8, kv_mul = 8, sink = true, nsplit = 8)   // ... and the sink seeded at the combine
        cud_blk_attn_far(t, KVDtype.q8_0)
    }
}

[test(description = "The nvfp4 decode attention stamps match the CPU attention over the dequantized mirror rows at 300 keys within 1e-4: the float-query stamps (four- and two-head slabs, the eight-piece split form, the sink stamp, a head of 128) under the query as it arrives, the product stamp (one piece and eight, heads of 64 and of 256 over an eight-head group) under the query rounded through the cache's codec - each off the unquantized or sink-free control and off the other stamp's query; the float-query stamp and the product stamp, one piece and eight, again over a region whose bytes start past 4 GiB of the mirror.")]
def test_cud_nv4_da_attn(t0 : T?) {
    t0 |> run("CUDA decode attention's nvfp4 stamps (float-query and product) == the CPU attention over the dequantized mirror rows") <| @(t : T?) {
        if (!(ensure_da_attn_nv4_cls() && ensure_da_attn_nv4_g2_cls() && ensure_da_attn_nv4_sink_cls() && ensure_da_attn_nv4m_cls())) {
            t |> skip(fp4_stamp_skip("no CUDA device with NVRTC and the e2m1 converts"))
            return
        }
        let nv4 = KVDtype.nvfp4
        cud_blk_attn_arm(t, nheads = 8, kv_mul = 4, kv = nv4, product = false)
        cud_blk_attn_arm(t, nheads = 4, kv_mul = 2, kv = nv4, product = false)
        cud_blk_attn_arm(t, nheads = 8, kv_mul = 4, nsplit = 8, kv = nv4, product = false)
        cud_blk_attn_arm(t, nheads = 8, kv_mul = 8, sink = true, kv = nv4, product = false)
        cud_blk_attn_arm(t, nheads = 8, kv_mul = 8, sink = true, nsplit = 8, kv = nv4, product = false)
        cud_blk_attn_arm(t, nheads = 8, kv_mul = 4, kv = nv4, hs = 128, product = false)
        cud_blk_attn_arm(t, nheads = 8, kv_mul = 4, kv = nv4)
        cud_blk_attn_arm(t, nheads = 8, kv_mul = 4, nsplit = 8, kv = nv4)
        cud_blk_attn_arm(t, nheads = 16, kv_mul = 8, nsplit = 8, kv = nv4, hs = 256)
        cud_blk_attn_far(t, nv4, 1, false)
        cud_blk_attn_far(t, nv4)
        cud_blk_attn_far(t, nv4, 8)
    }
}

[test(description = "The nvfp4 decode attention's pick-list stamps of an indexer layer - the float-query stamp and the product stamp, each in one piece and in eight - match the CPU attention over the row's listed cells in order at 450 keys within 1e-4: every whole block of four but one of three, then the unfinished block, whose cells past the row's position the walk drops - each off the attention over the unquantized cells, over the first keys in order, and under the other stamp's query; both stamps again over a region whose bytes start past 4 GiB of the mirror.")]
def test_cud_nv4_da_attn_qsa(t0 : T?) {
    t0 |> run("CUDA decode attention's nvfp4 pick-list stamps (float-query and product) == the CPU attention over the listed cells") <| @(t : T?) {
        if (!(ensure_da_attn_nv4_qsa_cls() && ensure_da_attn_nv4m_qsa_cls())) {
            t |> skip(fp4_stamp_skip("no CUDA device with NVRTC and the e2m1 converts"))
            return
        }
        let nv4 = KVDtype.nvfp4
        cud_blk_attn_arm(t, nheads = 8, kv_mul = 4, kv = nv4, product = false, qsa = true)
        cud_blk_attn_arm(t, nheads = 8, kv_mul = 4, nsplit = 8, kv = nv4, product = false, qsa = true)
        cud_blk_attn_arm(t, nheads = 8, kv_mul = 4, kv = nv4, qsa = true)
        cud_blk_attn_arm(t, nheads = 8, kv_mul = 4, nsplit = 8, kv = nv4, qsa = true)
        cud_blk_attn_far(t, nv4, 1, false, true)
        cud_blk_attn_far(t, nv4, 1, true, true)
    }
}

let private GF_HEADS = 8
let private GF_KV_MUL = 4
let private GF_HS = 256
let private GF_ROWS = 3
let private GF_W0 = 150      //! the window's first position: its rows attend a hundred-odd cells, four of the tile's steps
let private GF_RATIO = 4
let private GF_BASE = 8      //! units before the layer's rows in the mirror: a head's run on a 16-byte word
let private GF_SCALE = 0.0625

//! the window cells' rows: the gated query panel ([q | gate] a head) and the same panel with each head's q half as the
//! product stamps score it - rounded through the nvfp4 codec at the tile's scale; the pick lists (a row's entry count, then
//! its listed blocks ascending - two blocks of three, and its own unfinished one) and their row width; the same blocks as
//! the masked tile reads them, a bit a block, and a row's mask words
struct private GatherRows {
    q, q4 : array<float>
    lst, mask : array<uint>
    lw, mw : int
}

def private gather_rows() : GatherRows {
    let qd = GF_HEADS * GF_HS
    var g : GatherRows
    g.q <- row_fill(GF_ROWS * 2 * qd, 41, 3, 0.05, 1.8, 73)
    g.q4 := g.q
    var head : array<float>
    head |> resize(GF_HS)
    for (r in range(GF_ROWS)) {
        for (h in range(GF_HEADS)) {
            let at = r * 2 * qd + h * 2 * GF_HS
            for (e in range(GF_HS)) {
                head[e] = g.q[at + e] * GF_SCALE
            }
            var back <- nv4_query_roundtrip(head, GF_HS, true)
            for (e in range(GF_HS)) {
                g.q4[at + e] = back[e] / GF_SCALE
            }
            delete back
        }
    }
    delete head
    g.lw = ((GF_W0 + GF_ROWS) / GF_RATIO + 2 + 15) / 16 * 16
    g.mw = ((GF_W0 + GF_ROWS) / GF_RATIO + 1 + 31) / 32
    g.lst |> resize(GF_ROWS * g.lw)
    g.mask |> resize(GF_ROWS * g.mw)
    for (r in range(GF_ROWS)) {
        let own = (GF_W0 + r) / GF_RATIO
        var n = 0
        for (b in range(own + 1)) {
            if (b % 3 != 1 || b == own) {
                g.lst[r * g.lw + 1 + n] = uint(b)
                g.mask[r * g.mw + (b >> 5)] |= 1u << uint(b & 31)
                n++
            }
        }
        g.lst[r * g.lw] = uint(n)
    }
    return <- g
}

//! the CPU attention of window row `r` over its listed cells at and before its own position - `q`'s head rows over the
//! dequantized K and V rows - under the heads' gates, into `out` at the row
def private gather_row_oracle(g : GatherRows; q, kdeq, vdeq : array<float>; r : int; var out : array<float>) {
    let qd = GF_HEADS * GF_HS
    let kvd = GF_HEADS / GF_KV_MUL * GF_HS
    var kk, vv : array<float>
    kk |> reserve(int(g.lst[r * g.lw]) * GF_RATIO * kvd)
    vv |> reserve(int(g.lst[r * g.lw]) * GF_RATIO * kvd)
    for (i in range(int(g.lst[r * g.lw]))) {
        for (j in range(GF_RATIO)) {
            let cell = int(g.lst[r * g.lw + 1 + i]) * GF_RATIO + j
            if (cell <= GF_W0 + r) {
                for (e in range(kvd)) {
                    kk |> push(kdeq[cell * kvd + e])
                    vv |> push(vdeq[cell * kvd + e])
                }
            }
        }
    }
    for (hh in range(GF_HEADS)) {
        let qat = r * 2 * qd + hh * 2 * GF_HS
        attn_row_oracle(q, qat, kk, 0, vv, 0, kvd, hh, GF_HS, GF_KV_MUL, length(kk) / kvd, GF_SCALE, out, r * qd + hh * GF_HS)
        for (e in range(GF_HS)) {
            out[r * qd + hh * GF_HS + e] *= 1.0 / (1.0 + exp(-q[qat + GF_HS + e]))
        }
    }
    delete kk
    delete vv
}

//! the window cells' bar against the CPU attention, an element of `want` at a time. Every operand is the oracle's exactly
//! (e2m1 x UE4M3 values, exact as halves and their products in f32), so a tile's error is its rounding steps': P rounded to
//! half, 2^-11 of the weighted |v|, and each of the `steps` - 1 rescales of the accumulator by a half alpha the same; the f16
//! out, 2^-11 of |y|; and each side's f32 score sums in its own order, 256 terms within 256 x 2^-24 of `qk` (the largest sum of
//! |q k| a score adds), which move y by twice that times `vmax` (the largest |v|); the head's gate, at most 1, only shrinks it
def private fp4_window_env(want : array<float>; vmax, qk : float; steps : int; f16out : bool) : array<float> {
    let half_ulp = 1.0 / 2048.0
    let scores = 2.0 * (2.0 * 256.0 * qk / 16777216.0) * vmax
    return <- [for (w in want); half_ulp * (float(steps) * vmax + (f16out ? abs(w) : 0.0)) + scores]
}

//! the largest sum of |q k| a window score adds: `GF_SCALE` x the largest head's sum of |q| x the largest |k|
def private fp4_window_qk(q, kdeq : array<float>) : float {
    var kmax = 0.0
    for (k in kdeq) {
        kmax = max(kmax, abs(k))
    }
    var qsum = 0.0
    for (r in range(GF_ROWS)) {
        for (h in range(GF_HEADS)) {
            let at = r * 2 * GF_HEADS * GF_HS + h * 2 * GF_HS
            var sum = 0.0
            for (e in range(GF_HS)) {
                sum += abs(q[at + e])
            }
            qsum = max(qsum, sum)
        }
    }
    return GF_SCALE * qsum * kmax
}

//! a window stamp's out plane `buf`: the rows as floats, and the out words past them that left their fill `fill`
def private window_out(buf : uint64; n, ywords : int; f16out : bool; fill : uint) : tuple<y : array<float>; past : int> {
    var y <- cud_mirror_floats(buf, n, f16out)
    var inscope words <- buf_download(buf, ywords + 16, type<uint>)
    var past = 0
    for (i in range(ywords, ywords + 16)) {
        past += words[i] == fill ? 0 : 1
    }
    return <- (y <- y, past = past)
}

//! an indexer tile's nvfp4 product stamp (gather, or `masked`) and its f16 stamp over the shadows fed the quantized query, each
//! against the CPU attention under the quantized query, every out word past the rows at its fill; the product stamp off the
//! attention under the query as it arrives
def private cud_fa_window_fp4_arm(t : T?; masked, f16out : bool) {
    let tag = "{masked ? "fa_mma_h256_g" : "fa_gather_h256_g"}{f16out ? "_f16" : ""}{masked ? "_qsa" : ""}_fp4"
    let qd = GF_HEADS * GF_HS
    let kvd = GF_HEADS / GF_KV_MUL * GF_HS
    let ctx = GF_W0 + GF_ROWS
    var g <- gather_rows()
    var kf <- row_fill(ctx * kvd, 17, 5, 0.03, 1.4)
    var vf <- row_fill(ctx * kvd, 53, 7, 0.04, 1.7, 89)
    var km <- codec_mirror_of_stored(KVDtype.nvfp4, kf, ctx, kvd, GF_BASE)
    var vm <- codec_mirror_of_stored(KVDtype.nvfp4, vf, ctx, kvd, GF_BASE)
    var ksh <- [for (x in km.deq); uint16(f32_to_f16(x))]
    var vsh <- [for (x in vm.deq); uint16(f32_to_f16(x))]
    var want, ctrl : array<float>
    want |> resize(GF_ROWS * qd)
    ctrl |> resize(GF_ROWS * qd)
    for (r in range(GF_ROWS)) {
        gather_row_oracle(g, g.q4, km.deq, vm.deq, r, want)
        gather_row_oracle(g, g.q, km.deq, vm.deq, r, ctrl)
    }
    var vmax = 0.0
    for (v in vm.deq) {
        vmax = max(vmax, abs(v))
    }
    var inscope env <- fp4_window_env(want, vmax, fp4_window_qk(g.q4, km.deq), masked ? 5 : 4, f16out)
    var s = g_cud.stream
    let n = GF_ROWS * qd
    let ywords = f16out ? n / 2 : n
    let fill = f16out ? HALF_NAN_PAIR : NAN_SENTINEL_BITS
    let ys = fixed_array(buf_fill(ywords + 16, fill, s), buf_fill(ywords + 16, fill, s))
    let dl = masked ? buf_upload(g.mask, s) : buf_upload(g.lst, s)
    let fbufs = fixed_array(buf_upload(g.q4, s), buf_upload(ksh, s), buf_upload(vsh, s), ys[1], dl)
    let pbufs = fixed_array(buf_upload(g.q, s), buf_upload(km.bytes, s), masked ? fbufs[2] : buf_upload(vm.bytes, s), ys[0], dl)
    var pc = FaArgs(rows = uint(GF_ROWS), w0 = uint(GF_W0), qd = uint(qd), kvd = uint(kvd), kv_mul = uint(GF_KV_MUL),
        kvbase = uint(GF_BASE) * KV_NVFP4_BLOCK_BYTES, scale = GF_SCALE, qstride = uint(2 * qd), qhs = uint(2 * GF_HS), row0 = 0u,
        qsa_ratio = uint(GF_RATIO), qsa_mw = uint(masked ? g.mw : g.lw))
    var pf = pc
    pf.kvbase = 0u
    let wgs = masked ? cud_fa_wide_wgs(pc, 256l) : int64(GF_ROWS * GF_HEADS / GF_KV_MUL)
    if (masked && f16out) {
        enc_fa_mma_h256_g_f16_qsa_fp4_cls(s, pbufs, pc, wgs)
        enc_fa_mma_h256_g_f16_qsa_cls(s, fbufs, pf, wgs)
    } elif (masked) {
        enc_fa_mma_h256_g_qsa_fp4_cls(s, pbufs, pc, wgs)
        enc_fa_mma_h256_g_qsa_cls(s, fbufs, pf, wgs)
    } elif (f16out) {
        enc_fa_gather_h256_g_f16_fp4_cls(s, pbufs, pc, wgs)
        enc_fa_gather_h256_g_f16_cls(s, fbufs, pf, wgs)
    } else {
        enc_fa_gather_h256_g_fp4_cls(s, pbufs, pc, wgs)
        enc_fa_gather_h256_g_cls(s, fbufs, pf, wgs)
    }
    t |> success(cud_sync(), "{tag}: the launches complete ({cuda_last_error()})")
    var prod <- window_out(ys[0], n, ywords, f16out, fill)
    var half <- window_out(ys[1], n, ywords, f16out, fill)
    t |> equal(prod.past + half.past, 0, "{tag}: every out word past the rows keeps its fill, on both stamps")
    let bar = Bar(kind = BarKind.per_element, poison_of_max = true, poison_abs = 0.5)
    check(t, "{tag} vs the CPU attention over each row's listed cells under the quantized query", prod.y, want, bar, Shape(row_width = qd), env)
    check(t, "{tag}: the f16 stamp over the shadows fed the quantized query vs the same CPU attention", half.y, want, bar, Shape(row_width = qd), env)
    check_exceeds(t, "{tag} control: the attention under the query as it arrives", prod.y, ctrl, bar, env)
    cuda_mem_free(fixed_array(pbufs[0], pbufs[1], ys[0], dl))
    cuda_mem_free(fixed_array(fbufs[0], fbufs[1], fbufs[2], ys[1]))
    if (!masked) {
        cuda_mem_free(pbufs[2])
    }
    delete prod
    delete half
    delete want
    delete ctrl
    delete ksh
    delete vsh
    delete km
    delete vm
    delete kf
    delete vf
    delete g
}

[test(description = "The gather tile's product stamps over an nvfp4 K and V mirror pair (the f32 and the f16 out), both read past eight units of other rows, match the CPU attention over each window row's listed cells under the query rounded through the cache's codec within the bar their f16 steps derive - three rows of eight heads over two of 256 at position 150, four steps of keys, the unfinished block's cells past a row dropped - off the attention under the query as it arrives, and so do the f16 stamps over the mirrors' shadows fed the quantized query, every out word past the rows left at its fill.")]
def test_cud_fa_gather_fp4(t0 : T?) {
    t0 |> run("CUDA gather tile's e2m1-product stamps and the f16 stamps under the quantized query == the CPU attention over the listed cells") <| @(t : T?) {
        if (!(ensure_fa_gather_h256_g_cls() && ensure_fa_gather_h256_g_f16_cls() && ensure_fa_gather_h256_g_fp4_cls() && ensure_fa_gather_h256_g_f16_fp4_cls())) {
            t |> skip(fp4_stamp_skip("no CUDA device with NVRTC and the e2m1 product"))
            return
        }
        cud_fa_window_fp4_arm(t, false, false)
        cud_fa_window_fp4_arm(t, false, true)
    }
}

[test(description = "The masked wide tile's product stamps over an nvfp4 K mirror read past eight units of other rows and the V mirror's shadow (the f32 and the f16 out) match the CPU attention over each window row's kept cells under the query rounded through the cache's codec within the bar their f16 steps derive - three rows of eight heads over two of 256 at position 150, five steps of keys, two finished blocks of three kept by the rows' masks and the unfinished block's cells past a row dropped - off the attention under the query as it arrives, and so do the f16 masked stamps over the shadows fed the quantized query, every out word past the rows left at its fill.")]
def test_cud_fa_masked_fp4(t0 : T?) {
    t0 |> run("CUDA masked wide tile's e2m1-product stamps and the f16 stamps under the quantized query == the CPU attention over the kept cells") <| @(t : T?) {
        if (!(ensure_fa_mma_h256_g_qsa_cls() && ensure_fa_mma_h256_g_f16_qsa_cls() && ensure_fa_mma_h256_g_qsa_fp4_cls() && ensure_fa_mma_h256_g_f16_qsa_fp4_cls())) {
            t |> skip(fp4_stamp_skip("no CUDA device with NVRTC and the e2m1 product"))
            return
        }
        cud_fa_window_fp4_arm(t, true, false)
        cud_fa_window_fp4_arm(t, true, true)
    }
}

let private TQ_ROWS = 2
let private TQ_POS_PER_REGION = 9

//! K's first head of row 1 and V's last sit past the half range
def private cud_tq4_store_arm(t : T?; hs, nqh, nkh : int; window : bool = false; plane : uint64 = 0ul) {
    let qd = max(nqh, 1) * hs   // with no q head a dispatch still binds q, with no K head the stages
    let kvd = max(nkh, 1) * hs
    let nblk = kvd / 32
    let pos0 = 3
    let tag = "kv_tq4_store{window ? "_b" : ""} hs {hs}, {nqh} q heads, {nkh} k/v heads{far_place(plane)}"
    var signs <- tq4_sign_row()
    var q <- row_fill(TQ_ROWS * qd, 41, 3, 0.05, 1.8, 73)
    var kf <- row_fill(TQ_ROWS * kvd, 37, 11, 0.071, 3.3)
    var vf <- row_fill(TQ_ROWS * kvd, 29, 5, 0.043, 2.0, 89)
    for (i in range(32)) {
        vf[32 + i] = 0.0   // an all-zero block: the quantizer's zero-scale edge
    }
    for (i in range(hs)) {
        kf[kvd + i] *= PAST_HALF_RANGE
        vf[2 * kvd - hs + i] *= PAST_HALF_RANGE
    }
    var toks : array<TokMeta>
    toks |> resize(TQ_ROWS)
    toks[0].pos = 4u
    toks[1].pos = 2u
    toks[1].mirbase = uint(TQ_POS_PER_REGION * nblk)
    let mir_bytes = mirror_bytes(KVDtype.tq4, 2 * TQ_POS_PER_REGION * nblk)
    var blocks <- [for (r in range(TQ_ROWS)); ODD_LAYERBASE + (window ? (pos0 + r) * nblk : int(toks[r].mirbase) + int(toks[r].pos) * nblk)]
    toks_move(toks, far_units_at(KVDtype.tq4, plane))   // the blocks above stay region-relative: a far arm reads its mirrors at the far region
    var want_q <- nqh > 0 ? tq4_rotated(q, TQ_ROWS, qd, hs, signs) : clone_to_move(q)
    var kr <- tq4_rotated(kf, TQ_ROWS, kvd, hs, signs)
    var vr <- tq4_rotated(vf, TQ_ROWS, kvd, hs, signs)
    var stored <- [for (b in blocks); b; where nkh > 0]
    var want_k <- codec_want(KVDtype.tq4, kr, stored, mir_bytes, kvd)
    var want_v <- codec_want(KVDtype.tq4, vr, stored, mir_bytes, kvd)
    t |> success(nkh == 0 || clamp_inf_scales(want_k, KVDtype.tq4) > 0, "{tag}: the K fixture's head past the half range reaches the scale clamp")
    t |> success(nkh == 0 || clamp_inf_scales(want_v, KVDtype.tq4) > 0, "{tag}: the V fixture's head past the half range reaches the scale clamp")
    var fill <- [for (_i in range(mir_bytes / 4)); MIRROR_FILL]
    var s = g_cud.stream
    let mir = store_mirror_binds(plane, fill)
    let bufs = fixed_array(buf_upload(q, s), buf_upload(kf, s), buf_upload(vf, s), mir.k, mir.v, buf_upload(signs, s), buf_upload(toks, s))
    var pa = KvTqStoreArgs(kvd = uint(kvd), hs = uint(hs), layerbase = uint(ODD_LAYERBASE), pos0 = uint(pos0),
        nqh = uint(nqh), nkh = uint(nkh), qrow = uint(qd), qstride = uint(hs), inv_sqrt_hs = 1.0 / sqrt(float(hs)))
    if (window) {
        enc_kv_tq4_store_b_cls(s, fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], bufs[5]), pa, int64(TQ_ROWS * (nqh + 2 * nkh)))
    } else {
        enc_kv_tq4_store_cls(s, bufs, pa, int64(TQ_ROWS * (nqh + 2 * nkh)))
    }
    t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
    var got_q <- buf_download(bufs[0], TQ_ROWS * qd, type<float>)
    far_store_fill(t, tag, KVDtype.tq4, plane, mir_bytes)
    var got_k <- buf_download(store_read_at(KVDtype.tq4, plane, mir.k), mir_bytes, type<uint8>)
    var got_v <- buf_download(store_read_at(KVDtype.tq4, plane, mir.v), mir_bytes, type<uint8>)
    check_rows(t, "{tag}: the q rows{nqh > 0 ? " rotated in place vs the CPU rotation" : " left alone"}", got_q, want_q, BAR_EXACT, qd)
    if (nqh > 0) {
        check_exceeds(t, "{tag} control: the rotation moves the q rows off their input", got_q, q, BAR_EXACT)
    }
    check_exact(t, "{tag}: the K rows vs the CPU rotation and cache bytes (a scale past the half range clamped)", got_k, want_k)
    check_exact(t, "{tag}: the V rows vs the CPU rotation and cache bytes (a scale past the half range clamped)", got_v, want_v)
    mirror_cell_free([bufs[0], bufs[1], bufs[2], bufs[5], bufs[6]], plane, mir.k, mir.v)
    delete got_q
    delete got_k
    delete got_v
    delete fill
    delete stored
    delete signs
    delete q
    delete kf
    delete vf
    delete toks
    delete blocks
    delete want_q
    delete kr
    delete vr
    delete want_k
    delete want_v
}

//! the tq4 token store again at regions whose bytes start past 4 GiB of one plane; a skip where the card has no room
def private cud_tq4_store_far(t : T?) {
    let plane = far_attn_plane(t, "kv_tq4_store rows at regions past 4 GiB of the mirror", KVDtype.tq4)
    if (plane != 0ul) {
        cud_tq4_store_arm(t, 64, 4, 2, false, plane)
    }
}

[test(description = "The tq4 K/V store at token and window rows writes the CPU rotation's cache bytes bit for bit and rotates the q rows in place exactly, heads 32 to 512, a scale past the half range clamped, shared-KV and no-q layers included; the token rows again at regions whose bytes start past 4 GiB of the mirror, the bytes a 32-bit byte offset would reach left at their fill.")]
def test_cud_tq4_kv_store(t0 : T?) {
    t0 |> run("CUDA tq4 K/V store == the CPU rotation and the CPU cache's bytes, the q rows rotated in place, at token rows and at window rows") <| @(t : T?) {
        if (!ensure_kv_tq4_store_cls() || !ensure_kv_tq4_store_b_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        cud_tq4_store_arm(t, 64, 4, 2)
        cud_tq4_store_arm(t, 128, 2, 1)
        cud_tq4_store_arm(t, 512, 1, 1)   // the wide head: a thread's second element
        cud_tq4_store_arm(t, 32, 3, 3)    // one block a head
        cud_tq4_store_arm(t, 64, 4, 0)    // a shared-KV layer: q rotates, nothing stores
        cud_tq4_store_arm(t, 64, 4, 2, true)
        cud_tq4_store_arm(t, 64, 0, 2, true)   // the NextN head's prompt warm: no q head to rotate
        cud_tq4_store_far(t)
    }
}

let private UR_ROWS = 3

//! one un-rotation arm: `nh` heads `hs` wide over `UR_ROWS` rows, gated by the q plane's gate halves when `gated`, against the CPU un-rotation
def private cud_unrot_arm(t : T?; hs, nh : int; gated : bool) {
    let tag = "kv_tq4_unrot hs {hs}, {nh} heads{gated ? ", gated" : ""}"
    let orow = nh * hs
    let qstride = gated ? 2 * hs : hs
    let qrow = nh * qstride
    var signs <- tq4_sign_row()
    var y <- row_fill(UR_ROWS * orow, 31, 7, 0.06, 2.4, 83)
    var q <- row_fill(UR_ROWS * qrow, 43, 5, 0.05, 2.0, 79)
    var want := y
    tq4_unrotate_batch(want, int64(UR_ROWS), int64(orow), int64(hs), unsafe(addr<float const?>(signs[0])))
    var ungated := want
    if (gated) {
        for (r in range(UR_ROWS)) {
            for (hh in range(nh)) {
                for (i in range(hs)) {
                    want[r * orow + hh * hs + i] /= 1.0 + exp(-q[r * qrow + hh * qstride + hs + i])
                }
            }
        }
    }
    var s = g_cud.stream
    let bufs = fixed_array(buf_upload(y, s), buf_upload(q, s), buf_upload(signs, s))
    var pa = KvTqUnrotArgs(hs = uint(hs), nh = uint(nh), orow = uint(orow), qrow = uint(qrow), qstride = uint(qstride), inv_sqrt_hs = 1.0 / sqrt(float(hs)))
    enc_kv_tq4_unrot_cls(s, bufs, pa, int64(UR_ROWS * nh))
    t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
    var got <- buf_download(bufs[0], UR_ROWS * orow, type<float>)
    check_rows(t, "{tag} vs the CPU un-rotation{gated ? " under the gate" : ""}", got, want, gated ? BAR_APPROX : BAR_EXACT, orow)
    check_exceeds(t, "{tag} control: the un-rotation moves the rows off their input", got, y, BAR_APPROX)
    if (gated) {
        check_exceeds(t, "{tag} control: the rows before the gate", got, ungated, BAR_APPROX)
    }
    cuda_mem_free(bufs)
    delete got
    delete signs
    delete y
    delete q
    delete want
    delete ungated
}

[test(description = "The tq4 un-rotation matches the CPU un-rotation bit for bit at heads 32, 64 and 512 and within 2e-3 under the sigmoid of the q panel's gate half at head 128, the rows moved off their input and off the ungated form.")]
def test_cud_tq4_unrot(t0 : T?) {
    t0 |> run("CUDA tq4 un-rotation == the CPU un-rotation, bit for bit, and under the head gate") <| @(t : T?) {
        if (!ensure_kv_tq4_unrot_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        cud_unrot_arm(t, 64, 4, false)
        cud_unrot_arm(t, 512, 1, false)
        cud_unrot_arm(t, 128, 2, true)
        cud_unrot_arm(t, 32, 3, false)
    }
}

//! everything in the rotated basis; the control is the attention under the unrotated query
def private cud_tq4_attn_arm(t : T?; nheads, kv_mul : int; plane : uint64 = 0ul) {
    let hs = 64
    let kvd = nheads / kv_mul * hs
    let qd = nheads * hs
    let keys = 300
    let base = ODD_LAYERBASE
    let g2 = da_slab_is_g2(int64(kv_mul))
    let tag = "da_attn_tq4{g2 ? "_g2" : ""} {nheads} heads over {nheads / kv_mul}, {keys} keys{far_place(plane)}"
    var signs <- tq4_sign_row()
    var q0 <- row_fill(qd, 41, 3, 0.05, 1.8, 73)
    for (i in range(qd)) {
        q0[i] *= 1.0 + 0.011 * float((i * 7919) % 97) / 97.0
    }
    var q <- tq4_rotated(q0, 1, qd, hs, signs)
    var kf <- row_fill(keys * kvd, 17, 5, 0.03, 1.4)
    var vf <- row_fill(keys * kvd, 53, 7, 0.04, 1.7, 89)
    var kr <- tq4_rotated(kf, keys, kvd, hs, signs)
    var vr <- tq4_rotated(vf, keys, kvd, hs, signs)
    var km <- codec_mirror_of_stored(KVDtype.tq4, kr, keys, kvd, base)
    var vm <- codec_mirror_of_stored(KVDtype.tq4, vr, keys, kvd, base)
    var qrt <- q8_query_roundtrip(q)
    let scale = 1.0 / sqrt(float(hs))
    var y_ref, y_ctrl : array<float>
    y_ref |> resize(qd)
    y_ctrl |> resize(qd)
    for (hh in range(nheads)) {
        attn_row_oracle(qrt, hh * hs, km.deq, 0, vm.deq, 0, kvd, hh, hs, kv_mul, keys, scale, y_ref, hh * hs)
        attn_row_oracle(q0, hh * hs, km.deq, 0, vm.deq, 0, kvd, hh, hs, kv_mul, keys, scale, y_ctrl, hh * hs)
    }
    var toks <- [TokMeta(pos = uint(keys - 1), cnt = uint(keys), mirbase = far_units_at(KVDtype.tq4, plane))]
    let rowwg = da_attn_row_wgs(int64(nheads), int64(kv_mul), 1l)
    var pa = DaAttnArgs(kvd = uint(kvd), hs = uint(hs), kv_mul = uint(kv_mul), kbase = uint(base), vbase = uint(base), scale = scale,
        qstride = uint(hs), gated = 0u, window = 0u, cap = 0.0, nsplit = 1u, rqk = DA_RQ_NONE, sinkoff = 0u, rowwg = uint(rowwg),
        qrow = uint(qd), cntoff = 0u, ring = 0u)
    var s = g_cud.stream
    let mir = attn_mirror_binds(t, tag, KVDtype.tq4, plane, km.bytes, vm.bytes)
    let bufs = fixed_array(buf_upload(q, s), mir.k, mir.v, buf_fill(qd, Y_SENTINEL, s), buf_upload(toks, s),
        buf_fill(64, 0.0, s), buf_fill(64, 0.0, s), buf_fill(64, 0.0, s))
    if (g2) {
        enc_da_attn_tq4_g2_cls(s, bufs, pa, rowwg)
    } else {
        enc_da_attn_tq4_cls(s, bufs, pa, rowwg)
    }
    t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
    var y <- buf_download(bufs[3], qd, type<float>)
    let bar = Bar(rel = 1e-4, poison_of_max = true, poison_abs = 0.5)
    check_rows(t, "{tag} vs the CPU attention over the dequantized rotated rows", y, y_ref, bar, qd)
    check_exceeds(t, "{tag} control: the attention under the unrotated query", y, y_ctrl, bar)
    attn_planes_free(bufs, plane)
    delete y
    delete y_ref
    delete y_ctrl
    delete toks
    delete qrt
    delete km
    delete vm
    delete kr
    delete vr
    delete kf
    delete vf
    delete q
    delete q0
    delete signs
}

let private F16_ATTN_BASE = 192   //! the elements ahead of the f16 attention cell's layer in a region

//! `rows` as the f16 mirror holds them from element `F16_ATTN_BASE`: halves, a NaN in every element ahead of the layer
def private f16_mirror_of(rows : array<float>) : array<uint16>
    => <- [for (i in range(F16_ATTN_BASE + length(rows))); uint16(i < F16_ATTN_BASE ? 0x7E00u : f32_to_f16(rows[i - F16_ATTN_BASE]))]

//! the f16 decode attention of one row over a mirror of halves against the CPU attention over those halves, off the
//! attention with the key and the value rows swapped; `far` puts the row's region past 2^32 elements of the mirror, so
//! its token block carries a high word
def private cud_f16_attn_arm(t : T?; nheads, kv_mul : int; far : bool = false) {
    let hs = 64
    let kvd = nheads / kv_mul * hs
    let qd = nheads * hs
    let keys = 300
    let g2 = da_slab_is_g2(int64(kv_mul))
    let place = far ? ", its region past 2^32 elements of the mirror" : ""
    let tag = "da_attn_f16{g2 ? "_g2" : ""} {nheads} heads over {nheads / kv_mul}, {keys} keys{place}"
    let region = far ? uint64(FAR_ELEMS) : 0ul
    let plane = far ? far_plane(t, tag, region * 2ul + 2ul * FAR_HALF_ROOM, NAN_HALVES_FILL) : 0ul
    return if (far && plane == 0ul)
    var inscope q <- row_fill(qd, 41, 3, 0.05, 1.8, 73)
    var inscope kf <- row_fill(keys * kvd, 17, 5, 0.03, 1.4)
    var inscope vf <- row_fill(keys * kvd, 53, 7, 0.04, 1.7, 89)
    var inscope kh <- f16_mirror_of(kf)
    var inscope vh <- f16_mirror_of(vf)
    var inscope kq <- [for (x in kf); f16_to_f32(f32_to_f16(x))]
    var inscope vq <- [for (x in vf); f16_to_f32(f32_to_f16(x))]
    let scale = 1.0 / sqrt(float(hs))
    var inscope none : array<float>
    var inscope y_ref <- heads_oracle(q, kq, vq, nheads, kv_mul, hs, keys, scale, none)
    var inscope y_ctrl <- heads_oracle(q, vq, kq, nheads, kv_mul, hs, keys, scale, none)
    var inscope toks : array<TokMeta>
    toks |> resize(1)
    toks[0].pos = uint(keys - 1)
    toks[0].cnt = uint(keys)
    toks[0].mirbase = tok_mir_lo(region)
    toks[0].mirhi = tok_mir_hi(region)
    let rowwg = da_attn_row_wgs(int64(nheads), int64(kv_mul), 1l)
    var pa = DaAttnArgs(kvd = uint(kvd), hs = uint(hs), kv_mul = uint(kv_mul), kbase = uint(F16_ATTN_BASE), vbase = uint(F16_ATTN_BASE), scale = scale,
        qstride = uint(hs), gated = 0u, window = 0u, cap = 0.0, nsplit = 1u, rqk = DA_RQ_NONE, sinkoff = 0u, rowwg = uint(rowwg),
        qrow = uint(qd), cntoff = 0u, ring = 0u)
    var s = g_cud.stream
    if (far) {
        far_attn_put(t, tag, plane + region * 2ul, kh, vh)
    }
    let bufs = fixed_array(buf_upload(q, s), far ? plane : buf_upload(kh, s), far ? plane + FAR_HALF_ROOM : buf_upload(vh, s),
        buf_fill(qd, Y_SENTINEL, s), buf_upload(toks, s), buf_fill(64, 0.0, s), buf_fill(64, 0.0, s), buf_fill(64, 0.0, s))
    if (g2) {
        enc_da_attn_f16_g2_cls(s, bufs, pa, rowwg)
    } else {
        enc_da_attn_f16_cls(s, bufs, pa, rowwg)
    }
    t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
    var inscope y <- buf_download(bufs[3], qd, type<float>)
    let bar = Bar(rel = 1e-4, poison_of_max = true, poison_abs = 0.5)
    check_rows(t, "{tag} vs the CPU attention over the mirror's halves", y, y_ref, bar, qd)
    check_exceeds(t, "{tag} control: the attention with the key and the value rows swapped", y, y_ctrl, bar)
    attn_planes_free(bufs, plane)
}

[test(description = "The f16 decode attention stamps (four- and two-head slabs) match the CPU attention over the mirror's halves at 300 keys within 1e-4, off the attention with the key and the value rows swapped, and the four-head stamp again over a region whose elements start past 2^32 of the mirror, the row's token block carrying the offset's high word.")]
def test_cud_f16_da_attn(t0 : T?) {
    t0 |> run("CUDA decode attention's f16 stamps == the CPU attention over the mirror's halves, near and past 2^32 elements") <| @(t : T?) {
        if (!ensure_da_attn_f16_cls() || !ensure_da_attn_f16_g2_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        cud_f16_attn_arm(t, 8, 4)
        cud_f16_attn_arm(t, 4, 2)
        cud_f16_attn_arm(t, 8, 4, true)
    }
}

[test(description = "The tq4 decode attention stamps (four- and two-head slabs) match the CPU attention over the dequantized rotated mirror rows at 300 keys within 1e-4, the attention under the unrotated query the control that misses, the four-head stamp again over a region whose bytes start past 4 GiB of the mirror.")]
def test_cud_tq4_da_attn(t0 : T?) {
    t0 |> run("CUDA decode attention's tq4 stamps == the CPU attention over the dequantized rotated rows, the four-head and the two-head slab") <| @(t : T?) {
        if (!ensure_da_attn_tq4_cls() || !ensure_da_attn_tq4_g2_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        cud_tq4_attn_arm(t, 8, 4)
        cud_tq4_attn_arm(t, 4, 2)
        let plane = far_attn_plane(t, "da_attn_tq4 past 4 GiB of the mirror", KVDtype.tq4)
        if (plane != 0ul) {
            cud_tq4_attn_arm(t, 8, 4, plane)
        }
    }
}

let private DT_HS = 256
let private DT_HEADS = 8
let private DT_KV_MUL = 4
let private DT_KEYS = 384      //! the decode tile cell's keys: whole 64-key steps in both pieces, so no step loads a row past the stored ones, whose fill is a NaN
let private DT_ROWS = 3
let private DT_PIECES = 2
let private DT_ROW_STEP = 7    //! the keys a row of the cell attends past the row before it

//! the keys row `r` of the decode tile cell attends: the last row every key, each row before it `DT_ROW_STEP` fewer
def private dt_cnt(r : int) : int => DT_KEYS - DT_ROW_STEP * (DT_ROWS - 1 - r)

//! the words of the cell's pieces: the running max, the denominator and a head's accumulators a (row, head, piece)
def private dt_part_words() : int => DT_ROWS * DT_HEADS * DT_PIECES * (DT_HS + 2)

//! the CPU attention's rows of the decode tile cell on the tile's f16 grid (`fa_oracle`'s: `qs` the queries scaled then
//! rounded to half, `kq` / `vq` the mirror's halves): row r over its own count of keys, or under `one_count` the last row's
def private dt_rows_cpu(qs, kq, vq : array<float>; one_count : bool) : array<float> {
    let qd = DT_HEADS * DT_HS
    var out : array<float>
    out |> resize(DT_ROWS * qd)
    for (r in range(DT_ROWS)) {
        attn_heads_oracle(qs, r * qd, kq, 0, vq, 0, DT_HEADS / DT_KV_MUL * DT_HS, DT_HEADS, DT_HS, DT_KV_MUL, one_count ? DT_KEYS : dt_cnt(r), 1.0, out, r * qd)
    }
    return <- out
}

//! One launch of the f16 decode tile (`fa_khr_dec_h256_cls`) over the cell's rows, then the decode attention's combine-only
//! dispatch over the pieces it leaves: the partials plane - the pieces, then a row's words of slack, where the last tile's
//! pairs past the rows would land - and the combined rows, both under a NaN sentinel before the launch. `kbind` / `vbind`
//! bind the mirrors, the rows' region `region` elements into them, its two words in every row's token block
def private dec_tile_launch(t : T?; tag : string; qp, kbind, vbind, region : uint64) : tuple<parts : array<uint>; y : array<float>> {
    let nkv = DT_HEADS / DT_KV_MUL
    let kvd = nkv * DT_HS
    let qd = DT_HEADS * DT_HS
    let part_words = dt_part_words()
    let plane_words = part_words + part_words / DT_ROWS
    let scale = 1.0 / sqrt(float(DT_HS))
    var s = g_cud.stream
    var inscope toks <- [for (r in range(DT_ROWS)); TokMeta(pos = uint(dt_cnt(r) - 1), cnt = uint(dt_cnt(r)),
        mirbase = tok_mir_lo(region), mirhi = tok_mir_hi(region))]
    let tp = buf_upload(toks, s)
    let pp = buf_fill(plane_words, NAN_SENTINEL_BITS, s)
    let yp = buf_fill(DT_ROWS * qd, NAN_SENTINEL_BITS, s)
    let aq = buf_fill(64, 0.0, s)
    let asc = buf_fill(64, 0.0, s)
    var pt = FaArgs(rows = uint(DT_ROWS), qd = uint(qd), kvd = uint(kvd), kv_mul = uint(DT_KV_MUL), kvbase = uint(F16_ATTN_BASE), scale = scale,
        qstride = uint(qd), qhs = uint(DT_HS), window = 0u, ring = 0u, vbase = uint(F16_ATTN_BASE), nsplit = uint(DT_PIECES))
    enc_fa_khr_dec_h256_cls(s, fixed_array(qp, kbind, vbind, pp, tp), pt, fa_dec_groups(int64(nkv), int64(DT_ROWS), int64(DT_KV_MUL)) * int64(DT_PIECES))
    let rowgroups = da_attn_comb_wgs(int64(DT_HEADS))
    var pa = DaAttnArgs(kvd = uint(kvd), hs = uint(DT_HS), kv_mul = uint(DT_KV_MUL), kbase = uint(F16_ATTN_BASE), vbase = uint(F16_ATTN_BASE), scale = scale,
        qstride = uint(DT_HS), gated = 0u, window = 0u, cap = 0.0, nsplit = da_attn_comb_pieces(int64(DT_PIECES)), rqk = DA_RQ_NONE, sinkoff = 0u,
        rowwg = uint(rowgroups), qrow = uint(qd), cntoff = uint(part_words), ring = 0u, comb = 1u)
    enc_da_attn_f16_cls(s, fixed_array(qp, kbind, vbind, yp, tp, pp, aq, asc), pa, rowgroups * int64(DT_ROWS))
    t |> success(cud_sync(), "{tag}: the tile and the combine complete ({cuda_last_error()})")
    var parts <- buf_download(pp, plane_words, type<uint>)
    var y <- buf_download(yp, DT_ROWS * qd, type<float>)
    for (b in fixed_array(tp, pp, yp, aq, asc)) {
        cuda_mem_free(b)
    }
    return <- (parts <- parts, y <- y)
}

//! The f16 decode tile's pieces (`fa_khr_dec_h256_cls`) for three rows of one region, a row its own count of keys. The
//! region at the mirror's head: every piece word written, the slack past the pieces kept, and the pieces combined the CPU
//! attention a row, every row at the last row's count outside the bar. Then the region past 2^32 elements of a plane whose
//! every other half is a NaN: the partials plane the near launch's word for word, its combined rows the CPU's again; a
//! skip where the card has no room for that plane
def private cud_dec_tile(t : T?) {
    let kvd = DT_HEADS / DT_KV_MUL * DT_HS
    let qd = DT_HEADS * DT_HS
    let part_words = dt_part_words()
    let tag = "fa_khr_dec_h256, {DT_ROWS} rows of one region, {DT_KEYS} keys in {DT_PIECES} pieces"
    var inscope q <- row_fill(DT_ROWS * qd, 41, 3, 0.05, 1.8, 73)
    var inscope kf <- row_fill(DT_KEYS * kvd, 17, 5, 0.03, 1.4)
    var inscope vf <- row_fill(DT_KEYS * kvd, 53, 7, 0.04, 1.7, 89)
    var inscope kh <- f16_mirror_of(kf)
    var inscope vh <- f16_mirror_of(vf)
    let scale = 1.0 / sqrt(float(DT_HS))
    var inscope qs <- [for (x in q); f16r(x * scale)]
    var inscope kq <- [for (x in kf); f16r(x)]
    var inscope vq <- [for (x in vf); f16r(x)]
    var inscope want <- dt_rows_cpu(qs, kq, vq, false)
    var inscope one_count <- dt_rows_cpu(qs, kq, vq, true)
    var s = g_cud.stream
    let qp = buf_upload(q, s)
    let kp = buf_upload(kh, s)
    let vp = buf_upload(vh, s)
    var inscope near <- dec_tile_launch(t, "{tag}, the region at the mirror's head", qp, kp, vp, 0ul)
    var inscope pieces <- copy_span(near.parts, 0, part_words)
    let unwritten = words_at(pieces, NAN_SENTINEL_BITS)
    t |> equal(unwritten.n, 0, "{tag}: every word of every piece is written ({unwritten.n} of {part_words} still at the sentinel, the first at {unwritten.at})")
    var inscope slack <- copy_span(near.parts, part_words, length(near.parts) - part_words)
    var inscope kept <- [for (_i in range(length(slack))); NAN_SENTINEL_BITS]
    check_exact(t, "{tag}: the words past the rows' pieces against their sentinel", slack, kept)
    check_rows(t, "{tag}: the pieces combined against the CPU attention a row", near.y, want, TILE_BAR, qd, DT_HS)
    check_exceeds(t, "{tag} control: every row at the last row's count", near.y, one_count, TILE_BAR)
    let far_tag = "{tag}, the region past 2^32 elements of the mirror"
    let region = uint64(FAR_ELEMS)
    let plane = far_plane(t, far_tag, region * 2ul + 2ul * FAR_HALF_ROOM, NAN_HALVES_FILL)
    if (plane != 0ul) {
        far_attn_put(t, far_tag, plane + region * 2ul, kh, vh)
        var inscope far <- dec_tile_launch(t, far_tag, qp, plane, plane + FAR_HALF_ROOM, region)
        check_exact(t, "{far_tag}: the partials plane against the near launch's", far.parts, near.parts)
        check_rows(t, "{far_tag}: the pieces combined against the CPU attention a row", far.y, want, TILE_BAR, qd, DT_HS)
        cuda_mem_free(plane)
    }
    for (b in fixed_array(qp, kp, vp)) {
        cuda_mem_free(b)
    }
}

[test(description = "The f16 decode tile's pieces for three rows of one region, a row its own count of keys and two key pieces a head, combine through the decode attention's combine-only dispatch to the CPU attention a row within 2e-3 of the plane's largest magnitude, every row at the last row's count outside that bar, every piece word written and the words past the rows' pieces kept at their sentinel; the partials plane is the same words where the region starts past 2^32 elements of the mirror - the rows' token block carrying the offset's high word - as where it starts at the mirror's head; every half of the plane between the two is a NaN, so a 32-bit index would not read numbers.")]
def test_cud_dec_tile_far(t0 : T?) {
    t0 |> run("CUDA f16 decode tile == the CPU attention a row, at the mirror's head and past 2^32 elements of it") <| @(t : T?) {
        if (!(ensure_fa_khr_dec_h256_cls() && ensure_da_attn_f16_cls())) {
            t |> skip("no CUDA device with the decode tile's and the combine's stamps")
            return
        }
        cud_dec_tile(t)
    }
}

[test(description = "The cm2 flash tile at head 96, f32 and f16 out, matches fa_oracle within 2e-3 of the plane's largest magnitude on 77 rows past a 64-key base, whole and under a 40-key window, the f16 slack rows poisoned.")]
def test_cud_fa_h96(t0 : T?) {
    t0 |> run("CUDA cm2 flash tile at head 96, f32 and f16 out == the CPU attention oracle, whole and under a 40-key window") <| @(t : T?) {
        if (!ensure_fa_cm2_h96_cls() || !ensure_fa_cm2_h96_f16_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        fa_run(t, 96, 0)
        fa_run(t, 96, 40)
    }
}

//! the flash tile at head 128: the 3B class's attention, 32 keys a step
[test(description = "The cm2 flash tile at head 128 (the 3B class's attention), f32 and f16 out, matches fa_oracle within 2e-3 of the plane's largest magnitude, whole and under a 40-key window, the f16 slack rows poisoned.")]
def test_cud_fa_h128(t0 : T?) {
    t0 |> run("CUDA cm2 flash tile at head 128, f32 and f16 out == the CPU attention oracle, whole and under a 40-key window") <| @(t : T?) {
        if (!ensure_fa_cm2_h128_cls() || !ensure_fa_cm2_h128_f16_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        fa_run(t, 128, 0)
        fa_run(t, 128, 40)
    }
}

//! head 256 is the deltanet hybrids' attention head
[test(description = "The flash pass at head 256, f32 and f16 out, plain and gated, matches fa_oracle within 2e-3, the gated rows under the q panel's gate sigmoid and off the ungated oracle: on the wide tile whole (141 rows, a full 96-row tile and a partial one; the knob's default), and on the cm2 tile whole (its stamps called themselves) and under a 40-key window.")]
def test_cud_fa_h256(t0 : T?) {
    t0 |> run("CUDA flash pass at head 256, f32 and f16 out, plain and gated == the CPU attention oracle: the wide tile whole, the cm2 tile whole and under a 40-key window") <| @(t : T?) {
        if (!ensure_fa_cm2_h256_cls() || !ensure_fa_cm2_h256_f16_cls() || !ensure_fa_cm2_h256_g_cls() || !ensure_fa_cm2_h256_g_f16_cls()
            || !ensure_fa_mma_h256_cls() || !ensure_fa_mma_h256_f16_cls() || !ensure_fa_mma_h256_g_cls() || !ensure_fa_mma_h256_g_f16_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        for (gated in [false, true]) {
            if (g_env_vulkan.cuda_fa_wide != 0l) {
                fa_run(t, 256, 0, gated, false, 0.0, false, 141)
            }
            fa_run(t, 256, 0, gated, false, 0.0, true)
            fa_run(t, 256, 40, gated)
        }
    }
}

//! the head-256 softcap stamps (gemma-2's shape, the Vulkan cell's cap of 50 over its wide scores): the capped CPU oracle, the
//! uncapped one the control the rows must miss
[test(description = "The head-256 softcap stamps, f32 and f16 out, match the CPU attention oracle capped at 50 within 2e-3, whole and under a 40-key window, the scores running past the cap and the uncapped oracle the control.")]
def test_cud_fa_h256_softcap(t0 : T?) {
    t0 |> run("CUDA cm2 flash tile at head 256 under a softcap of 50, f32 and f16 out == the capped CPU oracle, whole and under a 40-key window") <| @(t : T?) {
        if (!ensure_fa_cm2_h256_cap_cls() || !ensure_fa_cm2_h256_cap_f16_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        fa_run(t, 256, 0, false, false, 50.0)
        fa_run(t, 256, 40, false, false, 50.0)
    }
}

//! the flash tile at head 512: gemma-4's global layers on the window (V off the raw k row) - the wide tile whole, the KHR arm whole and under a window
[test(description = "The flash pass at head 512 (gemma-4's global layers), f32 and f16 out, matches fa_oracle within 2e-3 of the plane's largest magnitude: on the wide tile whole (77 rows, a full 48-row tile and a partial one, the keys' last step partial; the knob's default), and on the KHR arm whole (its stamps called themselves) and under a 40-key window.")]
def test_cud_fa_h512(t0 : T?) {
    t0 |> run("CUDA flash pass at head 512, f32 and f16 out == the CPU attention oracle: the wide tile whole, the KHR arm whole and under a 40-key window") <| @(t : T?) {
        if (!ensure_fa_khr_h512_cls() || !ensure_fa_khr_h512_f16_cls() || !ensure_fa_mma_h512_cls() || !ensure_fa_mma_h512_f16_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        if (g_env_vulkan.cuda_fa_wide != 0l) {
            fa_run(t, 512, 0)
        }
        fa_run(t, 512, 0, false, false, 0.0, true)
        fa_run(t, 512, 40)
    }
}

let private RATE_ROWS = fixed_array(0, 255, 256, 511)   //! the activation rows the rate cell's warm-up is held on: both edges of both 256-row tiles, every weight column
let private RATE_TAPS = 16   //! the rate fixture's nonzero activations a row: 16 x 128 steps of the 2^-7 scale stay within f16's 2048 exact integers
let private RATE_SCALE_WORD = 0x20002000u   //! two f16 block scales of 2^-7

//! The rate cell's activation plane, `rows` rows of `k` halves and `TILE_READ_SLACK` zero rows past them: `RATE_TAPS` entries of
//! +-1 a row, `k / RATE_TAPS` apart, every other element 0. Over q8 weights at the 2^-7 block scale every product and every partial
//! sum is a multiple of 2^-7 under 2048 of them, exact in the l tile's f16 accumulator in any order, so the oracle holds bit for bit.
def private rate_act_plane(rows, k : int) : array<uint> {
    let step = k / RATE_TAPS
    var words : array<uint>
    words |> resize((rows + int(TILE_READ_SLACK)) * k / 2)
    for (r in range(rows)) {
        for (j in range(RATE_TAPS)) {
            let c = j * step + r % step
            let e = r * k + c
            let half = ((j + r) & 1) == 0 ? 0x3C00u : 0xBC00u
            words[e / 2] |= half << uint((e % 2) * 16)
        }
    }
    return <- words
}

//! the warm-up's activation rows `RATE_ROWS` of the `rows` x `d` output at `y` against the f16-feed oracle bit for bit, every column:
//! every workgroup of the launch writes some of them
def private rate_rows_check(t : T?; y : uint64; wqh, wsh, xfh : array<uint>; rows, k, d : int) {
    var recs : array<uint>
    for (r in RATE_ROWS) {
        recs |> push_from([0u, uint(r), 1u, 0u])
    }
    var full_ref : array<float>
    full_ref |> resize(rows * d)
    q8f16_gemm_oracle(wqh, wsh, xfh, recs, length(RATE_ROWS), k, d, full_ref)
    var full <- buf_download(y, rows * d, type<float>)
    var got, want : array<float>
    for (r in RATE_ROWS) {
        got |> push_from(copy_span(full, r * d, d))
        want |> push_from(copy_span(full_ref, r * d, d))
    }
    check_rows(t, "the warm-up at {rows} x {k} -> {d}, activation rows {RATE_ROWS} (a row each), vs the f16-feed oracle", got, want, BAR_EXACT, d)
    delete got
    delete want
    delete full
    delete full_ref
    delete recs
}

//! a mirror plane's `n` elements as floats: the halves unpacked under `f16`
def private cud_mirror_floats(buf : uint64; n : int; f16 : bool) : array<float> {
    if (f16) {
        var inscope hk <- buf_download(buf, n, type<uint16>)
        return <- halves_widened(hk)
    }
    return <- buf_download(buf, n, type<float>)
}

//! a rope cell's sentinel scan: every element of the K and V mirrors `mk` / `mv` outside the stored rows `[lo, lo + n)` still
//! at `kept` (any NaN under a NaN fill), each side's count moved and its first moved element logged
def private mirror_fill_kept(t : T?; tag : string; mk, mv : array<float>; lo, n : int; kept : float) {
    let k = kept_off(mk, lo, n, kept)
    let v = kept_off(mv, lo, n, kept)
    t |> equal(k.bad + v.bad, 0, "{tag}: the mirror elements outside the stored rows keep their fill ({k.bad} K elements moved, the first at {k.first}; {v.bad} V elements, the first at {v.first})")
}

//! a far rope cell's control: the halves `low` a 32-bit index would reach, widened, are all the plane's NaN fill
def private wrap_reach_kept(t : T?; tag : string; low : array<float>) {
    let off = kept_off(low, 0, 0, NAN_SENTINEL)
    t |> equal(off.bad, 0, "{tag}: the elements a 32-bit index reaches keep their fill ({off.bad} moved, the first at {off.first})")
}

//! the fused q/k norm, rope and K/V store (`qkn_rope_cls`, or under `f16` its half-mirror twin) on one row, a head a workgroup, against `qkn_rope_rows`: four q heads in place, two k heads stored at mirror row `krow`, each copying its raw V row
def private cud_qkn_rope_arm(t : T?; f16 : bool) {
    let nh = 4
    let nkvh = 2
    let hs = 64
    let qd = nh * hs
    let kvd = nkvh * hs
    let krow = 192
    let eps = 0.00001
    let mirn = krow + nkvh * hs
    let name = f16 ? "qkn_rope_f16" : "qkn_rope_kv"
    var q0h <- row_fill(qd, 31, 0, 0.05, 1.6, 67)
    var kvh <- row_fill(qd + 2 * kvd, 23, 0, 0.04, 1.5, 71)
    var csh <- row_fill(hs, 13, 0, 0.045, 0.9, 41)
    var wnh <- [for (i in range(2 * hs)); 0.75 + float(i % 11) * 0.05]
    let bh : array<float>
    var pc = GkQknRopeArgs(qd = uint(qd), kvd = uint(kvd), hs = uint(hs), half = uint(hs / 2), neox = 1u, nh = uint(nh),
        layerbase = uint(krow), qwoff = 0u, kwoff = uint(hs), eps = eps, qstride = uint(hs), cosrow = uint(hs))
    var s = g_cud.stream
    var nanfill <- [for (_i in range(mirn / 2)); HALF_NAN_PAIR]
    var tok : array<TokMeta>
    tok |> resize(1)   // the mirror row is layerbase alone: a zero token block
    let pq = buf_upload(q0h, s)
    let pkv = buf_upload(kvh, s)
    let pkm = f16 ? buf_upload(nanfill, s) : buf_fill(mirn, Y_SENTINEL, s)
    let pvm = f16 ? buf_upload(nanfill, s) : buf_fill(mirn, Y_SENTINEL, s)
    let pcs = buf_upload(csh, s)
    let pwn = buf_upload(wnh, s)
    let ptok = buf_upload(tok, s)
    var bufs = fixed_array(pq, pkv, pkm, pvm, pcs, pwn, ptok, pcs, pkv)
    if (f16) {
        enc_qkn_rope_f16_cls(s, bufs, pc, int64(nh + nkvh))
    } else {
        enc_qkn_rope_cls(s, bufs, pc, int64(nh + nkvh))
    }
    t |> success(cud_sync(), "{name}: the launch completes ({cuda_last_error()})")
    var q_cls <- buf_download(pq, qd, type<float>)
    var mk <- cud_mirror_floats(pkm, mirn, f16)
    var mv <- cud_mirror_floats(pvm, mirn, f16)
    cuda_mem_free(fixed_array(pq, pkv, pkm, pvm, pcs, pwn, ptok))   // the bias and V-source bindings alias the cos and projection planes: each block freed once
    var ref <- qkn_rope_rows(q0h, kvh, bh, wnh, csh, 0, nh, nkvh, hs, krow, mirn, eps) $(x : float) => f16 ? f16_to_f32(f32_to_f16(x)) : x
    check_rows(t, "{name}, q", q_cls, ref.q, BAR_APPROX_CTRL, qd, hs)
    var mk_rows <- [for (i in range(krow, mirn)); mk[i]]
    var mv_rows <- [for (i in range(krow, mirn)); mv[i]]
    var rk_rows <- [for (i in range(krow, mirn)); ref.mk[i]]
    var rv_rows <- [for (i in range(krow, mirn)); ref.mv[i]]
    check_rows(t, "{name}, the K mirror rows", mk_rows, rk_rows, BAR_APPROX_CTRL, hs)
    check_rows(t, "{name}, the V mirror rows", mv_rows, rv_rows, BAR_APPROX_CTRL, hs)
    mirror_fill_kept(t, name, mk, mv, krow, mirn - krow, f16 ? NAN_SENTINEL : Y_SENTINEL)
    delete mk_rows
    delete mv_rows
    delete rk_rows
    delete rv_rows
    delete ref
    delete q_cls
    delete mk
    delete mv
    delete nanfill
    delete tok
    delete q0h
    delete kvh
    delete csh
    delete wnh
}

[test(description = "The fused q/k norm + rope + K/V store, f32 and f16 mirror stamps, matches qkn_rope_rows within 2e-3 on the q heads in place and the K and V mirror rows, the mirror rows ahead of the layer's kept at their fill.")]
def test_cud_qkn_rope(t0 : T?) {
    t0 |> run("CUDA fused q/k norm + rope + K/V store == the CPU oracle, the f32 and the f16 mirror stamps") <| @(t : T?) {
        if (!ensure_qkn_rope_cls() || !ensure_qkn_rope_f16_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        cud_qkn_rope_arm(t, false)
        cud_qkn_rope_arm(t, true)
    }
}

let private FAR_ELEMS = int64(FAR_WRAP) + 4096l   //! the elements ahead of a far row's region in an element-addressed mirror: its token block's high word 1, its low word 4096

//! the f16 q/k norm, rope and K/V store of a token row whose region starts past 2^32 elements of the mirror: the K and V rows
//! there `qkn_rope_rows`'s, the elements ahead of the layer's and the ones a 32-bit index reaches left at their fill
def private cud_qkn_rope_far(t : T?) {
    let nh = 4
    let nkvh = 2
    let hs = 64
    let qd = nh * hs
    let kvd = nkvh * hs
    let krow = 192
    let eps = 0.00001
    let mirn = krow + nkvh * hs
    let name = "qkn_rope_f16, a region past 2^32 elements"
    let far = uint64(FAR_ELEMS) * 2ul
    let plane = far_plane(t, name, far + FAR_V_BYTES + uint64(mirn * 2), NAN_HALVES_FILL)
    return if (plane == 0ul)
    var q0h <- row_fill(qd, 31, 0, 0.05, 1.6, 67)
    var kvh <- row_fill(qd + 2 * kvd, 23, 0, 0.04, 1.5, 71)
    var csh <- row_fill(hs, 13, 0, 0.045, 0.9, 41)
    var wnh <- [for (i in range(2 * hs)); 0.75 + float(i % 11) * 0.05]
    let bh : array<float>
    var pc = GkQknRopeArgs(qd = uint(qd), kvd = uint(kvd), hs = uint(hs), half = uint(hs / 2), neox = 1u, nh = uint(nh),
        layerbase = uint(krow), qwoff = 0u, kwoff = uint(hs), eps = eps, qstride = uint(hs), cosrow = uint(hs))
    var s = g_cud.stream
    var tok : array<TokMeta>
    tok |> resize(1)
    tok[0].mirbase = tok_mir_lo(uint64(FAR_ELEMS))
    tok[0].mirhi = tok_mir_hi(uint64(FAR_ELEMS))
    let pq = buf_upload(q0h, s)
    let pkv = buf_upload(kvh, s)
    let pcs = buf_upload(csh, s)
    let pwn = buf_upload(wnh, s)
    let ptok = buf_upload(tok, s)
    enc_qkn_rope_f16_cls(s, fixed_array(pq, pkv, plane, plane + FAR_V_BYTES, pcs, pwn, ptok, pcs, pkv), pc, int64(nh + nkvh))
    t |> success(cud_sync(), "{name}: the launch completes ({cuda_last_error()})")
    var mk <- cud_mirror_floats(plane + far, mirn, true)
    var mv <- cud_mirror_floats(plane + far + FAR_V_BYTES, mirn, true)
    var low <- cud_mirror_floats(plane + far - 2ul * FAR_WRAP, mirn + int(FAR_V_BYTES) / 2, true)
    cuda_mem_free(fixed_array(pq, pkv, pcs, pwn, ptok, plane))
    var ref <- qkn_rope_rows(q0h, kvh, bh, wnh, csh, 0, nh, nkvh, hs, krow, mirn, eps) $(x : float) => f16_to_f32(f32_to_f16(x))
    var mk_rows <- [for (i in range(krow, mirn)); mk[i]]
    var mv_rows <- [for (i in range(krow, mirn)); mv[i]]
    var rk_rows <- [for (i in range(krow, mirn)); ref.mk[i]]
    var rv_rows <- [for (i in range(krow, mirn)); ref.mv[i]]
    check_rows(t, "{name}, the K mirror rows", mk_rows, rk_rows, BAR_APPROX_CTRL, hs)
    check_rows(t, "{name}, the V mirror rows", mv_rows, rv_rows, BAR_APPROX_CTRL, hs)
    mirror_fill_kept(t, name, mk, mv, krow, mirn - krow, NAN_SENTINEL)
    wrap_reach_kept(t, name, low)
    delete mk_rows
    delete mv_rows
    delete rk_rows
    delete rv_rows
    delete ref
    delete mk
    delete mv
    delete low
    delete tok
    delete q0h
    delete kvh
    delete csh
    delete wnh
}

[test(description = "The f16 q/k norm, rope and K/V store lands a token row's K and V rows at a region whose elements start past 2^32 of the mirror plane - its token block's high word set - within 2e-3 of qkn_rope_rows, and leaves the elements a 32-bit index would reach at their fill.")]
def test_cud_qkn_rope_far(t0 : T?) {
    t0 |> run("CUDA f16 q/k norm + rope + K/V store past 2^32 elements of the mirror == the CPU oracle") <| @(t : T?) {
        if (!ensure_qkn_rope_f16_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        cud_qkn_rope_far(t)
    }
}

let private RK_HEADS = 4       //! the token command's rope cells: the q heads
let private RK_KV_HEADS = 2    //! ... the K/V heads
let private RK_HS = 64
let private RK_ROWS = 2
let private RK_POS0 = 2        //! ... the lowest position a row stores at: row r lands at `RK_POS0 + RK_ROWS - 1 - r`, the rows in reverse
let private RK_LAYER = 192     //! ... the elements ahead of the layer's rows in a region
let private RK_BPAD = 64       //! ... the elements ahead of the layer's bias row

//! a projection row's width in the rope cells: [q | k | v]
def private rk_prow() : int => (RK_HEADS + 2 * RK_KV_HEADS) * RK_HS

//! the mirror elements the rope cells' rows span, and where they start in a region
def private rk_stored() : tuple<at : int; n : int> => (at = RK_LAYER + RK_POS0 * RK_KV_HEADS * RK_HS, n = RK_ROWS * RK_KV_HEADS * RK_HS)

//! the rope and K/V store's rows on the CPU, in `GkRopeKvStore`'s order - the bias row past `RK_BPAD` of `bh`, then the
//! engine's NEOX table rope: the projection rows [q | k | v] of `kvh`, row r on the cos | sin row r of `csh`; q roped, k
//! roped and v as it stands, k and v through `round`, the mirror's grid
def private rope_kv_rows_cpu(kvh, bh, csh : array<float>; round : block<(x : float) : float>) : tuple<q : array<float>; k : array<float>; v : array<float>> {
    let qd = RK_HEADS * RK_HS
    let kvd = RK_KV_HEADS * RK_HS
    var q, k, v : array<float>
    q |> reserve(RK_ROWS * qd)
    k |> reserve(RK_ROWS * kvd)
    v |> reserve(RK_ROWS * kvd)
    for (r in range(RK_ROWS)) {
        var inscope cs <- cossin_rows(csh, r * RK_HS, RK_HS)
        var inscope qr <- biased_row(kvh, r * rk_prow(), bh, RK_BPAD, qd)
        var inscope kr <- biased_row(kvh, r * rk_prow() + qd, bh, RK_BPAD + qd, kvd)
        var inscope vr <- biased_row(kvh, r * rk_prow() + qd + kvd, bh, RK_BPAD + qd + kvd, kvd)
        rope_tab_ref(qr, 0, RK_HS, RK_HS, qd, true, cs.c, cs.s)
        rope_tab_ref(kr, 0, RK_HS, RK_HS, kvd, true, cs.c, cs.s)
        q |> push_from(qr)
        for (i in range(kvd)) {
            k |> push(invoke(round, kr[i]))
            v |> push(invoke(round, vr[i]))
        }
    }
    return <- (q <- q, k <- k, v <- v)
}

//! a rope cell's launch against `rope_kv_rows_cpu`: the projection plane `proj` after it - the q heads roped in place, off
//! their input `kvh` - and the mirrors `mk` / `mv` of a region, each row's K and V rows at its token block's position, the
//! second row a position ahead of the first, every other element at its fill
def private rope_kv_rows_held(t : T?; name : string; f16 : bool; kvh, bh, csh, proj, mk, mv : array<float>) {
    let qd = RK_HEADS * RK_HS
    let kvd = RK_KV_HEADS * RK_HS
    let prow = rk_prow()
    let stored = rk_stored()
    var inscope ref <- rope_kv_rows_cpu(kvh, bh, csh) $(x : float) => f16 ? f16r(x) : x
    var inscope q_in <- [for (i in range(RK_ROWS * qd)); kvh[(i / qd) * prow + i % qd]]
    var inscope q_got <- [for (i in range(RK_ROWS * qd)); proj[(i / qd) * prow + i % qd]]
    t |> success(moved_off(ref.q, q_in, 3, BAR_APPROX_CTRL), "{name}: the roped q row differs from its input at a rotated index past the bar (the in-place compare has teeth)")
    check_rows(t, "{name}, the q rows in place", q_got, ref.q, BAR_APPROX_CTRL, qd, RK_HS)
    var inscope k_got <- copy_span(mk, stored.at, stored.n)
    var inscope v_got <- copy_span(mv, stored.at, stored.n)
    var inscope k_want <- [for (i in range(stored.n)); ref.k[(RK_ROWS - 1 - i / kvd) * kvd + i % kvd]]
    var inscope v_want <- [for (i in range(stored.n)); ref.v[(RK_ROWS - 1 - i / kvd) * kvd + i % kvd]]
    check_rows(t, "{name}, the K mirror rows at their token positions", k_got, k_want, BAR_APPROX_CTRL, kvd, RK_HS)
    check_rows(t, "{name}, the V mirror rows at their token positions", v_got, v_want, BAR_APPROX_CTRL, kvd, RK_HS)
    mirror_fill_kept(t, name, mk, mv, stored.at, stored.n, f16 ? NAN_SENTINEL : Y_SENTINEL)
}

//! the mirror elements of a region a rope cell reads back: the layer's lead, the rows, and a position of fill past them
def private rk_mirn() : int => rk_stored().at + rk_stored().n + RK_KV_HEADS * RK_HS

//! One launch of the token command's rope and K/V store (`rope_kv_cls`, or under `f16` its half-mirror twin) on two rows
//! of one region, under the q/k/v bias, held by `rope_kv_rows_held`: the mirrors bound at `kbind` / `vbind`, the rows'
//! region `region` elements into them - its two words in the rows' token blocks - and read back at `kread` / `vread`
def private rope_kv_launch(t : T?; name : string; f16 : bool; kbind, vbind, kread, vread, region : uint64) {
    let qd = RK_HEADS * RK_HS
    let kvd = RK_KV_HEADS * RK_HS
    let npairs = (qd + kvd) / 2
    var inscope kvh <- row_fill(RK_ROWS * rk_prow(), 19, 0, 0.07, 2.9, 83)
    var inscope csh <- row_fill(RK_ROWS * RK_HS, 13, 0, 0.045, 0.9, 41)
    var inscope bias <- row_fill(rk_prow(), 13, 0, 0.05, 0.7, 29)
    var inscope bh <- at_base(bias, RK_BPAD)
    var inscope toks <- [for (r in range(RK_ROWS)); TokMeta(pos = uint(RK_POS0 + RK_ROWS - 1 - r), mirbase = tok_mir_lo(region), mirhi = tok_mir_hi(region))]
    var s = g_cud.stream
    let pkv = buf_upload(kvh, s)
    let pb = buf_upload(bh, s)
    let pcs = buf_upload(csh, s)
    let ptok = buf_upload(toks, s)
    var pc = gk_rope_kv_args(int64(qd), int64(kvd), int64(RK_HS), int64(qd / 2), int64(npairs), true, true, int64(RK_HS), int64(RK_BPAD), 0l,
        int64(RK_ROWS), int64(rk_prow()), int64(rk_prow()), int64(RK_HS), int64(RK_LAYER), 0l)
    let bufs = fixed_array(pkv, pkv, pkv, kbind, vbind, pb, pcs, pcs, ptok)
    let wgs = int64((npairs * RK_ROWS + 255) / 256)
    if (f16) {
        enc_rope_kv_f16_cls(s, bufs, pc, wgs)
    } else {
        enc_rope_kv_cls(s, bufs, pc, wgs)
    }
    t |> success(cud_sync(), "{name}: the launch completes ({cuda_last_error()})")
    var inscope proj <- buf_download(pkv, RK_ROWS * rk_prow(), type<float>)
    var inscope mk <- cud_mirror_floats(kread, rk_mirn(), f16)
    var inscope mv <- cud_mirror_floats(vread, rk_mirn(), f16)
    rope_kv_rows_held(t, name, f16, kvh, bh, csh, proj, mk, mv)
    for (b in fixed_array(pkv, pb, pcs, ptok)) {
        cuda_mem_free(b)
    }
}

//! a rope arm on a plane a mirror side: the rows' region at the planes' heads, or under `far` past 2^32 elements of them -
//! the planes bound the region's bytes back (`far_bind`), so the rows land in them only under a 64-bit index
def private cud_rope_kv_arm(t : T?; f16, far : bool) {
    let name = "{f16 ? "rope_kv_f16" : "rope_kv"}{far ? ", a region past 2^32 elements, the mirrors bound its bytes back" : ""}"
    let region = far ? uint64(FAR_ELEMS) : 0ul
    var s = g_cud.stream
    var inscope nanfill <- [for (_i in range(rk_mirn() / 2)); HALF_NAN_PAIR]
    var own : uint64[2]
    for (side in range(2)) {
        own[side] = f16 ? buf_upload(nanfill, s) : buf_fill(rk_mirn(), Y_SENTINEL, s)
    }
    let esize = f16 ? 2 : 4
    rope_kv_launch(t, name, f16, far_bind(own[0], region, esize), far_bind(own[1], region, esize), own[0], own[1], region)
    cuda_mem_free(own)
}

//! the f16 rope arm on one real plane, the rows' region past 2^32 elements of it: the elements a 32-bit index reaches keep
//! their fill; a skip where the card has no room for the plane
def private cud_rope_kv_far_plane(t : T?) {
    let name = "rope_kv_f16, a region past 2^32 elements of one plane"
    let far = uint64(FAR_ELEMS) * 2ul
    let plane = far_plane(t, name, far + FAR_V_BYTES + uint64(rk_mirn()) * 2ul, NAN_HALVES_FILL)
    return if (plane == 0ul)
    rope_kv_launch(t, name, true, plane, plane + FAR_V_BYTES, plane + far, plane + far + FAR_V_BYTES, uint64(FAR_ELEMS))
    var inscope low <- cud_mirror_floats(plane + far - 2ul * FAR_WRAP, rk_mirn() + int(FAR_V_BYTES) / 2, true)
    wrap_reach_kept(t, name, low)
    cuda_mem_free(plane)
}

[test(description = "The token command's rope and K/V store, f32 and f16 mirror stamps (`rope_kv_cls`, `rope_kv_f16_cls`), on two rows of one region under the q/k/v bias past a pad matches the CPU rows - the bias, then the NEOX table rope on each row's own cos | sin row - within 2e-3: the q heads in place, each row's K and V rows at its token block's position past the layer's base, the second row a position ahead of the first, and every other mirror element at its fill.")]
def test_cud_rope_kv(t0 : T?) {
    t0 |> run("CUDA rope + K/V store of the token command == the CPU rows, the f32 and the f16 mirror stamps") <| @(t : T?) {
        if (!ensure_rope_kv_cls() || !ensure_rope_kv_f16_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        cud_rope_kv_arm(t, false, false)
        cud_rope_kv_arm(t, true, false)
    }
}

[test(description = "The token command's rope and K/V store lands two rows' K and V rows at a region whose elements start past 2^32 of the mirror - the rows' token blocks' high word set - within 2e-3 of the CPU rows: each stamp into mirrors bound the region's bytes back, where the rows land only under a 64-bit index, and the f16 stamp again into one real plane, the elements a 32-bit index would reach left at their fill.")]
def test_cud_rope_kv_far(t0 : T?) {
    t0 |> run("CUDA rope + K/V store of the token command past 2^32 elements of the mirror == the CPU rows") <| @(t : T?) {
        if (!ensure_rope_kv_cls() || !ensure_rope_kv_f16_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        cud_rope_kv_arm(t, false, true)
        cud_rope_kv_arm(t, true, true)
        cud_rope_kv_far_plane(t)
    }
}

//! the cm2 l tile at a llama-1B prefill window's shapes (512 rows by the projection and the FFN widths), event-timed
[test(description = "The q8 cm2 l tile at three 1B pp512 shapes holds its warm-up bit for bit to the f16-feed oracle on activation rows 0, 255, 256 and 511 over a fixture its f16 accumulator sums exactly, then logs a rate.")]
def test_cud_q8_cm2l_rate(t0 : T?) {
    t0 |> run("CUDA q8 cm2 l-tile at pp512 shapes: a rate, logged") <| @(t : T?) {
        if (!ensure_q8_batch_cm2l_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        for (shape in [(k = 2048, d = 2048), (k = 2048, d = 8192), (k = 8192, d = 2048)]) {
            let rows = 512
            var wqh, wsh : array<uint>
            q8_plane(shape.d * (shape.k / 32), 1u, 17u, 1u, 991u, wqh, wsh)
            wsh |> fill(RATE_SCALE_WORD)
            var xfh <- rate_act_plane(rows, shape.k)
            var sr <- two_region_sched(rows, 0, 0, 256, (shape.d + 127) / 128, 0)
            let wgs = sr.wgs
            let s = g_cud.stream
            var bufs = fixed_array(buf_upload(wqh, s), buf_upload(wsh, s), buf_upload(sr.words, s), buf_upload(xfh, s), buf_fill(rows * shape.d, Y_SENTINEL, s))
            var pc = BatchArgs(n = uint(shape.k), d = uint(shape.d), map_off = uint(2 * 4))
            enc_q8_batch_cm2l_cls(g_cud.stream, bufs, pc, int64(wgs))
            t |> success(cud_sync(), "the warm-up completes ({cuda_last_error()})")
            rate_rows_check(t, bufs[4], wqh, wsh, xfh, rows, shape.k, shape.d)
            let reps = 20
            let ms = cud_time_ms() {
                for (_i in range(reps)) {
                    enc_q8_batch_cm2l_cls(g_cud.stream, bufs, pc, int64(wgs))
                }
            }
            let per = ms / float(reps)
            let flops = 2.0lf * double(rows) * double(shape.k) * double(shape.d)
            to_log(LOG_WARNING, "cuda q8 cm2 l tile {rows} x {shape.k} -> {shape.d} on {g_cud.name}: {per} ms a launch, {float(flops / double(per) / 1.0e9lf)} TFLOP/s\n")
            t |> success(per > 0.0, "the timing reads")
            cuda_mem_free(bufs)
            delete sr
            delete xfh
            delete wqh
            delete wsh
        }
    }
}

enum private DnStepArm {
    q8_out
    f32_out
    sig_f32_out
    sig_hold_f32_out
    sig_wide_f32_out   //! a half state alone: eight elements a load
}

let private CELL_DN_NKH = 2          //! the deltanet cells' key heads
let private CELL_DN_NVH = 4          //! ... their value heads
let private CELL_DN_DCONV = 4        //! ... the conv's depth: its taps and the fresh row
let private CELL_DN_EPS = 0.00001    //! ... the norm floor
let private CELL_DN_QSCALE = 1.25    //! ... the q scale
let private CELL_DN_CAP_ROW = 37     //! the capture cells' row: a cut inside the third chunk
let private CELL_DN_CAP_BASE = 6     //! ... their checkpoint row's base, in floats (a capture record's second word)
let private CELL_DN_CAP_OFF = 4      //! ... and the layer's offset in that row, in state elements

//! the state `sth` on the device in the element type `half` names, `halves` its halves
def private cud_dn_state_buf(sth : array<float>; halves : array<uint16>; half : bool; s : void?) : uint64
    => half ? buf_upload(halves, s) : buf_upload(sth, s)

//! the fused step's launch on the stamp of `arm`'s out-gate and form and of the state's element type
def private cud_dn_step_enc(arm : DnStepArm; half : bool; var s : void?; bufs : uint64 const[7]; var pc : DnStepArgs; wgs : int64) {
    if (arm == DnStepArm.sig_wide_f32_out) {
        enc_dn_step_sig_wide_st16_cls(s, bufs, pc, wgs)
    } elif (arm == DnStepArm.sig_hold_f32_out) {
        if (half) {
            enc_dn_step_sig_hold_st16_cls(s, bufs, pc, wgs)
        } else {
            enc_dn_step_sig_hold_cls(s, bufs, pc, wgs)
        }
    } elif (arm == DnStepArm.sig_f32_out) {
        if (half) {
            enc_dn_step_sig_st16_cls(s, bufs, pc, wgs)
        } else {
            enc_dn_step_sig_cls(s, bufs, pc, wgs)
        }
    } elif (half) {
        enc_dn_step_st16_cls(s, bufs, pc, wgs)
    } else {
        enc_dn_step_cls(s, bufs, pc, wgs)
    }
}

enum private DnScanForm {
    token       //! the per-token scan (`dn_scan_cls`)
    chunk       //! the chunked tensor-core scan (`dn_scan_chunk_cls`)
    chunk_pre   //! the chunks' state-free work ahead (`dn_chunk_intra_cls`), then the scan that reads its records (`dn_scan_chunk_pre_cls`)
}

def private dn_scan_form_name(form : DnScanForm; half : bool) : string {
    let stem = form == DnScanForm.token ? "dn_scan" : (form == DnScanForm.chunk ? "dn_scan_chunk" : "dn_chunk_intra + dn_scan_chunk_pre")
    return half ? "{stem} over a half state" : stem
}

//! the stamps `form` launches over a state of `half`'s element type compiled on this device
def private cud_dn_scan_compiled(form : DnScanForm; half : bool) : bool {
    if (form == DnScanForm.token) return half ? ensure_dn_scan_st16_cls() : ensure_dn_scan_cls()
    if (form == DnScanForm.chunk) return half ? ensure_dn_scan_chunk_st16_cls() : ensure_dn_scan_chunk_cls()
    return ensure_dn_chunk_intra_cls() && (half ? ensure_dn_scan_chunk_pre_st16_cls() : ensure_dn_scan_chunk_pre_cls())
}

//! the chunks the chunked scan cuts `npos` rows into: sixteen rows a chunk from the part's start and from the capture row `cap_row` (0 = no capture)
def private dn_cell_chunks(npos, cap_row : int) : int {
    let per = int(DN_CHUNK_C)
    return cap_row > 0 ? (cap_row + per - 1) / per + (npos - cap_row + per - 1) / per : (npos + per - 1) / per
}

//! the record plane `chunks` chunks of every value head fill (`DNC_REC_Q` quads a record), every word a NaN until the intra kernel writes it
def private cud_dn_pre_buf(chunks : int; s : void?) : uint64 => buf_fill(chunks * CELL_DN_NVH * int(DNC_REC_Q) * 4, NAN_SENTINEL, s)

//! `form`'s launches over the scan's seven planes - conv, state, smalls, o rows, capture records, checkpoint rows, chunk records -
//! on the stamps of the state's element type; the forms with no chunk records leave the seventh unbound
def private cud_dn_scan_enc(form : DnScanForm; half : bool; var s : void?; bufs : uint64 const[7]; var pcs : DnScanArgs; ds, chunks : int) {
    let six = fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], bufs[5])
    let chunk_wgs = dn_scan_chunk_wgs(int64(CELL_DN_NVH), int64(ds), DNC_V)
    if (form == DnScanForm.token) {
        if (half) {
            enc_dn_scan_st16_cls(s, six, pcs, dn_scan_wgs(int64(CELL_DN_NVH), int64(ds)))
        } else {
            enc_dn_scan_cls(s, six, pcs, dn_scan_wgs(int64(CELL_DN_NVH), int64(ds)))
        }
    } elif (form == DnScanForm.chunk) {
        if (half) {
            enc_dn_scan_chunk_st16_cls(s, six, pcs, chunk_wgs)
        } else {
            enc_dn_scan_chunk_cls(s, six, pcs, chunk_wgs)
        }
    } else {
        enc_dn_chunk_intra_cls(s, bufs, pcs, int64(chunks * CELL_DN_NVH))
        if (half) {
            enc_dn_scan_chunk_pre_st16_cls(s, bufs, pcs, chunk_wgs)
        } else {
            enc_dn_scan_chunk_pre_cls(s, bufs, pcs, chunk_wgs)
        }
    }
}

//! the scans' fixture at head `ds`: 70 conv rows (four whole chunks and a six-row tail), the z rows, the state on the half grid
//! with its halves, the smalls with every `a` negative, and the oracle's raw o rows with the end state after them
struct private DnScanFix {
    npos, di, beta_off, g_off, a_off, dt_off, wnorm_off, sm_n : int
    convh, zh, sth, smh, o_raw : array<float>
    sth16 : array<uint16>
}

def private dn_scan_fix(ds : int) : DnScanFix {
    let nvh = CELL_DN_NVH
    let cd = 2 * CELL_DN_NKH * ds + nvh * ds
    let npos = 70
    let beta_off = 16
    let g_off = beta_off + npos * nvh
    let a_off = g_off + npos * nvh
    let dt_off = a_off + nvh
    let wnorm_off = dt_off + nvh
    var fx = DnScanFix(npos = npos, di = nvh * ds, beta_off = beta_off, g_off = g_off, a_off = a_off, dt_off = dt_off, wnorm_off = wnorm_off, sm_n = wnorm_off + ds)
    fx.convh |> resize(fx.npos * cd)
    for (i in range(fx.npos * cd)) {   // unit-scale q/k rows, the conv stage's L2-normed shape: on unnormed rows the delta rule's recurrence overflows float range within the window at ds 128
        fx.convh[i] = (float((i * 19) % 79) * 0.025 - 0.9) * 0.15
    }
    fx.zh <- row_fill(fx.npos * fx.di, 29, 0, 0.05, 1.5, 61)
    fx.sth <- row_fill(nvh * ds * ds, 13, 0, 0.02, 0.5, 53)
    fx.sth16 <- onto_half_grid(fx.sth)
    fx.smh <- row_fill(fx.sm_n, 17, 0, 0.03, 0.6, 43)
    fx.smh[0] = CELL_DN_EPS
    for (i in range(nvh)) {
        fx.smh[fx.a_off + i] = -0.4 - float(i) * 0.1
    }
    for (i in range(ds)) {
        fx.smh[fx.wnorm_off + i] = 0.8 + float(i % 9) * 0.04
    }
    fx.o_raw <- dn_delta_ref(fx.convh, fx.sth, fx.smh, fx.npos, CELL_DN_NKH, nvh, ds, fx.beta_off, fx.g_off, fx.a_off, fx.dt_off)
    return <- fx
}

def private dn_scan_fix_args(fx : DnScanFix; ds : int) : DnScanArgs
    => DnScanArgs(npos = uint(fx.npos), cd = uint(2 * CELL_DN_NKH * ds + fx.di), kd = uint(CELL_DN_NKH * ds), nvh = uint(CELL_DN_NVH), nkh = uint(CELL_DN_NKH), ds = uint(ds),
        beta_off = uint(fx.beta_off), g_off = uint(fx.g_off), a_off = uint(fx.a_off), dt_off = uint(fx.dt_off), o_off = 0u, di = uint(fx.di))

//! the scans' bar: 1e-2 of the larger magnitude floored at 1, or 1e-2 of the silu-gated o rows' largest magnitude, its poisoned
//! expectation one plus twice the largest magnitude off
def private dn_scan_bar(fx : DnScanFix; ds : int) : Bar {
    var inscope o_ref <- dn_gate_ref(fx.o_raw, fx.zh, fx.smh, fx.npos, CELL_DN_NVH, ds, fx.wnorm_off, CELL_DN_EPS, false)
    return Bar(rel = 1e-2, abs_floor = 1e-2 * logits_maxabs(o_ref), poison_of_max = true, poison = 2.0, poison_abs = 1.0)
}

//! `form` under `no_state` (a verify's rows) beside the same scan writing its state: the raw o rows the writing scan's bit for
//! bit, the state as it found it
def private cud_dn_scan_no_state(t : T?; fx : DnScanFix; ds : int; form : DnScanForm; half : bool) {
    var s = g_cud.stream
    let name = dn_scan_form_name(form, half)
    let st_n = CELL_DN_NVH * ds * ds
    let chunks = dn_cell_chunks(fx.npos, 0)
    var inscope nocap <- [0u, 0u]
    let nb = fixed_array(buf_upload(fx.convh, s), cud_dn_state_buf(fx.sth, fx.sth16, half, s), buf_upload(fx.smh, s), buf_fill(fx.npos * fx.di, Y_SENTINEL, s), buf_upload(nocap, s), buf_fill(16, 0.0, s), cud_dn_pre_buf(chunks, s))
    let wb = fixed_array(buf_upload(fx.convh, s), cud_dn_state_buf(fx.sth, fx.sth16, half, s), buf_upload(fx.smh, s), buf_fill(fx.npos * fx.di, Y_SENTINEL, s), buf_upload(nocap, s), buf_fill(16, 0.0, s), cud_dn_pre_buf(chunks, s))
    var pcw = dn_scan_fix_args(fx, ds)
    var pcn = pcw
    pcn.no_state = 1u
    cud_dn_scan_enc(form, half, s, nb, pcn, ds, chunks)
    cud_dn_scan_enc(form, half, s, wb, pcw, ds, chunks)
    t |> success(cud_sync(), "{name} under no_state at ds {ds}: the launches complete ({cuda_last_error()})")
    var inscope st_kept <- cud_mirror_floats(nb[1], st_n, half)
    var inscope o_n <- buf_download(nb[3], fx.npos * fx.di, type<float>)
    var inscope o_raw_w <- buf_download(wb[3], fx.npos * fx.di, type<float>)
    check_rows(t, "{name} under no_state at ds {ds}: the state, left as found", st_kept, fx.sth, BAR_EXACT, ds)
    check_rows(t, "{name} under no_state at ds {ds}: the raw o rows the writing scan's", o_n, o_raw_w, BAR_EXACT, ds)
    cuda_mem_free(nb)
    cuda_mem_free(wb)
}

//! the scan forms over one fixture at head `ds`, the state in `half`'s element type: the per-token scan under the silu out-norm
//! and under the sigmoid one, the chunked scan and the chunked scan over the records made ahead under the silu one, each against
//! the CPU oracle and, the sigmoid arm aside, under `no_state`. A half state's store rounds 2^-11 of a value, inside `dn_scan_bar`
def private cud_dn_scan_forms(t : T?; ds : int; half : bool) {
    var s = g_cud.stream
    let nvh = CELL_DN_NVH
    var inscope fx <- dn_scan_fix(ds)
    let npos = fx.npos
    let di = fx.di
    let st_n = nvh * ds * ds
    var inscope o_ref <- dn_gate_ref(fx.o_raw, fx.zh, fx.smh, npos, nvh, ds, fx.wnorm_off, CELL_DN_EPS, false)
    var inscope o_ref_sig <- dn_gate_ref(fx.o_raw, fx.zh, fx.smh, npos, nvh, ds, fx.wnorm_off, CELL_DN_EPS, true)   // the sigmoid out-gate's rows (the `dn_scan_p3_sig_cls` stamp's), the state part alike
    var inscope st_ref <- copy_span(fx.o_raw, npos * di, st_n)
    let st_at = maxdiff_at(st_ref, fx.sth)   // where the oracle moved the state furthest: a scan that never wrote its state leaves it there
    let scan_bar = dn_scan_bar(fx, ds)
    var inscope nocap <- [0u, 0u]
    var pcs = dn_scan_fix_args(fx, ds)
    var pc3 = GkDnGateArgs(nvh = uint(nvh), di = uint(di), ds = uint(ds), o_off = 0u, wnorm_off = uint(fx.wnorm_off), eps = CELL_DN_EPS)
    let chunks = dn_cell_chunks(npos, 0)
    for (form, sig in fixed_array(DnScanForm.token, DnScanForm.token, DnScanForm.chunk, DnScanForm.chunk_pre), fixed_array(false, true, false, false)) {
        let name = "{dn_scan_form_name(form, half)}{sig ? " + sig" : ""}"
        if (!cud_dn_scan_compiled(form, half)) {
            t |> skip("{name}: its stamp did not compile on this device ({cuda_last_error()})")
            continue
        }
        let bufs = fixed_array(buf_upload(fx.convh, s), cud_dn_state_buf(fx.sth, fx.sth16, half, s), buf_upload(fx.smh, s), buf_fill(npos * di, Y_SENTINEL, s), buf_upload(nocap, s), buf_fill(16, 0.0, s), cud_dn_pre_buf(chunks, s), buf_upload(fx.zh, s))
        cud_dn_scan_enc(form, half, s, fixed_array(bufs[0], bufs[1], bufs[2], bufs[3], bufs[4], bufs[5], bufs[6]), pcs, ds, chunks)
        if (sig) {
            enc_dn_scan_p3_sig_cls(s, fixed_array(bufs[7], bufs[3], bufs[2]), pc3, int64(npos))
        } else {
            enc_dn_scan_p3_cls(s, fixed_array(bufs[7], bufs[3], bufs[2]), pc3, int64(npos))
        }
        t |> success(cud_sync(), "{name} at ds {ds}: the launches complete ({cuda_last_error()})")
        var inscope o <- buf_download(bufs[3], npos * di, type<float>)
        var inscope st_got <- cud_mirror_floats(bufs[1], st_n, half)
        cuda_mem_free(bufs)
        t |> success(moved_off(st_got, fx.sth, st_at, scan_bar), "{name} at ds {ds}: the state, written in place, moved off its input at element {st_at}")
        o |> push_from(st_got)
        let want & = sig ? o_ref_sig : o_ref
        check_rows(t, "{name} + the {sig ? "sigmoid" : "silu"} out-norm at ds {ds} against the CPU oracle ({npos * di + st_n} elements: the o rows, then the states)", o, want, scan_bar, ds)
        if (sig) {
            check_exceeds(t, "{name} at ds {ds} lands off the silu oracle (the two out-norm stamps differ)", o, o_ref, Bar(rel = 1e-2, abs_floor = scan_bar.abs_floor))
        } else {
            var inscope poison := o   // the bar's control: one normed o value pushed past both bars must red
            poison[0] += 1.0 + 2.0 * logits_maxabs(o_ref)
            check_exceeds(t, "{name} + out-norm at ds {ds}: the bar against a poisoned value", poison, o_ref, Bar(rel = 1e-2, abs_floor = scan_bar.abs_floor))
            cud_dn_scan_no_state(t, fx, ds, form, half)
        }
    }
}

//! the chunked scan at a row base past zero (a segmented window's part), the state in `half`'s element type: its raw o rows and
//! state against the oracle's, the rows ahead of the base kept
def private cud_dn_scan_row_base(t : T?; ds : int; half : bool) {
    return if (!cud_dn_scan_compiled(DnScanForm.chunk, half))
    var s = g_cud.stream
    let name = dn_scan_form_name(DnScanForm.chunk, half)
    let nvh = CELL_DN_NVH
    var inscope fx <- dn_scan_fix(ds)
    let npos = fx.npos
    let di = fx.di
    let st_n = nvh * ds * ds
    let cd = 2 * CELL_DN_NKH * ds + di
    let lead = 5
    var inscope conv2 : array<float>
    conv2 |> resize((npos + lead) * cd)
    for (i in range(npos * cd)) {
        conv2[lead * cd + i] = fx.convh[i]
    }
    let beta2 = 16
    let g2 = beta2 + (npos + lead) * nvh
    let a2 = g2 + (npos + lead) * nvh
    let dt2 = a2 + nvh
    var inscope smh2 : array<float>
    smh2 |> resize(dt2 + nvh)
    for (i in range(npos * nvh)) {
        smh2[beta2 + lead * nvh + i] = fx.smh[fx.beta_off + i]
        smh2[g2 + lead * nvh + i] = fx.smh[fx.g_off + i]
    }
    for (i in range(nvh)) {
        smh2[a2 + i] = fx.smh[fx.a_off + i]
        smh2[dt2 + i] = fx.smh[fx.dt_off + i]
    }
    var pcs2 = dn_scan_fix_args(fx, ds)
    pcs2.beta_off = uint(beta2)
    pcs2.g_off = uint(g2)
    pcs2.a_off = uint(a2)
    pcs2.dt_off = uint(dt2)
    pcs2.row0 = uint(lead)
    var inscope nocap <- [0u, 0u]
    let bufs = fixed_array(buf_upload(conv2, s), cud_dn_state_buf(fx.sth, fx.sth16, half, s), buf_upload(smh2, s), buf_fill((npos + lead) * di, Y_SENTINEL, s), buf_upload(nocap, s), buf_fill(16, 0.0, s), cud_dn_pre_buf(1, s))
    cud_dn_scan_enc(DnScanForm.chunk, half, s, bufs, pcs2, ds, 0)
    t |> success(cud_sync(), "{name} at row base {lead}, ds {ds}: the launch completes ({cuda_last_error()})")
    var inscope o2 <- buf_download(bufs[3], (npos + lead) * di, type<float>)
    var inscope st2 <- cud_mirror_floats(bufs[1], st_n, half)
    cuda_mem_free(bufs)
    var lead_kept = 0
    for (i in range(lead * di)) {
        lead_kept += o2[i] == Y_SENTINEL ? 1 : 0
    }
    t |> equal(lead_kept, lead * di, "{name} at row base {lead}, ds {ds}: the o rows ahead of the base keep their sentinel")
    var inscope got2 <- [for (i in range(npos * di)); o2[lead * di + i]]
    got2 |> push_from(st2)
    let scan_bar = dn_scan_bar(fx, ds)
    check_rows(t, "{name} at row base {lead} against the CPU oracle at ds {ds} (the raw o rows, then the state)", got2, fx.o_raw, scan_bar, ds)
    var inscope st_ref <- copy_span(fx.o_raw, npos * di, st_n)
    let st_at = maxdiff_at(st_ref, fx.sth)
    t |> success(moved_off(st2, fx.sth, st_at, scan_bar), "{name} at row base {lead}, ds {ds}: the state, written in place, moved off its input at element {st_at}")
}

//! a checkpoint plane of `n` state elements in `half`'s element type, every element a sentinel: NaN halves, or `Y_SENTINEL` floats
def private cud_dn_cap_fill(n : int; half : bool; s : void?) : uint64 {
    return buf_fill(n, Y_SENTINEL, s) if (!half)
    var inscope nanfill <- [for (_i in range(n / 2)); HALF_NAN_PAIR]
    return buf_upload(nanfill, s)
}

//! each scan form with one capture after row `CELL_DN_CAP_ROW`, the state in `half`'s element type: the checkpoint row holds the
//! state after that row at `CELL_DN_CAP_BASE` floats plus `CELL_DN_CAP_OFF` state elements, the elements ahead of it keep their
//! sentinel, and the rows and the end state are the whole run's
def private cud_dn_scan_capture(t : T?; ds : int; half : bool) {
    var s = g_cud.stream
    let nvh = CELL_DN_NVH
    var inscope fx <- dn_scan_fix(ds)
    let st_n = nvh * ds * ds
    let cr = CELL_DN_CAP_ROW
    let lead = CELL_DN_CAP_BASE * (half ? 2 : 1) + CELL_DN_CAP_OFF
    var inscope caps <- [uint(cr), uint(CELL_DN_CAP_BASE)]
    var pcs = dn_scan_fix_args(fx, ds)
    pcs.cap_n = 1u
    pcs.cap_rec = 0u
    pcs.cap_state_off = uint(CELL_DN_CAP_OFF)
    let scan_bar = dn_scan_bar(fx, ds)
    var inscope st_ref <- copy_span(fx.o_raw, fx.npos * fx.di, st_n)
    var inscope o_cap <- dn_delta_ref(fx.convh, fx.sth, fx.smh, cr, CELL_DN_NKH, nvh, ds, fx.beta_off, fx.g_off, fx.a_off, fx.dt_off)
    var inscope st_cap <- copy_span(o_cap, cr * fx.di, st_n)
    let chunks = dn_cell_chunks(fx.npos, cr)
    for (form in fixed_array(DnScanForm.token, DnScanForm.chunk, DnScanForm.chunk_pre)) {
        continue if (!cud_dn_scan_compiled(form, half))
        let name = dn_scan_form_name(form, half)
        let bufs = fixed_array(buf_upload(fx.convh, s), cud_dn_state_buf(fx.sth, fx.sth16, half, s), buf_upload(fx.smh, s), buf_fill(fx.npos * fx.di, Y_SENTINEL, s), buf_upload(caps, s), cud_dn_cap_fill(lead + st_n, half, s), cud_dn_pre_buf(chunks, s))
        cud_dn_scan_enc(form, half, s, bufs, pcs, ds, chunks)
        t |> success(cud_sync(), "{name} with a capture at row {cr}, ds {ds}: the launches complete ({cuda_last_error()})")
        var inscope o3 <- buf_download(bufs[3], fx.npos * fx.di, type<float>)
        var inscope st3 <- cud_mirror_floats(bufs[1], st_n, half)
        var inscope cap_all <- cud_mirror_floats(bufs[5], lead + st_n, half)
        cuda_mem_free(bufs)
        o3 |> push_from(st3)
        check_rows(t, "{name} with a capture at row {cr} against the CPU oracle at ds {ds} (the raw o rows, then the end state)", o3, fx.o_raw, scan_bar, ds)
        var lead_kept = 0
        for (i in range(lead)) {
            lead_kept += (half ? is_nan(cap_all[i]) : cap_all[i] == Y_SENTINEL) ? 1 : 0
        }
        t |> equal(lead_kept, lead, "{name} at ds {ds}: the {lead} elements ahead of the checkpoint ({CELL_DN_CAP_BASE} floats and {CELL_DN_CAP_OFF} state elements) keep their sentinel")
        var inscope cap3 <- copy_span(cap_all, lead, st_n)
        check_rows(t, "{name}'s checkpoint after row {cr} against the CPU oracle over {cr} rows at ds {ds}", cap3, st_cap, scan_bar, ds)
        t |> success(all_finite(cap3) && mismatch_exact(cap3, st_ref) > 0, "{name}'s checkpoint at ds {ds} is not the whole run's state (every value finite)")
    }
}

[test(description = "The deltanet kernels at heads 32, 64 and 128 match their CPU oracles: conv and fused step (Q8_0, f32, sigmoid o rows, and the sigmoid stamp that holds a part's state rows) at 2e-3, the per-token and chunked scans under the silu and sigmoid out-norm at 1e-2 with the chunked scan over records made ahead beside them, a capture's checkpoint landing at its row base plus the layer's offset, the ring tail bit for bit. Every step and scan stamp runs over a state kept as floats and as halves: the fixture's state sits on the half grid, so one oracle serves both, and a stamp computes in float registers and rounds only the state it stores - 2^-11 of a value where it is halves, a quarter of the 2e-3 bar - so the half-state stamps hold the f32 stamps' bars. At heads 64 and 128 the stamp that reads a half state eight elements a load holds the same bars.")]
def test_cud_dn_family(t0 : T?) {   // nolint:STYLE038 — the family's cells over three head sizes, the Vulkan cell's shape
    t0 |> run("CUDA deltanet kernels == the CPU oracles (conv, fused step, scan + gate, ring tail)") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(vulkan)) {
            if (!ensure_dn_step_cls()) {
                t |> skip("no CUDA device with NVRTC")
                return
            }
            verify(ensure_dn_conv_cls() && ensure_dn_scan_cls() && ensure_dn_scan_p3_cls() && ensure_dn_scan_p3_sig_cls() && ensure_dn_step_sig_cls() && ensure_dn_tail_cls(),
                "the dn stamps must compile on a device that compiled the fused step")
            if (!(ensure_dn_step_sig_hold_cls() && ensure_dn_step_st16_cls() && ensure_dn_step_sig_st16_cls() && ensure_dn_step_sig_hold_st16_cls() && ensure_dn_step_sig_wide_st16_cls() && ensure_dn_scan_st16_cls())) {
                t |> failure("the fused step's hold stamp and the half-state step and scan stamps must compile on a device that compiled the fused step ({cuda_last_error()})")
                return
            }
            var s = g_cud.stream
            for (ds in fixed_array(32, 64, 128)) {   // ds 32 the narrowest head the geometry admits, ds 64 keeps a state column in one row part of the fused step; 128, the served hybrids' head size, splits it in two and takes the scan's eight-lane clusters
                let nkh = CELL_DN_NKH
                let nvh = CELL_DN_NVH
                let kd = nkh * ds
                let cd = 2 * kd + nvh * ds
                let dconv = CELL_DN_DCONV
                let taps = dconv - 1
                let eps = CELL_DN_EPS
                let qscale = CELL_DN_QSCALE
                {
                    let npos = 37   // a second position block primed from window rows
                    let taps_off = 16
                    let hist_off = taps_off + cd * dconv
                    let sm_n = hist_off + cd * taps
                    var inscope srch <- row_fill(npos * cd, 19, 0, 0.03, 1.1, 79)
                    var inscope smh <- row_fill(sm_n, 11, 0, 0.02, 0.35, 37)
                    smh[0] = eps
                    smh[1] = qscale
                    var bufs = fixed_array(buf_upload(srch, s), buf_fill(npos * cd, Y_SENTINEL, s), buf_upload(smh, s))
                    var pc = GkDnConvArgs(npos = uint(npos), cd = uint(cd), kd = uint(kd), ds = uint(ds), dconv = uint(dconv), hist_mode = 1u,
                        taps_off = uint(taps_off), hist_off = uint(hist_off), eps = eps, qscale = qscale)
                    enc_dn_conv_cls(s, bufs, pc, dn_conv_wgs(int64(cd), int64(npos)))
                    t |> success(cud_sync(), "dn_conv at ds {ds}: the launch completes ({cuda_last_error()})")
                    var inscope o_cls <- buf_download(bufs[1], npos * cd, type<float>)
                    var inscope o_ref <- dn_conv_ref(srch, smh, hist_off, smh, taps_off, npos, cd, dconv, kd, ds, eps, qscale)
                    check_rows(t, "dn_conv at ds {ds} against the CPU oracle", o_cls, o_ref, BAR_APPROX_CTRL, cd)
                    cuda_mem_free(bufs)
                }
                {
                    let par = 1
                    let beta_off = 16
                    let g_off = beta_off + nvh
                    let a_off = g_off + nvh
                    let dt_off = a_off + nvh
                    let taps_off = dt_off + nvh
                    let wnorm_off = taps_off + cd * dconv
                    let hist_off = wnorm_off + ds
                    let sm_n = hist_off + 2 * cd * taps
                    let nblk = nvh * ds / 32
                    var inscope projh <- row_fill(cd + nvh * ds, 23, 0, 0.03, 1.0, 71)
                    var inscope sth <- row_fill(nvh * ds * ds, 13, 0, 0.02, 0.5, 53)
                    var inscope sth16 <- onto_half_grid(sth)
                    var inscope smh <- row_fill(sm_n, 17, 0, 0.02, 0.4, 43)
                    smh[0] = eps
                    smh[1] = qscale
                    for (i in range(nvh)) {
                        smh[a_off + i] = -0.4 - float(i) * 0.1   // a stays negative (decay)
                    }
                    var inscope ref <- dn_step_ref(projh, sth, smh, par, nvh, nkh, cd, ds, dconv, beta_off, g_off, a_off, dt_off, taps_off, wnorm_off, hist_off, eps, qscale)
                    var inscope q_ref : array<uint>
                    var inscope s_ref : array<float>
                    requant_oracle(ref.out, 0, nvh * ds, false, q_ref, s_ref)
                    var inscope tok <- [TokMeta(parity = uint(par), dnslot = 0u)]
                    for (arm, half in fixed_array(DnStepArm.q8_out, DnStepArm.f32_out, DnStepArm.sig_f32_out, DnStepArm.sig_hold_f32_out, DnStepArm.q8_out, DnStepArm.f32_out, DnStepArm.sig_f32_out, DnStepArm.sig_hold_f32_out,
                            DnStepArm.sig_wide_f32_out),
                            fixed_array(false, false, false, false, true, true, true, true, true)) {
                        let wide = arm == DnStepArm.sig_wide_f32_out
                        continue if (wide && ds < 64)   // a head of 32 has no whole row group a thread
                        let sig = wide || arm == DnStepArm.sig_f32_out || arm == DnStepArm.sig_hold_f32_out
                        let name = "dn_step arm {arm}{half ? " over a half state" : ""}"
                        let bufs = fixed_array(buf_upload(projh, s), cud_dn_state_buf(sth, sth16, half, s), buf_upload(smh, s), buf_fill(nblk, NAN_SENTINEL, s), buf_fill(nblk * 8, I8_SENTINEL_BITS, s), buf_upload(tok, s), buf_fill(nvh * ds, Y_SENTINEL, s))
                        var pc = DnStepArgs(cd = uint(cd), kd = uint(kd), nkh = uint(nkh), ds = uint(ds), dconv = uint(dconv),
                            beta_off = uint(beta_off), g_off = uint(g_off), taps_off = uint(taps_off), wnorm_off = uint(wnorm_off),
                            a_off = uint(a_off), dt_off = uint(dt_off), hist_off = uint(hist_off), eps = eps, qscale = qscale,
                            out_f32 = arm != DnStepArm.q8_out ? 1u : 0u, beta_row_stride = 0u, row0 = 0u)
                        cud_dn_step_enc(arm, half, s, bufs, pc, int64(nvh))
                        t |> success(cud_sync(), "{name} at ds {ds}: the launch completes ({cuda_last_error()})")
                        var inscope state <- cud_mirror_floats(bufs[1], nvh * ds * ds, half)
                        var inscope smalls <- buf_download(bufs[2], sm_n, type<float>)
                        check_rows(t, "{name} at ds {ds}: the state, advanced in place, against the CPU oracle", state, ref.state, BAR_APPROX_CTRL, ds)
                        check_rows(t, "{name} at ds {ds}: the smalls plane (the conv ring advanced in place) against the CPU oracle", smalls, ref.smalls, BAR_APPROX_CTRL, FLAT_ROWS)
                        let st_at = maxdiff_at(ref.state, sth)   // where the oracle moved the state furthest: an in-place step that never ran leaves it there
                        t |> success(moved_off(state, sth, st_at, BAR_APPROX), "{name} at ds {ds}: the state moved off its input at element {st_at}")
                        let sm_at = maxdiff_at(ref.smalls, smh)
                        t |> success(moved_off(smalls, smh, sm_at, BAR_APPROX), "{name} at ds {ds}: the ring moved off its input at element {sm_at}")
                        if (arm == DnStepArm.q8_out) {
                            var inscope oscales <- buf_download(bufs[3], nblk, type<float>)
                            var inscope oquants <- buf_download(bufs[4], nblk * 8, type<uint>)
                            check_rows(t, "dn_step's Q8_0 o row's scales at ds {ds} against the CPU oracle (a row a block)", oscales, s_ref, BAR_APPROX_CTRL, 1)
                            check_rows(t, "dn_step's Q8_0 o row's quants at ds {ds} against the CPU oracle, a byte within one step (a row a block)", qbyte_values(oquants), qbyte_values(q_ref), QBYTE_BAR, 32)
                        } else {
                            var inscope of32 <- buf_download(bufs[6], nvh * ds, type<float>)
                            let want & = sig ? ref.out_sig : ref.out
                            check_rows(t, "{name}'s o row at ds {ds} against the {sig ? "sigmoid-gated" : "pre-quant"} oracle", of32, want, BAR_APPROX_CTRL, ds)
                            if (sig) {
                                check_exceeds(t, "{name} at ds {ds} lands off the silu oracle (the out-gate stamps differ)", of32, ref.out, BAR_APPROX)
                            }
                        }
                        cuda_mem_free(bufs)
                    }
                }
                for (half in fixed_array(false, true)) {
                    cud_dn_scan_forms(t, ds, half)
                    cud_dn_scan_row_base(t, ds, half)
                    cud_dn_scan_capture(t, ds, half)
                }
                {
                    let hist_off = 16
                    let img = cd * taps
                    let sm_n = hist_off + 2 * img
                    for (rows in fixed_array(5, 2)) {
                        var inscope src <- row_fill(rows * cd, 7, 0, 0.05, 0.9, 59)
                        var inscope smh <- row_fill(sm_n, 5, 0, 0.04, 0.3, 41)
                        let row0 = max(rows - taps, 0)
                        let old_rows = max(taps - rows, 0)
                        var inscope want <- dn_tail_oracle(src, smh, cd, taps, row0, old_rows, hist_off, hist_off + img)
                        var bufs = fixed_array(buf_upload(src, s), buf_upload(smh, s))
                        var pct = DnTailArgs(cd = uint(cd), taps = uint(taps), row0 = uint(row0), hist_off = uint(hist_off + img), old_rows = uint(old_rows), old_off = uint(hist_off))
                        enc_dn_tail_cls(s, bufs, pct, int64((cd * taps + 255) / 256))
                        t |> success(cud_sync(), "dn_tail over {rows} rows at cd {cd}: the launch completes ({cuda_last_error()})")
                        var inscope got <- buf_download(bufs[1], sm_n, type<float>)
                        check_exact(t, "dn_tail over {rows} rows at cd {cd} against the per-channel CPU form (the entry image and the words between untouched)", got, want)
                        check_exceeds(t, "dn_tail over {rows} rows at cd {cd} wrote the other image", got, smh, BAR_EXACT)
                        cuda_mem_free(bufs)
                    }
                }
            }
        } else {
            t |> skip("dasVulkan not present: the requant oracle lives in its cells")
        }
    }
}

//! the router GEMM over two layers' [ner x dim] rows, the second layer's dispatched through woff, against the shared oracle; `half` the routed layers' stamp
def private cud_router_arm(t : T?; ner : int; half : bool = false; subnormal_w : bool = false) {
    var wh, xh : array<float>
    router_gemm_planes(ner, wh, xh, half, subnormal_w)
    var wh16 <- cvt_f32_to_f16_sat_array(wh)
    var s = g_cud.stream
    var bufs = fixed_array(half ? buf_upload(wh16, s) : buf_upload(wh, s), buf_upload(xh, s), buf_fill((MR_NPOS + 1) * ner, Y_SENTINEL, s))
    var pc = RouterGemmArgs(npos = uint(MR_NPOS), ne = uint(ner), dim = uint(MR_DIM), woff = uint(ner * MR_DIM))
    if (half) {
        enc_router_gemm_half_cls(s, bufs, pc, router_gemm_wgs(int64(MR_NPOS), int64(ner)))
    } else {
        enc_router_gemm_cls(s, bufs, pc, router_gemm_wgs(int64(MR_NPOS), int64(ner)))
    }
    t |> success(cud_sync(), "router GEMM ({ner} rows{half ? ", the half stamp" : ""}): the launch completes ({cuda_last_error()})")
    var whole <- buf_download(bufs[2], (MR_NPOS + 1) * ner, type<float>)
    cuda_mem_free(bufs)
    var got <- copy_span(whole, 0, MR_NPOS * ner)
    let past = length([for (i in range(MR_NPOS * ner, (MR_NPOS + 1) * ner)); i; where whole[i] != Y_SENTINEL])
    t |> equal(past, 0, "router GEMM ({ner} rows): the row past the last position keeps its sentinel")
    delete whole
    router_gemm_check(t, ner, got, wh, xh, half)
    delete wh
    delete wh16
    delete xh
    delete got
}

//! the per-row select against the host select over the same rows
def private cud_topk_rows_arm(t : T?; norm : bool; wscale : float; gate : MoeGate; rbias : bool) {
    var lh, rb : array<float>
    topk_rows_planes(rbias, lh, rb)
    var s = g_cud.stream
    let pl = buf_upload(lh, s)
    // no down scale: the logits fill the ds binding, never read at GK_NO_DSCALE
    var bufs = fixed_array(pl, buf_fill(MR_NPOS * MR_K, Y_SENTINEL, s), pl, buf_upload(rb, s), buf_fill(MR_NPOS * MR_K, 0xFFFFFFFFu, s))
    var pc = GkTopKArgs(ne = uint(MR_NE), k = uint(MR_K), norm = norm || gate == MoeGate.softmax_weight ? 1u : 0u, lstride = uint(MR_NER), wscale = wscale, dsoff = GK_NO_DSCALE,
        rbias_on = rbias ? 1u : 0u, rboff = uint(MR_NE))
    cud_topk_rows_enc(int64(MR_NE), s, bufs, pc, int64(MR_NPOS))
    t |> success(cud_sync(), "per-row top-k: the launch completes ({cuda_last_error()})")
    var gw <- buf_download(bufs[1], MR_NPOS * MR_K, type<float>)
    var gidx <- buf_download(bufs[4], MR_NPOS * MR_K, type<uint>)
    cuda_mem_free(fixed_array(bufs[0], bufs[1], bufs[3], bufs[4]))
    topk_rows_verdict(t, gidx, gw, lh, rb, norm, wscale, gate, rbias)
    delete lh
    delete rb
    delete gw
    delete gidx
}

//! the wide select (`topk_rows2_cls`, the two-deep stamp past 256 experts) over `ne` experts at `k` picks a row, on the Vulkan
//! two-deep cell's planes, against the host select; under `depth1` the one-deep stamp over the same rows is the control that misses
//! the host select's picks past the first 256
def private cud_topk_wide_arm(t : T?; rbias : bool; ne, k : int; depth1 : bool = false) {
    let npos = 4
    let lstride = ne + 8
    var lh, rb : array<float>
    topk_wide_planes(ne, npos, lstride, rbias, lh, rb)
    var s = g_cud.stream
    let pl = buf_upload(lh, s)
    // no down scale: the logits fill the ds binding, never read at GK_NO_DSCALE
    var bufs = fixed_array(pl, buf_fill(npos * k, Y_SENTINEL, s), pl, buf_upload(rb, s), buf_fill(npos * k, 0xFFFFFFFFu, s))
    var pc = GkTopKArgs(ne = uint(ne), k = uint(k), norm = 1u, lstride = uint(lstride), wscale = 0.0, dsoff = GK_NO_DSCALE,
        rbias_on = rbias ? 1u : 0u, rboff = uint(ne))
    cud_topk_rows_enc(depth1 ? 1l : int64(ne), s, bufs, pc, int64(npos))   // the stamp the depth of `ne` names, or under `depth1` the one-deep one
    let tag = "per-row top-k over {ne} experts ({rbias ? "router bias" : "plain"}{depth1 ? ", the one-deep stamp" : ", the two-deep stamp"})"
    t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
    var gw <- buf_download(bufs[1], npos * k, type<float>)
    var gidx <- buf_download(bufs[4], npos * k, type<uint>)
    cuda_mem_free(fixed_array(bufs[0], bufs[1], bufs[3], bufs[4]))
    var sel <- topk_rows_select(MoeGate.softmax, lh, rb, npos, ne, k, lstride, ne, true, true, 0.0)
    if (depth1) {
        let off = mismatch_exact([for (g in gidx); int64(g)], sel.idx)
        t |> success(off > 0, "{tag} control: the stamp that reaches 256 misses the host select's picks past them ({off} of {npos * k} off)")
    } else {
        topk_rows_compare(t, tag, gidx, gw, sel)
    }
    delete sel
    delete gidx
    delete gw
    delete lh
    delete rb
}

//! the routed block's gather (`moe_gather_f16_cls` as halves, `moe_gather_f32_cls` as floats) over seven positions of three slots,
//! the slot map a permutation of the 21 bucket rows, into the window [r0, r0 + rows) at widths under one stride of the 256
//! threads, whole strides and a tail, against the CPU gather; the rows past the window keep their sentinel, and the CPU gather over
//! the window at 0 is the control that misses
def private cud_gather_arm(t : T?; f16 : bool; r0, rows : int) {
    let npos = 7
    let k = 3
    let nk = npos * k
    let slack = 2   // rows past the window the dispatch never writes
    var slot_idx <- [for (r in range(nk)); uint((r * 5) % nk)]   // 5 is coprime to 21: a permutation
    var s = g_cud.stream
    for (n in fixed_array(100, 256, 300)) {
        var x <- hash_steps(npos * n, 91u)
        let plane = (rows + slack) * n
        var pc = GatherArgs(n = uint(n), k = uint(k), r0 = uint(r0), r1 = uint(r0 + rows))
        var bufs = fixed_array(buf_upload(x, s), buf_upload(slot_idx, s), f16 ? buf_fill(plane / 2, HALF_NAN_PAIR, s) : buf_fill(plane, NAN_SENTINEL, s))
        if (f16) {
            enc_moe_gather_f16_cls(s, bufs, pc, int64(nk))
        } else {
            enc_moe_gather_f32_cls(s, bufs, pc, int64(nk))
        }
        let tag = "moe gather {f16 ? "f16" : "f32"} n {n}, window [{r0}, {r0 + rows})"
        t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
        var got <- cud_mirror_floats(bufs[2], plane, f16)
        cuda_mem_free(bufs)
        var want <- moe_gather_oracle(x, slot_idx, n, k, r0, r0 + rows, f16)
        var want0 <- moe_gather_oracle(x, slot_idx, n, k, 0, rows, f16)
        // within 1e-3 of the largest magnitude on the half form: a half's step at |x| < 1 is under 1e-3, the two conversions round
        // at most a step apart; the f32 form copies, bit for bit
        let bar = f16 ? Bar(kind = BarKind.rel_of_max, rel = 1e-3, poison_abs = 0.05, poison_at = 0) : BAR_EXACT
        check_rows(t, "{tag}: the window's rows against the CPU gather", copy_span(got, 0, rows * n), want, bar, n)
        check_exceeds(t, "{tag}: control - the CPU gather over the window at 0 reads other positions", copy_span(got, 0, rows * n), want0, bar)
        let off = kept_off(got, 0, rows * n, NAN_SENTINEL)
        t |> equal(off.bad, 0, "{tag}: the {slack} rows past the window keep their sentinel ({off.bad} elements moved, the first at {off.first})")
        delete x
        delete got
        delete want
        delete want0
    }
    delete slot_idx
}

//! the per-expert chain's by-row gather (`moe_gather_f16_row_cls`): window row b of [r0, r0 + rows) takes its grid entry's
//! position row as halves over seven positions of three slots, at widths under one 256-thread stride, whole strides and a tail;
//! the rows past the window keep their sentinel, and the oracle over the window at 0 is the control that misses
def private cud_gather_row_arm(t : T?; r0, rows : int) {
    let npos = 7
    let k = 3
    let nk = npos * k
    let slack = 2
    var entry_of_bucket_row <- gather_row_entries(nk)
    var s = g_cud.stream
    for (n in fixed_array(100, 256, 300)) {
        var x <- hash_steps(npos * n, 91u)
        let plane = (rows + slack) * n
        var pc = GatherArgs(n = uint(n), k = uint(k), r0 = uint(r0), r1 = uint(r0 + rows))
        var bufs = fixed_array(buf_upload(x, s), buf_upload(entry_of_bucket_row, s), buf_fill(plane / 2, HALF_NAN_PAIR, s))
        enc_moe_gather_f16_row_cls(s, bufs, pc, int64(rows))
        let tag = "moe gather row n {n}, window [{r0}, {r0 + rows})"
        t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
        var got <- cud_mirror_floats(bufs[2], plane, true)
        cuda_mem_free(bufs)
        gather_row_check(t, tag, copy_span(got, 0, rows * n), x, entry_of_bucket_row, n, k, r0, rows)
        let off = kept_off(got, 0, rows * n, NAN_SENTINEL)
        t |> equal(off.bad, 0, "{tag}: the {slack} rows past the window keep their sentinel ({off.bad} elements moved, the first at {off.first})")
        delete x
        delete got
    }
    delete entry_of_bucket_row
}

//! the per-expert chain's by-row combine (`combine_row_cls`): window row b adds its weighted down row onto its position's
//! accumulated row - the window [r0, r0 + rows) one row a position at alternating slots, a position no row reaches untouched -
//! at widths under one stride of the 256 threads, whole strides and a tail; the oracle over the window at 0 is the control that misses
def private cud_combine_row_arm(t : T?; r0, rows : int) {
    let npos = 7
    let k = 2
    let nk = npos * k
    var entry_of_bucket_row <- combine_row_entries(npos, k, r0, rows)
    var w_packed <- hash_steps(nk, 97u)   // a position's k weights in a row: the layout every dispatch ships
    var s = g_cud.stream
    for (n in fixed_array(100, 256, 300)) {
        var acc <- hash_steps(npos * n, 71u)
        var down <- hash_steps(rows * n, 83u)
        var pc = GkMoeCombArgs(n = uint(n), k = uint(k), r0 = uint(r0), r1 = uint(r0 + rows))
        var bufs = fixed_array(buf_upload(acc, s), buf_upload(w_packed, s), buf_upload(down, s), buf_upload(entry_of_bucket_row, s))
        enc_combine_row_cls(s, bufs, pc, int64(rows))
        let tag = "combine row n {n}, window [{r0}, {r0 + rows})"
        t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
        var y <- buf_download(bufs[0], npos * n, type<float>)
        cuda_mem_free(bufs)
        combine_row_check(t, tag, y, acc, w_packed, down, entry_of_bucket_row, n, k, npos, r0, rows)
        delete acc
        delete down
        delete y
    }
    delete w_packed
    delete entry_of_bucket_row
}

//! the routed combine (`combine_cls`, the window form of `GkMoeCombine` the hot expert pool and the whole-layer rail dispatch): a
//! workgroup a position over its row, the slot window past 0 over slot rows 1 .. k adding the hit rows onto the host's sum under
//! their weights, a zero weight skipping its stale row - the Vulkan `test_vkd_hot_combine` fixture at widths under one stride of
//! the 256 threads, at it and past it (the stamp's own loop); the window at 0 starts the sum over and reads a row past the hits,
//! the control that misses
def private cud_combine_arm(t : T?) {
    let k = 5
    let nhit = 3
    var s = g_cud.stream
    var w <- [for (j in range(k)); j < nhit ? 0.05 + float(j) * 0.07 : 0.0]
    var ident1 <- [for (j in range(k)); uint(j + 1)]
    for (n in fixed_array(100, 256, 300)) {
        var miss <- hash_steps(n, 71u)
        var down <- hash_steps(k * n, 83u)
        for (i in range(nhit * n, k * n)) {
            down[i] = NAN_SENTINEL   // a miss's row is stale: no hit chain wrote it
        }
        let tag = "combine n {n}"
        var pc = GkMoeCombArgs(n = uint(n), k = uint(k), r0 = 1u, r1 = uint(k) + 1u)
        var pc0 = GkMoeCombArgs(n = uint(n), k = uint(k), r0 = 0u, r1 = uint(k))   // the window at 0 starts the sum: the host's row is lost
        var bufs = fixed_array(buf_upload(miss, s), buf_upload(ident1, s), buf_upload(w, s), buf_upload(down, s))
        var bufs0 = fixed_array(buf_upload(miss, s), buf_upload(ident1, s), buf_upload(w, s), buf_upload(down, s))
        enc_combine_cls(s, bufs, pc, 1l)
        enc_combine_cls(s, bufs0, pc0, 1l)
        t |> success(cud_sync(), "{tag}: the launches complete ({cuda_last_error()})")
        var y <- buf_download(bufs[0], n, type<float>)
        var y0 <- buf_download(bufs0[0], n, type<float>)
        cuda_mem_free(bufs)
        cuda_mem_free(bufs0)
        var want : array<float>
        want |> resize(n)
        for (i in range(n)) {
            var acc = miss[i]
            for (j in range(nhit)) {
                acc += w[j] * down[j * n + i]
            }
            want[i] = acc
        }
        // within 1e-5 of the largest magnitude: three multiply-adds per element against the f32 oracle in the same order
        let bar = Bar(kind = BarKind.rel_of_max, rel = 1e-5, abs_floor = 1e-6, poison_abs = 0.01, poison_at = n - 1)
        t |> equal(nan_count(y), 0, "{tag}: no stale row reached the sum - a zero weight skips its row, whose NaN a product would carry")
        check_rows(t, "{tag}: the hit rows add to the host's sum under their weights", y, want, bar, FLAT_ROWS)
        // the control's window at 0 reads the stale rows past the hits, which are NaN by construction - `check_count` reads a NaN as off
        let lost = check_count(y0, want, bar)
        t |> success(lost > n / 2, "{tag}: control - a slot window at 0 starts the sum over, loses the host's row and reads a row past the hits ({lost} of {n} off)")
        delete miss
        delete down
        delete y
        delete y0
        delete want
    }
    delete w
    delete ident1
}

//! the bucket schedule against its CPU twin, word for word over the whole planes (three empty experts, a sentinel fill); past 256 experts the 512-thread stamp
def private cud_sched_arm(t : T?; ne : int) {
    static_if (typeinfo builtin_module_exists(vulkan)) {   // the schedule oracle lives with the Vulkan cells
        let nk = 4 * MR_NPOS * MR_K
        let wt_gu = 3
        let wt_dn = 2
        let sh = sched_shape(nk, ne, wt_gu, wt_dn)
        var idx <- sched_cell_idx(nk, ne)
        let bases = fixed_array(1_000u, 96u, 2_000u, 96u, 3_000u, 48u)
        var winv, w1, w3, w2 : array<uint>
        sched_oracle(idx, ne, wt_gu, wt_dn, sh, bases, winv, w1, w3, w2)
        var s = g_cud.stream
        let nw = length(w1)
        var bufs = fixed_array(buf_upload(idx, s), buf_fill(nk, 0xFFFFFFFFu, s), buf_fill(nw, MR_SENT, s), buf_fill(nw, MR_SENT, s), buf_fill(nw, MR_SENT, s), buf_fill(nk, 0xFFFFFFFFu, s))
        var pc = SchedArgs(nk = uint(nk), ne = uint(ne), wt_gu = uint(wt_gu), wt_dn = uint(wt_dn),
            map_off = uint(sh.map_off), map_off_mgu = uint(sh.map_off_mgu), map_off_mdn = uint(sh.map_off_mdn),
            bound_gu = uint(sh.bound_gu), bound_dn = uint(sh.bound_dn), bound_mgu = uint(sh.bound_mgu), bound_mdn = uint(sh.bound_mdn),
            base1 = bases[0], stride1 = bases[1], base3 = bases[2], stride3 = bases[3], base2 = bases[4], stride2 = bases[5], s_only = 0u)
        cud_moe_sched_enc(int64(ne), s, bufs, pc)
        t |> success(cud_sync(), "bucket schedule ({ne} experts): the launch completes ({cuda_last_error()})")
        var ginv <- buf_download(bufs[1], nk, type<uint>)
        var g1 <- buf_download(bufs[2], nw, type<uint>)
        var g3 <- buf_download(bufs[3], nw, type<uint>)
        var g2 <- buf_download(bufs[4], nw, type<uint>)
        var gbex <- buf_download(bufs[5], nk, type<uint>)
        cuda_mem_free(bufs)
        sched_maps_check(t, idx, ginv, gbex) $(e) => (start = bucket_start(idx, e), rows = bucket_rows(idx, e))
        check_exact(t, "the gate plane's s and m records, maps and sentinel tails against the CPU twin, word for word ({nw} words, {ne} experts)", g1, w1)
        check_exact(t, "the up plane's schedule against the CPU twin ({ne} experts)", g3, w3)
        check_exact(t, "the down plane's schedule against the CPU twin (its own tile counts and tails, {ne} experts)", g2, w2)
        w2[sh.map_off_mdn + sh.bound_mdn - 1] = 0u
        t |> success(mismatch_exact(g2, w2) > 0, "schedule control ({ne} experts): the last map's last sentinel word flipped reds the compare")
        delete idx
        delete winv
        delete w1
        delete w3
        delete w2
        delete ginv
        delete g1
        delete g3
        delete g2
        delete gbex
    } else {
        t |> skip("dasVulkan not present: the bucket schedule's CPU twin lives with the Vulkan cells, so the {ne}-expert schedule arm does not run")
    }
}

//! the combine-folded residual step (`ArCombBase`, the f32 normed-row form the home stamps) against the shared oracle (`ar_comb_oracle`)
def private cud_ar_comb_arm(t : T?; gated, with_sh, dbias : bool) {
    let n = 64
    let k = dbias ? 12 : 3   // twelve slots on the biased arm: the row pass's eight-slot register form and its tail past them
    let npos = 5
    let ne = 6
    let eps = 1.0e-6
    var fx <- ar_comb_fixture(n, k, npos)
    var wn, lg, db : array<float>
    var sex : array<uint>
    ar_comb_planes(n, k, npos, ne, dbias, wn, lg, db, sex)
    var s = g_cud.stream
    var bufs = fixed_array(buf_upload(fx.xs, s), buf_upload(fx.sh, s), buf_upload(wn, s), buf_fill(npos * n, Y_SENTINEL, s), buf_upload(fx.sidx, s),
        buf_upload(fx.sw, s), buf_upload(fx.rows, s), buf_upload(lg, s), buf_upload(db, s), buf_upload(sex, s))
    var pc = GkAddRmsArgs(dim = uint(n), add_on = with_sh ? 1u : 0u, woff = 0u, eps = eps, ascale = 1.0, row0 = 0u,
        slots = uint(k), lstride = uint(MR_NER), gated = gated ? 1u : 0u, dbias_on = dbias ? 1u : 0u, dboff = dbias ? uint(ne * n) : 0u)
    enc_cls_ar_comb(s, bufs, pc, int64(npos))
    let arm = (with_sh ? (gated ? "gated shared" : "ungated shared") : "no shared") + " expert" + (dbias ? ", down biases" : "")
    t |> success(cud_sync(), "the combine-folded residual step ({arm}): the launch completes ({cuda_last_error()})")
    var got_x <- buf_download(bufs[0], npos * n, type<float>)
    var got_y <- buf_download(bufs[3], npos * n, type<float>)
    cuda_mem_free(bufs)
    var want_x, want_y : array<float>
    let got_h : array<uint>   // no f16 twin on this home: the CUDA stamp is the f32 form alone
    ar_comb_oracle(fx, wn, lg, db, sex, n, k, npos, ne, gated, with_sh, dbias, eps, want_x, want_y)
    ar_comb_check(t, "the combine-folded residual step ({arm})", "combine-folded residual control", fx.xs, got_x, got_y, got_h, false, want_x, want_y, n)
    delete fx
    delete wn
    delete lg
    delete db
    delete sex
    delete got_x
    delete got_y
    delete want_x
    delete want_y
}

[test(description = "Every routed-block routing kernel - router GEMM on the f32 rows and on the halves under a half x, top-k up to 512 experts, the bucket schedule word for word, the gathers and combines over a slot window, the combine-folded residual step - matches the shared CPU oracle.")]
def test_cud_moe_routing(t0 : T?) {
    t0 |> run("CUDA routed-block routing kernels == the CPU oracles: router GEMM, per-row top-k (the one-deep stamp, and the two-deep one over 512 experts), the bucket schedule, the gather as halves and as floats, the per-expert chain's by-row gather and combine, the combine-folded residual step") <| @(t : T?) {
        if (!(ensure_router_gemm_cls() && ensure_topk_rows_cls() && ensure_moe_sched_cls() && ensure_moe_sched2_cls() && ensure_cls_ar_comb())) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        verify(cud_topk_rows_ensure(512l) && ensure_moe_gather_f16_cls() && ensure_moe_gather_f32_cls() && ensure_moe_gather_f16_row_cls() && ensure_combine_row_cls() && ensure_combine_cls(),
            "the two-deep select, the gathers, the routed combine and the per-expert chain's by-row pair must compile on a device that compiled the one-deep select")
        cud_router_arm(t, MR_NER)
        cud_router_arm(t, 9)   // fewer rows than the tile's half: the second row of every invocation is guarded off
        verify(ensure_router_gemm_half_cls(), "the routed layers' half stamp must compile on a device that compiled the f32 one")
        cud_router_arm(t, MR_NER, half = true)
        cud_router_arm(t, 9, half = true)
        cud_router_arm(t, MR_NER, half = true, subnormal_w = true)
        cud_topk_rows_arm(t, true, 0.0, MoeGate.softmax, false)
        cud_topk_rows_arm(t, false, 2.5, MoeGate.softmax, false)
        cud_topk_rows_arm(t, false, 0.0, MoeGate.softmax_weight, true)   // gpt-oss: the biased pick, softmax over the picks
        cud_topk_wide_arm(t, false, 512, 10)   // Qwen3-Next's 512 experts at ten picks a row
        cud_topk_wide_arm(t, true, 512, 10)
        cud_topk_wide_arm(t, false, 512, 10, true)
        cud_gather_arm(t, true, 5, 9)   // the window [5, 14) of the 21 bucket rows
        cud_gather_arm(t, false, 5, 9)
        cud_gather_row_arm(t, 5, 9)   // the per-expert chain's by-row pair over the same window
        cud_combine_row_arm(t, 4, 6)
        cud_combine_arm(t)
        cud_sched_arm(t, MR_NE)
        cud_sched_arm(t, 512)   // past 256 experts: the 512-thread stamp, experts past 256 routed
        cud_ar_comb_arm(t, true, true, false)
        cud_ar_comb_arm(t, false, true, false)
        cud_ar_comb_arm(t, false, false, false)
        cud_ar_comb_arm(t, true, true, true)
    }
}

//! the compile gate: every kernel of the CUDA home compiles through NVRTC and loads - the survey's count on the home itself
[test(description = "Every cuda_dispatch kernel of the CUDA home, at least 52 seeded, compiles through NVRTC and loads, with no kernel refused.")]
def test_cud_compile_gate(t0 : T?) {
    t0 |> run("every [cuda_dispatch] kernel of the CUDA home compiles and loads") <| @(t : T?) {
        if (!cud_init()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        let names <- cud_kernel_names()
        var inscope failed <- cud_ensure_all()
        to_log(LOG_INFO, "cuda home: {length(names)} kernels, {length(failed)} refused\n")
        t |> success(length(names) >= 52, "the home carries the token step's kernels ({length(names)} seeded)")
        t |> equal(length(failed), 0, "every kernel compiles and loads; refused: {failed}")
        var inscope off_rung <- cud_off_rung_names()
        let below = g_cud.sm < FP4_RUNG_SM
        t |> equal(!empty(off_rung), below, "the FP4 rung's kernels are left uncompiled on a card below compute capability {FP4_RUNG_SM}, and only there (this card: {g_cud.sm}, left out: {off_rung})")
    }
}

//! the counts of the arm child's record `ARM <arm> rows=.. hits=.. compiled=.. cached=.. failed=..`, -1 where it is missing
def private arm_record(out : string; arm : int) : table<string; int> {
    var fields : table<string; int>
    for (line in split(out, "\n")) {
        continue if (!starts_with(line, "ARM {arm} "))
        for (word in split(line, " ")) {
            var inscope kv <- split(word, "=")
            if (length(kv) == 2) {
                fields.insert(kv[0], to_int(kv[1]))
            }
        }
    }
    return <- fields
}

let private FIRST_ARM_CHILD_SECONDS = 600.0   //! the arm child's limit: a prewarm of every kernel text into an empty folder

[test(description = "The first kernel load of the CUDA home's first arm prewarms every kernel text the card runs into an empty cache folder, every text the program seeds included, one cubin a row at the path its load reads, and a second arm compiles none.", timeout = 1200)]
def test_cud_first_arm_prewarm(t0 : T?) {
    t0 |> run("the first arm prewarms the kernel texts; the second compiles none") <| @(t : T?) {
        if (!cud_init()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        let dir = path_join(test_temp_dir(), "cubin_first_arm_{ref_time_ticks()}")
        var out : string
        let cmd = child_verb_cmd("cuda-cache", [(name = "DASLLAMA_CUDA_CACHE_DIR", value = dir)], "arm")
        let rc = run_verb_child(cmd, FIRST_ARM_CHILD_SECONDS, out)
        t |> equal(rc, 0, "the arm child ran:\n{out}")
        t |> success(find(out, "ROOT_DONE") >= 0, "the arm child reached its end:\n{out}")
        let first <- arm_record(out, 0)
        let second <- arm_record(out, 1)
        let rows = first?["rows"] ?? -1
        t |> success(rows > 0, "the child's home has kernel texts this card runs:\n{out}")
        t |> equal(first?["hits"] ?? -1, rows, "one cubin a row at the path its load reads")
        t |> equal(first?["compiled"] ?? -1, rows, "the first arm compiled every row into the empty folder")
        t |> equal(first?["cached"] ?? -1, 0, "and read none from it")
        t |> equal(first?["refused"] ?? -1, 0, "and every kernel then loaded")
        t |> equal(second?["compiled"] ?? -1, 0, "the second arm compiles none")
        t |> equal(second?["cached"] ?? -1, rows, "it reads every row from the cache")
    }
}

var private g_shutdown_hook_ran = 0   //! the leak gate's hook: how many times the shutdown ran it

def private shutdown_hook() {
    g_shutdown_hook_ran++
}

//! the leak gate: the registered shutdown hooks run ahead of the device (a module's device state goes with it), every device buffer
//! freed, every module released at the shutdown, nothing counted live
[test(description = "The CUDA tier's shutdown runs a registered hook exactly once when the device came up (never without one) and leaves no CUDA object or allocation live; this gate never skips.")]
def test_cud_shutdown_leaks(t0 : T?) {
    t0 |> run("the CUDA tier shuts down with nothing live, its registered hooks run") <| @(t : T?) {
        let up = cud_init()
        cud_on_shutdown(@@shutdown_hook)
        cud_shutdown()
        t |> equal(g_shutdown_hook_ran, up ? 1 : 0, "the shutdown ran the registered hook exactly once (device up: {up})")
        t |> equal(cuda_log_leaks_if_any(), 0l, "no CUDA object or allocation outlives the tier")
    }
}

let private HELD_BYTES = 256l << 20l   //! the worker context's buffer: far past what a device's bring-up takes

struct WorkerFree {
    free_ : int64   //! the card's free bytes the worker read with its buffer held; -1 = its device did not come up
}
let private HELD_SLACK = 32l << 20l    //! what the card's free count may move by beside it

//! the card's free bytes once they are back within `HELD_SLACK` of `want`, else the last reading: a context's end lands a moment
//! after its thread answers
def private free_settled(want : int64) : int64 {
    for (_ in range(500)) {
        let f = int64(cuda_device_free_memory())
        return f if (want - f <= HELD_SLACK)
        sleep(10u)
    }
    return int64(cuda_device_free_memory())
}

[test(description = "A worker thread's context that brings the CUDA device up and holds a 256 MiB buffer takes those bytes off the card while it lives, and its end returns them with no shutdown call of its own")]
def test_cud_context_release(t0 : T?) {
    t0 |> run("a context's end gives its device state back to the card") <| @(t : T?) {
        if (!cud_init()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        let free0 = int64(cuda_device_free_memory())
        var seen = -1l
        with_channel(1) $(ch) {
            new_thread() <| @capture(= ch) {
                var w = WorkerFree(free_ = -1l)
                if (cud_init()) {
                    cud_proc_buf(cuda_mem_alloc(uint64(HELD_BYTES)))
                    w.free_ = int64(cuda_device_free_memory())
                }
                ch |> push_clone(w)
                ch |> notify_and_release
            }
            ch |> join()
            ch |> for_each_clone() $(w : WorkerFree#) {
                seen = w.free_
            }
        }
        t |> success(seen >= 0l && free0 - seen >= HELD_BYTES - HELD_SLACK, "while the worker lived its buffer was off the card ({free0 - seen} bytes fewer free)")
        let back = free_settled(free0)
        t |> success(free0 - back <= HELD_SLACK, "the worker's end gave its bytes back ({free0 - back} bytes still held of {free0 - seen})")
    }
}

//! the CUDA gather of `form` at `hd` over the table at `tab` - its heads' rows `base` rows on from `hs`'s - for `NGT_ROWS` ctx
//! rows; the side plane back
def private cud_ngram_run(form : NgtForm; hd : int; tab : uint64; ctx : array<uint>; hs : NgtHash; base : int) : array<float> {
    var at = hs
    for (o in at.off) {
        o += base
    }
    var s = g_cud.stream
    let width = NGT_HEADS * hd
    var bufs = fixed_array(buf_upload(ctx, s), tab, buf_upload(ngt_hm(at), s), buf_fill(NGT_ROWS * width, Y_SENTINEL, s))
    var pc = NgramDevArgs(n = uint(NGT_N), per = uint(NGT_PER), hd = uint(hd), scale = NGT_SCALE)
    let wgs = int64(NGT_ROWS * NGT_HEADS)
    if (form == NgtForm.nl4) {
        enc_ngram_gather_nl4_cls(s, bufs, pc, wgs)
    } elif (form == NgtForm.f16) {
        enc_ngram_gather_f16_cls(s, bufs, pc, wgs)
    } else {
        enc_ngram_gather_f8_cls(s, bufs, pc, wgs)
    }
    cud_sync()
    var got <- buf_download(bufs[3], NGT_ROWS * width, type<float>)
    cuda_mem_free(bufs[0])
    cuda_mem_free(bufs[2])
    cuda_mem_free(bufs[3])
    return <- got
}

//! `got` against the CPU decode of `tab` (the table's rows from its heads' first) under `hs` bit for bit, then the controls that
//! must miss: multiplier 1's high word dropped, head 1's first row one row on, and for IQ4_NL every block's scale ignored
def private cud_ngram_held(t : T?; tag : string; got : array<float>; tab : array<uint8>; ctx : array<uint>; form : NgtForm; hd : int; hs : NgtHash) {
    check_rows(t, tag, got, ngt_ref(tab, ctx, form, hd, hs), BAR_EXACT, NGT_HEADS * hd)
    var lo32 = hs
    lo32.mult[1] &= 0xFFFFFFFFul
    check_exceeds(t, "{tag}: the control hash with multiplier 1's high word dropped", got, ngt_ref(tab, ctx, form, hd, lo32), BAR_EXACT)
    var moved = hs
    moved.off[1]++
    check_exceeds(t, "{tag}: the control with head 1's first row one row on", got, ngt_ref(tab, ctx, form, hd, moved), BAR_EXACT)
    if (form == NgtForm.nl4) {
        var flat = hs
        flat.scaled = false
        check_exceeds(t, "{tag}: the control decode with every block's scale ignored", got, ngt_ref(tab, ctx, form, hd, flat), BAR_EXACT)
    }
}

//! the gather's ctx rows: `NGT_ROWS` rows of `NGT_N` token ids
def private cud_ngram_ctx() : array<uint> =>
    <- [for (i in range(NGT_ROWS * NGT_N)); hash_word(uint(i) * 2246822519u + 77u) % 248320u]

//! `form`'s gather at `hd` over the whole table on the card, padded to a whole 16-byte word
def private cud_ngram_case(t : T?; form : NgtForm; hd : int) {
    let hs = ngt_hash()
    var inscope tab <- ngt_table(form, hd, hs.off[NGT_HEADS - 1] + hs.vocab[NGT_HEADS - 1])
    var inscope padded := tab
    padded |> resize((length(tab) + 15) & ~15)
    var inscope ctx <- cud_ngram_ctx()
    let dev = buf_upload(padded, g_cud.stream)
    var inscope got <- cud_ngram_run(form, hd, dev, ctx, hs, 0)
    cuda_mem_free(dev)
    cud_ngram_held(t, "ngram_gather {form} at hd {hd} ({ngt_row_bytes(form, hd)}-byte rows)", got, tab, ctx, form, hd, hs)
}

let private NGRAM_PAST_4G = int64(FAR_WRAP)   //! byte 2^32: the offset a 32-bit row product wraps at
let private NGRAM_PAST_4G_SPAN = 50000l    //! the heads' rows' bytes below it

//! IQ4_NL's gather at hd 160 over a table of 4 GiB and more on the card: the heads' rows sit around byte 2^32 - the rows below it, the
//! row that crosses it and the rows past it written, the rest of the table never read -, every hashed row decoded off its 64-bit offset
def private cud_ngram_past_4g(t : T?) {
    let form = NgtForm.nl4
    let hd = 160
    let rb = int64(ngt_row_bytes(form, hd))
    let hs = ngt_hash()
    let rows = hs.off[NGT_HEADS - 1] + hs.vocab[NGT_HEADS - 1]
    let base = int((NGRAM_PAST_4G - NGRAM_PAST_4G_SPAN) / rb)
    let bytes = ((int64(base) + int64(rows)) * rb + 15l) & ~15l
    if (int64(cuda_device_free_memory()) < bytes + (1l << 30l)) {
        t |> skip("the card has no {bytes >> 20l} MB free past a GiB for a table past byte 2^32")
        return
    }
    let dev = cuda_mem_alloc(uint64(bytes))
    if (dev == 0ul) {
        t |> skip("the card found no {bytes >> 20l} MB block ({cuda_last_error()})")
        return
    }
    var inscope tab <- ngt_table(form, hd, rows)
    var inscope ctx <- cud_ngram_ctx()
    t |> success(cuda_memcpy_htod(dev + uint64(int64(base) * rb), unsafe(addr<void?>(tab[0])), uint64(long_length(tab)), g_cud.stream), "the heads' rows land on the card ({cuda_last_error()})")
    var past = 0
    for (r in range(NGT_ROWS)) {
        for (h in range(NGT_HEADS)) {
            past += (int64(base + ngt_row_of(ctx, r * NGT_N, h, hs)) * rb >= NGRAM_PAST_4G) ? 1 : 0
        }
    }
    t |> success(past > 0 && past < NGT_ROWS * NGT_HEADS, "the hashed rows sit on both sides of byte 2^32 ({past} of {NGT_ROWS * NGT_HEADS} past it)")
    var inscope got <- cud_ngram_run(form, hd, dev, ctx, hs, base)
    cuda_mem_free(dev)
    cud_ngram_held(t, "ngram_gather nl4 at hd 160 from table row {base} ({bytes >> 20l} MB on the card)", got, tab, ctx, form, hd, hs)
}

[test(description = "The device n-gram gather lands every head's row of every ctx row exactly where the 64-bit hash puts it - a word's product with its multiplier, the products xored over the head's order, modulo the head's rows, past its first row - on an FP8 table at hd 128, a half-float one at hd 48 and IQ4_NL ones at hd 128 and 160 (90-byte rows, off the word grid), bit for bit against the CPU decode, a 32-bit hash, a head moved a row on and, for IQ4_NL, the block scales ignored each missing; and on an IQ4_NL table past 4 GiB whose hashed rows sit on both sides of byte 2^32")]
def test_cud_ngram_gather(t0 : T?) {
    t0 |> run("CUDA n-gram gather (FP8, half-float, IQ4_NL tables, rows on and off the word grid) == the CPU decode, bit for bit") <| @(t : T?) {
        if (!(ensure_ngram_gather_f8_cls() && ensure_ngram_gather_f16_cls() && ensure_ngram_gather_nl4_cls())) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        cud_ngram_case(t, NgtForm.f8, 128)
        cud_ngram_case(t, NgtForm.f16, 48)
        cud_ngram_case(t, NgtForm.nl4, 128)
        cud_ngram_case(t, NgtForm.nl4, 160)
    }
    t0 |> run("CUDA n-gram gather (IQ4_NL at hd 160) over a table past 4 GiB: the rows past byte 2^32 == the CPU decode, bit for bit") <| @(t : T?) {
        if (!ensure_ngram_gather_nl4_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        cud_ngram_past_4g(t)
    }
}

[test(description = "A zeroed device allocation past any card's memory returns no plane and counts one failure, and an allocation the card holds returns a plane and counts none")]
def test_cud_dev_zeroed_counts_a_failure(t0 : T?) {
    t0 |> run("cud_dev_zeroed: an allocation the card has no room for is counted") <| @(t : T?) {
        if (!ensure_q8_gemv_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        let before = cud_dev_failures()
        let none = cud_dev_zeroed(1l << 46l)
        t |> equal(none, 0ul, "64 TiB of device memory is no plane")
        t |> equal(cud_dev_failures(), before + 1l, "the failed allocation is counted")
        let held = cud_dev_zeroed(4096l)
        t |> success(held != 0ul, "a page of device memory is a plane ({cuda_last_error()})")
        t |> equal(cud_dev_failures(), before + 1l, "an allocation the card holds counts no failure")
        cuda_mem_free(held)
    }
}

[test(description = "The indexer's projection stamp (`qsa_proj_cls`) matches the CPU dots: three rows against a slot's 640 f16 weight rows past a plane base, at widths 600 and 768.")]
def test_cud_qsa_proj(t0 : T?) {
    t0 |> run("qsa_proj == the CPU dots") <| @(t : T?) {
        if (!ensure_qsa_proj_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        var s = g_cud.stream
        let key = QsaKeyShape(hs = 128, nh = 4)
        let prow = qsa_prow(key)
        let rows = 3
        for (dim in fixed_array(600, 768)) {
            var inscope x <- hash_fill(rows * dim, 31u, 1000u, 500.0, 1.0)
            var inscope wf <- hash_fill(2 * prow * dim, uint(dim), 1000u, 500.0, 0.05)
            var inscope w16 <- cvt_f32_to_f16_sat_array(wf)
            var inscope w <- [for (h in w16); f16_to_f32(uint(h))]
            var inscope want <- qsa_proj_ref(x, w, rows, dim, prow * dim, prow)
            var pa = GkQsaArgs(dim = uint(dim), hs = uint(key.hs), nh = uint(key.nh), rows = uint(rows), wbase = uint(prow * dim), prow = uint(prow))
            var bufs = fixed_array(buf_upload(x, s), buf_upload(w16, s), buf_fill(rows * prow, Y_SENTINEL, s))
            enc_qsa_proj_cls(s, bufs, pa, int64(rows * prow))
            t |> success(cud_sync(), "qsa_proj at dim {dim}: the launch completes ({cuda_last_error()})")
            var inscope got <- buf_download(bufs[2], rows * prow, type<float>)
            cuda_mem_free(bufs)
            check_rows(t, "qsa_proj at dim {dim} against the CPU dots", got, want, BAR_APPROX_CTRL, prow)
        }
    }
}

//! the indexer kernels' token block: row `r` at `pos[r]`, in the region `regs[r]` where `regs` names one a row
def private qsa_tok_rows(pos, regs : array<int>) : array<uint> {
    var toks : array<uint>
    toks |> resize(length(pos) * int(QSA_TOK_WORDS))
    for (r, p in count(), pos) {
        toks[r * int(QSA_TOK_WORDS)] = uint(p)
        if (!empty(regs)) {
            toks[r * int(QSA_TOK_WORDS) + 3] = uint(regs[r])
        }
    }
    return <- toks
}

//! the regions a far twin moves its rows on, for key planes `stride` elements a region: the fewest whose keys start past 2^32 elements
def private far_regions_of(stride : uint) : int => int(FAR_WRAP / uint64(stride)) + 1

//! a plane's bind in a far twin: `near` moved back by the `elems` elements, `elem` bytes each, a far row's region puts
//! ahead of its rows - the far rows are then the near plane's own bytes, which a kernel reaches only where it sums its
//! index in 64 bits
def private far_bind(near, elems : uint64; elem : int) : uint64 => near - elems * uint64(elem)

//! `far_bind` for a key plane `stride` elements a region, its rows `regions` regions on
def private far_bind(near : uint64; regions : int; stride : uint; elem : int) : uint64
    => far_bind(near, uint64(regions) * uint64(stride), elem)

//! `toks` with every row's region `regions` on (a region a unit: `mir_units` 1)
def private far_tok_rows(toks : array<uint>; regions : int) : array<uint> {
    var moved := toks
    for (r in range(length(moved) / int(QSA_TOK_WORDS))) {
        moved[r * int(QSA_TOK_WORDS) + int(TOK_WORD_MIRBASE)] += uint(regions)
    }
    return <- moved
}

enum private QsaScoreStamp {
    wide
    heads
    narrow
    heads_f8
    mma
}

//! One score stamp again as a far twin: its rows' regions moved past 2^32 elements of the pooled keys (`far_bind`), its
//! score plane `near`'s word for word. `bufs` are the near launch's planes, the score plane filled again here
def private qsa_score_far(t : T?; tag : string; stamp : QsaScoreStamp; var bufs : uint64[4]; toks : array<uint>; args : GkQsaArgs; elem : int; near : array<uint>) {
    var s = g_cud.stream
    var pa = args
    let rows = int(pa.rows)
    let cap = int(pa.cap)
    let regions = far_regions_of(pa.pstride)
    var inscope moved <- far_tok_rows(toks, regions)
    let dtok = buf_upload(moved, s)
    cuda_mem_free(bufs[3])
    bufs[3] = buf_fill(rows * cap, Y_SENTINEL, s)
    let far = fixed_array(bufs[0], dtok, far_bind(bufs[2], regions, pa.pstride, elem), bufs[3])
    if (stamp == QsaScoreStamp.wide) {
        enc_qsa_score_wide_cls(s, far, pa, int64((rows * cap + 255) / 256))
    } elif (stamp == QsaScoreStamp.narrow) {
        enc_qsa_score_cls(s, far, pa, int64((rows * cap + 255) / 256))
    } elif (stamp == QsaScoreStamp.heads) {
        enc_qsa_score_heads_cls(s, far, pa, int64((rows * cap * int(QSA_SCORE_HEAD_LANES) + 255) / 256))
    } elif (stamp == QsaScoreStamp.heads_f8) {
        enc_qsa_score_heads_f8_cls(s, far, pa, int64((rows * cap * int(QSA_SCORE_HEAD_LANES) + 255) / 256))
    } else {
        enc_qsa_score_mma_cls(s, far, pa, int64(rows * cap / int(QSA_SCORE_MMA_KEYS)))
    }
    t |> success(cud_sync(), "{tag}, regions past 2^32 elements: the launch completes ({cuda_last_error()})")
    var inscope got <- buf_download(bufs[3], rows * cap, type<uint>)
    check_exact(t, "{tag}, regions past 2^32 elements of the pooled keys: the score plane against the near launch's", got, near)
    cuda_mem_free(dtok)
}

//! the blocks each row of `pos` sees, summed
def private qsa_seen_blocks(pos : array<int>; ratio : int) : int {
    var n = 0
    for (p in pos) {
        n += (p + 1) / ratio
    }
    return n
}

//! the CPU scores (`qsa_score_ref`) of the blocks each row sees, row after row: row `r`'s query heads in `yh`, its region's
//! pooled keys from element `poff[r]` of `pool`
def private qsa_scores_cpu(yh : array<float>; pool : array<uint16>; pos, poff : array<int>; pa : GkQsaArgs) : array<float> {
    var sc : array<float>
    sc |> reserve(qsa_seen_blocks(pos, int(pa.ratio)))
    for (r, p in count(), pos) {
        for (b in range((p + 1) / int(pa.ratio))) {
            sc |> push(qsa_score_ref(yh, r * int(pa.prow) + int(pa.hs), int(pa.nh), int(pa.hs), pool, poff[r] + b * int(pa.hs)).sc)
        }
    }
    return <- sc
}

//! the words of a score plane `sc` at the blocks each row sees, row after row, as `qsa_scores_cpu` lays them
def private qsa_scores_seen(sc : array<uint>; pos : array<int>; pa : GkQsaArgs) : array<uint> {
    var seen : array<uint>
    seen |> reserve(qsa_seen_blocks(pos, int(pa.ratio)))
    for (r, p in count(), pos) {
        for (b in range((p + 1) / int(pa.ratio))) {
            seen |> push(sc[r * int(pa.cap) + b])
        }
    }
    return <- seen
}

[test(description = "The token step's indexer score a query head a lane (`qsa_score_heads_cls`) writes the block-a-thread stamp's scores bit for bit, and the block-a-thread stamp's and the element-a-step stamp's (`qsa_score_cls`) sit at the CPU score: four query heads of 128 over rows of their own regions past a plane base, as the token step scores, and three over the one region, as a prompt window does; a plane of 2048 blocks, rows that see 10, 512, 1500 and every block, a block past a row's seen ones unwritten; the scores differ between blocks, so a lane reading its neighbour's block would show. Each stamp again with its rows' regions past 2^32 elements of the pooled keys writes its near launch's score plane word for word.")]
def test_cud_qsa_score_heads(t0 : T?) {
    t0 |> run("qsa_score_heads == qsa_score_wide, score bits; qsa_score_wide and qsa_score == the CPU score") <| @(t : T?) {
        if (!(ensure_qsa_score_wide_cls() && ensure_qsa_score_heads_cls() && ensure_qsa_score_cls())) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        var s = g_cud.stream
        let hs = 128
        let cap = 2048
        let ratio = 4
        let region = cap * hs
        var inscope pos <- [39, 2047, 5999, 8191]   // 10, 512, 1500 and 2048 seen blocks
        let rows = length(pos)
        var inscope poolh <- hash_fill((rows + 1) * region, 31u, 1000u, 500.0, 1.0)
        var inscope pool16 <- cvt_f32_to_f16_sat_array(poolh)
        for (nh in fixed_array(4, 3)) {
            let treg = nh == 4
            var inscope regs <- [for (r in range(treg ? rows : 0)); rows - 1 - r]
            var inscope poff <- [for (r in range(rows)); treg ? region * (rows - r) : 0]
            var inscope toks <- qsa_tok_rows(pos, regs)
            let prow = hs + nh * hs
            t |> success(qsa_score_heads_fits(int64(hs), int64(prow)), "{nh} heads of {hs} sit on the stamp's lanes")
            var inscope yh <- hash_fill(rows * prow, 57u, 1000u, 500.0, 1.0)
            var pa = GkQsaArgs(hs = uint(hs), nh = uint(nh), prow = uint(prow), ratio = uint(ratio), cap = uint(cap), rows = uint(rows), wtok = 1u,
                treg = treg ? 1u : 0u, mir_units = 1u, pstride = uint(region), pbase = treg ? uint(region) : 0u, wscale = 1.0 / sqrt(float(hs)))
            var bufs = fixed_array(buf_upload(yh, s), buf_upload(toks, s), buf_upload(pool16, s), buf_fill(rows * cap, Y_SENTINEL, s))
            enc_qsa_score_wide_cls(s, bufs, pa, int64((rows * cap + 255) / 256))
            t |> success(cud_sync(), "qsa_score_wide, {nh} heads: the launch completes ({cuda_last_error()})")
            var inscope want <- buf_download(bufs[3], rows * cap, type<uint>)
            cuda_mem_free(bufs[3])
            bufs[3] = buf_fill(rows * cap, Y_SENTINEL, s)
            enc_qsa_score_heads_cls(s, bufs, pa, int64((rows * cap * int(QSA_SCORE_HEAD_LANES) + 255) / 256))
            t |> success(cud_sync(), "qsa_score_heads, {nh} heads: the launch completes ({cuda_last_error()})")
            var inscope got <- buf_download(bufs[3], rows * cap, type<uint>)
            cuda_mem_free(bufs[3])
            bufs[3] = buf_fill(rows * cap, Y_SENTINEL, s)
            enc_qsa_score_cls(s, bufs, pa, int64((rows * cap + 255) / 256))
            t |> success(cud_sync(), "qsa_score, {nh} heads: the launch completes ({cuda_last_error()})")
            var inscope narrow <- buf_download(bufs[3], rows * cap, type<uint>)
            if (treg) {
                qsa_score_far(t, "qsa_score_wide", QsaScoreStamp.wide, bufs, toks, pa, 2, want)
                qsa_score_far(t, "qsa_score_heads", QsaScoreStamp.heads, bufs, toks, pa, 2, got)
                qsa_score_far(t, "qsa_score", QsaScoreStamp.narrow, bufs, toks, pa, 2, narrow)
            }
            cuda_mem_free(bufs)
            var inscope want_seen <- qsa_scores_seen(want, pos, pa)
            var inscope got_seen <- qsa_scores_seen(got, pos, pa)
            check_exact(t, "qsa_score_heads, {nh} heads, a region a row {treg}: the seen blocks' scores against the block-a-thread stamp's", got_seen, want_seen)
            var inscope cpu <- qsa_scores_cpu(yh, pool16, pos, poff, pa)
            var inscope wide <- [for (w in want_seen); uint_bits_to_float(w)]
            check_rows(t, "qsa_score_wide, {nh} heads, a region a row {treg}: the seen blocks' scores against the CPU score", wide, cpu, BAR_APPROX_CTRL, FLAT_ROWS)
            var inscope narrow_seen <- qsa_scores_seen(narrow, pos, pa)
            var inscope narrow_f <- [for (w in narrow_seen); uint_bits_to_float(w)]
            check_rows(t, "qsa_score, {nh} heads, a region a row {treg}: the seen blocks' scores against the CPU score", narrow_f, cpu, BAR_APPROX_CTRL, FLAT_ROWS)
            let unseen = float_bits_to_uint(Y_SENTINEL)   // the stamp writes a seen block's score alone: the selection reads no other
            for (r, p in range(rows), pos) {
                let seen = (p + 1) / ratio
                let live = length([for (b in range(cap)); b; where got[r * cap + b] != unseen])
                t |> equal(live, seen, "qsa_score_heads, {nh} heads: row {r} writes its {seen} seen blocks and no other")
            }
            var distinct : table<uint>
            for (b in range(512)) {
                distinct |> insert(got[cap + b])
            }
            t |> success(length(distinct) > 400, "qsa_score_heads, {nh} heads: a row's blocks score apart ({length(distinct)} values in 512)")
            delete distinct
        }
    }
}

[test(description = "The N-row command steps the home's rows where their picks fit the routed slots and the rows the slots hold where they do not: sixty-four rows at ten picks, fifty-eight at eleven, twenty at thirty-two, one at a pick count past the slots")]
def test_cud_nrow_fit(t : T?) {
    t |> equal(crd_nrow_fit(CUD_NROW_MAX, 10l), CUD_NROW_MAX, "ten picks a row fill the slots at the home's rows")
    t |> equal(crd_nrow_fit(CUD_NROW_MAX, 11l), CUD_ROUTED_SLOTS / 11l, "eleven picks: the rows the slots hold")
    t |> equal(crd_nrow_fit(CUD_NROW_MAX, 32l), 20l, "thirty-two picks: twenty rows")
    t |> equal(crd_nrow_fit(CUD_NROW_MAX, CUD_ROUTED_SLOTS + 1l), 1l, "picks past the slots: one row")
    t |> equal(crd_nrow_fit(16l, 32l), 16l, "sixteen rows of thirty-two picks fit as they are")
}

[test(description = "The rows tensor leaf's narrowest site is 256 wide on a Q8_0 feed under the narrow form and 1024 with it off, and 2048 on a superblock format either way")]
def test_cud_rows_mma_floor(t : T?) {
    t |> equal(crd_rows_mma_floor(true, true), 256l, "Q8_0, the narrow form on")
    t |> equal(crd_rows_mma_floor(true, false), 1024l, "Q8_0, the narrow form off")
    t |> equal(crd_rows_mma_floor(false, true), 2048l, "a superblock format, the narrow form on")
    t |> equal(crd_rows_mma_floor(false, false), 2048l, "a superblock format, the narrow form off")
}

[test(description = "One region's indexer raw keys fit the kernels' 32-bit argument fields under 2^32 halves: ten, twelve and thirty-one layers at a 1M context fit; thirty-two layers at 1M and one layer of 2^25 rows do not")]
def test_cud_qsa_region_fits(t : T?) {
    t |> success(crd_qsa_region_fits(10l, 1048576l, 128l), "ten layers at a 1M context")
    t |> success(crd_qsa_region_fits(12l, 1048576l, 128l), "twelve layers at a 1M context")
    t |> success(crd_qsa_region_fits(31l, 1048576l, 128l), "thirty-one layers at 1M: a layer under 2^32 halves")
    t |> success(!crd_qsa_region_fits(32l, 1048576l, 128l), "thirty-two layers at 1M are 2^32 halves")
    t |> success(!crd_qsa_region_fits(1l, 33554432l, 128l), "one layer of 2^25 rows")
}

[test(description = "The indexer selection over a workgroup every 8,192 score blocks (five launches, `cud_qsa_select_parts_enc`) writes the bit-a-pass stamp's masks word for word and the list kernel's pick lists over them, the masks the CPU picks' and the lists the CPU list's, over a plane of 32,768 blocks in four parts, keep 16, 512 and 2048, its scratch words at a sentinel before the first launch: a row that keeps every seen block, rows that see 512, 8,194, 10,000 and 17,500 blocks - their last part short or empty - a row that sees the whole plane, a row whose bar is zero among eighty-eight zeros (the bar's bin past the rank: the pass search), and a row of five score values over 20,000 blocks, whose bar's bin holds thousands of equal scores across the parts and whose ties are kept in block order; every row keeps the lesser of its seen blocks and keep. Then six rows of a prompt window from position 39,997 - their positions the push's, their masks and lists three rows into their planes - against the bit-a-pass stamp and the window's list kernel, that stamp's masks the CPU picks' at those positions and that kernel's lists the CPU list over them, the rows ahead of them at their sentinel.")]
def test_cud_qsa_select_parts(t0 : T?) {
    t0 |> run("the selection in parts == qsa_select and qsa_list_tok, word for word") <| @(t : T?) {
        let cap = 32768
        let parts = 4l
        if (!(ensure_qsa_select_cls() && ensure_qsa_list_tok_cls())) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        if (!cud_alt(CUD_ALT_QSA_SELECT_PARTS)) {
            t |> skip("DASLLAMA_CUDA_ALT has bit 32 clear (CUD_ALT_QSA_SELECT_PARTS): the driver selects on one workgroup a row, never in parts")
            return
        }
        if (!qsa_select_parts_fits(int64(cap), parts)) {
            t |> skip("the five stamps of the selection in parts did not load on this device ({cuda_last_error()})")
            return
        }
        var s = g_cud.stream
        let words = cap / 32
        let ratio = 4
        var inscope pos <- [39, 2047, 131071, 70003, 399, 40003, 32779, 80003]   // 10, 512, 32767, 17500, 100, 10000, 8194 and 20000 seen blocks
        let rows = length(pos)
        var inscope sc <- hash_fill(rows * cap, 777u, 1000u, 500.0, 1.0)
        for (i in range(rows * cap)) {
            sc[i] = abs(sc[i])   // a score is never negative
        }
        for (b in range(cap)) {
            sc[4 * cap + b] = b % 9 == 0 ? sc[4 * cap + b] : 0.0   // row 4: twelve of its hundred seen blocks score, the bar is zero
            sc[7 * cap + b] = float(b % 5) + 1.0                   // row 7: five values, four thousand blocks each
        }
        var inscope no_regs : array<int>
        var inscope toks <- qsa_tok_rows(pos, no_regs)
        for (keep in fixed_array(16, 512, 2048)) {
            let lw = (keep + 2 + 15) / 16 * 16
            var pa = GkQsaArgs(ratio = uint(ratio), keep = uint(keep), cap = uint(cap), rows = uint(rows), wtok = 1u, lw = uint(lw))
            var bufs = fixed_array(buf_upload(sc, s), buf_upload(toks, s), buf_fill(rows * words, NAN_SENTINEL_BITS, s))
            enc_qsa_select_cls(s, bufs, pa, int64(rows))
            let want_list_dev = buf_fill(rows * lw, NAN_SENTINEL_BITS, s)
            enc_qsa_list_tok_cls(s, fixed_array(bufs[2], want_list_dev, bufs[1]), pa, int64(rows))
            t |> success(cud_sync(), "keep {keep}: the bit-a-pass stamp and the list kernel complete ({cuda_last_error()})")
            var inscope want <- buf_download(bufs[2], rows * words, type<uint>)
            var inscope want_list <- buf_download(want_list_dev, rows * lw, type<uint>)
            var inscope cpu_mask <- qsa_select_ref(sc, pos, keep, cap, ratio)
            check_exact(t, "keep {keep}: the bit-a-pass stamp's masks against the CPU picks'", want, cpu_mask)
            var inscope cpu_list <- qsa_list_ref(want, words, pos, 0, ratio, keep, lw, rows, NAN_SENTINEL_BITS)
            check_exact(t, "keep {keep}: the list kernel's pick lists against the CPU list over the same masks", want_list, cpu_list)
            let dmask = buf_fill(rows * words, NAN_SENTINEL_BITS, s)
            let dlist = buf_fill(rows * lw, NAN_SENTINEL_BITS, s)
            let dscr = buf_fill(rows * int(QSA_SELP_WORDS), NAN_SENTINEL_BITS, s)
            cud_qsa_select_parts_enc(s, fixed_array(bufs[0], bufs[1], dmask, dlist, dscr), pa, int64(rows), parts)
            t |> success(cud_sync(), "keep {keep}: the five launches complete ({cuda_last_error()})")
            var inscope got <- buf_download(dmask, rows * words, type<uint>)
            var inscope got_list <- buf_download(dlist, rows * lw, type<uint>)
            check_exact(t, "keep {keep}: the parts' masks against the bit-a-pass stamp's", got, want)
            check_exact(t, "keep {keep}: the parts' pick lists against the list kernel's over the same masks", got_list, want_list)
            for (r, at in range(rows), pos) {
                let seen = (at + 1) / ratio
                var kept = 0
                for (w in range(words)) {
                    kept += int(popcnt(got[r * words + w]))
                }
                t |> equal(kept, min(seen, keep), "keep {keep}: row {r} of {seen} seen blocks keeps {min(seen, keep)}")
            }
            cuda_mem_free(bufs)
            for (b in [want_list_dev, dmask, dlist, dscr]) {
                cuda_mem_free(b)
            }
        }
        qsa_select_parts_window(t, s, cap, parts)
    }
}

//! the parts selection over a prompt window's rows: six rows from position 39,997 - the rows of a window count from the
//! push's position, their masks and lists sit `row0` rows into their planes - against the bit-a-pass stamp and the window's
//! list kernel over the same push, the bit-a-pass stamp's masks the CPU picks' at those positions and the list kernel's
//! lists the CPU list over them; the mask and list rows ahead of `row0` keep their sentinel
def private qsa_select_parts_window(t : T?; var s : void?; cap : int; parts : int64) {
    if (!ensure_qsa_list_cls()) {
        t |> skip("no CUDA device with NVRTC")
        return
    }
    let words = cap / 32
    let rows = 6
    let row0 = 3
    let keep = 512
    let lw = (keep + 2 + 15) / 16 * 16
    var inscope sc <- hash_fill(rows * cap, 4242u, 1000u, 500.0, 1.0)
    for (i in range(rows * cap)) {
        sc[i] = abs(sc[i])
    }
    for (b in range(cap)) {
        sc[4 * cap + b] = float(b % 5) + 1.0                       // row 4: five values, two thousand blocks each - a row of ties
        sc[5 * cap + b] = b % 9 == 0 ? sc[5 * cap + b] : 0.0       // row 5: a block in nine scores, the rest are zeros
    }
    var inscope no_toks : array<uint>
    no_toks |> push(0u)
    var pa = GkQsaArgs(ratio = 4u, keep = uint(keep), cap = uint(cap), rows = uint(rows), wtok = 0u, pos0 = 39997u, row0 = uint(row0), lw = uint(lw))
    let dsc = buf_upload(sc, s)
    let dtok = buf_upload(no_toks, s)
    var masks, lists : uint64[2]
    for (k in range(2)) {
        masks[k] = buf_fill((row0 + rows) * words, NAN_SENTINEL_BITS, s)
        lists[k] = buf_fill((row0 + rows) * lw, NAN_SENTINEL_BITS, s)
    }
    let dscr = buf_fill(rows * int(QSA_SELP_WORDS), NAN_SENTINEL_BITS, s)
    enc_qsa_select_cls(s, fixed_array(dsc, dtok, masks[0]), pa, int64(rows))
    enc_qsa_list_cls(s, fixed_array(masks[0], lists[0]), pa, int64(rows))
    cud_qsa_select_parts_enc(s, fixed_array(dsc, dtok, masks[1], lists[1], dscr), pa, int64(rows), parts, false)   // the window's form: four launches, the masks alone
    enc_qsa_list_cls(s, fixed_array(masks[1], lists[1]), pa, int64(rows))
    t |> success(cud_sync(), "a window's rows: the launches complete ({cuda_last_error()})")
    var inscope want <- buf_download(masks[0], (row0 + rows) * words, type<uint>)
    var inscope got <- buf_download(masks[1], (row0 + rows) * words, type<uint>)
    var inscope want_list <- buf_download(lists[0], (row0 + rows) * lw, type<uint>)
    var inscope got_list <- buf_download(lists[1], (row0 + rows) * lw, type<uint>)
    var inscope pos <- [for (r in range(rows)); int(pa.pos0) + r]
    var inscope cpu_mask <- [for (_i in range(row0 * words)); NAN_SENTINEL_BITS]
    var inscope cpu_rows <- qsa_select_ref(sc, pos, keep, cap, int(pa.ratio))
    cpu_mask |> push_from(cpu_rows)
    check_exact(t, "a window's rows: the bit-a-pass stamp's masks against the CPU picks' at the push's positions, the rows ahead of row0 at their sentinel", want, cpu_mask)
    var inscope cpu_list <- qsa_list_ref(want, words, rows, row0, int(pa.pos0), int(pa.ratio), keep, lw, row0 + rows, NAN_SENTINEL_BITS)
    check_exact(t, "a window's rows: the window's list kernel's pick lists against the CPU list over the same masks", want_list, cpu_list)
    check_exact(t, "a window's rows: the parts' masks against the bit-a-pass stamp's, the rows ahead of row0 at their sentinel in both", got, want)
    check_exact(t, "a window's rows: the parts' pick lists against the window's list kernel's", got_list, want_list)
    var kept = 0
    for (w in range(words)) {
        kept += int(popcnt(got[row0 * words + w]))
    }
    t |> equal(kept, keep, "a window's first row sees 9,999 blocks and keeps {keep}")
    t |> equal(got[0], NAN_SENTINEL_BITS, "the mask rows ahead of row0 keep their sentinel")
    for (b in [dsc, dtok, masks[0], masks[1], lists[0], lists[1], dscr]) {
        cuda_mem_free(b)
    }
}

[test(description = "The indexer selection's bit-a-pass stamp writes the CPU picks' masks and the list kernel the CPU list over them; the two-bits-a-pass stamp, the histogram stamp and the 1,024-thread stamp each write the bit-a-pass stamp's masks word for word, the 1,024-thread stamp the list kernel's pick lists beside them, over a plane of 16,384 blocks, keep 16 and 512: rows that keep every seen block, rows cut at a bar among a thousand score values (ties at the bar), a row whose bar is zero - eighty-eight zeros in the bar's bin, past the histogram's rank, so the pass search - and a row that sees the whole plane; every row keeps the lesser of its seen blocks and keep.")]
def test_cud_qsa_select_stamps(t0 : T?) {
    t0 |> run("qsa_select_pairs, qsa_select_hist and qsa_select_wide == qsa_select, mask word for mask word") <| @(t : T?) {
        if (!(ensure_qsa_select_cls() && ensure_qsa_select_pairs_cls() && ensure_qsa_select_hist_cls() && ensure_qsa_select_wide_cls() && ensure_qsa_list_tok_cls())) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        var s = g_cud.stream
        let cap = 16384
        let words = cap / 32
        let ratio = 4
        var inscope pos <- [39, 2047, 12003, 8003, 399, 65531]   // 10, 512, 3001, 2001, 100 and 16383 seen blocks
        let rows = length(pos)
        var inscope sc <- hash_fill(rows * cap, 777u, 1000u, 500.0, 1.0)
        for (i in range(rows * cap)) {
            sc[i] = abs(sc[i])   // a score is never negative
        }
        for (b in range(cap)) {
            sc[4 * cap + b] = b % 9 == 0 ? sc[4 * cap + b] : 0.0   // row 4: twelve of its hundred seen blocks score, the bar is zero
        }
        let zeros = length([for (b in range(100)); b; where sc[4 * cap + b] == 0.0])
        t |> equal(zeros, 88, "row 4: eighty-eight of its hundred seen blocks score zero")
        var inscope no_regs : array<int>
        var inscope toks <- qsa_tok_rows(pos, no_regs)
        for (keep in fixed_array(16, 512)) {
            let lw = (keep + 2 + 15) / 16 * 16
            var pa = GkQsaArgs(ratio = uint(ratio), keep = uint(keep), cap = uint(cap), rows = uint(rows), wtok = 1u, lw = uint(lw))
            var bufs = fixed_array(buf_upload(sc, s), buf_upload(toks, s), buf_fill(rows * words, NAN_SENTINEL_BITS, s))
            enc_qsa_select_cls(s, bufs, pa, int64(rows))
            t |> success(cud_sync(), "qsa_select keep {keep}: the launch completes ({cuda_last_error()})")
            var inscope want <- buf_download(bufs[2], rows * words, type<uint>)
            var dlist = buf_fill(rows * lw, NAN_SENTINEL_BITS, s)
            enc_qsa_list_tok_cls(s, fixed_array(bufs[2], dlist, bufs[1]), pa, int64(rows))
            t |> success(cud_sync(), "qsa_list_tok keep {keep}: the launch completes ({cuda_last_error()})")
            var inscope want_list <- buf_download(dlist, rows * lw, type<uint>)
            var inscope cpu_mask <- qsa_select_ref(sc, pos, keep, cap, ratio)
            check_exact(t, "qsa_select keep {keep}: the masks against the CPU picks'", want, cpu_mask)
            var inscope cpu_list <- qsa_list_ref(want, words, pos, 0, ratio, keep, lw, rows, NAN_SENTINEL_BITS)
            check_exact(t, "qsa_list_tok keep {keep}: the pick lists against the CPU list over the same masks", want_list, cpu_list)
            for (name in fixed_array("qsa_select_pairs", "qsa_select_hist", "qsa_select_wide")) {
                cuda_mem_free(bufs[2])
                bufs[2] = buf_fill(rows * words, NAN_SENTINEL_BITS, s)
                if (name == "qsa_select_hist") {
                    enc_qsa_select_hist_cls(s, bufs, pa, int64(rows))
                } elif (name == "qsa_select_wide") {
                    cuda_mem_free(dlist)
                    dlist = buf_fill(rows * lw, NAN_SENTINEL_BITS, s)
                    enc_qsa_select_wide_cls(s, fixed_array(bufs[0], bufs[1], bufs[2], dlist), pa, int64(rows))
                } else {
                    enc_qsa_select_pairs_cls(s, bufs, pa, int64(rows))
                }
                t |> success(cud_sync(), "{name} keep {keep}: the launch completes ({cuda_last_error()})")
                var inscope got <- buf_download(bufs[2], rows * words, type<uint>)
                check_exact(t, "{name} keep {keep}: the masks against the bit-a-pass stamp's", got, want)
                if (name == "qsa_select_wide") {
                    var inscope got_list <- buf_download(dlist, rows * lw, type<uint>)
                    check_exact(t, "qsa_select_wide keep {keep}: the pick lists against the list kernel's over the same masks", got_list, want_list)
                }
                for (r, p in range(rows), pos) {
                    let seen = (p + 1) / ratio
                    var kept = 0
                    for (w in range(words)) {
                        kept += int(popcnt(got[r * words + w]))
                    }
                    t |> equal(kept, min(seen, keep), "{name} keep {keep}: row {r} of {seen} seen blocks keeps {min(seen, keep)}")
                }
            }
            cuda_mem_free(bufs)
            cuda_mem_free(dlist)
        }
    }
}

//! `n` FP8 E4M3 codes off a hash, magnitudes from 2^-3 to under 2^4 (a normed key's range, no nan code), their values into `vals`
def private fp8_key_codes(n : int; var vals : array<float>) : array<uint8> {
    var codes : array<uint8>
    codes |> resize(n)
    vals |> resize(n)
    for (i in range(n)) {
        let h = (uint(i) * 2654435761u) >> 13u
        let c = (0x20u + (h % 0x38u)) | ((h >> 9u) & 1u) << 7u
        codes[i] = uint8(c)
        vals[i] = f8_e4m3_f32(c)
    }
    return <- codes
}

//! the f16 product's bar a seen block, row after row: its heads' sum of |q k| by the halves' rounding (a head element moves
//! by 2^-11 of itself at most), under the score's scale; row `r`'s keys' values from element `poff[r]` of `vals`
def private qsa_score_mma_bars(yh, vals : array<float>; pos, poff : array<int>; pa : GkQsaArgs) : array<float> {
    let hs = int(pa.hs)
    var bars : array<float>
    bars |> reserve(qsa_seen_blocks(pos, int(pa.ratio)))
    for (r, p in count(), pos) {
        for (b in range((p + 1) / int(pa.ratio))) {
            var abs_qk_sum = 0.0
            for (e in range(int(pa.nh) * hs)) {
                abs_qk_sum += abs(yh[r * int(pa.prow) + hs + e] * vals[poff[r] + b * hs + e % hs])
            }
            bars |> push((abs_qk_sum * 0.00049 + 0.0001) * pa.wscale)
        }
    }
    return <- bars
}

//! the f16 product's score plane `plane` against the CPU score (`qsa_scores_cpu` over the keys' values `vals`, each exact in
//! a half) at the blocks each row sees, a bar a block (`qsa_score_mma_bars`: the product rounds the query heads to halves,
//! the CPU score does not)
def private qsa_score_mma_cpu_held(t : T?; tag : string; plane : array<uint>; yh, vals : array<float>; pos, poff : array<int>; pa : GkQsaArgs) {
    var inscope halves <- cvt_f32_to_f16_sat_array(vals)
    var inscope seen <- qsa_scores_seen(plane, pos, pa)
    var inscope prod <- [for (w in seen); uint_bits_to_float(w)]
    var inscope cpu <- qsa_scores_cpu(yh, halves, pos, poff, pa)
    var inscope bars <- qsa_score_mma_bars(yh, vals, pos, poff, pa)
    check(t, "{tag}: the seen blocks' scores against the CPU score, a bar a block", prod, cpu,
        Bar(kind = BarKind.per_element, poison_of_max = true, poison_abs = 0.5), FLAT_SHAPE, bars)
}

//! what the stamps leave where no score belongs: the product's plane `prod` unwritten past a row's seen blocks, and the
//! short launch's plane `near` holding the whole launch's score (`want`) at a seen block within `reach` and nothing else
def private qsa_score_unseen_cells(t : T?; prod, near, want : array<uint>; pos : array<int>; pa : GkQsaArgs; reach : int) {
    let cap = int(pa.cap)
    let unwritten = float_bits_to_uint(Y_SENTINEL)
    var stray = 0
    var noff = 0
    var first_off = -1
    for (r, p in count(), pos) {
        let seen = (p + 1) / int(pa.ratio)
        for (b in range(cap)) {
            let i = r * cap + b
            stray += (b >= seen && prod[i] != unwritten) ? 1 : 0
            if (near[i] != (b < min(seen, reach) ? want[i] : unwritten)) {
                first_off = noff == 0 ? i : first_off
                noff++
            }
        }
    }
    t |> equal(stray, 0, "qsa_score_mma: {stray} blocks no row sees were written")
    t |> equal(noff, 0, "qsa_score_heads_f8, a launch of {reach} blocks a row: {noff} slots differ, the first at {first_off} - a seen block in reach scores as the whole launch's, every other slot stays unwritten")
}

[test(description = "The token step's scores over FP8 pooled keys, four query heads of 128 over rows of their own regions past a plane base, a plane of 2048 blocks, rows that see 10, 512 and every block. The halves stamp over halves holding the bytes' values sits at the CPU score, and the scalar stamp over the bytes (`qsa_score_heads_f8_cls`) equals it bit for bit; a launch of the blocks a context reaches scores those blocks alike and writes no other. The f16 product's (`qsa_score_mma_cls`) sits within its heads' rounding to halves of the scalar stamp's - a head element moves by 2^-11 of itself at most - and writes no block a row does not see. The scalar stamp and the product again with their rows' regions past 2^32 bytes of the pooled keys write their near launches' score planes word for word.")]
def test_cud_qsa_score_f8(t0 : T?) {
    t0 |> run("qsa_score_heads_f8 over bytes == qsa_score_heads over the bytes' values as halves == the CPU score") <| @(t : T?) {
        if (!(ensure_qsa_score_heads_cls() && ensure_qsa_score_heads_f8_cls())) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        var s = g_cud.stream
        let hs = 128
        let nh = 4
        let cap = 2048
        let ratio = 4
        let prow = hs + nh * hs
        let region = cap * hs
        var inscope pos <- [39, 2047, 8191]   // 10, 512 and 2048 seen blocks
        let rows = length(pos)
        var inscope regs <- [for (r in range(rows)); rows - 1 - r]
        var inscope poff <- [for (r in range(rows)); region * (rows - r)]
        var inscope toks <- qsa_tok_rows(pos, regs)
        var inscope vals : array<float>
        var inscope codes <- fp8_key_codes((rows + 1) * region, vals)
        var inscope halves <- cvt_f32_to_f16_sat_array(vals)
        var inscope yh <- hash_fill(rows * prow, 57u, 1000u, 500.0, 1.0)
        var pa = GkQsaArgs(hs = uint(hs), nh = uint(nh), prow = uint(prow), ratio = uint(ratio), cap = uint(cap), rows = uint(rows), wtok = 1u,
            treg = 1u, mir_units = 1u, pstride = uint(region), pbase = uint(region), wscale = 1.0 / sqrt(float(hs)))
        let wgs = int64((rows * cap * int(QSA_SCORE_HEAD_LANES) + 255) / 256)
        var bufs = fixed_array(buf_upload(yh, s), buf_upload(toks, s), buf_upload(halves, s), buf_fill(rows * cap, Y_SENTINEL, s))
        enc_qsa_score_heads_cls(s, bufs, pa, wgs)
        t |> success(cud_sync(), "qsa_score_heads over halves: the launch completes ({cuda_last_error()})")
        var inscope want <- buf_download(bufs[3], rows * cap, type<uint>)
        cuda_mem_free(bufs[2])
        cuda_mem_free(bufs[3])
        bufs[2] = buf_upload(codes, s)
        bufs[3] = buf_fill(rows * cap, Y_SENTINEL, s)
        enc_qsa_score_heads_f8_cls(s, bufs, pa, wgs)
        t |> success(cud_sync(), "qsa_score_heads_f8 over bytes: the launch completes ({cuda_last_error()})")
        var inscope got <- buf_download(bufs[3], rows * cap, type<uint>)
        check_exact(t, "qsa_score_heads_f8: the score plane against the halves stamp's over the same values", got, want)
        qsa_score_far(t, "qsa_score_heads_f8", QsaScoreStamp.heads_f8, bufs, toks, pa, 1, got)
        var inscope want_seen <- qsa_scores_seen(want, pos, pa)
        var inscope scalar <- [for (w in want_seen); uint_bits_to_float(w)]
        var inscope cpu <- qsa_scores_cpu(yh, halves, pos, poff, pa)
        check_rows(t, "qsa_score_heads over halves: the seen blocks' scores against the CPU score", scalar, cpu, BAR_APPROX_CTRL, FLAT_ROWS)
        cuda_mem_free(bufs[3])
        bufs[3] = buf_fill(rows * cap, Y_SENTINEL, s)
        let reach = 512   // a launch of eight workgroups a row: the blocks a context of 2,048 positions reaches
        enc_qsa_score_heads_f8_cls(s, bufs, pa, int64(rows * reach / 64))
        t |> success(cud_sync(), "qsa_score_heads_f8 over a context's blocks: the launch completes ({cuda_last_error()})")
        var inscope near <- buf_download(bufs[3], rows * cap, type<uint>)
        cuda_mem_free(bufs[3])
        bufs[3] = buf_fill(rows * cap, Y_SENTINEL, s)
        t |> success(ensure_qsa_score_mma_cls(), "qsa_score_mma loads ({cuda_last_error()})")
        enc_qsa_score_mma_cls(s, bufs, pa, int64(rows * cap / int(QSA_SCORE_MMA_KEYS)))
        t |> success(cud_sync(), "qsa_score_mma: the launch completes ({cuda_last_error()})")
        var inscope prod_words <- buf_download(bufs[3], rows * cap, type<uint>)
        qsa_score_far(t, "qsa_score_mma", QsaScoreStamp.mma, bufs, toks, pa, 1, prod_words)
        cuda_mem_free(bufs)
        var inscope prod_seen <- qsa_scores_seen(prod_words, pos, pa)
        var inscope prod <- [for (w in prod_seen); uint_bits_to_float(w)]
        var inscope bars <- qsa_score_mma_bars(yh, vals, pos, poff, pa)
        check(t, "qsa_score_mma: the seen blocks' scores against the scalar stamp's, a bar a block", prod, scalar,
            Bar(kind = BarKind.per_element, poison_of_max = true, poison_abs = 0.5), FLAT_SHAPE, bars)
        let own = length([for (g, w in prod_seen, want_seen); g; where g != w])
        t |> success(own > 0, "qsa_score_mma: the product's sums are its own, not the scalar stamp's bits ({own} of {length(prod_seen)} differ)")
        qsa_score_unseen_cells(t, prod_words, near, want, pos, pa, reach)
        var distinct : table<uint>
        for (b in range(512)) {
            distinct |> insert(got[cap + b])
        }
        t |> success(length(distinct) > 400, "qsa_score_heads_f8: a row's blocks score apart ({length(distinct)} values in 512)")
        delete distinct
    }
}

[test(description = "A chunk of a prompt window's rows scored with the keys read once (qsa_score_rows), their query heads laid in fragment order first (qsa_query_frag): eleven rows from position 4,093 - rows that see 1,023, 1,024 and 1,025 blocks of a capacity of 2,048, the last fragment of rows short - over FP8 keys in a plane past its base, with four, two and eight query heads of 128. A seen block's score is the token step's product stamp's (qsa_score_mma) over the same rows, bit for bit, and that stamp's scores sit within its heads' rounding to halves of the CPU score at each head count; a block a row does not see holds -1 over the whole capacity.")]
def test_cud_qsa_score_rows(t0 : T?) {
    t0 |> run("qsa_score_rows == qsa_score_mma a seen block, -1 an unseen one") <| @(t : T?) {
        if (!(ensure_qsa_score_rows_cls() && ensure_qsa_query_frag_cls() && ensure_qsa_score_mma_cls())) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        var s = g_cud.stream
        let hs = 128
        let cap = 2048
        let ratio = 4
        let rows = 11
        let pos0 = 4093
        var inscope pos <- [for (r in range(rows)); pos0 + r]
        var inscope regs <- [for (_r in range(rows)); 0]
        var inscope toks <- qsa_tok_rows(pos, regs)
        var inscope vals : array<float>
        var inscope codes <- fp8_key_codes(2 * cap * hs, vals)
        var inscope poff <- [for (_r in range(rows)); cap * hs]
        for (nh in fixed_array(4, 2, 8)) {
            let prow = hs + nh * hs
            var inscope yh <- hash_fill(rows * prow, uint(57 + nh), 1000u, 500.0, 1.0)
            var inscope heads : array<float>
            heads |> reserve(rows * nh * hs)
            for (r in range(rows)) {
                for (e in range(nh * hs)) {
                    heads |> push(yh[r * prow + hs + e])
                }
            }
            var inscope q16 <- cvt_f32_to_f16_sat_array(heads)
            var pa = GkQsaArgs(hs = uint(hs), nh = uint(nh), prow = uint(prow), ratio = uint(ratio), cap = uint(cap), rows = uint(rows), wtok = 0u,
                pos0 = uint(pos0), treg = 0u, mir_units = 1u, pstride = uint(cap * hs), pbase = uint(cap * hs), wscale = 1.0 / sqrt(float(hs)))
            var bufs = fixed_array(buf_upload(yh, s), buf_upload(toks, s), buf_upload(codes, s), buf_fill(rows * cap, Y_SENTINEL, s))
            enc_qsa_score_mma_cls(s, bufs, pa, int64(rows * cap / int(QSA_SCORE_MMA_KEYS)))
            t |> success(cud_sync(), "{nh} heads, qsa_score_mma: the launch completes ({cuda_last_error()})")
            var inscope want <- buf_download(bufs[3], rows * cap, type<uint>)
            qsa_score_mma_cpu_held(t, "{nh} heads, qsa_score_mma over the window's rows", want, yh, vals, pos, poff, pa)
            let dq = buf_upload(q16, s)
            let frags = (rows * nh + 15) / 16   // the last fragment of rows is short: its rows past the eleventh lay zeros
            let dqf = buf_fill(frags * int(QSA_FRAG_BYTES) / 4, Y_SENTINEL, s)
            enc_qsa_query_frag_cls(s, fixed_array(dq, dqf), pa, int64(frags))
            let dscore = buf_fill(rows * cap, Y_SENTINEL, s)
            enc_qsa_score_rows_cls(s, fixed_array(dqf, bufs[2], dscore), pa, qsa_score_rows_wgs(int64(cap), int64(rows), int64(nh)))   // the rows in slices: a fragment of rows a slice at this capacity
            t |> success(cud_sync(), "{nh} heads, qsa_score_rows: the launch completes ({cuda_last_error()})")
            var inscope got <- buf_download(dscore, rows * cap, type<uint>)
            let under = float_bits_to_uint(-1.0)
            var seen_off = 0
            var unseen_off = 0
            var first_off = -1
            var distinct : table<uint>
            for (r, p in count(), pos) {
                let seen = (p + 1) / ratio
                for (b in range(cap)) {
                    let i = r * cap + b
                    let off = b < seen ? got[i] != want[i] : got[i] != under
                    if (off) {
                        first_off = first_off < 0 ? i : first_off
                        seen_off += b < seen ? 1 : 0
                        unseen_off += b < seen ? 0 : 1
                    }
                    if (b < seen) {
                        distinct |> insert(got[i])
                    }
                }
            }
            t |> equal(seen_off, 0, "{nh} heads: {seen_off} seen blocks score apart from the product stamp's, the first slot {first_off}")
            t |> equal(unseen_off, 0, "{nh} heads: {unseen_off} blocks a row does not see hold something else than -1, the first slot {first_off}")
            t |> success(length(distinct) > rows * 500, "{nh} heads: the rows' blocks score apart ({length(distinct)} values in {rows} rows of 1,024)")
            delete distinct
            cuda_mem_free(bufs)
            cuda_mem_free(dq)
            cuda_mem_free(dqf)
            cuda_mem_free(dscore)
        }
    }
}

//! the halves pool stamp's keys of the pool cell's completed blocks (`base`, a block `key.hs` halves) against the CPU pool over
//! the raw keys `raw16`
def private qsa_pool_cpu_cells(t : T?; base, raw16 : array<uint16>; gains, freq : array<float>; key : QsaKeyShape) {
    var inscope pooled, pooled_cpu : array<float>
    for (b in fixed_array(0, 1, 7, 15)) {
        pooled |> push_from([for (e in range(key.hs)); f16_to_f32(uint(base[b * key.hs + e]))])
        pooled_cpu |> push_from(qsa_pool_ref(raw16, 0, b, gains, 0, freq, b * key.ratio, key))
    }
    check_rows(t, "qsa_pool: the completed blocks' keys against the CPU pool", pooled, pooled_cpu, BAR_APPROX_CTRL, key.hs)
}

//! The two pool stamps again as far twins: the rows in a region past 2^32 elements of the raw and the pooled keys
//! (`far_bind`), each stamp's pooled planes its near launch's - `base` the halves stamp's, `h8` and `b8` the FP8 stamp's
def private qsa_pool_far(t : T?; bufs16 : uint64[5]; toks : array<uint>; pa : GkQsaArgs; npos : int; base, h8 : array<uint16>; b8 : array<uint8>) {
    var s = g_cud.stream
    let hs = int(pa.hs)
    let blocks = npos / int(pa.ratio)
    var fa = pa
    fa.treg = 1u
    fa.rstride = uint(npos * hs)
    fa.pstride = uint(blocks * hs)
    let regions = far_regions_of(fa.pstride)
    var inscope moved <- far_tok_rows(toks, regions)
    let dtok = buf_upload(moved, s)
    let nan16 = 0x7E00u
    let raw = far_bind(bufs16[0], regions, fa.rstride, 2)
    let p16 = buf_fill(blocks * hs / 2, nan16 | (nan16 << 16u), s)
    enc_qsa_pool_cls(s, fixed_array(raw, dtok, bufs16[2], bufs16[3], far_bind(p16, regions, fa.pstride, 2)), fa, int64(pa.rows))
    t |> success(cud_sync(), "qsa_pool, a region past 2^32 elements: the launch completes ({cuda_last_error()})")
    var inscope far_base <- buf_download(p16, blocks * hs, type<uint16>)
    check_exact(t, "qsa_pool, a region past 2^32 elements of the raw and the pooled keys: the pooled halves against the near launch's", far_base, base)
    cuda_mem_free(p16)
    let q16 = buf_fill(blocks * hs / 2, nan16 | (nan16 << 16u), s)
    let q8 = buf_fill(blocks * hs / 4, 0x7F7F7F7Fu, s)
    enc_qsa_pool_f8_cls(s, fixed_array(raw, dtok, bufs16[2], bufs16[3], far_bind(q16, regions, fa.pstride, 2), far_bind(q8, regions, fa.pstride, 1)), fa, int64(pa.rows))
    t |> success(cud_sync(), "qsa_pool_f8, a region past 2^32 elements: the launch completes ({cuda_last_error()})")
    var inscope far_h8 <- buf_download(q16, blocks * hs, type<uint16>)
    var inscope far_b8 <- buf_download(q8, blocks * hs, type<uint8>)
    check_exact(t, "qsa_pool_f8, a region past 2^32 elements: the pooled halves against the near launch's", far_h8, h8)
    check_exact(t, "qsa_pool_f8, a region past 2^32 elements: the pooled bytes against the near launch's", far_b8, b8)
    cuda_mem_free(q16)
    cuda_mem_free(q8)
    cuda_mem_free(dtok)
}

[test(description = "The indexer's halves pool stamp (`qsa_pool_cls`) writes the CPU pool's keys, and its FP8 stamp (`qsa_pool_f8_cls`) writes a byte and a half an element that name one value, within an E4M3 step of the halves stamp's key, for rows that complete a block; a row that completes none writes nothing. Both stamps again with the rows in a region past 2^32 elements of the raw and the pooled keys write their near launches' planes bit for bit.")]
def test_cud_qsa_pool_f8(t0 : T?) {
    t0 |> run("qsa_pool_f8: a byte and a half an element name one value, an E4M3 step from the halves stamp's key") <| @(t : T?) {
        if (!(ensure_qsa_pool_cls() && ensure_qsa_pool_f8_cls())) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        var s = g_cud.stream
        let hs = 128
        let ratio = 4
        let npos = 64
        let blocks = npos / ratio
        var inscope pos <- [3, 7, 9, 31, 63]   // rows 0, 1, 3 and 4 complete blocks 0, 1, 7 and 15; row 2 completes none
        let rows = length(pos)
        var inscope toks : array<uint>
        toks |> resize(rows * int(QSA_TOK_WORDS))
        for (r, p in range(rows), pos) {
            toks[r * int(QSA_TOK_WORDS)] = uint(p)
        }
        var inscope rawf <- hash_fill(npos * hs, 91u, 1000u, 500.0, 1.0)
        var inscope raw16 <- cvt_f32_to_f16_sat_array(rawf)
        var inscope gains <- hash_fill(2 * hs, 17u, 1000u, 2000.0, 1.25)
        var inscope freq : array<float>
        freq |> resize(hs / 2)
        for (j in range(hs / 2)) {
            freq[j] = 1.0 / pow(10000.0, float(j) / float(hs / 2))
        }
        var pa = GkQsaArgs(hs = uint(hs), ratio = uint(ratio), rows = uint(rows), wtok = 1u, mir_units = 1u, half = uint(hs / 2), eps = 0.000001, mscale = 1.0)
        let unwritten_nan16 = 0x7E00u
        var bufs16 = fixed_array(buf_upload(raw16, s), buf_upload(toks, s), buf_upload(gains, s), buf_upload(freq, s), buf_fill(blocks * hs / 2, unwritten_nan16 | (unwritten_nan16 << 16u), s))
        enc_qsa_pool_cls(s, bufs16, pa, int64(rows))
        t |> success(cud_sync(), "qsa_pool: the launch completes ({cuda_last_error()})")
        var inscope base <- buf_download(bufs16[4], blocks * hs, type<uint16>)
        qsa_pool_cpu_cells(t, base, raw16, gains, freq, QsaKeyShape(hs = hs, ratio = ratio, half = hs / 2, eps = pa.eps, mscale = pa.mscale))
        let p16 = buf_fill(blocks * hs / 2, unwritten_nan16 | (unwritten_nan16 << 16u), s)
        let p8 = buf_fill(blocks * hs / 4, 0x7F7F7F7Fu, s)
        enc_qsa_pool_f8_cls(s, fixed_array(bufs16[0], bufs16[1], bufs16[2], bufs16[3], p16, p8), pa, int64(rows))
        t |> success(cud_sync(), "qsa_pool_f8: the launch completes ({cuda_last_error()})")
        var inscope h8 <- buf_download(p16, blocks * hs, type<uint16>)
        var inscope b8 <- buf_download(p8, blocks * hs, type<uint8>)
        qsa_pool_far(t, bufs16, toks, pa, npos, base, h8, b8)
        cuda_mem_free(bufs16)
        cuda_mem_free(p16)
        cuda_mem_free(p8)
        var named = 0
        var apart = 0
        var far = 0
        var stray = 0
        var moved = 0
        var held = 0
        for (b in range(blocks)) {
            let done = b == 0 || b == 1 || b == 7 || b == 15
            for (e in range(hs)) {
                let i = b * hs + e
                if (!done) {
                    stray += (uint(h8[i]) != unwritten_nan16 || uint(b8[i]) != 0x7Fu || uint(base[i]) != unwritten_nan16) ? 1 : 0
                    continue
                }
                let v8 = f8_e4m3_f32(uint(b8[i]))
                let vh = f16_to_f32(uint(h8[i]))
                let vb = f16_to_f32(uint(base[i]))
                let near = abs(vh - vb) <= abs(vb) * 0.0626 + 0.001   // half an E4M3 step: a sixteenth of the value, or half the subnormal step; false on a NaN
                named += vh == v8 ? 1 : 0
                apart += (near && vh != vb) ? 1 : 0
                far += near ? 0 : 1
                held += abs(vh * 1.25 + (vh < 0.0 ? -0.01 : 0.01) - vb) <= abs(vb) * 0.0626 + 0.001 ? 1 : 0
                moved += abs(vb) > 0.0 ? 1 : 0
            }
        }
        t |> equal(named, 4 * hs, "qsa_pool_f8: every element of a completed block holds its byte's value as a half")
        t |> equal(far, 0, "qsa_pool_f8: {far} elements sit past half an E4M3 step from the halves stamp's key")
        t |> equal(held, 0, "control: a key a quarter off its value lands past half an E4M3 step ({held} of {4 * hs} held)")
        t |> success(apart > hs, "qsa_pool_f8: the keys land on the E4M3 grid, off the halves' ({apart} of {4 * hs} differ)")
        t |> success(moved > 3 * hs, "the halves stamp's keys are not zero ({moved} of {4 * hs})")
        t |> equal(stray, 0, "a block no row completed stays unwritten in both stamps' planes")
    }
}

//! how the shared expert's row enters the routed scatter cell's sum
enum private HcSharedRow {
    gated    //! at the sigmoid of its gate logit
    unit     //! at one
    absent
}

//! the routed scatter's CPU form over `rows` rows: each row's `k` slots summed under their weights (`combine_row_oracle`, the
//! slots' entries `ramp`), then the scatter (`hc_comb_ref`) - under `moe` of that sum plus the shared row at its gate logit's
//! sigmoid (`gated`, the row's last logit) or at one (`sh`), else of the block row alone
def private hc_comb_slots_cpu(res0, outr, inj, sw, down, logits : array<float>; ramp : array<uint>; dim, hc, k, rows, lstride : int; moe, sh, gated : bool) : array<float> {
    var inscope zero <- [for (_ in range(rows * dim)); 0.0]
    var inscope routed <- combine_row_oracle(zero, sw, down, ramp, dim, k, 0, 0, rows * k)
    var cpu : array<float>
    cpu |> reserve(rows * hc * dim)
    for (r in range(rows)) {
        let g = gated ? sigmoid_f32(logits[r * lstride + lstride - 1]) : 1.0
        cpu |> push_from(hc_comb_ref(res0, outr, inj, routed, r * hc * dim, r * dim, r * hc, r * dim, dim, hc, moe, sh, g))
    }
    return <- cpu
}

[test(description = "A device routed layer's scatter with the routed combine inside it (`hc_comb_slots_cls`) leaves the streams as the routed combine (`combine_wide_cls`) then the scatter (`hc_comb_cls`) leave them, bit for bit, and those two leave them at the CPU routed sum and scatter: four streams of 512, eight slots a row at sixteen rows and three and six slots at five, the shared expert's row at its gate, at unit weight, and absent. With no slots it leaves them as the plain scatter of a block output row does.")]
def test_cud_hc_comb_slots(t0 : T?) {
    t0 |> run("hc_comb_slots == combine_wide then hc_comb, the streams' bits") <| @(t : T?) {
        if (!(ensure_combine_wide_cls() && ensure_hc_comb_cls() && ensure_hc_comb_slots_cls())) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        var s = g_cud.stream
        let dim = 512
        let hc = 4
        let lstride = 257   // the router's logits a row: the experts', then the shared expert's gate logit
        for (rows, k in fixed_array(16, 3, 5), fixed_array(8, 8, 6)) {
            var inscope res0 <- hash_fill(rows * hc * dim, 11u, 1000u, 500.0, 1.0)
            var inscope outr <- hash_fill(rows * dim, 23u, 1000u, 500.0, 1.0)
            var inscope inj <- hash_fill(rows * hc, 37u, 1000u, 500.0, 2.0)
            var inscope sw <- hash_fill(rows * k, 41u, 1000u, 500.0, 0.25)
            var inscope down <- hash_fill(rows * k * dim, 53u, 1000u, 500.0, 1.0)
            var inscope logits <- hash_fill(rows * lstride, 67u, 1000u, 500.0, 3.0)
            var inscope ramp <- [for (i in range(rows * k)); uint(i)]
            let dout = buf_upload(outr, s)
            let dinj = buf_upload(inj, s)
            let dw = buf_upload(sw, s)
            let ddown = buf_upload(down, s)
            let dlog = buf_upload(logits, s)
            let dramp = buf_upload(ramp, s)
            for (arm in fixed_array(HcSharedRow.gated, HcSharedRow.unit, HcSharedRow.absent)) {
                let sh_on = arm != HcSharedRow.absent ? 1u : 0u
                let gated = arm == HcSharedRow.gated ? 1u : 0u
                let dacc = buf_fill(rows * dim, Y_SENTINEL, s)
                let dres_two = buf_upload(res0, s)
                var pcc = GkMoeCombArgs(n = uint(dim), k = uint(k), r0 = 0u, r1 = uint(rows * k))
                enc_combine_wide_cls(s, fixed_array(dacc, dramp, dw, ddown), pcc, int64(rows))
                var pch = GkHcCombArgs(dim = uint(dim), hc = uint(hc), moe_on = 1u, sh_on = sh_on, gated = gated, rows = uint(rows), row0 = 0u, lstride = uint(lstride))
                enc_hc_comb_cls(s, fixed_array(dres_two, dout, dinj, dacc, dlog), pch, int64((rows * hc * dim + 255) / 256))
                t |> success(cud_sync(), "combine_wide then hc_comb, {rows} rows, arm {arm}: the launches complete ({cuda_last_error()})")
                var inscope want <- buf_download(dres_two, rows * hc * dim, type<uint>)
                var inscope two <- [for (w in want); uint_bits_to_float(w)]
                var inscope cpu <- hc_comb_slots_cpu(res0, outr, inj, sw, down, logits, ramp, dim, hc, k, rows, lstride, true, sh_on != 0u, gated != 0u)
                check_rows(t, "combine_wide then hc_comb, {rows} rows, arm {arm}: the streams against the CPU routed sum and scatter", two, cpu, BAR_APPROX_CTRL, hc * dim)
                let dres_one = buf_upload(res0, s)
                var pcs = HcCombSlotsArgs(dim = uint(dim), hc = uint(hc), k = uint(k), rows = uint(rows), sh_on = sh_on, gated = gated, lstride = uint(lstride))
                enc_hc_comb_slots_cls(s, fixed_array(dres_one, dout, dinj, dw, ddown, dlog), pcs, int64((rows * dim + 255) / 256))
                t |> success(cud_sync(), "hc_comb_slots, {rows} rows, arm {arm}: the launch completes ({cuda_last_error()})")
                var inscope got <- buf_download(dres_one, rows * hc * dim, type<uint>)
                check_exact(t, "hc_comb_slots, {rows} rows, arm {arm}: the streams against the two launches'", got, want)
                let moved = length([for (i in range(rows * hc * dim)); i; where got[i] != float_bits_to_uint(res0[i])])
                t |> success(moved > rows * hc * dim / 2, "hc_comb_slots, {rows} rows, arm {arm}: the scatter moves the streams ({moved} elements)")
                for (b in fixed_array(dacc, dres_two, dres_one)) {
                    cuda_mem_free(b)
                }
            }
            let dres_plain = buf_upload(res0, s)   // no slots: the plain scatter of the block output row
            var pcp = GkHcCombArgs(dim = uint(dim), hc = uint(hc), rows = uint(rows), row0 = 0u)
            enc_hc_comb_cls(s, fixed_array(dres_plain, dout, dinj, dlog, dlog), pcp, int64((rows * hc * dim + 255) / 256))
            let dres_none = buf_upload(res0, s)
            var pcn = HcCombSlotsArgs(dim = uint(dim), hc = uint(hc), k = 0u, rows = uint(rows))
            enc_hc_comb_slots_cls(s, fixed_array(dres_none, dout, dinj, dw, ddown, dlog), pcn, int64((rows * dim + 255) / 256))
            t |> success(cud_sync(), "the plain scatter and hc_comb_slots with no slots, {rows} rows: the launches complete ({cuda_last_error()})")
            var inscope want_plain <- buf_download(dres_plain, rows * hc * dim, type<uint>)
            var inscope got_plain <- buf_download(dres_none, rows * hc * dim, type<uint>)
            var inscope plain <- [for (w in want_plain); uint_bits_to_float(w)]
            var inscope plain_cpu <- hc_comb_slots_cpu(res0, outr, inj, sw, down, logits, ramp, dim, hc, k, rows, lstride, false, false, false)
            check_rows(t, "hc_comb with no slots, {rows} rows: the streams against the CPU scatter of the block row", plain, plain_cpu, BAR_APPROX_CTRL, hc * dim)
            check_exact(t, "hc_comb_slots with no slots, {rows} rows: the streams against the plain scatter's", got_plain, want_plain)
            for (b in fixed_array(dout, dinj, dw, ddown, dlog, dramp, dres_plain, dres_none)) {
                cuda_mem_free(b)
            }
        }
    }
}

//! the three kernels' planes of the prep cell against their CPU forms: the projected rows (`planes[0]`) at the CPU queries, and
//! the block a row completes, in its region of the pooled halves (`planes[2]`), at the CPU pool over the stored raw keys
//! (`planes[1]`); and the one launch's raw keys (`planes[5]`) at the store's CPU form - a row's key, the first `hs` of its
//! projection, as halves at its position of its region
def private qsa_prep_cpu_cells(t : T?; planes : array<array<uint>>; yh, gains, freq : array<float>; pos : array<int>; pa : GkQsaArgs) {
    let hs = int(pa.hs)
    let ratio = int(pa.ratio)
    var inscope slots : array<uint16>
    var inscope keys : array<float>
    slots |> reserve(length(pos) * hs)
    for (r, p in count(), pos) {
        for (d in range(hs)) {
            let at = r * int(pa.rstride) + p * hs + d
            slots |> push(uint16((planes[5][at / 2] >> uint(16 * (at % 2))) & 0xFFFFu))
        }
        keys |> push_from(copy_span(yh, r * int(pa.prow), hs))
    }
    check_halves(t, "qsa_prep: the rows' raw-key slots against their keys as halves", slots, keys)
    let key = QsaKeyShape(hs = hs, nh = int(pa.nh), ratio = ratio, half = int(pa.half), eps = pa.eps, mscale = pa.mscale)
    var inscope heads <- [for (w in planes[0]); uint_bits_to_float(w)]
    var inscope heads_cpu <- qsa_query_ref(yh, pos, gains, 0, freq, key)
    check_rows(t, "qsa_query: the projected rows against the CPU queries", heads, heads_cpu, BAR_APPROX_CTRL, int(pa.prow))
    var inscope raw <- [for (i in range(length(planes[1]) * 2)); uint16((planes[1][i / 2] >> uint(16 * (i % 2))) & 0xFFFFu)]
    var inscope pooled, pooled_cpu : array<float>
    for (r, p in count(), pos) {
        continue if ((p + 1) % ratio != 0)
        let b = (p + 1) / ratio - 1
        let at = r * int(pa.pstride) + b * hs
        pooled |> push_from([for (e in range(hs)); f16_to_f32((planes[2][(at + e) / 2] >> uint(16 * ((at + e) % 2))) & 0xFFFFu)])
        pooled_cpu |> push_from(qsa_pool_ref(raw, r * int(pa.rstride), b, gains, 0, freq, b * ratio, key))
    }
    t |> equal(length(pooled), 3 * hs, "three rows complete a block")
    check_rows(t, "qsa_pool_f8's halves: the completed blocks' keys within an E4M3 step of the CPU pool", pooled, pooled_cpu, Bar(rel = 0.0626, abs_floor = 0.001, poison_of_max = true, poison_abs = 0.5), hs)
}

//! The one-launch prep again as a far twin: its rows' regions past 2^32 elements of the raw and the pooled keys
//! (`far_bind`), its four planes the near launch's - `planes[4]` on - bit for bit
def private qsa_prep_far(t : T?; yh : array<float>; toks : array<uint>; raw16 : array<uint16>; gains, freq : array<float>; args : GkQsaArgs; planes : array<array<uint>>) {
    var s = g_cud.stream
    var pa = args
    let rows = int(pa.rows)
    let lanes = int(pa.nh) + 1   // a row's workgroups: its key, then a query head each
    let pooled = rows * int(pa.pstride)
    let regions = far_regions_of(pa.pstride)
    var inscope moved <- far_tok_rows(toks, regions)
    let bufs = fixed_array(buf_upload(yh, s), buf_upload(moved, s), buf_upload(raw16, s), buf_upload(gains, s), buf_upload(freq, s),
        buf_fill(pooled / 2, 0x7E007E00u, s), buf_fill(pooled / 4, 0x7F7F7F7Fu, s))
    enc_qsa_prep_cls(s, fixed_array(bufs[0], bufs[1], far_bind(bufs[2], regions, pa.rstride, 2), bufs[3], bufs[4],
        far_bind(bufs[5], regions, pa.pstride, 2), far_bind(bufs[6], regions, pa.pstride, 1)), pa, int64(rows * lanes))
    t |> success(cud_sync(), "qsa_prep, regions past 2^32 elements of the keys: the launch completes ({cuda_last_error()})")
    var got : array<array<uint>>
    got |> reserve(4)
    got |> emplace <| buf_download(bufs[0], rows * int(pa.prow), type<uint>)
    got |> emplace <| buf_download(bufs[2], rows * int(pa.rstride) / 2, type<uint>)
    got |> emplace <| buf_download(bufs[5], pooled / 2, type<uint>)
    got |> emplace <| buf_download(bufs[6], pooled / 4, type<uint>)
    for (name, at in fixed_array("the projected rows", "the raw keys", "the pooled keys' halves", "the pooled keys' bytes"), range(4)) {
        check_exact(t, "qsa_prep, regions past 2^32 elements of the keys: {name} against the near launch's", got[at], planes[at + 4])
    }
    cuda_mem_free(bufs)
    delete got
}

[test(description = "The token step's indexer prep as one launch (`qsa_prep_cls`) leaves the raw keys, the pooled keys' bytes and halves and the projected rows' query heads as the three kernels it replaces leave them (`qsa_store_cls`, `qsa_pool_f8_cls`, `qsa_query_cls`), bit for bit, the three kernels' stored keys, queries and pooled keys at their CPU forms: five rows of distinct regions, four heads of 128, rows that complete a block and rows that do not; the one launch again with its rows' regions past 2^32 elements of the raw and the pooled keys writes the same four planes bit for bit.")]
def test_cud_qsa_prep(t0 : T?) {
    t0 |> run("qsa_prep == qsa_store, qsa_pool_f8 and qsa_query, every plane's bits") <| @(t : T?) {
        if (!(ensure_qsa_store_cls() && ensure_qsa_pool_f8_cls() && ensure_qsa_query_cls() && ensure_qsa_prep_cls())) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        var s = g_cud.stream
        let hs = 128
        let nh = 4
        let ratio = 4
        let npos = 64
        let blocks = npos / ratio
        let prow = hs + nh * hs
        var inscope pos <- [3, 7, 9, 31, 62]   // rows 0, 1 and 3 complete blocks 0, 1 and 7 of their regions; rows 2 and 4 complete none
        let rows = length(pos)
        var inscope toks : array<uint>
        toks |> resize(rows * int(QSA_TOK_WORDS))
        for (r, p in range(rows), pos) {
            toks[r * int(QSA_TOK_WORDS)] = uint(p)
            toks[r * int(QSA_TOK_WORDS) + 3] = uint(r)   // a region a row
        }
        var inscope yh <- hash_fill(rows * prow, 57u, 1000u, 500.0, 1.0)
        var inscope rawf <- hash_fill(rows * npos * hs, 91u, 1000u, 500.0, 1.0)
        var inscope raw16 <- cvt_f32_to_f16_sat_array(rawf)
        for (r, p in range(rows), pos) {   // a row's own slot starts as a NaN: the store writes it, and the pool reads it written
            for (d in range(hs)) {
                raw16[(r * npos + p) * hs + d] = uint16(0x7E00)
            }
        }
        var inscope gains <- hash_fill(2 * hs, 17u, 1000u, 2000.0, 1.25)
        var inscope freq <- [for (j in range(hs / 2)); 1.0 / pow(10000.0, float(j) / float(hs / 2))]
        var pa = GkQsaArgs(hs = uint(hs), nh = uint(nh), prow = uint(prow), ratio = uint(ratio), rows = uint(rows), wtok = 1u, treg = 1u, mir_units = 1u,
            rstride = uint(npos * hs), pstride = uint(blocks * hs), half = uint(hs / 2), eps = 0.000001, mscale = 1.0)
        var planes : array<array<uint>>
        planes |> reserve(8)
        for (one in fixed_array(false, true)) {
            let dy = buf_upload(yh, s)
            let dtok = buf_upload(toks, s)
            let draw = buf_upload(raw16, s)
            let dgain = buf_upload(gains, s)
            let dfreq = buf_upload(freq, s)
            let dpool = buf_fill(rows * blocks * hs / 2, 0x7E007E00u, s)
            let dpool8 = buf_fill(rows * blocks * hs / 4, 0x7F7F7F7Fu, s)
            if (one) {
                enc_qsa_prep_cls(s, fixed_array(dy, dtok, draw, dgain, dfreq, dpool, dpool8), pa, int64(rows * (nh + 1)))
            } else {
                enc_qsa_store_cls(s, fixed_array(dy, dtok, draw), pa, int64((rows * hs + 255) / 256))
                enc_qsa_pool_f8_cls(s, fixed_array(draw, dtok, dgain, dfreq, dpool, dpool8), pa, int64(rows))
                enc_qsa_query_cls(s, fixed_array(dy, dtok, dgain, dfreq), pa, int64(rows * nh))
            }
            t |> success(cud_sync(), "{one ? "qsa_prep" : "the three kernels"}: the launches complete ({cuda_last_error()})")
            planes |> emplace <| buf_download(dy, rows * prow, type<uint>)
            planes |> emplace <| buf_download(draw, rows * npos * hs / 2, type<uint>)
            planes |> emplace <| buf_download(dpool, rows * blocks * hs / 2, type<uint>)
            planes |> emplace <| buf_download(dpool8, rows * blocks * hs / 4, type<uint>)
            for (b in fixed_array(dy, dtok, draw, dgain, dfreq, dpool, dpool8)) {
                cuda_mem_free(b)
            }
        }
        for (name, at in fixed_array("the projected rows", "the raw keys", "the pooled keys' halves", "the pooled keys' bytes"), range(4)) {
            check_exact(t, "qsa_prep: {name} against the three kernels'", planes[at + 4], planes[at])
        }
        qsa_prep_far(t, yh, toks, raw16, gains, freq, pa, planes)
        qsa_prep_cpu_cells(t, planes, yh, gains, freq, pos, pa)
        let headed = length([for (i in range(rows * prow)); i; where planes[4][i] != float_bits_to_uint(yh[i])])
        t |> success(headed > rows * nh * hs / 2, "qsa_prep: the query heads moved off their projections ({headed} elements)")
        let pooled = length([for (w in planes[7]); w; where w != 0x7F7F7F7Fu])
        t |> equal(pooled, 3 * hs / 4, "qsa_prep: three rows complete a block, their keys' bytes written and no other ({pooled} words)")
        delete planes
    }
}

let private FAR_QSA_REGION = 524_290       //! the far indexer rows' first region: its raw keys start past 2^32 halves of the plane
let private FAR_QSA_MIR_UNITS = 1048576u   //! a region's mirror units in the far cell: a region's offset then carries a high word

[test(description = "The indexer's raw-key store lands three token rows of three regions at keys past 2^32 halves of the raw-key plane - each row's region read off its token block's two mirror words - the rows' key halves bit for bit, and leaves the halves a 32-bit index would reach at their fill.")]
def test_cud_qsa_store_far(t0 : T?) {
    t0 |> run("qsa_store past 2^32 halves of the raw keys == the rows' keys as halves") <| @(t : T?) {
        if (!ensure_qsa_store_cls()) {
            t |> skip("no CUDA device with NVRTC")
            return
        }
        let tag = "qsa_store, regions past 2^32 halves"
        let hs = 128
        let nh = 4
        let npos = 64
        let prow = hs + nh * hs
        var inscope pos <- [3, 7, 9]
        let rows = length(pos)
        let plane = far_plane(t, tag, uint64(FAR_QSA_REGION + rows) * uint64(npos * hs) * 2ul, NAN_HALVES_FILL)
        return if (plane == 0ul)
        var s = g_cud.stream
        var inscope toks : array<uint>
        toks |> resize(rows * int(QSA_TOK_WORDS))
        for (r, p in range(rows), pos) {
            let off = uint64(FAR_QSA_REGION + r) * uint64(FAR_QSA_MIR_UNITS)
            toks[r * int(QSA_TOK_WORDS)] = uint(p)
            toks[r * int(QSA_TOK_WORDS) + int(TOK_WORD_MIRBASE)] = tok_mir_lo(off)
            toks[r * int(QSA_TOK_WORDS) + int(TOK_WORD_MIRHI)] = tok_mir_hi(off)
        }
        var inscope yh <- hash_fill(rows * prow, 57u, 1000u, 500.0, 1.0)
        var pa = GkQsaArgs(hs = uint(hs), nh = uint(nh), prow = uint(prow), ratio = 4u, rows = uint(rows), wtok = 1u, treg = 1u, mir_units = FAR_QSA_MIR_UNITS,
            rstride = uint(npos * hs), pstride = uint(npos / 4 * hs), half = uint(hs / 2), eps = 0.000001, mscale = 1.0)
        let dy = buf_upload(yh, s)
        let dtok = buf_upload(toks, s)
        enc_qsa_store_cls(s, fixed_array(dy, dtok, plane), pa, int64((rows * hs + 255) / 256))
        t |> success(cud_sync(), "{tag}: the launch completes ({cuda_last_error()})")
        var inscope slots, lows : array<uint16>
        var inscope keys : array<float>
        for (r, p in range(rows), pos) {
            let at = (uint64(FAR_QSA_REGION + r) * uint64(npos) + uint64(p)) * uint64(hs)
            var inscope slot <- buf_download(plane + at * 2ul, hs, type<uint16>)
            var inscope low <- buf_download(plane + (at - FAR_WRAP) * 2ul, hs, type<uint16>)
            slots |> push_from(slot)
            lows |> push_from(low)
            keys |> push_from(copy_span(yh, r * prow, hs))
        }
        check_halves(t, "{tag}: the rows' raw-key slots against their keys as halves", slots, keys)
        var inscope fill <- [for (_i in range(length(lows))); uint16(0x7E7E)]
        check_exact(t, "{tag}: the halves a 32-bit index reaches against their fill", lows, fill)
        for (b in fixed_array(dy, dtok, plane)) {
            cuda_mem_free(b)
        }
    }
}

[test(description = "The CUDA home's scratch charges a region the indexer planes it holds: the raw keys and the pooled keys as halves, and under FP8 pooled keys their bytes too - one more region at ten indexer layers, 32768 positions, eight cells a block and a 128-wide key of four heads costs exactly those planes")]
def test_cud_home_scratch_qsa_region(t : T?) {
    let named_was = qsa_indexer_named()
    set_qsa_indexer_("on")
    var ask = RdecHomeScratchAsk(rows = 2048l, dim = 2048l, n_layers = 40l, regions = 1l, seq_cap = 32768l, qsa_slots = 10l, qsa_hs = 128l, qsa_nh = 4l, qsa_ratio = 8l, qsa_keep = 256l)
    let one = cud_rdec_home_scratch(ask)
    ask.regions = 2l
    let two = cud_rdec_home_scratch(ask)
    set_qsa_indexer_(named_was)
    let blocks = 32768l / 8l + 1l
    let halves = 10l * (32768l + blocks) * 128l * 2l
    let f8 = cud_alt(CUD_ALT_QSA_POOL_F8) ? 10l * blocks * 128l : 0l
    t |> equal(two - one, halves + f8, "a region's raw keys and pooled halves, and its FP8 pool bytes")
}

//! the token router's CPU dots: `ne` f16 weight rows of `dim` from `woff` against `ncols` token rows, whole or rounded to
//! halves (`half`), under `yscale`, at `obase` of an `out_n` plane, `Y_SENTINEL` elsewhere
def private tok_router_want(w16 : array<uint16>; xh : array<float>; woff, ne, dim, obase, ncols, out_n : int; half : bool; yscale : float = 1.0) : array<float> {
    var want <- [for (_ in range(out_n)); Y_SENTINEL]
    for (c in range(ncols)) {
        for (e in range(ne)) {
            var acc = 0.0
            for (k in range(dim)) {
                let x = xh[c * dim + k]
                acc += f16_to_f32(uint(w16[woff + e * dim + k])) * (half ? half_sat_read(x) : x)
            }
            want[obase + c * ne + e] = acc * yscale
        }
    }
    return <- want
}

[test(description = "Each token router stamp matches the CPU dot of forty f16 rows of 2048 at a row base and an output base: the f16 product (`tok_router_mma_cls`, two tiles and a half) over sixteen, thirteen and nine token rows rounded to halves, and over thirteen the scalar stamps at 512 and 256 threads a row, on whole token rows (`tok_router_cls`, `tok_router_256_cls`) and on rounded ones (`tok_router_half_cls`, `tok_router_half_256_cls`); a rounded arm's second token row sits past the half's range and saturates; the sentinel outside the columns stands.")]
def test_cud_tok_router_stamps(t0 : T?) {
    for (name, ncols in fixed_array("tok_router_mma", "tok_router_mma", "tok_router_mma", "tok_router", "tok_router_256", "tok_router_half", "tok_router_half_256"),
            fixed_array(16, 13, 9, 13, 13, 13, 13)) {
        t0 |> run("{name} == the CPU dot over {ncols} token rows") <| @(t : T?) {
            if (!(ensure_tok_router_mma_cls() && ensure_tok_router_cls() && ensure_tok_router_256_cls() && ensure_tok_router_half_cls() && ensure_tok_router_half_256_cls())) {
                t |> skip("no CUDA device with NVRTC")
                return
            }
            let half = name != "tok_router" && name != "tok_router_256"
            let dim = 2048
            let ne = 40
            let layer1_woff = ne * dim
            let obase = 16
            let out_n = obase + ncols * ne + 8
            var inscope wh <- hash_fill(layer1_woff + ne * dim, 4242u, 1000u, 500.0, 1.0)
            var inscope xh <- hash_fill(ncols * dim, 99u, 1000u, 500.0, 1.0)
            for (i in range(half ? dim : 0, half ? 2 * dim : 0)) {
                xh[i] *= 1.0e6   // token row 1 past the half's range: it saturates
            }
            var inscope w16 <- cvt_f32_to_f16_sat_array(wh)
            var inscope want <- tok_router_want(w16, xh, layer1_woff, ne, dim, obase, ncols, out_n, half)
            var s = g_cud.stream
            var bufs = fixed_array(buf_upload(w16, s), buf_upload(xh, s), buf_fill(out_n, Y_SENTINEL, s))
            var pc = GkRouterArgs(ne = uint(ne), dim = uint(dim), woff = uint(layer1_woff), obase = uint(obase), ncols = uint(ncols))
            if (name == "tok_router_mma") {
                enc_tok_router_mma_cls(s, bufs, pc, int64((ne + int(TOK_ROUTER_MMA_ROWS) - 1) / int(TOK_ROUTER_MMA_ROWS)))
            } elif (name == "tok_router") {
                enc_tok_router_cls(s, bufs, pc, int64(ne))
            } elif (name == "tok_router_256") {
                enc_tok_router_256_cls(s, bufs, pc, int64(ne))
            } elif (name == "tok_router_half") {
                enc_tok_router_half_cls(s, bufs, pc, int64(ne))
            } else {
                enc_tok_router_half_256_cls(s, bufs, pc, int64(ne))
            }
            t |> success(cud_sync(), "{name}: the launch completes ({cuda_last_error()})")
            var inscope got <- buf_download(bufs[2], out_n, type<float>)
            cuda_mem_free(bufs)
            check_rows(t, "{name} against the CPU dot over {ncols} columns, the sentinel outside them", got, want, BAR_APPROX_CTRL, out_n)
        }
    }
}
