options gen2
options _dasllama_internal = true

// THE RECURRENT VERIFY ROUND - a speculative round's recurrent layers at the Qwen3.6-35B-A3B geometry (16 key heads, 32
// value heads of 128, 30 layers, each with its own state so a round's state bytes stream), four ways:
//   the engine's round (the baseline): the fused rows step storing a shadow state, the history advance and the tape copy,
//     then - the walk having kept fewer rows than the verify ran - the replay's history advance and scan over the kept rows;
//   the engine's fold stamp: the rows step with the previous round's kept rows folded at its head off its own tape;
//   fold_rows: the lab's fold - one dispatch a layer, one state store a round, no replay;
//   vr_*: the same fold over a state stored a value row contiguous, as a prep, a step and a gate dispatch.
// Held first: the fold against the rows step whose tape it reads (the kept rows stepped from the start, then folded off the
// tape into the start - bit for bit, or the run fails), and the engine's replay against its own rows step. The baseline is
// held to the CPU's delta rule (`dn_step_ref`) within 1e-4 of the largest magnitude: round 0's gated rows of the last layer and
// that layer's state after the kept rows. The other compared arms run three rounds from one start and are held to the
// baseline within 1e-4: each round's gated rows of the last layer, and for fold_rows and vr every layer's state and history.
// The raw MSL is dn_fold_race.metal; its rows step is a reproduction of the engine's whose state stands an ulp off the
// engine's, so the bit claim is the fold's against its own step.
//
// Timing: every arm a chain of the 30 layers, the arms in turn - a round of each, then the next; 20 warmup rounds of each
// dropped, then 12 timed. A row reports the arm's best timed round, and its cv over the 12; an arm without a compare says
// `timing-only` (the knockouts: one stage of an arm alone).
//
//   bin/daslang -jit modules/dasLLAMA/harness/dn_fold_race.das [-- rows keep foldf convf]
//
// rows: a verify's rows (6, at most 8); keep: the rows the walk keeps (4); foldf: how the fold's update rounds (1
// fma(k, d, st dec), the step's own form made explicit; 0 the compiler's; 2 fma(st, dec, k d)); convf: 1 unrolls the
// conv's taps (0 the engine's loop).

require math
require daslib/fio
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_kernels
require ../tests/_kernel_oracles.das   // dn_step_ref: the baseline's CPU reference
require ../tests/_compares.das   // copy_span
require _race_fixture
require _metal_race_fixture
require _row_stats   // spread_of: a row's best round and cv

let NKH = 16
let NVH = 32
let DS = 128
let KD = NKH * DS
let DI = NVH * DS
let CD = 2 * KD + DI
let LAYERS = 30
let TAPS = 3
let SF = NVH * DS * DS      //! a layer's state, floats
let HF = TAPS * CD          //! a layer's history, floats
let TROWS = 8               //! the rows a lab tape slot is laid out for
let SLOT = TROWS * (CD + KD + DI + NVH)
let NSG = 4                 //! the value-row step's simdgroups a threadgroup
let ROUNDS = 3
let CLOCK = RaceClock(sites = LAYERS, rounds = 12, burn = 20)
let EPS = 1e-6

struct FoldArgs {
    cd : uint
    kd : uint
    di : uint
    ds : uint
    nvh : uint
    nkh : uint
    rows : uint
    npend : uint
    sbase : uint
    hprev : uint
    hnew : uint
    tprev : uint
    tnew : uint
    trows : uint
    zsig : uint
    eps : float
    qscale : float
    taps : uint
    salt : uint
}

struct Lab {
    rows : int
    keep : int
    xs : array<MetalBuffer?>      //! a round's projection rows [TROWS x CD]
    bs : array<MetalBuffer?>      //! its raw beta rows [TROWS x NVH]
    gs : array<MetalBuffer?>      //! its raw alpha rows
    zs : array<MetalBuffer?>      //! its gate rows [TROWS x DI]
    w : MetalBuffer?
    aa : MetalBuffer?
    dtb : MetalBuffer?
    wn : MetalBuffer?
    ppool : MetalBuffer?          //! the engine arm's pool: [state A | state B | history A | history B], LAYERS each
    cv : MetalBuffer?
    ptape : MetalBuffer?
    po : MetalBuffer?
    osc : MetalBuffer?            //! where the replay's scan lands its raw rows
    grp : array<MetalBuffer?>     //! the group tables: [direction x 2 + (the replay's ? 1 : 0)]
    fpool : MetalBuffer?          //! a fold arm's pool: [state | history A | history B]
    spool : MetalBuffer?          //! the self check's: the fold arm's pool and a second state region the rows step stores into
    ftape : array<MetalBuffer?>
    fo : MetalBuffer?
    vpool : MetalBuffer?
    vtape : array<MetalBuffer?>
    vo : MetalBuffer?
    qrow : MetalBuffer?           //! the value-row arm's q rows, v rows, betas and raw outputs
    vrow : MetalBuffer?
    brow : MetalBuffer?
    raw : MetalBuffer?
    p_rows : MetalComputePipeline?
    p_hist : MetalComputePipeline?
    p_tape : MetalComputePipeline?
    p_scan : MetalComputePipeline?
    p_fold : MetalComputePipeline?
    p_efold : MetalComputePipeline?   //! the engine's fold stamp
    epend : array<MetalBuffer?>   //! its owed table: nothing owed, the kept rows owed
    epool : MetalBuffer?          //! its pool, laid out as the engine arm's
    etape : array<MetalBuffer?>
    eo : MetalBuffer?
    st_last : array<float>        //! the last layer's start state and history: what the CPU reference steps from
    hi_last : array<float>
    p_prep : MetalComputePipeline?
    p_step : MetalComputePipeline?
    p_gate : MetalComputePipeline?
}

//! the engine arm's tape slot of a layer, floats: [cv rows | projection rows | beta rows | alpha rows]
def pslot(lab : Lab) : int => 2 * lab.rows * (CD + NVH)

def prod_args(l : int) : DnArgs
    => DnArgs(cd = uint(CD), dconv = uint(TAPS + 1), kd = uint(KD), ds = uint(DS), nvh = uint(NVH), nkh = uint(NKH), di = uint(DI),
        eps = EPS, qscale = 1.0 / sqrt(float(DS)), split = 1u, sslice = uint(l * SF), cslice = uint(l * HF), bstr = uint(NVH))

def fbytes(floats : int) : uint64 => uint64(floats) * 4ul

//! a layer's verify as the engine encodes it: the fused rows into the shadow region, the history advance, the tape copy
def enc_prod_verify(enc : MetalComputeEncoder?; lab : Lab; l, inp, dir : int; whole : bool = true; kept : bool = false) {
    var ka = prod_args(l)
    let grp = lab.grp[dir * 2 + (kept ? 1 : 0)]
    kn_pipeline(enc, lab.p_rows)
    kn_buffer(enc, lab.xs[inp], 0ul, 0)
    kn_buffer(enc, lab.ppool, 0ul, 1)
    kn_buffer(enc, lab.w, 0ul, 2)
    kn_buffer(enc, lab.ppool, 0ul, 3)
    kn_buffer(enc, lab.bs[inp], 0ul, 4)
    kn_buffer(enc, lab.gs[inp], 0ul, 5)
    kn_buffer(enc, lab.aa, 0ul, 6)
    kn_buffer(enc, lab.dtb, 0ul, 7)
    kn_buffer(enc, lab.po, 0ul, 8)
    kn_buffer(enc, lab.ppool, 0ul, 9)
    kn_buffer(enc, grp, 0ul, 10)
    kn_kargs(enc, ka, 11)
    kn_buffer(enc, lab.ppool, 0ul, 12)
    kn_buffer(enc, lab.zs[inp], 0ul, 13)
    kn_buffer(enc, lab.wn, 0ul, 14)
    kn_buffer(enc, lab.cv, 0ul, 15)
    kn_tgmem(enc, MetalDnRowsFused_metal_dn_rows_fused_msl_tgmem, 0)
    kn_dispatch(enc, uint3(uint(NVH), 1u, 1u), uint3(uint(DS * 4), 1u, 1u))
    return if (!whole)
    enc_prod_hist(enc, lab, l, lab.xs[inp], 0ul, grp)
    var ta = DnTapeArgs(cd = uint(CD), nvh = uint(NVH), n = uint(lab.rows), ng = 1u, ba_rows = 0u)
    kn_pipeline(enc, lab.p_tape)
    kn_buffer(enc, lab.cv, 0ul, 0)
    kn_buffer(enc, lab.xs[inp], 0ul, 1)
    kn_buffer(enc, lab.bs[inp], 0ul, 2)
    kn_buffer(enc, lab.gs[inp], 0ul, 3)
    kn_buffer(enc, lab.ptape, fbytes(l * pslot(lab)), 4)
    kn_kargs(enc, ta, 5)
    kn_dispatch(enc, uint3(uint(lab.rows * CD / 256), 1u, 1u), uint3(256u, 1u, 1u))
}

def enc_prod_hist(enc : MetalComputeEncoder?; lab : Lab; l : int; x : MetalBuffer?; xoff : uint64; grp : MetalBuffer?) {
    var ka = prod_args(l)
    kn_pipeline(enc, lab.p_hist)
    kn_buffer(enc, x, xoff, 0)
    kn_buffer(enc, lab.ppool, 0ul, 1)
    kn_buffer(enc, lab.ppool, 0ul, 2)
    kn_buffer(enc, grp, 0ul, 3)
    kn_kargs(enc, ka, 4)
    kn_buffer(enc, lab.ppool, 0ul, 5)
    kn_dispatch(enc, uint3(uint(CD / 256), 1u, 1u), uint3(256u, 1u, 1u))
}

//! a layer's verify of round `par` through the engine's fold stamp over its own pool: the `dir` regions read and - where rows
//! are owed - the other ones written; the tapes alternate by the round
def enc_eng_fold(enc : MetalComputeEncoder?; lab : Lab; l, inp, dir, par : int; owed : bool) {
    var ka = prod_args(l)
    ka.tprev = uint(l * SLOT)
    ka.tnew = uint(l * SLOT)
    kn_pipeline(enc, lab.p_efold)
    kn_buffer(enc, lab.xs[inp], 0ul, 0)
    kn_buffer(enc, lab.epool, 0ul, 1)
    kn_buffer(enc, lab.w, 0ul, 2)
    kn_buffer(enc, lab.epool, 0ul, 3)
    kn_buffer(enc, lab.bs[inp], 0ul, 4)
    kn_buffer(enc, lab.gs[inp], 0ul, 5)
    kn_buffer(enc, lab.aa, 0ul, 6)
    kn_buffer(enc, lab.dtb, 0ul, 7)
    kn_buffer(enc, lab.eo, 0ul, 8)
    kn_buffer(enc, lab.epool, 0ul, 9)
    kn_buffer(enc, lab.grp[dir * 2], 0ul, 10)
    kn_kargs(enc, ka, 11)
    kn_buffer(enc, lab.epool, 0ul, 12)
    kn_buffer(enc, lab.zs[inp], 0ul, 13)
    kn_buffer(enc, lab.wn, 0ul, 14)
    kn_buffer(enc, lab.cv, 0ul, 15)
    kn_buffer(enc, lab.etape[(par + 1) & 1], 0ul, 16)
    kn_buffer(enc, lab.etape[par & 1], 0ul, 17)
    kn_buffer(enc, lab.epend[owed ? 1 : 0], 0ul, 18)
    kn_tgmem(enc, MetalDnRowsFold_metal_dn_rows_fold_msl_tgmem, 0)
    kn_dispatch(enc, uint3(uint(NVH), 1u, 1u), uint3(uint(DS * 4), 1u, 1u))
}

//! a layer's replay as the engine encodes it: the history advance and the scan over the kept rows, off the tape in place
def enc_prod_replay(enc : MetalComputeEncoder?; lab : Lab; l, dir : int) {
    var ka = prod_args(l)
    let grp = lab.grp[dir * 2 + 1]
    let tb = l * pslot(lab)
    let rcd = lab.rows * CD
    enc_prod_hist(enc, lab, l, lab.ptape, fbytes(tb + rcd), grp)
    kn_pipeline(enc, lab.p_scan)
    kn_buffer(enc, lab.ptape, fbytes(tb), 0)
    kn_buffer(enc, lab.ppool, 0ul, 1)
    kn_buffer(enc, lab.ptape, fbytes(tb + 2 * rcd), 2)
    kn_buffer(enc, lab.ptape, fbytes(tb + 2 * rcd + lab.rows * NVH), 3)
    kn_buffer(enc, lab.aa, 0ul, 4)
    kn_buffer(enc, lab.dtb, 0ul, 5)
    kn_buffer(enc, lab.osc, 0ul, 6)
    kn_buffer(enc, lab.ppool, 0ul, 7)
    kn_buffer(enc, grp, 0ul, 8)
    kn_kargs(enc, ka, 9)
    kn_buffer(enc, lab.ppool, 0ul, 10)
    kn_dispatch(enc, uint3(uint(DS / 16), uint(NVH), 1u), uint3(64u, 1u, 1u))
}

//! a fold arm's arguments of layer `l` in round `par`: the history and the tape alternate by the round
def fold_args(l, par, rows, npend : int) : FoldArgs {
    let ha = LAYERS * SF + l * HF
    let hb = ha + LAYERS * HF
    return FoldArgs(cd = uint(CD), kd = uint(KD), di = uint(DI), ds = uint(DS), nvh = uint(NVH), nkh = uint(NKH), rows = uint(rows),
        npend = uint(npend), sbase = uint(l * SF), hprev = uint((par & 1) == 0 ? ha : hb), hnew = uint((par & 1) == 0 ? hb : ha),
        tprev = uint(l * SLOT), tnew = uint(l * SLOT), trows = uint(TROWS), zsig = 0u, eps = EPS, qscale = 1.0 / sqrt(float(DS)), taps = uint(TAPS))
}

//! `stepped`: over the self check's pool, the rows step storing the state its lanes end with into the pool's second region
def enc_fold(enc : MetalComputeEncoder?; lab : Lab; l, par, inp, rows, npend : int; self_pool : bool = false; stepped : bool = false) {
    var fa = fold_args(l, par, rows, npend)
    fa.salt = stepped ? uint(LAYERS * (SF + 2 * HF) + l * SF) : 0u
    kn_pipeline(enc, lab.p_fold)
    kn_buffer(enc, lab.xs[inp], 0ul, 0)
    kn_buffer(enc, self_pool ? lab.spool : lab.fpool, 0ul, 1)
    kn_buffer(enc, lab.w, 0ul, 2)
    kn_buffer(enc, lab.bs[inp], 0ul, 3)
    kn_buffer(enc, lab.gs[inp], 0ul, 4)
    kn_buffer(enc, lab.aa, 0ul, 5)
    kn_buffer(enc, lab.dtb, 0ul, 6)
    kn_buffer(enc, lab.fo, 0ul, 7)
    kn_buffer(enc, lab.zs[inp], 0ul, 8)
    kn_buffer(enc, lab.wn, 0ul, 9)
    kn_kargs(enc, fa, 10)
    kn_buffer(enc, lab.ftape[(par + 1) & 1], 0ul, 11)
    kn_buffer(enc, lab.ftape[par & 1], 0ul, 12)
    kn_dispatch(enc, uint3(uint(NVH), 1u, 1u), uint3(uint(DS * 4), 1u, 1u))
}

//! the value-row arm's layer: `part` 0 = all three dispatches, 1 the prep alone, 2 the step, 3 the gate
def enc_vr(enc : MetalComputeEncoder?; lab : Lab; l, par, inp, rows, npend : int; part : int = 0) {
    var fa = fold_args(l, par, rows, npend)
    let tp = lab.vtape[(par + 1) & 1]
    let tn = lab.vtape[par & 1]
    if (part == 0 || part == 1) {
        kn_pipeline(enc, lab.p_prep)
        kn_buffer(enc, lab.xs[inp], 0ul, 0)
        kn_buffer(enc, lab.vpool, 0ul, 1)
        kn_buffer(enc, lab.w, 0ul, 2)
        kn_buffer(enc, lab.bs[inp], 0ul, 3)
        kn_buffer(enc, lab.gs[inp], 0ul, 4)
        kn_buffer(enc, lab.aa, 0ul, 5)
        kn_buffer(enc, lab.dtb, 0ul, 6)
        kn_kargs(enc, fa, 7)
        kn_buffer(enc, tp, 0ul, 8)
        kn_buffer(enc, tn, 0ul, 9)
        kn_buffer(enc, lab.qrow, 0ul, 10)
        kn_buffer(enc, lab.vrow, 0ul, 11)
        kn_buffer(enc, lab.brow, 0ul, 12)
        kn_dispatch(enc, uint3(uint(CD / 128), 1u, 1u), uint3(128u, 1u, 1u))
    }
    if (part == 0 || part == 2) {
        kn_pipeline(enc, lab.p_step)
        kn_buffer(enc, lab.qrow, 0ul, 0)
        kn_buffer(enc, lab.vpool, 0ul, 1)
        kn_buffer(enc, lab.vrow, 0ul, 2)
        kn_buffer(enc, lab.brow, 0ul, 3)
        kn_kargs(enc, fa, 4)
        kn_buffer(enc, tp, 0ul, 5)
        kn_buffer(enc, tn, 0ul, 6)
        kn_buffer(enc, lab.raw, 0ul, 7)
        kn_dispatch(enc, uint3(uint(NVH), uint(DS / (4 * NSG)), 1u), uint3(uint(32 * NSG), 1u, 1u))
    }
    if ((part == 0 || part == 3) && rows > 0) {
        kn_pipeline(enc, lab.p_gate)
        kn_buffer(enc, lab.raw, 0ul, 0)
        kn_buffer(enc, lab.zs[inp], 0ul, 1)
        kn_buffer(enc, lab.wn, 0ul, 2)
        kn_buffer(enc, lab.vo, 0ul, 3)
        kn_kargs(enc, fa, 4)
        kn_dispatch(enc, uint3(uint(NVH), uint(rows), 1u), uint3(32u, 1u, 1u))
    }
}

def zeros(floats : int) : array<float> {
    var z : array<float>
    z |> reserve(floats)
    z |> resize(floats)
    return <- z
}

//! a pool's first `floats` floats: `buf_download` resizes with no reserve, which panics past max_unreserved_size (64 MB)
def pool_floats(b : MetalBuffer?; floats : int) : array<float> {
    var a <- zeros(floats)
    unsafe {
        memcpy(addr<void?>(a[0]), metal_buffer_contents(b), fbytes(floats))
    }
    return <- a
}

def grp_buf(dev : MetalDevice?; npos, s0, s1, h0, h1 : int) : MetalBuffer? {
    var g <- [0u, uint(npos), uint(s0), uint(s1), uint(h0), uint(h1), 0u, 0u]
    var b = metal_buffer_from(dev, 32ul, unsafe(addr<void?>(g[0])))
    delete g
    return b
}

//! the operands and the three pools, each from one start: the value-row pool holds the state transposed
def make_planes(dev : MetalDevice?; var lab : Lab) {
    make_operands(dev, lab)
    make_pools(dev, lab)
    make_scratch(dev, lab)
}

//! the rounds' operand rows and a layer's weights
def make_operands(dev : MetalDevice?; var lab : Lab) {
    lab.xs |> reserve(ROUNDS)
    lab.bs |> reserve(ROUNDS)
    lab.gs |> reserve(ROUNDS)
    lab.zs |> reserve(ROUNDS)
    for (r in range(ROUNDS)) {
        var x <- race_fill(TROWS * CD, 11 + r, 1.0, 0.0)
        var b <- race_fill(TROWS * NVH, 21 + r, 4.0, 0.0)
        var g <- race_fill(TROWS * NVH, 31 + r, 4.0, 0.0)
        var z <- race_fill(TROWS * DI, 41 + r, 4.0, 0.0)
        lab.xs |> push(buf_upload(dev, x))
        lab.bs |> push(buf_upload(dev, b))
        lab.gs |> push(buf_upload(dev, g))
        lab.zs |> push(buf_upload(dev, z))
        delete x
        delete b
        delete g
        delete z
    }
    var w <- race_fill(CD * (TAPS + 1), 1, 1.2, 0.0)
    var aa <- race_fill(NVH, 2, 0.4, -0.5)
    var dtb <- race_fill(NVH, 3, 0.5, 0.0)
    var wn <- race_fill(DS, 4, 0.2, 1.0)
    lab.w = buf_upload(dev, w)
    lab.aa = buf_upload(dev, aa)
    lab.dtb = buf_upload(dev, dtb)
    lab.wn = buf_upload(dev, wn)
    delete w
    delete aa
    delete dtb
    delete wn
}

//! the state and history pools of the engine's, the fold's and the value-row arms, and the engine arms' group tables
def make_pools(dev : MetalDevice?; var lab : Lab) {
    var st <- race_fill(LAYERS * SF, 5, 0.2, 0.0)
    var hi <- race_fill(LAYERS * HF, 6, 1.0, 0.0)
    var pp <- zeros(2 * LAYERS * (SF + HF))
    var fp <- zeros(LAYERS * (SF + 2 * HF))
    var vp <- zeros(LAYERS * (SF + 2 * HF))
    for (i in range(LAYERS * SF)) {
        pp[i] = st[i]
        fp[i] = st[i]
    }
    for (lh in range(LAYERS * NVH)) {
        let base = lh * DS * DS
        for (i in range(DS)) {
            for (j in range(DS)) {
                vp[base + j * DS + i] = st[base + i * DS + j]
            }
        }
    }
    for (i in range(LAYERS * HF)) {
        pp[2 * LAYERS * SF + i] = hi[i]
        fp[LAYERS * SF + i] = hi[i]
        vp[LAYERS * SF + i] = hi[i]
    }
    lab.ppool = buf_upload(dev, pp)
    lab.epool = buf_upload(dev, pp)
    lab.st_last <- copy_span(st, (LAYERS - 1) * SF, SF)
    lab.hi_last <- copy_span(hi, (LAYERS - 1) * HF, HF)
    lab.fpool = buf_upload(dev, fp)
    var sp <- zeros(LAYERS * (2 * SF + 2 * HF))
    for (i in range(LAYERS * (SF + 2 * HF))) {
        sp[i] = fp[i]
    }
    lab.spool = buf_upload(dev, sp)
    delete sp
    lab.vpool = buf_upload(dev, vp)
    delete st
    delete hi
    delete pp
    delete fp
    delete vp
    let sa = 0
    let sb = LAYERS * SF
    let ha = 2 * LAYERS * SF
    let hb = ha + LAYERS * HF
    lab.grp <- [grp_buf(dev, lab.rows, sa, sb, ha, hb), grp_buf(dev, lab.keep, sa, sb, ha, hb),
        grp_buf(dev, lab.rows, sb, sa, hb, ha), grp_buf(dev, lab.keep, sb, sa, hb, ha)]
}

//! the arms' tapes, outputs and scratch rows, and the engine fold stamp's owed tables
def make_scratch(dev : MetalDevice?; var lab : Lab) {
    lab.cv = buf_fill(dev, TROWS * CD, 0.0)
    lab.epend |> reserve(2)
    for (np in [0, lab.keep]) {
        var pw <- [uint(np), 0u, uint(lab.rows), 0u]
        lab.epend |> push(metal_buffer_from(dev, 16ul, unsafe(addr<void?>(pw[0]))))
        delete pw
    }
    lab.ptape = buf_fill(dev, LAYERS * pslot(lab), 0.0)
    lab.po = buf_fill(dev, TROWS * DI, 0.0)
    lab.osc = buf_fill(dev, TROWS * DI, 0.0)
    lab.fo = buf_fill(dev, TROWS * DI, 0.0)
    lab.vo = buf_fill(dev, TROWS * DI, 0.0)
    lab.eo = buf_fill(dev, TROWS * DI, 0.0)
    lab.ftape |> reserve(2)
    lab.vtape |> reserve(2)
    lab.etape |> reserve(2)
    for (_t in range(2)) {
        lab.ftape |> push(buf_fill(dev, LAYERS * SLOT, 0.0))
        lab.vtape |> push(buf_fill(dev, LAYERS * SLOT, 0.0))
        lab.etape |> push(buf_fill(dev, LAYERS * SLOT, 0.0))
    }
    lab.qrow = buf_fill(dev, TROWS * KD, 0.0)
    lab.vrow = buf_fill(dev, TROWS * DI, 0.0)
    lab.brow = buf_fill(dev, TROWS * NVH, 0.0)
    lab.raw = buf_fill(dev, TROWS * DI, 0.0)
}

def make_psos(dev : MetalDevice?; var lab : Lab; foldf, convf : int) : bool {
    var err = ""
    let src = fread("modules/dasLLAMA/harness/dn_fold_race.metal")
    if (empty(src)) {
        print("dn_fold_race: run from the repo root\n")
        return false
    }
    let flags = "#define FOLDF {foldf}\n#define CONVF {convf}\n#define NSG {NSG}\n"
    lab.p_rows = pipeline_from_source(dev, MetalDnRowsFused_metal_dn_rows_fused_msl, MetalDnRowsFused_metal_dn_rows_fused_msl_entry, MetalDnRowsFused_metal_dn_rows_fused_msl_fastmath, err)
    lab.p_hist = pipeline_from_source(dev, metal_dn_conv_hist_msl, metal_dn_conv_hist_msl_entry, metal_dn_conv_hist_msl_fastmath, err)
    lab.p_tape = pipeline_from_source(dev, metal_dn_tape_msl, metal_dn_tape_msl_entry, metal_dn_tape_msl_fastmath, err)
    lab.p_scan = pipeline_from_source(dev, MetalDnScan_metal_dn_scan_msl, MetalDnScan_metal_dn_scan_msl_entry, MetalDnScan_metal_dn_scan_msl_fastmath, err)
    lab.p_fold = pso_from_source(dev, flags + src, "fold_rows", true, err)
    lab.p_efold = pipeline_from_source(dev, MetalDnRowsFold_metal_dn_rows_fold_msl, MetalDnRowsFold_metal_dn_rows_fold_msl_entry, MetalDnRowsFold_metal_dn_rows_fold_msl_fastmath, err)
    lab.p_prep = pso_from_source(dev, flags + src, "vr_prep", true, err)
    lab.p_step = pso_from_source(dev, flags + src, "vr_step", true, err)
    lab.p_gate = pso_from_source(dev, flags + src, "vr_gate", true, err)
    for (p in [lab.p_efold, lab.p_rows, lab.p_hist, lab.p_tape, lab.p_scan, lab.p_fold, lab.p_prep, lab.p_step, lab.p_gate]) {
        if (p == null) {
            print("pso: {err}\n")
            return false
        }
    }
    return true
}

//! `n` floats of `got` from `goff` against `want` from `woff`; `transposed` reads got's ds x ds blocks the other way round
def region_held(got : array<float>; goff : int; want : array<float>; woff, n : int; transposed : bool = false) : Held {
    var diff = 0.0
    var mag = 0.0
    var finite = true
    for (i in range(n)) {
        var gi = i
        if (transposed) {
            let blk = i / (DS * DS)
            let e = i % (DS * DS)
            gi = blk * DS * DS + (e % DS) * DS + e / DS
        }
        let g = got[goff + gi]
        let w = want[woff + i]
        finite &&= is_finite(g)
        diff = max(diff, abs(g - w))
        mag = max(mag, abs(w))
    }
    return (diff = diff, bound = 1e-4 * mag, ok = finite && diff <= 1e-4 * mag)
}

//! the CPU step's smalls: [conv taps | history image 0 | image 1 | a | dt | out-norm | round 0's betas | its alphas]
let C_HIST = CD * (TAPS + 1)
let C_A = C_HIST + 2 * HF
let C_DT = C_A + NVH
let C_WN = C_DT + NVH
let C_B = C_WN + DS
let C_G = C_B + TROWS * NVH

def cpu_smalls(lab : Lab) : array<float> {
    var smh <- buf_download(lab.w, CD * (TAPS + 1), type<float>)
    smh |> reserve(C_G + TROWS * NVH)
    smh |> push_from(lab.hi_last)
    smh |> push_from(lab.hi_last)
    smh |> push_from(buf_download(lab.aa, NVH, type<float>))
    smh |> push_from(buf_download(lab.dtb, NVH, type<float>))
    smh |> push_from(buf_download(lab.wn, DS, type<float>))
    smh |> push_from(buf_download(lab.bs[0], TROWS * NVH, type<float>))
    smh |> push_from(buf_download(lab.gs[0], TROWS * NVH, type<float>))
    return <- smh
}

//! the baseline's round 0 on the last layer, on the CPU: its gated rows and its state after the kept rows
struct DnCpu {
    rows : array<float>
    kept : array<float>
}

//! round 0's rows stepped one by one through `dn_step_ref` from the last layer's start state and history
def cpu_round0(lab : Lab) : DnCpu {
    var r : DnCpu
    var smh <- cpu_smalls(lab)
    var st := lab.st_last
    var inscope x <- buf_download(lab.xs[0], TROWS * CD, type<float>)
    var inscope z <- buf_download(lab.zs[0], TROWS * DI, type<float>)
    for (p in range(lab.rows)) {
        var inscope projh <- copy_span(x, p * CD, CD)
        projh |> push_from(copy_span(z, p * DI, DI))
        var inscope s <- dn_step_ref(projh, st, smh, p & 1, NVH, NKH, CD, DS, TAPS + 1, C_B + p * NVH, C_G + p * NVH, C_A, C_DT, 0, C_WN,
            C_HIST, EPS, 1.0 / sqrt(float(DS)))
        r.rows |> push_from(s.out)
        delete st
        delete smh
        st <- s.state
        smh <- s.smalls
        if (p + 1 == lab.keep) {
            r.kept := st
        }
    }
    delete st
    delete smh
    return <- r
}

//! each compared arm's worst hold: the baseline's against the CPU, the others' against the baseline
struct Verdicts {
    base : Held
    replay : Held   //! the baseline's replay against its own rows step
    efold : Held
    fold : Held
    vr : Held
}

//! the hold of `a` and `b` whose difference stands nearest its bound, failing where either fails
def worse(a, b : Held) : Held {
    let ra = a.diff / max(a.bound, 1e-30)
    let rb = b.diff / max(b.bound, 1e-30)
    return (diff = ra >= rb ? a.diff : b.diff, bound = ra >= rb ? a.bound : b.bound, ok = a.ok && b.ok)
}

def say(name, against : string; h : Held; var into : Held&) {
    print("{name}: {compare_words(h, against, "every element")}\n")
    into = worse(into, h)
}

//! round 0's baseline held: its replay against its rows step, and its rows and kept state against the CPU reference
def check_baseline(lab : Lab; stepped : array<float>; var v : Verdicts&) {
    var replayed <- pool_floats(lab.ppool, 2 * LAYERS * SF)
    say("the engine's replay against its own rows step, state", "the rows step", region_held(replayed, LAYERS * SF, stepped, LAYERS * SF, LAYERS * SF), v.replay)
    var inscope cpu <- cpu_round0(lab)
    var inscope po <- buf_download(lab.po, lab.rows * DI, type<float>)
    say("round 0 gated rows of the last layer, the engine's round", "the CPU reference", region_held(po, 0, cpu.rows, 0, lab.rows * DI), v.base)
    say("the last layer's state after the kept rows, the engine's round", "the CPU reference", region_held(replayed, (2 * LAYERS - 1) * SF, cpu.kept, 0, SF), v.base)
    delete replayed
}

//! round `rnd` of every arm from where the round before left it, each compared arm's gated rows of the last layer held
def check_round(queue : MetalCommandQueue?; lab : Lab; rnd : int; stepped : array<float>; var v : Verdicts&) {
    let od = lab.rows * DI
    let np = rnd == 0 ? 0 : lab.keep
    chain_ms(queue, 2 * LAYERS) $(enc; i) {
        if (i < LAYERS) {
            enc_prod_verify(enc, lab, i, rnd, rnd & 1)
        } else {
            enc_prod_replay(enc, lab, i - LAYERS, rnd & 1)
        }
    }
    if (rnd == 0) {
        check_baseline(lab, stepped, v)
    }
    chain_ms(queue, LAYERS) $(enc; i) {
        enc_fold(enc, lab, i, rnd, rnd, lab.rows, np)
    }
    chain_ms(queue, LAYERS) $(enc; i) {
        enc_vr(enc, lab, i, rnd, rnd, lab.rows, np)
    }
    //! the fold stamp's first round reads the start; each round after reads the region the round before stored
    chain_ms(queue, LAYERS) $(enc; i) {
        enc_eng_fold(enc, lab, i, rnd, rnd == 0 ? 0 : (rnd - 1) & 1, rnd, rnd > 0)
    }
    var inscope want <- buf_download(lab.po, od, type<float>)
    var inscope fo <- buf_download(lab.fo, od, type<float>)
    var inscope vo <- buf_download(lab.vo, od, type<float>)
    var inscope eo <- buf_download(lab.eo, od, type<float>)
    if (rnd == 0) {
        //! layer 0's key rows: the engine's tape holds a row's conv rows whole, the fold arm's the key slice alone
        var inscope pt <- buf_download(lab.ptape, lab.rows * CD, type<float>)
        var inscope ft <- buf_download(lab.ftape[0], TROWS * (CD + KD), type<float>)
        for (p in range(lab.rows)) {
            say("round 0 key row {p}, fold_rows", "the engine's", region_held(ft, TROWS * CD + p * KD, pt, p * CD + KD, KD), v.fold)
        }
    }
    say("round {rnd} gated rows, the engine's fold stamp", "the engine's", region_held(eo, 0, want, 0, od), v.efold)
    say("round {rnd} gated rows, fold_rows", "the engine's", region_held(fo, 0, want, 0, od), v.fold)
    say("round {rnd} gated rows, vr", "the engine's", region_held(vo, 0, want, 0, od), v.vr)
}

//! the lab's fold arms flushed by a round of no rows, then every layer's state and history held to the engine's
def check_flush(queue : MetalCommandQueue?; lab : Lab; var v : Verdicts&) {
    chain_ms(queue, LAYERS) $(enc; i) {
        enc_fold(enc, lab, i, ROUNDS, 0, 0, lab.keep)
    }
    chain_ms(queue, LAYERS) $(enc; i) {
        enc_vr(enc, lab, i, ROUNDS, 0, 0, lab.keep)
    }
    var pp <- pool_floats(lab.ppool, 2 * LAYERS * (SF + HF))
    var fp <- pool_floats(lab.fpool, LAYERS * (SF + 2 * HF))
    var vp <- pool_floats(lab.vpool, LAYERS * (SF + 2 * HF))
    //! the engine's live regions after an odd count of rounds are the B ones; a fold arm's flush stored the history at A
    let live_s = (ROUNDS & 1) == 1 ? LAYERS * SF : 0
    let live_h = 2 * LAYERS * SF + ((ROUNDS & 1) == 1 ? LAYERS * HF : 0)
    let fold_h = LAYERS * SF + ((ROUNDS & 1) == 1 ? 0 : LAYERS * HF)
    say("state, fold_rows", "the engine's", region_held(fp, 0, pp, live_s, LAYERS * SF), v.fold)
    say("state, vr", "the engine's", region_held(vp, 0, pp, live_s, LAYERS * SF, true), v.vr)
    say("history, fold_rows", "the engine's", region_held(fp, fold_h, pp, live_h, LAYERS * HF), v.fold)
    say("history, vr", "the engine's", region_held(vp, fold_h, pp, live_h, LAYERS * HF), v.vr)
    delete pp
    delete fp
    delete vp
}

//! every arm from the one start: three rounds, the lab's fold arms flushed after them
def check(queue : MetalCommandQueue?; lab : Lab) : Verdicts {
    let clean : Held = (diff = 0.0, bound = 0.0, ok = true)
    var v = Verdicts(base = clean, replay = clean, efold = clean, fold = clean, vr = clean)
    //! the state the engine's rows step itself leaves after the kept rows: what its replay's scan is held to
    chain_ms(queue, LAYERS) $(enc; i) {
        enc_prod_verify(enc, lab, i, 0, 0, false, true)
    }
    var stepped <- pool_floats(lab.ppool, 2 * LAYERS * SF)
    for (rnd in range(ROUNDS)) {
        check_round(queue, lab, rnd, stepped, v)
    }
    delete stepped
    check_flush(queue, lab, v)
    return v
}

//! the fold held to the rows step it tapes: the kept rows stepped from the start (the state the lanes end with stored aside),
//! then the same rows folded off the tape into the start; and that rows step against the engine's own
def self_check(queue : MetalCommandQueue?; lab : Lab) : bool {
    var ok = true
    chain_ms(queue, LAYERS) $(enc; i) {
        enc_prod_verify(enc, lab, i, 0, 0, false, true)
    }
    chain_ms(queue, LAYERS) $(enc; i) {
        enc_fold(enc, lab, i, 0, 0, lab.keep, 0, true, true)
    }
    chain_ms(queue, LAYERS) $(enc; i) {
        enc_fold(enc, lab, i, 1, 0, 0, lab.keep, true)
    }
    var eng <- pool_floats(lab.ppool, 2 * LAYERS * SF)
    var sp <- pool_floats(lab.spool, LAYERS * (2 * SF + 2 * HF))
    let aside = LAYERS * (SF + 2 * HF)
    let hs = region_held(sp, aside, eng, LAYERS * SF, LAYERS * SF)
    print("fold_rows' rows step against the engine's, state after the kept rows: {compare_words(hs, "the engine's", "every element")}\n")
    var folded : array<float>
    folded |> reserve(LAYERS * SF)
    folded |> resize(LAYERS * SF)
    for (i in range(LAYERS * SF)) {
        folded[i] = sp[i]
    }
    let hf = region_held(folded, 0, sp, aside, LAYERS * SF)
    print("the fold against the rows step it tapes, state: {compare_words(hf, "the rows step", "every element")}\n")
    ok &&= hf.diff == 0.0 && hf.ok
    delete eng
    delete sp
    delete folded
    return ok
}

//! a timed arm: its row's name and, for a compared arm, its hold and what the hold was against
struct Arm {
    name : string
    compared : bool
    held : Held
    against : string
    region : string
}

//! the timed arms in the order `enc_arm` numbers them
def arms_of(v : Verdicts) : array<Arm> {
    let gated = "every round's gated rows of the last layer"
    return <- [
        Arm(name = "engine round: verify + replay", compared = true, held = v.base, against = "the CPU reference",
            region = "round 0's gated rows and kept state of the last layer"),
        Arm(name = "  engine verify: rows fused + history + tape"),
        Arm(name = "  the rows fused alone"),
        Arm(name = "  engine replay: history + scan of the kept rows"),
        Arm(name = "the engine's fold stamp, the kept rows owed", compared = true, held = v.efold, against = "the engine's round", region = gated),
        Arm(name = "  nothing owed"),
        Arm(name = "fold_rows", compared = true, held = v.fold, against = "the engine's round", region = "{gated}, every layer's state and history"),
        Arm(name = "  nothing pending"),
        Arm(name = "vr: prep + step + gate", compared = true, held = v.vr, against = "the engine's round", region = "{gated}, every layer's state and history"),
        Arm(name = "  the prep"),
        Arm(name = "  the step"),
        Arm(name = "  the step, nothing pending"),
        Arm(name = "  the gate")]
}

//! layer `i` of the engine's arms, 0 .. 5 in `arms_of`
def enc_engine_arm(enc : MetalComputeEncoder?; lab : Lab; arm, i : int) {
    if (arm == 0) {
        enc_prod_verify(enc, lab, i, 0, 0)
        metal_memory_barrier(enc)
        enc_prod_replay(enc, lab, i, 0)
    } elif (arm == 1) {
        enc_prod_verify(enc, lab, i, 0, 0)
    } elif (arm == 2) {
        enc_prod_verify(enc, lab, i, 0, 0, false)
    } elif (arm == 3) {
        enc_prod_replay(enc, lab, i, 0)
    } else {
        enc_eng_fold(enc, lab, i, 0, 0, arm == 4 ? 1 : 0, arm == 4)
    }
}

//! layer `i` of arm `arm` in `arms_of`
def enc_arm(enc : MetalComputeEncoder?; lab : Lab; arm, i : int) {
    if (arm < 6) {
        enc_engine_arm(enc, lab, arm, i)
    } elif (arm < 8) {
        enc_fold(enc, lab, i, 0, 0, lab.rows, arm == 6 ? lab.keep : 0)
    } elif (arm == 8) {
        enc_vr(enc, lab, i, 0, 0, lab.rows, lab.keep)
    } else {
        enc_vr(enc, lab, i, 0, 0, lab.rows, arm == 11 ? 0 : lab.keep, arm == 9 ? 1 : (arm == 12 ? 3 : 2))
    }
}

//! `arm`'s report row: its best round and the rounds' cv, and its compare or `timing-only`; no time where a round refused or
//! the arm missed its bound. False where it printed no time
def row(arm : Arm; us : array<double>) : bool {
    for (u in us) {
        if (u < 0.0lf) {
            refused_row(arm.name)
            return false
        }
    }
    let words = arm.compared ? compare_words(arm.held, arm.against, arm.region) : "timing-only"
    if (arm.compared && !arm.held.ok) {
        print("{arm.name}\tno time: {words}\n")
        return false
    }
    var t <- [for (u in us); float(u)]
    let s = spread_of(t)
    print("{arm.name}\t{s.best:7.2f} us a layer  {s.best * float(LAYERS) / 1000.0:6.3f} ms a round  cv {s.cv:4.1f}%{s.cv > 3.0 ? "  VOID" : ""}  {words}\n")
    return true
}

//! every arm timed in turn and reported; the tally of rows printed and refused
def race(queue : MetalCommandQueue?; lab : Lab; v : Verdicts) : RaceTally {
    print("{lab.rows} rows a verify, {lab.keep} kept; a layer's state {SF * 4 / 1024} KB; best of {CLOCK.rounds} rounds after {CLOCK.burn} warmup rounds\n")
    var inscope arms <- arms_of(v)
    var inscope us <- rounds_in_turn(queue, CLOCK, length(arms)) $(enc; arm, i) {
        enc_arm(enc, lab, arm, i)
    }
    var t : RaceTally
    for (a, u in arms, us) {
        tally(t, row(a, u) ? 1 : -1)
    }
    return t
}

[export]
def main : int {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let args <- race_int_args(get_command_line_arguments(), [6, 4, 1, 0])
        var lab = Lab(rows = clamp(args[0], 1, TROWS), keep = 1)
        lab.keep = clamp(args[1], 1, lab.rows)
        var dev = metal_create_system_default_device()
        var queue = metal_new_command_queue(dev)
        return 1 if (!make_psos(dev, lab, args[2], args[3]))
        make_planes(dev, lab)
        let bits = self_check(queue, lab)
        let v = check(queue, lab)
        let held = bits && v.base.ok && v.replay.ok && v.efold.ok && v.fold.ok && v.vr.ok
        let rc = race_exit(race(queue, lab, v), "dn_fold_race")
        return held && rc == 0 ? 0 : 1
    } else {
        print("dn_fold_race: no das_metal in this build\n")
        return 0
    }
}
