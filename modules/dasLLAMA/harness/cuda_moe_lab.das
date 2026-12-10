options gen2
options stack = 524288
options persistent_heap
options _dasllama_internal = true

// A routed layer's expert step on the CUDA home, model-free, at the Qwen4-35B's shape (256 experts of 512 x 2048, NVFP4
// stacks, 8 picks a row): the launches a step of --rows rows runs today - the gate GEMV and the up GEMV a slot, the
// activation with its requant, the down GEMV a slot - at each count of distinct experts of --distinct, since the rows of a
// loaded server pick apart and the rows of a bench wave pick alike. A figure is an arm's best round, microseconds a layer
// between CUDA events, its layers replayed as one captured graph - the served shape - a round's layers walking a ring of
// the stacks' copies.
//
//   DASLLAMA_GPU=1 DASLLAMA_CUDA=1 bin/daslang -jit modules/dasLLAMA/harness/cuda_moe_lab.das -- [--rows 16] [--distinct 8,40,70,128]

require dasllama/dasllama_lint public
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_classes
require dasllama/dasllama_cuda_classes_rows
require dasllama/dasllama_gpu_kernels_discrete
require dasllama/dasllama_gpu_math   // act_code
require dasllama/dasllama_gemm_schema   // kq_dev_qsb, kq_dev_ssb_i
require dasllama/dasllama_kqformat
require dasllama/dasllama_math   // reserve_resize
require daslib/clargs
require _cuda_time
require _lab_cuda_moe
require _prompt_files   // id_list
require math

[CommandLineArgs]
struct Args {
    @clarg_doc = "A row's width"
    dim : int = 2048
    @clarg_doc = "An expert's hidden width"
    nfe : int = 512
    @clarg_doc = "The experts a layer"
    ne : int = 256
    @clarg_doc = "The picks a row"
    k : int = 8
    @clarg_doc = "The step's rows"
    rows : int = 16
    @clarg_doc = "Distinct experts the step's picks touch, comma-separated; each at least the picks a row"
    distinct : string = "8,40,70,128"
    @clarg_doc = "Layers a timed round"
    reps : int = 20
    @clarg_doc = "MiB a stand-in for a recurrent step writes ahead of the picks; 0 skips the arm"
    state_mb : int = 64
    @clarg_doc = "Launches of the graph whose launch call is timed on the host; 0 skips the arm"
    graph_nodes : int = 1149
    @clarg_doc = "Copies of the three stacks a round walks in turn"
    ring : int = 4
    @clarg_short = "h"
    @clarg_doc = "Show this help and exit"
    help : bool
}

//! an NVFP4 stack of `units` device units: hashed codes, each unit's scale quad finite (four codes in a narrow band)
def nv4_stack(units : int64; seed : uint; var wq : array<uint>) {
    let uw = kq_dev_qsb(KqFmt.nv4) / 4l
    wq |> reserve_resize(units * uw)
    for (i in range64(long_length(wq))) {
        wq[i] = hash32(uint(i) + seed)
    }
    for (u in range64(units)) {
        for (j in range64(4l)) {
            wq[u * uw + uw - 4l + j] = (hash32(uint(u * 4l + j) + seed) & 0x0F0F0F0Fu) | 0x30303030u
        }
    }
}

//! a Q8_0 plane of `d` rows by `n`: its quants as words and its f16 block scales two a word, both a function of `seed`
def q8_plane(d, n : int; seed : uint; var wq, ws : array<uint>) {
    let blocks = int64(d) * int64(n / 32)
    wq |> reserve_resize(blocks * 8l)
    for (i in range64(long_length(wq))) {
        wq[i] = hash32(uint(i) + seed)
    }
    ws |> reserve_resize((blocks + 1l) / 2l)
    for (i in range64(long_length(ws))) {
        ws[i] = 0x24002400u + (hash32(uint(i) + seed + 7u) & 0x00FF00FFu)
    }
}

//! the step's slots over `d` distinct experts of `ne`: row `r`'s pick `j` is the set's member (r x k + j) mod d, the set a
//! stride through the experts - a row's picks distinct while d holds a row's picks
def slot_experts(rows, k, d, ne : int) : array<int> =>
    <- [for (s in range(rows * k)); ((s % d) * 37 + 5) % ne]

[export, cold_path]
def main : int {   // nolint:STYLE037,STYLE038 - one linear measurement sweep, a leg a count of distinct experts
    var parsed <- parse_args(type<Args>)
    if (parsed |> is_err) {
        print("error: {parsed |> unwrap_err}\n")
        return 2
    }
    let a <- parsed |> move_unwrap
    if (a.help) {
        print_help(get_command_info(type<Args>), "cuda_moe_lab")
        return 0
    }
    if (!cud_init()) {
        print("no CUDA device\n")
        return 1
    }
    var failed <- cud_ensure_all()
    if (!empty(failed) || !ensure_lab_moe_read() || !ensure_lab_moe_write()) {
        print("kernels refused: {failed}\n")
        return 1
    }
    delete failed
    let fmt = int(KqFmt.nv4)
    let dim = a.dim
    let nfe = a.nfe
    let nslots = a.rows * a.k
    let unit = int(kq_unit(fmt))
    let eunits = int64(nfe) * int64(dim) / int64(unit)   // an expert's device units, the same count on each of its three stacks
    let units = int64(a.ne) * eunits
    var wq : array<uint>
    nv4_stack(units, 0x5100u, wq)
    var ws : array<uint>
    ws |> reserve_resize((units * kq_dev_ssb_i(fmt) + 3l) / 4l)
    for (w in ws) {
        w = float_bits_to_uint(1.25)
    }
    var s = g_cud.stream
    let nring = max(a.ring, 1)
    // a layer's three stacks: one host plane uploaded as each, the copies apart on the card
    let rg <- [for (_c in range(nring)); buf_upload(wq, s)]
    let ru <- [for (_c in range(nring)); buf_upload(wq, s)]
    let rd <- [for (_c in range(nring)); buf_upload(wq, s)]
    let dws = buf_upload(ws, s)
    var xq : array<uint>
    xq |> reserve_resize(int64(a.rows) * int64(dim / 4))
    for (i in range64(long_length(xq))) {
        xq[i] = hash32(uint(i) + 0x77u)
    }
    var xs <- [for (i in range(a.rows * dim / unit)); 0.004 + 0.001 * float(i % 5)]
    let dxq = buf_upload(xq, s)
    let dxs = buf_upload(xs, s)
    let egate = cuda_mem_alloc(uint64(nslots * nfe * 4))
    let eup = cuda_mem_alloc(uint64(nslots * nfe * 4))
    let ehq = cuda_mem_alloc(uint64(nslots * nfe))
    let ehs = cuda_mem_alloc(uint64(nslots * nfe / 32 * 4 + 64))
    let edown = cuda_mem_alloc(uint64(nslots * dim * 4))
    // the layer's shared expert over the same rows: its gate and up on the rows tensor leaf off one feed, the activation,
    // its down as the N-column GEMV - the dense launches a routed layer runs beside its picks
    let q8 = int(KqFmt.q8)
    var sgq, sgs, sdq, sds : array<uint>
    q8_plane(nfe, dim, 0x1000u, sgq, sgs)
    q8_plane(dim, nfe, 0x2000u, sdq, sds)
    let dsgq <- [for (_c in range(nring)); buf_upload(sgq, s)]
    let dsuq <- [for (_c in range(nring)); buf_upload(sgq, s)]
    let dsdq <- [for (_c in range(nring)); buf_upload(sdq, s)]
    let dsgs = buf_upload(sgs, s)
    let dsds = buf_upload(sds, s)
    let dreg1 = buf_upload([0u, 0u], s)
    var xnf : array<float>
    xnf |> reserve_resize(int64(a.rows * dim))
    for (i in range64(long_length(xnf))) {
        xnf[i] = hashed(uint(i) + 0xA5A5u, 0.5)
    }
    let dxn = buf_upload(xnf, s)
    let nsb = (dim + 255) / 256
    let sxq = cuda_mem_alloc(uint64(a.rows * dim))
    let sxs = cuda_mem_alloc(uint64(a.rows * nsb * 8 * 4))
    let sfq = cuda_mem_alloc(uint64(a.rows * dim))
    let sfs = cuda_mem_alloc(uint64(nsb * 8 * 16 * 4))
    let sfm = cuda_mem_alloc(uint64(nsb * 8 * 16 * 4))
    let sgate = cuda_mem_alloc(uint64(a.rows * nfe * 4))
    let sup = cuda_mem_alloc(uint64(a.rows * nfe * 4))
    let shq = cuda_mem_alloc(uint64(a.rows * nfe))
    let shs = cuda_mem_alloc(uint64(a.rows * nfe / 32 * 4 + 64))
    let sdown = cuda_mem_alloc(uint64(a.rows * dim * 4))
    var side = g_cud.side.streams[0]
    let shexp = $(var st : void?; ri : int) {
        var pcq = RqArgs(inbase = 0u, nblk = uint(a.rows * dim / 32), lo = 0.0, hi = 0.0)
        pcq.feed_units = uint(dim / 32)
        enc_cls_dn_rq_feed(st, fixed_array(dxn, sxq, sxs, sfq, sfs, sfm), pcq, rq_wgs(false, int64(a.rows * dim)))
        var pcg = GemvArgs(n = uint(dim), d = uint(nfe), nreg = 1u, ybase = 0u, ncols = uint(a.rows), ystride = uint(nfe))
        cud_rows_mma_enc(q8, st, fixed_array(dsgq[ri], dsgs, dreg1, sfq, sfs, sgate, sfm), pcg, rows_mma_wgs(int64(nfe)))
        cud_rows_mma_enc(q8, st, fixed_array(dsuq[ri], dsgs, dreg1, sfq, sfs, sup, sfm), pcg, rows_mma_wgs(int64(nfe)))
        var pca = ActArgs(nelem = uint(a.rows * nfe), act = act_code(false, false), nblk = uint(a.rows * nfe / 32))
        cud_actrq_enc(st, fixed_array(sgate, sup, shq, shs), false, pca, int64(a.rows * nfe))
        var pcd = GemvArgs(n = uint(nfe), d = uint(dim), nreg = 1u, ybase = 0u, ncols = uint(a.rows), ystride = uint(dim))
        cud_gemv_enc(q8, st, fixed_array(dsdq[ri], dsds, dreg1, shq, shs, sdown), pcd, int64(dim))
    }
    let dsink = cuda_mem_alloc(uint64(a.ne * 512 * 4))
    let wpe = uint(eunits * kq_dev_qsb(KqFmt.nv4) / 16l)   // an expert's stack in 16-byte words
    let stack_mb = double(long_length(wq)) * 4.0lf / 1048576.0lf
    let exp_kb = double(eunits * kq_dev_qsb(KqFmt.nv4)) / 1024.0lf
    print("routed layer [{a.ne} experts of {nfe} x {dim}, NVFP4, {a.k} picks a row], {a.rows} rows = {nslots} slots; a stack {stack_mb:.0f} MB, an expert {exp_kb:.0f} KB a stack, ring of {nring}, {g_cud.sm_count} SMs\n")
    for (d64 in id_list(a.distinct, int64(a.k), int64(a.ne))) {
        let d = int(d64)
        var inscope ex <- slot_experts(a.rows, a.k, d, a.ne)
        var inscope m1, m2 : array<uint>
        m1 |> reserve_resize(int64(nslots * 2))
        m2 |> reserve_resize(int64(nslots * 2))
        for (sl in range(nslots)) {
            m1[sl * 2] = uint(int64(ex[sl]) * eunits)
            m1[sl * 2 + 1] = uint((sl / a.k) * (dim / unit))
            m2[sl * 2] = uint(int64(ex[sl]) * eunits)
            m2[sl * 2 + 1] = uint(sl * (nfe / unit))
        }
        let dm1 = buf_upload(m1, s)
        let dm2 = buf_upload(m2, s)
        let gate = $(ri : int) {
            var pc = GemvArgs(n = uint(dim), d = uint(nfe), nreg = uint(nslots), ybase = 0u)
            cud_gemv_enc(fmt, s, fixed_array(rg[ri], dws, dm1, dxq, dxs, egate), pc, int64(nslots * nfe))
        }
        let up = $(ri : int) {
            var pc = GemvArgs(n = uint(dim), d = uint(nfe), nreg = uint(nslots), ybase = 0u)
            cud_gemv_enc(fmt, s, fixed_array(ru[ri], dws, dm1, dxq, dxs, eup), pc, int64(nslots * nfe))
        }
        let act = $ {
            var pca = ActArgs(nelem = uint(nslots * nfe), act = act_code(false, false), nblk = uint(nslots * nfe / 32))
            cud_actrq_enc(s, fixed_array(egate, eup, ehq, ehs), false, pca, int64(nslots * nfe))
        }
        let down = $(ri : int) {
            var pc = GemvArgs(n = uint(nfe), d = uint(dim), nreg = uint(nslots), ybase = 0u)
            cud_gemv_xb_enc(fmt, s, fixed_array(rd[ri], dws, dm2, ehq, ehs, edown), pc, int64(nslots * dim))
        }
        invoke(gate, 0)
        invoke(up, 0)
        invoke(act)
        invoke(down, 0)
        if (!cud_sync()) {
            print("distinct {d}: the launches failed ({cuda_last_error()})\n")
            return 1
        }
        var us : array<double>
        us |> reserve(5)
        for (arm in range(5)) {   // the layer, then each launch alone
            var g = cuda_graph_capture(s) {
                for (i in range(a.reps)) {
                    let ri = i % nring
                    if (arm == 0 || arm == 1) {
                        invoke(gate, ri)
                    }
                    if (arm == 0 || arm == 2) {
                        invoke(up, ri)
                    }
                    if (arm == 0 || arm == 3) {
                        invoke(act)
                    }
                    if (arm == 0 || arm == 4) {
                        invoke(down, ri)
                    }
                }
            }
            var inscope tg <- cuda_race_arms(10, 2, 8, 1) $(_arm, _i) {
                cuda_graph_launch(g, s)
            }
            cuda_graph_destroy(g)
            us |> push(tg[0].event / double(a.reps))
        }
        if (a.state_mb > 0) {   // a write of the recurrent state's size ahead of the picks: what it costs alone, and what the picks cost behind it
            let wblocks = int64(a.state_mb) * 1048576l / (256l * 4l * 16l)
            var inscope dstate <- [for (_c in range(2)); cuda_mem_alloc(uint64(a.state_mb) * 1048576ul)]
            var wr : array<double>
            wr |> reserve(2)
            for (arm in range(2)) {
                var g = cuda_graph_capture(s) {
                    for (i in range(a.reps)) {
                        var pcw = LabReadArgs(nexp = uint(wblocks), bpe = 1u, per = 4u, wpe = 0u)
                        enc_lab_moe_write(s, fixed_array(dstate[i & 1]), pcw, wblocks)
                        if (arm == 1) {
                            let ri = i % nring
                            invoke(gate, ri)
                            invoke(up, ri)
                            invoke(act)
                            invoke(down, ri)
                        }
                    }
                }
                var inscope tg <- cuda_race_arms(10, 2, 8, 1) $(_arm, _i) {
                    cuda_graph_launch(g, s)
                }
                cuda_graph_destroy(g)
                wr |> push(tg[0].event / double(a.reps))
            }
            print("distinct {d}: a {a.state_mb} MiB write alone {wr[0]:.1f} us; the write then the picks {wr[1]:.1f}; the picks alone {us[0]:.1f} = {wr[1] - wr[0] - us[0]:.1f} us the picks pay behind the write\n")
            cuda_mem_free(fixed_array(dstate[0], dstate[1]))
            delete wr
        }
        let mb = double(d) * exp_kb / 1024.0lf
        // the shared expert beside the picks: one stream, the shared expert then the picks; and the shared expert on a
        // side stream while the picks run, joined at the layer's end
        var ov : array<double>
        for (arm in range(3)) {
            var g = cuda_graph_capture(s) {
                for (i in range(a.reps)) {
                    let ri = i % nring
                    if (arm == 0) {
                        invoke(shexp, s, ri)
                    } elif (arm == 1) {
                        invoke(shexp, s, ri)
                        invoke(gate, ri)
                        invoke(up, ri)
                        invoke(act)
                        invoke(down, ri)
                    } else {
                        cuda_event_record(g_cud.side.fork, s)
                        cuda_stream_wait_event(side, g_cud.side.fork)
                        invoke(shexp, side, ri)
                        invoke(gate, ri)
                        invoke(up, ri)
                        invoke(act)
                        invoke(down, ri)
                        cuda_event_record(g_cud.side.joins[0], side)
                        cuda_stream_wait_event(s, g_cud.side.joins[0])
                    }
                }
            }
            if (g == null) {
                print("distinct {d}: the capture of arm {arm} failed ({cuda_last_error()})\n")
                ov |> push(0.0lf)
                continue
            }
            var inscope tg <- cuda_race_arms(10, 2, 8, 1) $(_arm, _i) {
                cuda_graph_launch(g, s)
            }
            cuda_graph_destroy(g)
            ov |> push(tg[0].event / double(a.reps))
        }
        print("distinct {d}: the shared expert alone {ov[0]:.1f} us; then the picks on one stream {ov[1]:.1f}; on a side stream beside the picks {ov[2]:.1f} (the picks alone {us[0]:.1f})\n")
        delete ov
        // the memory floor: the distinct experts' bytes of one stack read once, at three cuts of a thread's run
        var inscope dreg <- [for (e in range(d)); uint(int64((e * 37 + 5) % a.ne) * eunits * kq_dev_qsb(KqFmt.nv4) / 16l)]
        let ddreg = buf_upload(dreg, s)
        var floors : array<double>
        floors |> reserve(3)
        for (per in fixed_array(16u, 4u, 1u)) {
            let bpe = (wpe + 256u * per - 1u) / (256u * per)
            var g = cuda_graph_capture(s) {
                for (i in range(a.reps)) {
                    var pcr = LabReadArgs(nexp = uint(d), bpe = bpe, per = per, wpe = wpe)
                    enc_lab_moe_read(s, fixed_array(rg[i % nring], ddreg, dsink), pcr, int64(uint(d)) * int64(bpe))
                }
            }
            var inscope tg <- cuda_race_arms(10, 2, 8, 1) $(_arm, _i) {
                cuda_graph_launch(g, s)
            }
            cuda_graph_destroy(g)
            floors |> push(tg[0].event / double(a.reps))
        }
        print("distinct {d}: a stack's bytes read once and folded - 16 words a thread {floors[0]:.1f} us ({mb / floors[0] * 1.0e3lf:.0f} GB/s), 4 words {floors[1]:.1f} ({mb / floors[1] * 1.0e3lf:.0f}), 1 word {floors[2]:.1f} ({mb / floors[2] * 1.0e3lf:.0f})\n")
        cuda_mem_free(fixed_array(ddreg))
        delete floors
        print("distinct {d} ({mb:.1f} MB a stack off the card's memory): layer {us[0]:.1f} us; alone - gate {us[1]:.1f} ({mb / us[1] * 1.0e3lf:.0f} GB/s), up {us[2]:.1f}, act {us[3]:.1f}, down {us[4]:.1f} ({mb / us[4] * 1.0e3lf:.0f} GB/s)\n")
        cuda_mem_free(fixed_array(dm1, dm2))
        delete us
    }
    if (a.graph_nodes > 0) {   // a step-sized graph of the smallest launch: the host's time inside the launch call, the card idle
        var g = cuda_graph_capture(s) {
            for (_i in range(a.graph_nodes)) {
                var pca = ActArgs(nelem = 32u, act = act_code(false, false), nblk = 1u)
                cud_actrq_enc(s, fixed_array(egate, eup, ehq, ehs), false, pca, 32l)
            }
        }
        var call_us = 1.0e30lf
        var whole_us = 1.0e30lf
        for (_r in range(12)) {
            let t0 = ref_time_ticks()
            cuda_graph_launch(g, s)
            let tc = double(get_time_usec(t0))
            cud_sync()
            call_us = min(call_us, tc)
            whole_us = min(whole_us, double(get_time_usec(t0)))
        }
        cuda_graph_destroy(g)
        print("a graph of {a.graph_nodes} one-block launches: the launch call holds the host {call_us:.0f} us, the launch to its end {whole_us:.0f} us\n")
    }
    return 0
}
