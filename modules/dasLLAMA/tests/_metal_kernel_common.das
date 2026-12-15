options gen2
options _dasllama_internal = true

// Shared GPU plumbing for the per-class Metal kernel-oracle suites (test_metal_*_kernels): the
// MetalCell record, the readback compares, the device shell and the pipeline stamps. The suites
// require it behind `?das_metal`; off-Apple its das_metal require is a missing prerequisite, so
// nothing loads it and the lint lane skips it.
module _metal_kernel_common shared public

require dasllama/dasllama_lint public
require math
require daslib/ast
require daslib/ast_boost
require daslib/templates_boost   // qmacro: the pipeline-stamp macros
require strings
require daslib/enum_trait   // type<KqFmt>: kq_form_ladder's format words
require dasllama/dasllama_kqformat   // KqFmt
require daslib/strings_boost   // split: a stamp= family's fields
require dasllama/dasllama_convert   // dequant_k{4,5,6}_plane_superblock — the kq reference dequant
require dasllama/dasllama_gemm_schema  // kq_qsb — the ONE per-format quant-plane stride source
require dasllama/dasllama_layout   // metal_kq_scale_row, kq_scale_doff: a fixture's scale plane in the engine's Metal form
require daslib/f16_cvt              // f32_to_f16 — packing synthetic scale planes
require daslib/math_bits            // uint_bits_to_float — the affine fixture's BF16 pair halves read back
require _gguf_writer   // half_bits: the affine fixture's scale and bias halves
require dastest/testing_boost
require _compares
require _metal4_probe   // metal4_tensor_available: the tensor stamps' skip rule
require dasllama/dasllama_metal_common   // g_dev: the decode set's device
require dasllama/dasllama_metal_decode   // metal_decode_init / metal_decode_shutdown: the decode-device shell
require dasllama/dasllama_metal_lens   // msl_global_of / metal_dispatch_names: the emitter's own naming rules
require metal/das_metal_boost public

def buf_u32(dev; v : uint) : auto => buf_fill(dev, 1, v)

def buf_f32(dev; v : float) : auto => buf_fill(dev, 1, v)

//! One 64-lane 1-D dispatch of `total` threads: the pipeline set, the block binds, the threadgroups dispatched.
def dispatch_64_lanes(t : T?; queue; tag : string; pso; total : int; blk : block<(enc : MetalComputeEncoder?)>) : bool {   //! the block's type is what lets a caller write `$(enc)`; every consumer loads this module behind `?das_metal`
    var err2 : string
    let ran = with_compute_encoder(queue, err2) $(enc : MetalComputeEncoder?) {
        metal_set_pipeline(enc, pso)
        invoke(blk, enc)
        metal_dispatch_threadgroups(enc, uint3(uint((total + 63) / 64), 1u, 1u), uint3(64u, 1u, 1u))
    }
    t |> success(ran, "{tag} dispatch: {err2}")
    return ran
}

def silu_d(x : double) : double => x * sigmoid_d(x)

//! One Metal kernel cell's planes: each plane's buffer, bytes, element base and live run, and for a plane the kernels write
//! the bytes of the sentinel it holds before a run; the queue the cell records on and the pipelines it releases with them.
struct MetalCell {
    dev : MetalDevice?
    queue : MetalCommandQueue?
    buf : array<MetalBuffer?>
    bytes : array<int64>
    base : array<int>
    run : array<int>
    sentinel : array<array<uint8>>
    pso : array<MetalComputePipeline?>
    short : string   //! the far plane the device made no buffer for: `cell_record` skips the cell by it
}

def private add_plane(var mc : MetalCell; var buf : MetalBuffer?; bytes : int64; base, run : int; var sentinel : array<uint8>) : int {
    mc.buf |> push(buf)
    mc.bytes |> push(bytes)
    mc.base |> push(base)
    mc.run |> push(run)
    mc.sentinel |> emplace(sentinel)
    return length(mc.buf) - 1
}

//! a plane the kernels only read: `a` behind `base` poisoned slots and followed by `slack` more
def in_(var mc : MetalCell; a : array<float>; base : int = 0; slack : int = 0) : int {
    var none : array<uint8>
    if (base == 0 && slack == 0) {
        return mc |> add_plane(buf_upload(mc.dev, a), long_length(a) * 4l, 0, length(a), none)   //! uploaded where it lies: a weight plane past the unreserved-resize guard takes no host copy
    }
    var inscope whole <- at_base(a, base, slack)
    return mc |> add_plane(buf_upload(mc.dev, whole), long_length(whole) * 4l, base, length(a), none)
}

//! a plane the kernels only read, `a` uploaded as it is - ids, words, halves, bytes
def in_plain(var mc : MetalCell; a : array<auto(TT)>) : int {
    var none : array<uint8>
    return mc |> add_plane(buf_upload(mc.dev, a), long_length(a) * int64(typeinfo sizeof(type<TT>)), 0, length(a), none)
}

//! a buffer of `bytes` for a far plane; null where the device makes none, the cell's `short` then naming it
def private far_buffer(var mc : MetalCell; bytes : uint64) : MetalBuffer? {
    var buf = metal_new_buffer(mc.dev, bytes)
    if (buf == null && empty(mc.short)) {
        mc.short = "the device made no buffer of {int64(bytes >> 20ul)} MiB for a far plane"
    }
    return buf
}

//! a plane the kernels read `shift` bytes into: `a` behind device zeros no cell touches, a far cell's rows past a 32-bit offset
def in_far(var mc : MetalCell; a : array<auto(TT)>; shift : uint64) : int {
    var none : array<uint8>
    let bytes = long_length(a) * int64(typeinfo sizeof(type<TT>))
    var buf = mc |> far_buffer(shift + uint64(bytes))
    if (buf != null) {
        unsafe {
            memcpy(reinterpret<uint8?>(metal_buffer_contents(buf)) + int64(shift), addr(a[0]), bytes)
        }
    }
    return mc |> add_plane(buf, int64(shift) + bytes, 0, length(a), none)
}

//! the `rows` equal rows of `a` on a zeroed plane, row j at byte `j * stride`: a far stride's later rows past a 32-bit offset
def in_strided(var mc : MetalCell; a : array<auto(TT)>; rows : int; stride : uint64) : int {
    var none : array<uint8>
    let row_bytes = long_length(a) * int64(typeinfo sizeof(type<TT>)) / int64(rows)
    let bytes = uint64(rows - 1) * stride + uint64(row_bytes)
    var buf = mc |> far_buffer(bytes)
    if (buf != null) {
        unsafe {
            let dst = reinterpret<uint8?>(metal_buffer_contents(buf))
            let src = addr<uint8 const?>(a[0])
            for (j in range(rows)) {
                memcpy(dst + int64(uint64(j) * stride), src + int64(j) * row_bytes, row_bytes)
            }
        }
    }
    return mc |> add_plane(buf, int64(bytes), 0, length(a), none)
}

//! a plane the kernels write: `rows` rows of `row_elems` `sentinel`s, `stride` bytes apart over the device's zeros
def out_strided(var mc : MetalCell; rows, row_elems : int; sentinel : auto(TT); stride : uint64) : int {
    var inscope fill <- [for (_ in range(rows * row_elems)); sentinel]
    return mc |> in_strided(fill, rows, stride)
}

//! strided plane `p`'s `rows` rows of `row_bytes`, `stride` bytes apart, gathered dense: what a check reading from the start reads
def dense_rows(var mc : MetalCell; p, rows : int; row_bytes : int64; stride : uint64) : int {
    var none : array<uint8>
    var buf = mc |> far_buffer(uint64(int64(rows) * row_bytes))
    if (buf != null) {
        unsafe {
            let src = reinterpret<uint8 const?>(metal_buffer_contents(mc.buf[p]))
            let dst = reinterpret<uint8?>(metal_buffer_contents(buf))
            for (j in range(rows)) {
                memcpy(dst + int64(j) * row_bytes, src + int64(uint64(j) * stride), row_bytes)
            }
        }
    }
    return mc |> add_plane(buf, int64(rows) * row_bytes, 0, int(int64(rows) * row_bytes), none)
}

//! a plane the kernels write `shift` bytes into: `n` elements of `sentinel` behind `shift` bytes the device gave zero
def out_far(var mc : MetalCell; n : int; sentinel : auto(TT); shift : uint64) : int {
    var inscope fill <- [for (_ in range(n)); sentinel]
    return mc |> in_far(fill, shift)
}

//! a far plane's own bytes - those past its `shift` - as a plane of their own: what a check that reads a buffer from its start reads
def far_window(var mc : MetalCell; p : int; shift : uint64) : int {
    var none : array<uint8>
    let bytes = mc.bytes[p] - int64(shift)
    var buf = mc |> far_buffer(uint64(bytes))
    if (buf != null) {
        unsafe {
            memcpy(metal_buffer_contents(buf), reinterpret<uint8?>(metal_buffer_contents(mc.buf[p])) + int64(shift), bytes)
        }
    }
    return mc |> add_plane(buf, bytes, 0, mc.run[p], none)
}

//! the non-zero 8-byte words among the first `n` bytes of far plane `p`, and the first one's byte offset (-1 where none)
def far_low_nonzero(mc : MetalCell; p : int; n : uint64) : tuple<count : int64; first : int64> {
    let src = unsafe(reinterpret<uint64 const?>(metal_buffer_contents(mc.buf[p])))
    var count = 0l
    var first = -1l
    for (i in range64(int64(n / 8ul))) {
        if (unsafe(src[i]) != 0ul) {
            first = count == 0l ? i * 8l : first
            count++
        }
    }
    return (count = count, first = first)
}

//! the bytes from a far plane's start an offset cut to 32 bits reaches: `FAR_BIND` units of `unit` bytes wrapped, and the
//! plane's own `n` units past them
def far_reach(unit, n : int) : uint64 => (FAR_BIND - 4_294_967_296ul + uint64(n)) * uint64(unit)

//! the bind offset of a cell's row plane: `FAR_BIND` under `far`, 0 for a near cell
def bind_at(far : bool) : uint64 => far ? FAR_BIND : 0ul

//! a plane a cell writes: `n` elements of `sentinel`, behind `shift` bytes of device zeros where `shift` is set
def row_out(var mc : MetalCell; n : int; sentinel : auto(TT); shift : uint64) : int
    => shift != 0ul ? (mc |> out_far(n, sentinel, shift)) : (mc |> out_words(n, sentinel))

//! ... one a cell reads: `a`, behind `shift` bytes where set
def row_in(var mc : MetalCell; a : array<auto(TT)>; shift : uint64) : int => shift != 0ul ? (mc |> in_far(a, shift)) : (mc |> in_plain(a))

//! the plane a check reads plane `p` through: `p`, or where `shift` is set its own bytes past it
def row_seen(var mc : MetalCell; p : int; shift : uint64) : int => shift != 0ul ? (mc |> far_window(p, shift)) : p

//! a far cell's control over the planes it wrote past `shift`: the bytes an offset cut to 32 bits reaches - `far_reach` of `n`
//! units of `unit` bytes - are the device's zeros still, each plane's count of non-zero words and the first one's offset logged;
//! nothing for a near cell
def row_low_untouched(t : T?; mc : MetalCell; tag : string; planes : array<int>; n, unit : int; shift : uint64) {
    return if (shift == 0ul)
    let reach = far_reach(unit, n)
    for (p in planes) {
        let nz = far_low_nonzero(mc, p, reach)
        let first = nz.count == 0l ? "none" : "{nz.first}"
        let verdict = "{nz.count} non-zero 8-byte words in the {int64(reach)} bytes a 32-bit offset reaches in plane {p}, the first at byte {first}"
        to_log(LOG_INFO, "{tag}: {verdict}\n")
        t |> success(nz.count == 0l, "{tag}: {verdict}")
    }
}

//! whether the device holds a far cell's planes of `planes` bytes: each one buffer no longer than its longest, all of them within
//! its recommended working set; where it does not, the cell's skip by name
def far_room(t : T?; dev : MetalDevice?; what : string; planes : array<uint64>) : bool {
    let longest = metal_max_buffer_length(dev)
    let budget = metal_device_recommended_max_working_set_size(dev)
    var sum = 0ul
    var widest = 0ul
    for (b in planes) {
        sum += b
        widest = max(widest, b)
    }
    return true if (widest <= longest && sum <= budget)
    t |> skip("{what}: far planes of {int64(sum >> 20ul)} MiB, the widest {int64(widest >> 20ul)} MiB, past the device's longest buffer ({int64(longest >> 20ul)} MiB) or its working set ({int64(budget >> 20ul)} MiB)")
    return false
}

//! the far window attention cells' room: under `far_kv` `kv_planes` K or V planes of `keys` rows of `unit` bytes a far stride
//! apart; under `far_slab` the score slab - `heads` rows a far extent apart of `np32` halves - and, where `stat_unit` is set,
//! its stats plane of `stat_unit` bytes a row
def attn_far_room(t : T?; dev; tag : string; far_kv, far_slab : bool; kv_planes, keys, unit, heads, np32, stat_unit : int) : bool {
    var inscope planes <- [for (_ in range(far_kv ? kv_planes : 0)); uint64(keys) * uint64(FAR_KV_ELEMS) * uint64(unit)]
    if (far_slab) {
        planes |> push(uint64(heads) * uint64(FAR_QROWS) * uint64(np32) * 2ul)
        if (stat_unit > 0) {
            planes |> push(uint64(heads) * uint64(FAR_QROWS) * uint64(stat_unit))
        }
    }
    return far_room(t, dev, tag, planes)
}

//! a plane the kernels write: `n` elements of `sentinel`, the value a cell reads where no run wrote
def out_words(var mc : MetalCell; n : int; sentinel : auto(TT)) : int {
    var v : TT -const = sentinel
    var bits : array<uint8>
    bits |> resize(typeinfo sizeof(type<TT>))
    unsafe {
        memcpy(addr(bits[0]), addr(v), typeinfo sizeof(type<TT>))
    }
    return mc |> add_plane(buf_fill(mc.dev, n, v), int64(n) * int64(typeinfo sizeof(type<TT>)), 0, n, bits)
}

//! a plane the kernels write: `n` floats behind `base` slots and `slack` more, the whole plane under the NaN sentinel
def out_(var mc : MetalCell; n : int; base : int = 0; slack : int = 0) : int {
    let p = mc |> out_words(base + n + slack, NAN_SENTINEL)
    mc.base[p] = base
    mc.run[p] = n
    return p
}

//! a plane the kernels read and write in place: `a` as `in_` lays it, read back as `out_`
def io_(var mc : MetalCell; a : array<float>; base : int = 0; slack : int = 0) : int => mc |> in_(a, base, slack)

//! plane `p`'s live run, read as floats
def plane_run(mc : MetalCell; p : int) : array<float> {
    let src = unsafe(reinterpret<float const?>(metal_buffer_contents(mc.buf[p])))
    return <- [for (i in range(mc.run[p])); unsafe(src[mc.base[p] + i])]
}

//! plane `p` whole, read as floats: the slots before its base, its run and its slack
def plane_whole(mc : MetalCell; p : int) : array<float> => buf_download(mc.buf[p], int(mc.bytes[p] / 4l), type<float>)

//! `n` elements of plane `p` from element `at`, read as `TT` - halves, bytes, words
[unused_argument(elem)]
def plane_as(mc : MetalCell; p : int; elem : auto(TT); n : int; at : int = 0) : array<TT -const> {
    assert(int64(at + n) * int64(typeinfo sizeof(type<TT>)) <= mc.bytes[p], "plane_as: a read past the plane's end")
    let src = unsafe(reinterpret<TT -const const?>(metal_buffer_contents(mc.buf[p])))
    var res : array<TT -const>
    res |> resize(n)
    for (i in range(n)) {
        res[i] = unsafe(src[at + i])
    }
    return <- res
}

//! `a` over the start of plane `p` again, before a run that must read it anew
def plane_upload(mc : MetalCell; p : int; a : array<auto(TT)>) {
    assert(long_length(a) * int64(typeinfo sizeof(type<TT>)) <= mc.bytes[p], "plane_upload: a write past the plane's end")
    buf_store(mc.buf[p], a)
}

//! written plane `p`'s sentinel over the whole plane again, before a run that must write it anew
def plane_refill(mc : MetalCell; p : int) {
    let w = length(mc.sentinel[p])
    assert(w > 0, "plane_refill: the plane is not a written plane")
    var dst = unsafe(reinterpret<uint8?>(metal_buffer_contents(mc.buf[p])))
    for (i in range64(mc.bytes[p])) {
        unsafe(dst[i]) = mc.sentinel[p][int(i % int64(w))]
    }
}

//! `pso` released with the cell's planes; `pso` back, null where its compile failed
def keep_pso(var mc : MetalCell; var pso : MetalComputePipeline?) : MetalComputePipeline? {
    mc.pso |> push(pso)
    return pso
}

//! one command buffer on `queue`: `rec` encodes the dispatches; its encode asserted under `tag`, and true when it ran
def queue_record(t : T?; queue : MetalCommandQueue?; tag : string; rec : block<(enc : MetalComputeEncoder?) : void>) : bool {
    var err : string
    let ran = with_compute_encoder(queue, err) $(enc : MetalComputeEncoder?) {
        invoke(rec, enc)
    }
    t |> success(ran, "{tag}: encode: {err}")
    return ran
}

//! `queue_record` on the cell's queue; a skip by name where the device made no buffer for one of the cell's far planes
def cell_record(mc : MetalCell; t : T?; tag : string; rec : block<(enc : MetalComputeEncoder?) : void>) : bool {
    if (!empty(mc.short)) {
        t |> skip("{tag}: {mc.short}")
        return false
    }
    return queue_record(t, mc.queue, tag, rec)
}

//! a kernel cell's planes on `dev`, recording on `queue`, for the length of `blk`; every buffer and kept pipeline released after it
def with_metal_cell(var dev : MetalDevice?; var queue : MetalCommandQueue?; blk : block<(var mc : MetalCell) : void>) {
    var mc = MetalCell(dev = dev, queue = queue)
    invoke(blk, mc)
    for (b in mc.buf) {
        metal_release(b)
    }
    for (p in mc.pso) {
        metal_release(p)
    }
    mc.buf |> clear()
    mc.pso |> clear()
    unsafe {
        delete mc.buf
        delete mc.pso
    }
    delete mc.bytes
    delete mc.base
    delete mc.run
    delete mc.sentinel
}

//! a `stamp_of`'s pipeline compiled on the cell's device and released with its planes; null with `err` where the compile failed
def keep_stamp(var mc : MetalCell; st : auto(ST); var err : string&) : MetalComputePipeline? =>
    mc |> keep_pso(invoke(st.make, mc.dev, err))

//! `pso` - `st`'s own pipeline - in the pipeline global `st`'s builder reads for the length of `blk`, and the global's own
//! value back after: a dispatch through `st.enc` inside `blk` runs the gate's pipeline with the builder's binds and grid
def stamp_run(st : auto(ST); var pso : MetalComputePipeline?; blk : block<() : void>) {
    var was = invoke(st.seat, pso)
    invoke(blk)
    invoke(st.seat, was)
}

//! `st` without its builder - the pipeline compile and the seat `keep_stamp` and `stamp_run` read - so stamps of builders with
//! different signatures pick as one value, a pick routing the dispatch to whichever builder it seats
def seat_of(st : auto(ST)) => (make = st.make, seat = st.seat)

//! the pipeline asserted under `tag`; true when it compiled
def pso_ok(t : T?; tag : string; pso : MetalComputePipeline?; err : string) : bool {
    t |> success(pso != null, "{tag}: pipeline: {err}")
    return pso != null
}

//! A Metal-4 tensor stamp's pipeline: true when it compiled; where it did not, a skip when the capability probe finds no
//! tensor toolchain on the box, else a red with the compile error.
def tensor_pso_or_skip(t : T?; tag : string; pso : MetalComputePipeline?; dev : MetalDevice?; err : string) : bool {
    if (pso == null && !metal4_tensor_available(dev)) {
        t |> skip("{tag}: no Metal-4 tensor toolchain on this box")
        return false
    }
    return pso_ok(t, tag, pso, err)
}

//! A suite's device shell: `blk` on the system device and a fresh queue - the two a `MetalCell` holds, so they reach the
//! gates writable - a skip where the box has no Metal device, and the leak gate after: every Metal object the cells made
//! is released.
def with_metal_gate(t : T?; blk : block<(var dev : MetalDevice?; var queue : MetalCommandQueue?) : void>) {
    var dev = metal_create_system_default_device()
    if (dev == null) {
        t |> skip("no Metal device on this box; GPU kernel checks skipped")
    } else {
        var queue = metal_new_command_queue(dev)
        invoke(blk, dev, queue)
        metal_release(queue)
        metal_release(dev)
    }
    t |> equal(metal_log_leaks_if_any(), 0l)
}

//! A suite's shell on the decode set's device: `blk` on a fresh queue over `g_dev` with the decode PSOs compiled, a skip
//! where they cannot be, and the decode set released after.
def with_metal_decode_gate(t : T?; blk : block<(var queue : MetalCommandQueue?) : void>) {
    if (!metal_decode_init()) {
        t |> skip("no Metal device")
        return
    }
    var queue = metal_new_command_queue(g_dev)
    invoke(blk, queue)
    metal_release(queue)
    metal_decode_shutdown()
}

//! The GEMV/GEMM cells' envelope bar, |kernel - reference| <= max(`rel` x env, 1e-3), with their control: element 0 moved by
//! env[0] x 0.1 + 1.0, past the bar at any envelope.
def env_bar(rel : float; env : array<float>) : Bar => Bar(kind = BarKind.envelope, rel = rel, abs_floor = 1e-3, poison = env[0] * 0.1 + 1.0, poison_at = 0)

//! The bar of a GEMM tile that rounds `staged` of its operands to half on the way in - W, and X where the fixture sits off the
//! f16 lattice - and sums `kdim` products in f32: a staged operand moves each product by at most a half ulp, 2^-11 of its
//! magnitude, and the f32 sum adds at most `kdim` x 2^-24 of it - relative to the products' magnitude sum, the envelope
def staged_bar(staged, kdim : int; env : array<float>) : Bar => env_bar(float(staged) * 0.00048828125 + float(kdim) * 5.9604645e-8, env)

//! `bar` with the q8 GEMV cells' control: element 0 moved by |want[0]| x 0.1 + 1.0, past a relative bar at any magnitude
def lead_poisoned(bar : Bar; want : array<float>) : Bar {
    var b = bar
    b.poison = abs(want[0]) * 0.1 + 1.0
    b.poison_scaled = false
    b.poison_of_max = false
    b.poison_at = 0
    return b
}

//! `check` over the first length(want) floats of `buf`: a cell's readback and its compare in one
def check_buf(t : T?; tag : string; buf : MetalBuffer?; want : array<auto(WT)>; bar : Bar; shape : Shape) : int {
    var inscope got <- buf_download(buf, length(want), type<float>)
    return check(t, tag, got, want, bar, shape)
}

//! `check_buf` on an `envelope` or `per_element` bar
def check_buf(t : T?; tag : string; buf : MetalBuffer?; want : array<auto(WT)>; bar : Bar; shape : Shape; env : array<auto(ET)>) : int {
    var inscope got <- buf_download(buf, length(want), type<float>)
    return check(t, tag, got, want, bar, shape, env)
}

//! `check_buf` over a buffer of halves, each widened to float
def check_buf_h(t : T?; tag : string; buf : MetalBuffer?; want : array<auto(WT)>; bar : Bar; shape : Shape) : int {
    var inscope halves <- buf_download(buf, length(want), type<float16>)
    var inscope got <- [for (h in halves); float(h)]
    return check(t, tag, got, want, bar, shape)
}

//! `check_buf_h` on an `envelope` or `per_element` bar
def check_buf_h(t : T?; tag : string; buf : MetalBuffer?; want : array<auto(WT)>; bar : Bar; shape : Shape; env : array<auto(ET)>) : int {
    var inscope halves <- buf_download(buf, length(want), type<float16>)
    var inscope got <- [for (h in halves); float(h)]
    return check(t, tag, got, want, bar, shape, env)
}

//! The HX twin's check: `bh`'s `n` halves bit-equal to the RNE narrow of what the float panel `bf` holds over its `live`
//! prefix, and the -1000 sentinel past it.
def check_hx_narrow(t : T?; tag : string; bh, bf : MetalBuffer?; n, live : int) : int {
    var inscope fgpu <- buf_download(bf, n, type<float>)
    var inscope wanth <- [for (k in range(n)); float(k < live ? float16(fgpu[k]) : float16(-1000.0))]
    return check_buf_h(t, tag, bh, wanth, BAR_EXACT, FLAT_SHAPE)
}


//! The rows8 x table and token sums a twin's `nrows` live rows of `width` (whole 32-blocks) make, in the prep's own slot law: slot
//! 4 kq + i of a 32-block from physical 8 kq + i, slot 16 + 4 kq + i from 8 kq + 4 + i; each block's sum of its halves; the rows
//! past `nrows` of the eight the sentinels
struct Rows8Table {
    xt : array<float>   //! [8][width] halves widened, in k-slot order
    xs : array<float>   //! [width / 32][8]
}

def rows8_table_of(h : array<float16>; nrows, width : int; tsent, ssent : float) : Rows8Table {
    var out : Rows8Table
    out.xt |> resize(8 * width)
    out.xs |> resize(width / 32 * 8)
    for (r in range(8)) {
        for (b in range(width / 32)) {
            var sum = 0.0lf
            for (s in range(32)) {
                let kq = (s & 15) >> 2
                let i = s & 3
                let phys = s < 16 ? 8 * kq + i : 8 * kq + 4 + i
                let at = r * width + b * 32
                if (r < nrows) {
                    out.xt[at + s] = float(h[at + phys])
                    sum += double(float(h[at + phys]))
                } else {
                    out.xt[at + s] = tsent
                }
            }
            out.xs[b * 8 + r] = r < nrows ? float(sum) : ssent
        }
    }
    return <- out
}

//! `check_exact` over the first length(want) elements of `buf`, read as `want`'s type
def check_buf_exact(t : T?; tag : string; buf : MetalBuffer?; want : array<auto(TT)>) : int {
    var inscope got <- buf_download(buf, length(want), type<TT>)
    return check_exact(t, tag, got, want)
}

//! the stem a pipeline-stamp macro reads - `<Class>_<kernel>_msl`, or a ternary of stems - with each leaf spelled by `leaf`
def private stamp_pick(prog : ProgramPtr; name : string; stem : ExpressionPtr; leaf : block<(src : string) : ExpressionPtr>) : ExpressionPtr {
    if (stem is ExprVar) {
        let src = "{(stem as ExprVar).name}"
        if (src |> ends_with("_msl")) {
            return <- invoke(leaf, src)
        }
    } elif (stem is ExprOp3) {
        let op3 = stem as ExprOp3
        var l <- stamp_pick(prog, name, op3.left, leaf)
        var r <- stamp_pick(prog, name, op3.right, leaf)
        return null if (l == null || r == null)
        return <- qmacro($e(op3.subexpr) ? $e(l) : $e(r))
    }
    macro_error(prog, stem.at, "{name}: '{describe(stem)}' is not a kernel source global (<Class>_<kernel>_msl) or a ternary of them")
    return null
}

[call_macro(name = "pso_stamp")]
class private PsoStampMacro : AstCallMacro {
    //! ``pso_stamp(dev, <Class>_<kernel>_msl, err)`` - a gate's pipeline from ONE kernel stem on its own device, the
    //! engine's ``compile_stamp`` rule; a ternary of stems compiles the one it picks.
    def override visit(prog : ProgramPtr; mod : Module?; var expr : ExprCallMacro?) : ExpressionPtr {
        if (length(expr.arguments) != 3) {
            macro_error(prog, expr.at, "pso_stamp expects (dev, <Class>_<kernel>_msl, err), got {describe(expr)}")
            return null
        }
        let dev = expr.arguments[0]
        let err = expr.arguments[2]
        return <- stamp_pick(prog, "pso_stamp", expr.arguments[1]) $(src) {
            return <- qmacro(pipeline_from_source($e(dev), $i(src), $i("{src}_entry"), $i("{src}_fastmath"), $e(err)))
        }
    }
}

[call_macro(name = "stamp_tgmem")]
class private StampTgmemMacro : AstCallMacro {
    //! ``stamp_tgmem(<Class>_<kernel>_msl)`` - the threadgroup-memory length of the stem (or the ternary of stems) a
    //! ``pso_stamp`` compiled, read off the same spelling.
    def override visit(prog : ProgramPtr; mod : Module?; var expr : ExprCallMacro?) : ExpressionPtr {
        if (length(expr.arguments) != 1) {
            macro_error(prog, expr.at, "stamp_tgmem expects (<Class>_<kernel>_msl), got {describe(expr)}")
            return null
        }
        return <- stamp_pick(prog, "stamp_tgmem", expr.arguments[0]) $(src) {
            return <- qmacro($i("{src}_tgmem"))
        }
    }
}

//! the kernel stem and the pipeline global of the class in `mod` whose [metal_dispatch] generates builder `bname`; empty
//! where no class does
def private builder_stamp(mod : Module?; bname : string) : tuple<stem : string; pso : string; tgmem : string> {
    var stem = ""
    var gl = ""
    var tgm = ""
    var has_wg = false
    for_each_structure(mod) $(st) {
        for (ann in st.annotations) {
            continue if (ann.annotation.name != "metal_dispatch")
            let names = metal_dispatch_names(ann.arguments)
            continue if (names.builder != bname)
            gl = names.pso
            tgm = find_arg(ann.arguments, "tgmem") ?as tString ?? ""
            for (field in st.fields) {
                for (fa in field.annotation) {
                    has_wg ||= fa.name == "workgroup"
                }
            }
            var kern = find_arg(ann.arguments, "kernel") ?as tString ?? ""
            if (empty(kern) && (find_arg(ann.arguments, "stamp") ?as tString ?? "") |> starts_with("moe_mm_split")) {
                kern = "metal_moe_mulmm*"   //! the split family's classes carry sibling kernels; the lens picks its own by this prefix
            }
            let prefix = kern |> ends_with("*")
            let want = "{st.name}`{prefix ? chop(kern, 0, length(kern) - 1) : kern}"
            for_each_function(mod, "") $(fn) {
                if (empty(stem) && !empty(fn.arguments) && fn.arguments[0]._type.structType == st) {
                    let mname = "{fn.name}"
                    if (empty(kern) || (prefix ? mname |> starts_with(want) : mname == want)) {
                        for (fa in fn.annotations) {
                            if (fa.annotation.name == "metal_kernel") {
                                stem = msl_global_of(fn)
                            }
                        }
                    }
                }
            }
        }
    }
    return (stem = stem, pso = gl, tgmem = empty(tgm) && has_wg && !empty(stem) ? "{stem}_tgmem" : tgm)   //! the lens's rule: a stamp with @workgroup state binds its kernel stem's global
}

[call_macro(name = "stamp_of")]
class private StampOfMacro : AstCallMacro {
    //! ``stamp_of(@@<enc_* builder>)`` - a gate's stamp from the ONE generated builder: ``make`` compiling, on a gate's
    //! device, the kernel source of the class the builder dispatches (``stamp_pso``), ``seat`` swapping a pipeline into the
    //! global the builder reads (the old one back), ``enc`` the builder - so a gate runs its own pipeline through the
    //! production binds and grid (``stamp_run``), and a builder never pairs with another class's kernel.
    def override visit(prog : ProgramPtr; mod : Module?; var expr : ExprCallMacro?) : ExpressionPtr {
        if (length(expr.arguments) != 1 || !(expr.arguments[0] is ExprAddr)) {
            macro_error(prog, expr.at, "stamp_of expects (@@<enc_* builder>), got {describe(expr)}")
            return null
        }
        let fad = expr.arguments[0] as ExprAddr
        let bfn = fad.func
        if (bfn == null) {
            macro_error(prog, expr.at, "stamp_of: '{describe(fad)}' names no function")
            return null
        }
        let (stem, gl, _) = builder_stamp(bfn._module, "{bfn.name}")
        if (empty(stem) || empty(gl)) {
            macro_error(prog, expr.at, "stamp_of: '{bfn.name}' is not a [metal_dispatch] builder (kernel stem '{stem}', pipeline global '{gl}')")
            return null
        }
        return <- stamp_of_expr(stem, gl, clone_expression(fad))
    }
}

//! `stamp_of`'s value for a builder whose class kernel is `stem` and pipeline global `gl`, `fad` its address
def private stamp_of_expr(stem, gl : string; var fad : ExpressionPtr) : ExpressionPtr {
    return <- qmacro((make = @@(dev : MetalDevice?; var err : string&) : MetalComputePipeline? {
            return pipeline_from_source(dev, $i(stem), $i("{stem}_entry"), $i("{stem}_fastmath"), err)
        },
        seat = @@(var p : MetalComputePipeline?) : MetalComputePipeline? {
            var was = $i(gl)
            $i(gl) = p
            return was
        },
        enc = $e(fad)))
}

//! `kernel_of`'s value for a builder named `bname` whose class kernel is `stem`, `tgm` its threadgroup-memory global (empty: none)
def private kernel_of_expr(at : LineInfo; stem, tgm, bname : string) : ExpressionPtr {
    var tgmem <- empty(tgm) ? qmacro(0ul) : qmacro($i(tgm))
    var enc = new ExprAddr(at = at, target := "{bname}_pso")
    return <- qmacro((make = @@(dev : MetalDevice?; var err : string&) : MetalComputePipeline? {
            return pipeline_from_source(dev, $i(stem), $i("{stem}_entry"), $i("{stem}_fastmath"), err)
        },
        tgmem = $e(tgmem),
        enc = $e(enc)))
}

//! the [metal_dispatch] builder `bname` of the two kernel modules: its stem, pipeline global and tgmem (empty where none)
def private ladder_builder(prog : ProgramPtr; bname : string) : tuple<stem : string; pso : string; tgmem : string> {
    var found = (stem = "", pso = "", tgmem = "")
    for (mn in ["dasllama_metal_prefill", "dasllama_metal_kernels"]) {
        let m = find_module(prog, mn)
        if (m != null && empty(found.stem)) {
            found = builder_stamp(m, bname)
        }
    }
    return found
}

[call_macro(name = "kq_form_ladder")]
class private KqFormLadderMacro : AstCallMacro {
    //! ``kq_form_ladder(f, kind, "enc_kq_mm_%_thsk_c"[, "b32" | "!b32" | "moe_split"])`` - a ladder on the format ``f`` over
    //! every ``KqFmt`` member a [metal_dispatch] builder exists for under the template's name with the member spliced at ``%`` -
    //! the per-32 members alone, or all but them, where a family's two halves bind different signatures, or the routed split
    //! twins alone (the members with a `moe_mm_split` wide remainder builder) - each arm ``kind``'s value
    //! (``"kernel_of"`` or ``"stamp_of"``) for it; a format the family adds lands with its class, never as an arm
    def override visit(prog : ProgramPtr; mod : Module?; var expr : ExprCallMacro?) : ExpressionPtr {
        let nargs = length(expr.arguments)
        if ((nargs != 3 && nargs != 4) || !(expr.arguments[1] is ExprConstString) || !(expr.arguments[2] is ExprConstString)
                || (nargs == 4 && !(expr.arguments[3] is ExprConstString))) {
            macro_error(prog, expr.at, "kq_form_ladder expects (f, \"kernel_of\" | \"stamp_of\", \"<builder with %>\"), got {describe(expr)}")
            return null
        }
        let kind = string((expr.arguments[1] as ExprConstString).value)
        let tmpl = string((expr.arguments[2] as ExprConstString).value)
        let only = nargs == 4 ? string((expr.arguments[3] as ExprConstString).value) : ""
        var ladder : ExpressionPtr
        for (fv in type<KqFmt>) {
            continue if ((only == "b32" && !kq_dense_b32(fv)) || (only == "!b32" && kq_dense_b32(fv))
                || (only == "moe_split" && empty(ladder_builder(prog, "pf_enc_moe_mm_{fv}_thw_c").stem)))
            let found = ladder_builder(prog, replace(tmpl, "%", "{fv}"))
            let bname = replace(tmpl, "%", "{fv}")
            continue if (empty(found.stem) || (kind == "stamp_of" && empty(found.pso)))
            var arm = kind == "stamp_of" ? stamp_of_expr(found.stem, found.pso, new ExprAddr(at = expr.at, target := bname)) : kernel_of_expr(expr.at, found.stem, found.tgmem, bname)
            if (ladder == null) {
                ladder = arm
            } else {
                ladder = qmacro($e(expr.arguments[0]) == $v(fv) ? $e(arm) : $e(ladder))
            }
        }
        if (ladder == null) {
            macro_error(prog, expr.at, "kq_form_ladder: no KqFmt member has a [metal_dispatch] builder '{tmpl}'")
        }
        return <- ladder
    }
}

[call_macro(name = "kernel_of")]
class private KernelOfMacro : AstCallMacro {
    //! ``kernel_of(@@<enc_* builder>)`` - the kernel of the class that generated the builder, for a gate whose builder reads
    //! a pipeline global private to its driver: ``make`` compiling the class's kernel source on a gate's device
    //! (``keep_stamp``), ``tgmem`` its threadgroup-memory length (0 without @workgroup state), ``enc`` the builder's
    //! ``_pso`` form, which encodes the same binds and grid through the pipeline it is handed.
    def override visit(prog : ProgramPtr; mod : Module?; var expr : ExprCallMacro?) : ExpressionPtr {
        if (length(expr.arguments) != 1 || !(expr.arguments[0] is ExprAddr)) {
            macro_error(prog, expr.at, "kernel_of expects (@@<enc_* builder>), got {describe(expr)}")
            return null
        }
        let bfn = (expr.arguments[0] as ExprAddr).func
        if (bfn == null) {
            macro_error(prog, expr.at, "kernel_of: '{describe(expr.arguments[0])}' names no function")
            return null
        }
        let (stem, _, tgm) = builder_stamp(bfn._module, "{bfn.name}")
        if (empty(stem)) {
            macro_error(prog, expr.at, "kernel_of: '{bfn.name}' is not a [metal_dispatch] builder")
            return null
        }
        return <- kernel_of_expr(expr.at, stem, tgm, "{bfn.name}")
    }
}

//! The envelope count over `buf`'s floats, |kernel - reference| outside max(`rel` x env, 1e-3), the first six logged under
//! `tag` - the kq race bench's verdict, which holds no cell; a cell holds `check_buf` at `env_bar`.
def buf_mismatch_env(buf; want, env : array<float>; rel : float; tag : string) : int {
    var inscope got <- buf_download(buf, length(want), type<float>)
    var bad = 0
    for (g, w, e, k in got, want, env, count()) {
        if (!(abs(g - w) <= max(rel * e, 1e-3))) {
            if (bad < 6) {
                to_log(LOG_ERROR, "  {tag} mismatch [{k}] gpu {g} cpu {w} env {e}\n")
            }
            bad++
        }
    }
    return bad
}

// ===== synthetic K-quant split planes (the metal layout) + the reference row dequant =====

def kq_hash_byte(i : int) : uint8 {
    var h = uint(i) * 2654435761u
    h ^= h >> 15u
    h *= 2246822519u
    return uint8((h >> 8u) & 0xFFu)
}

let KQ_SAFE_SCALES = fixed_array(0.25, 0.5, 1.0, 0.125, 2.0, 0.75, 1.5, 0.375)

//! Build an affine member's plane pairs (mlx4 / mlx8 / mlx4b / mlx8b / mlx6b) for `rows` rows of n elements: patterned codes
//! (every 4-bit code, the 6- and 8-bit ranges across), a 64-group's pow2 scale and quarter-valued bias in the member's half
//! type, the codes packed as the disk lays them (4-bit element k at bits 4k, 6-bit element k at bits 6k of the block's stream,
//! 8-bit element k byte k) - scale * q + bias is f32-exact, so the CPU float reference is BIT-exact under any GPU reduction order
def mlx_test_planes(fmt : KqFmt; rows, n : int; var qp : array<uint8>; var sp : array<uint8>; var wref : array<float>) {
    let nb = n / 32
    let qb = int(kq_qsb(fmt))
    let a8 = kq_mlx_bits(fmt) == 8
    let a6 = kq_mlx_bits(fmt) == 6
    let bf = kq_mlx_bf16(fmt)
    let slut = a8 ? fixed_array(0.0625, 0.125, 0.25, 0.5) : (a6 ? fixed_array(0.125, 0.25, 0.5, 1.0) : fixed_array(0.25, 0.5, 1.0, 2.0))
    let blut = fixed_array(-1.0, 0.5, 1.25, -0.25)
    qp |> resize(rows * nb * qb)
    sp |> resize(rows * nb * 2)
    wref |> resize(rows * n)
    for (g in range(rows * nb / 2)) {
        let s = slut[(g / 3) % 4]
        let bias = blut[(g * 5 + 1) % 4]
        let sbits = half_bits(s, bf)
        let bbits = half_bits(bias, bf)
        sp[g * 4] = uint8(sbits & 0xFF)
        sp[g * 4 + 1] = uint8(sbits >> 8u)
        sp[g * 4 + 2] = uint8(bbits & 0xFF)
        sp[g * 4 + 3] = uint8(bbits >> 8u)
        for (i in range(64)) {
            let b = g * 2 + i / 32
            let k = i % 32
            let q = a8 ? (b * 37 + k * 29 + k / 3) % 256 : (a6 ? (b * 13 + k * 23 + k / 3) % 64 : (b * 11 + k * 7 + k / 3) % 16)
            wref[g * 64 + i] = s * float(q) + bias
            if (a8) {
                qp[b * qb + k] = uint8(q)
            } elif (a6) {
                let bit = k * 6
                let o = b * qb + bit / 8
                qp[o] = uint8(uint(qp[o]) | ((uint(q) << uint(bit % 8)) & 255u))
                if (bit % 8 > 2) {
                    qp[o + 1] = uint8(uint(qp[o + 1]) | (uint(q) >> uint(8 - bit % 8)))
                }
            } else {
                qp[b * qb + k / 2] = uint8(uint(qp[b * qb + k / 2]) | (uint(q) << uint((k % 2) * 4)))
            }
        }
    }
}

//! Build a low-bit member's plane pair (q20 / q10) for `rows` rows of n elements, whole scale groups a row: patterned codes
//! packed as the disk lays them (element k at bits lb k of its block's stream), a group's pow2 d - d * level is f32-exact, so
//! the CPU float reference is BIT-exact under any GPU reduction order
def lowbit_test_planes(fmt : KqFmt; rows, n : int; var qp : array<uint8>; var sp : array<uint8>; var wref : array<float>) {
    let lb = fmt == KqFmt.q20 ? 2 : 1
    let qb = int(kq_qsb(fmt))
    let ge = int(kq_group_elems(fmt))
    let dlut = fixed_array(0.25, 0.5, 1.0, 2.0)
    qp |> resize(rows * (n / 32) * qb)
    sp |> resize((rows * n / ge) * 2)
    wref |> resize(rows * n)
    for (g in range(rows * n / ge)) {
        let d = dlut[(g / 3) % 4]
        let dbits = half_bits(d, false)
        sp[g * 2] = uint8(dbits & 0xFF)
        sp[g * 2 + 1] = uint8(dbits >> 8u)
        for (i in range(ge)) {
            let e = g * ge + i
            let bit = (e % 32) * lb
            let q = lb == 2 ? (g * 5 + i * 7 + i / 3) % 3 : (g * 3 + i * 7 + i / 5) % 2
            let o = (e / 32) * qb + bit / 8
            qp[o] = uint8(uint(qp[o]) | (uint(q) << uint(bit % 8)))
            wref[e] = d * float(lb == 2 ? q - 1 : 2 * q - 1)
        }
    }
}

//! a BF16 affine plane pair scaled by the power of two `f`: every group's scale and bias halves and the weights, exact
def mlx_bf16_scale_planes(var sp : array<uint8>; var wref : array<float>; f : float) {
    for (hi in range(length(sp) / 2)) {
        let o = 2 * hi
        let v = uint_bits_to_float((uint(sp[o]) | (uint(sp[o + 1]) << 8u)) << 16u) * f
        let bits = half_bits(v, true)
        sp[o] = uint8(bits & 0xFFu)
        sp[o + 1] = uint8(bits >> 8u)
    }
    for (v in wref) {
        v *= f
    }
}

// quant plane = hash bytes (any bit pattern is valid); scale plane K4/K5 = [d f16][dmin f16]
// [12 packed 6-bit bytes] per superblock, K6 = [16B sub-scales] x nsb + f16 d tail, IQ4_XS (44) =
// the same split form with [8 signed sub-scales in -31..31][8 zero] strips, Q3_K (3) = the k6 form over 96B quants
def kq_fill_planes(fmt, nsb : int; var kq : array<uint8>; var ks : array<uint8>) {   // nolint:STYLE037 - one arm a format
    let qsb = int(kq_qsb(fmt))
    kq |> resize(nsb * qsb)
    for (i in range(nsb * qsb)) {
        kq[i] = kq_hash_byte(i * 3 + fmt)
    }
    if (fmt == 2) {
        // k2: the metal split form - [16 pair-byte strips x nsb][4B d+dmin tail x nsb]
        ks |> resize(nsb * 20)
        for (i in range(nsb * 16)) {
            ks[i] = kq_hash_byte(i * 7 + 13)
        }
        for (b in range(nsb)) {
            let dbits = f32_to_f16(KQ_SAFE_SCALES[b % 8])
            let mbits = f32_to_f16(KQ_SAFE_SCALES[(b + 3) % 8])
            ks[nsb * 16 + b * 4] = uint8(dbits & 0xFFu)
            ks[nsb * 16 + b * 4 + 1] = uint8(dbits >> 8u)
            ks[nsb * 16 + b * 4 + 2] = uint8(mbits & 0xFFu)
            ks[nsb * 16 + b * 4 + 3] = uint8(mbits >> 8u)
        }
    } elif (fmt == 49) {
        // nv4: the sixteen UE4M3 sub-block scales a superblock, verbatim; codes 0x30..0x4F keep every scale at half within 0.25 .. 3.75
        let nv4_sbytes = nsb * int(kq_ssb(KqFmt.nv4))
        ks |> resize(nv4_sbytes)
        for (i in range(nv4_sbytes)) {
            ks[i] = uint8(0x30 + int(kq_hash_byte(i * 11 + 5)) % 32)
        }
    } elif (fmt == 22 || fmt == 21 || fmt == 13) {
        // tq2, tq1 and iq1s: the f16 d a superblock, the engine's own plane
        ks |> resize(nsb * 2)
        for (b in range(nsb)) {
            let dbits = f32_to_f16(KQ_SAFE_SCALES[b % 8])
            ks[b * 2] = uint8(dbits & 0xFFu)
            ks[b * 2 + 1] = uint8(dbits >> 8u)
        }
    } elif (fmt == 16) {
        // iq1m: four scale words a superblock - twelve bits of half-block scales, the f16 d's nibble on top
        ks |> resize(nsb * 8)
        for (b in range(nsb)) {
            let dbits = f32_to_f16(KQ_SAFE_SCALES[b % 8])
            for (w in range(4)) {
                let sc = (uint(kq_hash_byte(b * 29 + w * 5 + 3)) | (uint(kq_hash_byte(b * 13 + w * 7 + 1)) << 8u)) & 0x0FFFu
                let word = sc | (((dbits >> uint(4 * w)) & 15u) << 12u)
                ks[b * 8 + w * 2] = uint8(word & 0xFFu)
                ks[b * 8 + w * 2 + 1] = uint8(word >> 8u)
            }
        }
    } elif (fmt == 45 || fmt == 40) {
        // iq4nl and q40: 16B/sb = 8 per-32-block f16 d's, verbatim (no strips)
        ks |> resize(nsb * 16)
        for (b in range(nsb * 8)) {
            let dbits = f32_to_f16(KQ_SAFE_SCALES[(b + (b / 8) * 3) % 8])
            ks[b * 2] = uint8(dbits & 0xFFu)
            ks[b * 2 + 1] = uint8(dbits >> 8u)
        }
    } elif (fmt == 6 || fmt == 44 || fmt == 35 || fmt == 3 || fmt == 33 || fmt == 34 || fmt == 23 || fmt == 24 || fmt == 25) {
        ks |> resize(nsb * 18)
        for (i in range(nsb * 16)) {
            ks[i] = fmt == 6 || fmt == 3 || fmt == 23 || fmt == 24 || fmt == 25 ? kq_hash_byte(i * 7 + 13) : uint8(i % 16 < 8 ? int(kq_hash_byte(i * 7 + 13)) % 63 - 31 : 0)   // 44/35/33: signed strip bytes + zero pad; 23: 16 unsigned strips
        }
        for (b in range(nsb)) {
            let dbits = f32_to_f16(KQ_SAFE_SCALES[b % 8])
            ks[nsb * 16 + b * 2] = uint8(dbits & 0xFFu)
            ks[nsb * 16 + b * 2 + 1] = uint8(dbits >> 8u)
        }
    } else {
        ks |> resize(nsb * 16)
        for (b in range(nsb)) {
            let dbits = f32_to_f16(KQ_SAFE_SCALES[b % 8])
            let mbits = f32_to_f16(KQ_SAFE_SCALES[(b + 3) % 8])
            ks[b * 16] = uint8(dbits & 0xFFu)
            ks[b * 16 + 1] = uint8(dbits >> 8u)
            ks[b * 16 + 2] = uint8(mbits & 0xFFu)
            ks[b * 16 + 3] = uint8(mbits >> 8u)
            for (i in range(12)) {
                ks[b * 16 + 4 + i] = kq_hash_byte(b * 31 + i * 5 + 7)
            }
        }
    }
}

//! Build iq4nl32-form plane pairs for `rows` rows of n elements under the codebook `lut` (iq4nl's, or q4032's linear one):
//! patterned nibbles (position-dependent, every codebook slot reached), pow2 f16 d - d*LUT[q] is an f16-exact value, so the
//! CPU float reference is BIT-exact under any GPU reduction order.
def iq4nl32_test_planes(rows, n : int; var qp : array<uint8>; var sp : array<uint8>; var wref : array<float>; lut : int8[16]) {
    let nb = n / 32
    let dlut = fixed_array(0.25, 0.5, 1.0, 2.0)
    qp |> resize(rows * nb * 16)
    sp |> resize(rows * nb * 2)
    wref |> resize(rows * n)
    for (b in range(rows * nb)) {
        let d = dlut[(b / 3) % 4]
        let dbits = f32_to_f16(d)
        sp[b * 2] = uint8(dbits & 0xFF)
        sp[b * 2 + 1] = uint8(dbits >> 8u)
        for (i in range(32)) {
            let q = (b * 11 + i * 7 + i / 3) % 16
            wref[b * 32 + i] = d * float(int(lut[q]))
            if (i < 16) {
                qp[b * 16 + i] = uint8(q)
            } else {
                qp[b * 16 + i - 16] = uint8(uint(qp[b * 16 + i - 16]) | (uint(q) << 4u))
            }
        }
    }
}

// ===== q8 (34B-block) blob fixture =====

// one 34B-block q8 blob (nrows x nkb blocks) + its exact dequant: pow2 scales and small-int
// quants keep every staged f16/f32 value exact, leaving only accumulation order to the envelope
//! `span`: the quants' value count - 16 stays exact under f16 staging, 256 covers the whole int8 range
def q8_blob_fill(nrows, nkb : int; var blob : array<uint8>; var wdeq : array<float>; span : int = 16) {
    let lut = fixed_array(0.25, 0.5, 1.0, 2.0)
    blob |> resize(nrows * nkb * 34)
    wdeq |> resize(nrows * nkb * 32)
    for (b in range(nrows * nkb)) {
        let d = lut[(b * 7 + 1) % 4]
        let dbits = f32_to_f16(d)
        blob[b * 34] = uint8(dbits & 0xFFu)
        blob[b * 34 + 1] = uint8(dbits >> 8u)
        for (c in range(32)) {
            let q = (b * 5 + c * 11) % span - span / 2
            blob[b * 34 + 2 + c] = uint8(q & 0xFF)
            wdeq[b * 32 + c] = float(q) * d
        }
    }
}

// exact-under-f16-staging X rows: small ints scaled by pow2 (the q8 gates' shared shape)
def q8_x_fill(nn : int; var xf : array<float>) {
    let lut = fixed_array(0.25, 0.5, 1.0, 2.0)
    xf |> resize(nn)
    for (i in range(nn)) {
        xf[i] = float((i * 5 + i / 17) % 16 - 8) * lut[(i / 3) % 4]
    }
}

//! the bytes a superblock of a fixture's scale plane: the engine's Metal scale row (`metal_kq_scale_row`)
def kq_fixture_scale_row(fmt : int) : int => int(metal_kq_scale_row(kq_fmt_of_id(fmt, "kq_fixture_scale_row")))

//! the byte offset a stamp binds superblock `sb0`'s d tail at in a scale plane of `nsb` superblocks (`kq_scale_doff`): past
//! the strip rows on the formats that split their scales, 0 on the ones whose d rides the superblock row
def kq_split_doff(fmt, nsb : int; sb0 : int = 0) : uint64 =>
    uint64(kq_scale_doff(kq_fmt_of_id(fmt, "kq_split_doff"), int64(nsb), int64(sb0)))

//! One row's reference dequant (nb superblocks from sb_base) off split-scale planes, through the engine's own plane-row dequant.
def kq_row_ref(fmt, sb_base, nb, nsb_total : int; kq, ks : array<uint8>; var wrow : array<float>) {
    let tail = fmt == 2 ? 4l : 2l   //! the engine finds the d tail from the plane's length: the fixture's plane holds nsb_total superblocks exactly
    assert(fmt == 4 || fmt == 5 || fmt == 40 || fmt == 45 || fmt == 49 || fmt == 22 || fmt == 21 || fmt == 13 || fmt == 16
        || long_length(ks) == int64(nsb_total) * (16l + tail), "kq_row_ref: the scale plane holds nsb_total superblocks")
    let f = kq_fmt_of_id(fmt, "kq_row_ref")
    kq_plane_row_f32(f, kq, ks, int64(nb) * kq_elems(f), 1l, 1l, 0l, wrow, 0l, int64(sb_base), true)
}

