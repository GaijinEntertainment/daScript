options gen2
options _comment_hygiene = true
options _dasllama_internal = true

module dasllama_cpu_mul shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_common   // the box profile's thresholds, kq_rows_for
require dasllama/dasllama_convert   // kq_transcode_units, requant_rows_ptr
require dasllama/dasllama_gguf   // kq_disk_bytes
require dasllama/dasllama_kqformat public
require dasllama/dasllama_math public
require dasllama/dasllama_math_default   // matmul_kq_rows_at
require dasllama/dasllama_math_gen   // the generated kernels register themselves
require dasllama/dasllama_mint_only public
require dasllama/dasllama_par
require daslib/array_boost   // nolint:STYLE030 - temp_array, a generic the rule does not count
require daslib/math_boost   // round_up
require daslib/strings_boost   // fnv1a
require math

//! A CPU driver's weight planes and the multiply it runs through them. The kernels are the ones this box was tuned for, and how they
//! want a plane laid out goes with them, so a plane is baked for one box. No call below asks a driver to know a format:
//!
//!     let box = profiled_cpu_box()                                // at load, on the thread that will run the steps
//!     bake_cpu_plane(box, f, disk, d, n, quants, scales)          // into the image
//!     let w = cpu_plane(box, f, d, n, quants, scales)
//!     var x <- cpu_rows(n, most_rows, [w, more])                  // the forms these planes read x in
//!     cpu_pass(rows)                                              // a pass through the layers begins
//!     feed_rows(x, values, rows)
//!     cpu_mul(w, x, y)                                            // y : rows * d floats, a row of x after another
//!
//! Every call splits its own work over the job threads.

//! how the kernels of this box read weights
struct CpuBox {
    halves : bool                       //!< Q8_0's scales stay half floats
    q8 : Q8RepackLayout
    mr : int64[KQ_FMT_COUNT]            //!< rows interleaved, a format each; 1 = as the file has them
    slow : string                       //!< "" = the generated kernels run; else why the plain ones do
}

//! this box's kernels, picked for the whole process by the settings as they stand; a driver calls `profiled_cpu_box`
def cpu_box : CpuBox {
    let repacks = select_matmul_backend_for_load_()
    var box = CpuBox(halves = wscale_f16_served(), q8 = active_q8_repack_layout(repacks))
    for (slot in range(KQ_FMT_COUNT)) {
        let f = kq_fmt_of_slot(slot)
        box.mr[slot] = (f == KqFmt.q8 ? box.q8.mr
            : kq_dense_b32(f) ? active_b32_layout_mr(f)
            : kq_sb(f) && kernel_backend_has_kq() ? active_kq_layout_mr(kq_schema_id(f)) : 1l)
    }
    if (!kernel_backend_has_kq() || !kernel_backend_has_kq_batch()) {
        box.slow = "no generated kernels on this box (they need the JIT): the plain ones multiply"
    }
    return box
}

//! `cpu_box` once the box's profile is applied: what a driver calls wherever it reads or lays out an image
def profiled_cpu_box : CpuBox {
    apply_box_profile_runtime()
    return cpu_box()
}

//! the layout of `box` as one number: planes baked for another are not this box's
def layout_stamp(box : CpuBox) : uint64 {
    var stamp = fnv1a("{box.halves} {box.q8.repacked} {box.q8.kgroup} {box.q8.wbias}")
    for (v in box.mr) {
        stamp = fnv1a(" {v}", stamp)
    }
    return stamp
}

//! the formats a CPU driver takes
def cpu_serves(f : KqFmt) : bool => f != KqFmt.mx4 && !kq_mlx_affine(f)

def cpu_formats : array<KqFmt> => <- [for (slot in range(KQ_FMT_COUNT)); kq_fmt_of_slot(slot); where cpu_serves(kq_fmt_of_slot(slot))]

//! a weight plane, `d` rows of `n` values, as this box's kernels read it
struct CpuPlane {
    fmt : KqFmt
    d : int64
    n : int64
    @do_not_delete quants : uint8 const?
    @do_not_delete scales : uint8 const?
    q8 : Q8RepackLayout
    mr : int64
    halves : bool
    packed : bool                       //!< a superblock format in the generated kernels' layout
    scale : float                       //!< the tensor's own factor over what comes out
}

def cpu_plane(box : CpuBox; f : KqFmt; d, n : int64; quants, scales : uint8 const?; scale : float = 1.0) : CpuPlane {
    return CpuPlane(fmt = f, d = d, n = n, quants = quants, scales = scales, q8 = box.q8, mr = box.mr[int(f)], halves = box.halves,
        packed = kq_sb(f) && kernel_backend_has_kq(), scale = scale)
}

def private plane_bytes(f : KqFmt; halves : bool; values : int64) : tuple<quants : int64; scales : int64> {
    let units = values / kq_elems(f)
    return (f == KqFmt.q8 ? (quants = values, scales = units * (halves ? 2l : 4l))
        : (quants = units * kq_qsb(f), scales = kq_sbytes(f, units)))
}

//! the bytes of a baked plane of `values` weights
def cpu_plane_bytes(box : CpuBox; f : KqFmt; values : int64) : tuple<quants : int64; scales : int64> => plane_bytes(f, box.halves, values)

//! `d` rows of plane `p` from row `at` on as a plane of their own; both are whole groups of the rows this box's kernels read together
def cpu_plane_part(p : CpuPlane; at, d : int64) : CpuPlane {
    verify(at % p.mr == 0l && d % p.mr == 0l && at + d <= p.d, "dasLLAMA: a part of a plane starts or ends inside a group of its rows")
    let bytes = plane_bytes(p.fmt, p.halves, at * p.n)
    var part = p
    part.d = d
    unsafe {
        part.quants = p.quants + bytes.quants
        part.scales = p.scales + bytes.scales
    }
    return part
}

//! rows `r0` to `r1` of a plane in file order, taken from `sq` and `ss`, into this box's order at `q` and `s`, each the plane's start
[mint_only(description = "this converts rows of a weight plane into the order this box's kernels read")]
def private pack_rows(box : CpuBox; f : KqFmt; n, r0, r1 : int64; q8 : RepackQ8Q8Fn; kq : RepackKqFn; b32 : RepackQ51Fn; sq, ss : uint8 const?; var q, s : uint8?) {
    let row = cpu_plane_bytes(box, f, n)
    unsafe {
        var qp = q + r0 * row.quants
        var sp = s + r0 * row.scales
        let sqp = sq + r0 * row.quants
        let ssp = ss + r0 * row.scales
        if (f == KqFmt.q8) {
            invoke(q8, reinterpret<int8?>(qp), sp, reinterpret<int8 const?>(sqp), ssp, box.halves ? 2l : 4l, n, r1 - r0)
        } elif (kq_sb(f)) {
            invoke(kq, kq_schema_id(f), qp, sp, sqp, ssp, n, r1 - r0)
        } else {
            invoke(b32, qp, sp, sqp, ssp, n, r1 - r0)
        }
    }
}

def private bake_lanes : int => is_job_que_available() ? 64 : 1

//! a plane of `d` rows of `n` values: `part` writes its quants and scales in file order, then they go into this box's order
[mint_only(description = "this converts a weight plane into the order this box's CPU kernels read")]
def private lay_plane(box : CpuBox; f : KqFmt; d, n : int64; @exact_size var quants, scales : array<uint8>; part : block<(var q, s : uint8?) : void>) {
    let bytes = cpu_plane_bytes(box, f, d * n)
    quants |> reserve_resize(bytes.quants)
    scales |> reserve_resize(bytes.scales)
    unsafe {
        invoke(part, addr(quants[0]), addr(scales[0]))
    }
    pack_cpu_plane(box, f, d, n, quants, scales)
}

//! quants and scales of `d` rows of `n` values, in file order, into this box's
[mint_only(description = "this converts a weight plane into the order this box's CPU kernels read")]
def pack_cpu_plane(box : CpuBox; f : KqFmt; d, n : int64; @exact_size var quants, scales : array<uint8>) {
    return if (f == KqFmt.q8 ? !box.q8.repacked : box.mr[int(f)] <= 1l)
    var inscope @exact_size file_quants <- quants
    var inscope @exact_size file_scales <- scales
    quants |> reserve_resize(long_length(file_quants))
    scales |> reserve_resize(long_length(file_scales))
    unsafe {
        var q = addr(quants[0])
        var s = addr(scales[0])
        let fq = addr<uint8 const?>(file_quants[0])
        let fs = addr<uint8 const?>(file_scales[0])
        let q8 = active_repack_q8q8()
        let kq = active_repack_kq()
        let b32 = active_repack_b32(f)
        let rows = round_up(64l, box.mr[int(f)])
        let runs = int((d + rows - 1l) / rows)
        let bp = addr(box)
        maybe_parallel_for(0, runs, min(runs, bake_lanes())) $(r0, r1) {
            pack_rows(*bp, f, n, int64(r0) * rows, min(int64(r1) * rows, d), q8, kq, b32, fq, fs, q, s)
        }
    }
}

//! a GGUF tensor's blocks at `disk`, `d` rows of `n` values, into the plane this box's kernels read, on the job threads where there are any
[mint_only(description = "this converts a GGUF tensor's blocks into a weight plane of this box's CPU kernels")]
def bake_cpu_plane(box : CpuBox; f : KqFmt; disk : uint8 const?; d, n : int64; @exact_size var quants, scales : array<uint8>) {
    lay_plane(box, f, d, n, quants, scales) $(var q, s : uint8?) {
        unsafe {
            if (f == KqFmt.q8) {
                if (box.halves) {
                    q8_0_blocks_split(disk, d * n / KQ_B32_ELEMS, reinterpret<int8?>(q), reinterpret<uint16?>(s))
                } else {
                    q8_0_blocks_split(disk, d * n / KQ_B32_ELEMS, reinterpret<int8?>(q), reinterpret<float?>(s))
                }
                return
            }
            let units = d * n / kq_group_elems(f)
            let from = kq_disk_bytes(f, kq_group_elems(f))
            let one = cpu_plane_bytes(box, f, kq_group_elems(f))
            let piece = 1024l
            let pieces = int((units + piece - 1l) / piece)
            maybe_parallel_for(0, pieces, min(pieces, bake_lanes())) $(p0, p1) {
                kq_transcode_units(f, disk, q, s, int64(p0) * piece, min(int64(p1) * piece, units), from, one.quants, one.scales)
            }
        }
    }
}

//! a tensor the file has in floats into a Q8_0 plane: `next(at, count)` hands out `count` values from the `at`th; `most`, the largest `count`,
//! is a multiple of 32
[mint_only(description = "this quantizes a tensor of floats into a Q8_0 weight plane of this box's CPU kernels")]
def bake_cpu_floats(box : CpuBox; d, n, most : int64; @exact_size var quants, scales : array<uint8>; next : block<(at, count : int64) : float const?>) {
    lay_plane(box, KqFmt.q8, d, n, quants, scales) $(var q, s : uint8?) {
        var inscope @exact_size scales_f32 : array<float>
        for (piece in range64((d * n + most - 1l) / most)) {
            let at = piece * most
            let count = min(d * n - at, most)
            let blk = at / KQ_B32_ELEMS
            unsafe {
                var to = reinterpret<int8?>(q) + at
                if (box.halves) {
                    quantize_rows_q8_halves(invoke(next, at, count), count, 1l, to, reinterpret<uint16?>(s) + blk, scales_f32)
                } else {
                    requant_rows_ptr(false, invoke(next, at, count), count, to, reinterpret<float?>(s) + blk, null, 0, 1)
                }
            }
        }
    }
}

//! Every pass over a model begins with it: the slow cores of a box that has two kinds help a prompt's window of `rows` rows, and
//! sit out a step, where the fast ones would wait for them
def cpu_pass(rows : int64) {
    if (rows >= 32l) {
        dispatch_phase_batch()
    } else {
        dispatch_phase_decode()
    }
}

let KQ_SUM_ELEMS = 16l                          //!< the quants each of the sums beside a superblock format's rows is over

//! Rows of x in the forms the planes over them read: 8 bits a value in blocks of 32, or for the superblock formats in blocks of 256
//! with their sums. The room is made once
struct CpuRows {
    n : int64
    most : int64                        //!< rows there is room for
    rows : int64                        //!< fed last
    @exact_size q8 : array<int8>
    @exact_size q8_scales : array<float>
    @exact_size k8 : array<int8>
    @exact_size k8_scales : array<float>
    @exact_size k8_sums : array<int>
}

def cpu_rows(n, most : int64; planes : array<CpuPlane>) : CpuRows {
    var x = CpuRows(n = n, most = most)
    var small, wide = false
    for (p in planes) {
        verify(p.n == n, "dasLLAMA: a plane multiplies rows of another width")
        small ||= !kq_sb(p.fmt)
        wide ||= kq_sb(p.fmt)
    }
    x.q8 |> reserve_resize(small ? most * n : 0l)
    x.q8_scales |> reserve_resize(small ? most * n / KQ_B32_ELEMS : 0l)
    x.k8 |> reserve_resize(wide ? most * n : 0l)
    x.k8_scales |> reserve_resize(wide ? most * n / KQ_SB_ELEMS : 0l)
    x.k8_sums |> reserve_resize(wide ? most * n / KQ_SUM_ELEMS : 0l)
    return <- x
}

//! `rows` rows at `values`, one after another
def feed_rows(var x : CpuRows; values : float const?; rows : int64) {
    let small = !empty(x.q8)
    let wide = !empty(x.k8)
    let n = x.n
    verify(rows >= 1l && rows <= x.most, "dasLLAMA: more rows than there is room for")
    x.rows = rows
    unsafe {
        var q = small ? addr(x.q8[0]) : null
        var s = small ? addr(x.q8_scales[0]) : null
        var kq = wide ? addr(x.k8[0]) : null
        var ks = wide ? addr(x.k8_scales[0]) : null
        var sums = wide ? addr(x.k8_sums[0]) : null
        maybe_parallel_for(n * rows >= g_requant_par_threshold, 0, int(rows), get_dispatch_lanes()) $(r0, r1) {
            if (small) {
                requant_rows_ptr(false, values, n, q, s, null, r0, r1)
            }
            if (wide) {
                requant_rows_ptr(true, values, n, kq, ks, sums, r0, r1)
            }
        }
    }
}

//! the rows in the form planes of `f` read
def cpu_acts(x : CpuRows; f : KqFmt) : ChainActs {
    unsafe {
        if (kq_sb(f)) {
            return ChainActs(xq = addr<int8 const?>(x.k8[0]), xs = addr<float const?>(x.k8_scales[0]), xbs = addr<int const?>(x.k8_sums[0]))
        }
        return ChainActs(xq = addr<int8 const?>(x.q8[0]), xs = addr<float const?>(x.q8_scales[0]))
    }
}

def private mul_q8(p : CpuPlane; a : ChainActs; rows : int64; var y : float?) {
    unsafe {
        let w = reinterpret<int8 const?>(p.quants)
        if (p.halves) {
            let s = reinterpret<uint16 const?>(p.scales)
            if (rows == 1l) {
                invoke(g_mm_q8q8_s16, y, w, s, a.xq, a.xs, p.n, p.d)
            } else {
                invoke(g_mm_q8q8_batch_s16, y, w, s, a.xq, a.xs, p.n, p.d, rows)
            }
        } else {
            let s = reinterpret<float const?>(p.scales)
            if (rows == 1l) {
                invoke(g_mm_q8q8, y, w, s, a.xq, a.xs, p.n, p.d)
            } else {
                invoke(g_mm_q8q8_batch, y, w, s, a.xq, a.xs, p.n, p.d, rows)
            }
        }
    }
}

//! the rows fed last times the plane: `p.d` floats a row into `y`, one row after another
def cpu_mul(p : CpuPlane; x : CpuRows; var y : float?) {
    cpu_mul(p, cpu_acts(x, p.fmt), x.rows, y)
}

//! ... `rows` rows in the form the plane reads
[arch(at="../ARCHITECTURE_ENGINE_FORMATS_NV4.md#nv4-site-scale")]
def cpu_mul(p : CpuPlane; a : ChainActs; rows : int64; var y : float?) {
    if (p.fmt == KqFmt.q8) {
        mul_q8(p, a, rows, y)
    } elif (!kq_sb(p.fmt)) {
        invoke(g_b32[int(p.fmt)].batch, y, p.quants, p.scales, a.xq, a.xs, p.n, p.d, rows)
    } elif (p.packed && rows == 1l) {
        invoke(g_mm_kq, kq_schema_id(p.fmt), y, p.quants, p.scales, a.xq, a.xs, a.xbs, p.n, p.d)
    } else {
        matmul_kq_rows_at(kq_schema_id(p.fmt), p.packed, y, p.quants, p.scales, a.xq, a.xs, a.xbs, p.n, p.d, rows)
    }
    if (p.scale != 1.0) {
        scale_inplace(y, p.scale, rows * p.d)
    }
}

//! row `r` of the plane as floats: a token table's
def cpu_plane_row(p : CpuPlane; r : int64; var to : float?) {
    verify(r >= 0l && r < p.d, "dasLLAMA: a table has no such row")
    unsafe {
        if (p.fmt == KqFmt.q8 && p.halves) {
            q8_plane_row_f32(reinterpret<int8 const?>(p.quants), reinterpret<uint16 const?>(p.scales), p.n, p.d, p.q8, r, to)
        } elif (p.fmt == KqFmt.q8) {
            q8_plane_row_f32(reinterpret<int8 const?>(p.quants), reinterpret<float const?>(p.scales), p.n, p.d, p.q8, r, to)
        } else {
            let units = p.d * p.n / kq_elems(p.fmt)
            var row <- temp_array(to, p.n, type<float>)
            kq_plane_row_f32(p.fmt, temp_array(p.quants, units * kq_qsb(p.fmt), type<uint8>), temp_array(p.scales, kq_sbytes(p.fmt, units), type<uint8>),
                p.n, p.d, p.mr, r, row, 0l)
        }
    }
    if (p.scale != 1.0) {
        scale_inplace(to, p.scale, p.n)
    }
}

//! rows `toks` of the table, one after another into `to`
def cpu_plane_rows(p : CpuPlane; toks : int64 const?; rows : int64; var to : float?) {
    unsafe {
        let pp = addr(p)
        maybe_parallel_for(rows * p.n >= g_embed_par_threshold, 0, int(rows), get_dispatch_lanes()) $(r0, r1) {
            unsafe {
                for (r in range64(int64(r0), int64(r1))) {
                    cpu_plane_row(*pp, toks[r], to + r * pp.n)
                }
            }
        }
    }
}

//! only the plain kernels multiply this plane on this box, on one whose other formats have fast ones
def cpu_plane_slow(p : CpuPlane) : bool => !kq_sb(p.fmt) && p.fmt != KqFmt.q8 && !kernel_backend_has_b32_rows(p.fmt)
