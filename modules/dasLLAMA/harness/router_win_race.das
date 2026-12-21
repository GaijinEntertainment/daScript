options gen2
options persistent_heap
options _dasllama_internal = true
options _function_length = 0   // main is one flat ladder: a case's planes, then every arm checked and timed on them

// ROUTER WINDOW RACE - the prefill window's router-shaped GEMV sites on Flash-Next (dim 2560, four hyper-connection
// streams, 512 experts, 48 deltanet heads), one family a site:
//   router  the expert router (512 f16 blob rows) and the shared-expert gate (the blob's row 512) over the block input
//           rows, x f32 rounded to halves (`MetalMoeRouterHalfB` twice today); every arm writes both outputs
//   inject  a hyper-connection site's injection logits: 4 f32 rows over the 10240-wide normed streams (`MetalMoeRouterB`)
//   beta    a deltanet layer's beta (or alpha) rows: 48 f32 rows over the block input rows (`MetalMoeRouterB`)
// The engine's stamps are the baselines; the engine's half tile (`MetalHalfMulMmTH128` / `TH` over the `MetalHalfRows`
// twin) races beside them; the other forms are raw MSL in router_win_race.metal. Every arm is held to a host oracle
// (double accumulation over the halves the stamp reads) on sampled rows, and to the baseline on every row (the router's
// top-10 picks); NaN sentinels lie ahead of and past the weight rows, the x rows and the outputs, the weight rows sit at a
// non-zero layer offset. A timed figure is a chain of CH dispatches in one command buffer rotating over NL weight layers
// and NX x copies, BURN chains dropped and ROUNDS timed; the median a dispatch and the chains' cv (past 3% voids it).
//
//   bin/daslang -jit modules/dasLLAMA/harness/router_win_race.das -- [check] [case=<name,..>] [arms=<name,..>]

require daslib/fio
require daslib/strings_boost
require math
require daslib/math_bits
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_metal_prefill
require dasllama/dasllama_gpu_kernels_common
require _race_fixture
require _metal_race_fixture
require ../../../utils/serverbench/_row_stats.das

let NL = 12            //! the weight layers a chain rotates over
let XLEAD = 2          //! NaN rows ahead of a copy's x rows (the stamps' `col0`)
let XTAIL = 8          //! NaN rows past them
let ROUNDS = 25
let BURN = 5
let HELD_REL = 1e-3
let SAMPLES = 64       //! the rows held to the oracle
let TOPK = 10

enum Fam {
    router
    inject
    beta
}

struct Case {
    name : string
    fam : Fam
    rows : int
}

enum Kind {
    stamp_b    //! the engine's position-blocked stamp (router: twice, the gate its second dispatch)
    stamp_1    //! the engine's one-column stamp (router: twice)
    th         //! the engine's half tile over the half twin, the gate on the stamp
    mt         //! rw_mt
    thr        //! rw_thr
    sv         //! rw_sv
}

struct Arm {
    name : string
    fam : Fam
    kind : Kind
    src : string = ""        //! defines ahead of the .metal file
    mt : int = 64
    nt : int = 64
    sg : int = 4
    xhalf : bool = false     //! mt/th: x read as the half twin the pre-pass writes
    nopre : bool = false     //! timed without the pre-pass (a producer that writes the twin, as hc_mix could)
    fused : bool = false     //! router: the gate's row in the same dispatch (513 outputs)
    r : int = 8              //! thr: rows a threadgroup
    cb : int = 1             //! sv: rows a simdgroup
    maxrows : int = 1 << 30
    part : int = 0           //! router stamp_b, timed only: 1 the expert rows alone, 2 the gate's row alone
}

def private cases() : array<Case> {
    return <- [Case(name = "r_win", fam = Fam.router, rows = 3866), Case(name = "r_256", fam = Fam.router, rows = 256),
               Case(name = "r_1024", fam = Fam.router, rows = 1024), Case(name = "r_4096", fam = Fam.router, rows = 4096),
               Case(name = "r_8", fam = Fam.router, rows = 8), Case(name = "r_1", fam = Fam.router, rows = 1),
               Case(name = "i_win", fam = Fam.inject, rows = 3866), Case(name = "i_256", fam = Fam.inject, rows = 256),
               Case(name = "i_1024", fam = Fam.inject, rows = 1024), Case(name = "i_4096", fam = Fam.inject, rows = 4096),
               Case(name = "i_8", fam = Fam.inject, rows = 8), Case(name = "i_1", fam = Fam.inject, rows = 1),
               Case(name = "b_win", fam = Fam.beta, rows = 3866), Case(name = "b_256", fam = Fam.beta, rows = 256),
               Case(name = "b_1024", fam = Fam.beta, rows = 1024), Case(name = "b_4096", fam = Fam.beta, rows = 4096),
               Case(name = "b_8", fam = Fam.beta, rows = 8), Case(name = "b_1", fam = Fam.beta, rows = 1)]
}

def private mtd(xhalf, fused, wf32 : bool; relax : bool = true) : string =>
    "#define MTK 1\n#define EPI {fused ? 1 : 0}\n{xhalf ? "#define XHALF 1\n" : ""}{wf32 ? "#define WF32 1\n" : ""}{relax ? "" : "#define RELAX false\n"}"

def private arms() : array<Arm> {
    let R = Fam.router
    let I = Fam.inject
    let B = Fam.beta
    return <- [Arm(name = "stamp_b", fam = R, kind = Kind.stamp_b), Arm(name = "stamp_rows", fam = R, kind = Kind.stamp_b, part = 1),
               Arm(name = "stamp_gate", fam = R, kind = Kind.stamp_b, part = 2), Arm(name = "stamp_1", fam = R, kind = Kind.stamp_1, maxrows = 8),
               Arm(name = "th_eng", fam = R, kind = Kind.th, xhalf = true),
               Arm(name = "th_eng_np", fam = R, kind = Kind.th, xhalf = true, nopre = true),
               Arm(name = "mt_f_64x64", fam = R, kind = Kind.mt, src = mtd(false, true, false), mt = 64, nt = 64, fused = true),
               Arm(name = "mt_f_128x64", fam = R, kind = Kind.mt, src = mtd(false, true, false), mt = 128, nt = 64, fused = true),
               Arm(name = "mt_f_32x64", fam = R, kind = Kind.mt, src = mtd(false, true, false), mt = 32, nt = 64, fused = true),
               Arm(name = "mt_f_64x128", fam = R, kind = Kind.mt, src = mtd(false, true, false), mt = 64, nt = 128, fused = true),
               Arm(name = "mt_f_128x128", fam = R, kind = Kind.mt, src = mtd(false, true, false), mt = 128, nt = 128, fused = true),
               Arm(name = "mt_f_64x32", fam = R, kind = Kind.mt, src = mtd(false, true, false), mt = 64, nt = 32, fused = true),
               Arm(name = "mt_f_16x64", fam = R, kind = Kind.mt, src = mtd(false, true, false), mt = 16, nt = 64, fused = true),
               Arm(name = "mt_f_8x64", fam = R, kind = Kind.mt, src = mtd(false, true, false), mt = 8, nt = 64, fused = true),
               Arm(name = "mt_f_8x32_sg1", fam = R, kind = Kind.mt, src = mtd(false, true, false), mt = 8, nt = 32, sg = 1, fused = true),
               Arm(name = "mt_f_64x64_exact", fam = R, kind = Kind.mt, src = mtd(false, true, false, false), mt = 64, nt = 64, fused = true),
               Arm(name = "mt_f_64x64_st", fam = R, kind = Kind.mt, src = mtd(false, false, false), mt = 64, nt = 64),
               Arm(name = "mt_h_64x64", fam = R, kind = Kind.mt, src = mtd(true, true, false), mt = 64, nt = 64, xhalf = true, fused = true),
               Arm(name = "mt_h_128x64", fam = R, kind = Kind.mt, src = mtd(true, true, false), mt = 128, nt = 64, xhalf = true, fused = true),
               Arm(name = "mt_h_64x64_np", fam = R, kind = Kind.mt, src = mtd(true, true, false), mt = 64, nt = 64, xhalf = true, fused = true, nopre = true),
               Arm(name = "mt_h_128x64_np", fam = R, kind = Kind.mt, src = mtd(true, true, false), mt = 128, nt = 64, xhalf = true, fused = true, nopre = true),
               Arm(name = "thr_r1", fam = R, kind = Kind.thr, src = "#define R 1\n", r = 1, maxrows = 8),
               Arm(name = "thr_r4", fam = R, kind = Kind.thr, src = "#define R 4\n", r = 4),
               Arm(name = "stamp_b", fam = I, kind = Kind.stamp_b),
               Arm(name = "sv_cb1", fam = I, kind = Kind.sv, src = "#define NE 4\n#define CB 1\n", cb = 1),
               Arm(name = "sv_cb2", fam = I, kind = Kind.sv, src = "#define NE 4\n#define CB 2\n", cb = 2),
               Arm(name = "sv_cb4", fam = I, kind = Kind.sv, src = "#define NE 4\n#define CB 4\n", cb = 4),
               Arm(name = "sv_cb8", fam = I, kind = Kind.sv, src = "#define NE 4\n#define CB 8\n", cb = 8),
               Arm(name = "mt32_64x16", fam = I, kind = Kind.mt, src = mtd(false, true, true), mt = 64, nt = 16),
               Arm(name = "mt32_128x16", fam = I, kind = Kind.mt, src = mtd(false, true, true), mt = 128, nt = 16),
               Arm(name = "mt32_32x16", fam = I, kind = Kind.mt, src = mtd(false, true, true), mt = 32, nt = 16),
               Arm(name = "mt32_64x16_exact", fam = I, kind = Kind.mt, src = mtd(false, true, true, false), mt = 64, nt = 16),
               Arm(name = "stamp_b", fam = B, kind = Kind.stamp_b),
               Arm(name = "sv_cb1", fam = B, kind = Kind.sv, src = "#define NE 48\n#define CB 1\n", cb = 1),
               Arm(name = "sv_cb2", fam = B, kind = Kind.sv, src = "#define NE 48\n#define CB 2\n", cb = 2),
               Arm(name = "mt32_64x64", fam = B, kind = Kind.mt, src = mtd(false, true, true), mt = 64, nt = 64),
               Arm(name = "mt32_128x64", fam = B, kind = Kind.mt, src = mtd(false, true, true), mt = 128, nt = 64),
               Arm(name = "mt32_32x64", fam = B, kind = Kind.mt, src = mtd(false, true, true), mt = 32, nt = 64),
               Arm(name = "mt32_64x32", fam = B, kind = Kind.mt, src = mtd(false, true, true), mt = 64, nt = 32),
               Arm(name = "mt32_16x64", fam = B, kind = Kind.mt, src = mtd(false, true, true), mt = 16, nt = 64),
               Arm(name = "mt32_64x64_exact", fam = B, kind = Kind.mt, src = mtd(false, true, true, false), mt = 64, nt = 64)]
}

//! the site's shape: the outputs a row (`ne`), the weight rows a layer holds (`nw`: the router's 512 and the gate's row)
struct Shape {
    dim : int
    ne : int
    nw : int
    half_w : bool
}

def private shape_of(f : Fam) : Shape {
    if (f == Fam.router) {
        return Shape(dim = 2560, ne = 512, nw = 513, half_w = true)
    }
    if (f == Fam.inject) {
        return Shape(dim = 10240, ne = 4, nw = 4, half_w = false)
    }
    return Shape(dim = 2560, ne = 48, nw = 48, half_w = false)
}

struct RwArgs {
    rows : uint
    dim : uint
    ne : uint
    ldy : uint
    nsplit : uint
    ldx : uint
}

//! the case's planes on the device and the host oracle on the sampled rows
struct Planes {
    s : Shape
    rows : int
    mp : int                       //! the rows padded to the tile's 32 (the half twin's and the tile's output rows)
    lw : int                       //! a weight layer's elements
    bw : MetalBuffer?              //! NL + 2 layers: a NaN one, the NL live ones, a NaN one
    bx : array<MetalBuffer?>       //! NX copies of [XLEAD NaN rows | rows | XTAIL NaN rows] f32
    bxh : array<MetalBuffer?>      //! NX half twins of mp rows
    by : MetalBuffer?              //! [1 NaN row | mp rows | 8 NaN rows] x ne
    bg : MetalBuffer?              //! the gate: [32 NaN | mp | 64 NaN]
    brb : MetalBuffer?
    bargs : MetalBuffer?           //! RwArgs, x as the f32 rows
    bargs_f : MetalBuffer?         //! ... with the gate's row (ne + 1 outputs) for the fused forms
    u_dim : MetalBuffer?
    u_ne : MetalBuffer?
    sample : array<int>
    want : array<float>            //! sample x nw
}

let YLEAD = 1
let GLEAD = 32

def private nan_f() : float => uint_bits_to_float(0x7FC00000u)

def private yoff(p : Planes) : int => YLEAD * p.s.ne
def private ylen(p : Planes) : int => (YLEAD + p.mp + 8) * p.s.ne
def private glen(p : Planes) : int => GLEAD + p.mp + 64

def private args_buf(dev : MetalDevice?; a : RwArgs) : MetalBuffer? => metal_buffer_from(dev, uint64(typeinfo sizeof(a)), unsafe(addr<void?>(a)))

//! an operand as the stamp reads it: rounded to halves on a half site, as it stands on an f32 one
def private operand_of(f : array<float>; half : bool) : array<float> =>
    <- half ? [for (v in half_of(f)); float(v)] : clone_to_move(f)

def private make_planes(dev : MetalDevice?; c : Case) : Planes {
    let s = shape_of(c.fam)
    var p = Planes(s = s, rows = c.rows, mp = (c.rows + 31) / 32 * 32, lw = s.nw * s.dim)
    let nx = c.rows >= 1024 ? 2 : 6
    var inscope wf <- race_fill(s.nw * s.dim, 1, s.half_w ? 0.1 : 0.05, 0.0, 5u)
    var inscope xf <- race_fill(c.rows * s.dim, 2, 4.0, 0.0, 11u)
    //! the operands as the stamp reads them: the router's x rounded to halves; f32 sites read both as they stand
    var inscope wr <- operand_of(wf, s.half_w)
    var inscope xr <- operand_of(xf, s.half_w)
    if (s.half_w) {
        var inscope wh <- half_of(wf)
        p.bw = metal_buffer_from(dev, uint64((NL + 2) * p.lw) * 2ul, null)
        unsafe {
            var ph = reinterpret<uint16?>(metal_buffer_contents(p.bw))
            for (i in range64(int64(NL + 2) * int64(p.lw))) {
                ph[i] = uint16(0x7E00)
            }
            for (l in range(NL)) {
                memcpy(ph + int64((l + 1) * p.lw), addr(wh[0]), int64(p.lw) * 2l)
            }
        }
    } else {
        p.bw = metal_buffer_from(dev, uint64((NL + 2) * p.lw) * 4ul, null)
        unsafe {
            var pf = reinterpret<float?>(metal_buffer_contents(p.bw))
            for (i in range64(int64(NL + 2) * int64(p.lw))) {
                pf[i] = nan_f()
            }
            for (l in range(NL)) {
                memcpy(pf + int64((l + 1) * p.lw), addr(wf[0]), int64(p.lw) * 4l)
            }
        }
    }
    let xrows = XLEAD + c.rows + XTAIL
    p.bx |> reserve(nx)
    for (_j in range(nx)) {
        var b = metal_buffer_from(dev, uint64(xrows * s.dim) * 4ul, null)
        unsafe {
            var pf = reinterpret<float?>(metal_buffer_contents(b))
            for (i in range64(int64(xrows) * int64(s.dim))) {
                pf[i] = nan_f()
            }
            memcpy(pf + int64(XLEAD * s.dim), addr(xf[0]), int64(c.rows * s.dim) * 4l)
        }
        p.bx |> push(b)
        if (s.half_w) {
            var bh = metal_buffer_from(dev, uint64(p.mp * s.dim) * 2ul, null)
            unsafe {
                var ph = reinterpret<uint16?>(metal_buffer_contents(bh))
                for (i in range64(int64(p.mp) * int64(s.dim))) {
                    ph[i] = uint16(0x7E00)
                }
            }
            p.bxh |> push(bh)
        }
    }
    p.by = metal_buffer_from(dev, uint64(ylen(p)) * 4ul, null)
    p.bg = metal_buffer_from(dev, uint64(glen(p)) * 4ul, null)
    p.brb = metal_buffer_from(dev, 4096ul, null)
    p.bargs = args_buf(dev, RwArgs(rows = uint(c.rows), dim = uint(s.dim), ne = uint(s.ne), ldy = uint(s.ne), nsplit = uint(s.ne), ldx = uint(s.dim)))
    p.bargs_f = args_buf(dev, RwArgs(rows = uint(c.rows), dim = uint(s.dim), ne = uint(s.nw), ldy = uint(s.ne), nsplit = uint(s.ne), ldx = uint(s.dim)))
    p.u_dim = race_uniform_u32(dev, uint(s.dim))
    p.u_ne = race_uniform_u32(dev, uint(s.ne))
    if (c.rows <= SAMPLES) {
        p.sample <- [for (r in range(c.rows)); r]
    } else {
        p.sample <- [for (i in range(SAMPLES)); i * (c.rows - 1) / (SAMPLES - 1)]
    }
    p.want |> resize(length(p.sample) * s.nw)
    for (r, si in p.sample, range(length(p.sample))) {
        for (e in range(s.nw)) {
            var acc = 0.0lf
            let wb = e * s.dim
            let xb = r * s.dim
            for (k in range(s.dim)) {
                acc += double(wr[wb + k]) * double(xr[xb + k])
            }
            p.want[si * s.nw + e] = float(acc)
        }
    }
    return <- p
}

def private release_planes(var p : Planes) {
    metal_release(p.bw)
    for (b in p.bx) {
        metal_release(b)
    }
    for (b in p.bxh) {
        metal_release(b)
    }
    for (b in [p.by, p.bg, p.brb, p.bargs, p.bargs_f, p.u_dim, p.u_ne]) {
        metal_release(b)
    }
}

//! the engine's pipelines the arms dispatch
struct Engine {
    half_b : MetalComputePipeline?
    half_1 : MetalComputePipeline?
    f32_b : MetalComputePipeline?
    th : MetalComputePipeline?
    th128 : MetalComputePipeline?
    cvt : MetalComputePipeline?
}

//! the router stamp's args: `ne` rows from weight row `row0` of layer l, the window's columns from the copy's first live row
def private stamp_args(p : Planes; l, ne, row0 : int; gate : bool) : GkRouterArgs {
    var ka = moe_router_args(int64(ne), int64(p.s.dim), int64(p.rows))
    ka.woff = uint((l + 1) * p.lw + row0 * p.s.dim)
    ka.col0 = uint(XLEAD)
    ka.obase = uint(gate ? GLEAD - XLEAD : yoff(p) - XLEAD * ne)
    return ka
}

def private enc_pre(enc : MetalComputeEncoder?; eng : Engine; p : Planes; j : int) {
    var a = gk_f16_rows_args(uint(p.rows * p.s.dim))
    a.xoff = uint(XLEAD * p.s.dim)
    enc_half_rows_pso(enc, eng.cvt, p.bx[j], p.bxh[j], 0ul, a, int64((p.rows * p.s.dim + 3) / 4))
    metal_memory_barrier(enc)
}

//! the arm's dispatches over weight layer l and x copy j
def private enc_arm(enc : MetalComputeEncoder?; eng : Engine; pso : MetalComputePipeline?; a : Arm; p : Planes; l, j : int; timed : bool) {
    let s = p.s
    let gate_stamp = s.half_w && !a.fused && a.part != 1
    if (a.part == 2) {
    } elif (a.kind == Kind.stamp_b || a.kind == Kind.stamp_1) {
        var ka = stamp_args(p, l, s.ne, 0, false)
        if (!s.half_w) {
            enc_moe_router_b_pso(enc, eng.f32_b, p.bw, p.bx[j], p.by, p.brb, ka, int64(s.ne), int64(p.rows))
        } elif (a.kind == Kind.stamp_b) {
            enc_moe_router_half_b_pso(enc, eng.half_b, p.bw, p.bx[j], p.by, p.brb, ka, int64(s.ne), int64(p.rows))
        } else {
            enc_moe_router_half_pso(enc, eng.half_1, p.bw, p.bx[j], p.by, p.brb, ka, int64(s.ne), int64(p.rows))
        }
    } elif (a.kind == Kind.th) {
        if (!(timed && a.nopre)) {
            enc_pre(enc, eng, p, j)
        }
        let woff = uint64((l + 1) * p.lw) * 2ul
        let yb = uint64(yoff(p)) * 4ul
        var r0 = 0
        if (p.mp >= 128 && p.mp / 128 * (s.ne / 64) >= 64) {
            r0 = p.mp / 128 * 128
            enc_gemm_hmm_th128_pso(enc, eng.th128, p.bw, woff, p.bxh[j], 0ul, p.by, yb, p.u_dim, p.u_ne, int64(r0), int64(s.ne))
        }
        if (p.mp > r0) {
            enc_gemm_hmm_th_pso(enc, eng.th, p.bw, woff, p.bxh[j], uint64(r0 * s.dim) * 2ul, p.by, yb + uint64(r0 * s.ne) * 4ul,
                p.u_dim, p.u_ne, int64(p.mp - r0), int64(s.ne))
        }
    } elif (a.kind == Kind.mt) {
        if (a.xhalf && !(timed && a.nopre)) {
            enc_pre(enc, eng, p, j)
        }
        let nout = a.fused ? s.nw : s.ne
        metal_set_pipeline(enc, pso)
        metal_set_buffer(enc, p.bw, uint64((l + 1) * p.lw) * (s.half_w ? 2ul : 4ul), 0)
        if (a.xhalf) {
            metal_set_buffer(enc, p.bxh[j], 0ul, 1)
        } else {
            metal_set_buffer(enc, p.bx[j], uint64(XLEAD * s.dim) * 4ul, 1)
        }
        metal_set_buffer(enc, p.by, uint64(yoff(p)) * 4ul, 2)
        metal_set_buffer(enc, p.bg, uint64(GLEAD) * 4ul, 3)
        metal_set_buffer(enc, a.fused ? p.bargs_f : p.bargs, 0ul, 5)
        metal_dispatch_threadgroups(enc, uint3(uint((p.rows + a.mt - 1) / a.mt), uint((nout + a.nt - 1) / a.nt), 1u), uint3(uint(a.sg * 32), 1u, 1u))
    } elif (a.kind == Kind.thr) {
        metal_set_pipeline(enc, pso)
        metal_set_buffer(enc, p.bw, uint64((l + 1) * p.lw) * 2ul, 0)
        metal_set_buffer(enc, p.bx[j], uint64(XLEAD * s.dim) * 4ul, 1)
        metal_set_buffer(enc, p.by, uint64(yoff(p)) * 4ul, 2)
        metal_set_buffer(enc, p.bg, uint64(GLEAD) * 4ul, 3)
        metal_set_buffer(enc, p.bargs_f, 0ul, 5)
        metal_dispatch_threadgroups(enc, uint3(uint((p.rows + a.r - 1) / a.r), uint((s.nw + 255) / 256), 1u), uint3(256u, 1u, 1u))
    } else {
        metal_set_pipeline(enc, pso)
        metal_set_buffer(enc, p.bw, uint64((l + 1) * p.lw) * 4ul, 0)
        metal_set_buffer(enc, p.bx[j], uint64(XLEAD * s.dim) * 4ul, 1)
        metal_set_buffer(enc, p.by, uint64(yoff(p)) * 4ul, 2)
        metal_set_buffer(enc, p.bargs, 0ul, 5)
        let per = 4 * a.cb
        metal_dispatch_threadgroups(enc, uint3(uint((p.rows + per - 1) / per), 1u, 1u), uint3(128u, 1u, 1u))
    }
    if (gate_stamp && (a.kind != Kind.thr)) {
        var kg = stamp_args(p, l, 1, s.ne, true)
        enc_moe_router_half_b_pso(enc, eng.half_b, p.bw, p.bx[j], p.bg, p.brb, kg, 1l, int64(p.rows))
    }
}

//! an arm's outputs against the oracle and the baseline
struct Check {
    rel : float              //! the largest difference over the sampled rows, over the oracle's largest magnitude
    vs_base : float          //! the largest difference from the baseline over every row, over the same magnitude
    nonfinite : int
    sentinel_bad : int       //! NaN sentinels written (ahead of or past the outputs)
    flips : int              //! router: top-10 picks that differ from the baseline's, over every row
    rows_flipped : int
}

def private top_of(y : array<float>; base, n : int) : array<int> {
    var picks : array<int>
    picks |> reserve(TOPK)
    for (_k in range(TOPK)) {
        var best = -1
        for (e in range(n)) {
            continue if (find_index(picks, e) >= 0)
            if (best < 0 || y[base + e] > y[base + best]) {
                best = e
            }
        }
        picks |> push(best)
    }
    return <- picks
}

def private check_of(p : Planes; y, g, base_y, base_g : array<float>; padded : bool) : Check {
    var ck = Check()
    let s = p.s
    let y0 = yoff(p)
    var mag = 0.0
    for (w in p.want) {
        mag = max(mag, abs(w))
    }
    var diff = 0.0
    for (r, si in p.sample, range(length(p.sample))) {
        for (e in range(s.nw)) {
            let got = e < s.ne ? y[y0 + r * s.ne + e] : g[GLEAD + r]
            diff = max(diff, abs(got - p.want[si * s.nw + e]))
        }
    }
    ck.rel = diff / max(mag, 1e-30)
    var vb = 0.0
    for (r in range(p.rows)) {
        for (e in range(s.ne)) {
            let v = y[y0 + r * s.ne + e]
            if (!is_finite(v)) {
                ck.nonfinite++
            }
            if (!empty(base_y)) {
                vb = max(vb, abs(v - base_y[y0 + r * s.ne + e]))
            }
        }
        if (s.half_w) {
            ck.nonfinite += is_finite(g[GLEAD + r]) ? 0 : 1
            if (!empty(base_g)) {
                vb = max(vb, abs(g[GLEAD + r] - base_g[GLEAD + r]))
            }
        }
        if (s.half_w && !empty(base_y)) {
            let f = flips_of(y, base_y, y0 + r * s.ne, s.ne)
            ck.flips += f
            ck.rows_flipped += f > 0 ? 1 : 0
        }
    }
    ck.vs_base = vb / max(mag, 1e-30)
    ck.sentinel_bad = sentinels_bad(p, y, g, padded)
    return ck
}

//! the top picks of a row's `n` logits from `base` that the baseline's do not hold
def private flips_of(y, base_y : array<float>; base, n : int) : int {
    var inscope a <- top_of(y, base, n)
    var inscope b <- top_of(base_y, base, n)
    var f = 0
    for (x in a) {
        f += find_index(b, x) >= 0 ? 0 : 1
    }
    return f
}

//! the sentinel words around the written rows that no longer hold their NaN
def private sentinels_bad(p : Planes; y, g : array<float>; padded : bool) : int {
    let y0 = yoff(p)
    let yend = padded ? p.mp : p.rows
    var bad = 0
    for (i in range(y0)) {
        bad += is_nan(y[i]) ? 0 : 1
    }
    for (i in range(y0 + yend * p.s.ne, length(y))) {
        bad += is_nan(y[i]) ? 0 : 1
    }
    if (p.s.half_w) {
        for (i in range(GLEAD)) {
            bad += is_nan(g[i]) ? 0 : 1
        }
        for (i in range(GLEAD + yend, length(g))) {
            bad += is_nan(g[i]) ? 0 : 1
        }
    }
    return bad
}

def private poison_out(p : Planes) {
    unsafe {
        var py = reinterpret<uint?>(metal_buffer_contents(p.by))
        for (i in range(ylen(p))) {
            py[i] = 0x7FC00000u
        }
        var pg = reinterpret<uint?>(metal_buffer_contents(p.bg))
        for (i in range(glen(p))) {
            pg[i] = 0x7FC00000u
        }
    }
}

def private fam_name(f : Fam) : string => f == Fam.router ? "router" : (f == Fam.inject ? "inject" : "beta")

[export]
def main : int {   // nolint:STYLE037 - one race sweep: cases x arms share the planes and PSOs to the release tail
    var tally_ = RaceTally()
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var check_only = false
        var case_list = ""
        var arm_list = ""
        for (w in get_command_line_arguments()) {
            if (w == "check") {
                check_only = true
            } elif (starts_with(w, "case=")) {
                case_list = slice(w, 5)
            } elif (starts_with(w, "arms=")) {
                arm_list = slice(w, 5)
            }
        }
        var dev = metal_create_system_default_device()
        var queue = metal_new_command_queue(dev)
        let src = fread("modules/dasLLAMA/harness/router_win_race.metal")
        var err = ""
        var eng = Engine(
            half_b = pso_from_source(dev, metal_moe_router_half_b_msl, metal_moe_router_half_b_msl_entry, metal_moe_router_half_b_msl_fastmath, err),
            half_1 = pso_from_source(dev, metal_moe_router_half_msl, metal_moe_router_half_msl_entry, metal_moe_router_half_msl_fastmath, err),
            f32_b = pso_from_source(dev, metal_moe_router_b_msl, metal_moe_router_b_msl_entry, metal_moe_router_b_msl_fastmath, err),
            th = pso_from_source(dev, MetalHalfMulMmTH_metal_half_mulmm_th_msl, MetalHalfMulMmTH_metal_half_mulmm_th_msl_entry,
                MetalHalfMulMmTH_metal_half_mulmm_th_msl_fastmath, err),
            th128 = pso_from_source(dev, MetalHalfMulMmTH128_metal_half_mulmm_th_msl, MetalHalfMulMmTH128_metal_half_mulmm_th_msl_entry,
                MetalHalfMulMmTH128_metal_half_mulmm_th_msl_fastmath, err),
            cvt = pso_from_source(dev, metal_half_rows_msl, metal_half_rows_msl_entry, metal_half_rows_msl_fastmath, err))
        if (eng.half_b == null || eng.half_1 == null || eng.f32_b == null || eng.th == null || eng.th128 == null || eng.cvt == null) {
            print("engine stamps: REFUSED ({err})\n")
            return 1
        }
        var all <- arms()
        var psos : array<MetalComputePipeline?>
        psos |> reserve(length(all))
        for (a in all) {
            var pso : MetalComputePipeline?
            if (arm_wanted(arm_list, a.name) || a.name == "stamp_b") {
                if (a.kind == Kind.mt || a.kind == Kind.thr || a.kind == Kind.sv) {
                    var e = ""
                    let defs = "{a.src}#define MT {a.mt}\n#define NT {a.nt}\n#define SG {a.sg}\n"
                    let entry = a.kind == Kind.mt ? "rw_mt" : (a.kind == Kind.thr ? "rw_thr" : "rw_sv")
                    pso = pso_from_source(dev, defs + src, entry, true, e)
                    if (pso == null) {
                        print("{fam_name(a.fam)}/{a.name}: REFUSED: the pipeline did not build ({e})\n")
                    }
                }
            }
            psos |> push(pso)
        }
        for (c in cases()) {
            continue if (!arm_wanted(case_list, c.name))
            var p <- make_planes(dev, c)
            let s = p.s
            let outs = s.half_w ? s.nw : s.ne
            let mad = double(c.rows) * double(outs) * double(s.dim)
            print("\n== {c.name}: {fam_name(c.fam)} {c.rows} rows x {outs} outputs over {s.dim} ({s.half_w ? "f16 rows, x rounded to halves" : "f32 rows, f32 x"}), {mad / 1e9lf:.3f} G MAD\n")
            var inscope base_y, base_g : array<float>
            var base_ms = -1.0
            for (a, ai in all, range(length(all))) {
                continue if (a.fam != c.fam || !(arm_wanted(arm_list, a.name) || a.name == "stamp_b") || c.rows > a.maxrows)
                let needs_pso = a.kind == Kind.mt || a.kind == Kind.thr || a.kind == Kind.sv
                if (needs_pso && psos[ai] == null) {
                    tally(tally_, -1)
                    continue
                }
                poison_out(p)
                var gms = 0.0lf
                let ran = with_compute_encoder_timed(queue, err, gms) $(enc) {
                    enc_arm(enc, eng, psos[ai], a, p, 0, 0, false)
                }
                if (!ran) {
                    print("{a.name}\tREFUSED: the check dispatch failed ({err})\n")
                    tally(tally_, -1)
                    continue
                }
                var inscope y <- buf_download(p.by, ylen(p), type<float>)
                var inscope g <- buf_download(p.bg, glen(p), type<float>)
                let ck = check_of(p, y, g, base_y, base_g, a.kind == Kind.th)
                if (a.name == "stamp_b") {
                    base_y := y
                    base_g := g
                }
                let ok = a.part != 0 || (ck.rel <= HELD_REL && ck.nonfinite == 0 && ck.sentinel_bad == 0)
                var timing = ""
                if (!check_only) {
                    let ch = c.rows >= 1024 ? 8 : (c.rows >= 256 ? 16 : 40)
                    let nx = length(p.bx)
                    for (_w in range(BURN)) {
                        chain_ms(queue, ch) $(enc; i) {
                            enc_arm(enc, eng, psos[ai], a, p, i % NL, i % nx, true)
                        }
                    }
                    var inscope per : array<float>
                    per |> reserve(ROUNDS)
                    var failed = false
                    for (_r in range(ROUNDS)) {
                        let m = chain_ms(queue, ch) $(enc; i) {
                            enc_arm(enc, eng, psos[ai], a, p, i % NL, i % nx, true)
                        }
                        failed = failed || m < 0.0lf
                        per |> push(float(m / double(ch)))
                    }
                    if (failed) {
                        timing = "refused: a timed chain failed"
                    } else {
                        let st = spread_of(per)
                        if (a.name == "stamp_b") {
                            base_ms = st.median
                        }
                        let tmad = mad / (double(st.median) * 1e9lf)
                        timing = "{st.median:.4f} ms  cv {st.cv:.2f}%  x{base_ms / st.median:.2f}  {tmad:.3f} T MAD/s{st.cv > 3.0 ? "  VOID" : ""}"
                    }
                }
                let picks = s.half_w ? "  flips {ck.flips} in {ck.rows_flipped} rows" : ""
                if (a.part != 0) {
                    print("{a.name}\ttimed only (one of the two outputs)\t{timing}\n")
                    continue
                }
                print("{a.name}\t{ok ? "ok " : "BAD"} rel {ck.rel:.2e} vs-base {ck.vs_base:.2e}{picks} nonfinite {ck.nonfinite} sentinel {ck.sentinel_bad}\t{timing}\n")
                tally(tally_, ok ? 1 : -1)
            }
            release_planes(p)
        }
    } else {
        print("router_win_race: das_metal is not built on this platform\n")
    }
    return race_exit(tally_, "router_win_race")
}
