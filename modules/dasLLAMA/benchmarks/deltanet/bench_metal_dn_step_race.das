options gen2
options _dasllama_internal = true
options loop_unroll_cost = 0    // kernel source: the emitter gets loops and locals as written
options disable_forward

// The single row's deltanet step on Metal at Qwen3.6-35B-A3B's shape (32 value heads over 16 key heads, a head of 128
// states, a conv of 4 taps), 30 layers a command buffer, each layer on its own 2 MB state plane of one 61 MB pool: a
// race of the two dispatches the engine serves - `MetalDnStepFused` (conv, delta rule and gated out-norm) then
// `MetalDnConvHist` (the history advance) - against other cuts and lane maps of the same step (`_lab_dn_kernels.das`):
//   the conv with the history rolled in place as a pass of its own, then the rule and gate;
//   the rule on a lane map that reads the state as contiguous float4;
//   both.
// Baseline arm: the engine's pair. Rounds: `race_pair_ms`' interleaved pairs, best of `REPS` after its warmup round and
// burn; a figure is microseconds a layer. Compare region: every output row, state and history element of the 30 layers
// after one step from the fixture - the baseline against a CPU reference in double; every other compared arm bit for bit
// against the baseline's, and where a bit differs against the CPU reference.
// ATTRIBUTION SWEEP: the three `alone` arms each run one dispatch of a pair and attribute the pair's cost to its halves.
// `--arm N --seconds S` loops arm N alone for S seconds and times nothing: the form a GPU counter recording reads.
// Run alone: bin/daslang -jit modules/dasLLAMA/benchmarks/deltanet/bench_metal_dn_step_race.das

require math
require daslib/clargs
require metal/msl_shader
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels
require dasllama/dasllama_metal_lens
require _lab_dn_kernels

let REPS = 5
let NL = 30
let DS = 128
let NKH = 16
let NVH = 32
let KD = NKH * DS
let DI = NVH * DS
let CD = 2 * KD + DI
let DCONV = 4
let TAPS = DCONV - 1
let NST = NL * NVH * DS * DS      //! the pool's state floats; the histories follow
let NHIST = NL * CD * TAPS
let EPS = 1.0e-6
let QSCALE = 0.08838835
let REF_MAXREL = 1.0e-3   //! f32 sums of 128 terms against the reference in double

[CommandLineArgs]
struct Args {
    @clarg_doc = "loop this arm alone, timing nothing (default -1: the race)"
    arm : int = -1
    @clarg_doc = "seconds the looped arm runs (default 2)"
    seconds : int = 2
    help : bool
}

//! `n` floats off a fixed generator in [lo, hi)
def private fill(n : int; seed : uint; lo, hi : float) : array<float> {
    var a : array<float>
    a |> resize(n)
    var s = seed
    for (i in range(n)) {
        s = s * 1664525u + 1013904223u
        a[i] = lo + (hi - lo) * float((s >> 8u) & 65535u) / 65536.0
    }
    return <- a
}

struct Fixture {
    x : array<float>       //!< [NL x CD] the projected rows
    w : array<float>       //!< [NL][CD x DCONV]
    pool : array<float>    //!< the states, then the histories
    braw : array<float>
    graw : array<float>
    aa : array<float>
    dtb : array<float>
    z : array<float>
    wn : array<float>
}

struct StepOut {
    o : array<float>
    pool : array<float>
}

def private make_fixture : Fixture {
    return <- Fixture(x <- fill(NL * CD, 0x1234567u, -1.0, 1.0), w <- fill(NL * CD * DCONV, 0x89abcdeu, -0.4, 0.4),
        pool <- fill(NST + NHIST, 0x3141592u, -0.25, 0.25), braw <- fill(NL * NVH, 0x2718281u, -1.5, 1.5),
        graw <- fill(NL * NVH, 0x1618033u, -1.0, 1.0), aa <- fill(NL * NVH, 0x5772156u, -1.6, -0.3),
        dtb <- fill(NL * NVH, 0x6931471u, -0.2, 0.4), z <- fill(NL * DI, 0x4142135u, -2.5, 2.5),
        wn <- fill(NL * DS, 0x7320508u, 0.5, 1.0))
}

def private silu_d(v : double) : double => v / (1.0lf + exp(-v))

//! one step of every layer in double: the gated rows, and the pool as the step leaves it
def private cpu_reference(f : Fixture) : StepOut {
    var r : StepOut
    r.o |> resize(NL * DI)
    r.pool := f.pool
    var cv : array<double>
    cv |> resize(CD)
    var col : array<double>
    col |> resize(DS)
    var oh : array<double>
    oh |> resize(DS)
    for (l in range(NL)) {
        let hb = NST + l * CD * TAPS
        for (ch in range(CD)) {
            var acc = double(f.w[(l * CD + ch) * DCONV + TAPS]) * double(f.x[l * CD + ch])
            for (j in range(TAPS)) {
                acc += double(f.w[(l * CD + ch) * DCONV + j]) * double(f.pool[hb + ch * TAPS + j])
            }
            cv[ch] = silu_d(acc)
            for (j in range(TAPS - 1)) {
                r.pool[hb + ch * TAPS + j] = f.pool[hb + ch * TAPS + j + 1]
            }
            r.pool[hb + ch * TAPS + TAPS - 1] = f.x[l * CD + ch]
        }
        for (chunk in range(2 * NKH)) {
            var ss = 0.0lf
            for (e in range(DS)) {
                ss += cv[chunk * DS + e] * cv[chunk * DS + e]
            }
            let sc = (1.0lf / max(sqrt(ss), double(EPS))) * (chunk < NKH ? double(QSCALE) : 1.0lf)
            for (e in range(DS)) {
                cv[chunk * DS + e] *= sc
            }
        }
        for (h in range(NVH)) {
            let kh = h % NKH
            let g = double(f.graw[l * NVH + h]) + double(f.dtb[l * NVH + h])
            let dec = exp(double(f.aa[l * NVH + h]) * (g > 20.0lf ? g : log(1.0lf + exp(g))))
            let beta = 1.0lf / (1.0lf + exp(-double(f.braw[l * NVH + h])))
            let sb = (l * NVH + h) * DS * DS
            var ss = 0.0lf
            for (j in range(DS)) {
                var sk = 0.0lf
                for (i in range(DS)) {
                    col[i] = double(f.pool[sb + i * DS + j]) * dec
                    sk += cv[KD + kh * DS + i] * col[i]
                }
                let d = (cv[2 * KD + h * DS + j] - sk) * beta
                var yy = 0.0lf
                for (i in range(DS)) {
                    col[i] += cv[KD + kh * DS + i] * d
                    yy += cv[kh * DS + i] * col[i]
                    r.pool[sb + i * DS + j] = float(col[i])
                }
                oh[j] = yy
                ss += yy * yy
            }
            let inv = 1.0lf / sqrt(ss / double(DS) + double(EPS))
            for (j in range(DS)) {
                r.o[l * DI + h * DS + j] = float(oh[j] * inv * double(f.wn[l * DS + j]) * silu_d(double(f.z[l * DI + h * DS + j])))
            }
        }
    }
    delete cv
    delete col
    delete oh
    return <- r
}

//! the largest relative difference of `got` from `want`, under a floor of 1e-3
def private maxrel_of(got, want : array<float>) : float {
    var m = 0.0
    for (g, w in got, want) {
        m = max(m, abs(g - w) / max(abs(w), 1.0e-3))
    }
    return m
}

def private differing(got, want : array<float>) : int {
    var n = 0
    for (g, w in got, want) {
        n += g != w ? 1 : 0
    }
    return n
}

struct Rig {
    bx : MetalBuffer?
    bw : MetalBuffer?
    bpool : MetalBuffer?
    bbr : MetalBuffer?
    bgr : MetalBuffer?
    baa : MetalBuffer?
    bdt : MetalBuffer?
    bz : MetalBuffer?
    bwn : MetalBuffer?
    bo : MetalBuffer?
    bcv : MetalBuffer?
    bgrp : MetalBuffer?
    ka : array<DnArgs>
    pso_fused : MetalComputePipeline?
    pso_hist : MetalComputePipeline?
    pso_roll : MetalComputePipeline?
    pso_step_s : MetalComputePipeline?
    pso_step_v : MetalComputePipeline?
    pso_rule_s : MetalComputePipeline?
    pso_rule_v : MetalComputePipeline?
    pso_rule_vs : MetalComputePipeline?
}

//! the engine's history advance over layer `l`; slots as `MetalDnConvHist` declares them: x, hist, histm, grp, ka, capb
def private enc_hist(enc : MetalComputeEncoder?; g : Rig; l : int) {
    kn_pipeline(enc, g.pso_hist)
    kn_buffer(enc, g.bx, 0ul, 0)
    kn_buffer(enc, g.bpool, 0ul, 1)
    kn_buffer(enc, g.bpool, 0ul, 2)
    kn_buffer(enc, g.bgrp, uint64(l * 32), 3)
    var ka = g.ka[l]
    kn_kargs(enc, ka, 4)
    kn_buffer(enc, g.bpool, 0ul, 5)
    kn_dispatch(enc, uint3(uint(CD / 256), 1u, 1u), uint3(256u, 1u, 1u))
}

//! the conv with the history rolled in place over layer `l`
def private enc_roll(enc : MetalComputeEncoder?; g : Rig; l : int) {
    kn_pipeline(enc, g.pso_roll)
    kn_tgmem(enc, LabDnConvRoll_lab_dn_conv_roll_msl_tgmem, 0)
    kn_buffer(enc, g.bx, 0ul, 0)
    kn_buffer(enc, g.bpool, 0ul, 1)
    kn_buffer(enc, g.bw, uint64(l * CD * DCONV * 4), 2)
    kn_buffer(enc, g.bcv, 0ul, 3)
    kn_buffer(enc, g.bgrp, uint64(l * 32), 4)
    var ka = g.ka[l]
    kn_kargs(enc, ka, 5)
    kn_dispatch(enc, uint3(uint(CD / 128), 1u, 1u), uint3(128u, 1u, 1u))
}

//! a step stamp over layer `l`: the engine's fused class (slots x, hist, w, st, braw, graw, aa, dtb, o, stm, grp, ka,
//! capb, z, wn, as `MetalDnStepFused` declares them) or a `LabDnRuleT` stamp, which adds cv and the float4 views
def private enc_step(enc : MetalComputeEncoder?; g : Rig; l : int; pso : MetalComputePipeline?; tgmem : uint64; threads : int; lab : bool) {
    kn_pipeline(enc, pso)
    kn_tgmem(enc, tgmem, 0)
    kn_buffer(enc, g.bx, 0ul, 0)
    kn_buffer(enc, g.bpool, 0ul, 1)
    kn_buffer(enc, g.bw, uint64(l * CD * DCONV * 4), 2)
    kn_buffer(enc, g.bpool, 0ul, 3)
    kn_buffer(enc, g.bbr, 0ul, 4)
    kn_buffer(enc, g.bgr, 0ul, 5)
    kn_buffer(enc, g.baa, uint64(l * NVH * 4), 6)
    kn_buffer(enc, g.bdt, uint64(l * NVH * 4), 7)
    kn_buffer(enc, g.bo, 0ul, 8)
    kn_buffer(enc, g.bpool, 0ul, 9)
    kn_buffer(enc, g.bgrp, uint64(l * 32), 10)
    var ka = g.ka[l]
    kn_kargs(enc, ka, 11)
    kn_buffer(enc, g.bpool, 0ul, 12)
    kn_buffer(enc, g.bz, 0ul, 13)
    kn_buffer(enc, g.bwn, uint64(l * DS * 4), 14)
    if (lab) {
        kn_buffer(enc, g.bcv, 0ul, 15)
        kn_buffer(enc, g.bpool, 0ul, 16)
        kn_buffer(enc, g.bpool, 0ul, 17)
        kn_buffer(enc, g.bpool, 0ul, 18)
    }
    kn_dispatch(enc, uint3(uint(NVH), 1u, 1u), uint3(uint(threads), 1u, 1u))
}

let ARM_NAMES = fixed_array("fused step + history advance (the engine's pair)",
    "fused alone, no history advance",
    "lab stamp of the fused step + history advance",
    "conv with the history rolled + rule and gate",
    "fused step on the float4 lane map + history advance",
    "conv with the history rolled + rule and gate on the float4 lane map",
    "conv with the history rolled + rule and gate on the float4 lane map, simd_sum",
    "conv with the history rolled, alone",
    "rule and gate on the float4 lane map, alone")
let ARM_COMPARED = fixed_array(true, false, true, true, true, true, true, false, false)

//! arm `arm`'s chain over the 30 layers
def private enc_arm(enc : MetalComputeEncoder?; g : Rig; arm : int) {
    for (l in range(NL)) {
        if (arm == 0 || arm == 1) {
            enc_step(enc, g, l, g.pso_fused, MetalDnStepFused_metal_dn_step_fused_msl_tgmem, 512, false)
        } elif (arm == 2) {
            enc_step(enc, g, l, g.pso_step_s, LabDnStepS_lab_dn_step_msl_tgmem, 512, true)
        } elif (arm == 4) {
            enc_step(enc, g, l, g.pso_step_v, LabDnStepV_lab_dn_step_msl_tgmem, 1024, true)
        } else {
            if (arm != 8) {
                enc_roll(enc, g, l)
            }
            if (arm == 3) {
                enc_step(enc, g, l, g.pso_rule_s, LabDnRuleS_lab_dn_step_msl_tgmem, 512, true)
            } elif (arm == 5 || arm == 8) {
                enc_step(enc, g, l, g.pso_rule_v, LabDnRuleV_lab_dn_step_msl_tgmem, 1024, true)
            } elif (arm == 6) {
                enc_step(enc, g, l, g.pso_rule_vs, LabDnRuleVS_lab_dn_step_msl_tgmem, 1024, true)
            }
        }
        if (arm == 0 || arm == 2 || arm == 4) {
            enc_hist(enc, g, l)
        }
    }
}

//! one step of arm `arm` from the fixture's pool: the gated rows and the pool read back
def private run_once(queue : MetalCommandQueue?; g : Rig; f : Fixture; arm : int) : StepOut {
    var r : StepOut
    r.o |> resize(NL * DI)
    r.pool |> resize(NST + NHIST)
    unsafe {
        memcpy(metal_buffer_contents(g.bpool), addr(f.pool[0]), (NST + NHIST) * 4)
        memset8(metal_buffer_contents(g.bo), 0u8, NL * DI * 4)
    }
    var err = ""
    var ms = 0.0lf
    let ok = with_compute_encoder_timed(queue, err, ms) $(enc) {
        enc_arm(enc, g, arm)
    }
    if (!ok) {
        print("arm {arm}: {err}\n")
    }
    unsafe {
        memcpy(addr(r.o[0]), metal_buffer_contents(g.bo), NL * DI * 4)
        memcpy(addr(r.pool[0]), metal_buffer_contents(g.bpool), (NST + NHIST) * 4)
    }
    return <- r
}

def private buffer_of(dev : MetalDevice?; a : array<float>) : MetalBuffer? =>
    metal_buffer_from(dev, uint64(long_length(a)) * 4ul, unsafe(addr<void?>(a[0])))

def private pipelines(dev : MetalDevice?; var g : Rig) : bool {
    var err = ""
    g.pso_fused = pipeline_from_source(dev, MetalDnStepFused_metal_dn_step_fused_msl, MetalDnStepFused_metal_dn_step_fused_msl_entry, MetalDnStepFused_metal_dn_step_fused_msl_fastmath, err)
    g.pso_hist = pipeline_from_source(dev, metal_dn_conv_hist_msl, metal_dn_conv_hist_msl_entry, metal_dn_conv_hist_msl_fastmath, err)
    g.pso_roll = pipeline_from_source(dev, LabDnConvRoll_lab_dn_conv_roll_msl, LabDnConvRoll_lab_dn_conv_roll_msl_entry, LabDnConvRoll_lab_dn_conv_roll_msl_fastmath, err)
    g.pso_step_s = pipeline_from_source(dev, LabDnStepS_lab_dn_step_msl, LabDnStepS_lab_dn_step_msl_entry, LabDnStepS_lab_dn_step_msl_fastmath, err)
    g.pso_step_v = pipeline_from_source(dev, LabDnStepV_lab_dn_step_msl, LabDnStepV_lab_dn_step_msl_entry, LabDnStepV_lab_dn_step_msl_fastmath, err)
    g.pso_rule_s = pipeline_from_source(dev, LabDnRuleS_lab_dn_step_msl, LabDnRuleS_lab_dn_step_msl_entry, LabDnRuleS_lab_dn_step_msl_fastmath, err)
    g.pso_rule_v = pipeline_from_source(dev, LabDnRuleV_lab_dn_step_msl, LabDnRuleV_lab_dn_step_msl_entry, LabDnRuleV_lab_dn_step_msl_fastmath, err)
    g.pso_rule_vs = pipeline_from_source(dev, LabDnRuleVS_lab_dn_step_msl, LabDnRuleVS_lab_dn_step_msl_entry, LabDnRuleVS_lab_dn_step_msl_fastmath, err)
    let ok = (g.pso_fused != null && g.pso_hist != null && g.pso_roll != null && g.pso_step_s != null && g.pso_step_v != null
        && g.pso_rule_s != null && g.pso_rule_v != null && g.pso_rule_vs != null)
    if (!ok) {
        print("pso: {err}\n")
    }
    return ok
}

def private release_rig(g : Rig) {
    metal_release(g.bx)
    metal_release(g.bw)
    metal_release(g.bpool)
    metal_release(g.bbr)
    metal_release(g.bgr)
    metal_release(g.baa)
    metal_release(g.bdt)
    metal_release(g.bz)
    metal_release(g.bwn)
    metal_release(g.bo)
    metal_release(g.bcv)
    metal_release(g.bgrp)
}

//! arm `arm` looped alone for `seconds`, nothing timed
def private loop_arm(queue : MetalCommandQueue?; g : Rig; arm, seconds : int) {
    let t0 = ref_time_ticks()
    var buffers = 0
    var err = ""
    var ms = 0.0lf
    while (get_time_usec(t0) < seconds * 1000000) {
        with_compute_encoder_timed(queue, err, ms) $(enc) {
            enc_arm(enc, g, arm)
        }
        buffers++
    }
    print("looped `{ARM_NAMES[arm]}` for {seconds} s: {buffers} command buffers of {NL} layers\n")
}

//! the race: each arm paired with the baseline, its compare, its row
def private race(queue : MetalCommandQueue?; g : Rig; f : Fixture) {
    var want <- cpu_reference(f)
    var base <- run_once(queue, g, f, 0)
    let base_rel = max(maxrel_of(base.o, want.o), maxrel_of(base.pool, want.pool))
    print("deltanet step, {NVH} value heads over {NKH} key heads of {DS}, {NL} layers a command buffer, best of {REPS}:\n")
    for (arm in range(1, length(ARM_NAMES))) {
        var t_base = -1.0lf
        var t_arm = -1.0lf
        race_pair_ms(queue, REPS, t_base, t_arm, $(enc) {
            enc_arm(enc, g, 0)
        }, $(enc) {
            enc_arm(enc, g, arm)
        })
        if (base_rel <= REF_MAXREL) {
            print("  {ARM_NAMES[0]}: {t_base * 1000.0lf / double(NL)} us a layer; maxrel vs cpu {base_rel} (bound {REF_MAXREL})\n")
        } else {
            print("  {ARM_NAMES[0]}: MISSES the cpu reference, maxrel {base_rel} (bound {REF_MAXREL})\n")
        }
        if (!ARM_COMPARED[arm]) {
            print("  {ARM_NAMES[arm]}: {t_arm * 1000.0lf / double(NL)} us a layer; timing-only\n")
            continue
        }
        var got <- run_once(queue, g, f, arm)
        let ndiff = differing(got.o, base.o) + differing(got.pool, base.pool)
        let rel = max(maxrel_of(got.o, want.o), maxrel_of(got.pool, want.pool))
        if (ndiff == 0) {
            print("  {ARM_NAMES[arm]}: {t_arm * 1000.0lf / double(NL)} us a layer; bit-exact vs {ARM_NAMES[0]}\n")
        } elif (rel <= REF_MAXREL) {
            print("  {ARM_NAMES[arm]}: {t_arm * 1000.0lf / double(NL)} us a layer; maxrel vs cpu {rel} (bound {REF_MAXREL}; {ndiff} elements off the baseline's bits)\n")
        } else {
            print("  {ARM_NAMES[arm]}: MISSES the cpu reference, maxrel {rel} (bound {REF_MAXREL})\n")
        }
        delete got
    }
    delete want
    delete base
}

[export]
def main : int {
    var parsed <- parse_args(type<Args>)
    if (parsed |> is_err) {
        print("error: {parsed |> unwrap_err}\n")
        print_help(get_command_info(type<Args>), "bench_metal_dn_step_race")
        return 2
    }
    let a <- parsed |> move_unwrap
    if (a.help || a.arm >= length(ARM_NAMES)) {
        print_help(get_command_info(type<Args>), "bench_metal_dn_step_race")
        return a.help ? 0 : 2
    }
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var dev = metal_create_system_default_device()
        var queue = metal_new_command_queue(dev)
        var g : Rig
        return 1 if (!pipelines(dev, g))
        var f <- make_fixture()
        var grp : array<uint>
        grp |> reserve(NL * 8)
        g.ka |> reserve(NL)
        for (l in range(NL)) {
            grp |> push_from(fixed_array(uint(l), 1u, 0u, 0u, uint(NST), uint(NST), 0u, 0u))
            g.ka |> push(DnArgs(cd = uint(CD), dconv = uint(DCONV), npos = 1u, kd = uint(KD), ds = uint(DS), nvh = uint(NVH), nkh = uint(NKH),
                di = uint(DI), eps = EPS, qscale = QSCALE, bstr = uint(NVH), sslice = uint(l * NVH * DS * DS), cslice = uint(l * CD * TAPS)))
        }
        g.bx = buffer_of(dev, f.x)
        g.bw = buffer_of(dev, f.w)
        g.bpool = buffer_of(dev, f.pool)
        g.bbr = buffer_of(dev, f.braw)
        g.bgr = buffer_of(dev, f.graw)
        g.baa = buffer_of(dev, f.aa)
        g.bdt = buffer_of(dev, f.dtb)
        g.bz = buffer_of(dev, f.z)
        g.bwn = buffer_of(dev, f.wn)
        g.bo = metal_buffer_from(dev, uint64(NL * DI * 4), null)
        g.bcv = metal_buffer_from(dev, uint64(NL * CD * 4), null)
        g.bgrp = metal_buffer_from(dev, uint64(long_length(grp)) * 4ul, unsafe(addr<void?>(grp[0])))
        if (a.arm >= 0) {
            loop_arm(queue, g, a.arm, a.seconds)
        } else {
            race(queue, g, f)
        }
        release_rig(g)
        delete f
        delete grp
        delete g.ka
    } else {
        print("no das_metal on this build\n")
    }
    return 0
}
