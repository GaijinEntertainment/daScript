options gen2
options stack = 524288
options persistent_heap
options _dasllama_internal = true

// The CUDA home's decode attention over each K/V mirror codec, with no model: one query row of --heads heads over
// --kv-heads K/V heads of --hs, attending --cells cells of a --ctx position mirror - an indexer layer's pick list
// (the kept blocks scattered over the context) or, under --dense, every position. A codec's stamp runs at each key
// split of --nsplit; the arms take turns a round, a round is --dispatches launches over a ring of --ring pick lists
// with two output planes alternated, and a figure is an arm's best round after --warmups dropped ones.
// Baseline and compare region: every arm's output row for list 0 against the CPU attention over the rows the CPU
// codec reads back (`attn_row_oracle`), within 2e-3 of the row's peak; an arm past the bar prints no figure.
// --wave-race runs the box's decode attention wave race (`cud_attn_wave_race`) alone and prints its picks.
//
//   DASLLAMA_GPU=1 DASLLAMA_CUDA=1 bin/daslang -jit modules/dasLLAMA/harness/cuda_attn_kv_lab.das -- [--ctx 131072] [--dense] [--nsplit 1,5,8,16]

require dasllama/dasllama_lint public
require dasllama/dasllama_common   // kv_store_row, kv_load_row: the mirrors are the CPU cache's bytes
require dasllama/dasllama_kv_dtype
require dasllama/dasllama_cuda_common
require dasllama/dasllama_cuda_classes
require dasllama/dasllama_gpu_kernels_discrete   // DaAttnArgs, TokMeta, da_attn_row_wgs
require dasllama/dasllama_gpu_math   // da_nsplit
require dasllama/dasllama_gpu_knee   // cud_attn_wave, cud_attn_wave_blk: the wave race's picks
require dasllama/dasllama_math   // reserve_resize
require daslib/clargs
require daslib/strings_boost
require daslib/strings_convert   // try_to_int: the split list is the user's
require ../tests/_kv_codec_oracles.das   // q8_query_roundtrip, nv4_query_roundtrip
require ../tests/_attn_oracle.das        // attn_row_oracle
require _cuda_time   // cuda_race_arms
require math

[CommandLineArgs]
struct Args {
    @clarg_doc = "Positions the mirror holds"
    ctx : int = 131072
    @clarg_doc = "Cells a row attends under a pick list: the kept blocks times the ratio"
    cells : int = 2048
    @clarg_doc = "Query heads"
    heads : int = 16
    @clarg_name = "kv-heads"
    @clarg_doc = "K/V heads"
    kv_heads : int = 2
    @clarg_doc = "Head size"
    hs : int = 256
    @clarg_doc = "Attend every position of the mirror: the stamps with no pick list"
    dense : bool
    @clarg_doc = "Key splits raced, a comma list; 0 names the driver's own count for the card"
    nsplit : string = "1,0,8,16"
    @clarg_doc = "Pick lists a round walks: an indexer layer's count, so a round's reads are a token's"
    ring : int = 10
    @clarg_doc = "Timed rounds"
    rounds : int = 10
    @clarg_doc = "Dropped rounds ahead of them"
    warmups : int = 2
    @clarg_doc = "Launches a round"
    dispatches : int = 20
    @clarg_name = "float-query"
    @clarg_doc = "Race nvfp4's float-query stamps, a model not trained under the cache, where the product stamps run otherwise"
    float_query : bool
    @clarg_name = "wave-race"
    @clarg_doc = "Run the box's decode attention wave race alone and print its picks (DAS_LOG_LEVEL=info shows every count)"
    wave_race : bool
    @clarg_short = "h"
    @clarg_doc = "Show this help and exit"
    help : bool
}

let private QSA_RATIO = 4
let private SLACK_BYTES = 256
let private ORACLE_BAR = 2.0e-3
let private CODECS = fixed_array(KVDtype.f16, KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4)

//! the positions list `l` attends, in walk order: every position under `dense`, else `cells / ratio` kept blocks ascending,
//! one in each equal stride of the context's blocks at an offset the list's own
def private list_cells(l, ctx, cells : int; dense : bool) : array<int> {
    return <- [for (p in range(ctx)); p] if (dense)
    let keep = cells / QSA_RATIO
    let stride = ctx / QSA_RATIO / keep
    var out : array<int>
    out |> reserve(cells)
    for (b in range(keep)) {
        let blk = b * stride + int(hash32(uint(l * 4099 + b)) % uint(stride))
        for (c in range(QSA_RATIO)) {
            out |> push(blk * QSA_RATIO + c)
        }
    }
    return <- out
}

//! one codec's mirror side: the attended rows of every list stored by the CPU codec at their positions, and list 0's rows as
//! the CPU codec reads them back, in walk order
struct MirrorSide {
    dev : uint64
    deq : array<float>
}

def private build_side(kv : KVDtype; lists : array<array<int>>; ctx, kvd : int; seed : uint; amp : float; var s : void?) : MirrorSide {
    let row_bytes = kv_row_bytes(kv, int64(kvd))
    var bytes : array<uint8>
    bytes |> reserve_resize(int64(ctx) * row_bytes + int64(SLACK_BYTES))
    var row : array<float>
    row |> resize(kvd)
    var side : MirrorSide
    side.deq |> resize(length(lists[0]) * kvd)
    for (cells, l in lists, count()) {
        for (p, at in cells, count()) {
            for (e in range(kvd)) {
                row[e] = hashed(seed + uint(p) * uint(kvd) + uint(e), amp)
            }
            unsafe {
                kv_store_row(addr(bytes[0]), kv, int64(kvd), int64(p), 0l, int64(kvd), addr<float const?>(row[0]))
                if (l == 0) {
                    kv_load_row(addr<uint8 const?>(bytes[0]), kv, int64(kvd), int64(p), 0l, int64(kvd), addr(side.deq[at * kvd]))
                }
            }
        }
    }
    side.dev = buf_upload(bytes, s)
    delete bytes
    delete row
    return <- side
}

//! list `l`'s pick list as the stamps read it: the entry count, then the kept blocks
def private list_words(cells : array<int>; lw : int) : array<uint> {
    var words : array<uint>
    words |> resize(lw)
    words[0] = uint(length(cells) / QSA_RATIO)
    for (b in range(length(cells) / QSA_RATIO)) {
        words[1 + b] = uint(cells[b * QSA_RATIO] / QSA_RATIO)
    }
    return <- words
}

//! what every arm shares: the row's shape, its query, token block and pick lists on the device, and two output planes
struct Fixture {
    hs, kvd, qd, kv_mul, ncells, lw : int
    scale : float
    lists : array<array<int>>
    q, q_q8, q_nv4 : array<float>   //! the query, and as the q8_0 / tq4 and the nvfp4 stamps score it
    dq, dtok, daq : uint64
    ys : uint64[2]
    dlists : array<uint64>
}

def private build_fixture(a : Args; var s : void?) : Fixture {
    let qd = a.heads * a.hs
    let lw = (a.cells / QSA_RATIO + 2 + 15) / 16 * 16
    var lists <- [for (l in range(a.dense ? 1 : a.ring)); list_cells(l, a.ctx, a.cells, a.dense)]
    var q <- [for (i in range(qd)); hashed(uint(i) + 0x5000001u, 0.5)]
    var q_q8 <- q8_query_roundtrip(q)
    var q_nv4 <- nv4_query_roundtrip(q, a.hs, true)
    var toks : array<TokMeta>
    toks |> resize(1)
    toks[0].pos = uint(a.ctx - 1)
    toks[0].cnt = uint(a.ctx)
    var dlists : array<uint64>
    dlists |> reserve(length(lists))
    for (cells in lists) {
        var words <- a.dense ? [for (_w in range(16)); 0u] : list_words(cells, lw)   // a dense stamp binds no list
        dlists |> push(buf_upload(words, s))
        delete words
    }
    let ncells = length(lists[0])
    let dq = buf_upload(q, s)
    let dtok = buf_upload(toks, s)
    delete toks
    return <- Fixture(hs = a.hs, kvd = a.kv_heads * a.hs, qd = qd, kv_mul = a.heads / a.kv_heads, ncells = ncells, lw = lw,
        scale = 1.0 / sqrt(float(a.hs)), lists <- lists, q <- q, q_q8 <- q_q8, q_nv4 <- q_nv4, dq = dq, dtok = dtok, daq = buf_fill(qd, 0.0, s),
        ys = fixed_array(buf_fill(qd, 0.0, s), buf_fill(qd, 0.0, s)), dlists <- dlists)
}

struct Arm {
    float_query : bool   //! nvfp4: the float-query stamp
    kv : KVDtype
    codec_slot : int
    nsplit : int
    wgs : int64
    pa : DaAttnArgs
    part : uint64
    ok : bool
    note : string
}

def private launch(arm : Arm; dense : bool; var s : void?; fx : Fixture; kmir, vmir, y, qlst : uint64) {
    let bufs = fixed_array(fx.dq, kmir, vmir, y, fx.dtok, arm.part, fx.daq, fx.daq)
    let qbufs = fixed_array(fx.dq, kmir, vmir, y, fx.dtok, arm.part, fx.daq, fx.daq, qlst)
    var pa = arm.pa
    if (arm.kv == KVDtype.f16) {
        if (dense) {
            enc_da_attn_f16_cls(s, bufs, pa, arm.wgs)
        } else {
            enc_da_attn_f16_qsa_cls(s, qbufs, pa, arm.wgs)
        }
    } elif (arm.kv == KVDtype.q8_0) {
        if (dense) {
            enc_da_attn_q8_cls(s, bufs, pa, arm.wgs)
        } else {
            enc_da_attn_q8_qsa_cls(s, qbufs, pa, arm.wgs)
        }
    } elif (arm.kv == KVDtype.tq4) {
        if (dense) {
            enc_da_attn_tq4_cls(s, bufs, pa, arm.wgs)
        } else {
            enc_da_attn_tq4_qsa_cls(s, qbufs, pa, arm.wgs)
        }
    } elif (arm.float_query) {
        if (dense) {
            enc_da_attn_nv4_cls(s, bufs, pa, arm.wgs)
        } else {
            enc_da_attn_nv4_qsa_cls(s, qbufs, pa, arm.wgs)
        }
    } elif (dense) {
        enc_da_attn_nv4m_cls(s, bufs, pa, arm.wgs)
    } else {
        enc_da_attn_nv4m_qsa_cls(s, qbufs, pa, arm.wgs)
    }
}

def private stamps_ready(dense : bool) : bool {
    return (ensure_da_attn_f16_cls() && ensure_da_attn_q8_cls() && ensure_da_attn_tq4_cls() && ensure_da_attn_nv4_cls()
        && ensure_da_attn_nv4m_cls()) if (dense)
    return (ensure_da_attn_f16_qsa_cls() && ensure_da_attn_q8_qsa_cls() && ensure_da_attn_tq4_qsa_cls() && ensure_da_attn_nv4_qsa_cls()
        && ensure_da_attn_nv4m_qsa_cls())
}

//! the widest difference of `got` from `want` and `want`'s peak
def private row_gap(got, want : array<float>) : tuple<worst : float; peak : float> {
    var worst = 0.0
    var peak = 0.0
    for (x, y in got, want) {
        worst = max(worst, abs(x - y))
        peak = max(peak, abs(y))
    }
    return (worst = worst, peak = peak)
}

//! `--nsplit`'s counts, 0 the driver's own for the card; empty where a word is no count
def private split_counts(text : string; heads : int) : array<int> {
    var splits, none : array<int>
    let words <- split(text, ",")
    splits |> reserve(length(words))
    for (w in words) {
        let n = try_to_int(w)
        if (n |> is_err) {
            print("error: --nsplit takes a comma list of counts, got '{w}'\n")
            delete splits
            return <- none
        }
        let asked = n |> unwrap
        splits |> push(asked == 0 ? int(da_nsplit(int64(heads), int64(g_cud.sm_count))) : asked)
    }
    return <- splits
}

//! one codec's arms, a split each: its mirror planes on the device (pushed onto `kdev` / `vdev`), and each arm's first launch
//! checked against the CPU attention over the rows the CPU codec reads back
def private codec_arms(a : Args; fx : Fixture; kv : KVDtype; codec_slot : int; splits : array<int>; var s : void?;
                       var kdev, vdev : array<uint64>; var arms : array<Arm>) {
    var ks <- build_side(kv, fx.lists, a.ctx, fx.kvd, 0x1000003u, 0.5, s)
    var vs <- build_side(kv, fx.lists, a.ctx, fx.kvd, 0x2000003u, 0.4, s)
    kdev |> push(ks.dev)
    vdev |> push(vs.dev)
    var want : array<float>
    want |> resize(fx.qd)
    for (hh in range(a.heads)) {
        attn_row_oracle(kv == KVDtype.f16 || (kv == KVDtype.nvfp4 && a.float_query) ? fx.q : (kv == KVDtype.nvfp4 ? fx.q_nv4 : fx.q_q8), hh * fx.hs, ks.deq, 0, vs.deq, 0, fx.kvd, hh, fx.hs, fx.kv_mul, fx.ncells, fx.scale, want, hh * fx.hs)
    }
    arms |> reserve(length(arms) + length(splits))
    for (nsplit in splits) {
        let rowwg = da_attn_row_wgs(int64(a.heads), int64(fx.kv_mul), int64(nsplit))
        let cntoff = a.heads * nsplit * (fx.hs + 2)
        var arm = Arm(float_query = a.float_query, kv = kv, codec_slot = codec_slot, nsplit = nsplit, wgs = rowwg, part = buf_fill(cntoff + 64, 0.0, s))
        arm.pa = DaAttnArgs(kvd = uint(fx.kvd), hs = uint(fx.hs), kv_mul = uint(fx.kv_mul), kbase = 0u, vbase = 0u, scale = fx.scale,
            qstride = uint(fx.hs), gated = 0u, window = 0u, cap = 0.0, nsplit = uint(nsplit), rqk = DA_RQ_NONE, sinkoff = 0u,
            rowwg = uint(rowwg), qrow = uint(fx.qd), cntoff = uint(cntoff), ring = 0u, qsa_ratio = uint(QSA_RATIO), qsa_lw = uint(fx.lw))
        launch(arm, a.dense, s, fx, ks.dev, vs.dev, fx.ys[0], fx.dlists[0])
        cud_sync()
        var got <- buf_download(fx.ys[0], fx.qd, type<float>)
        let gap = row_gap(got, want)
        arm.ok = gap.worst <= ORACLE_BAR * gap.peak
        arm.note = "widest {gap.worst} of a peak {gap.peak}"
        delete got
        arms |> push(arm)
    }
    delete want
    delete ks
    delete vs
}

//! the report lines, one an arm; the arms that printed a figure
def private report(a : Args; fx : Fixture; arms : array<Arm>; best : array<tuple<wall : double; event : double>>) : int {
    let unsplit_wgs = da_attn_row_wgs(int64(a.heads), int64(fx.kv_mul), 1l)
    let shape = "{a.dense ? "dense" : "picks"} ctx {a.ctx} cells {fx.ncells} heads {a.heads}/{a.kv_heads} hs {fx.hs} ring {length(fx.lists)}"
    print("ATTN {shape}: {a.rounds} rounds after {a.warmups} warm-ups, {a.dispatches} launches a round, the unsplit row {unsplit_wgs} workgroups, {g_cud.sm_count} SMs\n")
    var measured = 0
    for (arm, t in arms, best) {
        if (!arm.ok) {
            print("ATTN {arm.kv} nsplit {arm.nsplit}: MISS against the CPU oracle ({arm.note}) - no figure\n")
            continue
        }
        print("ATTN {arm.kv} nsplit {arm.nsplit} ({arm.wgs} workgroups): wall {t.wall:8.2f} us event {t.event:8.2f} us a launch, bounded vs the CPU oracle ({arm.note})\n")
        measured++
    }
    return measured
}

def private race(a : Args) : int {
    var s = g_cud.stream
    let splits <- split_counts(a.nsplit, a.heads)
    return 2 if (empty(splits))
    let fx <- build_fixture(a, s)
    var kdev, vdev : array<uint64>
    var arms : array<Arm>
    kdev |> reserve(length(CODECS))
    vdev |> reserve(length(CODECS))
    for (kv, codec_slot in CODECS, count()) {
        codec_arms(a, fx, kv, codec_slot, splits, s, kdev, vdev, arms)
    }
    let nlists = length(fx.lists)
    let best <- cuda_race_arms(a.rounds, a.warmups, a.dispatches, length(arms)) $(ai, i) {
        let c = arms[ai].codec_slot
        launch(arms[ai], a.dense, s, fx, kdev[c], vdev[c], fx.ys[i & 1], fx.dlists[i % nlists])
    }
    let measured = report(a, fx, arms, best)
    if (measured == 0) {
        print("no arm measured\n")
    }
    return measured == 0 ? 1 : 0
}

[export, cold_path]
def main : int {
    var parsed <- parse_args(type<Args>)
    if (parsed |> is_err) {
        print("error: {parsed |> unwrap_err}\n")
        return 2
    }
    let a <- parsed |> move_unwrap
    if (a.help) {
        print_help(get_command_info(type<Args>), "cuda_attn_kv_lab")
        return 0
    }
    if (!cud_init() || !stamps_ready(a.dense)) {
        print("no CUDA device, or a decode attention stamp refused\n")
        return 1
    }
    if (a.wave_race) {
        cud_attn_wave_race()
        print("WAVE float mirrors {cud_attn_wave()} workgroups, block codecs {cud_attn_wave_blk()} workgroups, {g_cud.sm_count} SMs\n")
        cud_fa_masked_race()
        print("MMQ the Q8_0 leaf's split grid: cud_mmq_split_tgs = {cud_mmq_split_race()}\n")
        print("MASKED the wide tile's form over an nvfp4 mirror: cud_fa_masked_fp4 = {cud_fa_masked_fp4()} ({CUD_FA_MASKED_F16} the f16 stamp, {CUD_FA_MASKED_PRODUCT} the product)\n")
        return 0
    }
    return race(a)
}
