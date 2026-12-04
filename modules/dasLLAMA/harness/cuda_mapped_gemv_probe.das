options gen2
options _dasllama_internal = true
options stack = 524288
options persistent_heap

// A routed expert's decode GEMV on the CUDA home with its weight planes in four places: on the device; in page-locked host
// memory read in place through its device mapping; pulled off that memory into a device strip by the copy kernel and read
// there; pulled by the copy engine and read there. Each arm walks a ring of weight copies past the card's L2, a round is
// DISPATCHES launches closed by one sync, and an arm's number is its best round in microseconds a launch (the host wall,
// then a CUDA event pair). The first copy's answer off the mapping is compared with the device's.
//
//   bin/daslang -jit modules/dasLLAMA/harness/cuda_mapped_gemv_probe.das -- [--rows 640] [--dim 2560]

require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_classes
require ../tests/_vk_kq_fixtures.das
require _cuda_time
require math
require daslib/clargs
require daslib/strings_boost
require dasllama/dasllama_kqformat
require dasllama/dasllama_gemm_schema

let ROUNDS = 12
let WARMUPS = 2
let DISPATCHES = 64
let RING_BYTES = 256l << 20l
let HIT_LAUNCHES = 20   //! a step's hit chain, about its device time
let PULL_PLANES = 3     //! an expert's gate, up and down planes

[CommandLineArgs]
struct Args {
    @clarg_doc = "An expert's inner rows (the gate and up planes' rows, the down plane's columns)"
    rows : int = 640
    @clarg_doc = "The model's width (the gate and up planes' columns, the down plane's rows)"
    dim : int = 2560
    @clarg_doc = "Print this help"
    help : bool
}

def private best(launch : block<(i : int) : void>) : tuple<wall : double; event : double> {
    var w = 1.0e30lf
    var e = 1.0e30lf
    for (r in range(WARMUPS + ROUNDS)) {
        let t = cuda_time_chain(DISPATCHES, launch)
        continue if (r < WARMUPS)
        w = min(w, t.wall)
        e = min(e, t.event)
    }
    return (wall = w, event = e)
}

def private say(what : string; bytes : int64; t : tuple<wall : double; event : double>) {
    let gbs = double(bytes) / t.event / 1000.0lf
    print("  {pad_right(what, 44, ' ')} wall {fmt(":8.1f", t.wall)} us  event {fmt(":8.1f", t.event)} us  ({fmt(":6.2f", gbs)} GB/s of its planes)\n")
}

//! a hashed plane pair of format slot `fmt`, `d` rows of `n` elements, with its activation row: a per-32 format's when `b32`
def private planes(fmt : int; b32 : bool; d, n : int) : GemvFix {
    let f = kq_fmt_of_slot(fmt)
    if (b32) {
        let nb = n / 32
        var wsh <- ws_plane((d * nb * int(kq_ssb(f)) + 3) / 4, 1u, uint(fmt) * 13u)
        return <- gemv_fix(1, d, nb, int(kq_qsb(f) / 4l), uint(fmt) * 77777u, wsh, nb, 8, 31u, 5u, 0.5, 0.25, 7)
    }
    let nsb = n / 256
    var wsh <- kq_ws_plane(fmt, kq_ws_words(fmt, d * nsb), 1u, uint(fmt) * 13u)
    return <- kq_gemv_fix(fmt, 1, d, nsb, uint(fmt) * 77777u, wsh, nsb, 64, 31u, 5u, 0.5, 0.25, 7)
}

//! one plane pair of format slot `fmt`, `d` rows of `n` elements, through the four arms
def private probe(fmt : int; b32 : bool; d, n : int) : bool {
    if (!cud_gemv_ensure(fmt) || !ensure_words_copy()) {
        print("{kq_fmt_of_slot(fmt)}: the CUDA class did not arm ({cuda_last_error()})\n")
        return false
    }
    var p <- planes(fmt, b32, d, n)
    let qb = long_length(p.wqh) * 4l
    let sb = long_length(p.wsh) * 4l
    let copies = max(2, int(RING_BYTES / (qb + sb)))
    var s = g_cud.stream
    var dq <- [for (_c in range(copies)); buf_upload(p.wqh, s)]
    var dsc <- [for (_c in range(copies)); buf_upload(p.wsh, s)]
    let mq = cuda_mem_alloc_host_mapped(uint64(qb * int64(copies)))
    let msc = cuda_mem_alloc_host_mapped(uint64(sb * int64(copies)))
    let strip_q = cuda_mem_alloc(uint64(qb))
    let strip_s = cuda_mem_alloc(uint64(sb))
    if (mq.host == null || msc.host == null || strip_q == 0ul || strip_s == 0ul) {
        print("{kq_fmt_of_slot(fmt)}: the probe's buffers did not allocate ({cuda_last_error()})\n")
        return false
    }
    unsafe {
        for (c in range(copies)) {
            memcpy(reinterpret<void?>(reinterpret<uint8?>(mq.host) + int64(c) * qb), reinterpret<void?>(addr(p.wqh[0])), qb)
            memcpy(reinterpret<void?>(reinterpret<uint8?>(msc.host) + int64(c) * sb), reinterpret<void?>(addr(p.wsh[0])), sb)
        }
    }
    let regs = buf_upload(p.regs, s)
    let xq = buf_upload(p.xqh, s)
    let xs = buf_upload(p.xsh, s)
    let y = fixed_array(buf_fill(d, 0.0, s), buf_fill(d, 0.0, s))
    var pc = GemvArgs(n = uint(n), d = uint(d), nreg = 1u, ybase = 0u)
    cud_sync()
    print("{kq_fmt_of_slot(fmt)}, {d} rows of {n}: quants {qb} bytes, scales {sb} bytes, a ring of {copies} copies\n")
    // the mapping's answer beside the device's, one launch each over the same bytes
    var ya : array<float>
    var yb : array<float>
    ya |> resize(d)
    yb |> resize(d)
    cud_gemv_enc(fmt, s, fixed_array(dq[0], dsc[0], regs, xq, xs, y[0]), pc, int64(d))
    cud_gemv_enc(fmt, s, fixed_array(mq.dev, msc.dev, regs, xq, xs, y[1]), pc, int64(d))
    unsafe {
        cuda_memcpy_dtoh(reinterpret<void?>(addr(ya[0])), y[0], uint64(d) * 4ul, s)
        cuda_memcpy_dtoh(reinterpret<void?>(addr(yb[0])), y[1], uint64(d) * 4ul, s)
    }
    cud_sync()
    var differ = 0
    var nonzero = 0
    for (a, b in ya, yb) {
        differ += a != b ? 1 : 0
        nonzero += a != 0.0 ? 1 : 0
    }
    print("  the mapping's answer: {differ} of {d} rows differ from the device's ({nonzero} nonzero)\n")
    let t_dev = best() $(i) {
        let c = i % copies
        cud_gemv_enc(fmt, s, fixed_array(dq[c], dsc[c], regs, xq, xs, y[c % 2]), pc, int64(d))
    }
    say("on the device", qb + sb, t_dev)
    let t_map = best() $(i) {
        let c = i % copies
        cud_gemv_enc(fmt, s, fixed_array(mq.dev + uint64(int64(c) * qb), msc.dev + uint64(int64(c) * sb), regs, xq, xs, y[c % 2]), pc, int64(d))
    }
    say("in place off mapped host memory", qb + sb, t_map)
    let t_ck = best() $(i) {
        let c = i % copies
        cud_words(s, mq.dev + uint64(int64(c) * qb), strip_q, qb / 4l)
        cud_words(s, msc.dev + uint64(int64(c) * sb), strip_s, sb / 4l)
    }
    say("copy kernel alone, mapped to a strip", qb + sb, t_ck)
    let t_ckg = best() $(i) {
        let c = i % copies
        cud_words(s, mq.dev + uint64(int64(c) * qb), strip_q, qb / 4l)
        cud_words(s, msc.dev + uint64(int64(c) * sb), strip_s, sb / 4l)
        cud_gemv_enc(fmt, s, fixed_array(strip_q, strip_s, regs, xq, xs, y[c % 2]), pc, int64(d))
    }
    say("copy kernel, then the GEMV off the strip", qb + sb, t_ckg)
    let t_ce = best() $(i) {
        let c = i % copies
        unsafe {
            cuda_memcpy_htod(strip_q, reinterpret<void?>(reinterpret<uint8?>(mq.host) + int64(c) * qb), uint64(qb), s)
            cuda_memcpy_htod(strip_s, reinterpret<void?>(reinterpret<uint8?>(msc.host) + int64(c) * sb), uint64(sb), s)
        }
    }
    say("copy engine alone, host to a strip", qb + sb, t_ce)
    let t_ceg = best() $(i) {
        let c = i % copies
        unsafe {
            cuda_memcpy_htod(strip_q, reinterpret<void?>(reinterpret<uint8?>(mq.host) + int64(c) * qb), uint64(qb), s)
            cuda_memcpy_htod(strip_s, reinterpret<void?>(reinterpret<uint8?>(msc.host) + int64(c) * sb), uint64(sb), s)
        }
        cud_gemv_enc(fmt, s, fixed_array(strip_q, strip_s, regs, xq, xs, y[c % 2]), pc, int64(d))
    }
    say("copy engine, then the GEMV off the strip", qb + sb, t_ceg)
    // a step's hit chain on the device stream beside three planes pulled on the copy stream: each alone, then both at once
    var cs = g_cud.copy.stream
    var hits = 1.0e30lf
    var pull = 1.0e30lf
    var both = 1.0e30lf
    for (r in range(WARMUPS + ROUNDS)) {
        var t0 = ref_time_ticks()
        for (i in range(HIT_LAUNCHES)) {
            let c = (r * HIT_LAUNCHES + i) % copies
            cud_gemv_enc(fmt, s, fixed_array(dq[c], dsc[c], regs, xq, xs, y[c % 2]), pc, int64(d))
        }
        cuda_stream_synchronize(s)
        let h = double(get_time_usec(t0))
        t0 = ref_time_ticks()
        for (i in range(PULL_PLANES)) {
            let c = (r * PULL_PLANES + i) % copies
            cud_words(cs, mq.dev + uint64(int64(c) * qb), strip_q, qb / 4l)
            cud_words(cs, msc.dev + uint64(int64(c) * sb), strip_s, sb / 4l)
        }
        cuda_stream_synchronize(cs)
        let u = double(get_time_usec(t0))
        t0 = ref_time_ticks()
        for (i in range(PULL_PLANES)) {
            let c = (r * PULL_PLANES + i) % copies
            cud_words(cs, mq.dev + uint64(int64(c) * qb), strip_q, qb / 4l)
            cud_words(cs, msc.dev + uint64(int64(c) * sb), strip_s, sb / 4l)
        }
        for (i in range(HIT_LAUNCHES)) {
            let c = (r * HIT_LAUNCHES + i) % copies
            cud_gemv_enc(fmt, s, fixed_array(dq[c], dsc[c], regs, xq, xs, y[c % 2]), pc, int64(d))
        }
        cuda_stream_synchronize(s)
        let hb = double(get_time_usec(t0))
        cuda_stream_synchronize(cs)
        let b = double(get_time_usec(t0))
        continue if (r < WARMUPS)
        hits = min(hits, h)
        pull = min(pull, u)
        if (b < both) {
            both = b
            print("  beside: the hit chain done at {hb:.1f} us, both at {b:.1f} us\n")
        }
    }
    print("  {HIT_LAUNCHES} device launches alone {hits:.1f} us; {PULL_PLANES} planes pulled alone {pull:.1f} us; both at once {both:.1f} us\n")
    for (b in dq) {
        cuda_mem_free(b)
    }
    for (b in dsc) {
        cuda_mem_free(b)
    }
    for (b in fixed_array(strip_q, strip_s, regs, xq, xs, y[0], y[1])) {
        cuda_mem_free(b)
    }
    cuda_mem_free_host(mq.host)
    cuda_mem_free_host(msc.host)
    delete dq
    delete dsc
    delete p
    return true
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
        print_help(get_command_info(type<Args>), "cuda_mapped_gemv_probe")
        return 0
    }
    if (!cud_init()) {
        print("no CUDA device\n")
        return 1
    }
    print("a routed expert's decode GEMV by where its weights sit: best of {ROUNDS} rounds of {DISPATCHES} launches, us a launch\n")
    var measured = 0
    for (fmt in fixed_array(int(KqFmt.iq2s), int(KqFmt.iq3xxs), int(KqFmt.iq3s4))) {
        measured += probe(fmt, false, a.rows, a.dim) ? 1 : 0
    }
    measured += probe(int(KqFmt.iq4nl32), true, a.dim, a.rows) ? 1 : 0
    cud_shutdown()
    return measured > 0 ? 0 : 1
}
