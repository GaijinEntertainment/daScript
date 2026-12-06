options gen2
options persistent_heap
options _dasllama_internal = true

// VERIFY SITE RACE - a two-row verify's dense sites on the Qwen3.6-35B-A3B MLX pack's shapes (mlx4b planes: group-64 affine
// 4-bit codes under BF16 pairs), every form the engine has for them, each through the engine's own stamps and builders:
//
//   dn-proj   the deltanet projections over K 2048: 8192, 4096 and 64 rows (30 of the model's 40 layers)
//   attn-qkv  q, k and v over K 2048: 8192, 512 and 512 rows (the other 10)
//   out       the attention / deltanet out projection over K 4096: 2048 rows (every layer)
//
// The arms: fat1 (one row, the plain step's fused form - the reference), fat1x2 (that form a row, two dispatches), mvb2 (the
// norm seam and the two-row small-batch form a plane), rows8 (the norm seam and the matrix-unit form a plane over a panel of
// eight rows, two live, each plane its own x prep), rg1 / rg2 (the engine's row-grid family at one and two x rows) and
// k1 / k2 / k2-r2 / k2-t128 (`verify_site.metal`, the raw prototype the family was derived from: one and two x rows, two
// weight rows a simdgroup, 128 threads a threadgroup). The out site races its one-row add form, the row forms landing onto y.
//
// A site reads plane copy i % NL, so a chain streams its weights past the last-level cache as a step's layers do. A row is the
// mean and cv of ROUNDS chains of CH sites after 10 warmup chains, beside the plane bytes a second it read once and its cost
// in passes of the one-row form. Each arm's first plane is held to the one-row form's rows.
//
//   bin/daslang -jit modules/dasLLAMA/harness/verify_site_race.das [-- <site> [<arm> [<seconds>]]]
//
// A site and an arm narrow the run to the names holding the word; with seconds the one arm loops for that long and prints
// nothing else - the loop a GPU counter recording reads one kernel shape from.

require daslib/strings_boost
require daslib/fio
require math
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_metal_prefill
require dasllama/dasllama_kqformat
require _race_fixture   // arm_wanted
require _metal_race_fixture   // the chain clock, the read-back compare

let NL = 8
let CH = 12
let CLOCK = RaceClock(sites = CH, rounds = 7, burn = 10)
let EPS = 1e-6
let PANEL = 8   //! the rows8 panel's rows

//! `verify_site.metal`'s args, field for field
struct LabArgs {
    k : uint
    r : uint
    nseg : uint
    eps : float
    rows : uint[3]
    ys : uint[3]
    tg0 : uint[3]
    add : uint
    norm : uint
}

var g_lab_r4 : MetalComputePipeline?   //!< the row-grid kernel at four weight rows a simdgroup
var g_lab_r2 : MetalComputePipeline?   //!< ... at two
var g_lab_args : table<string; MetalBuffer?>   //!< a site's args by "<site> <x rows> <rows a threadgroup>"

//! one plane's NL copies: the codes (16 B a 32-block) and the BF16 halfwords (2 B a block)
struct Plane {
    q : MetalBuffer?
    s : MetalBuffer?
    rows : int64
    blocks : int64   //! a copy's blocks
    y : MetalBuffer?   //! PANEL rows of `rows` floats
    u_rows : MetalBuffer?
}

struct Site {
    name : string
    n : int64
    add : bool   //! the out projection: one plane, its rows onto the residual
    planes : array<Plane>
}

def plane_of(rows, n : int64; seed : uint) : Plane {
    let nblk = rows * n / 32l
    var p = Plane(q = metal_buffer_from(g_dev, uint64(int64(NL) * nblk * 16l), null), s = metal_buffer_from(g_dev, uint64(int64(NL) * nblk * 2l), null),
        rows = rows, blocks = nblk, y = metal_buffer_from(g_dev, uint64(int64(PANEL) * rows * 4l), null), u_rows = race_uniform_u32(g_dev, uint(rows)))
    unsafe {
        var pq = reinterpret<uint?>(metal_buffer_contents(p.q))
        var h = seed
        for (i in range64(int64(NL) * nblk * 4l)) {
            h = h * 2654435761u + 40503u
            pq[i] = h
        }
        var ps = reinterpret<uint16?>(metal_buffer_contents(p.s))
        for (b in range64(int64(NL) * nblk)) {
            let v = int((b >> 1l) % 8l)
            ps[b] = uint16((b & 1l) == 0l ? 0x3C00 + v : 0xBC80 + v)
        }
    }
    return p
}

def site_of(name : string; n : int64; add : bool; rows : array<int64>) : Site {
    var s = Site(name = name, n = n, add = add)
    for (r, i in rows, count()) {
        s.planes |> push(plane_of(r, n, uint(i + 1) * 7919u))
    }
    return <- s
}

def seg_of(var p : Plane; copy : int; ys : int64 = 0l) : KqFatSeg {
    let c = uint64(copy % NL)
    return KqFatSeg(bq = p.q, qoff = c * uint64(p.blocks * 16l), bs = p.s, soff = c * uint64(p.blocks * 2l), doff = c * uint64(p.blocks * 2l),
        yoff = 0ul, rows = p.rows, fmt = KqFmt.mlx4b, ys = ys)
}

//! the step's shared buffers: a panel of PANEL rows of x (two live), its second row alone, the norm row, the normed panel
struct Rig {
    bx : MetalBuffer?
    bx1 : MetalBuffer?
    bnw : MetalBuffer?
    bxn : MetalBuffer?
    u_n : MetalBuffer?
    u_eps : MetalBuffer?
}

def rig_of(n : int64) : Rig {
    var inscope x <- [for (i in range(PANEL * int(n))); i < 2 * int(n) ? 0.013 * float((i * 7 + i / int(n) * 3) % 23 - 11) : 0.0]
    var inscope x1 <- [for (i in range64(n)); x[n + i]]
    var inscope w <- [for (_i in range64(n)); 1.0]
    return Rig(bx = metal_buffer_from(g_dev, uint64(int64(PANEL) * n * 4l), unsafe(addr<void?>(x[0]))),
        bx1 = metal_buffer_from(g_dev, uint64(n * 4l), unsafe(addr<void?>(x1[0]))), bnw = metal_buffer_from(g_dev, uint64(n * 4l), unsafe(addr<void?>(w[0]))),
        bxn = metal_buffer_from(g_dev, uint64(int64(PANEL) * n * 4l), null), u_n = race_uniform_u32(g_dev, uint(n)), u_eps = scalar_buffer(metal_new_buffer(g_dev, 4ul), EPS))
}

//! the two-row small-batch form of plane `p` over `bx` into its y, the K-split stamp where the engine takes it
def mvb2(enc : MetalComputeEncoder?; var p : Plane; g : Rig; n : int64; bx : MetalBuffer?; copy : int) {
    let sg = seg_of(p, copy)
    var mv = KqMvArgs(ndim = uint(n), ddim = uint(p.rows), ys = uint(p.rows), nr = 2u)
    if (b32_narrow(p.rows, n, 2l)) {
        enc_b32_mvb2_mlx4b_ks_c(enc, sg.bq, sg.qoff, sg.bs, sg.soff, bx, 0ul, p.y, 0ul, g.u_n, p.u_rows, mv, p.rows, 1l)
    } else {
        enc_b32_mvb2_mlx4b_c(enc, sg.bq, sg.qoff, sg.bs, sg.soff, bx, 0ul, p.y, 0ul, g.u_n, p.u_rows, mv, p.rows, 1l)
    }
}

//! the row-grid kernel over a site's planes in one dispatch: `xr` x rows on the grid's x, `tg` threads a threadgroup of `rw`
//! weight rows a simdgroup, the norm folded on a normed site, the sums onto y on the out site
def rowgrid(enc : MetalComputeEncoder?; var s : Site; g : Rig; copy : int; xr, tg, rw : int) {
    let per = rw * tg / 32
    let key = "{s.name} {xr} {per}"
    var tgs = 0u
    for (p in s.planes) {
        tgs += uint((p.rows + int64(per) - 1l) / int64(per))
    }
    if (!key_exists(g_lab_args, key)) {
        var a = LabArgs(k = uint(s.n), r = uint(xr), nseg = uint(length(s.planes)), eps = EPS, add = s.add ? 1u : 0u, norm = s.add ? 0u : 1u)
        var at = 0u
        for (p, i in s.planes, count()) {
            a.rows[i] = uint(p.rows)
            a.ys[i] = uint(p.rows)
            a.tg0[i] = at
            at += uint((p.rows + int64(per) - 1l) / int64(per))
        }
        g_lab_args |> insert(key, metal_buffer_from(g_dev, uint64(typeinfo sizeof(type<LabArgs>)), unsafe(addr<void?>(a))))
    }
    metal_set_pipeline(enc, rw == 4 ? g_lab_r4 : g_lab_r2)
    for (i in range(3)) {   //! an absent plane's slots bind plane 0's
        var p & = unsafe(s.planes[i < length(s.planes) ? i : 0])
        let sg = seg_of(p, copy)
        metal_set_buffer(enc, sg.bq, sg.qoff, i * 3)
        metal_set_buffer(enc, sg.bs, sg.soff, i * 3 + 1)
        metal_set_buffer(enc, p.y, 0ul, i * 3 + 2)
    }
    metal_set_buffer(enc, g.bx, 0ul, 9)
    metal_set_buffer(enc, g_lab_args?[key] ?? null, 0ul, 10)
    metal_set_buffer(enc, g.bnw, 0ul, 11)
    metal_dispatch_threadgroups(enc, uint3(uint(xr), tgs, 1u), uint3(uint(tg), 1u, 1u))
}

def rows8(enc : MetalComputeEncoder?; var p : Plane; g : Rig; n : int64; bx : MetalBuffer?; copy : int) : bool {
    let sg = seg_of(p, copy)
    return pf_enc_rows8_kq_planes(enc, KqFmt.mlx4b, sg.bq, sg.qoff, sg.bs, sg.soff, sg.soff, p.rows, n, p.rows, bx, p.y, 0ul, g.u_n, p.u_rows)
}

//! the out site's one plane under `arm`: the sums onto y
def step_out(enc : MetalComputeEncoder?; var p : Plane; g : Rig; n : int64; arm : string; i : int; xr : int64) : bool {
    if (arm == "fat1" || arm == "fat1x2") {
        enc_kq_fat_add(enc, seg_of(p, i), g.bx, n, p.y, p.y)
        if (arm == "fat1x2") {
            enc_kq_fat_add(enc, seg_of(p, i), g.bx1, n, p.y, p.y)
        }
        return true
    }
    if (arm == "rg1" || arm == "rg2") {
        enc_kq_rowgrid_add(enc, seg_of(p, i, p.rows), g.bx, n, p.y, xr)
        return true
    }
    if (arm == "mvb2") {   //! stored, where the engine's verify adds through a seam
        mvb2(enc, p, g, n, g.bx, i)
        return true
    }
    return arm == "rows8" && rows8(enc, p, g, n, g.bx, i)
}

//! one site of `arm` at chain step `i`; false where the arm does not serve the site
def step(enc : MetalComputeEncoder?; var s : Site; g : Rig; arm : string; i : int) : bool {
    let n = s.n
    let np = length(s.planes)
    if (starts_with(arm, "k")) {   //! k<x rows>[-r2 | -t128]: the prototype kernel, four rows a simdgroup and 64 threads unless named
        rowgrid(enc, s, g, i, arm == "k1" ? 1 : 2, find(arm, "t128") >= 0 ? 128 : 64, find(arm, "r2") >= 0 ? 2 : 4)
        return true
    }
    let xr = arm == "rg2" ? 2l : 1l
    return step_out(enc, s.planes[0], g, n, arm, i, xr) if (s.add)
    var segs : KqFatSeg[3]
    for (k in range(np)) {
        segs[k] = seg_of(s.planes[k], i, s.planes[k].rows)
    }
    let y1 = np > 1 ? s.planes[1].y : null
    let y2 = np > 2 ? s.planes[2].y : null
    if (arm == "fat1" || arm == "fat1x2") {
        enc_kq_fat_norm(enc, segs, np, g.bx, n, g.bnw, EPS, s.planes[0].y, y1, y2)
        if (arm == "fat1x2") {
            enc_kq_fat_norm(enc, segs, np, g.bx1, n, g.bnw, EPS, s.planes[0].y, y1, y2)
        }
        return true
    }
    if (arm == "rg1" || arm == "rg2") {
        enc_kq_rowgrid_norm(enc, segs, np, g.bx, n, g.bnw, EPS, s.planes[0].y, y1, y2, xr)
        return true
    }
    if (arm == "mvb2") {
        enc_rms_b(enc, g.bx, 0ul, g.bnw, g.bxn, g.u_n, g.u_eps, 2l)
        for (p in s.planes) {
            mvb2(enc, p, g, n, g.bxn, i)
        }
        return true
    }
    return false if (arm != "rows8")
    enc_rms_b(enc, g.bx, 0ul, g.bnw, g.bxn, g.u_n, g.u_eps, int64(PANEL))
    for (p in s.planes) {
        return false if (!rows8(enc, p, g, n, g.bxn, i))
    }
    return true
}

//! plane 0's first `rows` floats after one site of `arm` at copy 0, the residual zeroed first on the add site
def first_rows(var s : Site; g : Rig; arm : string; rows : int64) : array<float> {
    if (s.add) {
        unsafe {
            var py = reinterpret<float?>(metal_buffer_contents(s.planes[0].y))
            for (k in range64(int64(PANEL) * s.planes[0].rows)) {
                py[k] = 0.0
            }
        }
    }
    var err = ""
    var gms = 0.0lf
    with_compute_encoder_timed(g_queue, err, gms) $(enc) {
        step(enc, s, g, arm, 0)
    }
    return <- buf_download(s.planes[0].y, int(rows), type<float>)
}

def race(var s : Site; want_arm : string; loop_s : int) {
    let g = rig_of(s.n)
    var bytes = 0.0lf
    for (p in s.planes) {
        bytes += double(p.blocks * 18l)
    }
    if (loop_s > 0) {
        let t0 = ref_time_ticks()
        var chains = 0
        while (get_time_usec(t0) < loop_s * 1000000) {
            chain_ms(g_queue, CH) $(enc; i) {
                step(enc, s, g, want_arm, i)
            }
            chains++
        }
        print("{s.name} {want_arm}: looped {chains} chains of {CH} sites\n")
        return
    }
    print("\n{s.name}: K {s.n}, {bytes / 1048576.0lf:.1f} MB of planes a site, {NL} copies\n")
    var inscope ref <- first_rows(s, g, "fat1", s.planes[0].rows)
    var base = 0.0lf
    for (_w in range(3)) {   //! the clocks up before the first timed arm
        site_us(g_queue, CLOCK) $(enc; i) {
            step(enc, s, g, "fat1", i)
        }
    }
    for (arm in ["fat1", "fat1x2", "mvb2", "rows8", "rg1", "rg2", "k1", "k2", "k2-r2", "k2-t128"]) {
        continue if (arm != "fat1" && !arm_wanted(want_arm, arm, true))
        var enc_ok = false
        var err = ""
        var gms = 0.0lf
        with_compute_encoder_timed(g_queue, err, gms) $(enc) {
            enc_ok = step(enc, s, g, arm, 0)
        }
        if (!enc_ok) {
            print("{arm}\tdoes not serve this site\n")
            continue
        }
        var rel = 0.0
        if (arm != "fat1x2" && arm != "rg1" && arm != "k1") {   //! row 0 of plane 0 against the one-row form's (the seamless arm reads raw x)
            var inscope got <- first_rows(s, g, arm, s.planes[0].rows)
            rel = held(got, ref, 1.0).diff / max(held(got, ref, 1.0).bound, 1e-30)
        }
        let t = site_us(g_queue, CLOCK) $(enc; i) {
            step(enc, s, g, arm, i)
        }
        if (!t.ok) {
            refused_row(arm)
            continue
        }
        if (arm == "fat1") {
            base = t.us
        }
        print("{arm}\t{t.us:8.2f} us a site  cv {t.cv:4.1f}%  {bytes / (t.us * 1000.0lf):6.1f} GB/s  {t.us / base:5.2f} passes  row 0 off the one-row form by {rel}{t.cv > 3.0lf ? "  VOID" : ""}\n")
    }
}

[export]
def main() : int {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (!metal_common_init() || !metal_decode_init() || !metal_prefill_pso_init()) {
            print("verify_site_race: the Metal drivers did not come up\n")
            return 1
        }
        var err = ""
        let src = fread("modules/dasLLAMA/harness/verify_site.metal")
        g_lab_r4 = pso_from_source(g_dev, src, "lab_rowgrid_r4", true, err)
        g_lab_r2 = pso_from_source(g_dev, src, "lab_rowgrid_r2", true, err)
        if (g_lab_r4 == null || g_lab_r2 == null) {
            print("verify_site_race: verify_site.metal - {err}\n")
            return 1
        }
        var args <- get_command_line_arguments()
        var at = length(args)
        for (a, i in args, count()) {
            if (a == "--") {
                at = i + 1
            }
        }
        let want_site = at < length(args) ? args[at] : ""
        let want_arm = at + 1 < length(args) ? args[at + 1] : ""
        let loop_s = at + 2 < length(args) ? to_int(args[at + 2]) : 0
        var sites <- [site_of("dn-proj", 2048l, false, [8192l, 4096l, 64l]), site_of("attn-qkv", 2048l, false, [8192l, 512l, 512l]),
            site_of("out", 4096l, true, [2048l])]
        for (s in sites) {
            continue if (!empty(want_site) && find(s.name, want_site) < 0)
            race(s, want_arm, loop_s)
        }
        return 0
    } else {
        print("verify_site_race: no das_metal in this build\n")
        return 0
    }
}
