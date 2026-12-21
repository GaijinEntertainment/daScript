options gen2
options stack = 524288
options persistent_heap
options _dasllama_internal = true

// The hyper-connection mixer site on the CUDA home, model-free, at the Qwen4-35B's shape (4 streams of 2048, low rank
// 256, Q8_0 down and up planes): the one-launch kernel the site serves (`CuHcMixOneQ8`) against the chain of launches it
// stands for (the fused norm and scatter logits, the feed's requant, the down product, the low-rank requant, the up
// product, the gated mean), at each row count of --rows. The one-launch kernel's rows and logits are checked against the
// chain's before a figure prints; an arm's figure is its best round, microseconds a site between CUDA events, its sites
// replayed as one captured graph - the served shape, a token step being one graph - and launched one by one, a round's
// sites walking a ring of the planes' copies and alternating two outputs.
//
//   DASLLAMA_GPU=1 DASLLAMA_CUDA=1 bin/daslang -jit modules/dasLLAMA/harness/cuda_hc_mix_lab.das -- [--rows 1,4,8,16] [--ctas 0,36]

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_classes
require dasllama/dasllama_cuda_classes_rows
require dasllama/dasllama_gpu_kernels_common
require dasllama/dasllama_gpu_kernels_discrete
require dasllama/dasllama_kqformat
require dasllama/dasllama_math   // reserve_resize
require daslib/f16_cvt
require daslib/clargs
require _cuda_time
require ../../../utils/serverbench/_prompt_files.das   // id_list
require ../tests/_vk_kq_fixtures.das   // hashed_words
require ../tests/_compares.das   // span_maxdiff, logits_maxabs
require math

[CommandLineArgs]
struct Args {
    @clarg_doc = "A stream's width"
    dim : int = 2048
    @clarg_doc = "The streams"
    hc : int = 4
    @clarg_doc = "The low rank"
    lr : int = 256
    @clarg_doc = "Row counts, comma-separated, 1 to 16"
    rows : string = "1,4,8,16"
    @clarg_doc = "The one-launch kernel's grids, comma-separated; 0 = the driver's: its tiles, under the blocks the card holds at once"
    ctas : string = "0"
    @clarg_doc = "The rows from which the chain's down product takes the rows tensor leaf"
    leaf_from : int = 5
    @clarg_doc = "Sites a timed round"
    reps : int = 20
    @clarg_doc = "Copies of the weight planes a round walks in turn"
    ring : int = 10
    @clarg_short = "h"
    @clarg_doc = "Show this help and exit"
    help : bool
}

//! a Q8_0 plane of `d` rows by `n`: the fixtures' hashed quants under f16 block scales of 0.002 to 0.007, two a word - the
//! fixtures' scale plane reads up to 3, which drives the gated mean's sigmoid into saturation, where the check reads no arithmetic
def q8_small_plane(d, n : int; seed : uint) : tuple<wq : array<uint>; ws : array<uint>> {
    let blocks = d * (n / 32)
    var ws : array<uint>
    ws |> reserve_resize(int64((blocks + 1) / 2))
    for (r in range64(long_length(ws))) {
        let h = hash32(uint(r) + seed + 0x51u)
        ws[r] = f32_to_f16(0.002 + float(h & 255u) * 0.00002) | (f32_to_f16(0.002 + float((h >> 8u) & 255u) * 0.00002) << 16u)
    }
    return <- (wq <- hashed_words(blocks * 8, 1u, seed), ws <- ws)
}

//! the widest difference of `got` from `want` over their first `n` elements, as a share of `want`'s largest magnitude there;
//! infinite where either side holds a NaN
def rel_span_diff(got, want : array<float>; n : int) : float {
    let d = span_maxdiff(got, want, 0, 0, n).diff
    return d == INFINITE_DIFF ? d : d / max(logits_maxabs(copy_span(want, 0, n)), 1.0e-30)
}

[export, cold_path]
def main : int {   // nolint:STYLE037,STYLE038 - one linear measurement sweep, a leg a row count
    var parsed <- parse_args(type<Args>)
    if (parsed |> is_err) {
        print("error: {parsed |> unwrap_err}\n")
        return 2
    }
    let a <- parsed |> move_unwrap
    if (a.help) {
        print_help(get_command_info(type<Args>), "cuda_hc_mix_lab")
        return 0
    }
    if (!cud_init()) {
        print("no CUDA device\n")
        return 1
    }
    var failed <- cud_ensure_all()
    if (!empty(failed) || !ensure_hc_mix_one_q8()) {
        print("kernels refused: {failed}\n")
        return 1
    }
    delete failed
    let dim = a.dim
    let hc = a.hc
    let lr = a.lr
    let hcd = hc * dim
    let maxr = 16
    let fmt = int(KqFmt.q8)
    let down_plane <- q8_small_plane(lr, hcd, 0x1000u)
    let up_plane <- q8_small_plane(hcd, lr, 0x2000u)
    var resf, gam, winjf : array<float>
    resf |> reserve_resize(int64(maxr * hcd))
    for (i in range64(long_length(resf))) {
        resf[i] = hashed(uint(i) + 0xA5A5u, 0.5 + float(hash32(uint(i / 256l) + 0x77u) & 255u) * 0.01)
    }
    gam |> reserve_resize(int64(hcd))
    for (i in range64(long_length(gam))) {
        gam[i] = 1.0 + hashed(uint(i) + 0x33u, 0.25)
    }
    winjf |> reserve_resize(int64(hc * hcd))
    for (i in range64(long_length(winjf))) {
        winjf[i] = hashed(uint(i) + 0x99u, 0.02)
    }
    var s = g_cud.stream
    let nring = max(a.ring, 1)
    let rdq <- [for (_c in range(nring)); buf_upload(down_plane.wq, s)]
    let rds <- [for (_c in range(nring)); buf_upload(down_plane.ws, s)]
    let ruq <- [for (_c in range(nring)); buf_upload(up_plane.wq, s)]
    let rus <- [for (_c in range(nring)); buf_upload(up_plane.ws, s)]
    let dres = buf_upload(resf, s)
    let dgam = buf_upload(gam, s)
    let dwinj = buf_upload(winjf, s)
    let dregs = buf_upload([0u, 0u], s)
    let nsb = (hcd + 255) / 256
    let lsb = (lr + 255) / 256
    let dxn = cuda_mem_alloc(uint64(maxr * hcd * 4))
    let dxq = cuda_mem_alloc(uint64(maxr * hcd))
    let dxs = cuda_mem_alloc(uint64(maxr * nsb * 8 * 4))
    let fq = cuda_mem_alloc(uint64(maxr * hcd))
    let fs = cuda_mem_alloc(uint64(nsb * 8 * 16 * 4))
    let fm = cuda_mem_alloc(uint64(nsb * 8 * 16 * 4))
    let dlo = cuda_mem_alloc(uint64(maxr * lr * 4))
    let dloq = cuda_mem_alloc(uint64(maxr * lr))
    let dlos = cuda_mem_alloc(uint64(maxr * lsb * 8 * 4))
    let dgate = cuda_mem_alloc(uint64(maxr * hcd * 4))
    let dsq = cuda_mem_alloc(uint64(hc_mix_one_words(int64(dim), int64(hc), int64(lr)) * 4l))
    let dsf = cuda_mem_alloc(uint64(hc_mix_one_floats(int64(dim), int64(hc), int64(lr)) * 4l))
    let dcnt = buf_upload([0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u], s)
    // two outputs an arm, alternated between a round's sites
    let xbc <- [for (_c in range(2)); cuda_mem_alloc(uint64(maxr * dim * 4))]
    let injc <- [for (_c in range(2)); cuda_mem_alloc(uint64(maxr * hc * 4))]
    let xbo <- [for (_c in range(2)); cuda_mem_alloc(uint64(maxr * dim * 4))]
    let injo <- [for (_c in range(2)); cuda_mem_alloc(uint64(maxr * hc * 4))]
    var hx1, hx2, hi1, hi2 : array<float>
    hx1 |> reserve_resize(int64(maxr * dim))
    hx2 |> reserve_resize(int64(maxr * dim))
    hi1 |> reserve_resize(int64(maxr * hc))
    hi2 |> reserve_resize(int64(maxr * hc))
    var hcnt : array<uint>
    hcnt |> reserve_resize(8l)
    let sms = g_cud.sm_count
    let cap = cud_kernel_grid_cap("hc_mix_one_q8_cuda")
    let own = int(min(cap, hc_mix_one_tiles(int64(dim), int64(hc), int64(lr))))
    print("mixer site [hc {hc} x dim {dim}, low rank {lr}], Q8_0 planes {double(long_length(down_plane.wq) + long_length(up_plane.wq)) * 4.0lf / 1048576.0lf:.1f} MB a site, ring of {nring}, {sms} SMs, the one-launch kernel holds {cap} blocks at once\n")
    for (nr64 in id_list(a.rows, 1l, int64(maxr))) {
        let nr = int(nr64)
        let leaf = nr >= a.leaf_from
        let chain = $(ri, oi : int) {
            var pcf = HcNormInjArgs(dim = uint(dim), hc = uint(hc), woff = 0u, ioff = 0u, row0 = 0u, eps = 1.0e-6)
            enc_hc_norm_inj_cls(s, fixed_array(dres, dxn, dgam, dwinj, injc[oi]), pcf, int64(nr))
            var pcq = RqArgs(inbase = 0u, nblk = uint(nr * hcd / 32), lo = 0.0, hi = 0.0)
            var pcd = GemvArgs(n = uint(hcd), d = uint(lr), nreg = 1u, ybase = 0u, ncols = uint(nr), ystride = uint(lr))
            if (leaf) {
                pcq.feed_units = uint(hcd / 32)
                enc_cls_dn_rq_feed(s, fixed_array(dxn, dxq, dxs, fq, fs, fm), pcq, rq_wgs(false, int64(nr * hcd)))
                cud_rows_mma_enc(fmt, s, fixed_array(rdq[ri], rds[ri], dregs, fq, fs, dlo, fm), pcd, rows_mma_wgs(int64(lr)))
            } else {
                enc_cls_dn_rq(s, fixed_array(dxn, dxq, dxs), pcq, rq_wgs(false, int64(nr * hcd)))
                cud_gemv_enc(fmt, s, fixed_array(rdq[ri], rds[ri], dregs, dxq, dxs, dlo), pcd, int64(lr))
            }
            var pcl = HcLoArgs(nblk = uint(lr * nr / 32), inv_hc = 1.0 / float(hc))
            enc_hc_lo_rq_cls(s, fixed_array(dlo, dloq, dlos), pcl, rq_wgs(false, int64(lr * nr)))
            var pcu = GemvArgs(n = uint(lr), d = uint(hcd), nreg = 1u, ybase = 0u, ncols = uint(nr), ystride = uint(hcd))
            cud_gemv_enc(fmt, s, fixed_array(ruq[ri], rus[ri], dregs, dloq, dlos, dgate), pcu, int64(hcd))
            var pcm = GkHcMixArgs(dim = uint(dim), hc = uint(hc), rows = uint(nr))
            enc_hc_mix_cls(s, fixed_array(dxn, dgate, xbc[oi]), pcm, int64((dim * nr + 255) / 256))
        }
        let one = $(ri, oi, ctas : int) {
            var pco = HcMixOneArgs(dim = uint(dim), hc = uint(hc), lr = uint(lr), rows = uint(nr), nctas = uint(ctas), woff = 0u, ioff = 0u,
                inj_on = 1u, dblk = 0u, ublk = 0u, eps = 1.0e-6)
            enc_hc_mix_one_q8(s, fixed_array(dres, dgam, dwinj, rdq[ri], rds[ri], ruq[ri], rus[ri], dsq, dsf, dcnt, injo[oi], xbo[oi]), pco, int64(ctas))
        }
        invoke(chain, 0, 0)
        cuda_memcpy_dtoh(unsafe(addr<void?>(hx1[0])), xbc[0], uint64(nr * dim * 4), s)
        cuda_memcpy_dtoh(unsafe(addr<void?>(hi1[0])), injc[0], uint64(nr * hc * 4), s)
        cud_sync()
        var inscope t_chain <- cuda_race_arms(10, 2, a.reps, 1) $(_arm, i) {
            invoke(chain, i % nring, i & 1)
        }
        // the served shape: a token step replays its sites as one captured graph, where a launch costs no call of its own
        var g_chain = cuda_graph_capture(s) {
            for (i in range(a.reps)) {
                invoke(chain, i % nring, i & 1)
            }
        }
        var inscope tg_chain <- cuda_race_arms(10, 2, 8, 1) $(_arm, _i) {
            cuda_graph_launch(g_chain, s)
        }
        cuda_graph_destroy(g_chain)
        let gus_chain = tg_chain[0].event / double(a.reps)
        print("rows {nr}: chain ({leaf ? "rows leaf" : "gemv"} down) {gus_chain:.1f} us a site in a captured graph; launched one by one {t_chain[0].event:.1f} us events, {t_chain[0].wall:.1f} us wall\n")
        {
            for (ct64 in id_list(a.ctas, 0l, 4096l)) {
                let ctas = ct64 == 0l ? own : int(ct64)
                cuda_memset_d8(dcnt, 0u8, 32ul, s)
                invoke(one, 0, 0, ctas)
                cuda_memcpy_dtoh(unsafe(addr<void?>(hcnt[0])), dcnt, 32ul, s)
                cuda_memcpy_dtoh(unsafe(addr<void?>(hx2[0])), xbo[0], uint64(nr * dim * 4), s)
                cuda_memcpy_dtoh(unsafe(addr<void?>(hi2[0])), injo[0], uint64(nr * hc * 4), s)
                cud_sync()
                if (hcnt[HC_MIX_ONE_STALL] != 0u) {
                    print("rows {nr}: one launch (grid {ctas}) REFUSED - the grid's blocks are not all resident at once\n")
                    continue
                }
                let dx = rel_span_diff(hx2, hx1, nr * dim)
                let di = rel_span_diff(hi2, hi1, nr * hc)
                if (dx > 2.0e-3 || di > 2.0e-3) {
                    print("rows {nr}: one launch (grid {ctas}) REFUSED - rows {dx * 100.0:.4f}%, logits {di * 100.0:.4f}% off the chain's\n")
                    continue
                }
                var inscope t_one <- cuda_race_arms(10, 2, a.reps, 1) $(_arm, i) {
                    invoke(one, i % nring, i & 1, ctas)
                }
                var g_one = cuda_graph_capture(s) {
                    for (i in range(a.reps)) {
                        invoke(one, i % nring, i & 1, ctas)
                    }
                }
                var inscope tg_one <- cuda_race_arms(10, 2, 8, 1) $(_arm, _i) {
                    cuda_graph_launch(g_one, s)
                }
                cuda_graph_destroy(g_one)
                let gus_one = tg_one[0].event / double(a.reps)
                print("rows {nr}: one launch (grid {ctas}) {gus_one:.1f} us a site in a captured graph = {gus_one / gus_chain:.2f} of the chain; launched one by one {t_one[0].event:.1f} us events, {t_one[0].wall:.1f} us wall; rows {dx * 100.0:.4f}%, logits {di * 100.0:.4f}% off the chain's\n")
            }
        }
    }
    return 0
}
