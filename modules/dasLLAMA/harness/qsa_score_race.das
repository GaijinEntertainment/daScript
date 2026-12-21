options gen2
options persistent_heap
options _dasllama_internal = true
options _function_length = 0   // main is one flat ladder: a case's planes, then every arm checked and timed on them

// QSA SCORE RACE - the indexer's score kernel (`MetalQsaScoreT`) at Flash-Next's shapes (hs 128, four query heads, a block
// of four positions), one dispatch a case: a prefill window's chunk (256 rows at 4K and 32K, 128 at 128K), a decode step's
// row and a verify round's eight rows. The engine's stamp (`MetalQsaScore`, a simdgroup an item) is the baseline; the same
// template at one lane an item comes from its source; the other forms are raw MSL in qsa_score_race.metal. Every arm is held
// to a host oracle (double accumulation) over every row's `cap` scores, with NaN sentinels around the queries, past the
// seen keys and past the scores, a non-zero `row0` and a pool binding offset. A timed figure is a chain of CH dispatches
// in one command buffer, rotating over NL pool copies (a layer's keys each), BURN chains dropped then ROUNDS timed; the
// median of a dispatch's GPU time and the chains' cv (a cv past 3% voids the figure).
//
//   bin/daslang -jit modules/dasLLAMA/harness/qsa_score_race.das -- [check] [case=<name,..>] [arms=<name,..>]

require daslib/fio
require daslib/strings_boost
require math
require daslib/math_bits
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_gpu_kernels_common
require _race_fixture
require _metal_race_fixture
require ../../../utils/serverbench/_row_stats.das

let HS = 128
let NH = 4
let RATIO = 4
let PROW = HS + NH * HS
let ROW0 = 5           //! the dispatch's first row in the projected rows
let PBASE = 3 * HS     //! the plane's first element past the binding
let LEAD = 128         //! the halves between a copy's start and its binding offset
let NL = 12            //! the pool copies a chain rotates over
let ROUNDS = 25
let BURN = 5
let HELD_REL = 1e-3

struct Case {
    name : string
    rows : int
    seen : int   //! the last row's seen blocks
}

enum Kind {
    stamp
    thr1
    thrq
    mma
    mmd
    mt
}

struct Arm {
    name : string
    kind : Kind
    src : string = ""      //! the defines ahead of the .metal file
    entry : string = ""
    lanes : int = 32       //! stamp: the invocations an item
    tgs : int = 256        //! thrq: threads a threadgroup
    tr : int = 8           //! thrq: rows a threadgroup
    nb : int = 4           //! mma/mmd: 8-block tiles a simdgroup
    qi : int = 1           //! mma/mmd: 8-row tiles a threadgroup
    sg : int = 4           //! mma/mmd/mt: simdgroups a threadgroup
    mm : int = 32          //! mt: blocks an op
    nn : int = 32          //! mt: row-heads an op (four a row)
    nopre : bool = false   //! mmd/mt: timed without the pre-pass (the half queries already written, as a query kernel that wrote them would)
}

def private cases() : array<Case> {
    return <- [Case(name = "win32k", rows = 256, seen = 8436), Case(name = "win128k", rows = 128, seen = 32768),
               Case(name = "win4k", rows = 256, seen = 1024), Case(name = "step32k", rows = 1, seen = 8436),
               Case(name = "step128k", rows = 1, seen = 32768), Case(name = "ver32k", rows = 8, seen = 8436),
               Case(name = "ver128k", rows = 8, seen = 32768)]
}

def private arms() : array<Arm> {
    return <- [Arm(name = "stamp32", kind = Kind.stamp, lanes = 32), Arm(name = "stamp1", kind = Kind.stamp, lanes = 1),
               Arm(name = "thr1", kind = Kind.thr1, entry = "qs_thr1"),
               Arm(name = "thrq_r1_t64", kind = Kind.thrq, entry = "qs_thrq", tr = 1, tgs = 64),
               Arm(name = "thrq_r4_t128", kind = Kind.thrq, entry = "qs_thrq", tr = 4, tgs = 128),
               Arm(name = "thrq_r8_t256", kind = Kind.thrq, entry = "qs_thrq", tr = 8, tgs = 256),
               Arm(name = "thrq_r8_t64", kind = Kind.thrq, entry = "qs_thrq", tr = 8, tgs = 64),
               Arm(name = "mma_f_nb4", kind = Kind.mma, entry = "qs_mma", nb = 4),
               Arm(name = "mma_h_nb4", kind = Kind.mma, entry = "qs_mma", src = "#define QHALF 1\n", nb = 4),
               Arm(name = "mma_h_nb8", kind = Kind.mma, entry = "qs_mma", src = "#define QHALF 1\n", nb = 8),
               Arm(name = "mma_h_nb2", kind = Kind.mma, entry = "qs_mma", src = "#define QHALF 1\n", nb = 2),
               Arm(name = "mma_h_q2nb4", kind = Kind.mma, entry = "qs_mma", src = "#define QHALF 1\n", nb = 4, qi = 2),
               Arm(name = "mma_h_q2nb2", kind = Kind.mma, entry = "qs_mma", src = "#define QHALF 1\n", nb = 2, qi = 2),
               Arm(name = "mma_h_nb4_sg1", kind = Kind.mma, entry = "qs_mma", src = "#define QHALF 1\n", nb = 4, sg = 1),
               Arm(name = "mmd_nb4", kind = Kind.mmd, entry = "qs_mmd", nb = 4),
               Arm(name = "mmd_nb4_sg1", kind = Kind.mmd, entry = "qs_mmd", nb = 4, sg = 1),
               Arm(name = "mmd_q2nb4", kind = Kind.mmd, entry = "qs_mmd", nb = 4, qi = 2),
               Arm(name = "mt_32x32", kind = Kind.mt, entry = "qs_mt", src = "#define MT 1\n", mm = 32, nn = 32),
               Arm(name = "mt_64x32", kind = Kind.mt, entry = "qs_mt", src = "#define MT 1\n", mm = 64, nn = 32),
               Arm(name = "mt_32x16", kind = Kind.mt, entry = "qs_mt", src = "#define MT 1\n", mm = 32, nn = 16),
               Arm(name = "mt_64x8", kind = Kind.mt, entry = "qs_mt", src = "#define MT 1\n", mm = 64, nn = 8),
               Arm(name = "mt_32x32_sg1", kind = Kind.mt, entry = "qs_mt", src = "#define MT 1\n", mm = 32, nn = 32, sg = 1),
               Arm(name = "mt_32x8", kind = Kind.mt, entry = "qs_mt", src = "#define MT 1\n", mm = 32, nn = 8),
               Arm(name = "mt_16x16", kind = Kind.mt, entry = "qs_mt", src = "#define MT 1\n", mm = 16, nn = 16),
               Arm(name = "mt_16x32", kind = Kind.mt, entry = "qs_mt", src = "#define MT 1\n", mm = 16, nn = 32),
               Arm(name = "mt_16x8", kind = Kind.mt, entry = "qs_mt", src = "#define MT 1\n", mm = 16, nn = 8),
               Arm(name = "mt_32x16_np", kind = Kind.mt, entry = "qs_mt", src = "#define MT 1\n", mm = 32, nn = 16, nopre = true),
               Arm(name = "mt_32x32_np", kind = Kind.mt, entry = "qs_mt", src = "#define MT 1\n", mm = 32, nn = 32, nopre = true),
               Arm(name = "mt_16x8_np", kind = Kind.mt, entry = "qs_mt", src = "#define MT 1\n", mm = 16, nn = 8, nopre = true)]
}

//! the arm's defines: its tile shape over the .metal file's defaults
def private defines(a : Arm) : string =>
    "{a.src}#define TR {a.tr}u\n#define TGS {a.tgs}u\n#define NB {a.nb}u\n#define QI {a.qi}u\n#define SG {a.sg}u\n#define MM {a.mm}u\n#define NN {a.nn}u\n"

//! the case's planes on the device and the host oracle
struct Planes {
    pa : GkQsaArgs
    plane : int   //! a pool copy's halves
    y : MetalBuffer?
    pool : MetalBuffer?
    score : MetalBuffer?
    qh : MetalBuffer?
    args : MetalBuffer?
    want : array<float>
}

def private nan_f() : float => uint_bits_to_float(0x7FC00000u)

def private make_planes(dev : MetalDevice?; c : Case) : Planes {
    let pos_last = RATIO * c.seen - 1
    let cap = (c.seen + 32) / 32 * 32
    var p = Planes(plane = LEAD + PBASE + (cap + 64) * HS)
    p.pa = GkQsaArgs(hs = uint(HS), nh = uint(NH), ratio = uint(RATIO), rows = uint(c.rows), pos0 = uint(pos_last - c.rows + 1),
        pbase = 1u, pstride = uint(PBASE / HS), prow = uint(PROW), cap = uint(cap), row0 = uint(ROW0), wscale = 1.0 / sqrt(float(HS)))
    var yh <- [for (_ in range((ROW0 + c.rows + 2) * PROW)); nan_f()]
    var inscope qf <- race_fill(c.rows * NH * HS, 1, 2.0, 0.0, 3u)
    for (r in range(c.rows)) {
        for (e in range(NH * HS)) {
            yh[(ROW0 + r) * PROW + HS + e] = qf[r * NH * HS + e]
        }
    }
    var inscope kf <- race_fill(c.seen * HS, 2, 2.0, 0.0, 7u)
    var inscope kh <- half_of(kf)
    p.y = metal_buffer_from(dev, uint64(long_length(yh)) * 4ul, unsafe(addr<void?>(yh[0])))
    p.pool = metal_buffer_from(dev, uint64(NL * p.plane) * 2ul, null)
    unsafe {
        var ph = reinterpret<uint16?>(metal_buffer_contents(p.pool))
        for (i in range64(int64(NL) * int64(p.plane))) {
            ph[i] = uint16(0x7E00)
        }
        for (l in range(NL)) {
            memcpy(ph + int64(l * p.plane + LEAD + PBASE), addr(kh[0]), int64(c.seen * HS) * 2l)
        }
    }
    let srows = (c.rows + 15) / 16 * 16
    p.score = metal_buffer_from(dev, uint64(c.rows * cap + 64) * 4ul, null)
    var zq <- [for (_ in range(srows * NH * HS)); float16(0.0)]
    p.qh = metal_buffer_from(dev, uint64(srows * NH * HS) * 2ul, unsafe(addr<void?>(zq[0])))
    p.args = metal_buffer_from(dev, uint64(typeinfo sizeof(p.pa)), unsafe(addr<void?>(p.pa)))
    p.want |> resize(c.rows * cap)
    for (r in range(c.rows)) {
        let seen = (int(p.pa.pos0) + r + 1) / RATIO
        for (b in range(cap)) {
            var s = -1.0lf
            if (b < seen) {
                s = 0.0lf
                for (h in range(NH)) {
                    var acc = 0.0lf
                    let qb = r * NH * HS + h * HS
                    let kb = b * HS
                    for (d in range(HS)) {
                        acc += double(qf[qb + d]) * double(float(kh[kb + d]))
                    }
                    s += max(acc, 0.0lf)
                }
                s *= double(p.pa.wscale)
            }
            p.want[r * cap + b] = float(s)
        }
    }
    delete yh
    return <- p
}

//! the arm's dispatch over pool copy `l`
def private enc_arm(enc : MetalComputeEncoder?; pso, ppre : MetalComputePipeline?; a : Arm; p : Planes; l : int; timed : bool) {
    let rows = int(p.pa.rows)
    let cap = int(p.pa.cap)
    if ((a.kind == Kind.mmd || a.kind == Kind.mt) && !(timed && a.nopre)) {
        metal_set_pipeline(enc, ppre)
        metal_set_buffer(enc, p.y, 0ul, 0)
        metal_set_buffer(enc, p.qh, 0ul, 1)
        metal_set_buffer(enc, p.args, 0ul, 4)
        metal_dispatch_threadgroups(enc, uint3(uint((rows * NH * HS / 4 + 255) / 256), 1u, 1u), uint3(256u, 1u, 1u))
        metal_memory_barrier(enc)
    }
    metal_set_pipeline(enc, pso)
    metal_set_buffer(enc, p.y, 0ul, 0)
    metal_set_buffer(enc, p.qh, 0ul, 1)
    metal_set_buffer(enc, p.pool, uint64(l * p.plane + LEAD) * 2ul, 2)
    metal_set_buffer(enc, p.score, 0ul, 3)
    metal_set_buffer(enc, p.args, 0ul, 4)
    if (a.kind == Kind.stamp) {
        let ngroups = uint((int64(rows) * int64(cap) * int64(a.lanes) + 255l) / 256l)
        metal_dispatch_threadgroups(enc, uint3(ngroups, 1u, 1u), uint3(256u, 1u, 1u))
    } elif (a.kind == Kind.thr1) {
        metal_dispatch_threadgroups(enc, uint3(uint((cap + 63) / 64), uint(rows), 1u), uint3(64u, 1u, 1u))
    } elif (a.kind == Kind.thrq) {
        metal_dispatch_threadgroups(enc, uint3(uint((cap + a.tgs - 1) / a.tgs), uint((rows + a.tr - 1) / a.tr), 1u),
            uint3(uint(a.tgs), 1u, 1u))
    } elif (a.kind == Kind.mt) {
        let span = a.sg * a.mm
        let rpt = a.nn / NH
        metal_dispatch_threadgroups(enc, uint3(uint((cap + span - 1) / span), uint((rows + rpt - 1) / rpt), 1u), uint3(uint(a.sg * 32), 1u, 1u))
    } else {
        let span = a.sg * a.nb * 8
        metal_dispatch_threadgroups(enc, uint3(uint((cap + span - 1) / span), uint((rows + a.qi * 8 - 1) / (a.qi * 8)), 1u),
            uint3(uint(a.sg * 32), 1u, 1u))
    }
}

//! the scores' compare to the oracle: the largest difference on seen blocks, the unseen ones not -1, the NaN tail written
struct Check {
    diff : float
    mag : float
    unseen_bad : int
    tail_bad : int
    nonfinite : int
}

def private check_of(p : Planes; got : array<float>) : Check {
    var ck = Check()
    let n = length(p.want)
    for (i in range(n)) {
        let w = p.want[i]
        let g = got[i]
        if (w == -1.0) {
            ck.unseen_bad += g != -1.0 ? 1 : 0
        } elif (!is_finite(g)) {
            ck.nonfinite++
        } else {
            ck.diff = max(ck.diff, abs(g - w))
            ck.mag = max(ck.mag, abs(w))
        }
    }
    for (i in range(n, n + 64)) {
        ck.tail_bad += is_nan(got[i]) ? 0 : 1
    }
    return ck
}

//! the score plane refilled with the NaN sentinel
def private poison_scores(p : Planes) {
    unsafe {
        var ps = reinterpret<uint?>(metal_buffer_contents(p.score))
        for (i in range(length(p.want) + 64)) {
            ps[i] = 0x7FC00000u
        }
    }
}

def private pso_of(dev : MetalDevice?; a : Arm; src : string; var err : string&) : MetalComputePipeline? {
    if (a.kind == Kind.stamp) {
        if (a.lanes == 32) {
            return pso_from_source(dev, metal_qsa_score_msl, metal_qsa_score_msl_entry, metal_qsa_score_msl_fastmath, err)
        }
        //! the template at LANES = 1: the stamp's source with its lane count 1 and no subgroup sum, as `static_if` emits it
        let one = replace(replace(metal_qsa_score_msl, "acc = gk_subgroup_add(acc);", ""), "32u", "1u")
        return pso_from_source(dev, one, metal_qsa_score_msl_entry, metal_qsa_score_msl_fastmath, err)
    }
    return pso_from_source(dev, defines(a) + src, a.entry, true, err)
}

[export]
def main : int {   // nolint:STYLE037 - one race sweep: cases x arms share the planes and PSOs to the release tail
    var tally_ = RaceTally()
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var check_only = false
        var case_list = ""
        var arm_list = ""
        let ch_step = 40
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
        let src = fread("modules/dasLLAMA/harness/qsa_score_race.metal")
        var err = ""
        var ppre = pso_from_source(dev, src, "qs_qhalf", true, err)
        var all <- arms()
        var psos : array<MetalComputePipeline?>
        psos |> reserve(length(all))
        for (a in all) {
            var e = ""
            var pso = arm_wanted(arm_list, a.name) || a.name == "stamp32" ? pso_of(dev, a, src, e) : null
            if (pso == null && (arm_wanted(arm_list, a.name) || a.name == "stamp32")) {
                print("{a.name}: REFUSED: the pipeline did not build ({e})\n")
                tally(tally_, -1)
            }
            psos |> push(pso)
        }
        if (ppre == null) {
            print("qs_qhalf: REFUSED ({err})\n")
            tally(tally_, -1)
        }
        for (c in cases()) {
            continue if (!arm_wanted(case_list, c.name))
            var p <- make_planes(dev, c)
            let cap = int(p.pa.cap)
            var mad_count = 0.0lf
            for (r in range(c.rows)) {
                mad_count += double((int(p.pa.pos0) + r + 1) / RATIO) * double(NH * HS)
            }
            print("\n== {c.name}: {c.rows} rows, pos {int(p.pa.pos0)}..{int(p.pa.pos0) + c.rows - 1}, last row sees {c.seen} blocks, cap {cap}, {mad_count / 1e9lf:.3f} G MAD\n")
            var inscope base_got : array<float>
            var base_ms = -1.0
            for (a, ai in all, range(length(all))) {
                continue if (psos[ai] == null)
                poison_scores(p)
                var gms = 0.0lf
                with_compute_encoder_timed(queue, err, gms) $(enc) {
                    enc_arm(enc, psos[ai], ppre, a, p, 0, false)
                }
                var inscope got <- buf_download(p.score, length(p.want) + 64, type<float>)
                let ck = check_of(p, got)
                var vs_base = 0.0
                if (a.name == "stamp32") {
                    base_got := got
                } else {
                    for (i in range(length(p.want))) {
                        if (p.want[i] != -1.0) {
                            vs_base = max(vs_base, abs(got[i] - base_got[i]))
                        }
                    }
                }
                let rel = ck.diff / max(ck.mag, 1e-30)
                let ok = rel <= HELD_REL && ck.unseen_bad == 0 && ck.tail_bad == 0 && ck.nonfinite == 0
                var timing = ""
                if (!check_only) {
                    let ch = c.rows >= 128 ? 8 : ch_step
                    for (_w in range(BURN)) {
                        chain_ms(queue, ch) $(enc; i) {
                            enc_arm(enc, psos[ai], ppre, a, p, i % NL, true)
                        }
                    }
                    var inscope per : array<float>
                    per |> reserve(ROUNDS)
                    var failed = false
                    for (_r in range(ROUNDS)) {
                        let m = chain_ms(queue, ch) $(enc; i) {
                            enc_arm(enc, psos[ai], ppre, a, p, i % NL, true)
                        }
                        failed = failed || m < 0.0lf
                        per |> push(float(m / double(ch)))
                    }
                    if (failed) {
                        timing = "refused: a timed chain failed"
                    } else {
                        let s = spread_of(per)
                        if (a.name == "stamp32") {
                            base_ms = s.median
                        }
                        let tmad = mad_count / (double(s.median) * 1e9lf)
                        timing = "{s.median:.4f} ms  cv {s.cv:.2f}%  x{base_ms / s.median:.2f}  {tmad:.3f} T MAD/s{s.cv > 3.0 ? "  VOID" : ""}"
                    }
                }
                print("{a.name}\t{ok ? "ok " : "BAD"} rel {rel:.2e} absdiff {ck.diff:.2e} vs-stamp {vs_base:.2e} unseen-bad {ck.unseen_bad} tail-bad {ck.tail_bad} nonfinite {ck.nonfinite}\t{timing}\n")
                tally(tally_, ok ? 1 : -1)
            }
            metal_release(p.y)
            metal_release(p.pool)
            metal_release(p.score)
            metal_release(p.qh)
            metal_release(p.args)
        }
    } else {
        print("qsa_score_race: das_metal is not built on this platform\n")
    }
    return race_exit(tally_, "qsa_score_race")
}
