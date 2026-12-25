options gen2
options persistent_heap
options _dasllama_internal = true

// THE SELECTOR'S WALK - the DFlash2 selector's walk at a round's shape (seven positions, sixteen candidates a position,
// codebooks of rank 256 in Q8_0), three ways:
//   the engine's (MetalDflashWalkConf, the baseline): one threadgroup steps the positions in series, a position's scores
//     waiting the pick before it;
//   lat + pick: a threadgroup a position lands the position's scores under every predecessor it can have - a lane a
//     (predecessor, candidate) pair - and a pick kernel walks the landed tables;
//   split + pick: a threadgroup a (position, predecessor), the engine's position body, then the same pick;
//   lat + chase, split + chase: the score kernel lands every (position, predecessor)'s best candidate and its confidence
//     too, and the walk is seven loads.
// Held first: the baseline's anchors and picks against the CPU's walk (`df_walk_oracle`) id for id - the CPU walk lands no
// confidences - and each raced form's picks against the baseline's id for id and its confidences within 1e-5 (the
// engine's sums compile under fast math, the raced ones under `fast` - the last word - which decides a confidence's last
// bits), and, with fast math off, the two forms' score tables against each other bit for bit. The compare region is every
// walk's anchor, picks and confidences. A timed row is a chain of SITES walks, each its own anchor, candidates, logits and
// selector rows over the one pair of codebooks. The raw MSL is dflash_walk_race.metal.
//
// Timing: the arms in turn - a round of each, then the next; 20 warmup rounds of each dropped, then 12 timed. A row reports
// the arm's best timed round, and its cv over the 12; an arm without a compare says `timing-only` (one stage of a form alone).
//
//   bin/daslang -jit modules/dasLLAMA/harness/dflash_walk_race.das [-- fast]
//
// fast: 1 compiles the score kernels under fast math (default), 2 without it.

require math
require daslib/math_bits   // uint_bits_to_float
require daslib/fio
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_classes_dflash
require dasllama/dasllama_gpu_kernels_common   // GkDflashWalkArgs
require dasllama/dasllama_kqformat
require ../tests/_dflash_oracle.das   // df_codebook, df_hash, df_walk_oracle: the walk cells' codebooks and the CPU walk
require ../tests/_compares.das   // copy_span
require _race_fixture
require _metal_race_fixture
require ../../../utils/serverbench/_row_stats.das   // spread_of: a row's best round and cv

let ND = 7
let K = 16
let RANK = 256
let VOCAB = 100000
let SITES = 12
let KR = K * RANK
let IDS = SITES * (ND + 1) + SITES * ND   //! the anchors and picks, then the confidences
let CLOCK = RaceClock(sites = SITES, rounds = 12, burn = 20)

struct Lab {
    p_eng : MetalComputePipeline?
    p_lat : MetalComputePipeline?
    p_split : MetalComputePipeline?
    p_pick : MetalComputePipeline?
    book : MetalBuffer?
    tok : MetalBuffer?
    hsel : MetalBuffer?
    cid : MetalBuffer?
    cval : MetalBuffer?
    sc : MetalBuffer?
    tab : MetalBuffer? [2]   //! the score tables: the lattice's, the split's
    bst : MetalBuffer? [2]   //! ... every (position, predecessor)'s best candidate
    cnf : MetalBuffer? [2]   //! ... and its confidence
    ids : MetalBuffer? [5]   //! the engine's, the lattice's and the split's under the pick, then under the chase
    p_chase : MetalComputePipeline?
    oracle : array<uint>   //! the CPU's anchors and picks, laid out as the engine's
    pq0 : uint
    nq0 : uint
}

def walk_args(lab : Lab; site : int) : GkDflashWalkArgs
    => GkDflashWalkArgs(rank = uint(RANK), k = uint(K), nd = uint(ND), pq0 = lab.pq0, nq0 = lab.nq0, tbase = uint(site), rbase = uint(site * ND),
        cbase = uint(SITES * (ND + 1) + site * ND))

def enc_engine(enc : MetalComputeEncoder?; lab : Lab; site : int) {
    var ka = walk_args(lab, site)
    kn_pipeline(enc, lab.p_eng)
    kn_buffer(enc, lab.tok, 0ul, 0)
    kn_buffer(enc, lab.hsel, 0ul, 1)
    kn_buffer(enc, lab.cid, 0ul, 2)
    kn_buffer(enc, lab.cval, 0ul, 3)
    for (slot in range(4, 12)) {
        kn_buffer(enc, lab.book, 0ul, slot)
    }
    kn_buffer(enc, lab.ids[0], 0ul, 12)
    kn_kargs(enc, ka, 13)
    kn_tgmem(enc, metal_dflash_walk_conf_msl_tgmem, 0)
    kn_dispatch(enc, uint3(1u), uint3(256u, 1u, 1u))
}

//! the scores of `site`'s positions: the lattice (`form` 0) or the split
def enc_scores(enc : MetalComputeEncoder?; lab : Lab; site, form : int) {
    var ka = walk_args(lab, site)
    kn_pipeline(enc, form == 0 ? lab.p_lat : lab.p_split)
    kn_buffer(enc, lab.tok, 0ul, 0)
    kn_buffer(enc, lab.hsel, 0ul, 1)
    kn_buffer(enc, lab.cid, 0ul, 2)
    kn_buffer(enc, lab.cval, 0ul, 3)
    for (slot in range(4, 8)) {
        kn_buffer(enc, lab.book, 0ul, slot)
    }
    kn_buffer(enc, lab.sc, 0ul, 8)
    kn_buffer(enc, lab.tab[form], 0ul, 9)
    kn_kargs(enc, ka, 10)
    kn_buffer(enc, lab.bst[form], 0ul, 11)
    kn_buffer(enc, lab.cnf[form], 0ul, 12)
    kn_dispatch(enc, form == 0 ? uint3(uint(ND), 1u, 1u) : uint3(uint(K), uint(ND), 1u), uint3(256u, 1u, 1u))
}

def enc_chase(enc : MetalComputeEncoder?; lab : Lab; site, form : int) {
    var ka = walk_args(lab, site)
    kn_pipeline(enc, lab.p_chase)
    kn_buffer(enc, lab.tok, 0ul, 0)
    kn_buffer(enc, lab.cid, 0ul, 1)
    kn_buffer(enc, lab.bst[form], 0ul, 2)
    kn_buffer(enc, lab.cnf[form], 0ul, 3)
    kn_buffer(enc, lab.ids[3 + form], 0ul, 4)
    kn_kargs(enc, ka, 5)
    kn_dispatch(enc, uint3(1u), uint3(32u, 1u, 1u))
}

def enc_pick(enc : MetalComputeEncoder?; lab : Lab; site, form : int) {
    var ka = walk_args(lab, site)
    kn_pipeline(enc, lab.p_pick)
    kn_buffer(enc, lab.tok, 0ul, 0)
    kn_buffer(enc, lab.cid, 0ul, 1)
    kn_buffer(enc, lab.tab[form], 0ul, 2)
    kn_buffer(enc, lab.ids[1 + form], 0ul, 3)
    kn_kargs(enc, ka, 4)
    kn_dispatch(enc, uint3(1u), uint3(32u, 1u, 1u))
}

//! every site's walk on the CPU (`df_walk_oracle`): the anchors and picks as the engine lands them
def walk_oracle(dr : DflashDrafter; tok, cid : array<uint>; cval, hsel : array<float>) : array<uint> {
    var ids : array<uint>
    ids |> reserve(SITES * (ND + 1))
    for (s in range(SITES)) {
        var inscope c <- copy_span(cid, s * ND * K, ND * K)
        var inscope v <- copy_span(cval, s * ND * K, ND * K)
        var inscope h <- copy_span(hsel, s * ND * RANK, ND * RANK)
        var inscope w <- df_walk_oracle(dr, int(tok[s]), ND, K, RANK, c, v, h, false, false)
        ids |> push_from(w)
    }
    return <- ids
}

def make_planes(dev : MetalDevice?; var lab : Lab) {
    var dr : DflashDrafter
    let prev = df_codebook(dr, KqFmt.q8, VOCAB, RANK, 11)
    let next = df_codebook(dr, KqFmt.q8, VOCAB, RANK, 23)
    lab.pq0 = uint(prev.off)
    lab.nq0 = uint(next.off)
    while ((length(dr.book_q) & 3) != 0) {
        dr.book_q |> push(0u8)
    }
    lab.book = buf_upload(dev, dr.book_q)
    var inscope tok <- [for (s in range(SITES)); uint(df_hash(s * 31 + 7) % VOCAB)]
    var inscope cid <- [for (i in range(SITES * ND * K)); uint(df_hash(i * 13 + 101) % VOCAB)]
    var inscope cval <- [for (i in range(SITES * ND * K)); float(df_hash(i + 211) % 64) * 0.25 - 8.0]
    var inscope hsel <- [for (i in range(SITES * ND * RANK)); float(df_hash(i + 77) % 400) * 0.01 - 2.0]
    dr.sel_prev = prev
    dr.sel_next = next
    lab.oracle <- walk_oracle(dr, tok, cid, cval, hsel)
    lab.tok = buf_upload(dev, tok)
    lab.cid = buf_upload(dev, cid)
    lab.cval = buf_upload(dev, cval)
    lab.hsel = buf_upload(dev, hsel)
    lab.sc = metal_new_buffer(dev, uint64(SITES * ND * 2 * KR * 4))
    for (f in range(2)) {
        lab.tab[f] = metal_new_buffer(dev, uint64(SITES * ND * K * K * 4))
        lab.bst[f] = metal_new_buffer(dev, uint64(SITES * ND * K * 4))
        lab.cnf[f] = metal_new_buffer(dev, uint64(SITES * ND * K * 4))
    }
    for (f in range(5)) {
        lab.ids[f] = metal_new_buffer(dev, uint64(IDS * 4))
    }
    delete dr
}

def make_psos(dev : MetalDevice?; var lab : Lab; fast : bool) : bool {
    var err = ""
    let src = fread("modules/dasLLAMA/harness/dflash_walk_race.metal")
    if (empty(src)) {
        print("dflash_walk_race: run from the repo root\n")
        return false
    }
    lab.p_eng = pipeline_from_source(dev, metal_dflash_walk_conf_msl, metal_dflash_walk_conf_msl_entry, metal_dflash_walk_conf_msl_fastmath, err)
    lab.p_lat = pso_from_source(dev, src, "walk_lat", fast, err)
    lab.p_split = pso_from_source(dev, src, "walk_split", fast, err)
    lab.p_pick = pso_from_source(dev, src, "walk_pick", metal_dflash_walk_conf_msl_fastmath, err)
    lab.p_chase = pso_from_source(dev, src, "walk_chase", true, err)
    for (p in [lab.p_eng, lab.p_lat, lab.p_split, lab.p_pick, lab.p_chase]) {
        if (p == null) {
            print("pso: {err}\n")
            return false
        }
    }
    return true
}

//! the words of `got` that differ from `want`'s, said under `name`
def words_held(name : string; got, want : array<uint>) : bool {
    var bad = 0
    var first = -1
    for (i in range(length(want))) {
        if (got[i] != want[i]) {
            bad++
            first = first < 0 ? i : first
        }
    }
    print("{name}: {bad} of {length(want)} words differ, the first at {first}\n")
    return bad == 0
}

typedef Verdict = tuple<words : string; ok : bool>

//! a walk form's landing against `want`: the anchors and picks id for id, the confidences within 1e-5
def walk_held(name : string; got, want : array<uint>) : Verdict {
    let npick = SITES * (ND + 1)
    var bad = 0
    var bits = 0
    var worst = 0.0
    for (i in range(npick)) {
        bad += got[i] != want[i] ? 1 : 0
    }
    for (i in range(npick, IDS)) {
        bits += got[i] != want[i] ? 1 : 0
        worst = max(worst, abs(uint_bits_to_float(got[i]) - uint_bits_to_float(want[i])))
    }
    print("{name} against the engine's: {bad} of {npick} ids differ; {bits} of {IDS - npick} confidences differ in their bits, by {worst} at most\n")
    return (words = "bit-exact vs the engine's on every id and confidence", ok = true) if (bad == 0 && bits == 0)
    let ok = bad == 0 && worst <= 1.0e-5
    return (words = "{ok ? "within" : "OUTSIDE"} 1e-05 of the engine's on every id and confidence ({bad} ids differ, largest confidence difference {worst})", ok = ok)
}

//! the baseline's anchors and picks against the CPU's walk, id for id
def oracle_held(eng, oracle : array<uint>) : Verdict {
    var bad = 0
    for (o, e in oracle, eng) {
        bad += e != o ? 1 : 0
    }
    print("the engine's walk against the CPU's: {bad} of {length(oracle)} ids differ\n")
    return (words = "bit-exact vs the CPU walk on every anchor and pick (the CPU walk lands no confidences)", ok = true) if (bad == 0)
    return (words = "OUTSIDE the CPU walk: {bad} of {length(oracle)} anchors and picks differ", ok = false)
}

//! the compared arms' holds: the baseline's against the CPU, each raced form's against the baseline
struct WalkHolds {
    eng : Verdict
    lat : Verdict
    spl : Verdict
    latc : Verdict
    splc : Verdict
    ok : bool   //! every hold passed, the control too
}

def check(queue : MetalCommandQueue?; lab : Lab; fast : bool) : WalkHolds {
    var h : WalkHolds
    let ran = chain_ms(queue, SITES) $(enc; i) {
        enc_engine(enc, lab, i)
        enc_scores(enc, lab, i, 0)
        metal_memory_barrier(enc)
        enc_pick(enc, lab, i, 0)
        metal_memory_barrier(enc)
        enc_scores(enc, lab, i, 1)
        metal_memory_barrier(enc)
        enc_pick(enc, lab, i, 1)
        enc_chase(enc, lab, i, 0)
        enc_chase(enc, lab, i, 1)
    }
    return h if (ran < 0.0lf)
    var inscope eng <- buf_download(lab.ids[0], IDS, type<uint>)
    var inscope tl <- buf_download(lab.tab[0], SITES * ND * K * K, type<uint>)
    var inscope ts <- buf_download(lab.tab[1], SITES * ND * K * K, type<uint>)
    let picks = length([for (s in range(SITES)); s; where eng[s * (ND + 1) + 1] != eng[s * (ND + 1) + 2]])
    print("the control: {picks} of {SITES} walks pick two ids at their first two positions\n")
    h.eng = oracle_held(eng, lab.oracle)
    h.lat = walk_held("lat + pick", buf_download(lab.ids[1], IDS, type<uint>), eng)
    h.spl = walk_held("split + pick", buf_download(lab.ids[2], IDS, type<uint>), eng)
    h.latc = walk_held("lat + chase", buf_download(lab.ids[3], IDS, type<uint>), eng)
    h.splc = walk_held("split + chase", buf_download(lab.ids[4], IDS, type<uint>), eng)
    //! under fast math the lattice's multiply and add contract, so its tables part from the split's in their last bits
    let tables = words_held("the lattice's score tables against the split's", tl, ts) || fast
    h.ok = picks > 0 && tables && h.eng.ok && h.lat.ok && h.spl.ok && h.latc.ok && h.splc.ok
    return h
}

//! a timed arm: what its walk encodes, and its compare - an empty `held.words` is a timing-only arm
struct Arm {
    name : string
    engine : bool    //! the engine's walk
    scores : int     //! the score kernel it runs first: -1 none, 0 the lattice, 1 the split
    tail : int       //! then: 0 nothing, 1 the pick, 2 the chase
    form : int       //! the tables the tail reads
    held : Verdict
}

def arms_of(h : WalkHolds) : array<Arm> {
    return <- [
        Arm(name = "the engine's walk", engine = true, scores = -1, held = h.eng),
        Arm(name = "lat + pick", scores = 0, tail = 1, held = h.lat),
        Arm(name = "  the lattice alone", scores = 0),
        Arm(name = "split + pick", scores = 1, tail = 1, form = 1, held = h.spl),
        Arm(name = "  the split alone", scores = 1),
        Arm(name = "  the pick alone", scores = -1, tail = 1),
        Arm(name = "lat + chase", scores = 0, tail = 2, held = h.latc),
        Arm(name = "split + chase", scores = 1, tail = 2, form = 1, held = h.splc),
        Arm(name = "  the chase alone", scores = -1, tail = 2)]
}

def enc_arm(enc : MetalComputeEncoder?; lab : Lab; a : Arm; i : int) {
    if (a.engine) {
        enc_engine(enc, lab, i)
    }
    if (a.scores >= 0) {
        enc_scores(enc, lab, i, a.scores)
        if (a.tail > 0) {
            metal_memory_barrier(enc)
        }
    }
    if (a.tail == 1) {
        enc_pick(enc, lab, i, a.form)
    } elif (a.tail == 2) {
        enc_chase(enc, lab, i, a.form)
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
    let compared = !empty(arm.held.words)
    if (compared && !arm.held.ok) {
        print("{arm.name}\tno time: {arm.held.words}\n")
        return false
    }
    var t <- [for (u in us); float(u)]
    let s = spread_of(t)
    print("{arm.name}\t{s.best:7.2f} us a walk  cv {s.cv:4.1f}%{s.cv > 3.0 ? "  VOID" : ""}  {compared ? arm.held.words : "timing-only"}\n")
    return true
}

def race(queue : MetalCommandQueue?; lab : Lab; h : WalkHolds) : RaceTally {
    print("{ND} positions, {K} candidates, rank {RANK}, Q8_0 codebooks of {VOCAB} rows; best of {CLOCK.rounds} rounds after {CLOCK.burn} warmup rounds\n")
    var inscope arms <- arms_of(h)
    var inscope us <- rounds_in_turn(queue, CLOCK, length(arms)) $(enc; arm, i) {
        enc_arm(enc, lab, arms[arm], i)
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
        var lab : Lab
        let args <- race_int_args(get_command_line_arguments(), [1])
        var dev = metal_create_system_default_device()
        var queue = metal_new_command_queue(dev)
        print("score kernels under fast math: {args[0] == 1}\n")
        return 1 if (!make_psos(dev, lab, args[0] == 1))
        make_planes(dev, lab)
        let h = check(queue, lab, args[0] == 1)
        let rc = race_exit(race(queue, lab, h), "dflash_walk_race")
        return h.ok && rc == 0 ? 0 : 1
    } else {
        print("dflash_walk_race: no das_metal in this build\n")
        return 0
    }
}
