options gen2
options persistent_heap
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true
options _function_length = 0   // main is one flat ladder: the site's planes, then every arm checked and timed on them
options _cyclomatic_complexity = 0

// MOE REMAINDER RACE - the routed remainder stamp (the tall pair's THR: an expert's rows past its whole 128-row tiles, in
// 32-row tiles) at Flash-Next's routed shapes, over a REAL window's per-layer rows an expert (moe_rem_hist.das writes
// them, one line a layer). One timed chain is the whole window's site: one dispatch a layer, each on its own layer's
// counts, the layers' order. Sites: `gate` (iq2xs, 2560 -> 640), `fused` (gate then up with the gated store, against one
// fused kernel), `down` (iq4nl32, 640 -> 2560). The engine's THR stamp (its own MSL) is the baseline; `mine` is this
// file's reproduction of it in moe_rem_race.metal, held bit-equal to it; knockouts split its cost; the candidate forms
// are held to the stamp over every remainder row of three layers. Arms alternate a chain each round; the median of
// ROUNDS chains and their cv (a cv past 3% voids the figure).
//
//   bin/daslang -jit modules/dasLLAMA/harness/moe_rem_race.das -- hist=<file> site=gate|fused|down [arms=a,b] [rounds=N] [np=N] [check | nocheck]

require daslib/fio
require daslib/strings_boost
require math
require daslib/math_bits
require daslib/f16_cvt
require strings
require metal/das_metal_boost
require ?das_metal das_metal
require dasllama/dasllama_metal_common
require dasllama/dasllama_metal_prefill
require dasllama/dasllama_kqformat
require ?das_metal ../tests/_metal_kernel_common.das   // kq_fill_planes, kq_split_doff
require _race_fixture
require _metal_race_fixture
require ../../../utils/serverbench/_row_stats.das

let NE = 512
let TWB_BYTES = 12288
let TBL_BYTES = 4096
let CHECK_LAYERS = fixed_array(0, 24, 47)

enum Kind {
    stamp      //! the engine's THR stamp
    th128      //! the engine's TH128 stamp (timing only: it serves the whole 128-row tiles)
    hand       //! rem_k with the arm's defines
    pair       //! fused site: gate then up (gu) - the stamp, or rem_k under the arm's defines
    fused      //! fused site: rem_fused
}

struct Arm {
    name : string
    kind : Kind
    defs : string = ""
    wide : bool = false     //! one threadgroup an expert's remainder: grid x 1
    tbl : bool = false      //! the grid table in threadgroup memory
    tallg : int = 0         //! TALLG: the tall grid's x
    tall : bool = false     //! the whole 128-row tiles (grid x npos/128), held to the engine TH128 stamp
    db : bool = false       //! two W stages a threadgroup: the next chunk decoded while the op runs, one barrier a chunk
    exact : bool = true     //! held bit-equal to the stamp (else its largest difference is reported)
    timing_only : bool = false
}

def arms_of(site : string) : array<Arm> {
    var out : array<Arm>
    if (site == "fused") {
        out <- [Arm(name = "pair_stamp", kind = Kind.pair),
                Arm(name = "pair_vec", kind = Kind.pair, defs = "#define VEC 1\n"),
                Arm(name = "pair_mine", kind = Kind.pair, defs = "#define MINE 1\n"),
                Arm(name = "pair_wsplit", kind = Kind.pair, defs = "#define WSPLIT 1\n", wide = true),
                Arm(name = "pair_wide", kind = Kind.pair, defs = "#define WIDE 1\n", wide = true),
                Arm(name = "pair_wsplit_vec", kind = Kind.pair, defs = "#define WSPLIT 1\n#define VEC 1\n", wide = true),
                Arm(name = "pair_wide_vec", kind = Kind.pair, defs = "#define WIDE 1\n#define VEC 1\n", wide = true),
                Arm(name = "fused", kind = Kind.fused),
                Arm(name = "fused_vec", kind = Kind.fused, defs = "#define VEC 1\n"),
                Arm(name = "fused_wide_vec", kind = Kind.fused, defs = "#define WIDE 1\n#define VEC 1\n", wide = true),
                Arm(name = "fused_tbl", kind = Kind.fused, defs = "#define TBL_TG 1\n", tbl = true),
                Arm(name = "fused_wide_tbl", kind = Kind.fused, defs = "#define WIDE 1\n#define TBL_TG 1\n", wide = true, tbl = true)]
        return <- out
    }
    out <- [Arm(name = "stamp", kind = Kind.stamp), Arm(name = "th128", kind = Kind.th128, timing_only = true),
            Arm(name = "mine", kind = Kind.hand),
            Arm(name = "t128_mine", kind = Kind.hand, defs = "#define TALL 1\n", tall = true),
            Arm(name = "t128_g1", kind = Kind.hand, defs = "#define TALL 1\n#define TALLG 1u\n", tall = true, tallg = 1),
            Arm(name = "t128_g2", kind = Kind.hand, defs = "#define TALL 1\n#define TALLG 2u\n", tall = true, tallg = 2),
            Arm(name = "t128_g4", kind = Kind.hand, defs = "#define TALL 1\n#define TALLG 4u\n", tall = true, tallg = 4),
            Arm(name = "t128_g8", kind = Kind.hand, defs = "#define TALL 1\n#define TALLG 8u\n", tall = true, tallg = 8),
            Arm(name = "t128_vec", kind = Kind.hand, defs = "#define TALL 1\n#define VEC 1\n", tall = true),
            Arm(name = "t128_ko_stage", kind = Kind.hand, defs = "#define TALL 1\n#define KO_STAGE 1\n", tall = true, timing_only = true),
            Arm(name = "t128_ko_tensor", kind = Kind.hand, defs = "#define TALL 1\n#define KO_TENSOR 1\n", tall = true, timing_only = true),
            Arm(name = "t128_db", kind = Kind.hand, defs = "#define TALL 1\n#define DB 1\n", tall = true, db = true),
            Arm(name = "ko_stage", kind = Kind.hand, defs = "#define KO_STAGE 1\n", timing_only = true),
            Arm(name = "ko_tensor", kind = Kind.hand, defs = "#define KO_TENSOR 1\n", timing_only = true),
            Arm(name = "ko_both", kind = Kind.hand, defs = "#define KO_STAGE 1\n#define KO_TENSOR 1\n", timing_only = true),
            Arm(name = "nop", kind = Kind.hand, defs = "#define NOP 1\n", timing_only = true),
            Arm(name = "t128_nop", kind = Kind.hand, defs = "#define TALL 1\n#define NOP 1\n", tall = true, timing_only = true),
            Arm(name = "wide_nop", kind = Kind.hand, defs = "#define WIDE 1\n#define NOP 1\n", wide = true, timing_only = true),
            Arm(name = "vec", kind = Kind.hand, defs = "#define VEC 1\n"),
            Arm(name = "vec_ko_tensor", kind = Kind.hand, defs = "#define VEC 1\n#define KO_TENSOR 1\n", timing_only = true),
            Arm(name = "db", kind = Kind.hand, defs = "#define DB 1\n", db = true),
            Arm(name = "wsplit_db", kind = Kind.hand, defs = "#define WSPLIT 1\n#define DB 1\n", wide = true, db = true),
            Arm(name = "wide_db", kind = Kind.hand, defs = "#define WIDE 1\n#define DB 1\n", wide = true, db = true),
            Arm(name = "wsplit", kind = Kind.hand, defs = "#define WSPLIT 1\n", wide = true),
            Arm(name = "wsplit_vec", kind = Kind.hand, defs = "#define WSPLIT 1\n#define VEC 1\n", wide = true),
            Arm(name = "wide", kind = Kind.hand, defs = "#define WIDE 1\n", wide = true),
            Arm(name = "wide_vec", kind = Kind.hand, defs = "#define WIDE 1\n#define VEC 1\n", wide = true),
            Arm(name = "wsplit_ko_tensor", kind = Kind.hand, defs = "#define WSPLIT 1\n#define KO_TENSOR 1\n", wide = true, timing_only = true),
            Arm(name = "wide_ko_stage", kind = Kind.hand, defs = "#define WIDE 1\n#define KO_STAGE 1\n", wide = true, timing_only = true)]
    if (site == "gate") {
        out |> push(Arm(name = "tbl_tg", kind = Kind.hand, defs = "#define TBL_TG 1\n", tbl = true))
        out |> push(Arm(name = "wide_tbl", kind = Kind.hand, defs = "#define WIDE 1\n#define TBL_TG 1\n", wide = true, tbl = true))
    }
    return <- out
}

//! the window's per-layer counts and their padded layout
struct Hist {
    nl : int
    npos : int
    cnt : array<uint>     //! nl x NE
    basep : array<uint>   //! nl x (NE + 1)
    mpad : array<int>     //! a layer's padded rows
    mpad_max : int
}

def read_hist(path : string) : Hist {
    var h : Hist
    var lines <- split(fread(path), "\n")
    h.cnt |> reserve(length(lines) * NE)
    h.basep |> reserve(length(lines) * (NE + 1))
    for (ln in lines) {
        continue if (empty(strip(ln)))
        var parts <- split(strip(ln), ",")
        if (length(parts) != NE) {
            panic("moe_rem_race: a line of {length(parts)} counts, want {NE}")
        }
        var acc = 0u
        var tot = 0
        for (p in parts) {
            let c = uint(to_int(p))
            h.cnt |> push(c)
            h.basep |> push(acc)
            acc += (c + 31u) / 32u * 32u
            tot += int(c)
        }
        h.basep |> push(acc)
        h.mpad |> push(int(acc))
        h.mpad_max = max(h.mpad_max, int(acc))
        h.npos = tot / 10
        h.nl++
        delete parts
    }
    delete lines
    return <- h
}

def lcg(var s : uint&) : uint {
    s = s * 1664525u + 1013904223u
    return s
}

//! the device planes of one site
struct Planes {
    fmt : int
    kdim : int
    ndim : int
    ks : MetalBuffer?     //! scales: iq2xs strips + d tail; iq4nl32 the d halves
    kq : MetalBuffer?
    ks2 : MetalBuffer?    //! the up plane (fused site)
    kq2 : MetalBuffer?
    doff : uint64
    soff : uint64
    xf : MetalBuffer?
    y : MetalBuffer?
    gy : MetalBuffer?
    hout : MetalBuffer?
    cnt : MetalBuffer?
    basep : MetalBuffer?
    ukd : MetalBuffer?
    und : MetalBuffer?
    gu0 : MetalBuffer?
    gu1 : MetalBuffer?
    ybytes : uint64
    ks_bytes : uint64
    kq_bytes : uint64
    cks : array<MetalBuffer?>   //! per-layer copies of the planes (np=N): layer l reads copy l % N, as a real window reads its own layer's planes
    ckq : array<MetalBuffer?>
    cks2 : array<MetalBuffer?>
    ckq2 : array<MetalBuffer?>
}

def copies_of(dev : MetalDevice?; var b : MetalBuffer?; bytes : uint64; n : int) : array<MetalBuffer?> {
    var out : array<MetalBuffer?>
    out |> reserve(n)
    out |> push(b)
    for (_i in range(1, n)) {
        var c = metal_buffer_from(dev, bytes, metal_buffer_contents(b))
        if (c == null) {
            panic("moe_rem_race: no memory for a plane copy")
        }
        out |> push(c)
    }
    return <- out
}

def upload(dev : MetalDevice?; var a : array<uint8>) : MetalBuffer? {
    var b = metal_buffer_from(dev, uint64(long_length(a)), unsafe(addr<void?>(a[0])))
    delete a
    return b
}

def make_planes(dev : MetalDevice?; site : string; h : Hist; np : int) : Planes {
    var p = Planes(fmt = site == "down" ? 2 : 1, kdim = site == "down" ? 640 : 2560, ndim = site == "down" ? 2560 : 640)
    let nel = NE * p.ndim * p.kdim
    if (p.fmt == 1) {
        let id = kq_desc(KqFmt.iq2xs).schema_id
        let nsb = nel / 256
        var kq, ks : array<uint8>
        kq |> reserve(nsb * 64)
        ks |> reserve(nsb * 18)
        kq_fill_planes(id, nsb, kq, ks)
        if (length(ks) != nsb * 18 || length(kq) != nsb * 64) {
            panic("iq2xs planes: {length(kq)} / {length(ks)} bytes for {nsb} superblocks")
        }
        p.doff = kq_split_doff(id, nsb)
        p.soff = 0ul
        if (site == "fused") {
            var kq2 := kq
            for (b in kq2) {
                b = uint8(uint(b) ^ 0x5Au)
            }
            var ks2 := ks
            p.kq2 = upload(dev, kq2)
            p.ks2 = upload(dev, ks2)
        }
        p.kq_bytes = uint64(long_length(kq))
        p.ks_bytes = uint64(long_length(ks))
        p.kq = upload(dev, kq)
        p.ks = upload(dev, ks)
    } else {
        let nblk = nel / 32
        let dl = fixed_array(0.00390625, 0.0078125, 0.015625, 0.03125)
        var kq, ks : array<uint8>
        kq |> reserve(nblk * 16)
        ks |> reserve(nblk * 2)
        kq |> resize(nblk * 16)
        ks |> resize(nblk * 2)
        var s = 12345u
        unsafe {
            var w = addr<uint?>(kq[0])
            for (i in range(nblk * 4)) {
                w[i] = lcg(s)
            }
            var d = addr<uint16?>(ks[0])
            for (i in range(nblk)) {
                d[i] = uint16(f32_to_f16(dl[(lcg(s) >> 13u) & 3u]))
            }
        }
        p.doff = 0ul
        p.soff = 0ul
        p.kq_bytes = uint64(long_length(kq))
        p.ks_bytes = uint64(long_length(ks))
        p.kq = upload(dev, kq)
        p.ks = upload(dev, ks)
    }
    let xn = h.mpad_max * p.kdim
    p.xf = metal_buffer_from(dev, uint64(xn) * 2ul, null)
    unsafe {
        var x = reinterpret<uint16?>(metal_buffer_contents(p.xf))
        var s = 777u
        for (i in range(xn)) {
            x[i] = uint16(f32_to_f16(float(int(lcg(s) >> 16u) - 32768) / (32768.0 * 16384.0)))
        }
    }
    p.ybytes = uint64(h.mpad_max) * uint64(p.ndim) * 4ul
    p.y = metal_buffer_from(dev, p.ybytes, null)
    p.gy = metal_buffer_from(dev, p.ybytes, null)
    p.hout = metal_buffer_from(dev, p.ybytes / 2ul, null)
    p.cnt = metal_buffer_from(dev, uint64(long_length(h.cnt)) * 4ul, unsafe(addr<void?>(h.cnt[0])))
    p.basep = metal_buffer_from(dev, uint64(long_length(h.basep)) * 4ul, unsafe(addr<void?>(h.basep[0])))
    p.cks <- copies_of(dev, p.ks, p.ks_bytes, np)
    p.ckq <- copies_of(dev, p.kq, p.kq_bytes, np)
    if (p.ks2 != null) {
        p.cks2 <- copies_of(dev, p.ks2, p.ks_bytes, np)
        p.ckq2 <- copies_of(dev, p.kq2, p.kq_bytes, np)
    }
    p.ukd = race_uniform_u32(dev, uint(p.kdim))
    p.und = race_uniform_u32(dev, uint(p.ndim))
    p.gu0 = race_uniform_u32(dev, 0u)
    p.gu1 = race_uniform_u32(dev, 1u)
    return <- p
}

//! one dispatch of a rem_k-shaped pipeline (the stamps share its bindings): planes (kq, ks), output y, gated store args
def enc_one(enc : MetalComputeEncoder?; pso : MetalComputePipeline?; p : Planes; l : int; gx : int; tgmem : int;
            ks, kq, y, gact : MetalBuffer?; gu : bool) {
    metal_set_pipeline(enc, pso)
    metal_set_buffer(enc, ks, p.doff, 0)
    metal_set_buffer(enc, ks, p.soff, 1)
    metal_set_buffer(enc, kq, 0ul, 2)
    metal_set_buffer(enc, p.xf, 0ul, 3)
    metal_set_buffer(enc, y, 0ul, 4)
    metal_set_buffer(enc, p.ukd, 0ul, 5)
    metal_set_buffer(enc, p.und, 0ul, 6)
    metal_set_buffer(enc, p.cnt, uint64(l * NE * 4), 7)
    metal_set_buffer(enc, p.basep, uint64(l * (NE + 1) * 4), 8)
    metal_set_buffer(enc, gact, 0ul, 9)
    metal_set_buffer(enc, gu ? p.hout : p.xf, 0ul, 10)
    metal_set_buffer(enc, gu ? p.gu1 : p.gu0, 0ul, 11)
    metal_set_threadgroup_memory_length(enc, uint64(tgmem), 0)
    metal_dispatch_threadgroups(enc, uint3(uint(gx), uint(p.ndim / 64), uint(NE)), uint3(128u, 1u, 1u))
}

def tgmem_of(a : Arm) : int => (a.kind == Kind.fused ? 2 * TWB_BYTES : (a.db ? 18432 : TWB_BYTES)) + (a.tbl ? TBL_BYTES : 0)

//! the arm's whole site at layer l: one dispatch (two on the pair arms, the up one after a barrier)
def enc_arm(enc : MetalComputeEncoder?; pso, pstamp : MetalComputePipeline?; a : Arm; p : Planes; h : Hist; l : int) {
    let gx = a.tallg > 0 ? a.tallg : (a.tall ? h.npos / 128 : (a.wide ? 1 : 4))
    let c = l % length(p.cks)
    let ks = p.cks[c]
    let kq = p.ckq[c]
    let ks2 = p.ks2 != null ? p.cks2[c] : null
    let kq2 = p.ks2 != null ? p.ckq2[c] : null
    if (a.kind == Kind.th128) {
        enc_one(enc, pso, p, l, h.npos / 128, TWB_BYTES, ks, kq, p.y, p.y, false)
    } elif (a.kind == Kind.pair) {
        let ps = empty(a.defs) ? pstamp : pso
        enc_one(enc, ps, p, l, gx, tgmem_of(a), ks, kq, p.gy, p.gy, false)
        metal_memory_barrier(enc)
        enc_one(enc, ps, p, l, gx, tgmem_of(a), ks2, kq2, p.y, p.gy, true)
    } elif (a.kind == Kind.fused) {
        enc_one(enc, pso, p, l, gx, tgmem_of(a), ks, kq, p.y, p.gy, true)
        metal_set_buffer(enc, ks2, p.doff, 12)
        metal_set_buffer(enc, ks2, p.soff, 13)
        metal_set_buffer(enc, kq2, 0ul, 14)
        metal_dispatch_threadgroups(enc, uint3(uint(gx), uint(p.ndim / 64), uint(NE)), uint3(128u, 1u, 1u))
    } else {
        enc_one(enc, pso, p, l, gx, tgmem_of(a), ks, kq, p.y, p.y, false)
    }
}

def poison(b : MetalBuffer?; bytes : uint64) {
    unsafe {
        var w = reinterpret<uint?>(metal_buffer_contents(b))
        for (i in range64(int64(bytes / 4ul))) {
            w[i] = 0x7FC00000u
        }
    }
}

//! the remainder rows' words of one f32 (or half, `halves`) plane at layer l, in expert order
def rem_words(b : MetalBuffer?; h : Hist; l, ndim : int; halves : bool; tall : bool = false) : array<uint> {
    var out : array<uint>
    var words = 0
    for (e in range(NE)) {
        let c = int(h.cnt[l * NE + e])
        words += (tall ? c / 128 * 128 : c - c / 128 * 128) * ndim
    }
    out |> reserve(words)
    unsafe {
        let w32 = reinterpret<uint?>(metal_buffer_contents(b))
        let w16 = reinterpret<uint16?>(metal_buffer_contents(b))
        for (e in range(NE)) {
            let c = int(h.cnt[l * NE + e])
            let b0 = int(h.basep[l * (NE + 1) + e])
            for (r in tall ? range(0, c / 128 * 128) : range(c / 128 * 128, c)) {
                let at = (b0 + r) * ndim
                for (n in range(ndim)) {
                    out |> push(halves ? uint(w16[at + n]) : w32[at + n])
                }
            }
        }
    }
    return <- out
}

struct Cmp {
    words : int
    differ : int
    nonfinite : int
    maxdiff : float
    maxmag : float
}

def cmp_words(got, want : array<uint>; halves : bool) : Cmp {
    var c = Cmp(words = length(want))
    for (g, w in got, want) {
        continue if (g == w)
        c.differ++
        let gf = halves ? float(unsafe(reinterpret<float16>(uint16(g)))) : uint_bits_to_float(g)
        let wf = halves ? float(unsafe(reinterpret<float16>(uint16(w)))) : uint_bits_to_float(w)
        if (!is_finite(gf)) {
            c.nonfinite++
        } else {
            c.maxdiff = max(c.maxdiff, abs(gf - wf))
            c.maxmag = max(c.maxmag, abs(wf))
        }
    }
    return c
}

def run_once(queue : MetalCommandQueue?; pso, pstamp : MetalComputePipeline?; a : Arm; p : Planes; h : Hist; l : int) {
    var err = ""
    var gms = 0.0lf
    let ok = with_compute_encoder_timed(queue, err, gms) $(enc) {
        enc_arm(enc, pso, pstamp, a, p, h, l)
    }
    if (!ok) {
        panic("{a.name}: GPU error {err}")
    }
}

[export]
def main : int {
    var tally_ = RaceTally()
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var hist_path = ""
        var site = "gate"
        var arm_list = ""
        var rounds = 7
        var np = 1
        var check_only = false
        var no_check = false
        for (w in get_command_line_arguments()) {
            if (starts_with(w, "hist=")) {
                hist_path = slice(w, 5)
            } elif (starts_with(w, "site=")) {
                site = slice(w, 5)
            } elif (starts_with(w, "arms=")) {
                arm_list = slice(w, 5)
            } elif (starts_with(w, "rounds=")) {
                rounds = to_int(slice(w, 7))
            } elif (starts_with(w, "np=")) {
                np = to_int(slice(w, 3))
            } elif (w == "nocheck") {
                no_check = true
            } elif (w == "check") {
                check_only = true
            }
        }
        var h <- read_hist(hist_path)
        var rem_rows = 0
        var rem_tiles = 0
        var rem_experts = 0
        for (c in h.cnt) {
            let r = int(c) % 128
            rem_rows += r
            rem_tiles += (r + 31) / 32
            rem_experts += r > 0 ? 1 : 0
        }
        print("== {hist_path}: {h.nl} layers, npos {h.npos}, site {site}; remainder {rem_rows} rows in {rem_tiles} tiles of {rem_experts} experts; padded panel up to {h.mpad_max} rows\n")
        var dev = metal_create_system_default_device()
        var queue = metal_new_command_queue(dev)
        let is_down = site == "down"
        let stamp_src = is_down ? MetalMoeMulMmIq4nl32THR_metal_moe_mulmm_b32_t_msl : MetalMoeMulMmIq2xsTHR_metal_moe_mulmm_iq2xs_t_msl
        let stamp_entry = is_down ? MetalMoeMulMmIq4nl32THR_metal_moe_mulmm_b32_t_msl_entry : MetalMoeMulMmIq2xsTHR_metal_moe_mulmm_iq2xs_t_msl_entry
        let fastmath = is_down ? MetalMoeMulMmIq4nl32THR_metal_moe_mulmm_b32_t_msl_fastmath : MetalMoeMulMmIq2xsTHR_metal_moe_mulmm_iq2xs_t_msl_fastmath
        let t128_src = is_down ? MetalMoeMulMmIq4nl32TH128_metal_moe_mulmm_b32_t_msl : MetalMoeMulMmIq2xsTH128_metal_moe_mulmm_iq2xs_t_msl
        let t128_entry = is_down ? MetalMoeMulMmIq4nl32TH128_metal_moe_mulmm_b32_t_msl_entry : MetalMoeMulMmIq2xsTH128_metal_moe_mulmm_iq2xs_t_msl_entry
        var err = ""
        var pstamp = pso_from_source(dev, stamp_src, stamp_entry, fastmath, err)
        var p128 = pso_from_source(dev, t128_src, t128_entry, fastmath, err)
        if (pstamp == null || p128 == null) {
            panic("the engine stamps did not build: {err}")
        }
        var tbl_text = ""
        if (!is_down) {
            let t0 = find(stamp_src, "constant uint tbl[1024] = \{")
            let t1 = find(stamp_src, "\};", t0)
            tbl_text = replace(slice(stamp_src, t0 + 27, t1), "\n", " ")
        }
        let src = fread("modules/dasLLAMA/harness/moe_rem_race.metal")
        let head = is_down ? "#define FMT 2\n" : "#define FMT 1\n#define IQ2XS_TABLE {tbl_text}\n"
        var all <- arms_of(site)
        var psos : array<MetalComputePipeline?>
        psos |> reserve(length(all))
        for (a in all) {
            var pso : MetalComputePipeline? = null
            if (empty(arm_list) || find_index(split(arm_list, ","), a.name) >= 0 || a.name == "stamp" || a.name == "pair_stamp") {
                if (a.kind == Kind.stamp || (a.kind == Kind.pair && empty(a.defs))) {
                    pso = pstamp
                } elif (a.kind == Kind.th128) {
                    pso = p128
                } else {
                    var e = ""
                    pso = pso_from_source(dev, head + a.defs + src, a.kind == Kind.fused ? "rem_fused" : "rem_k", fastmath, e)
                    if (pso == null) {
                        print("{a.name}: REFUSED: the pipeline did not build ({e})\n")
                        tally(tally_, -1)
                    }
                }
            }
            psos |> push(pso)
        }
        var p <- make_planes(dev, site, h, np)
        print("plane copies: {np} (layer l reads copy l % {np})\n")
        // exactness: every arm's remainder rows against the stamp's (the pair against the pair) on three layers
        let fused_site = site == "fused"
        for (l in CHECK_LAYERS) {
            continue if (l >= h.nl || no_check)
            poison(p.y, p.ybytes)
            poison(p.gy, p.ybytes)
            poison(p.hout, p.ybytes / 2ul)
            run_once(queue, psos[0], pstamp, all[0], p, h, l)
            var want_y <- rem_words(p.y, h, l, p.ndim, false)
            var want_g <- fused_site ? rem_words(p.gy, h, l, p.ndim, false) : default<array<uint>>
            var want_h <- fused_site ? rem_words(p.hout, h, l, p.ndim, true) : default<array<uint>>
            if (fused_site) {
                var hnf = 0
                var hmag = 0.0
                for (w in want_h) {
                    let v = float(unsafe(reinterpret<float16>(uint16(w))))
                    hnf += is_finite(v) ? 0 : 1
                    hmag = max(hmag, abs(v))
                }
                print("check layer {l}: the pair's hidden halves: {hnf} not finite, max {hmag}\n")
            }
            poison(p.y, p.ybytes)
            if (!fused_site) {
                run_once(queue, psos[1], pstamp, all[1], p, h, l)
            }
            var want_t <- rem_words(p.y, h, l, p.ndim, false, true)
            poison(p.y, p.ybytes)
            run_once(queue, psos[0], pstamp, all[0], p, h, l)
            var nf = 0
            var mag = 0.0
            var nz = 0
            for (w in want_y) {
                let v = uint_bits_to_float(w)
                nf += is_finite(v) ? 0 : 1
                mag = max(mag, abs(v))
                nz += v != 0.0 ? 1 : 0
            }
            print("check layer {l}: stamp {length(want_y)} remainder words, {nf} not finite, {nz} non-zero, max |y| {mag}\n")
            for (a, pso in all, psos) {
                continue if (pso == null || a.timing_only || a.name == "stamp" || a.name == "pair_stamp")
                poison(p.y, p.ybytes)
                poison(p.gy, p.ybytes)
                poison(p.hout, p.ybytes / 2ul)
                run_once(queue, pso, pstamp, a, p, h, l)
                var got_y <- rem_words(p.y, h, l, p.ndim, false, a.tall)
                let cy = cmp_words(got_y, a.tall ? want_t : want_y, false)
                var line = "  {a.name}: y {cy.differ}/{cy.words} words differ, nonfinite {cy.nonfinite}, max |diff| {cy.maxdiff} of {cy.maxmag}"
                var ok = cy.nonfinite == 0 && (a.exact ? cy.differ == 0 : cy.maxdiff <= 2e-3 * max(cy.maxmag, 1.0))
                if (fused_site) {
                    var got_g <- rem_words(p.gy, h, l, p.ndim, false)
                    var got_h <- rem_words(p.hout, h, l, p.ndim, true)
                    let cg = cmp_words(got_g, want_g, false)
                    let ch = cmp_words(got_h, want_h, true)
                    line += " | gate {cg.differ} differ max {cg.maxdiff} | hidden halves {ch.differ}/{ch.words} differ max {ch.maxdiff}"
                    ok = ok && cg.nonfinite == 0 && ch.nonfinite == 0 && (a.exact ? cg.differ == 0 && ch.differ == 0 : true)
                    delete got_g
                    delete got_h
                }
                print("{line} -> {ok ? "ok" : "BAD"}{a.exact ? " (bit-equal held)" : ""}\n")
                tally(tally_, ok ? 1 : -1)
                delete got_y
            }
            delete want_y
            delete want_t
            delete want_g
            delete want_h
        }
        if (!check_only) {
            var per : array<array<float>>
            per |> resize(length(all))
            for (round in range(rounds + 1)) {
                for (ai, a in count(), all) {
                    continue if (psos[ai] == null)
                    let m = chain_ms(queue, h.nl) $(enc; i) {
                        enc_arm(enc, psos[ai], pstamp, a, p, h, i)
                    }
                    if (m < 0.0lf) {
                        panic("{a.name}: a timed chain failed")
                    }
                    if (round > 0) {
                        per[ai] |> push(float(m))
                    }
                }
            }
            var base = 0.0
            print("\narm\twindow ms (median of {rounds}, {h.nl} layers)\tcv\tms a layer\tx stamp\n")
            for (ai, a in count(), all) {
                continue if (psos[ai] == null)
                let s = spread_of(per[ai])
                if (ai == 0) {
                    base = s.median
                }
                print("{a.name}\t{s.median:.3f}\t{s.cv:.2f}%{s.cv > 3.0 ? " VOID" : ""}\t{s.median / float(h.nl):.4f}\tx{s.median / base:.3f}\t[{s.best:.3f} .. {s.worst:.3f}]\n")
            }
        }
    } else {
        print("moe_rem_race: das_metal is not built on this platform\n")
    }
    return race_exit(tally_, "moe_rem_race")
}
