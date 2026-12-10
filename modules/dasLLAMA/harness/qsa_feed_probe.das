options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true

// The indexer's forced-feed probe: one token stream fed to ONE home a process - the CPU chain on a flat session, or the
// Metal home on the model's image - its logits at every position written to a file, and two such files compared across
// the indexer's dense rows (`ARCHITECTURE_ENGINE.md#qsa`). A model past half the box loads one home at a time, so the
// sides are two runs. `--prompt N` feeds the first N tokens as one window (0: none), the rest a token a step. A row's
// record is its argmax and its logits at `SAMPLE` token ids spread over the vocabulary.
//
//   daslang -jit modules/dasLLAMA/harness/qsa_feed_probe.das -- <gguf> --side cpu|metal --out <file> [--prompt N] [--steps N]
//       [--greedy] [--census] [--quiet-ms N]
//   daslang -jit modules/dasLLAMA/harness/qsa_feed_probe.das -- <gguf> --cmp <cpu file>,<metal file>
//   daslang -jit modules/dasLLAMA/harness/qsa_feed_probe.das -- <gguf> --side planes --prompt N --steps S
//   daslang -jit modules/dasLLAMA/harness/qsa_feed_probe.das -- <gguf> --side gen --lengths 2100,4200 --steps 200
//       [--forms plain,nextn,dflash2 --head <mtp gguf> --drafter <folder>] [--streams 2,4] [--qsa-arms on,off]
//
// The gen side walks greedy on the Metal home, one load a process: every --forms walk behind every --lengths prompt - plain
// steps, the NextN head's rounds, the block drafter's rounds - and with --streams the plain walk of each count of streams in
// batched steps, the streams' prompts the lengths in turn; each under every --qsa-arms arm. A walk's ids are compared
// with the plain one-stream walk of its prompt and arm: the first id they part at and the plain walk's top-two logit gap
// there. After a walk every stream's indexer planes are checked: the device's raw and pooled keys against the host's, the
// host's pooled keys against a pooling of its own raw keys.
//
// The metal side's "ms a step" is a decode's only under --greedy: the engine chains the next step off its own pick, and a
// step fed another id discards the chained one and runs again. --census prints the timed steps' kernels by dispatches a
// step; --quiet-ms N sleeps ahead of the first timed step, so a GPU recording's last burst of activity is the timed steps.

require dasllama/dasllama_transformer
require dasllama/dasllama_load
require dasllama/dasllama_image   // load_model_metal_memory - the Metal image minted into memory
require dasllama/dasllama_math
require dasllama/dasllama_common
require dasllama/dasllama_tokenizer
require ?das_metal dasllama/dasllama_metal_decode
require ?das_metal dasllama/dasllama_metal_common   // mirror_qsa_planes, g_arena: the stream's device planes
require ?das_metal dasllama/dasllama_metal_prefill   // the masked flash's knee, the pick trace
require ?das_metal metal/das_metal_boost   // metal_buffer_contents: the arena's bytes
require dasllama/dasllama_convert   // nolint:STYLE030,LINT019 - cvt_f16_to_f32, inside the Apple half alone
require dasllama/dasllama_batch   // create_batch_workspace_, eval_batch_: the batched walk
require dasllama/dasllama_dflash   // attach_dflash_drafter: the dflash2 walk
require dasllama/dasllama_gguf   // set_mtp_head_path: the nextn walk's head
require dasllama/dasllama_qsa   // nolint:STYLE030,LINT019 - qsa_pool_halves: the host's pooled keys pooled again, inside the Apple half alone
require dasllama/dasllama_gpu_tier   // gpu_kv_fixed_room_: the gen side's stated context
require ?das_metal dasllama/dasllama_metal_dflash   // nolint:STYLE030,LINT019 - the drafter's device pass registers at init
require daslib/jobque_boost
require daslib/clargs
require daslib/cmp   // cmp_by: the census rows, most dispatched first
require daslib/fio
require daslib/strings_boost   // split: the compare's two files
require math

[CommandLineArgs]
struct Args {
    @clarg_positional
    @clarg_doc = "GGUF path"
    model : string

    @clarg_doc = "The home this run feeds: cpu | metal, or planes: the Metal home's pooled keys against the host's"
    side : string

    @clarg_doc = "The file this run's rows are written to"
    out : string

    @clarg_doc = "Two rows files to compare, comma-separated, in place of a run"
    cmp : string

    @clarg_doc = "The KV codec: f16 | f32"
    kv : KVDtype = KVDtype.f16

    @clarg_name = "no-qsa"
    @clarg_doc = "The Metal side with its indexer off: every key attended"
    no_qsa : bool

    @clarg_name = "score-stamp"
    @clarg_doc = "The Metal home's indexer scores on the stamp, off the matrix-unit form: the A/B control"
    score_stamp : bool

    @clarg_name = "router-gemv"
    @clarg_doc = "The Metal home's hyper-connection window keeps its router sites' GEMVs, off the tiles: the A/B control"
    router_gemv : bool

    @clarg_name = "proj-gemv"
    @clarg_doc = "The Metal home's hyper-connection window keeps the indexer projection's per-segment GEMV, off the half tile: the A/B control"
    proj_gemv : bool

    @clarg_name = "qsa-gather"
    @clarg_doc = "The Metal home's window keeps the gather over the pick lists for every indexer row past the dense line, off the masked flash: the A/B control"
    qsa_gather : bool

    @clarg_name = "mask-knee"
    @clarg_doc = "The keys a row up to which the Metal window's indexer rows take the masked flash (-1: the engine's knee)"
    mask_knee : int = -1

    @clarg_name = "pick-trace"
    @clarg_doc = "The metal side records the first window's pick lists at the first, middle and last indexer layer and reports the picked blocks' ages and the share of a 32-row tile's 16-key steps no row of it picks, at depths 4K, 8K, 16K and 32K"
    pick_trace : bool

    @clarg_doc = "The metal side prints every kernel the timed steps dispatched with its dispatches a step, most first"
    census : bool

    @clarg_doc = "The steps feed each row's own argmax, not the fixed stream: the timing a greedy decode's, whose chained next step a forced id would discard"
    greedy : bool

    @clarg_name = "quiet-ms"
    @clarg_doc = "Milliseconds the run sleeps ahead of its first timed step: a GPU recording's timed steps are then the activity after its last silence"
    quiet_ms : int = 0

    @clarg_doc = "Tokens fed as one window ahead of the steps (0: none)"
    prompt : int = 0

    @clarg_doc = "Tokens fed as a second window after the first, over its cached context (0: none)"
    prompt2 : int = 0

    @clarg_doc = "Tokens fed a step at a time after the windows; the gen side's generated ids a walk"
    steps : int = 64

    @clarg_doc = "The gen side's walks, comma-separated: plain, nextn (the NextN head drafts, --head), dflash2 (the block drafter, --drafter)"
    forms : string = "plain"

    @clarg_doc = "The gen side's prompt lengths in tokens, comma-separated (default: --prompt)"
    lengths : string

    @clarg_doc = "The gen side's batched walks, comma-separated stream counts: plain greedy over that many streams a batched step, their prompts --lengths in turn"
    streams : string

    @clarg_name = "qsa-arms"
    @clarg_doc = "The gen side's indexer arms, comma-separated: on, off (every key attended)"
    qsa_arms : string = "on"

    @clarg_doc = "The NextN head GGUF the gen side pins ahead of its load"
    head : string

    @clarg_doc = "The block drafter (its GGUF or checkpoint folder) the dflash2 walk attaches"
    drafter : string

    @clarg_doc = "Drafts a speculative round (0: the engine's depth)"
    depth : int = 0

    @clarg_doc = "The gen side's batched walks step on the plain walk's ids, not their own: every row's logits comparable to the plain walk's"
    feed : bool

    @clarg_name = "kv-fixed"
    @clarg_doc = "The gen side's stated context in positions: every stream's slice made once at it, none rebuilt as it grows (0: slices double as they grow)"
    kv_fixed : int = 0

    @clarg_short = "?"
    @clarg_name = "show-help"
    @clarg_doc = "Show this help and exit"
    help : bool
}

let SAMPLE = 2048l   //! the token ids a row's record holds logits of

let STEPS_WARM = 10l   //! the steps a timing leaves out: the first steps compile the step's schedules

let TEXT = "{get_das_root()}/modules/dasLLAMA/benchmarks/data/python_context.txt"   //! the fed stream: the bench corpus, text a model reads as text

//! the first `n` tokens of the fed text, the same on both sides
def fed_tokens(tr : Model; n : int64) : array<int64> {
    var ids <- encode(tr.tok, fread(TEXT), true, false)
    if (long_length(ids) < n) {
        panic("qsa_feed_probe: {TEXT} holds {length(ids)} tokens, the run feeds {n}")
    }
    ids |> resize(n)
    return <- ids
}

//! a row's record appended to `rows`: its position, its argmax, then `SAMPLE` logits
def put_row(var rows : array<float>; pos : int64; lg : array<float>; vocab : int64) {
    var top = 0l
    for (v in range64(vocab)) {
        if (lg[v] > lg[top]) {
            top = v
        }
    }
    rows |> reserve(long_length(rows) + SAMPLE + 2l)
    rows |> push(float(pos))
    rows |> push(float(top))
    let stride = max(vocab / SAMPLE, 1l)
    for (i in range64(SAMPLE)) {
        rows |> push(lg[min(i * stride, vocab - 1l)])
    }
}

//! the A/B controls the flags ask, each over its knob's setting (DASLLAMA_METAL_QSA_SCORE_MT, DASLLAMA_METAL_HC_ROUTER_TILE,
//! DASLLAMA_METAL_QSA_PROJ_TILE, DASLLAMA_METAL_QSA_MASK), and the masked flash's knee
def private metal_controls(cfg : Args) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (cfg.score_stamp) {
            set_metal_qsa_score_mt(false)
        }
        if (cfg.router_gemv) {
            set_metal_hc_router_tile(false)
        }
        if (cfg.proj_gemv) {
            set_metal_qsa_proj_tile(false)
        }
        if (cfg.qsa_gather) {
            set_metal_qsa_mask(false)
        }
        if (cfg.mask_knee >= 0) {
            set_metal_prefill_qsa_mask_knee(int64(cfg.mask_knee))
        }
    }
}

let TRACE_DEPTHS = fixed_array(4096l, 8192l, 16384l, 32768l)   //! the depths the pick trace reports: the 256 rows ending at each
let TRACE_ROWS = 256l

//! the first, middle and last indexer layer
def trace_layers(c : Config) : array<int64> {
    var inscope idx <- [for (l in range64(c.n_layers)); l; where layer_is_qsa(c, l)]
    return <- empty(idx) ? array<int64>() : [idx[0], idx[length(idx) / 2], idx[length(idx) - 1]]
}

//! a traced layer's picks over some rows: the kept blocks by the quarter of the row's seen blocks each falls in (oldest
//! first), the rows whose list is malformed, and the flash's 16-key steps and those a tile skip would pass
struct TraceStats {
    quart : int64[4]
    bad : int
    steps : int64
    skip : int64
}

//! the rows of traced layer `li` past the dense line whose mask (`bits`, `mw` words a row) holds other blocks than its list
//! (`words`, `lw` words a row), and the first such row
def trace_masks_differ(words, bits : array<uint>; li, rows, lw, mw, ratio, dense : int64) : tuple<n : int; first : int64> {
    var differ = 0
    var first = -1l
    for (r in range64(dense, rows)) {
        let base = (li * rows + r) * lw
        let mb = (li * rows + r) * mw
        let seen = (r + 1l) / ratio
        var inscope want : array<bool>
        want |> resize(mw * 32l)
        for (i in range64(min(int64(words[base]), lw - 1l))) {
            let b = int64(words[base + 1l + i])
            if (b < seen) {
                want[b] = true
            }
        }
        var same = true
        for (b in range64(mw * 32l)) {
            same = same && (((bits[mb + b / 32l] >> uint(b % 32l)) & 1u) != 0u) == want[b]
        }
        if (!same) {
            differ++
            first = first < 0l ? r : first
        }
    }
    return (n = differ, first = first)
}

//! the 32-row tile from row `t0` of traced layer `li` into `st`: its rows' picks by age and their lists' shape, and the
//! flash's steps under the tile's first row's seen cells that no row of the tile keeps
def trace_tile(words : array<uint>; li, rows, lw, ratio, keep, t0 : int64; var st : TraceStats) {
    let tgl = t0 + 31l
    let below = (t0 + 1l) / ratio * ratio
    var inscope kept : array<bool>
    kept |> resize((tgl + 1l) / ratio + 1l)
    for (r in range64(t0, t0 + 32l)) {
        let base = (li * rows + r) * lw
        let seen = (r + 1l) / ratio
        let cnt = int64(words[base])
        var ok = cnt >= min(seen, keep) && cnt <= min(seen, keep) + 1l
        var prev = -1l
        for (i in range64(min(cnt, lw - 1l))) {
            let b = int64(words[base + 1l + i])
            ok = ok && b > prev && b <= seen
            prev = b
            continue if (b >= seen || b < 0l)
            kept[b] = true
            st.quart[min(b * 4l / seen, 3l)]++
        }
        st.bad += ok ? 0 : 1
    }
    var nb = 0l
    while (nb <= tgl) {
        st.steps++
        if (nb + 16l <= below && nb + 15l <= tgl) {
            var any = false
            for (b in range64(nb / ratio, (nb + 16l) / ratio)) {
                any = any || kept[b]
            }
            st.skip += any ? 0l : 1l
        }
        nb += 16l
    }
}

//! The traced window's picks: each traced layer's masks against its lists past the dense line, then at each layer and depth
//! the kept blocks by age and the share of the flash's 16-key steps under a tile's first row's seen cells that no row of the
//! tile keeps - what a tile skip would pass
def report_pick_trace(c : Config) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var inscope tr <- metal_qsa_pick_trace()
        if (empty(tr.layers)) {
            print("PICKS: no window traced\n")
            return
        }
        let ratio = c.indexer_ratio
        for (layer, li in tr.layers, count()) {
            let d = trace_masks_differ(tr.words, tr.bits, int64(li), tr.rows, tr.lw, tr.mw, ratio, qsa_dense_rows(c))
            print("PICKS layer {layer}: masks against lists over {tr.rows - qsa_dense_rows(c)} rows past the dense line: {d.n} rows differ, the first at row {d.first}\n")
        }
        print("PICKS layer\tdepth\trows\tq1 (old) %\tq2 %\tq3 %\tq4 (recent) %\tsteps skippable %\tbad rows\n")
        for (layer, li in tr.layers, count()) {
            for (d in TRACE_DEPTHS) {
                continue if (d > tr.rows)
                var st : TraceStats
                for (tile in range64(TRACE_ROWS / 32l)) {
                    trace_tile(tr.words, int64(li), tr.rows, tr.lw, ratio, c.indexer_top_k / ratio, d - TRACE_ROWS + tile * 32l, st)
                }
                let pct = 100.0lf / max(double(st.quart[0] + st.quart[1] + st.quart[2] + st.quart[3]), 1.0lf)
                print("PICKS {layer}\t{d}\t{TRACE_ROWS}\t{double(st.quart[0]) * pct:.1f}\t{double(st.quart[1]) * pct:.1f}\t{double(st.quart[2]) * pct:.1f}\t{double(st.quart[3]) * pct:.1f}\t{double(st.skip) * 100.0lf / double(max(st.steps, 1l)):.1f}\t{st.bad}\n")
            }
        }
    }
}

//! the pick trace's seat armed ahead of a window (`on`) or its report after it, where `--pick-trace` asks on the metal side
def pick_trace_window(cfg : Args; c : Config; on : bool) {
    return if (cfg.side != "metal" || !cfg.pick_trace)
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (on) {
            set_metal_qsa_pick_trace(trace_layers(c))
        } else {
            report_pick_trace(c)
            var inscope none : array<int64>
            set_metal_qsa_pick_trace(none)
        }
    }
}

//! the steps past the windows: `nsteps` ids fed one a step - the stream's, or under `--greedy` each row's own pick - their rows
//! recorded, and the steps past the first `STEPS_WARM` timed and, on the metal side under `--census`, counted by kernel
def feed_steps(cfg : Args; tr : Model; var s : Session; ids : array<int64>; np, nsteps : int64; metal : bool; var rows : array<float>) {
    let vocab = tr.config.vocab_size
    var step_usec = 0l
    for (st in range64(nsteps)) {
        var inscope one <- [cfg.greedy && (np > 0l || st > 0l) ? top_two(s.logits, vocab).top : ids[np + st]]
        static_if (typeinfo builtin_module_exists(das_metal)) {
            if (metal && st == STEPS_WARM) {
                metal_kernel_coverage_reset()
            }
        }
        if (st == STEPS_WARM && cfg.quiet_ms > 0) {
            sleep(uint(cfg.quiet_ms))
        }
        let t0 = ref_time_ticks()
        eval_(tr, s, one)
        if (st >= STEPS_WARM) {
            step_usec += int64(get_time_usec(t0))
        }
        put_row(rows, np + st, s.logits, vocab)
    }
    return if (nsteps <= STEPS_WARM)
    let timed = nsteps - STEPS_WARM
    print("PROBE steps: {timed} steps past the first {STEPS_WARM}, {double(step_usec) / 1000.0lf / double(timed)} ms a step\n")
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (metal && cfg.census) {
            print_step_census(timed)
        }
    }
}

def run_side(cfg : Args) : int {
    let np1 = int64(cfg.prompt)
    let np2 = int64(cfg.prompt2)
    let np = np1 + np2
    let nsteps = int64(cfg.steps)
    let metal = cfg.side == "metal"
    pin_kernel_backend("portable")   //! the CPU chain steps on the backend the Metal mode pins
    if (metal) {
        set_metal_mode(MetalMode.required)
        static_if (typeinfo builtin_module_exists(das_metal)) {
            set_metal_qsa(!cfg.no_qsa)
            metal_controls(cfg)
        }
    }
    var tr <- metal ? load_model_metal_memory(cfg.model) : load_model_(cfg.model, QuantMode.q8)
    let c = tr.config
    tr.config.seq_len = min(c.seq_len, np + nsteps + 64l)
    let vocab = c.vocab_size
    let dense = c.indexer_ratio > 0l ? qsa_dense_rows(c) : c.seq_len
    print("PROBE {cfg.side} {base_name(cfg.model)}: {c.n_layers} layers, indexer top {c.indexer_top_k} in blocks of {c.indexer_ratio}, dense under {dense} positions; window {np}, steps {nsteps}, kv {cfg.kv}\n")
    var ids <- fed_tokens(tr, np + nsteps)
    var rows : array<float>
    rows |> reserve((nsteps + 2l) * (SAMPLE + 2l))
    rows |> push(-1.0)   //! the header row: the dense line where a record holds its argmax
    rows |> push(float(dense))
    for (_ in range64(SAMPLE)) {
        rows |> push(0.0)
    }
    with_dasllama_jobque_() {
        var s = make_run_state(tr.config, cfg.kv, cfg.kv)
        if (np1 > 0l) {
            pick_trace_window(cfg, c, true)
            var inscope win <- [for (i in range64(np1)); ids[i]]
            let t0 = ref_time_ticks()
            eval_(tr, s, win)
            print("PROBE window: {np1} tokens in {double(get_time_usec(t0)) / 1000.0lf} ms\n")
            put_row(rows, np1 - 1l, s.logits, vocab)
            pick_trace_window(cfg, c, false)
        }
        if (np2 > 0l) {
            var inscope win2 <- [for (i in range64(np1, np)); ids[i]]
            let t0 = ref_time_ticks()
            eval_(tr, s, win2)
            print("PROBE window: {np2} tokens behind {np1} in {double(get_time_usec(t0)) / 1000.0lf} ms\n")
            put_row(rows, np - 1l, s.logits, vocab)
        }
        feed_steps(cfg, tr, s, ids, np, nsteps, metal, rows)
        static_if (typeinfo builtin_module_exists(das_metal)) {
            if (metal) {
                print("PROBE score: {metal_qsa_score_mt_served()} score dispatches on the matrix-unit form\n")
                print("PROBE proj: {metal_qsa_proj_tile_served()} window projections on the half tile\n")
                print("PROBE mask: {metal_qsa_mask_served()} window segments on the masked flash\n")
                print("PROBE remwide: {metal_moe_rem_wide_served()} routed remainder dispatches on the wide stamp\n")
            }
        }
        delete s
    }
    var ok = false
    fopen(cfg.out, "wb") $(f) {
        if (f != null) {
            ok = fwrite(f, rows) == length(rows) * 4
        }
    }
    print("PROBE {cfg.side}: {long_length(rows) / (SAMPLE + 2l)} rows {ok ? "written to" : "NOT written to"} {cfg.out}\n")
    delete rows
    delete ids
    delete tr
    return ok ? 0 : 1
}

//! The Metal home's pooled keys against the host's: a window and steps on the Metal home, then every block's pooled key in the
//! stream's device plane - pooled by the key kernel, window rows and step rows - beside the session's own, which the host
//! pools off the raw keys the home wrote back. They part by a half step where the kernel's wiring is right: the gain row,
//! the rope table, the positions, the slot's place.
def run_planes(cfg : Args) : int {
    let np = int64(cfg.prompt)
    let nsteps = int64(cfg.steps)
    pin_kernel_backend("portable")
    set_metal_mode(MetalMode.required)
    static_if (typeinfo builtin_module_exists(das_metal)) {
        metal_controls(cfg)
    }
    var tr <- load_model_metal_memory(cfg.model)
    let c = tr.config
    tr.config.seq_len = min(c.seq_len, np + nsteps + 64l)
    var ids <- fed_tokens(tr, np + nsteps)
    var worst = 0.0
    var bad = 0l
    var checked = 0l
    with_dasllama_jobque_() {
        var s = make_run_state(tr.config, cfg.kv, cfg.kv)
        if (np > 0l) {
            var inscope win <- [for (i in range64(np)); ids[i]]
            eval_(tr, s, win)
        }
        for (st in range64(nsteps)) {
            var inscope one <- [ids[np + st]]
            eval_(tr, s, one)
        }
        static_if (typeinfo builtin_module_exists(das_metal)) {
            let mq = mirror_qsa_planes(s.uid)
            let hs = c.indexer_head_size
            let slots = qsa_slot_count(c)
            let blocks = (np + nsteps) / c.indexer_ratio
            print("PROBE planes: the slice holds the indexer's planes {mq.on}, {slots} slots, {blocks} blocks pooled, a slot of {mq.cap} positions\n")
            if (mq.on) {
                unsafe {
                    let pool = reinterpret<uint16?>(reinterpret<uint8?>(metal_buffer_contents(g_arena)) + mq.qpool)
                    var dev : array<float>
                    dev |> resize(hs)
                    for (slot in range64(slots)) {
                        for (b in range64(blocks)) {
                            cvt_f16_to_f32(addr(dev[0]), pool + (slot * (mq.cap / c.indexer_ratio) + b) * hs, hs)
                            for (i in range64(hs)) {
                                let host = s.qsa_pool[(slot * s.qsa_blocks + b) * hs + i]
                                let d = abs(dev[i] - host)
                                worst = max(worst, d)
                                bad += d > 2.0e-3 * max(abs(host), 1.0) ? 1l : 0l
                                checked++
                            }
                        }
                    }
                    delete dev
                }
            }
        }
        delete s
    }
    print("PROBE planes: {checked} pooled elements, largest difference {worst}, {bad} past two half steps\n")
    delete ids
    delete tr
    return bad == 0l && checked > 0l ? 0 : 1
}

//! a walk's generated ids and, a step walk's, each id's row's top-two logit gap, its top logit and its logit of the plain
//! walk's id at that row; a speculative walk's drafts
struct GenWalk {
    ids : array<int64>
    gaps : array<float>
    tops : array<float>
    alts : array<float>
    drafted : int64
    accepted : int64
}

//! a row's argmax - the lowest index at its top, the samplers' rule - and the gap of its top two logits
def top_two(lg : array<float>; vocab : int64) : tuple<top : int64; gap : float> {
    var top = 0l
    for (v in range64(1l, vocab)) {
        if (lg[v] > lg[top]) {
            top = v
        }
    }
    var second = -1.0e30
    for (v in range64(vocab)) {
        if (v != top) {
            second = max(second, lg[v])
        }
    }
    return (top = top, gap = lg[top] - second)
}

//! a step walk's row `st` recorded off its logits `lg`, `ref` the plain walk of the same prompt (none: empty); its id returned
def record_row(var w : GenWalk; lg : array<float>; vocab, st : int64; ref : GenWalk) : int64 {
    let tg = top_two(lg, vocab)
    w.ids |> push(tg.top)
    w.gaps |> push(tg.gap)
    w.tops |> push(lg[tg.top])
    w.alts |> push(st < long_length(ref.ids) ? lg[ref.ids[st]] : lg[tg.top])
    return tg.top
}

//! the plain greedy walk: `prompt` as a window, then `steps` ids a step at a time
def walk_plain(tr : Model; var s : Session; prompt : array<int64>; steps : int64) : GenWalk {
    var w : GenWalk
    w.ids |> reserve(steps)
    w.gaps |> reserve(steps)
    let none : GenWalk
    eval_(tr, s, prompt)
    for (st in range64(steps)) {
        let top = record_row(w, s.logits, tr.config.vocab_size, st, none)
        if (st + 1l < steps) {
            var inscope one <- [top]
            eval_(tr, s, one)
        }
    }
    return <- w
}

//! every kernel dispatched since the census reset with its dispatches a step over `timed` steps, most first
def print_step_census(timed : int64) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var inscope rows <- metal_kernel_coverage_served()
        sort(rows) <| cmp_by(-_.n, _.name)
        for (r in rows) {
            print("PROBE census: {double(r.n) / double(timed)} a step {r.name}\n")
        }
    }
}

//! the speculative greedy walk: the prompt prefilled with the head's warm, then a round (`mtp_spec_round`) after every id -
//! the NextN head's, or the attached block drafter's - its accepted drafts the next ids
def walk_spec(tr : Model; var s : Session; prompt : array<int64>; steps : int64) : GenWalk {
    var w : GenWalk
    let np = long_length(prompt)
    let spec_was = get_mtp_spec()
    set_mtp_spec(true)
    forward_prefill(tr, s, prompt, np, 0l)
    s.n_past = np
    var tok = top_two(s.logits, tr.config.vocab_size).top
    while (long_length(w.ids) < steps) {
        w.ids |> push(tok)
        break if (long_length(w.ids) >= steps)
        let d0 = s.mtp_drafted
        let a = mtp_spec_round(tr, s, tok)
        w.drafted += s.mtp_drafted - d0
        w.accepted += a
        for (j in range64(a)) {
            break if (long_length(w.ids) >= steps)
            w.ids |> push(s.mtp_vbatch[j + 1l])
        }
        break if (long_length(w.ids) >= steps)
        tok = top_two(s.logits, tr.config.vocab_size).top
    }
    set_mtp_spec(spec_was)
    return <- w
}

//! the plain greedy walk of `pool`'s streams in batched steps: each stream's prompt a window of its own, then `steps` ids a
//! stream, a batched step over every stream a step
def walk_batch(tr : Model; var pool : array<Session>; prompts : array<array<int64>>; steps : int64; refs : array<GenWalk>; feed : bool) : array<GenWalk> {
    let n = length(pool)
    var walks : array<GenWalk>
    walks |> resize(n)
    for (w in walks) {
        w.ids |> reserve(steps)
        w.gaps |> reserve(steps)
    }
    for (i in range(n)) {
        eval_(tr, pool[i], prompts[i])
    }
    var ws <- create_batch_workspace_(tr)
    var rows <- [for (i in range(n)); unsafe(addr(pool[i]))]
    var toks : array<int64>
    toks |> resize(n)
    for (st in range64(steps)) {
        for (i in range(n)) {
            toks[i] = record_row(walks[i], pool[i].logits, tr.config.vocab_size, st, refs[i])
            if (feed && st < long_length(refs[i].ids)) {
                toks[i] = refs[i].ids[st]
            }
        }
        if (st + 1l < steps) {
            eval_batch_(tr, ws, rows, toks)
            static_if (typeinfo builtin_module_exists(das_metal)) {
                metal_decode_flush()
            }
        }
    }
    rows |> clear()   //! borrowed pointers
    delete toks
    delete ws
    return <- walks
}

//! a walk against the plain one-stream walk of its prompt and arm: the ids they share from the first, and where they part the
//! plain walk's top-two gap there
def walk_cmp(tag : string; w, plain : GenWalk; fed : bool = false) {
    ids_say(tag, w)
    let n = min(length(w.ids), length(plain.ids))
    var same = 0
    while (same < n && w.ids[same] == plain.ids[same]) {
        same++
    }
    let acc = w.drafted > 0l ? ", drafts accepted {w.accepted} of {w.drafted} ({fmt(":.1f", double(w.accepted) * 100.0lf / double(w.drafted))}%)" : ""
    var drift = ""
    if (!empty(w.tops)) {   //! a step walk: its rows' logits against the plain walk's over the ids they share, and at the parting row
        var worst = 0.0
        var at = -1
        var big = 0
        let rows = fed ? n : same   //! a fed walk's rows all share the plain walk's history
        for (i in range(rows)) {
            big += abs(w.tops[i] - plain.tops[i]) > 0.5 ? 1 : 0
            let d = abs(w.tops[i] - plain.tops[i])
            if (d > worst) {
                worst = d
                at = i
            }
        }
        drift = "; the rows' top logit {fmt(":.4f", worst)} apart at most over the shared ids (at id {at}), {big} rows past 0.5"
        if (same < n) {
            drift += ", at the parting row its own top {fmt(":.4f", w.tops[same])} over its logit of the plain id {fmt(":.4f", w.alts[same])} (plain: {fmt(":.4f", plain.tops[same])} top)"
        }
    }
    if (same == n) {
        print("GEN {tag}: {length(w.ids)} ids{acc}; equal to the plain walk for all {n}{drift}\n")
    } else {
        print("GEN {tag}: {length(w.ids)} ids{acc}; parts from the plain walk at id {same}: plain {plain.ids[same]} vs {w.ids[same]}, the plain row's top-two gap {plain.gaps[same]}{drift}\n")
    }
}

//! a walk's ids on one line, for a compare across runs
def ids_say(tag : string; w : GenWalk) {
    let line = build_string() $(var wr) {
        wr |> write("IDS {tag}:")
        for (i in w.ids) {
            wr |> write(" {i}")
        }
    }
    print("{line}\n")
}

def one_line(text : string) : string => replace(replace(text, "\n", "\\n"), "\r", "")

//! `s`'s indexer planes after a walk: the device's raw keys of its positions against the host's bit for bit, its pooled keys
//! against the host's within two half steps, and the host's pooled keys against a pooling of the host's raw keys
def planes_check(tag : string; tr : Model; s : Session) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        metal_decode_flush()
        let c = tr.config
        let mq = mirror_qsa_planes(s.uid)
        if (!mq.on) {
            print("PLANES {tag}: the slice holds no indexer planes\n")
            return
        }
        let hs = c.indexer_head_size
        let ratio = c.indexer_ratio
        let npos = s.n_past
        let blocks = npos / ratio
        var held = npos
        for (h in s.qsa_rows) {
            held = min(held, h)
        }
        var raw_bad = 0l
        var raw_first = -1l
        var pool_bad = 0l
        var pool_first = -1l
        var repool_bad = 0l
        var checked = 0l
        var worst = 0.0
        var dev : array<float>
        dev |> resize(max(hs, ratio * hs))
        var halves : array<uint16>
        halves |> resize(ratio * hs)
        var pooled : array<uint16>
        pooled |> resize(hs)
        var mine : array<float>
        mine |> resize(hs)
        unsafe {
            let ab = reinterpret<uint8?>(metal_buffer_contents(g_arena))
            let raw = reinterpret<uint16?>(ab + mq.qoff)
            let pool = reinterpret<uint16?>(ab + mq.qpool)
            for (l in range64(c.n_layers)) {
                let slot = s.qsa_slot[l]
                continue if (slot < 0l)
                for (p in range64(npos)) {
                    cvt_f16_to_f32(addr(dev[0]), raw + (slot * mq.cap + p) * hs, hs)
                    for (i in range64(hs)) {
                        if (dev[i] != s.qsa_raw[(slot * s.qsa_seq + p) * hs + i]) {
                            raw_bad++
                            raw_first = raw_first < 0l ? p : raw_first
                        }
                    }
                }
                for (b in range64(blocks)) {
                    cvt_f16_to_f32(addr(dev[0]), pool + (slot * (mq.cap / ratio) + b) * hs, hs)
                    cvt_f32_to_f16(addr(halves[0]), addr<float const?>(s.qsa_raw[(slot * s.qsa_seq + b * ratio) * hs]), ratio * hs)
                    qsa_pool_halves(tr, l, b, addr<uint16 const?>(halves[0]), addr(pooled[0]))
                    cvt_f16_to_f32(addr(mine[0]), addr<uint16 const?>(pooled[0]), hs)
                    for (i in range64(hs)) {
                        let host = s.qsa_pool[(slot * s.qsa_blocks + b) * hs + i]
                        let d = abs(dev[i] - host)
                        worst = max(worst, d)
                        if (d > 2.0e-3 * max(abs(host), 1.0)) {
                            pool_bad++
                            pool_first = pool_first < 0l ? b : pool_first
                        }
                        repool_bad += mine[i] != host ? 1l : 0l
                        checked++
                    }
                }
            }
        }
        print("PLANES {tag}: {npos} positions, the host's rows held to {held}; raw keys {raw_bad} elements differ (first at position {raw_first}); pooled keys {checked} elements, largest difference {worst}, {pool_bad} past two half steps (first at block {pool_first}); the host's pooled keys against its raw keys pooled again: {repool_bad} differ\n")
        delete dev
        delete halves
        delete pooled
        delete mine
    }
}

//! the indexer's census since `c0`, a line a kind of step
def census_say(c0 : array<int64>) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var inscope now <- census_now()
        for (kind, k in CENSUS_KINDS, count()) {
            let i = k * 4
            continue if (now[i] == c0[i])
            print("CENSUS {kind}: {now[i] - c0[i]} steps with the planes, {now[i + 1] - c0[i + 1]} wrote their keys, {now[i + 2] - c0[i + 2]} past the dense rows, {now[i + 3] - c0[i + 3]} attended over their picks\n")
        }
    }
}

let CENSUS_KINDS = fixed_array("single", "verify", "groups", "batch")   //! the census's kinds of step (`MetalQsaStep`), in its order

//! the indexer's census as it stands, four counts a kind of step
def census_now() : array<int64> {
    var v : array<int64>
    static_if (typeinfo builtin_module_exists(das_metal)) {
        for (k in range(4)) {
            let e = metal_qsa_census(k)
            v |> push_from([e.steps, e.keyed, e.past, e.picked])
        }
    }
    return <- v
}

//! a comma list of ints
def ints_of(text : string; dflt : int) : array<int64> {
    var inscope parts <- split(text, ",")
    var v <- [for (p in parts); to_int64(p, false)]
    if (empty(text)) {
        v |> clear()
        v |> push(int64(dflt))
    }
    return <- v
}

def run_gen(cfg : Args) : int {   // nolint:STYLE038 - the walks' arms, forms and lengths share the one load's locals
    var inscope lengths <- ints_of(cfg.lengths, cfg.prompt)
    var inscope forms <- split(cfg.forms, ",")
    var inscope arms <- split(cfg.qsa_arms, ",")
    let steps = int64(cfg.steps)
    var deepest = 0l
    for (n in lengths) {
        deepest = max(deepest, n)
    }
    pin_kernel_backend("portable")
    set_metal_mode(MetalMode.required)
    if (!empty(cfg.head)) {
        set_mtp_head_path(cfg.head)
    }
    if (cfg.depth > 0) {
        set_mtp_depth(int64(cfg.depth))
    }
    static_if (typeinfo builtin_module_exists(das_metal)) {
        metal_controls(cfg)
    }
    var tr <- load_model_metal_memory(cfg.model)
    let c = tr.config
    tr.config.seq_len = min(c.seq_len, deepest + steps + 64l)
    if (cfg.kv_fixed > 0) {
        gpu_kv_fixed_room_(4l, min(int64(cfg.kv_fixed), tr.config.seq_len))
    }
    print("PROBE gen {base_name(cfg.model)}: {c.n_layers} layers, {c.n_layer_nextn} NextN layers, indexer top {c.indexer_top_k} in blocks of {c.indexer_ratio}, dense under {qsa_dense_rows(c)} positions; prompts {cfg.lengths}, {steps} ids a walk\n")
    var inscope ids <- fed_tokens(tr, deepest)
    var inscope prompts <- [for (n in lengths); [for (i in range64(n)); ids[i]]]
    var bad = 0
    with_dasllama_jobque_() {
        for (arm in arms) {
            static_if (typeinfo builtin_module_exists(das_metal)) {
                set_metal_qsa(arm == "on")
            }
            var plain : table<int64; GenWalk>
            for (form in forms) {
                if (form == "dflash2") {
                    let why = attach_dflash_drafter(tr, cfg.drafter)
                    if (!empty(why)) {
                        print("GEN dflash2: the drafter is refused - {why}\n")
                        bad++
                        continue
                    }
                }
                for (n, prompt in lengths, prompts) {
                    let tag = "form={form} qsa={arm} len={n}"
                    var inscope c0 <- census_now()
                    var regrows0 = 0l
                    static_if (typeinfo builtin_module_exists(das_metal)) {
                        regrows0 = metal_mirror_regrows()
                    }
                    var s = make_run_state(tr.config, cfg.kv, cfg.kv)
                    var w <- form == "plain" ? walk_plain(tr, s, prompt, steps) : walk_spec(tr, s, prompt, steps)
                    if (form == "plain") {
                        print("GEN {tag}: {length(w.ids)} ids, the smallest top-two gap {fmt(":.5f", min_gap(w.gaps))}\n")
                        ids_say(tag, w)
                    } elif (key_exists(plain, n)) {
                        walk_cmp(tag, w, plain[n])
                    }
                    print("TEXT {tag}: {one_line(decode(tr.tok, w.ids))}\n")
                    planes_check(tag, tr, s)
                    census_say(c0)
                    static_if (typeinfo builtin_module_exists(das_metal)) {
                        print("REGROW {tag}: {metal_mirror_regrows() - regrows0} slices rebuilt from the host\n")
                    }
                    delete s
                    if (form == "plain") {
                        plain[n] <- w
                    } else {
                        delete w
                    }
                }
                if (form == "dflash2") {
                    detach_dflash_drafter()
                }
            }
            var inscope counts <- empty(cfg.streams) ? array<int64>() : ints_of(cfg.streams, 0)
            for (ns in counts) {
                var inscope c0 <- census_now()
                var pool : array<Session>
                var inscope sp : array<array<int64>>
                for (i in range64(ns)) {
                    pool |> emplace(make_run_state(tr.config, cfg.kv, cfg.kv))
                    sp |> push_clone(prompts[i % long_length(prompts)])
                }
                var inscope refs <- [for (i in range64(ns)); clone_to_move(plain?[lengths[i % long_length(lengths)]] ?? GenWalk())]
                var inscope walks <- walk_batch(tr, pool, sp, steps, refs, cfg.feed)
                for (i in range64(ns)) {
                    let n = lengths[i % long_length(lengths)]
                    let tag = "form=batch{ns} qsa={arm} len={n} stream={i}"
                    if (key_exists(plain, n)) {
                        walk_cmp(tag, walks[i], plain[n], cfg.feed)
                    }
                    if (i < 2l) {
                        print("TEXT {tag}: {one_line(decode(tr.tok, walks[i].ids))}\n")
                    }
                    planes_check(tag, tr, pool[i])
                }
                census_say(c0)
                delete pool
            }
            delete plain
        }
    }
    static_if (typeinfo builtin_module_exists(das_metal)) {
        print("PROBE score: {metal_qsa_score_mt_served()} score dispatches on the matrix-unit form\n")
        print("PROBE proj: {metal_qsa_proj_tile_served()} window projections on the half tile\n")
    }
    delete tr
    return bad
}

def min_gap(gaps : array<float>) : float {
    var m = 1.0e30
    for (g in gaps) {
        m = min(m, g)
    }
    return m
}

def read_rows(path : string) : array<float> {
    var rows : array<float>
    fopen(path, "rb") $(f) {
        if (f != null) {
            let bytes = int64(fstat(f).size)
            rows |> resize(bytes / 4l)
            fread(f, rows)
        }
    }
    return <- rows
}

def run_cmp(cfg : Args) : int {
    var names <- split(cfg.cmp, ",")
    if (length(names) != 2) {
        print("error: --cmp takes two files, comma-separated\n")
        return 1
    }
    var a <- read_rows(names[0])
    var b <- read_rows(names[1])
    let w = SAMPLE + 2l
    let n = min(long_length(a), long_length(b)) / w
    if (n == 0l || long_length(a) != long_length(b)) {
        print("error: the files hold {long_length(a) / w} and {long_length(b) / w} rows\n")
        return 1
    }
    let dense = int64(a[1])   //! the header row: the dense line
    var worst_dense = 0.0
    var worst_picked = 0.0
    var worst_abs = 0.0
    var flips_dense = 0
    var flips_picked = 0
    var rows_dense = 0
    var rows_picked = 0
    for (r in range64(n)) {
        continue if (r == 0l)
        let pos = int64(a[r * w])
        var maxd = 0.0
        var top = 0.0
        for (i in range64(SAMPLE)) {
            let x = a[r * w + 2l + i]
            let y = b[r * w + 2l + i]
            maxd = max(maxd, abs(x - y))
            top = max(top, max(abs(x), abs(y)))
        }
        let rel = top > 0.0 ? maxd / top : 0.0
        worst_abs = max(worst_abs, maxd)
        let same = a[r * w + 1l] == b[r * w + 1l]
        if (pos < dense) {
            worst_dense = max(worst_dense, rel)
            flips_dense += same ? 0 : 1
            rows_dense++
        } else {
            worst_picked = max(worst_picked, rel)
            flips_picked += same ? 0 : 1
            rows_picked++
        }
        if (r % 128l == 1l || pos == dense - 1l || pos == dense || r == n - 1l) {
            print("PROBE position {pos}{pos < dense ? "" : " (picked)"}: {rel} of the top {top} (largest difference {maxd}){same ? "" : "  <-- ARGMAX"}\n")
        }
    }
    print("PROBE under the dense line: {rows_dense} rows, worst {worst_dense}, {flips_dense} argmax flips; past it: {rows_picked} rows, worst {worst_picked}, {flips_picked} argmax flips\n")
    delete a
    delete b
    delete names
    return 0
}

[export, cold_path]
def main() : int {
    allow_cpu_prefill()
    var r <- parse_args(type<Args>)
    if (r |> is_err) {
        print("error: {r |> unwrap_err}\n\n")
        print_help(get_command_info(type<Args>), "qsa_feed_probe")
        return 1
    }
    let cfg <- r |> move_unwrap
    let side_ok = cfg.side == "planes" || cfg.side == "gen" || (!empty(cfg.out) && (cfg.side == "cpu" || cfg.side == "metal"))
    if (cfg.help || (empty(cfg.cmp) && (empty(cfg.model) || !side_ok))) {
        print_help(get_command_info(type<Args>), "qsa_feed_probe")
        return cfg.help ? 0 : 1
    }
    return !empty(cfg.cmp) ? run_cmp(cfg) : cfg.side == "planes" ? run_planes(cfg) : cfg.side == "gen" ? run_gen(cfg) : run_side(cfg)
}
