options gen2
options stack = 524288   // every dasLLAMA program root takes this budget
options _function_length = 0        // per-kernel gates: fixture + builder dispatch + oracle compare, one flat run each
options _cyclomatic_complexity = 0  // same — the arm ladders follow the kernel's own binding/variant axes
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require dasllama/dasllama_math
require dasllama/dasllama_tower     // layernorm + the shipped gelu flavors + the gemma4v pieces — the tower oracles
require dasllama/dasllama_rope      // build_rope_tabs_rows — the rope2d gate's tables
require dasllama/dasllama_qwen3v   // q3v_reorder_src - the stem assemble gate's merge walk
require _kernel_oracles   // pos_add_2d_ref
require _sel_oracle   // select_rows_oracle, sel_words: the selection landing's CPU reading, the Vulkan cell's own
require dasllama/dasllama_sampling   // sample_: the draw gate's oracle, the host sampler over the same row, rng and params
require daslib/random   // random_seed: the LCG state the draw gate pokes
require dasllama/dasllama_gpu_tier   // the SEL_* landing layout the selection gate reads its planes by
require ?das_metal dasllama/dasllama_metal_kernels  // the decode elementwise/misc kernel set (Apple builds)
require ?das_metal dasllama/dasllama_metal_common   // the pipeline globals the generated builders read
require dasllama/dasllama_common   // bump_weights_epoch: the region and ring-slack drops; the layout shell's Model
require dasllama/dasllama_arch_qwen4exp   // ngram_gather: the device gather's reference
require ?das_metal dasllama/dasllama_kqformat   // kq_fmt_of_id - the token-table gather gates name their format
require dasllama/dasllama_convert    // dequant_b32_plane_block - the per-32 gather gate's rows; dequant_kq_plane_sb - the drafter's codebook rows
require ?das_metal dasllama/dasllama_metal_prefill  // metal_moe_kq_twin_pick + its knee knob - the K-quant MoE twins' pick cell
require dasllama/dasllama_dflash   // DflashDrafter, dflash_top_k_row, dflash_walk: the device selector's host twins
require _dflash_oracle   // the selector cells' fixture and oracles, the discrete homes' walk cell's own
require ?das_metal dasllama/dasllama_metal_classes_dflash   // the drafter's stamps
require ?das_metal metal/das_metal_boost  // device/pipeline/buffer plumbing + the leak gate
require ?das_metal _metal_kernel_common   // the MetalCell record, check_buf, the device shell
require ?das_metal _rows8_probe   // rows8_probe_ok: the eight-row mixer cell's layout skip
require _attn_oracle
require _compares   // Bar: the cells' bars
require dasllama/dasllama_env   // nolint:STYLE030,LINT019 - set_pf_window_rows_pin, PF_WINDOW_MIN, inside the das_metal half
require ?das_metal _mtl_toy               // the [metal_dispatch] multi-kernel fixture
require ?das_metal dasllama/dasllama_metal_lens   // the requires= tripwire observer: captured, set, restored
require daslib/f16_cvt              // f32_to_f16 — packing the synthetic scale planes
require daslib/math_bits            // uint_bits_to_float — a quiet-NaN bit pattern
require _gguf_writer                // half_bits — packing the per-32 tables' F16 and BF16 scale halves
require math
require strings
require daslib/strings_boost
require dasllama/dasllama_gpu_math   // nolint:STYLE030,LINT019 - the row stamps' activation codes, inside the device arms

// The decode-side elementwise/misc corpus vs direct CPU oracles on synthetic data: copy_row,
// argmax (the CPU sampler's exact lowest-index tie-break, exercised with deliberate exact
// ties), the q8 and every K-quant format's token-table gathers (pow2 scales -> bit-exact), the fused add+rms family (simd_sum
// reassociates -> the shared 1e-4 bar), per-head QK-norm in both its in-place and V-fusion
// binding shapes, geglu, and the logit suppress/softcap pins. Outputs sit in sentinel-padded
// buffers compared WHOLE, so a write outside the target span is a red. Without das_metal in the
// build, or with no Metal device, every check skips; a Metal-4 tensor stamp's cell also skips
// without the Metal-4 tensor toolchain, and the eight-row mixer cell where the rows8 layout probe
// finds the matrix unit's cooperative layout another generation's (the engine keeps the form off); a far cell skips by name
// where the device makes no buffer of its planes' length or cannot hold them all.

let private EPS = 1.0e-5
let private PAD_SENTINEL = -1000.0   //! the fill of an output's pad slots: the compare holds it unmoved
let private BAR_BITS = Bar(exact = true, poison_scaled = true)   //! bit-exact; the poisoned last element moves 0.5 of its magnitude floored at 1, so no magnitude absorbs it
let private BAR_TIGHT = Bar(rel = 1e-4, poison_scaled = true)   //! the shared 1e-4 bar: simd_sum reassociation and the device transcendentals

def private copy_row_gate(t : T?; var dev, queue; n : int; far : bool = false) {
    let tag = "copy_row n={n}{far ? " far" : ""}"
    return if (far && !far_room(t, dev, tag, [FAR_BIND_ROOM]))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_copy_row)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope src : array<float>
        src |> resize(n)
        for (i in range(n)) {
            src[i] = 0.13 * float(i % 51) - 3.1
        }
        var inscope want : array<float>
        want |> resize(n + 16)
        for (i in range(n + 16)) {
            want[i] = i < n ? src[i] : PAD_SENTINEL   // the guard must leave the pad untouched
        }
        let bs = mc |> in_(src)
        let bd = mc |> row_out(n + 16, PAD_SENTINEL, bind_at(far))
        let bn = mc |> in_plain([uint(n)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bs], 0ul, mc.buf[bd], bind_at(far), mc.buf[bn], int64(n))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[mc |> row_seen(bd, bind_at(far))], want, BAR_BITS, FLAT_SHAPE)
        row_low_untouched(t, mc, tag, [bd], (n + 16) * 4, 1, bind_at(far))
    }
}

//! the byte copy at offsets off the 4-byte grid on both sides: `n` bytes land, the bytes around them stay the fill, and the
//! source read one byte early (the control) misses
def private copy_bytes_gate(t : T?; var dev, queue; n, soff, doff : int) {
    let tag = "copy_bytes n={n} soff={soff} doff={doff}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_copy_bytes)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let words = (max(soff, doff) + n + 16 + 3) / 4
        var inscope src : array<uint>
        src |> resize(words)
        for (i in range(words)) {
            src[i] = (uint(i) * 2654435761u + 0x9e3779b9u) & 0x7F7F7F7Fu   //! no source byte holds the top bit every fill byte does
        }
        let fill = 0xA5A5A5A5u
        var inscope want : array<uint>
        want |> resize(words)
        var inscope early : array<uint>
        early |> resize(words)
        for (i in range(words)) {
            want[i] = fill
            early[i] = fill
        }
        unsafe {
            var sb = addr<uint8?>(src[0])
            var wb = addr<uint8?>(want[0])
            var eb = addr<uint8?>(early[0])
            for (i in range(n)) {
                wb[doff + i] = sb[soff + i]
                eb[doff + i] = sb[soff + i - 1]
            }
        }
        let bs = mc |> in_plain(src)
        let bd = mc |> out_words(words, fill)
        let bn = mc |> in_plain([uint(n)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bs], uint64(soff), mc.buf[bd], uint64(doff), mc.buf[bn], int64(n))
            }
        }
        return if (!ran)
        var inscope got : array<uint>
        got |> resize(words)
        unsafe {
            memcpy(addr(got[0]), metal_buffer_contents(mc.buf[bd]), words * 4)
        }
        let bad = mismatch_exact(got, want)
        let off_early = mismatch_exact(got, early)
        t |> equal(bad, 0, "{tag}: the bytes landed where asked and the bytes around them kept the fill ({bad} words off, the first at {first_mismatch(got, want)})")
        t |> success(off_early > 0, "{tag}: control - the source read one byte early is another run ({off_early} words off)")
    }
}

//! the selection kernel over `rows` rows of `y` under `words`: every row's landing unpacked as the host reads it
def private cls_select_run(t : T?; var dev, queue; y : array<float>; words : array<uint>; vocab, rows : int; tag : string) : array<SelRow> {
    var out : array<SelRow>
    let cap = int(SEL_CAP)
    let hdrw = int(SEL_HDR)
    let recw = int(SEL_RECENT)
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_cls_select)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let py = mc |> in_(y)
        let ps = mc |> in_plain(words)
        let ph = mc |> out_words(hdrw * rows, 0xFFFFFFFFu)
        let pi = mc |> out_words(cap * rows, 0xFFFFFFFFu)
        let pv = mc |> out_(cap * rows)
        let pr = mc |> out_(recw * rows)
        var ka = GkClsSelArgs(vocab = uint(vocab))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[py], mc.buf[ps], mc.buf[ph], mc.buf[pi], mc.buf[pv], mc.buf[pr], ka, int64(rows))
            }
        }
        return if (!ran)
        var inscope hdr <- mc |> plane_as(ph, type<uint>, hdrw * rows)
        var inscope ids <- mc |> plane_as(pi, type<uint>, cap * rows)
        var inscope vals <- mc |> plane_as(pv, type<float>, cap * rows)
        var inscope rec <- mc |> plane_as(pr, type<float>, recw * rows)
        out <- sel_unpack( // nolint:PERF030 - fresh; cell runs once
            hdr, ids, vals, rec, words, int64(rows))
    }
    return <- out
}

//! the selection gate: the shared six-row fixture at `vocab` (`sel_fixture`) through the Metal stamp against the CPU oracle, every
//! landing compared by the shared gate (`sel_gate_compare`, the Vulkan cell's reading)
def private cls_select_gate(t : T?; var dev, queue; vocab : int) {
    let tag = "cls_select vocab={vocab}"
    var inscope f <- sel_fixture(int64(vocab))
    var inscope got <- cls_select_run(t, dev, queue, f.y, f.words, vocab, int(f.rows), tag)
    return if (long_length(got) != f.rows)
    var inscope want <- select_rows_oracle(f.y, f.temps, f.recent, int64(vocab), f.rows, SEL_K, SEL_CAP)
    sel_gate_compare(t, tag, got, want, int64(vocab))
}

//! the count of `a`'s elements in [`lo`, `hi`) that left the sentinel (`sentinel`, or NaN), logged with the first such index
//! under `what`
def private sentinel_scan(what : string; a : array<auto(TT)>; lo, hi : int; sentinel : TT) : int {
    var moved = 0
    var first = -1
    for (i in range(lo, hi)) {
        if (!(a[i] == sentinel || (sentinel != sentinel && a[i] != a[i]))) {
            moved++
            first = first < 0 ? i : first
        }
    }
    to_log(LOG_INFO, "{what}: {moved} of {hi - lo} slots left the sentinel, the first at {first}\n")
    return moved
}

//! `n` written elements of plane `p` read back, and the count of the 8 past them that left the sentinel (`sentinel`, or NaN),
//! the scan logged under `what`
def private df_plane_and_past(mc : MetalCell; what : string; p, n : int; sentinel : auto(TT)) : tuple<run : array<TT -const>; moved : int> {
    var inscope whole <- mc |> plane_as(p, sentinel, n + 8)
    let moved = sentinel_scan("{what}: past the run", whole, n, n + 8, sentinel)
    return (run <- [for (i in range(n)); whole[i]], moved = moved)
}

//! the two-stage top-k over `rows` rows of `vocab` at `k`, `DF_TOPK_SPAN` logits a slice: the slice stamp's lists against the oracle's
//! list of each slice, the merge stamp's rows against the oracle's and the engine's host top-k, ids and logits bit for bit, the
//! slots past every run at their sentinel; the ids-descending tie rule the control the merged ids must miss where the fixture ties
//! at the k-th
def private df_topk_gate(t : T?; var dev, queue; leg : DfTopkLeg) {
    let rows = leg.rows
    let vocab = leg.vocab
    let k = leg.k
    let tag = "dflash topk rows={rows} vocab={vocab} k={k}"
    var inscope fx <- df_topk_fixture(leg)
    let nsl = fx.nsl
    let lg & = unsafe(fx.lg)
    let want & = unsafe(fx.want)
    let flipped & = unsafe(fx.flipped)
    let row_live & = unsafe(fx.row_live)
    let part_ids & = unsafe(fx.part_ids)
    let part_vals & = unsafe(fx.part_vals)
    let part_live & = unsafe(fx.part_live)
    var inscope host_ids : array<int64>
    host_ids |> resize(rows * k)
    var inscope host_vals : array<float>
    host_vals |> resize(rows * k)
    for (r in range(rows)) {
        dflash_top_k_row(lg, int64(r * vocab), int64(vocab), int64(k), host_ids, host_vals, int64(r * k))
    }
    var inscope host_u <- [for (v in host_ids); v < 0l ? DF_NONE : uint(v)]
    df_check_lists(t, "{tag}: the engine's host top-k ids", host_u, want.ids, row_live, k)
    df_check_lists(t, "{tag}: the engine's host top-k logits", host_vals, want.vals, row_live, k)
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let ks = kernel_of(@@enc_dflash_topk_slices)
        let km = kernel_of(@@enc_dflash_topk_merge)
        var pso_s = mc |> keep_stamp(ks, err)
        return if (!pso_ok(t, "{tag} slices", pso_s, err))
        var pso_m = mc |> keep_stamp(km, err)
        return if (!pso_ok(t, "{tag} merge", pso_m, err))
        let np = rows * nsl * k
        let plg = mc |> in_(lg)
        let ppid = mc |> out_words(np + 8, DF_OUT_SENTINEL)
        let ppv = mc |> out_(np, 0, 8)
        let pid = mc |> out_words(rows * k + 8, DF_OUT_SENTINEL)
        let pv = mc |> out_(rows * k, 0, 8)
        var ska = GkDflashTopkArgs(vocab = uint(vocab), k = uint(k))
        var mka = GkDflashTopkArgs(vocab = uint(nsl * k), k = uint(k))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(ks.enc, enc, pso_s, mc.buf[plg], mc.buf[plg], mc.buf[ppid], mc.buf[ppv], ska, int64(nsl * rows))
            invoke(km.enc, enc, pso_m, mc.buf[ppv], mc.buf[ppid], mc.buf[pid], mc.buf[pv], mka, int64(rows))
        }
        return if (!ran)
        var inscope pids <- df_plane_and_past(mc, "{tag} ppid", ppid, np, DF_OUT_SENTINEL)
        var inscope pvals <- df_plane_and_past(mc, "{tag} ppv", ppv, np, NAN_SENTINEL)
        df_check_lists(t, "{tag}: the {nsl} slices' ids", pids.run, part_ids, part_live, k)
        df_check_lists(t, "{tag}: the {nsl} slices' logits", pvals.run, part_vals, part_live, k)
        var inscope ids <- df_plane_and_past(mc, "{tag} pid", pid, rows * k, DF_OUT_SENTINEL)
        var inscope vals <- df_plane_and_past(mc, "{tag} pv", pv, rows * k, NAN_SENTINEL)
        df_check_lists(t, "{tag}: ids", ids.run, want.ids, row_live, k)
        df_check_lists(t, "{tag}: logits", vals.run, want.vals, row_live, k)
        t |> equal(pids.moved + pvals.moved + ids.moved + vals.moved, 0, "{tag}: the slots past every run keep their sentinel")
        if (vocab > k) {
            t |> success(mismatch_exact(ids.run, flipped.ids) > 0, "{tag}: the control - the ids-descending tie rule picks other ids, so the fixture ties at the k-th")
        }
    }
}

//! a walk stamp's input planes in a cell: the anchor, the selector rows, the candidates and their logits, and the codebooks' -
//! the predecessor's quant and scale planes, then the successor's (`df_book_planes`), each side's in-word byte offset
struct private DfWalkBinds {
    tok : int
    hsel : int
    cid : int
    cval : int
    books : array<int>
    q0 : uint[2]
}

def private df_walk_binds(var mc; dr : DflashDrafter; tok : int; hsel : array<float>; cid : array<uint>; cval : array<float>) : DfWalkBinds {
    var b = DfWalkBinds(tok = mc |> in_plain([uint(tok), 1u, 2u]), hsel = mc |> in_(hsel), cid = mc |> in_plain(cid), cval = mc |> in_(cval))
    for (side in range(2)) {
        var inscope bk <- df_book_planes(dr, side == 0 ? dr.sel_prev : dr.sel_next)
        let pq = mc |> in_plain(bk.q)
        b.books |> push_from([pq, empty(bk.s) ? pq : mc |> in_plain(bk.s)])
        b.q0[side] = bk.q0
    }
    return <- b
}

//! the walk stamp over `nd` positions, the predecessor codebook in `pf` and the successor in `nf`, `rank` wide, `k` candidates of
//! `vocab` ids: the picks the oracle's and the engine's host walk's, id for id, the slots past them at their sentinel; position 0's
//! selector row is zero, so its two top candidates tie on the score and the first slot's wins - the last-best rule the control
//! that must miss, the logit-alone walk another
def private df_walk_gate(t : T?; var dev, queue; pf, nf : KqFmt; rank, vocab, k : int) {
    let tag = "dflash walk {pf}/{nf} rank={rank} vocab={vocab} k={k}"
    let nd = DF_WALK_ND
    let tok = DF_WALK_TOK
    var inscope fx <- df_walk_fixture(pf, nf, rank, vocab, k)
    let dr & = fx.dr
    let top & = fx.top
    let hsel & = fx.hsel
    let cids & = fx.cids
    var inscope want <- df_walk_oracle(dr, tok, nd, k, rank, top.ids, top.vals, hsel, false, false)
    var inscope picks : array<int64>
    picks |> resize(nd + 1)
    picks[0] = int64(tok)
    dflash_walk(dr, int64(tok), int64(nd), cids, top.vals, hsel, picks)
    var inscope host <- [for (v in picks); v < 0l ? DF_NONE : uint(v)]
    check_exact(t, "{tag}: the engine's host walk", host, want)
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kw = kernel_of(@@enc_dflash_walk)
        var pso = mc |> keep_stamp(kw, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope b <- df_walk_binds(mc, dr, tok, hsel, top.ids, top.vals)
        t |> success(pf != KqFmt.q8 || b.q0[0] == 2u, "{tag}: a Q8_0 predecessor codebook sits two bytes off its four-aligned bind")
        let pid = mc |> out_words(nd + 1 + 4, DF_OUT_SENTINEL)
        var ka = GkDflashWalkArgs(rank = uint(rank), k = uint(k), nd = uint(nd), pfmt = uint(kq_walk_code(pf)), nfmt = uint(kq_walk_code(nf)),
            pq0 = b.q0[0], nq0 = b.q0[1])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(kw.enc, enc, pso, mc.buf[b.tok], mc.buf[b.hsel], mc.buf[b.cid], mc.buf[b.cval], mc.buf[b.books[0]], mc.buf[b.books[0]],
                mc.buf[b.books[1]], mc.buf[b.books[1]], mc.buf[b.books[2]], mc.buf[b.books[2]], mc.buf[b.books[3]], mc.buf[b.books[3]],
                mc.buf[pid], ka)
        }
        return if (!ran)
        var inscope ids <- mc |> plane_as(pid, type<uint>, nd + 1 + 4)
        var inscope got <- [for (i in range(nd + 1)); ids[i]]
        check_exact(t, "{tag}: picks", got, want)
        let past = length([for (i in range(nd + 1, nd + 5)); i; where ids[i] != DF_OUT_SENTINEL])
        t |> equal(past, 0, "{tag}: the slots past the {nd} picks keep their sentinel")
        if (vocab > 5) {
            var inscope last <- df_walk_oracle(dr, tok, nd, k, rank, top.ids, top.vals, hsel, true, false)
            t |> success(mismatch_exact(got, last) > 0, "{tag}: the control - the last-best rule picks another id at the tied position")
            var inscope unary <- df_walk_oracle(dr, tok, nd, k, rank, top.ids, top.vals, hsel, false, true)
            t |> success(mismatch_exact(got, unary) > 0, "{tag}: the control - the logit alone picks other ids, so the codebook term moves the walk")
        }
    }
}

//! the greedy walk's split form over the walk gate's fixture, with and without the confidences: the score stamp over every
//! (position, predecessor slot) then the chase, the picks the oracle's (`df_walk_oracle`) id for id - the engine's host walk
//! held to it too - and each pick's confidence the host's within 1e-5, the slots past the landing at their sentinel - and, the confidences not asked, the words they would
//! take left alone; the controls are the last-best rule and the logit-alone walk, each of which picks other ids
def private df_walk_split_gate(t : T?; var dev, queue; pf, nf : KqFmt; rank, vocab, k : int) {
    let tag = "dflash split walk {pf}/{nf} rank={rank} vocab={vocab} k={k}"
    let nd = DF_WALK_ND
    let tok = DF_WALK_TOK
    var inscope fx <- df_walk_fixture(pf, nf, rank, vocab, k)
    var inscope picks : array<int64>
    picks |> resize(nd + 1)
    picks[0] = int64(tok)
    dflash_walk(fx.dr, int64(tok), int64(nd), fx.cids, fx.top.vals, fx.hsel, picks)
    var inscope want <- [for (v in picks); v < 0l ? DF_NONE : uint(v)]
    var inscope oracle <- df_walk_oracle(fx.dr, tok, nd, k, rank, fx.top.ids, fx.top.vals, fx.hsel, false, false)
    check_exact(t, "{tag}: the engine's host walk", want, oracle)
    var inscope conf : array<float>
    dflash_walk_conf(fx.dr, int64(tok), int64(nd), fx.cids, fx.top.vals, fx.hsel, conf)
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let ks = kernel_of(@@enc_dflash_walk_split)
        let kc = kernel_of(@@enc_dflash_chase)
        var pso_s = mc |> keep_stamp(ks, err)
        var pso_c = mc |> keep_stamp(kc, err)
        return if (!pso_ok(t, "{tag} scores", pso_s, err) || !pso_ok(t, "{tag} chase", pso_c, err))
        var inscope b <- df_walk_binds(mc, fx.dr, tok, fx.hsel, fx.top.ids, fx.top.vals)
        let pbst = mc |> out_words(nd * k + 4, DF_OUT_SENTINEL)
        let pcnf = mc |> out_(nd * k, 0, 4)
        let pid = mc |> out_words(2 * nd + 1 + 4, DF_OUT_SENTINEL)
        let pid_plain = mc |> out_words(2 * nd + 1 + 4, DF_OUT_SENTINEL)
        var ka = GkDflashWalkArgs(rank = uint(rank), k = uint(k), nd = uint(nd), pfmt = uint(kq_walk_code(pf)), nfmt = uint(kq_walk_code(nf)),
            pq0 = b.q0[0], nq0 = b.q0[1], cbase = uint(nd + 1))
        var ca = DflashChaseArgs(nd = uint(nd), k = uint(k), cbase = uint(nd + 1), conf = 1u)
        var cp = DflashChaseArgs(nd = uint(nd), k = uint(k), cbase = uint(nd + 1))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(ks.enc, enc, pso_s, mc.buf[b.tok], mc.buf[b.hsel], mc.buf[b.cid], mc.buf[b.cval], mc.buf[b.books[0]], mc.buf[b.books[0]],
                mc.buf[b.books[1]], mc.buf[b.books[1]], mc.buf[b.books[2]], mc.buf[b.books[2]], mc.buf[b.books[3]], mc.buf[b.books[3]],
                mc.buf[pbst], mc.buf[pcnf], ka, int64(k), int64(nd))
            invoke(kc.enc, enc, pso_c, mc.buf[b.tok], mc.buf[b.cid], mc.buf[pbst], mc.buf[pcnf], mc.buf[pid], ca)
            invoke(kc.enc, enc, pso_c, mc.buf[b.tok], mc.buf[b.cid], mc.buf[pbst], mc.buf[pcnf], mc.buf[pid_plain], cp)
        }
        return if (!ran)
        var inscope ids <- mc |> plane_as(pid, type<uint>, 2 * nd + 1 + 4)
        var inscope got <- [for (i in range(nd + 1)); ids[i]]
        check_exact(t, "{tag}: picks", got, oracle)
        var inscope got_conf <- [for (r in range(nd)); unsafe(reinterpret<float>(ids[nd + 1 + r]))]
        var inscope want_conf <- [for (r in range(nd)); conf[r]]
        check(t, "{tag}: each pick's confidence is the host's", got_conf, want_conf, Bar(abs_floor = 1.0e-5), Shape(row_width = nd))
        t |> equal(sentinel_scan("{tag}: past the confidences", ids, 2 * nd + 1, 2 * nd + 5, DF_OUT_SENTINEL), 0, "{tag}: the slots past the confidences keep their sentinel")
        var inscope plain <- mc |> plane_as(pid_plain, type<uint>, 2 * nd + 1 + 4)
        var inscope got_plain <- [for (i in range(nd + 1)); plain[i]]
        check_exact(t, "{tag}: picks, no confidence asked", got_plain, oracle)
        t |> equal(sentinel_scan("{tag}: no confidence asked, past the picks", plain, nd + 1, 2 * nd + 5, DF_OUT_SENTINEL), 0, "{tag}: no confidence asked, the words past the picks keep their sentinel")
        var inscope bst <- mc |> plane_as(pbst, type<uint>, nd * k + 4)
        t |> equal(sentinel_scan("{tag}: past the best slots", bst, nd * k, nd * k + 4, DF_OUT_SENTINEL), 0, "{tag}: the slots past the best slots keep their sentinel")
        if (vocab > 5) {
            var inscope last <- df_walk_oracle(fx.dr, tok, nd, k, rank, fx.top.ids, fx.top.vals, fx.hsel, true, false)
            t |> success(mismatch_exact(got, last) > 0, "{tag}: the control - the last-best rule picks another id at the tied position")
            var inscope unary <- df_walk_oracle(fx.dr, tok, nd, k, rank, fx.top.ids, fx.top.vals, fx.hsel, false, true)
            t |> success(mismatch_exact(got, unary) > 0, "{tag}: the control - the logit alone picks other ids, so the codebook term moves the walk")
        }
    }
}

let private DF_SOFT_STATES = 2000   //! the sampled walk gate's LCG states, one dispatch each
let private DF_SOFT_BAR = 0.05      //! a draw frequency's bar against its q: four standard deviations at DF_SOFT_STATES draws
let private DF_SOFT_Q_BAR = 1.0e-6  //! a q entry's bar against the host's: the device's exp and the host's part by an ulp or two

//! The sampled walk stamp over the walk gate's fixture at `temp`, once an LCG state for DF_SOFT_STATES states, against the engine's
//! host walk (`dflash_walk_sampled`) from the same state: the picks id for id, the stepped state bit for bit, every position's q
//! within DF_SOFT_Q_BAR. Position 0's q is one table under every state (its predecessor is the anchor), so the device's picks there are draws from
//! it: each candidate's frequency within DF_SOFT_BAR of its q and of the host's frequency. The controls: two candidates or more
//! drawn at position 0 (no point mass), and some state's picks off the greedy walk's
def private df_walk_soft_gate(t : T?; var dev, queue; pf, nf : KqFmt; rank, vocab, k : int; temp : float) {
    let tag = "dflash soft walk {pf}/{nf} rank={rank} vocab={vocab} k={k} temp={temp}"
    let nd = DF_WALK_ND
    let tok = DF_WALK_TOK
    var inscope fx <- df_walk_fixture(pf, nf, rank, vocab, k)
    var inscope greedy : array<int64>
    greedy |> resize(nd + 1)
    greedy[0] = int64(tok)
    dflash_walk(fx.dr, int64(tok), int64(nd), fx.cids, fx.top.vals, fx.hsel, greedy)
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kw = kernel_of(@@enc_dflash_walk_soft)
        var pso = mc |> keep_stamp(kw, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope b <- df_walk_binds(mc, fx.dr, tok, fx.hsel, fx.top.ids, fx.top.vals)
        let pid = mc |> out_words(nd + 1, DF_OUT_SENTINEL)
        let pq = mc |> out_(nd * k)
        let prng = mc |> in_plain([0u, 0u, 0u, 0u])
        var ka = GkDflashWalkArgs(rank = uint(rank), k = uint(k), nd = uint(nd), pfmt = uint(kq_walk_code(pf)), nfmt = uint(kq_walk_code(nf)),
            pq0 = b.q0[0], nq0 = b.q0[1], temp = temp)
        var picks_off = 0
        var q_err = 0.0
        var rng_off = 0
        var off_greedy = 0
        var inscope dev_counts : array<int>
        dev_counts |> resize(k)
        var inscope host_counts : array<int>
        host_counts |> resize(k)
        var inscope host_picks : array<int64>
        host_picks |> resize(nd + 1)
        host_picks[0] = int64(tok)
        var inscope host_q, q0 : array<float>
        q0 |> resize(k)
        for (si in range(DF_SOFT_STATES)) {
            let st = draw_state(si * 7919 + 13)
            mc |> plane_upload(prng, [uint(st.x), uint(st.y), uint(st.z), uint(st.w)])
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                invoke(kw.enc, enc, pso, mc.buf[b.tok], mc.buf[b.hsel], mc.buf[b.cid], mc.buf[b.cval], mc.buf[b.books[0]], mc.buf[b.books[0]],
                    mc.buf[b.books[1]], mc.buf[b.books[1]], mc.buf[b.books[2]], mc.buf[b.books[2]], mc.buf[b.books[3]], mc.buf[b.books[3]],
                    mc.buf[pid], mc.buf[pq], mc.buf[prng], ka)
            }
            return if (!ran)
            var hrng = st
            dflash_walk_sampled(fx.dr, int64(tok), int64(nd), fx.cids, fx.top.vals, fx.hsel, temp, hrng, host_picks, host_q)
            var inscope ids <- mc |> plane_as(pid, type<uint>, nd + 1)
            var inscope q <- mc |> plane_as(pq, type<float>, nd * k)
            var inscope rng <- mc |> plane_as(prng, type<int>, 1)
            var inscope host_u <- [for (v in host_picks); v < 0l ? DF_NONE : uint(v)]
            picks_off += mismatch_exact(ids, host_u) > 0 ? 1 : 0
            for (j in range(nd * k)) {
                q_err = max(q_err, nan_wide_diff(q[j], host_q[j]))
            }
            rng_off += rng[0] != hrng.x ? 1 : 0
            off_greedy += !empty([for (r in range(1, nd + 1)); r; where int64(ids[r]) != greedy[r]]) ? 1 : 0
            for (j in range(k)) {
                dev_counts[j] += fx.top.ids[j] == ids[1] ? 1 : 0
                host_counts[j] += fx.cids[j] == host_picks[1] ? 1 : 0
            }
            if (si == 0) {
                for (j in range(k)) {
                    q0[j] = q[j]
                }
            }
        }
        t |> equal(picks_off, 0, "{tag}: the picks the host walk's from every one of {DF_SOFT_STATES} states")
        t |> success(q_err <= DF_SOFT_Q_BAR, "{tag}: every position's q within {DF_SOFT_Q_BAR} of the host walk's (worst {q_err})")
        t |> equal(rng_off, 0, "{tag}: the stepped LCG state the host walk's")
        var far = 0
        var drawn = 0
        for (j in range(k)) {
            let f = float(dev_counts[j]) / float(DF_SOFT_STATES)
            far += abs(f - q0[j]) > DF_SOFT_BAR || abs(f - float(host_counts[j]) / float(DF_SOFT_STATES)) > DF_SOFT_BAR ? 1 : 0
            drawn += dev_counts[j] > 0 ? 1 : 0
        }
        t |> equal(far, 0, "{tag}: position 0's draw frequencies within {DF_SOFT_BAR} of its q and of the host's frequencies")
        t |> success(drawn >= 2, "{tag}: the control - {drawn} candidates drawn at position 0, no point mass")
        t |> success(off_greedy > 0, "{tag}: the control - {off_greedy} states draw picks off the greedy walk's")
    }
}

//! the accept's CPU form over `nr` rows of `vocab`: each row's pick the first id at its maximum, the count n the leading run where
//! pick[r] == ids[r + 1]; the landing [n, pick[n], every pick] and row n
def private df_accept_oracle(lg : array<float>; ids : array<uint>; nr, vocab : int) : tuple<words : array<uint>; row : array<float>> {
    var picks : array<uint>
    picks |> reserve(nr)
    for (r in range(nr)) {
        var best = 0
        for (i in range(1, vocab)) {
            if (lg[r * vocab + i] > lg[r * vocab + best]) {
                best = i
            }
        }
        picks |> push(uint(best))
    }
    var n = 0
    while (n + 1 < nr && picks[n] == ids[n + 1]) {
        n++
    }
    var words <- [uint(n), picks[n]]
    words |> push_from(picks)
    var row <- [for (i in range(vocab)); lg[n * vocab + i]]
    delete picks
    return (words <- words, row <- row)
}

//! the device accept over `nr` verify rows of `vocab` whose drafts match the rows' picks for the first `m` and, past a
//! mismatched draft (the empty id where `none`), again: the rows' argmax stamp then the accept stamp in one command buffer,
//! the landing words and the committed row bit for bit the CPU form's, the slots past both at their sentinel; the controls are
//! the ties a row's maximum carries at a higher id, the count of every matching row past the mismatch, and row n + 1's logits.
//! Under `live` rows (0 = every row) the count stops a row short of them, as a round's kept depth stops it
def private df_accept_gate(t : T?; var dev, queue; nr, vocab, m : int; none : bool; live : int = 0) {
    let live_tag = live > 0 ? " live={live}" : ""
    let tag = "dflash accept nr={nr} vocab={vocab} m={m}{none ? " empty-id" : ""}{live_tag}"
    let rows_live = live > 0 ? live : nr
    var inscope lg <- [for (i in range(nr * vocab)); float(df_hash(i + 5) % 32) * 0.25 - 4.0]
    for (r in range(nr)) {
        let hi = (r * 7919 + 13) % vocab
        lg[r * vocab + hi] = 9.0
        if (hi + 3 < vocab) {
            lg[r * vocab + hi + 3] = 9.0
        }
    }
    var inscope ids : array<uint>
    ids |> reserve(nr)
    ids |> push(17u)
    for (r in range(nr - 1)) {
        let hi = uint((r * 7919 + 13) % vocab)
        ids |> push(r == m ? (none ? DF_NONE : hi + 1u) : hi)
    }
    var inscope want <- df_accept_oracle(lg, ids, nr, vocab)
    t |> equal(want.words[0], uint(m), "{tag}: the fixture's drafts match the picks for the leading {m}")
    if (rows_live - 1 < m) {   //! the live rows end inside the matching run: the count is theirs, the committed row the last live one
        let n = rows_live - 1
        want.words[0] = uint(n)
        want.words[1] = want.words[2 + n]
        for (i in range(vocab)) {
            want.row[i] = lg[n * vocab + i]
        }
        t |> success(n < m, "{tag}: the control - the drafts match past the live rows ({m} against {n})")
    }
    let ties = length([for (r in range(nr)); r; where(r * 7919 + 13) % vocab + 3 < vocab])
    t |> success(ties > 0, "{tag}: the control - {ties} rows tie their maximum at a higher id, so the lower-id rule picks")
    let all_matches = length([for (r in range(nr - 1)); r; where want.words[2 + r] == ids[r + 1]])
    if (m + 2 < nr) {
        t |> success(all_matches > m, "{tag}: the control - {all_matches} rows match their drafts, past the leading run of {m}")
    }
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sa = stamp_of(@@enc_argmax_rows)
        var pso_a = mc |> keep_stamp(sa, err)
        return if (!pso_ok(t, "{tag} argmax", pso_a, err))
        let kc = kernel_of(@@enc_dflash_accept)
        var pso_c = mc |> keep_stamp(kc, err)
        return if (!pso_ok(t, "{tag} accept", pso_c, err))
        let plg = mc |> in_(lg)
        let pn = mc |> in_plain([uint(vocab)])
        let pids = mc |> in_plain(ids)
        let ppick = mc |> out_words(nr + 4, DF_OUT_SENTINEL)
        let prow = mc |> out_(vocab, 0, 8)
        let pw = mc |> out_words(nr + 2 + 8, DF_OUT_SENTINEL)
        let plive = mc |> in_plain([uint(rows_live)])
        var ka = DflashAcceptArgs(nr = uint(nr), vocab = uint(vocab))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(sa, pso_a) {
                invoke(sa.enc, enc, mc.buf[plg], mc.buf[ppick], mc.buf[pn], int64(nr))
            }
            invoke(kc.enc, enc, pso_c, mc.buf[plg], mc.buf[ppick], mc.buf[pids], mc.buf[prow], mc.buf[pw], ka, mc.buf[plive], int64(vocab))
        }
        return if (!ran)
        var inscope words <- df_plane_and_past(mc, "{tag} pw", pw, nr + 2, DF_OUT_SENTINEL)
        var inscope row <- df_plane_and_past(mc, "{tag} prow", prow, vocab, NAN_SENTINEL)
        check_exact(t, "{tag}: the count, the next anchor and every row's pick", words.run, want.words)
        check_exact(t, "{tag}: the committed row's logits", row.run, want.row)
        t |> equal(words.moved + row.moved, 0, "{tag}: the slots past the landing and the row keep their sentinel")
        if (m + 1 < nr) {
            var inscope next_row <- [for (i in range(vocab)); lg[(m + 1) * vocab + i]]
            t |> success(mismatch_exact(row.run, next_row) > 0, "{tag}: the control - row {m + 1}'s logits differ from the landed row")
        }
    }
}

//! the pass ahead's count over `nr` verify rows whose drafts match the rows' picks for the first `m` and, past a mismatched
//! draft, again, under `live` rows (0 = every row) and `nstop` stop ids of which draft `stop_at` is one (0 = none is): the
//! count, the block of its candidate, the anchor and the landed words bit for bit the CPU walk's, the slots past each at
//! their sentinel; the controls are a stop that cuts the run short and the neighbor counts' blocks, which differ
def private df_next_gate(t : T?; var dev, queue; nr, m, live, nstop, stop_at : int) {
    let tag = "dflash next nr={nr} m={m} live={live} stops={nstop} stop_at={stop_at}"
    let stride = 1024
    let blk = 512
    var inscope picks <- [for (r in range(nr)); uint(100 + df_hash(r + 3) % 5000)]
    var inscope ids <- [for (r in range(nr)); r == 0 ? 17u : r - 1 == m ? picks[r - 1] + 1u : picks[r - 1]]
    var inscope stops <- [for (i in range(max(nstop, 1))); uint(900000 + i)]
    if (stop_at > 0) {
        stops[nstop / 2] = ids[stop_at]
    }
    let rows_live = live > 0 ? min(live, nr) : nr
    var run = 0
    while (run + 1 < rows_live && picks[run] == ids[run + 1]) {
        run++
    }
    var n = run
    for (j in range(run)) {
        if (nstop > 0 && find_index(stops, ids[j + 1]) >= 0) {
            n = j + 1
            break
        }
    }
    if (stop_at > 0 && stop_at < run) {
        t |> success(n == stop_at && n < run, "{tag}: the control - the stop cuts the run of {run} at {n}")
    }
    var inscope cand <- [for (i in range(nr * stride)); uint(df_hash(i + 11))]
    var inscope want <- [for (i in range(blk)); cand[n * stride + i]]
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kc = kernel_of(@@enc_dflash_next)
        var pso = mc |> keep_stamp(kc, err)
        return if (!pso_ok(t, tag, pso, err))
        let ppick = mc |> in_plain(picks)
        let pids = mc |> in_plain(ids)
        let plive = mc |> in_plain([uint(rows_live)])
        let pstops = mc |> in_plain(stops)
        let pcand = mc |> in_plain(cand)
        let pargs = mc |> out_words(blk + 8, DF_OUT_SENTINEL)
        let ptok = mc |> out_words(1 + 8, DF_OUT_SENTINEL)
        let pw = mc |> out_words(2 + 8, DF_OUT_SENTINEL)
        var ka = DflashNextArgs(nr = uint(nr), blk = uint(blk), stride = uint(stride), nstop = uint(nstop))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(kc.enc, enc, pso, mc.buf[ppick], mc.buf[pids], mc.buf[plive], mc.buf[pstops], mc.buf[pcand], mc.buf[pargs], mc.buf[ptok], mc.buf[pw], ka,
                int64(blk))
        }
        return if (!ran)
        var inscope args <- df_plane_and_past(mc, "{tag} pargs", pargs, blk, DF_OUT_SENTINEL)
        var inscope tok <- df_plane_and_past(mc, "{tag} ptok", ptok, 1, DF_OUT_SENTINEL)
        var inscope words <- df_plane_and_past(mc, "{tag} pw", pw, 2, DF_OUT_SENTINEL)
        check_exact(t, "{tag}: the count and the next anchor", words.run, [uint(n), picks[n]])
        check_exact(t, "{tag}: the anchor in the pass's token rows", tok.run, [picks[n]])
        check_exact(t, "{tag}: the count's kargs block", args.run, want)
        t |> equal(args.moved + tok.moved + words.moved, 0, "{tag}: the slots past the block, the anchor and the words keep their sentinel")
        let other = n + 1 < nr ? n + 1 : n - 1
        if (other >= 0) {
            var inscope near <- [for (i in range(blk)); cand[other * stride + i]]
            t |> success(mismatch_exact(args.run, near) > 0, "{tag}: the control - count {other}'s block differs from the landed one")
        }
    }
}

//! a step's capture image of `rows` rows a slot laid out as the commit's first `nr` rows, a row's slots together: bit for bit
//! the image's elements, the slots past the rows taken at their sentinel; the control is the image read a row a slot, which
//! differs
def private df_cap_rows_gate(t : T?; var dev, queue; rows, slots, dim, nr : int) {
    let tag = "dflash cap rows rows={rows} slots={slots} dim={dim} nr={nr}"
    var inscope img <- [for (i in range(slots * rows * dim)); float(df_hash(i + 29) % 4096) * 0.125 - 256.0]
    var inscope want : array<float>
    want |> reserve(nr * slots * dim)
    for (r in range(nr)) {
        for (sl in range(slots)) {
            for (i in range(dim)) {
                want |> push(img[(sl * rows + r) * dim + i])
            }
        }
    }
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kc = kernel_of(@@enc_dflash_cap_rows)
        var pso = mc |> keep_stamp(kc, err)
        return if (!pso_ok(t, tag, pso, err))
        let pimg = mc |> in_(img)
        let pdst = mc |> out_(nr * slots * dim, 0, 8)
        var ka = DflashCapArgs(rows = uint(rows), slots = uint(slots), dim = uint(dim), nr = uint(nr))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(kc.enc, enc, pso, mc.buf[pimg], mc.buf[pdst], ka, int64(nr * slots * dim))
        }
        return if (!ran)
        var inscope got <- df_plane_and_past(mc, "{tag} pdst", pdst, nr * slots * dim, NAN_SENTINEL)
        check_exact(t, "{tag}: the commit's rows", got.run, want)
        t |> equal(got.moved, 0, "{tag}: the slots past the rows taken keep their sentinel")
        var inscope as_laid <- [for (i in range(nr * slots * dim)); img[i]]
        t |> success(mismatch_exact(got.run, as_laid) > 0, "{tag}: the control - the image as it lies differs from the commit's rows")
    }
}

//! rows of `d` values into part `part` of rows `parts` parts wide, as they are and as halves of a sixteenth: what lies between keeps its sentinel
def private df_take_gate(t : T?; var dev, queue; rows, d, part, parts : int) {
    let tag = "dflash take rows={rows} d={d} part={part} of {parts}"
    let wide = d * parts
    let room = (rows + 1) * wide    //! a row past the last: a lane of the last group that missed the count check writes there
    var inscope x <- [for (i in range(rows * d)); float(df_hash(i + 17) % 4096) * 0.125 - 256.0]
    for (half in [false, true]) {
        var inscope want <- [for (i in range(room)); i < rows * wide && i % wide / d == part ? x[i / wide * d + i % d] * (half ? 0.0625 : 1.0) : -77.0]
        with_metal_cell(dev, queue) $(var mc : MetalCell) {
            var err : string
            let kf = kernel_of(@@enc_dflash_take)
            let kh = kernel_of(@@enc_dflash_take_half)
            var pso = half ? (mc |> keep_stamp(kh, err)) : (mc |> keep_stamp(kf, err))
            return if (!pso_ok(t, tag, pso, err))
            let px = mc |> in_(x)
            let pd = half ? (mc |> out_words(room, float16(-77.0))) : (mc |> out_words(room, -77.0))
            var ka = dflash_take_args(int64(rows), int64(d), int64(wide), half ? 0.0625 : 1.0)
            let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
                if (half) {
                    invoke(kh.enc, enc, pso, mc.buf[px], mc.buf[pd], uint64(part * d) * 2ul, ka, int64((rows * d + 3) / 4))
                } else {
                    ka.hoff = uint(part * d)
                    invoke(kf.enc, enc, pso, mc.buf[px], mc.buf[pd], ka, int64((rows * d + 3) / 4))
                }
            }
            return if (!ran)
            if (half) {
                check_buf_h(t, "{tag} halves", mc.buf[pd], want, Bar(rel = 0.0), Shape(row_width = wide))
            } else {
                check_buf(t, tag, mc.buf[pd], want, BAR_BITS, Shape(row_width = wide))
            }
        }
    }
}

//! a kargs block's encode on the capture-rows stamp: the dispatch whose kargs bind from a device block writes what the inline
//! dispatch writes, its struct recorded at the block's first stride; a dry encode under other kargs issues no dispatch,
//! records them and sums the real encode's shape, where one over another grid sums another; a block of the struct's own
//! bytes fits it and one a byte short does not
def private kargs_block_gate(t : T?; var dev, queue) {
    let tag = "kargs block"
    let rows = 4
    let slots = 3
    let dim = 64
    let n = 3 * slots * dim
    var inscope img <- [for (i in range(slots * rows * dim)); float(df_hash(i + 41) % 4096) * 0.125 - 256.0]
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kc = kernel_of(@@enc_dflash_cap_rows)
        var pso = mc |> keep_stamp(kc, err)
        return if (!pso_ok(t, tag, pso, err))
        let pimg = mc |> in_(img)
        let pinl = mc |> out_(n, 0, 8)
        let pblk = mc |> out_(n, 0, 8)
        let pdry = mc |> out_(n, 0, 8)
        let pka = mc |> out_words(16, 0u)
        var rec : uint[16]
        var ka = DflashCapArgs(rows = uint(rows), slots = uint(slots), dim = uint(dim), nr = 3u)
        var kb = DflashCapArgs(rows = uint(rows), slots = uint(slots), dim = uint(dim), nr = 2u)
        var real, dry, other, exact, small : tuple<bytes : uint64; sum : uint64; fits : bool>
        var dispatched = 0l
        var issued = 0l
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let c0 = metal_dispatch_calls()
            invoke(kc.enc, enc, pso, mc.buf[pimg], mc.buf[pinl], ka, int64(n))
            kargs_block_begin(mc.buf[pka], unsafe(addr<void?>(rec[0])), 32ul, false)
            invoke(kc.enc, enc, pso, mc.buf[pimg], mc.buf[pblk], ka, int64(n))
            real = kargs_block_end()
            unsafe {
                memcpy(metal_buffer_contents(mc.buf[pka]), addr<void?>(rec[0]), real.bytes)
            }
            let c1 = metal_dispatch_calls()
            dispatched = c1 - c0
            kargs_block_begin(null, unsafe(addr<void?>(rec[8])), 32ul, true)
            invoke(kc.enc, enc, pso, mc.buf[pimg], mc.buf[pblk], kb, int64(n))
            dry = kargs_block_end()
            kargs_block_begin(null, unsafe(addr<void?>(rec[8])), 32ul, true)
            invoke(kc.enc, enc, pso, mc.buf[pimg], mc.buf[pdry], kb, int64(n / 2))
            other = kargs_block_end()
            kargs_block_begin(null, unsafe(addr<void?>(rec[8])), 16ul, true)
            invoke(kc.enc, enc, pso, mc.buf[pimg], mc.buf[pblk], kb, int64(n))
            exact = kargs_block_end()
            kargs_block_begin(null, unsafe(addr<void?>(rec[8])), 15ul, true)
            invoke(kc.enc, enc, pso, mc.buf[pimg], mc.buf[pblk], kb, int64(n))
            small = kargs_block_end()
            issued = metal_dispatch_calls() - c1
        }
        return if (!ran)
        var inscope inl <- df_plane_and_past(mc, "{tag} pinl", pinl, n, NAN_SENTINEL)
        var inscope blk <- df_plane_and_past(mc, "{tag} pblk", pblk, n, NAN_SENTINEL)
        var inscope dried <- df_plane_and_past(mc, "{tag} pdry", pdry, 8, NAN_SENTINEL)
        t |> equal(dispatched, 2l, "{tag}: the inline and the block encodes each issued one dispatch")
        t |> equal(issued, 0l, "{tag}: the four dry encodes issued no dispatch")
        check_exact(t, "{tag}: the dispatch bound from the block writes the inline dispatch's rows", blk.run, inl.run)
        t |> equal(inl.moved + blk.moved, 0, "{tag}: the slots past both runs keep their sentinel")
        t |> success(real.fits && real.bytes == 16ul, "{tag}: the struct took one stride of the block ({real.bytes} bytes)")
        t |> success(rec[0] == uint(rows) && rec[1] == uint(slots) && rec[2] == uint(dim) && rec[3] == 3u, "{tag}: the real encode's kargs are recorded")
        t |> success(rec[8] == uint(rows) && rec[11] == 2u, "{tag}: the dry encode's kargs are recorded")
        t |> success(dry.fits && dry.bytes == real.bytes && dry.sum == real.sum, "{tag}: an encode that differs in its kargs alone sums the real encode's shape")
        t |> success(other.sum != real.sum, "{tag}: the control - an encode over another buffer and grid sums another shape")
        t |> success(exact.fits && exact.bytes == 16ul, "{tag}: a block of the struct's sixteen bytes fits it")
        t |> success(!small.fits, "{tag}: the control - a block a byte short does not fit the struct")
        t |> equal(sentinel_scan("{tag}: the dry plane", dried.run, 0, 8, NAN_SENTINEL), 0, "{tag}: a dry encode issues nothing - its plane keeps the sentinel")
    }
}

//! The depth rule's pair on the walk gate's fixture: the `CONF` walk's picks the greedy walk's id for id and each pick's
//! confidence the host's (`dflash_walk_conf`) within 1e-5, then `MetalDflashDepth` over those confidences at each cut of
//! `cuts` - the live rows the anchor and the host's kept drafts (`dflash_conf_keep`), the first draft always, every draft at
//! a cut of 0. The controls: some cut keeps fewer drafts than the block holds, and some keeps more than one
def private df_depth_gate(t : T?; var dev, queue; pf, nf : KqFmt; rank, vocab, k : int; cuts : array<float>) {
    let tag = "dflash depth {pf}/{nf} rank={rank} vocab={vocab} k={k}"
    let nd = DF_WALK_ND
    let tok = DF_WALK_TOK
    var inscope fx <- df_walk_fixture(pf, nf, rank, vocab, k)
    var inscope picks : array<int64>
    picks |> resize(nd + 1)
    picks[0] = int64(tok)
    dflash_walk(fx.dr, int64(tok), int64(nd), fx.cids, fx.top.vals, fx.hsel, picks)
    var inscope want_ids <- [for (v in picks); v < 0l ? DF_NONE : uint(v)]
    var inscope conf : array<float>
    dflash_walk_conf(fx.dr, int64(tok), int64(nd), fx.cids, fx.top.vals, fx.hsel, conf)
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kw = kernel_of(@@enc_dflash_walk_conf)
        let kd = kernel_of(@@enc_dflash_depth)
        var pso_w = mc |> keep_stamp(kw, err)
        var pso_d = mc |> keep_stamp(kd, err)
        return if (!pso_ok(t, "{tag} walk", pso_w, err) || !pso_ok(t, "{tag} depth", pso_d, err))
        var inscope b <- df_walk_binds(mc, fx.dr, tok, fx.hsel, fx.top.ids, fx.top.vals)
        let pid = mc |> out_words(2 * nd + 1 + 4, DF_OUT_SENTINEL)
        var ka = GkDflashWalkArgs(rank = uint(rank), k = uint(k), nd = uint(nd), pfmt = uint(kq_walk_code(pf)), nfmt = uint(kq_walk_code(nf)),
            pq0 = b.q0[0], nq0 = b.q0[1], cbase = uint(nd + 1))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(kw.enc, enc, pso_w, mc.buf[b.tok], mc.buf[b.hsel], mc.buf[b.cid], mc.buf[b.cval], mc.buf[b.books[0]], mc.buf[b.books[0]],
                mc.buf[b.books[1]], mc.buf[b.books[1]], mc.buf[b.books[2]], mc.buf[b.books[2]], mc.buf[b.books[3]], mc.buf[b.books[3]],
                mc.buf[pid], ka)
        }
        return if (!ran)
        var inscope ids <- mc |> plane_as(pid, type<uint>, 2 * nd + 1 + 4)
        var inscope got <- [for (i in range(nd + 1)); ids[i]]
        check_exact(t, "{tag}: the confidence walk's picks", got, want_ids)
        var inscope got_conf <- [for (r in range(nd)); unsafe(reinterpret<float>(ids[nd + 1 + r]))]
        var inscope want_conf <- [for (r in range(nd)); conf[r]]
        check(t, "{tag}: each pick's confidence is the host's", got_conf, want_conf, Bar(abs_floor = 1.0e-5), Shape(row_width = nd))
        let past = length([for (i in range(2 * nd + 1, 2 * nd + 5)); i; where ids[i] != DF_OUT_SENTINEL])
        t |> equal(past, 0, "{tag}: the slots past the confidences keep their sentinel")
        var fewer = false
        var several = false
        //! a cut between two neighbouring running products keeps the drafts up to the first of them: the fixture's own middle depth
        var inscope all_cuts := cuts
        var prod = conf[0]
        for (r in range(1, nd - 1)) {
            let next = prod * conf[r]
            if (next > 1.0e-3 && conf[r + 1] < 0.9) {   //! a gap the device's confidences, an ulp or two off the host's, cannot cross
                all_cuts |> push(0.5 * (next + next * conf[r + 1]))
                break
            }
            prod = next
        }
        let middle = length(all_cuts) > length(cuts)
        for (cut in all_cuts) {
            let plive = mc |> out_words(1 + 4, DF_OUT_SENTINEL)
            var da = DflashDepthArgs(nd = uint(nd), cbase = uint(nd + 1), cut = cut)
            let ran_d = mc |> cell_record(t, "{tag} cut={cut}") $(enc : MetalComputeEncoder?) {
                invoke(kd.enc, enc, pso_d, mc.buf[pid], mc.buf[plive], da)
            }
            continue if (!ran_d)
            var inscope lw <- mc |> plane_as(plive, type<uint>, 1 + 4)
            let kept = cut > 0.0 ? max(int(dflash_conf_keep(conf, int64(nd), cut)), 1) : nd
            t |> equal(int(lw[0]), 1 + kept, "{tag} cut={cut}: the live rows are the anchor and the host's kept drafts")
            t |> equal(length([for (i in range(1, 5)); i; where lw[i] != DF_OUT_SENTINEL]), 0, "{tag} cut={cut}: one word written")
            fewer = fewer || kept < nd
            several = several || (kept > 1 && kept < nd)
        }
        t |> success(fewer, "{tag}: the control - some cut keeps fewer drafts than the block's {nd}")
        if (middle) {
            t |> success(several, "{tag}: the control - the cut between two running products keeps several drafts and drops the rest")
        }
    }
}

//! a logits row the draw gate samples: a slow wave over the ids with a hashed ripple, a few sharp peaks, one exact tie
def private draw_row_fixture(vocab, salt : int) : array<float> {
    var row <- [for (i in range(vocab)); 3.0 * sin(float(i + salt) * 0.0173) + 0.004 * float((i * 7919 + salt * 131) % 1000) - 2.0]
    for (p in range(6)) {
        row[(p * 977 + salt * 53) % vocab] = 6.0 + 0.25 * float(p)
    }
    row[(3 * 977 + salt * 53) % vocab + 1] = row[(3 * 977 + salt * 53) % vocab]
    return <- row
}

//! the device draw over a landed row against the host sampler: the landing by the selection kernel, then `MetalSelDraw` under
//! `params` and the LCG state at `seed`, its id the host's `sample_` over the same row with the same state and params
def private sel_draw_run(t : T?; var dev, queue; row : array<float>; params : SamplingParams; seed : int; tag : string) : int64 {
    var got = -1l
    let vocab = length(row)
    let cap = int(SEL_CAP)
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let ssel = stamp_of(@@enc_cls_select)
        let sdraw = stamp_of(@@enc_sel_draw)
        var pso_sel = mc |> keep_stamp(ssel, err)
        return if (!pso_ok(t, "{tag} select", pso_sel, err))
        var pso_draw = mc |> keep_stamp(sdraw, err)
        return if (!pso_ok(t, "{tag} draw", pso_draw, err))
        var inscope no_recent : array<array<int64>>
        no_recent |> resize(1)
        var inscope words <- sel_words([params.temp], no_recent)
        let py = mc |> in_(row)
        let ps = mc |> in_plain(words)
        let ph = mc |> out_words(int(SEL_HDR), 0xFFFFFFFFu)
        let pi = mc |> out_words(cap, 0xFFFFFFFFu)
        let pv = mc |> out_(cap)
        let pr = mc |> out_(int(SEL_RECENT))
        let st = draw_state(seed)
        let prng = mc |> in_plain([uint(st.x), uint(st.y), uint(st.z), uint(st.w)])
        let ptok = mc |> out_words(1, 0xFFFFFFFFu)
        var ka = GkClsSelArgs(vocab = uint(vocab))
        var kd = MetalSelDrawArgs(row = 0u, top_k = uint(params.top_k), temp = params.temp, top_p = params.top_p, min_p = params.min_p)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(ssel, pso_sel) {
                invoke(ssel.enc, enc, mc.buf[py], mc.buf[ps], mc.buf[ph], mc.buf[pi], mc.buf[pv], mc.buf[pr], ka, 1l)
            }
            stamp_run(sdraw, pso_draw) {
                invoke(sdraw.enc, enc, mc.buf[ph], mc.buf[pi], mc.buf[pv], mc.buf[prng], mc.buf[ptok], kd)
            }
        }
        return if (!ran)
        var inscope tk <- mc |> plane_as(ptok, type<uint>, 1)
        got = int64(tk[0])
    }
    return got
}

//! the LCG state at `seed` a few draws in: the first draw off a fresh small seed reads near zero, so the gate samples a stream's
//! later state, as a session does
def private draw_state(seed : int) : int4 {
    var st = random_seed(seed)
    for (_k in range(seed % 7 + 3)) {
        let _r = random_int(st)
    }
    return st
}

//! the host's draw over `row` at `seed` under `params`: `sample_` on a bare session, the fast candidate path (no landing in this process)
def private host_draw(row : array<float>; params : SamplingParams; seed : int) : int64 {
    var s : Session
    s.rng = draw_state(seed)
    s.logits := row
    return sample_(s, params)
}

//! the draw gate: four sampler shapes at three seeds over two rows, the device's id the host's every time; the controls are a
//! poisoned seed moving the device's draw off the host's on some case, and an overflowed row (every id tied) landing its lowest id
def private sel_draw_gate(t : T?; var dev, queue; vocab : int) {
    let shapes <- [SamplingParams(temp = 0.6, top_k = 20l, top_p = 0.95),
                   SamplingParams(temp = 1.0, top_k = 40l, min_p = 0.05),
                   SamplingParams(temp = 0.8, top_k = 1024l, top_p = 0.9),
                   SamplingParams(temp = 0.7, top_k = 1l)]
    var moved = 0
    for (salt in range(2)) {
        var inscope row <- draw_row_fixture(vocab, salt)
        for (sh, si in shapes, count()) {
            for (seed in [3, 11, 29]) {
                let tag = "sel_draw vocab={vocab} row={salt} shape={si} seed={seed}"
                let got = sel_draw_run(t, dev, queue, row, sh, seed, tag)
                continue if (got < 0l)
                let want = host_draw(row, sh, seed)
                t |> equal(got, want, "{tag}: the device's draw is the host sampler's")
                if (host_draw(row, sh, seed + 1) != want) {
                    moved++
                }
            }
        }
    }
    t |> success(moved > 0, "sel_draw vocab={vocab}: the control - another seed draws another id on {moved} of the cases")
    var inscope flat <- [for (_i in range(vocab)); 1.5]
    let ov = sel_draw_run(t, dev, queue, flat, shapes[0], 3, "sel_draw vocab={vocab} overflow")
    if (ov >= 0l) {
        t |> success(ov < int64(vocab), "sel_draw vocab={vocab}: an overflowed row lands an id of the row ({ov}), the host's redraw to refute")
    }
}

def private argmax_rows_gate(t : T?; var dev, queue; nrows, n : int) {
    let tag = "argmax_rows nrows={nrows} n={n}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_argmax_rows)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope lg : array<float>
        lg |> resize(nrows * n)
        var inscope want : array<uint>
        want |> resize(nrows)
        for (r in range(nrows)) {
            for (i in range(n)) {
                lg[r * n + i] = 0.07 * float((i + 3 * r) % 89) - 5.0
            }
            let hi = r == nrows - 1 ? 0 : (r * 37 + 11) % n   // the last row's winner at index 0
            lg[r * n + hi] = 9.5
            if (r % 2 == 1) {   // an exact tie at a HIGHER index - the lower one keeps the row (the CPU sampler's rule)
                lg[r * n + min(hi + 5, n - 1)] = 9.5
            }
            if (hi == 0) {   // ... the tie at the row's last index
                lg[r * n + n - 1] = 9.5
            }
            want[r] = uint(hi)
        }
        let blg = mc |> in_(lg)
        let btok = mc |> out_words(nrows, 0xFFFFFFFFu)
        let bn = mc |> in_plain([uint(n)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[blg], mc.buf[btok], mc.buf[bn], int64(nrows))
            }
        }
        return if (!ran)
        check_buf_exact(t, tag, mc.buf[btok], want)
    }
}

//! the two-pass argmax (`enc_argmax_slices_c`, `enc_argmax_merge_c`) over `nrows` rows of `n`: a row's maximum at `hi`, tied
//! exactly at a higher id in another slice on odd rows and at the row's last id on every third - the lower id keeps the
//! row; the slice scratch starts as a sentinel no slice may leave, and a row whose winner moved is the control
def private argmax_two_pass_gate(t : T?; var dev, queue; nrows, n : int) {
    let tag = "argmax two-pass nrows={nrows} n={n}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let ss = stamp_of(@@enc_argmax_slices_c)
        var pso_s = mc |> keep_stamp(ss, err)
        return if (!pso_ok(t, "{tag} slices", pso_s, err))
        let sm = stamp_of(@@enc_argmax_merge_c)
        var pso_m = mc |> keep_stamp(sm, err)
        return if (!pso_ok(t, "{tag} merge", pso_m, err))
        let per = (n + 63) / 64
        var inscope lg : array<float>
        lg |> resize(nrows * n)
        var inscope want : array<uint>
        want |> resize(nrows)
        for (r in range(nrows)) {
            for (i in range(n)) {
                lg[r * n + i] = 0.07 * float((i + 3 * r) % 89) - 5.0
            }
            let hi = (r * 37 + 11) % max(n - 2 * per, 1)
            lg[r * n + hi] = 9.5
            if (r % 2 == 1) {   // an exact tie one slice up: the lower id keeps the row
                lg[r * n + min(hi + per, n - 1)] = 9.5
            }
            if (r % 3 == 0) {   // ... and at the row's last id, the last slice's tail
                lg[r * n + n - 1] = 9.5
            }
            want[r] = uint(hi)
        }
        let blg = mc |> in_(lg)
        let bpv = mc |> out_words(nrows * 64, 7.0e37)
        let bpi = mc |> out_words(nrows * 64, 0xFFFFFFFFu)
        let btok = mc |> out_words(nrows, 0xFFFFFFFFu)
        let bn = mc |> in_plain([uint(n)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(ss, pso_s) {
                invoke(ss.enc, enc, mc.buf[blg], mc.buf[bpv], mc.buf[bpi], mc.buf[bn], int64(nrows))
            }
            stamp_run(sm, pso_m) {
                invoke(sm.enc, enc, mc.buf[bpv], mc.buf[bpi], mc.buf[btok], int64(nrows))
            }
        }
        return if (!ran)
        check_buf_exact(t, tag, mc.buf[btok], want)
        var inscope got <- buf_download(mc.buf[btok], nrows, type<uint>)
        t |> success(got[nrows - 1] != want[nrows - 1] + uint(per), "{tag}: the last row's pick is not the tied id a slice up (the control: {got[nrows - 1]})")
        var inscope pvs <- buf_download(mc.buf[bpv], nrows * 64, type<float>)
        var left = 0
        for (v in pvs) {
            left += v == 7.0e37 ? 1 : 0
        }
        t |> equal(left, 0, "{tag}: every slice wrote its maximum, none left at the sentinel")
    }
}

def private embed_q8_gate(t : T?; var dev, queue; dim, vocab, tok : int) {
    let tag = "embed_q8 dim={dim} vocab={vocab} tok={tok}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_embed_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let escale = 2.0
        var inscope blob : array<uint8>
        var inscope wdeq : array<float>
        q8_blob_fill(vocab, dim / 32, blob, wdeq, 256)
        let toks = fixed_array(tok, vocab - 1)   //! two rows: the grid's row axis, each row its own token
        var inscope want : array<float>
        want |> resize(2 * dim)
        for (r in range(2)) {
            for (i in range(dim)) {
                want[r * dim + i] = wdeq[toks[r] * dim + i] * escale
            }
        }
        let bblob = mc |> in_plain(blob)
        let btok = mc |> in_plain([uint(toks[0]), uint(toks[1])])
        let bxo = mc |> out_words(2 * dim, PAD_SENTINEL)
        let bdim = mc |> in_plain([uint(dim)])
        let besc = mc |> in_plain([escale])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {   // one blob, its byte and half-scale views
                invoke(st.enc, enc, mc.buf[bblob], 0ul, mc.buf[bblob], mc.buf[btok], 0ul, mc.buf[bxo], 0ul, mc.buf[bdim], mc.buf[besc], int64(dim), 2l)
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bxo], want, BAR_BITS, FLAT_SHAPE)
    }
}

//! the greedy chain's fp32-table gather - the row gather at one row under the embed scale: the winner's row off a table
//! bound past a lead of foreign floats, times the scale, the adds off
def private embed_f32_gate(t : T?; var dev, queue; dim, vocab, tok, lead : int) {
    let tag = "embed_f32 dim={dim} vocab={vocab} tok={tok} lead={lead}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_row_gather)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let escale = 0.5
        var inscope rows <- [for (i in range(lead + vocab * dim)); i < lead ? 977.0 : float((i * 7 + 3) % 31 - 15) * 0.125]
        var inscope want <- [for (i in range(dim)); rows[lead + tok * dim + i] * escale]
        let btab = mc |> in_plain(rows)
        let btok = mc |> in_plain([uint(tok)])
        let bxo = mc |> out_words(dim, PAD_SENTINEL)
        let bnone = mc |> in_plain([1.0e9])   // the add planes, bound and never read
        var ka = GkRowGatherArgs(c = uint(dim), rows = 1u, aoff = uint(lead), boff = 0u, coff = 0u, out_off = 0u, add_b = 0u, add_c = 0u, scale = escale)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[btab], mc.buf[btok], mc.buf[bnone], mc.buf[bnone], mc.buf[bxo], ka, int64(dim))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bxo], want, BAR_BITS, FLAT_SHAPE)
    }
}

//! the token-table gather of one K-quant format through the engine's dispatcher: three rows - a middle token, token 0 and the
//! last - off the format's metal-form planes, the token list read past a lead id and the rows written past a lead row, each row
//! against the engine's own plane-row dequant under the embed scale
def private embed_kq_gate(t : T?; var dev, queue; st : auto(ST); fmt, dim, vocab : int) {
    let f = kq_fmt_of_id(fmt, "embed_kq_gate")
    let tag = "embed_kq {f} dim={dim} vocab={vocab}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let nb = dim / 256
        let nsb = vocab * nb
        let escale = 2.0
        var inscope kq, ks : array<uint8>
        kq_fill_planes(fmt, nsb, kq, ks)
        let toks = fixed_array(vocab / 2, 0, vocab - 1)
        var inscope want : array<float>
        want |> resize(4 * dim)
        for (i in range(dim)) {
            want[i] = PAD_SENTINEL
        }
        var inscope wrow : array<float>
        wrow |> resize(dim)
        for (r in range(3)) {
            kq_row_ref(fmt, toks[r] * nb, nb, nsb, kq, ks, wrow)
            for (i in range(dim)) {
                want[(r + 1) * dim + i] = wrow[i] * escale
            }
        }
        let bks = mc |> in_plain(ks)
        let bkq = mc |> in_plain(kq)
        let btok = mc |> in_plain([0x7FFFFFFFu, uint(toks[0]), uint(toks[1]), uint(toks[2])])
        let bxo = mc |> out_words(4 * dim, PAD_SENTINEL)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                enc_embed_kq_rows(enc, f, mc.buf[bkq], 0ul, mc.buf[bks], 0ul, kq_split_doff(fmt, nsb), mc.buf[btok], 4ul, mc.buf[bxo],
                    uint64(dim * 4), int64(dim), 3l, escale)
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bxo], want, BAR_BITS, FLAT_SHAPE)
    }
}

//! the per-32 token-table gather (`MetalEmbedB32T`) of one format: three rows - a middle token, token 0 and the last - off a
//! plane pair past `lead` blocks of other rows (an untied table sits past the classifier's), bound where `enc_embed_table` binds it
//! (`b32_table_bind`: on the 16-byte grid below, the blocks past it in `b0`), the token list read past a lead id and the rows written past a lead
//! row, each row bit for bit the engine's own block dequant under the embed scale
def private embed_b32_gate(t : T?; var dev, queue; f : KqFmt; dim, vocab, lead : int; want_b0 : int = 0) {
    let tag = "embed_b32 {f} dim={dim} vocab={vocab} lead={lead}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let s = embed_b32_stamp(f)
        var pso = mc |> keep_stamp(s, err)
        return if (!pso_ok(t, tag, pso, err))
        let nb = dim / int(KQ_B32_ELEMS)
        let nblk = lead + vocab * nb
        let qb = int(kq_qsb(f))
        let sg = int(kq_sgroup(f))   //! the blocks a scale unit serves: `lead` and a row are whole units
        let sb = int(kq_sbytes(f, int64(sg)))
        var inscope kq, ks : array<uint8>
        kq |> resize(nblk * qb)
        ks |> resize((nblk / sg) * sb)
        for (i in range(nblk * qb)) {
            kq[i] = uint8((i * 37 + 11) & 255)
        }
        for (b in range(nblk / sg)) {
            let d = half_bits(0.0625 * float(1 + (b * 7) % 13), kq_mlx_bf16(f))   //! an affine table's even block holds its group's scale, the odd one its bias
            ks[b * sb] = uint8(d & 255u)
            ks[b * sb + 1] = uint8(d >> 8u)
            if (sb == 4) {
                let m = f32_to_f16(-0.5 * float(1 + (b * 5) % 7))
                ks[b * sb + 2] = uint8(m & 255u)
                ks[b * sb + 3] = uint8(m >> 8u)
            }
        }
        let escale = 2.0
        let toks = fixed_array(vocab / 2, 0, vocab - 1)
        var inscope want : array<float>
        want |> resize(4 * dim)
        for (i in range(dim)) {
            want[i] = PAD_SENTINEL
        }
        for (r in range(3)) {
            for (b in range(nb)) {
                dequant_b32_plane_block(f, kq, ks, int64(lead + toks[r] * nb + b), want, int64((r + 1) * dim + b * int(KQ_B32_ELEMS)))
            }
        }
        for (i in range(dim, 4 * dim)) {
            want[i] *= escale
        }
        let bks = mc |> in_plain(ks)
        let bkq = mc |> in_plain(kq)
        let btok = mc |> in_plain([0x7FFFFFFFu, uint(toks[0]), uint(toks[1]), uint(toks[2])])
        let bxo = mc |> out_words(4 * dim, PAD_SENTINEL)
        let bind = b32_table_bind(int64(lead) * KQ_B32_ELEMS, f)   //! the engine's own bind (`enc_embed_table`'s)
        t |> equal(int(bind.b0), want_b0, "{tag}: the table sits {want_b0} blocks past its bind")
        var ka = EmbedB32Args(dim = uint(dim), escale = escale, b0 = uint(bind.b0))
        let soff = uint64(kq_soff(f, bind.off / KQ_B32_ELEMS))
        let qoff = uint64(bind.off / KQ_B32_ELEMS * int64(qb))
        t |> success(soff % 16ul == 0ul && qoff % 16ul == 0ul, "{tag}: the binds sit on the 16-byte grid (scale {soff}, quant {qoff})")
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(s, pso) {
                invoke(s.enc, enc, mc.buf[bks], soff, mc.buf[bkq], qoff, mc.buf[btok], 4ul, mc.buf[bxo], uint64(dim * 4), ka, int64(dim / 16), 3l)
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bxo], want, BAR_BITS, FLAT_SHAPE)
    }
}

//! the per-32 token-table gather stamp of a format
def private embed_b32_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_%_embed_b32", "b32")   //! generic, as the gates are: the Apple half alone instantiates it

//! the residual step's Metal stamps (`GkAddRmsRows`): which builder a cell dispatches
enum private ArStamp {
    plain        //! the add + norm
    plain_hx     //! ... with the f16 twin beside
    pre          //! the sandwich seam: the partner under its post norm, the add, the norm
    pre_hx       //! ... with the f16 twin beside
    pre_add      //! the sandwich seam with no norm stored
}

//! the residual step against the CPU's sequential form, under the 1e-4 bar (simd_sum reassociation): x = (x + a') . ascale,
//! a' = rmsnorm(a) . wpa on the sandwich stamps, y = rmsnorm(x) . w; the sandwich stamps' rows told apart from the plain form's
def private add_rms_gate(t : T?; var dev, queue; stamp : ArStamp; single : bool; dim, nrows : int; ascale : float; window : bool = false;
                         wide : bool = false) {
    let tag = "add_rms {stamp}{single ? " 1-row grid" : ""}{window ? " window" : ""}{wide ? " 1024-lane" : ""} dim={dim} rows={nrows} ascale={ascale}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let s1 = stamp_of(@@enc_addrms_c)
        let sb = stamp_of(@@enc_add_rms_b_c)
        let sh = stamp_of(@@pf_enc_add_rms_bhx_c)
        let p1 = stamp_of(@@enc_preaddrms_c)
        let pb = stamp_of(@@enc_preaddrms_b_c)
        let ph = stamp_of(@@enc_preaddrms_bhx_c)
        let a1 = stamp_of(@@enc_preadd_c)
        let ab = stamp_of(@@enc_preadd_b_c)
        let wb = stamp_of(@@pf_enc_add_rms_b_c)
        let wh = stamp_of(@@pf_enc_add_rms_bhx_c)
        let wp = stamp_of(@@pf_enc_preaddrms_b_c)
        let wph = stamp_of(@@pf_enc_preaddrms_bhx_c)
        let wa = stamp_of(@@pf_enc_preadd_b_c)
        let lb = stamp_of(@@enc_add_rms_bw_c)
        let lh = stamp_of(@@enc_add_rms_bhxw_c)
        let lp = stamp_of(@@enc_preaddrms_bw_c)
        let lph = stamp_of(@@enc_preaddrms_bhxw_c)
        let la = stamp_of(@@enc_preadd_bw_c)
        var pso = (stamp == ArStamp.plain ? mc |> keep_stamp(s1, err) : (stamp == ArStamp.plain_hx ? mc |> keep_stamp(sh, err)
            : (stamp == ArStamp.pre ? mc |> keep_stamp(p1, err) : (stamp == ArStamp.pre_hx ? mc |> keep_stamp(ph, err) : mc |> keep_stamp(a1, err)))))
        return if (!pso_ok(t, tag, pso, err))
        let pre = stamp != ArStamp.plain && stamp != ArStamp.plain_hx
        let total = nrows * dim
        var inscope xv, av, w : array<float>
        xv |> resize(total)
        av |> resize(total)
        w |> resize(2 * dim)   //! [post norm | norm], `seam_norms`' layout on a sandwich stamp; a plain stamp binds the norm row alone
        for (i in range(total)) {
            xv[i] = 0.11 * float(i % 43) - 2.3
            av[i] = 0.07 * float(i % 31) - 1.1
        }
        for (i in range(2 * dim)) {
            w[i] = i < dim ? 0.4 + 0.05 * float(i % 11) : 0.5 + 0.04 * float(i % 13)
        }
        var inscope want_x, want_y, plain_x, an : array<float>
        want_x |> resize(total)
        want_y |> resize(total)
        plain_x |> resize(total)
        an |> resize(total)
        unsafe {
            for (r in range(nrows)) {
                rmsnorm(addr(an[r * dim]), addr<float const?>(av[r * dim]), addr<float const?>(w[0]), int64(dim), EPS)
            }
        }
        for (i in range(total)) {
            want_x[i] = (xv[i] + (pre ? an[i] : av[i])) * ascale
            plain_x[i] = (xv[i] + av[i]) * ascale
        }
        unsafe {
            for (r in range(nrows)) {
                rmsnorm(addr(want_y[r * dim]), addr<float const?>(want_x[r * dim]), addr<float const?>(w[dim]), int64(dim), EPS)
            }
        }
        var ka = GkAddRmsArgs(dim = uint(dim), add_on = 1u, eps = EPS, ascale = ascale)
        var inscope wnorm <- [for (i in range(dim)); w[dim + i]]
        let bx = mc |> io_(xv)
        let ba = mc |> in_(av)
        let bw = pre ? mc |> in_(w) : mc |> in_(wnorm)
        let by = mc |> out_words(total, PAD_SENTINEL)
        let bh = mc |> out_words(total, float16(PAD_SENTINEL))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let (x, a, w1, y, yh) = (mc.buf[bx], mc.buf[ba], mc.buf[bw], mc.buf[by], mc.buf[bh])
            if (window) {   //! the window's builders: the same kernels at 256 lanes a row
                if (stamp == ArStamp.plain) {
                    stamp_run(wb, pso) {
                        invoke(wb.enc, enc, x, a, w1, y, ka, int64(nrows))
                    }
                } elif (stamp == ArStamp.plain_hx) {
                    stamp_run(wh, pso) {
                        invoke(wh.enc, enc, x, a, w1, y, yh, ka, int64(nrows))
                    }
                } elif (stamp == ArStamp.pre) {
                    stamp_run(wp, pso) {
                        invoke(wp.enc, enc, x, a, w1, y, ka, int64(nrows))
                    }
                } elif (stamp == ArStamp.pre_hx) {
                    stamp_run(wph, pso) {
                        invoke(wph.enc, enc, x, a, w1, y, yh, ka, int64(nrows))
                    }
                } else {
                    stamp_run(wa, pso) {
                        invoke(wa.enc, enc, x, a, w1, ka, int64(nrows))
                    }
                }
            } elif (wide) {   //! the decode rows' builders past the slab: the same kernels at 1024 lanes a row
                if (stamp == ArStamp.plain) {
                    stamp_run(lb, pso) {
                        invoke(lb.enc, enc, x, a, w1, y, ka, int64(nrows))
                    }
                } elif (stamp == ArStamp.plain_hx) {
                    stamp_run(lh, pso) {
                        invoke(lh.enc, enc, x, a, w1, y, yh, ka, int64(nrows))
                    }
                } elif (stamp == ArStamp.pre) {
                    stamp_run(lp, pso) {
                        invoke(lp.enc, enc, x, a, w1, y, ka, int64(nrows))
                    }
                } elif (stamp == ArStamp.pre_hx) {
                    stamp_run(lph, pso) {
                        invoke(lph.enc, enc, x, a, w1, y, yh, ka, int64(nrows))
                    }
                } else {
                    stamp_run(la, pso) {
                        invoke(la.enc, enc, x, a, w1, ka, int64(nrows))
                    }
                }
            } elif (stamp == ArStamp.plain) {
                if (single) {   //! the single-row builder's one threadgroup
                    stamp_run(s1, pso) {
                        invoke(s1.enc, enc, x, a, w1, y, ka)
                    }
                } else {
                    stamp_run(sb, pso) {
                        invoke(sb.enc, enc, x, a, w1, y, ka, int64(nrows))
                    }
                }
            } elif (stamp == ArStamp.plain_hx) {
                stamp_run(sh, pso) {
                    invoke(sh.enc, enc, x, a, w1, y, yh, ka, int64(nrows))
                }
            } elif (stamp == ArStamp.pre) {
                if (single) {
                    stamp_run(p1, pso) {
                        invoke(p1.enc, enc, x, a, w1, y, ka)
                    }
                } else {
                    stamp_run(pb, pso) {
                        invoke(pb.enc, enc, x, a, w1, y, ka, int64(nrows))
                    }
                }
            } elif (stamp == ArStamp.pre_hx) {
                stamp_run(ph, pso) {
                    invoke(ph.enc, enc, x, a, w1, y, yh, ka, int64(nrows))
                }
            } elif (single) {
                stamp_run(a1, pso) {
                    invoke(a1.enc, enc, x, a, w1, ka)
                }
            } else {
                stamp_run(ab, pso) {
                    invoke(ab.enc, enc, x, a, w1, ka, int64(nrows))
                }
            }
        }
        return if (!ran)
        check_buf(t, "{tag} x", mc.buf[bx], want_x, BAR_TIGHT, Shape(row_width = dim))
        t |> success(moved_off(want_x, xv, 0, BAR_TIGHT) && moved_off(want_x, xv, total - 1, BAR_TIGHT),
            "{tag} x in place: the first row's first column and the last row's last column moved off x")
        if (stamp == ArStamp.pre_add) {
            var inscope untouched <- [for (_i in range(total)); PAD_SENTINEL]
            check_buf(t, "{tag} y untouched", mc.buf[by], untouched, BAR_EXACT, Shape(row_width = dim))
        } else {
            check_buf(t, "{tag} y", mc.buf[by], want_y, BAR_TIGHT, Shape(row_width = dim))
        }
        if (stamp == ArStamp.plain_hx || stamp == ArStamp.pre_hx) {
            check_hx_narrow(t, "{tag} y twin", mc.buf[bh], mc.buf[by], total, total)
        }
        if (pre) {
            var inscope got <- buf_download(mc.buf[bx], total, type<float>)
            t |> success(check_count(got, plain_x, BAR_TIGHT) > 0, "{tag}: the rows read off the plain step's (the partner is normed)")
        }
    }
}

let private QKN_V_NONE = 0
let private QKN_V_FK = 1     //! the k groups also write V: the raw k row under its rms (a layer with no v plane)
let private QKN_V_NORM = 2   //! nk more groups norm the V rows in place, weightless (gemma-4's v-norm)

// per-head QK-norm: vfusion=false is the in-place decode shape (soffe == koffe), vfusion=true
// the no-wv form (reads the pre-norm K slice, writes the v segment); `vmode` the V arms of the in-place shape
def private qk_norm_gate(t : T?; var dev, queue; hs, nq, nk, nrows : int; vfusion : bool; vmode : int = QKN_V_NONE) {
    let tag = "qk_norm hs={hs} nq={nq} nk={nk} rows={nrows} vfusion={vfusion} vmode={vmode}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_qk_norm)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let qd = nq * hs
        let kvd = nk * hs
        let rstride = qd + 2 * kvd
        let soffe = qd                          // K region read base
        let koffe = vfusion ? qd + kvd : qd     // write base: v segment under fusion, in-place otherwise
        var inscope xv, w : array<float>
        xv |> resize(nrows * rstride)
        w |> resize(2 * hs)
        for (i in range(nrows * rstride)) {
            xv[i] = 0.11 * float(i % 47) - 2.5
        }
        for (i in range(2 * hs)) {
            w[i] = 0.5 + 0.04 * float(i % 19)
        }
        var inscope want := xv
        var inscope ones <- [for (_i in range(hs)); 1.0]
        let vbase = qd + kvd
        for (r in range(nrows)) {
            for (tg2 in range(nq + nk)) {
                let isK = tg2 >= nq
                let h = isK ? tg2 - nq : tg2
                let rbase = r * rstride + (isK ? soffe : 0) + h * hs
                let wbase = r * rstride + (isK ? koffe : 0) + h * hs
                unsafe {
                    rmsnorm(addr(want[wbase]), addr<float const?>(xv[rbase]), addr<float const?>(w[isK ? hs : 0]), int64(hs), EPS)
                }
            }
            for (h in range(nk)) {
                let vrow = r * rstride + vbase + h * hs
                if (vmode == QKN_V_FK) {
                    unsafe {
                        rmsnorm(addr(want[vrow]), addr<float const?>(xv[r * rstride + soffe + h * hs]), addr<float const?>(ones[0]), int64(hs), EPS)
                    }
                } elif (vmode == QKN_V_NORM) {
                    unsafe {
                        rmsnorm(addr(want[vrow]), addr<float const?>(xv[vrow]), addr<float const?>(ones[0]), int64(hs), EPS)
                    }
                }
            }
        }
        let bx = mc |> io_(xv)
        let bw = mc |> in_(w)
        var ka = qk_norm_args(uint(nq), uint(nk), uint(hs), uint(rstride), uint(soffe), uint(koffe), uint(hs), EPS)
        ka.vfk = vmode == QKN_V_FK ? 1u : 0u
        ka.vnorm = vmode == QKN_V_NORM ? 1u : 0u
        ka.vbase = uint(vbase)
        let ngroups = nq + nk + (vmode == QKN_V_NORM ? nk : 0)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bx], mc.buf[bx], mc.buf[bw], ka, int64(ngroups), int64(nrows))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bx], want, BAR_TIGHT, Shape(row_width = rstride, head_width = hs))
    }
}

//! one in-place two-input activation stamp `st` (a `stamp_of` of its g, u, total builder) against `oracle`, which rewrites `want` - a copy of g - from g and u
def private ew2_act_gate(t : T?; var dev, queue; name : string; st; total : int;
                         oracle : block<(var want : array<float>; g, u : array<float>) : void>) {
    let tag = "{name} total={total}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope g, u : array<float>
        g |> resize(total)
        u |> resize(total)
        for (i in range(total)) {
            g[i] = 0.21 * float(i % 43) - 4.3
            u[i] = 0.17 * float(i % 23) - 1.9
        }
        var inscope want := g
        invoke(oracle, want, g, u)
        let bg = mc |> io_(g)
        let bu = mc |> in_(u)
        let btot = mc |> in_plain([uint(total)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bg], 0ul, mc.buf[bu], 0ul, mc.buf[btot], int64(total))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bg], want, BAR_TIGHT, FLAT_SHAPE)
    }
}

//! The CPU's f16-table GEGLU-quick on the shared stamp with the gemma4v bounds fused: at open bounds the kernel's binary16 round
//! trips land on the table values (BAR_TIGHT: the exp identity's rounding parts from the table's tanh by under a tenth of an f16 ulp);
//! at tight bounds the output moves (the control).
def private geglu_gate(t : T?; var dev, queue; total, ff : int) {
    let tag = "geglu_quick total={total}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_geglu_quick)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope g <- [for (i in range(total)); 0.21 * float(i % 43) - 4.3]
        var inscope u <- [for (i in range(total)); 0.17 * float(i % 23) - 1.9]
        var inscope want := g
        geglu_quick_lut_rows(want, g, u, int64(ff), int64(total / ff))
        var inscope tight : array<float>
        tight |> resize(total)
        for (i in range(total)) {
            tight[i] = clamp(gelu_quick_lut_f32(clamp(g[i], -1.0, 1.5)) * clamp(u[i], -0.5, 0.75), -0.3, 0.4)
        }
        let bg = mc |> io_(g)
        let bu = mc |> in_(u)
        var ka = GkGegluArgs(nelem = uint(total), glo = -1e30, ghi = 1e30, ulo = -1e30, uhi = 1e30, dlo = -1e30, dhi = 1e30)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bg], mc.buf[bu], ka, int64((total + 3) / 4))
            }
        }
        return if (!ran)
        t |> success(mismatch_exact(want, g) > 0, "{tag}: the reference moves off the input")
        check_buf(t, tag, mc.buf[bg], want, BAR_TIGHT, FLAT_SHAPE)
        mc |> plane_upload(bg, g)
        var kt = GkGegluArgs(nelem = uint(total), glo = -1.0, ghi = 1.5, ulo = -0.5, uhi = 0.75, dlo = -0.3, dhi = 0.4)
        let ran2 = mc |> cell_record(t, "{tag} bounds") $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bg], mc.buf[bu], kt, int64((total + 3) / 4))
            }
        }
        return if (!ran2)
        check_buf(t, "{tag} bounds", mc.buf[bg], tight, BAR_TIGHT, FLAT_SHAPE)
        var apart = 0
        for (a, b in tight, want) {
            apart += abs(a - b) > 1e-4 ? 1 : 0
        }
        t |> success(apart > total / 4, "{tag}: the bounds move the rows ({apart} of {total}) - the control")
    }
}

// ===== the gemma4v tower primitives =====

// clamp: dst = clamp(src, lo, hi) with the bounds read off a clamp record in a blob-shaped buffer
// (`side` picks the input or output pair); exact vs the CPU clamp, the pad sentinel untouched.
let private CLAMP_IN = 0    // the record's input pair (imin, imax)
let private CLAMP_OUT = 1   // its output pair (omin, omax)

def private clamp_gate(t : T?; var dev, queue; total : int; side : int; inplace : bool) {
    let tag = "clamp total={total} {side == CLAMP_IN ? "in" : "out"} inplace={inplace}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_clamp_rows)
        let sc = stamp_of(@@enc_clamp_copy)
        var pso = inplace ? (mc |> keep_stamp(st, err)) : (mc |> keep_stamp(sc, err))
        return if (!pso_ok(t, tag, pso, err))
        var inscope src : array<float>
        src |> resize(total)
        for (i in range(total)) {
            src[i] = 0.37 * float(i % 97) - 17.0   // -17 .. 18.5
        }
        // a record like the tower's: imin imax omin omax active, sitting past some junk floats
        var inscope rec <- [0.0, 0.0, 0.0, -6.0, 5.0, -2.5, 9.25, 1.0]
        let lo = side == CLAMP_IN ? rec[3] : rec[5]
        let hi = side == CLAMP_IN ? rec[4] : rec[6]
        var inscope want : array<float>
        want |> resize(total + 16)
        for (i in range(total + 16)) {
            want[i] = i < total ? clamp(src[i], lo, hi) : PAD_SENTINEL
        }
        if (inplace) {
            want |> resize(total)
        }
        let bs = mc |> io_(src)
        let bd = inplace ? bs : (mc |> out_words(total + 16, PAD_SENTINEL))
        var ka = GkClampArgs(nelem = uint(total), lo = lo, hi = hi, scale = 1.0)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            if (inplace) {
                stamp_run(st, pso) {
                    invoke(st.enc, enc, mc.buf[bs], ka, int64((total + 3) / 4))
                }
            } else {
                stamp_run(sc, pso) {
                    invoke(sc.enc, enc, mc.buf[bs], mc.buf[bd], ka, int64((total + 3) / 4))
                }
            }
        }
        return if (!ran)
        t |> success(mismatch_exact(subarray(want, range(total)), src) > 0, "{tag}: the reference moves off the input")
        check_buf(t, tag, mc.buf[bd], want, BAR_BITS, FLAT_SHAPE)
    }
}

//! The head restride on the shared template's two Metal stamps: the pad writes the tile panel [npos x heads x hsp] off the compact
//! rows with zero lanes past hs and the output past the panel keeps its sentinel; the unpad reads the compact rows back off a
//! padded panel. Both bit for bit against the host walk.
def private head_restride_gate(t : T?; var dev, queue; npos, n_head, hs, hsp : int) {
    let tag = "head_restride npos={npos} heads={n_head} {hs}->{hsp}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sp = stamp_of(@@enc_head_pad)
        let su = stamp_of(@@enc_head_unpad)
        var pso_p = mc |> keep_stamp(sp, err)
        return if (!pso_ok(t, "{tag} pad", pso_p, err))
        var pso_u = mc |> keep_stamp(su, err)
        return if (!pso_ok(t, "{tag} unpad", pso_u, err))
        let d = n_head * hs
        let total_p = npos * n_head * hsp
        var inscope src : array<float>
        src |> resize(npos * d)
        for (i in range(length(src))) {
            src[i] = 0.31 * float(i % 89) - 13.0
        }
        var inscope want_p : array<float>
        want_p |> resize(total_p + 16)
        for (i in range(total_p + 16)) {
            if (i >= total_p) {
                want_p[i] = PAD_SENTINEL   // the pad sentinel
            } else {
                let lane = i % hsp
                let hp = i / hsp
                want_p[i] = lane < hs ? src[hp * hs + lane] : 0.0
            }
        }
        var ka = GkRestrideArgs(rows = uint(npos), rows_pad = uint(npos), nheads = uint(n_head), hs = uint(hs), hsp = uint(hsp), sstride = uint(d), soff = 0u, boff = 0u)
        let bs = mc |> in_(src)
        let bp = mc |> out_words(total_p + 16, PAD_SENTINEL)
        let bc = mc |> out_words(npos * d, PAD_SENTINEL)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(sp, pso_p) {
                invoke(sp.enc, enc, mc.buf[bs], mc.buf[bp], ka, int64(total_p))
            }
            metal_memory_barrier(enc)
            stamp_run(su, pso_u) {
                invoke(su.enc, enc, mc.buf[bp], mc.buf[bc], ka, int64(total_p))
            }
        }
        return if (!ran)
        check_buf(t, "{tag} pad", mc.buf[bp], want_p, BAR_BITS, Shape(row_width = hsp))
        check_buf(t, "{tag} unpad", mc.buf[bc], src, BAR_BITS, Shape(row_width = hs))
    }
}

// two-axis NEOX rope over token-major rows vs the CPU rope_neox_2d_rows on the same tables (the
// kernel reads the four tables packed per row as [cx|sx|cy|sy]); approx bar (fma ordering).
def private rope2d_gate(t : T?; var dev, queue; npos, n_head, hs : int) {
    let d = n_head * hs
    let pairs = hs / 4   // rotated pairs per axis, one packed table row
    let tag = "rope2d npos={npos} heads={n_head} hs={hs}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_rope2d)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope pos_x, pos_y : array<int64>
        pos_x |> resize(npos)
        pos_y |> resize(npos)
        for (i in range(npos)) {
            pos_x[i] = int64(i % 7)
            pos_y[i] = int64(i / 7)
        }
        var inscope cx, sx, cy, sy, no_ff : array<float>
        build_rope_tabs_rows(cx, sx, 100.0, 1.0, 1.0, no_ff, false, pos_x, int64(npos), int64(hs / 2))
        build_rope_tabs_rows(cy, sy, 100.0, 1.0, 1.0, no_ff, false, pos_y, int64(npos), int64(hs / 2))
        var inscope x : array<float>
        x |> resize(npos * d)
        for (i in range(npos * d)) {
            x[i] = 0.13 * float(i % 29) - 1.7
        }
        var inscope want := x
        rope_neox_2d_rows(want, int64(npos), int64(n_head), int64(hs), cx, sx, cy, sy)
        var inscope tabs : array<float>
        tabs |> resize(npos * 4 * pairs)
        for (r in range(npos)) {
            for (j in range(pairs)) {
                tabs[r * 4 * pairs + j] = cx[r * pairs + j]
                tabs[r * 4 * pairs + pairs + j] = sx[r * pairs + j]
                tabs[r * 4 * pairs + 2 * pairs + j] = cy[r * pairs + j]
                tabs[r * 4 * pairs + 3 * pairs + j] = sy[r * pairs + j]
            }
        }
        let total = npos * n_head * pairs
        let bx = mc |> io_(x)
        let btabs = mc |> in_(tabs)
        var ka = GkRope2dArgs(nheads = uint(n_head), hs = uint(hs), rows = uint(npos))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bx], mc.buf[btabs], ka, int64(total))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bx], want, BAR_TIGHT, Shape(row_width = d, head_width = hs))
    }
}

// LayerNorm w+b vs the shipped CPU layernorm (dasllama_audio) — the tower/embedder norm.
// The bias fixture keeps |b| >= 0.1 so a bias-blind kernel cannot pass.
def private layernorm_gate(t : T?; var dev, queue; dim, nrows : int; eps : float; inplace : bool) {
    let tag = "layernorm dim={dim} nrows={nrows} eps={eps} inplace={inplace}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_ln)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope x, w, b : array<float>
        x |> resize(nrows * dim)
        w |> resize(dim)
        b |> resize(dim)
        for (i in range(nrows * dim)) {
            x[i] = 0.23 * float(i % 31) - 3.1
        }
        if (nrows > 0 && dim > 0) {
            for (i in range(dim)) {   // one constant row exercises the zero-variance eps path
                x[(nrows - 1) * dim + i] = 1.75
            }
        }
        for (i in range(dim)) {
            w[i] = 0.5 + 0.04 * float(i % 13)
            b[i] = -0.7 + 0.05 * float(i % 17)
        }
        var inscope want : array<float>
        want |> resize(nrows * dim)
        unsafe {
            for (r in range(nrows)) {
                layernorm(addr(want[r * dim]), addr < float const? >(x[r * dim]),
                    addr < float const? >(w[0]), addr < float const? >(b[0]), int64(dim), eps)
            }
        }
        var inscope wn <- clone_to_move(w)
        wn |> push_from(b)
        let bx = mc |> io_(x)
        let bwn = mc |> in_(wn)
        let by = inplace ? bx : (mc |> out_(nrows * dim))
        var ka = GkPostAddLnArgs(d = uint(dim), rows = uint(nrows), woff = 0u, boff = 0u, eps = eps, ln_on = 1u, lnoff = 0u, lnboff = uint(dim), ascale = 0.0, xboff = 0u)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bx], mc.buf[by], mc.buf[bwn], ka, int64(nrows))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_TIGHT, Shape(row_width = dim))
    }
}

// The two FORM-MATCHED tower GELUs vs their shipped CPU flavors on the same fixture. The LUT
// flavor runs the CPU's own clamps + f16 round-trips in kernel (bar = one f16 ulp at the range
// edge, tie flips only); the erf flavor's A&S polynomial sits within ~1e-5 of the CPU's
// double-precision erf. Saturation/NaN probes ride the tail slots of every arm.
def private gelu_flavor_gate(t : T?; var dev, queue; total : int; lut : bool) {
    let tag = "gelu_{lut ? "lut" : "erf"} total={total}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_act_rows)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope g : array<float>
        g |> resize(total)
        for (i in range(total)) {
            g[i] = 0.21 * float(i % 43) - 4.3
        }
        if (total >= 10) {   // the saturation + zero probes ride the tail slots; +-70000 reach the LUT form's +-10 clamps, where the
            g[total - 8] = 70000.0      // unclamped tanh form overflows to inf and NaN
            g[total - 9] = -70000.0
            g[total - 1] = 50.0
            g[total - 2] = -50.0
            g[total - 3] = 100.0
            g[total - 4] = -100.0
            g[total - 5] = 0.0
            g[total - 6] = 1e-30
            g[total - 7] = -1e-30
        }
        var inscope want := g
        if (lut) {
            gelu_tanh_lut(want, int64(total))
        } else {
            gelu_erf(want, int64(total))
        }
        let bg = mc |> io_(g)
        var ka = GkBiasActArgs(d = 0u, nelem = uint(total), boff = 0u, act = lut ? BIAS_ACT_GELU_TANH : BIAS_ACT_GELU_ERF)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bg], ka, int64((total + 3) / 4))
            }
        }
        return if (!ran || total < 8)
        // LUT: one f16 ulp at |g|~10 (RNE tie flips between the tanh and exp-identity evals);
        // erf: the CPU's f32 NR erfc fit against the shader's evaluation of the same fit - a few ulp apart
        check_buf(t, "{tag}: form-matched inside the flavor bar", mc.buf[bg], want, Bar(abs_floor = lut ? 1e-2 : 1e-5), FLAT_SHAPE)
        var inscope back <- mc |> plane_run(bg)
        t |> success(back[total - 1] == 50.0 && back[total - 3] == 100.0, "{tag}: positive saturation exact")
        t |> success(back[total - 2] == 0.0 && back[total - 4] == 0.0, "{tag}: negative saturation exact")
        t |> success(nan_count(back) == 0, "{tag}: no NaN anywhere")
    }
}

// The form-delta cell: the analytic tanh-GELU vs the two shipped CPU flavors — the measured
// per-element distances whose 32-layer coherent amplification (~4e-2 rel_l2 on qwen2audio)
// is WHY the GPU ships form-matched flavors instead of one substituted form.
def private gelu_form_delta(t : T?) {
    let n = 65536
    var xs : array<float>
    xs |> resize(n)
    for (i in range(n)) {
        xs[i] = -10.0 + 20.0 * float(i) / 65535.0
    }
    var an := xs
    var lut := xs
    var erfv := xs
    gelu(an, int64(n))             // the analytic tanh form (the decode GELU)
    gelu_tanh_lut(lut, int64(n))   // the SHIPPED whisper flavor (f16-LUT round trip)
    gelu_erf(erfv, int64(n))       // the SHIPPED tower flavor (exact erf)
    var max_lut = 0.0
    var max_erf = 0.0
    for (i in range(n)) {
        max_lut = max(max_lut, nan_wide_diff(an[i], lut[i]))
        max_erf = max(max_erf, nan_wide_diff(an[i], erfv[i]))
    }
    to_log(LOG_INFO, "gelu_form_delta over [-10,10]: |analytic-lut| max {max_lut}, |analytic-erf| max {max_erf}\n")
    // measured 3.90625e-3 = the f16 HALF-ULP at the range edge (|x|~10, spacing 2^-7): the LUT
    // quantizes its INPUT, so the delta is absolute half-ulp * gelu' ~ 1, not relative
    t |> success(max_lut <= 4.5e-3, "gelu analytic-vs-LUT substitution bounded (measured {max_lut})")
    t |> success(max_erf <= 1e-3, "gelu analytic-vs-erf substitution bounded (measured {max_erf})")
    delete xs
    delete an
    delete lut
    delete erfv
}

//! The HX twin's compare: `bh` holds the RNE narrow of each value the same thread stored to `bf`, the sentinel past `live`.
//! `weighted` off: a ones vector against the weightless CPU norm (gemma4uv's idiom); `hx`: MetalRmsNormHX, its f16 twin the RNE narrow of the f32 store.
enum RmsStamp {
    rows   //! MetalRmsNorm, the rows form: one 256-lane threadgroup a row
    hx     //! MetalRmsNormHX, its f16 twin the RNE narrow of the f32 store
    tw     //! the tower seam's RMS arm (`MetalTwRms`, add off), out of place and in place
}

def private rms_gate(t : T?; var dev, queue; dim, nrows : int; eps : float; weighted : bool; stamp : RmsStamp) {
    let hx = stamp == RmsStamp.hx
    let tw = stamp == RmsStamp.tw
    let tag = "rms{hx ? "_hx" : (tw ? "_tw" : "")}{weighted ? "" : "_weightless"} dim={dim} nrows={nrows}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sh = stamp_of(@@pf_enc_rms_hx)
        let sp = stamp_of(@@pf_enc_rms)
        let st = stamp_of(@@enc_tw_rms)
        var pso = hx ? (mc |> keep_stamp(sh, err)) : (tw ? (mc |> keep_stamp(st, err)) : (mc |> keep_stamp(sp, err)))
        return if (!pso_ok(t, tag, pso, err))
        var inscope x, w : array<float>
        x |> resize(nrows * dim)
        w |> resize(dim)
        for (i in range(nrows * dim)) {
            x[i] = 0.19 * float(i % 37) - 2.9
        }
        for (i in range(dim)) {
            w[i] = weighted ? 0.5 + 0.01 * float(i % 7) : 1.0
        }
        var inscope want := x
        if (weighted) {
            unsafe {
                for (r in range(nrows)) {
                    rmsnorm(addr(want[r * dim]), addr<float const?>(x[r * dim]), addr<float const?>(w[0]), int64(dim), eps)
                }
            }
        } else {
            rms_rows_weightless(want, int64(dim), int64(nrows), eps)
        }
        let bx = mc |> in_(x)
        let bw = mc |> in_(w)
        let by = mc |> out_(nrows * dim)
        let byh = mc |> out_words(nrows * dim, float16(PAD_SENTINEL))
        let bdim = mc |> in_plain([uint(dim)])
        let beps = mc |> in_plain([eps])
        var ka = gk_rms_args(uint(dim), uint(nrows), eps, 0u)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let (px, pw, py, pd, pe) = (mc.buf[bx], mc.buf[bw], mc.buf[by], mc.buf[bdim], mc.buf[beps])
            if (hx) {
                stamp_run(sh, pso) {
                    invoke(sh.enc, enc, px, 0ul, pw, py, pd, pe, mc.buf[byh], int64(nrows))
                }
            } elif (tw) {
                stamp_run(st, pso) {
                    invoke(st.enc, enc, px, py, pw, ka, int64(nrows))
                }
            } else {
                stamp_run(sp, pso) {
                    invoke(sp.enc, enc, px, 0ul, pw, py, pd, pe, int64(nrows))
                }
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, tw ? lead_poisoned(BAR_APPROX, want) : BAR_TIGHT, Shape(row_width = dim))
        if (hx) {
            check_hx_narrow(t, "{tag} hx", mc.buf[byh], mc.buf[by], nrows * dim, nrows * dim)
        }
        if (tw) {
            let bxi = mc |> io_(x)
            let ran_in = mc |> cell_record(t, "{tag} in place") $(enc : MetalComputeEncoder?) {
                stamp_run(st, pso) {
                    invoke(st.enc, enc, mc.buf[bxi], mc.buf[bxi], mc.buf[bw], ka, int64(nrows))
                }
            }
            return if (!ran_in)
            check_buf(t, "{tag} in place", mc.buf[bxi], want, BAR_APPROX, Shape(row_width = dim))
            t |> success(moved_off(want, x, 0, BAR_APPROX), "{tag} in place: the rows moved off x")
        }
    }
}

//! HX: g the base combine, gh its RNE narrow; TOTB: a launch over the padded bound writes nothing past totb[0] * row_elems; unbounded is HX at rows == bound_rows.
def private ew2_hx_gate(t : T?; var dev, queue; geglu, hx, bounded : bool; rows, row_elems, bound_rows : int) {
    let tag = "{geglu ? "geglu" : "swiglu"}{hx ? "_hx" : ""}{bounded ? "_b" : ""} rows={rows} elems={row_elems} bound={bound_rows}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let shx = geglu ? stamp_of(@@enc_geglu_hx) : stamp_of(@@enc_swiglu_hx)   //! the unbounded arms are the HX twins
        let shb = geglu ? stamp_of(@@enc_geglu_hxb) : stamp_of(@@enc_swiglu_hxb)
        let sb = geglu ? stamp_of(@@enc_geglu_b) : stamp_of(@@enc_swiglu_b)
        var pso = !bounded ? (mc |> keep_stamp(shx, err)) : (hx ? (mc |> keep_stamp(shb, err)) : (mc |> keep_stamp(sb, err)))
        return if (!pso_ok(t, tag, pso, err))
        let total = bound_rows * row_elems
        let live = rows * row_elems
        var inscope sg, su : array<float>
        sg |> resize(total)
        su |> resize(total)
        for (k in range(total)) {
            sg[k] = 0.21 * float(k % 43) - 4.3
            su[k] = 0.31 * float(k % 17) - 2.5
        }
        var inscope want := sg
        if (geglu) {
            geglu(want, su, int64(live))   // the tanh form; the GPU's exp identity agrees inside the approx bar
        } else {
            swiglu(want, su, int64(live))
        }
        let bsg = mc |> io_(sg)
        let bsu = mc |> in_(su)
        let btot = mc |> in_plain([uint(total)])
        let bgh = mc |> out_words(total, float16(PAD_SENTINEL))
        // the row count sits at the bind offset, past a poison word - the basep[ne] shape
        let btb = mc |> in_plain([0xFFFFFFFFu, uint(rows)])
        let btm = mc |> in_plain([uint(row_elems)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let (g, u, tot, gh, tb, tm) = (mc.buf[bsg], mc.buf[bsu], mc.buf[btot], mc.buf[bgh], mc.buf[btb], mc.buf[btm])
            if (!bounded) {
                stamp_run(shx, pso) {
                    invoke(shx.enc, enc, g, 0ul, u, 0ul, tot, gh, int64(total))
                }
            } elif (hx) {   // the bound row count sits one word into its plane
                stamp_run(shb, pso) {
                    invoke(shb.enc, enc, g, 0ul, u, 0ul, tot, gh, tb, 4ul, tm, int64(total))
                }
            } else {
                stamp_run(sb, pso) {
                    invoke(sb.enc, enc, g, 0ul, u, 0ul, tot, tb, 4ul, tm, int64(total))
                }
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bsg], want, lead_poisoned(BAR_TIGHT, want), Shape(row_width = row_elems))
        if (hx) {
            check_hx_narrow(t, "{tag} hx", mc.buf[bgh], mc.buf[bsg], total, live)
        }
    }
}

// The gemma4uv 2-axis position add — bit-EXACT vs the CPU's (row + ex) + ey order; the
// split-exponent fixture makes any reassociation visible, the non-square grid any axis swap.
def private pos_add_gate(t : T?; var dev, queue; npos, dim, ncols, pos_entries : int) {
    let tag = "posadd2d npos={npos} ncols={ncols}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_posadd2d)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let total = npos * dim
        var inscope x, tbl : array<float>
        x |> resize(total)
        tbl |> resize(2 * pos_entries * dim)
        for (i in range(total)) {
            x[i] = 1.0e3 + 0.37 * float(i % 29)          // large exponent
        }
        for (i in range(pos_entries * dim)) {
            tbl[i] = 1.0e-3 * float(i % 41 + 1)          // x-table rows: tiny exponent
            tbl[pos_entries * dim + i] = 9.0e2 + 0.21 * float(i % 19)   // y-table rows: large again
        }
        var inscope want <- pos_add_2d_ref(x, tbl, npos, dim, ncols, pos_entries)
        let bx = mc |> io_(x)
        let btbl = mc |> in_(tbl)
        var pa = GkPosAdd2DArgs(dim = uint(dim), ncols = uint(ncols), pos_entries = uint(pos_entries), total = uint(total), tboff = 0u)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bx], mc.buf[btbl], pa, int64(total))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bx], want, BAR_BITS, Shape(row_width = dim))
    }
}

//! the patch im2col stamp bit-exact vs the CPU `im2col_rgb_patches`: a non-square canvas, a padded stride over a sentinel, the pixel map, a poisoned control
def private patch_im2col_gate(t : T?; var dev, queue; w, h, p, pad : int; scale, shift : float) {
    let tag = "patch_im2col {w}x{h} p={p} pad={pad} scale={scale}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_tw_patch_im2col)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let n_cols = w / p
        let npos = n_cols * (h / p)
        let row_dim = 3 * p * p + pad
        let total = (npos + 1) * row_dim   //! one pad row past the patches
        var inscope planes <- [for (i in range(w * h * 3)); float((i * 37) % 251 - 125) * 0.007]
        var inscope mapped <- [for (v in planes); v * scale + shift]
        var inscope want : array<float>
        let got_rows = im2col_rgb_patches(mapped, int64(w), int64(h), int64(p), want, int64(row_dim))
        t |> equal(got_rows, int64(npos), "{tag}: the CPU im2col's row count")
        want |> resize(total)
        let bsrc = mc |> in_(planes)
        let bdst = mc |> out_words(total, -7.0)
        var pa = GkPatchIm2colArgs(w = uint(w), p = uint(p), row_dim = uint(row_dim), npos = uint(npos), total = uint(total), scale = scale, shift = shift)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bsrc], mc.buf[bdst], pa, int64(total))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bdst], want, lead_poisoned(BAR_BITS, want), Shape(row_width = row_dim))
    }
}

//! the qwen3v stem assemble stamp bit-exact vs the CPU (crow + bp) + prow order on an even pw x ph grid, the merge walk told apart from the natural order
def private q3v_stem_gate(t : T?; var dev, queue; pw, ph, dim : int) {
    let tag = "q3v_stem pw={pw} ph={ph} dim={dim}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_q3v_stem)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let npos = pw * ph
        let total = npos * dim
        let boff = 5
        let poff = 3
        var inscope xn <- [for (i in range(total)); 1.0e3 + 0.37 * float(i % 29)]
        var inscope b <- [for (i in range(boff + dim)); 1.0e-3 * float(i % 41 + 1)]
        var inscope pos <- [for (i in range(poff + total)); 9.0e2 + 0.21 * float(i % 19)]
        var inscope want : array<float>
        want |> resize(total)
        var moved = 0
        for (r in range(npos)) {
            let src = int(q3v_reorder_src(int64(r), int64(pw)))
            moved += src != r ? 1 : 0
            for (i in range(dim)) {
                want[r * dim + i] = (xn[src * dim + i] + b[boff + i]) + pos[poff + src * dim + i]
            }
        }
        t |> success(moved > npos / 2, "{tag}: the merge walk moves most rows off the natural order ({moved} of {npos})")
        let bxn = mc |> in_(xn)
        let bb = mc |> in_(b)
        let bpos = mc |> in_(pos)
        let bx = mc |> out_(total)
        var pa = GkStemAsmArgs(dim = uint(dim), pw = uint(pw), total = uint(total), boff = uint(boff), poff = uint(poff))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bxn], mc.buf[bb], mc.buf[bpos], mc.buf[bx], pa, int64(total))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bx], want, BAR_BITS, Shape(row_width = dim))
    }
}

//! the whisper decoder's K/V store into the resident f16 plane, bit-exact vs the CPU walk: `ta` rows at `t0` of a `tstride` slab,
//! the bias folded where `hasb`, heads picked at column `soff_cols` of `src_stride`-wide rows; four finite source rows past `ta`
//! so a thread past the total that wrote lands on a sentinel slot; the source's last read element poisoned the control
def private wdec_kv_h_gate(t : T?; var dev, queue; ta, dim, hh : int; t0, tstride : int; hasb : bool; soff_cols : int = 0; src_stride : int = 0) {
    let tag = "wdec_kv f16 ta={ta} dim={dim} hh={hh} t0={t0} tstride={tstride} hasb={hasb} soff={soff_cols} sstride={src_stride}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sh = stamp_of(@@enc_wdec_kv_h)
        var pso = mc |> keep_stamp(sh, err)
        return if (!pso_ok(t, tag, pso, err))
        let guard_rows = 4
        let hs = dim / hh
        let sstride = src_stride > 0 ? src_stride : dim
        let total = ta * dim
        let sentinel = -555.0
        var inscope src <- [for (i in range((ta + guard_rows) * sstride)); 0.5 * float(i % 89) - 11.0]
        var inscope psrc := src
        psrc[(ta - 1) * sstride + soff_cols + dim - 1] += 64.0
        var inscope bias <- [for (i in range(dim)); 0.125 * float(i % 13) - 0.5]
        let slab = hh * tstride * hs
        var inscope want <- [for (_i in range(slab)); sentinel]
        for (h in range(hh)) {
            for (tt in range(ta)) {
                for (j in range(hs)) {
                    let v = src[tt * sstride + soff_cols + h * hs + j] + (hasb ? bias[h * hs + j] : 0.0)
                    want[h * tstride * hs + (t0 + tt) * hs + j] = float(float16(v))
                }
            }
        }
        let bsrc = mc |> in_(src)
        let bpsrc = mc |> in_(psrc)
        let bvx = mc |> out_words(slab, float16(sentinel))
        let bpvx = mc |> out_words(slab, float16(sentinel))
        let bb = mc |> in_(bias)
        var ka = GkWdecKvArgs(rows = uint(ta), sstride = uint(sstride), soff = uint(soff_cols), nheads = uint(hh), tstride = uint(tstride), p0 = uint(t0),
            dst_off = 0u, boff = 0u, bias_on = hasb ? 1u : 0u, hs = uint(hs))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(sh, pso) {
                invoke(sh.enc, enc, mc.buf[bsrc], mc.buf[bvx], mc.buf[bb], ka, int64(total))
                invoke(sh.enc, enc, mc.buf[bpsrc], mc.buf[bpvx], mc.buf[bb], ka, int64(total))
            }
        }
        return if (!ran)
        check_buf_h(t, tag, mc.buf[bvx], want, BAR_BITS, Shape(row_width = hs))
        var inscope phalves <- buf_download(mc.buf[bpvx], slab, type<float16>)
        var inscope pgot <- [for (h in phalves); float(h)]
        check_exceeds(t, "{tag} control: the source's last read element poisoned lands off the plane", pgot, want, BAR_BITS)
    }
}

// The chunked twin pair vs the SAME oracle: Part writes per-chunk (m, s, y) partials, Comb
// merges by log-sum-exp — the pair must land on the single-pass answer (1e-4, exp reassoc).
// Negative control recorded 2026-08-16: an off-by-one oracle len redded all three cells.
def private wdec_attn_pc_gate(t : T?; var dev, queue; n, dim, hh, tstride, len0 : int; causal : bool) {
    let tag = "wdec_attn_pc n={n} dim={dim} hh={hh} len0={len0} causal={causal}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sp = stamp_of(@@enc_wdec_attn_part)
        let sc = stamp_of(@@enc_wdec_attn_comb)
        var pp = mc |> keep_stamp(sp, err)
        return if (!pso_ok(t, "{tag} part", pp, err))
        var pc = mc |> keep_stamp(sc, err)
        return if (!pso_ok(t, "{tag} comb", pc, err))
        let hs = dim / hh
        let scale = 1.0 / sqrt(float(hs))
        let maxlen = causal ? len0 + n - 1 : len0
        let nch = (maxlen + 255) / 256
        var inscope q, qb : array<float>
        var inscope kvh, vvh : array<uint16>
        var inscope kv, vv : array<float>
        q |> resize(n * dim)
        qb |> resize(dim)
        kvh |> resize(hh * tstride * hs)
        vvh |> resize(hh * tstride * hs)
        kv |> resize(hh * tstride * hs)
        vv |> resize(hh * tstride * hs)
        for (i in range(n * dim)) {
            q[i] = 0.11 * float(i % 37) - 1.7
        }
        for (i in range(dim)) {
            qb[i] = 0.07 * float(i % 11) - 0.3
        }
        for (i in range(hh * tstride * hs)) {
            kvh[i] = uint16(f32_to_f16(0.09 * float(i % 41) - 1.9))
            vvh[i] = uint16(f32_to_f16(0.13 * float(i % 29) - 1.1))
            kv[i] = f16_to_f32(uint(kvh[i]))
            vv[i] = f16_to_f32(uint(vvh[i]))
        }
        // the oracle over [hh][tstride][hs] planes (head h at h * tstride * hs, key stride hs), the q bias folded into the query rows as the kernel folds it
        var inscope qq : array<float>
        qq |> resize(n * dim)
        for (i in range(n * dim)) {
            qq[i] = q[i] + qb[i % dim]
        }
        var inscope want : array<float>
        want |> resize(n * dim)
        for (h in range(hh)) {
            for (r in range(n)) {
                attn_row_oracle(qq, r * dim + h * hs, kv, h * tstride * hs, vv, h * tstride * hs, hs, 0, hs, 1,
                    causal ? len0 + r : len0, scale, want, r * dim + h * hs)
            }
        }
        let bq = mc |> in_(q)
        let bk = mc |> in_plain(kvh)
        let bv = mc |> in_plain(vvh)
        let bqb = mc |> in_(qb)
        let bpms = mc |> out_words(nch * hh * n * 2, -888.0)
        let bpy = mc |> out_words(nch * hh * n * hs, -888.0)
        let by = mc |> out_words(n * dim, -444.0)
        var kp_args = GkWdecAttnArgs(dim = uint(dim), tstride = uint(tstride), len0 = uint(len0), causal = causal ? 1u : 0u, nheads = uint(hh),
            nrows = uint(n), koff = 0u, voff = 0u, qboff = 0u, hs = uint(hs), scale = scale)
        var kc_args = GkWdecCombArgs(dim = uint(dim), nchunks = uint(nch), nheads = uint(hh), nrows = uint(n), hs = uint(hs))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            let (pms, py) = (mc.buf[bpms], mc.buf[bpy])
            stamp_run(sp, pp) {
                invoke(sp.enc, enc, mc.buf[bq], mc.buf[bk], mc.buf[bv], pms, py, mc.buf[bqb], kp_args, int64(nch * hh * n))
            }
            metal_memory_barrier(enc)
            stamp_run(sc, pc) {
                invoke(sc.enc, enc, pms, py, mc.buf[by], kc_args, int64(hh * n))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, BAR_TIGHT, Shape(row_width = dim, head_width = hs))
    }
}

//! In place on x: x += y + b[i % dim] (y at slot 1, the rest one up), or x = gelu_lut(x + b[i % dim]) against the CPU LUT form over a fixture spanning its clamp.
def private bias_rows_gate(t : T?; var dev, queue; nrows, dim : int; gelu : bool) {
    let tag = "bias_{gelu ? "gelu_lut" : "add_res"} nrows={nrows} dim={dim}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let sg = stamp_of(@@enc_bias_act)
        let sr = stamp_of(@@enc_bias_add_res)
        var pso = gelu ? (mc |> keep_stamp(sg, err)) : (mc |> keep_stamp(sr, err))
        return if (!pso_ok(t, tag, pso, err))
        let total = nrows * dim
        var inscope x, y, b : array<float>
        x |> resize(total)
        y |> resize(total)
        b |> resize(dim)
        for (i in range(total)) {
            x[i] = gelu ? 0.02 * float(i % 512) - 5.0 : 0.3 * float(i % 23) - 2.0
            y[i] = 0.17 * float(i % 31) - 1.0
        }
        for (i in range(dim)) {
            b[i] = gelu ? 0.03 * float(i % 17) - 0.25 : 0.05 * float(i % 7) - 0.1
        }
        var inscope want : array<float>
        want |> resize(total)
        for (i in range(total)) {
            want[i] = gelu ? x[i] + b[i % dim] : x[i] + (y[i] + b[i % dim])
        }
        if (gelu) {
            gelu_tanh_lut(want, int64(total))   // the CPU LUT form — the form-matched oracle
        }
        let bx = mc |> io_(x)
        let by = mc |> in_(y)
        let bb = mc |> in_(b)
        let bdim = mc |> in_plain([uint(dim)])
        let btot = mc |> in_plain([uint(total)])
        var ka = GkBiasActArgs(d = uint(dim), nelem = uint(total), boff = 0u, act = BIAS_ACT_GELU_TANH)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            if (gelu) {
                stamp_run(sg, pso) {
                    invoke(sg.enc, enc, mc.buf[bx], mc.buf[bb], ka, int64((total + 3) / 4))
                }
            } else {
                stamp_run(sr, pso) {
                    invoke(sr.enc, enc, mc.buf[bx], mc.buf[by], mc.buf[bb], 0ul, mc.buf[bdim], mc.buf[btot], int64(total))
                }
            }
        }
        return if (!ran)
        t |> success(mismatch_exact(want, x) > 0, "{tag}: the reference moves off the input")
        check_buf(t, tag, mc.buf[bx], want, BAR_TIGHT, Shape(row_width = dim))
    }
}

//! The conv-frontend im2col against the CPU walk - a bit-exact scatter with the "same"-pad zero edges, both source
//! layouts (chmajor mel, row-major y1) and both strides: k=3 on the shared stamp, the layout by push,
//! the panel padded to the GEMM's 32 lattice with zeros; a poisoned source element must red the panel.
def private im2col3_gate(t : T?; var dev, queue; rows, nch, srclen, stride : int; chmajor : bool) {
    let tag = "im2col3 rows={rows} nch={nch} stride={stride} chmajor={chmajor}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_st2_im2col)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let kdim = (3 * nch + 31) / 32 * 32
        let mp = (rows + 31) / 32 * 32
        let total = mp * kdim
        var inscope src : array<float>
        src |> resize(srclen * nch)
        for (i in range(srclen * nch)) {
            src[i] = 0.21 * float(i % 53) - 4.0
        }
        var inscope want : array<float>
        want |> resize(total)
        for (i in range(rows)) {
            for (dk in range(3)) {
                let sp = i * stride + dk - 1
                for (c in range(nch)) {
                    want[i * kdim + dk * nch + c] = (sp >= 0 && sp < srclen
                        ? (chmajor ? src[c * srclen + sp] : src[sp * nch + c])
                        : 0.0)
                }
            }
        }
        var ka = GkIm2col1dArgs(cin = uint(nch), tin = uint(srclen), tout = uint(rows), k = 3u, stride = uint(stride), pad_l = 1u, dilation = 1u, transposed = 0u,
            kdim = uint(kdim), xoff = 0u, coloff = 0u, row_major = chmajor ? 0u : 1u, r0 = 0u, mp = uint(mp))
        let bsrc = mc |> in_(src)
        let bcol = mc |> out_words(total, -333.0)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bsrc], mc.buf[bcol], ka, int64(total))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bcol], want, BAR_BITS, Shape(row_width = kdim))
        src[0] += 2.0   // row 0's centre tap reads it, on both layouts
        mc |> plane_upload(bsrc, src)
        mc |> plane_refill(bcol)
        let ran2 = mc |> cell_record(t, "{tag} poison") $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bsrc], mc.buf[bcol], ka, int64(total))
            }
        }
        if (ran2) {
            var inscope poisoned_panel <- mc |> plane_run(bcol)
            t |> success(mismatch_exact(poisoned_panel, want) > 0, "{tag}: a poisoned source element reds the panel")
        }
    }
}

// The 2D conv im2col (k=3 s=2 p=1) vs the CPU conv2d_s2 walk — bit-exact scatter with the
// zero pad edges, the K pad (kd > cin*9) and the strided source (sstride > cin, the padded
// GEMM rows). Negative control recorded 2026-08-16: dropping the -1 pad shift redded every cell.
def private im2col2d_gate(t : T?; var dev, queue; iw, ih, cin, kd, sstride : int) {
    let tag = "im2col2d iw={iw} ih={ih} cin={cin} kd={kd} ss={sstride}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_im2col2d)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let ow = (iw - 1) / 2 + 1
        let oh = (ih - 1) / 2 + 1
        let rows = oh * ow
        let total = rows * kd
        var inscope src : array<float>
        src |> resize(ih * iw * sstride)
        for (i in range(ih * iw * sstride)) {
            src[i] = 0.31 * float(i % 47) - 6.0
        }
        var inscope want : array<float>
        want |> resize(total)
        for (oy in range(oh)) {
            for (ox in range(ow)) {
                let r = oy * ow + ox
                for (k in range(kd)) {
                    var v = 0.0
                    if (k < cin * 9) {
                        let ic = k / 9
                        let kh = (k % 9) / 3
                        let kw = k % 3
                        let iy = oy * 2 + kh - 1
                        let ix = ox * 2 + kw - 1
                        if (iy >= 0 && iy < ih && ix >= 0 && ix < iw) {
                            v = src[(iy * iw + ix) * sstride + ic]
                        }
                    }
                    want[r * kd + k] = v
                }
            }
        }
        let bsrc = mc |> in_(src)
        let bcol = mc |> out_words(total, -222.0)
        var ka = GkIm2col2dArgs(iw = uint(iw), ih = uint(ih), cin = uint(cin), sstride = uint(sstride), kdp = uint(kd), rows = uint(rows), soff = 0u)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bsrc], mc.buf[bcol], ka, int64(total))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bcol], want, BAR_BITS, Shape(row_width = kd))
    }
}

//! the classifier epilogue (`MetalClsEpilogue`) over `rows` logits rows `vocab` wide in one dispatch: the final softcap at `cap`
//! (0: none) against `cap * tanh(x / cap)`, then the `nids` suppressed ids (0: none) pinned to -1e30 on every row
def private cls_epi_gate(t : T?; var dev, queue; vocab, rows, nids : int; cap : float) {
    let tag = "cls_epi vocab={vocab} rows={rows} nids={nids} cap={cap}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_cls_epi)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let total = vocab * rows
        var inscope xv <- [for (i in range(total)); 0.31 * float(i % 61) - 9.2]   //! spans well past +-cap so the saturation arms run
        var inscope ids <- [for (i in range(max(nids, 1))); uint((i * 37 + 5) % vocab)]
        var inscope want <- [for (v in xv); cap > 0.0 ? cap * tanh(v / cap) : v]
        for (r in range(rows)) {
            for (i in range(nids)) {
                want[r * vocab + int(ids[i])] = -1.0e30
            }
        }
        let bx = mc |> io_(xv)
        let bids = mc |> in_plain(ids)
        var ka = GkClsEpiArgs(vocab = uint(vocab), cap = cap, nsupp = uint(nids), rows = uint(rows))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bx], mc.buf[bids], ka, int64(total))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bx], want, BAR_TIGHT, Shape(row_width = vocab))
    }
}

// ===== the hyper-connection mixer + the n-gram side input (qwen4exp) =====

//! the hyper-connection cells' bar at `rel`: its control moves element `at` by 0.5 - past the bar at these magnitudes
def private hc_bar(bar : Bar; at : int) : Bar {
    var b = bar
    b.poison = 0.5
    b.poison_scaled = false
    b.poison_at = at
    return b
}

// the grouped norm over nrows wide rows: stream c of every row normalizes over dim and scales by gamma row c
def private hc_norm_gate(t : T?; var dev, queue; dim, hc, nrows : int) {
    let tag = "hc_norm dim={dim} hc={hc} nrows={nrows}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_hc_norm)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let hcd = hc * dim
        let rows = nrows * hc
        var inscope x, w, want : array<float>
        x |> resize(rows * dim)
        w |> resize(hcd)
        want |> resize(rows * dim)
        for (i in range(rows * dim)) {
            x[i] = 0.23 * float(i % 41) - 3.1 + 0.7 * float(i / dim)
        }
        for (i in range(hcd)) {
            w[i] = 0.4 + 0.02 * float(i % 11) + 0.1 * float(i / dim)
        }
        unsafe {
            for (r in range(rows)) {
                rmsnorm(addr(want[r * dim]), addr<float const?>(x[r * dim]), addr<float const?>(w[(r % hc) * dim]), int64(dim), EPS)
            }
        }
        let bx = mc |> in_(x)
        let bw = mc |> in_(w)
        let by = mc |> out_words(rows * dim, PAD_SENTINEL)
        var ka = GkHcNormArgs(dim = uint(dim), hc = uint(hc), woff = 0u, row0 = 0u, eps = EPS)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bx], mc.buf[by], mc.buf[bw], ka, int64(rows))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, hc_bar(BAR_TIGHT, (rows - 1) * dim + 3), Shape(row_width = hcd, head_width = dim))
    }
}

// the wide residual rows from the embed rows: every stream of row p reads row p
def private hc_init_gate(t : T?; var dev, queue; dim, hc, nrows : int) {
    let tag = "hc_init dim={dim} hc={hc} nrows={nrows}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_hc_init)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let hcd = hc * dim
        var inscope x, want : array<float>
        x |> resize(nrows * dim)
        want |> resize(nrows * hcd)
        for (i in range(nrows * dim)) {
            x[i] = 0.13 * float(i % 59) - 3.7
        }
        for (p in range(nrows)) {
            for (c in range(hc)) {
                for (i in range(dim)) {
                    want[(p * hc + c) * dim + i] = x[p * dim + i]
                }
            }
        }
        let bx = mc |> in_(x)
        let bres = mc |> out_words(nrows * hcd, PAD_SENTINEL)
        var ka = GkHcInitArgs(dim = uint(dim), hc = uint(hc), rows = uint(nrows))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bx], mc.buf[bres], ka, int64(nrows * hcd))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bres], want, hc_bar(BAR_EXACT, nrows * hcd - 1), Shape(row_width = hcd, head_width = dim))
    }
}

// the mixer's gate input in place: lo = silu(lo / hc)
def private hc_lo_gate(t : T?; var dev, queue; lr, hc : int) {
    let tag = "hc_lo lr={lr} hc={hc}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_hc_lo)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope x, want : array<float>
        x |> resize(lr)
        want |> resize(lr)
        for (i in range(lr)) {
            x[i] = 0.37 * float(i % 29) - 5.0
            want[i] = float(silu_d(double(x[i]) / double(hc)))
        }
        x[0] = 2.0   //! the in-place witness: silu(2 / hc) is not 2
        want[0] = float(silu_d(2.0lf / double(hc)))
        let bx = mc |> io_(x)
        let btot = mc |> in_plain([uint(lr)])
        let bhc = mc |> in_plain([uint(hc)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bx], 0ul, mc.buf[btot], mc.buf[bhc], int64(lr))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bx], want, hc_bar(BAR_TIGHT, 1), FLAT_SHAPE)
        let g0 = (mc |> plane_run(bx))[0]
        t |> success(abs(g0 - 2.0) > 1.0, "{tag}: the row moved off its input at [0] ({g0})")
    }
}

// the mixer's collapse over nrows wide rows: y[p][i] = the stream mean of xn[p][c][i] * σ(gate[p][c][i])
def private hc_mix_gate(t : T?; var dev, queue; dim, hc, nrows : int) {
    let tag = "hc_mix dim={dim} hc={hc} nrows={nrows}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_hc_mix)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let hcd = hc * dim
        var inscope xn, gt, want : array<float>
        xn |> resize(nrows * hcd)
        gt |> resize(nrows * hcd)
        want |> resize(nrows * dim)
        for (i in range(nrows * hcd)) {
            xn[i] = 0.11 * float(i % 43) - 2.2
            gt[i] = 0.29 * float(i % 31) - 4.3
        }
        for (p in range(nrows)) {
            for (i in range(dim)) {
                var acc = 0.0lf
                for (c in range(hc)) {
                    acc += double(xn[(p * hc + c) * dim + i]) * sigmoid_d(double(gt[(p * hc + c) * dim + i]))
                }
                want[p * dim + i] = float(acc / double(hc))
            }
        }
        let bxn = mc |> in_(xn)
        let bgt = mc |> in_(gt)
        let by = mc |> out_words(nrows * dim, PAD_SENTINEL)
        var ka = GkHcMixArgs(dim = uint(dim), hc = uint(hc), rows = uint(nrows))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bxn], mc.buf[bgt], mc.buf[by], ka, int64(nrows * dim))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, hc_bar(BAR_TIGHT, nrows * dim - 1), Shape(row_width = dim))
    }
}

//! the drafter's capture: the plain hc stream mean landed at a float offset (the image's slot stride) into a sentinel-padded slot
def private hc_stream_mean_gate(t : T?; var dev, queue; dim, hc, nrows : int) {
    let tag = "hc_stream_mean dim={dim} hc={hc} nrows={nrows}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_hc_stream_mean)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let hcd = hc * dim
        let lead = 16
        var inscope res, want : array<float>
        res |> resize(nrows * hcd)
        want |> resize(lead + nrows * dim + lead)
        for (i in range(nrows * hcd)) {
            res[i] = 0.11 * float(i % 43) - 2.2
        }
        for (i in range(length(want))) {
            want[i] = PAD_SENTINEL
        }
        for (p in range(nrows)) {
            for (i in range(dim)) {
                var acc = 0.0lf
                for (c in range(hc)) {
                    acc += double(res[(p * hc + c) * dim + i])
                }
                want[lead + p * dim + i] = float(acc / double(hc))
            }
        }
        let bres = mc |> in_(res)
        let bd = mc |> out_words(length(want), PAD_SENTINEL)
        var ka = GkHcMixArgs(dim = uint(dim), hc = uint(hc), rows = uint(nrows))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bres], mc.buf[bd], uint64(lead * 4), ka, int64(nrows * dim))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bd], want, hc_bar(BAR_TIGHT, lead + nrows * dim - 1), FLAT_SHAPE)
    }
}

// the scatter in place over nrows rows: res[p][c] += o[p] * 2 σ(inj[p][c] / hc); row 0's stream 1 carries a zero logit (the plain add)
def private hc_combine_gate(t : T?; var dev, queue; dim, hc, nrows : int) {
    let tag = "hc_combine dim={dim} hc={hc} nrows={nrows}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_hc_combine)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let hcd = hc * dim
        var inscope res, o, inj, want : array<float>
        res |> resize(nrows * hcd)
        o |> resize(nrows * dim)
        inj |> resize(nrows * hc)
        want |> resize(nrows * hcd)
        for (i in range(nrows * hcd)) {
            res[i] = 0.17 * float(i % 37) - 3.0
        }
        for (i in range(nrows * dim)) {
            o[i] = 0.5 + 0.13 * float(i % 23)   //! positive: every stream moves off its input
        }
        for (j in range(nrows * hc)) {
            inj[j] = j == 1 ? 0.0 : 1.7 * float(j % hc) - 2.6 + 0.3 * float(j / hc)
        }
        for (p in range(nrows)) {
            for (c in range(hc)) {
                let wgt = 2.0lf * sigmoid_d(double(inj[p * hc + c]) / double(hc))
                for (i in range(dim)) {
                    let k = (p * hc + c) * dim + i
                    want[k] = float(double(res[k]) + double(o[p * dim + i]) * wgt)
                }
            }
        }
        let bres = mc |> io_(res)
        let bo = mc |> in_(o)
        let binj = mc |> in_(inj)
        var ka = GkHcCombArgs(dim = uint(dim), hc = uint(hc), rows = uint(nrows))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bres], mc.buf[bo], mc.buf[binj], ka, int64(nrows * hcd))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bres], want, hc_bar(BAR_TIGHT, nrows * hcd - 1), Shape(row_width = hcd, head_width = dim))
        let g1 = (mc |> plane_run(bres))[dim]
        t |> success(abs(g1 - res[dim]) > 0.4, "{tag}: stream 1 moved off its input at [0] ({g1} from {res[dim]})")
    }
}

//! `MetalQ8GemvHcN` over `nr` wide rows: the normed streams as `hc_norm` stores them, the low-rank rows, the inject logits
//! (`with_inj` off: their sentinel); past one row the rows' low-rank outputs are asserted to differ
def private gemv_hcn_gate(t : T?; var dev, queue; dim, hc, lr : int; with_inj : bool; nr : int = 1) {
    let tag = "gemv_hcn dim={dim} hc={hc} lr={lr} inj={with_inj} rows={nr}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_gemv_hcn_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let hcd = hc * dim
        var inscope x, w, xn, wi : array<float>
        x |> resize(nr * hcd)
        w |> resize(hcd)
        xn |> resize(nr * hcd)
        wi |> resize(hc * hcd)
        for (i in range(nr * hcd)) {
            x[i] = 0.23 * float(i % 41) - 3.1 + 0.7 * float(i / dim)
        }
        for (i in range(hcd)) {
            w[i] = 0.4 + 0.02 * float(i % 11) + 0.1 * float(i / dim)
        }
        for (i in range(hc * hcd)) {
            wi[i] = 0.05 * float(i % 19) - 0.4 + 0.01 * float(i / hcd)
        }
        unsafe {
            for (c in range(nr * hc)) {
                rmsnorm(addr(xn[c * dim]), addr<float const?>(x[c * dim]), addr<float const?>(w[(c % hc) * dim]), int64(dim), EPS)
            }
        }
        var inscope blob : array<uint8>
        var inscope wdeq : array<float>
        q8_blob_fill(lr, hcd / 32, blob, wdeq)
        var inscope ref <- dense_ref_rows(wdeq, xn, nr, hcd, lr)
        var inscope iref <- dense_ref_rows(wi, xn, nr, hcd, hc)
        t |> success(nr == 1 || rows_apart(ref.want, lr), "{tag}: row 1's low-rank row is not row 0's")
        let bw = mc |> in_plain(blob)
        let bx = mc |> in_(x)
        let bwn = mc |> in_(w)
        let bwi = mc |> in_(wi)
        let bxn = mc |> out_words(nr * hcd, PAD_SENTINEL)
        let blo = mc |> out_words(nr * lr, PAD_SENTINEL)
        let binj = mc |> out_words(nr * hc, PAD_SENTINEL)
        let bn = mc |> in_plain([uint(hcd)])
        let bd = mc |> in_plain([uint(lr)])
        var ka = Q8HcArgs(dim = uint(dim), hc = uint(hc), eps = EPS)
        let tgs = lr / 2 + (with_inj ? (hc + 1) / 2 : 0)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bw], 0ul, mc.buf[bw], mc.buf[bx], mc.buf[blo], mc.buf[bn], mc.buf[bd], mc.buf[bwn], mc.buf[bxn],
                    mc.buf[bwi], mc.buf[binj], ka, int64(tgs), int64(lr), int64(nr))
            }
        }
        return if (!ran)
        check_buf(t, "{tag} xn", mc.buf[bxn], xn, hc_bar(BAR_TIGHT, nr * hcd - 1), Shape(row_width = hcd, head_width = dim))
        check_buf(t, "{tag} lo", mc.buf[blo], ref.want, env_bar(2e-4, ref.env), FLAT_SHAPE, ref.env)
        if (with_inj) {
            check_buf(t, "{tag} inj", mc.buf[binj], iref.want, env_bar(2e-4, iref.env), FLAT_SHAPE, iref.env)
        } else {
            let got <- mc |> plane_run(binj)
            t |> success(got[0] == PAD_SENTINEL && got[nr * hc - 1] == PAD_SENTINEL, "{tag}: no inject row written without the inject threadgroups")
        }
    }
}

//! whether row 1 of `want` (rows of `width`) differs from row 0 by a thousandth of the rows' largest magnitude somewhere
def private rows_apart(want : array<float>; width : int) : bool
    => span_maxdiff(want, want, width, 0, width).diff > 1e-3 * logits_maxabs(want)

//! `MetalQ8GemvSgLo`: the up over silu(lo / hc) landed as the gated stream mean; the bar the up rows' envelope through the sigmoid's slope
def private gemv_sg_lo_gate(t : T?; var dev, queue; lr, dim, hc : int; nr : int = 1) {
    let d = dim * hc
    let tag = "gemv_sg_lo lr={lr} dim={dim} hc={hc} rows={nr}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_gemv_sg_lo_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope x, xs, xn : array<float>
        x |> resize(nr * lr)
        xs |> resize(nr * lr)
        xn |> resize(nr * d)
        for (i in range(nr * lr)) {
            x[i] = 0.37 * float(i % 29) - 5.0
            xs[i] = float(silu_d(double(x[i]) / double(hc)))
        }
        for (i in range(nr * d)) {
            xn[i] = 0.11 * float(i % 23) - 1.2 + 0.3 * float((i % d) / dim) + 0.05 * float(i / d)
        }
        var inscope blob : array<uint8>
        var inscope wdeq : array<float>
        q8_blob_fill(d, lr / 32, blob, wdeq)
        var inscope ref <- dense_ref_rows(wdeq, xs, nr, lr, d)
        var inscope want, env : array<float>
        want |> resize(nr * dim)
        env |> resize(nr * dim)
        for (i in range(nr * dim)) {
            var s = 0.0lf
            var e = 0.0lf
            for (c in range(hc)) {
                let k = (i / dim) * d + c * dim + i % dim
                s += double(xn[k]) * sigmoid_d(double(ref.want[k]))
                e += abs(double(xn[k])) * 0.25lf * double(ref.env[k])
            }
            want[i] = float(s / double(hc))
            env[i] = float(e / double(hc))
        }
        t |> success(nr == 1 || rows_apart(want, dim), "{tag}: row 1's block input is not row 0's")
        let bw = mc |> in_plain(blob)
        let bx = mc |> in_(x)
        let bxn = mc |> in_(xn)
        let by = mc |> out_words(nr * dim, PAD_SENTINEL)
        let bn = mc |> in_plain([uint(lr)])
        let bd = mc |> in_plain([uint(d)])
        let bhc = mc |> in_plain([uint(hc)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bw], 0ul, mc.buf[bw], mc.buf[bx], mc.buf[bxn], mc.buf[bn], mc.buf[bd], mc.buf[by], mc.buf[bhc],
                    int64(d), int64(dim), int64(nr))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, env_bar(2e-4, env), FLAT_SHAPE, env)
    }
}

//! the fused mixer down's stamp for an affine member (the q8 stamp is `enc_gemv_hcn_c`)
def private hcn_aff_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_gemv_hcn_%_c", "b32")   //! generic, as the gates are: the Apple half alone instantiates it

//! the fused mixer up's stamp for an affine member (the q8 stamp is `enc_gemv_sg_lo_c`)
def private sg_lo_aff_stamp(f) => kq_form_ladder(f, "stamp_of", "enc_gemv_sg_lo_%_c", "b32")   //! generic, as the gates are: the Apple half alone instantiates it

//! `MetalGemvHcNT` over an affine member's planes: the q8 gate's three outputs against the double reference at 1e-4 of their magnitude
def private gemv_hcn_aff_gate(t : T?; var dev, queue; fmt : KqFmt; dim, hc, lr : int; with_inj : bool; nr : int = 1) {
    let tag = "gemv_hcn {fmt} dim={dim} hc={hc} lr={lr} inj={with_inj} rows={nr}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = hcn_aff_stamp(fmt)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let hcd = hc * dim
        var inscope x, w, xn, wi : array<float>
        x |> resize(nr * hcd)
        w |> resize(hcd)
        xn |> resize(nr * hcd)
        wi |> resize(hc * hcd)
        for (i in range(nr * hcd)) {
            x[i] = 0.23 * float(i % 41) - 3.1 + 0.7 * float(i / dim)
        }
        for (i in range(hcd)) {
            w[i] = 0.4 + 0.02 * float(i % 11) + 0.1 * float(i / dim)
        }
        for (i in range(hc * hcd)) {
            wi[i] = 0.05 * float(i % 19) - 0.4 + 0.01 * float(i / hcd)
        }
        unsafe {
            for (c in range(nr * hc)) {
                rmsnorm(addr(xn[c * dim]), addr<float const?>(x[c * dim]), addr<float const?>(w[(c % hc) * dim]), int64(dim), EPS)
            }
        }
        var inscope qp, sp : array<uint8>
        var inscope wdeq : array<float>
        mlx_test_planes(fmt, lr, hcd, qp, sp, wdeq)
        var lmax = 0.0
        {   //! the planes' pow2 rescale: the low-rank row near the unit, so the bar's control (a half-unit poison) stays past it
            var inscope r0 <- dense_ref_rows(wdeq, xn, nr, hcd, lr)
            for (v in r0.want) {
                lmax = max(lmax, abs(v))
            }
        }
        mlx_bf16_scale_planes(sp, wdeq, exp2(floor(log2(1.0 / lmax))))
        var inscope ref <- dense_ref_rows(wdeq, xn, nr, hcd, lr)
        var inscope iref <- dense_ref_rows(wi, xn, nr, hcd, hc)
        t |> success(nr == 1 || rows_apart(ref.want, lr), "{tag}: row 1's low-rank row is not row 0's")
        let bs = mc |> in_plain(sp)
        let bq = mc |> in_plain(qp)
        let bx = mc |> in_(x)
        let bwn = mc |> in_(w)
        let bwi = mc |> in_(wi)
        let bxn = mc |> out_words(nr * hcd, PAD_SENTINEL)
        let blo = mc |> out_words(nr * lr, PAD_SENTINEL)
        let binj = mc |> out_words(nr * hc, PAD_SENTINEL)
        let bn = mc |> in_plain([uint(hcd)])
        let bd = mc |> in_plain([uint(lr)])
        var ka = Q8HcArgs(dim = uint(dim), hc = uint(hc), eps = EPS)
        let tgs = lr / 2 + (with_inj ? (hc + 1) / 2 : 0)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bs], 0ul, mc.buf[bq], 0ul, mc.buf[bx], mc.buf[blo], mc.buf[bn], mc.buf[bd], mc.buf[bwn], mc.buf[bxn],
                    mc.buf[bwi], mc.buf[binj], ka, int64(tgs), int64(lr), int64(nr))
            }
        }
        return if (!ran)
        var m = 0.0
        for (v in ref.want) {
            m = max(m, abs(v))
        }
        check_buf(t, "{tag} xn", mc.buf[bxn], xn, hc_bar(BAR_TIGHT, nr * hcd - 1), Shape(row_width = hcd, head_width = dim))
        check_buf(t, "{tag} lo", mc.buf[blo], ref.want, hc_bar(Bar(rel = 1e-4, abs_floor = 1e-4 * m), nr * lr - 1), FLAT_SHAPE)
        if (with_inj) {
            check_buf(t, "{tag} inj", mc.buf[binj], iref.want, env_bar(2e-4, iref.env), FLAT_SHAPE, iref.env)
        }
    }
}

//! `MetalGemvSgLoT` over an affine member's planes against the double reference at 1e-4; the gates checked off saturation first
def private gemv_sg_lo_aff_gate(t : T?; var dev, queue; fmt : KqFmt; lr, dim, hc : int; nr : int = 1) {
    let d = dim * hc
    let tag = "gemv_sg_lo {fmt} lr={lr} dim={dim} hc={hc} rows={nr}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = sg_lo_aff_stamp(fmt)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        var inscope x, xs, xn : array<float>
        x |> resize(nr * lr)
        xs |> resize(nr * lr)
        xn |> resize(nr * d)
        for (i in range(nr * lr)) {
            x[i] = 0.37 * float(i % 29) - 5.0
            xs[i] = float(silu_d(double(x[i]) / double(hc)))
        }
        for (i in range(nr * d)) {
            xn[i] = 0.11 * float(i % 23) - 1.2 + 0.3 * float((i % d) / dim) + 0.05 * float(i / d)
        }
        var inscope qp, sp : array<uint8>
        var inscope wdeq : array<float>
        mlx_test_planes(fmt, d, lr, qp, sp, wdeq)
        var gmax = 0.0lf
        for (r in range(nr * d)) {
            var s = 0.0lf
            for (k in range(lr)) {
                s += double(wdeq[(r % d) * lr + k]) * double(xs[(r / d) * lr + k])
            }
            gmax = max(gmax, abs(s))
        }
        mlx_bf16_scale_planes(sp, wdeq, exp2(floor(log2(2.0 / float(gmax)))))
        var inscope ref <- dense_ref_rows(wdeq, xs, nr, lr, d)
        var live = 0
        for (g in ref.want) {
            live += abs(g) < 4.0 ? 1 : 0
        }
        t |> success(live * 2 > nr * d, "{tag}: {live} of {nr * d} gates under |4| - the planes' scales keep the sigmoid off saturation")
        var inscope want : array<float>
        want |> resize(nr * dim)
        var m = 0.0
        for (i in range(nr * dim)) {
            var s = 0.0lf
            for (c in range(hc)) {
                let k = (i / dim) * d + c * dim + i % dim
                s += double(xn[k]) * sigmoid_d(double(ref.want[k]))
            }
            want[i] = float(s / double(hc))
            m = max(m, abs(want[i]))
        }
        t |> success(nr == 1 || rows_apart(want, dim), "{tag}: row 1's block input is not row 0's")
        let bs = mc |> in_plain(sp)
        let bq = mc |> in_plain(qp)
        let bx = mc |> in_(x)
        let bxn = mc |> in_(xn)
        let by = mc |> out_words(nr * dim, PAD_SENTINEL)
        let bn = mc |> in_plain([uint(lr)])
        let bd = mc |> in_plain([uint(d)])
        let bhc = mc |> in_plain([uint(hc)])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bs], 0ul, mc.buf[bq], 0ul, mc.buf[bx], mc.buf[bxn], mc.buf[bn], mc.buf[bd], mc.buf[by], mc.buf[bhc],
                    int64(d), int64(dim), int64(nr))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[by], want, hc_bar(Bar(rel = 1e-4, abs_floor = 1e-4 * m), nr * dim - 1), FLAT_SHAPE)
    }
}

//! a q8 blob of `nrows` x `nkb` blocks at scales d0 x (0.5, 1, 2) and codes -8..7: the eight-row mixer cell's planes, scaled so
//! its low-rank rows and gates sit near the unit, off the sigmoid's saturation
def private hc8_q8_blob(nrows, nkb : int; d0 : float) : array<uint8> {
    let lut = fixed_array(0.5, 1.0, 2.0)
    var blob : array<uint8>
    blob |> resize(nrows * nkb * 34)
    for (b in range(nrows * nkb)) {
        let dbits = f32_to_f16(d0 * lut[(b * 7 + 1) % 3])
        blob[b * 34] = uint8(dbits & 0xFFu)
        blob[b * 34 + 1] = uint8(dbits >> 8u)
        for (c in range(32)) {
            blob[b * 34 + 2 + c] = uint8(((b * 5 + c * 11 + b / 7) % 16 - 8) & 0xFF)
        }
    }
    return <- blob
}

//! the four mix8 dispatches against the rows chain at 1e-4 of the row's magnitude; NaN-opened scratch reds a pad row that lands; gates unsaturated
[arch(at="../ARCHITECTURE_GPU_MTP_DECODE_HC.md#metal-hc-mix8")]
def private hc_mix8_gate(t : T?; var dev, queue; nrows : int) {
    let dim = 2560
    let hc = 4
    let lr = 320
    let hcd = dim * hc
    let tag = "hc_mix8 dim={dim} hc={hc} lr={lr} nrows={nrows}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kpb = kernel_of(@@enc_rows8_prep_c)
        let kq8 = kernel_of(@@enc_rows8_q8_c)
        let kpr = kernel_of(@@enc_hc_prep8_c)
        let kdn = kernel_of(@@enc_rows8_q8_hc_c)
        let kfn = kernel_of(@@enc_hc_fin8_c)
        let kup = kernel_of(@@enc_rows8_q8_hcmix_c)
        let snorm = stamp_of(@@enc_hc_norm)
        let srt = stamp_of(@@enc_moe_router)
        let slo = stamp_of(@@enc_hc_lo)
        let smix = stamp_of(@@enc_hc_mix)
        var pq8 = mc |> keep_stamp(kq8, err)
        return if (!tensor_pso_or_skip(t, tag, pq8, dev, err))
        if (!rows8_probe_ok(t, mc, err)) {
            t |> skip("{tag}: the matrix unit's cooperative layout is not the rows8 kernels' on this box - the engine keeps the form off")
            return
        }
        var ppb = mc |> keep_stamp(kpb, err)
        var ppr = mc |> keep_stamp(kpr, err)
        var pdn = mc |> keep_stamp(kdn, err)
        var pfn = mc |> keep_stamp(kfn, err)
        var pup = mc |> keep_stamp(kup, err)
        var pnorm = mc |> keep_stamp(snorm, err)
        var prt = mc |> keep_stamp(srt, err)
        var plo = mc |> keep_stamp(slo, err)
        var pmix = mc |> keep_stamp(smix, err)
        return if (!pso_ok(t, tag, ppb, err) || !pso_ok(t, tag, ppr, err) || !pso_ok(t, tag, pdn, err) || !pso_ok(t, tag, pfn, err) || !pso_ok(t, tag, pup, err) || !pso_ok(t, tag, pnorm, err) || !pso_ok(t, tag, prt, err) || !pso_ok(t, tag, plo, err) || !pso_ok(t, tag, pmix, err))
        var inscope res <- [for (i in range(nrows * hcd)); 0.23 * float((i * 7 + i / 97) % 41) - 4.1 + 0.3 * float(i / hcd)]
        var inscope wn <- [for (i in range(hcd)); 0.6 + 0.03 * float(i % 13) + 0.1 * float(i / dim)]
        var inscope wi <- [for (i in range(hc * hcd)); 0.004 * float((i * 3) % 19 - 9)]
        var inscope dblob <- hc8_q8_blob(lr, hcd / 32, 1.0 / 256.0)
        var inscope ublob <- hc8_q8_blob(hcd, lr / 32, 1.0 / 16.0)
        let nan = uint_bits_to_float(0x7FC00000u)
        let bres = mc |> in_(res)
        let bwn = mc |> in_(wn)
        let bwi = mc |> in_(wi)
        let bdn = mc |> in_plain(dblob)
        let bup = mc |> in_plain(ublob)
        let bu_hcd = mc |> in_plain([uint(hcd)])
        let bu_lr = mc |> in_plain([uint(lr)])
        let bu_hc = mc |> in_plain([uint(hc)])
        let bu_tot = mc |> in_plain([uint(nrows * lr)])
        let bu_kseg = mc |> in_plain([uint(dim / 32)])
        let brb = mc |> in_([0.0])
        // the chain's buffers: the normed rows, the logits, the table, the low-rank rows, the gates, the block input rows
        let cxn = mc |> out_words(8 * hcd, 0.0)
        let cinj = mc |> out_words(nrows * hc, PAD_SENTINEL)
        let cxt = mc |> out_words(8 * hcd, float16(0.0))
        let cxs = mc |> out_words(hcd / 32 * 8, 0.0)
        let clo = mc |> out_words(8 * lr, 0.0)
        let cgt = mc |> out_words(8 * hcd, 0.0)
        let cy = mc |> out_words(nrows * dim, PAD_SENTINEL)
        // the fused form's
        let fxt = mc |> out_words(8 * hcd, float16(nan))
        let fxs = mc |> out_words(hcd / 32 * 8, nan)
        let finv = mc |> out_words(8 * hc, nan)
        let fip = mc |> out_words(hc * 8 * hc, nan)
        let fpart = mc |> out_words(hc * 8 * lr, nan)
        let fxt2 = mc |> out_words(8 * lr, float16(nan))
        let fxs2 = mc |> out_words(lr / 32 * 8, nan)
        let finj = mc |> out_words(nrows * hc, PAD_SENTINEL)
        let fy = mc |> out_words(nrows * dim, PAD_SENTINEL)
        var nka = GkHcNormArgs(dim = uint(dim), hc = uint(hc), woff = 0u, row0 = 0u, eps = EPS)
        var rka = moe_router_args(int64(hc), int64(hcd), int64(nrows))
        var mka = GkHcMixArgs(dim = uint(dim), hc = uint(hc), rows = uint(nrows))
        var ka = Rows8HcMix(dim = uint(dim), hc = uint(hc), lr = uint(lr), rows = uint(nrows), eps = EPS)
        let bu_t1 = mc |> in_plain([1u])
        let bu_r8 = mc |> in_plain([8u])
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(snorm, pnorm) {
                invoke(snorm.enc, enc, mc.buf[bres], mc.buf[cxn], mc.buf[bwn], nka, int64(nrows * hc))
            }
            stamp_run(srt, prt) {
                invoke(srt.enc, enc, mc.buf[bwi], mc.buf[cxn], mc.buf[cinj], mc.buf[brb], rka, int64(hc), int64(nrows))
            }
            invoke(kpb.enc, enc, ppb, mc.buf[cxn], 0ul, mc.buf[cxt], mc.buf[cxs], mc.buf[bu_hcd], mc.buf[bu_r8], int64(hcd / 32 * 8))
            invoke(kq8.enc, enc, pq8, mc.buf[bdn], 0ul, mc.buf[bdn], mc.buf[cxt], mc.buf[clo], 0ul, mc.buf[cxs], mc.buf[bu_hcd], mc.buf[bu_lr], mc.buf[bu_t1], int64(lr), int64(8 * lr), int64(lr / 16))
            stamp_run(slo, plo) {
                invoke(slo.enc, enc, mc.buf[clo], 0ul, mc.buf[bu_tot], mc.buf[bu_hc], int64(nrows * lr))
            }
            invoke(kpb.enc, enc, ppb, mc.buf[clo], 0ul, mc.buf[cxt], mc.buf[cxs], mc.buf[bu_lr], mc.buf[bu_r8], int64(lr / 32 * 8))
            invoke(kq8.enc, enc, pq8, mc.buf[bup], 0ul, mc.buf[bup], mc.buf[cxt], mc.buf[cgt], 0ul, mc.buf[cxs], mc.buf[bu_lr], mc.buf[bu_hcd], mc.buf[bu_t1], int64(hcd), int64(8 * hcd), int64(hcd / 16))
            stamp_run(smix, pmix) {
                invoke(smix.enc, enc, mc.buf[cxn], mc.buf[cgt], mc.buf[cy], mka, int64(nrows * dim))
            }
            invoke(kpr.enc, enc, ppr, mc.buf[bres], mc.buf[bwn], mc.buf[bwi], mc.buf[fxt], mc.buf[fxs], mc.buf[finv], mc.buf[fip], ka, int64(hc), int64(nrows))
            invoke(kdn.enc, enc, pdn, mc.buf[bdn], 0ul, mc.buf[bdn], mc.buf[fxt], mc.buf[fpart], 0ul, mc.buf[fxs], mc.buf[bu_hcd], mc.buf[bu_lr], mc.buf[bu_kseg], mc.buf[bu_t1],
                int64(lr), int64(hc * 8 * lr), int64(hc))
            invoke(kfn.enc, enc, pfn, mc.buf[fpart], mc.buf[fip], mc.buf[finj], mc.buf[fxt2], mc.buf[fxs2], ka, int64(lr / 32))
            invoke(kup.enc, enc, pup, mc.buf[bup], 0ul, mc.buf[bup], mc.buf[fxt2], mc.buf[fy], 0ul, mc.buf[fxs2], mc.buf[bu_lr], mc.buf[bu_lr],
                mc.buf[bres], mc.buf[bwn], mc.buf[finv], ka, mc.buf[bu_t1], int64(dim), int64(nrows * dim))
        }
        return if (!ran)
        var inscope gates <- mc |> plane_run(cgt)
        var live = 0
        for (i in range(nrows * hcd)) {
            live += abs(gates[i]) < 4.0 ? 1 : 0
        }
        t |> success(live * 2 > nrows * hcd, "{tag}: {live} of {nrows * hcd} chain gates under |4| - the planes' scales keep the sigmoid off saturation")
        var inscope want <- mc |> plane_run(cy)
        var inscope wantj <- mc |> plane_run(cinj)
        var m = 0.0
        for (v in want) {
            m = max(m, abs(v))
        }
        var mj = 0.0
        for (v in wantj) {
            mj = max(mj, abs(v))
        }
        check_buf(t, "{tag} xb", mc.buf[fy], want, hc_bar(Bar(rel = 1e-4, abs_floor = 1e-4 * m), nrows * dim - 1), Shape(row_width = dim))
        check_buf(t, "{tag} inj", mc.buf[finj], wantj, hc_bar(Bar(rel = 1e-4, abs_floor = 1e-4 * mj), nrows * hc - 1), FLAT_SHAPE)
    }
}

//! `MetalQ8GemvHc`: res[c][row] += y[row] x 2 σ(inj[c] / hc), exact over the dyadic rows; stream 1's zero logit is the plain add
def private gemv_hc_gate(t : T?; var dev, queue; dim, n, hc : int) {
    let tag = "gemv_hc dim={dim} n={n} hc={hc}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_gemv_hc_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let hcd = hc * dim
        var inscope blob : array<uint8>
        var inscope wdeq : array<float>
        q8_blob_fill(dim, n / 32, blob, wdeq)
        var inscope xf : array<float>
        q8_x_fill(n, xf)
        var inscope ref <- dense_ref_rows(wdeq, xf, 1, n, dim)
        var inscope res, inj, want : array<float>
        res |> resize(hcd)
        inj |> resize(hc)
        want |> resize(hcd)
        for (i in range(hcd)) {
            res[i] = 0.17 * float(i % 37) - 3.0
        }
        for (c in range(hc)) {
            inj[c] = c == 1 ? 0.0 : 1.7 * float(c) - 2.6
        }
        for (c in range(hc)) {
            let wgt = 2.0lf * sigmoid_d(double(inj[c]) / double(hc))
            for (i in range(dim)) {
                want[c * dim + i] = float(double(res[c * dim + i]) + double(ref.want[i]) * wgt)
            }
        }
        let bw = mc |> in_plain(blob)
        let bx = mc |> in_(xf)
        let bres = mc |> io_(res)
        let binj = mc |> in_(inj)
        let bn = mc |> in_plain([uint(n)])
        let bd = mc |> in_plain([uint(dim)])
        var ka = Q8HcArgs(dim = uint(dim), hc = uint(hc), eps = 0.0)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bw], 0ul, mc.buf[bw], mc.buf[bx], mc.buf[bres], mc.buf[bn], mc.buf[bd], mc.buf[binj], ka, int64(dim), int64(hc))
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bres], want, hc_bar(BAR_TIGHT, hcd - 1), Shape(row_width = hcd, head_width = dim))
        let g1 = (mc |> plane_run(bres))[dim]
        t |> success(abs(g1 - res[dim]) > 0.01, "{tag}: stream 1 moved off its input at [0] ({g1} from {res[dim]})")
    }
}

//! `MetalMoeCombineShHc`: the weighted k slots plus the gated shared row, scattered in place at 2 σ(inj[c] / hc); gate logit at gs + go
def private combine_sh_hc_gate(t : T?; var dev, queue; dim, k, gs, go, hc : int) {
    let tag = "moe_combine_sh_hc dim={dim} k={k} gs={gs} go={go} hc={hc}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_moe_combine_sh_hc)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let hcd = hc * dim
        var inscope sel, dn, sh, gv, res, inj, want : array<float>
        sel |> resize(2 * k)
        dn |> resize(k * dim)
        sh |> resize(dim)
        gv |> resize(gs)
        res |> resize(hcd)
        inj |> resize(hc)
        want |> resize(hcd)
        for (i in range(2 * k)) {
            sel[i] = 0.11 * float(i % 7) + 0.05
        }
        for (i in range(k * dim)) {
            dn[i] = 0.03 * float(i % 53) - 0.8
        }
        for (i in range(dim)) {
            sh[i] = 0.07 * float(i % 41) - 1.3
        }
        for (i in range(gs)) {
            gv[i] = 0.6 * float(i % 11) - 3.0
        }
        for (i in range(hcd)) {
            res[i] = 0.17 * float(i % 37) - 3.0
        }
        for (c in range(hc)) {
            inj[c] = c == 1 ? 0.0 : 1.7 * float(c) - 2.6
        }
        for (c in range(hc)) {
            let wgt = 2.0lf * sigmoid_d(double(inj[c]) / double(hc))
            for (i in range(dim)) {
                var acc = 0.0lf
                for (j in range(k)) {
                    acc += double(sel[k + j]) * double(dn[j * dim + i])
                }
                acc += double(sh[i]) * sigmoid_d(double(gv[go]))
                want[c * dim + i] = float(double(res[c * dim + i]) + acc * wgt)
            }
        }
        let bres = mc |> io_(res)
        let bsel = mc |> in_(sel)
        let bdn = mc |> in_(dn)
        let bsh = mc |> in_(sh)
        let bg = mc |> in_(gv)
        let binj = mc |> in_(inj)
        let bhc = mc |> in_plain([uint(hc)])
        var ka = moe_comb_args(int64(dim), int64(k), int64(gs), int64(go))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bres], mc.buf[bsel], mc.buf[bdn], mc.buf[bsh], mc.buf[bg], mc.buf[binj], mc.buf[bhc], ka, int64(dim), 1l)
            }
        }
        return if (!ran)
        check_buf(t, tag, mc.buf[bres], want, hc_bar(BAR_TIGHT, hcd - 1), Shape(row_width = hcd, head_width = dim))
        let g1 = (mc |> plane_run(bres))[dim]
        t |> success(abs(g1 - res[dim]) > 0.01, "{tag}: stream 1 moved off its input at [0] ({g1} from {res[dim]})")
    }
}

// one (row, stream) a threadgroup: the normed key . normed query gate (signed sqrt, σ) scales the value
// row into the stream's gated row, and the grouped-normed gated row lands as the conv input - the
// decode form (direct = 0) at ring slot (pos0 + p) % rows, the window form (direct = 1) at panel row p -
// the destination bound at a row offset; row 0's stream 0 dot is positive, stream 1's negative,
// stream 2's key is zero (the sign-free arm, g = 1/2)
def private ple_gate_gate(t : T?; var dev, queue; dim, hc, rows, pos0, roff_rows, nrows : int; direct : bool) {
    let tag = "ple_gate dim={dim} hc={hc} pos0={pos0} roff_rows={roff_rows} nrows={nrows} direct={direct}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_ple_gate)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let hcd = hc * dim
        let dst_rows = direct ? nrows : rows   //! the panel holds the window's rows, the ring `rows` slots
        var inscope res, key, val, wk, wq, wc : array<float>
        res |> resize(nrows * hcd)
        key |> resize(nrows * hcd)
        val |> resize(nrows * dim)
        wk |> resize(hcd)
        wq |> resize(hcd)
        wc |> resize(hcd)
        for (i in range(nrows * hcd)) {
            res[i] = 0.21 * float(i % 47) - 4.0
        }
        for (i in range(hcd)) {
            wk[i] = 0.7 + 0.01 * float(i % 13)
            wq[i] = 0.9 + 0.02 * float(i % 7)
            wc[i] = 0.5 + 0.03 * float(i % 5)
        }
        for (p in range(nrows)) {
            for (c in range(hc)) {
                for (i in range(dim)) {
                    let k = (p * hc + c) * dim + i
                    let r = res[k]
                    key[k] = c == 0 ? r + 0.3 : (c == 1 ? -r : (c == 2 ? 0.0 : 0.05 * float((i + p) % 9) - 0.2))
                }
            }
        }
        for (i in range(nrows * dim)) {
            val[i] = 0.31 * float(i % 19) - 2.7
        }
        // the oracle: ple_apply_row's gate half in plain code, a row at a time
        var inscope gwant, kn, qn : array<float>
        gwant |> resize(nrows * hcd)
        kn |> resize(nrows * hcd)
        qn |> resize(nrows * hcd)
        var inscope dst_want : array<float>
        dst_want |> resize((roff_rows + dst_rows) * hcd)
        for (i in range((roff_rows + dst_rows) * hcd)) {
            dst_want[i] = PAD_SENTINEL
        }
        var gates : float[8]
        unsafe {
            for (p in range(nrows)) {
                let slot = direct ? p : (pos0 + p) % rows
                for (c in range(hc)) {
                    let b = (p * hc + c) * dim
                    rmsnorm(addr(kn[b]), addr<float const?>(key[b]), addr<float const?>(wk[c * dim]), int64(dim), EPS)
                    rmsnorm(addr(qn[b]), addr<float const?>(res[b]), addr<float const?>(wq[c * dim]), int64(dim), EPS)
                    var s = 0.0lf
                    for (i in range(dim)) {
                        s += double(kn[b + i]) * double(qn[b + i])
                    }
                    s /= sqrt(double(dim))
                    let mag = sqrt(max(abs(s), 1.0e-6lf))
                    let sg = s > 0.0lf ? mag : (s < 0.0lf ? -mag : 0.0lf)
                    let g = sigmoid_d(sg)
                    if (p == 0) {
                        gates[c] = float(g)
                    }
                    for (i in range(dim)) {
                        gwant[b + i] = float(double(val[p * dim + i]) * g)
                    }
                    rmsnorm(addr(dst_want[(roff_rows + slot) * hcd + c * dim]), addr<float const?>(gwant[b]), addr<float const?>(wc[c * dim]), int64(dim), EPS)
                }
            }
        }
        t |> success(gates[0] > 0.5 && gates[1] < 0.5 && abs(gates[2] - 0.5) < 1.0e-6, "{tag}: the fixture reaches all three sign arms ({gates[0]}, {gates[1]}, {gates[2]})")
        var inscope wn : array<float>   //! the norm rows as the drivers bind them: key, query, conv input
        wn |> push_from(wk)
        wn |> push_from(wq)
        wn |> push_from(wc)
        let bres = mc |> in_(res)
        let bkey = mc |> in_(key)
        let bval = mc |> in_(val)
        let bwn = mc |> in_(wn)
        let bg = mc |> out_words(nrows * hcd, PAD_SENTINEL)
        let bdst = mc |> out_words((roff_rows + dst_rows) * hcd, PAD_SENTINEL)
        var ka = GkPleGateArgs(dim = uint(dim), hc = uint(hc), nrows = uint(rows), pos0 = uint(pos0), eps = EPS, inv_sq = 1.0 / sqrt(float(dim)),
            direct = direct ? 1u : 0u, coff = uint(roff_rows * hcd))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bkey], mc.buf[bres], mc.buf[bval], mc.buf[bg], mc.buf[bdst], mc.buf[bwn], ka, int64(nrows * hc))
            }
        }
        return if (!ran)
        let slot0 = direct ? 0 : pos0 % rows
        let rows_shape = Shape(row_width = hcd, head_width = dim)
        check_buf(t, tag, mc.buf[bg], gwant, hc_bar(BAR_TIGHT, 2 * dim + 1), rows_shape)
        check_buf(t, "{tag} dst", mc.buf[bdst], dst_want, hc_bar(BAR_TIGHT, (roff_rows + slot0) * hcd + 5), rows_shape)   //! the whole destination: the written rows, every other row at the sentinel
    }
}

// the dilated causal conv over the conv-input rows + the residual add in place over nrows rows:
// res += gated + silu(conv). The ring holds the positions before the window at slot p % rows (the
// newest wins), zero where nothing wrote, so a tap before the sequence reads zero; the window form
// (direct = 1) reads positions pos0.. from the panel, the decode form (direct = 0, nrows 1) reads every
// tap from the ring - pos0 picks the live-tap regime (one, some, all; wrapped past rows)
def private ple_conv_gate(t : T?; var dev, queue; dim, hc, kern, dil, rows, pos0, nrows : int; direct : bool) {
    let tag = "ple_conv dim={dim} hc={hc} kern={kern} dil={dil} rows={rows} pos0={pos0} nrows={nrows} direct={direct}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_ple_conv)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let hcd = hc * dim
        let roff_rows = 2
        let coff_rows = 1
        var inscope res, gated, w, ring, panel : array<float>
        res |> resize(nrows * hcd)
        gated |> resize(nrows * hcd)
        w |> resize(hcd * kern)
        ring |> resize((roff_rows + rows) * hcd)
        panel |> resize((coff_rows + nrows) * hcd)
        for (i in range(nrows * hcd)) {
            res[i] = 0.19 * float(i % 53) - 5.0
            gated[i] = 0.7 + 0.07 * float(i % 17)   //! positive: the add moves every element off its input
        }
        for (i in range(hcd * kern)) {
            w[i] = 0.23 * float(i % 29) - 3.2
        }
        for (i in range((roff_rows + rows) * hcd)) {
            ring[i] = i < roff_rows * hcd ? PAD_SENTINEL : 0.0   //! rows under the offset carry the sentinel, the ring itself is zero-filled
        }
        for (i in range((coff_rows + nrows) * hcd)) {
            panel[i] = i < coff_rows * hcd ? PAD_SENTINEL : 0.0
        }
        // the rows the ring holds: every position before the window (direct), or every position through the row (decode)
        let ring_end = direct ? pos0 : pos0 + nrows
        for (p in range(ring_end)) {   // the driver's order: every position lands at its slot, the newest wins
            let rb = (roff_rows + p % rows) * hcd
            for (i in range(hcd)) {
                ring[rb + i] = 0.11 * float((i + 7 * p) % 31) - 1.6
            }
        }
        if (direct) {
            for (p in range(nrows)) {
                for (i in range(hcd)) {
                    panel[(coff_rows + p) * hcd + i] = 0.11 * float((i + 7 * (pos0 + p)) % 31) - 1.6
                }
            }
        }
        var inscope want : array<float>
        want |> resize(nrows * hcd)
        for (p in range(nrows)) {
            let pos = pos0 + p
            for (chn in range(hcd)) {
                var acc = 0.0lf
                for (k in range(kern)) {
                    let src = pos - (kern - 1 - k) * dil
                    if (src < 0) {
                        continue
                    }
                    let v = (direct && src >= pos0) ? panel[(coff_rows + src - pos0) * hcd + chn] : ring[(roff_rows + src % rows) * hcd + chn]
                    acc += double(w[chn * kern + k]) * double(v)
                }
                want[p * hcd + chn] = float(double(res[p * hcd + chn]) + double(gated[p * hcd + chn]) + silu_d(acc))
            }
        }
        t |> equal(rows, (kern - 1) * dil + 1, "{tag}: the ring's rows are the taps' reach")
        var inscope wn : array<float>   //! the taps past the three norm rows, as the drivers bind them
        wn |> resize(3 * hcd)
        wn |> push_from(w)
        let bres = mc |> io_(res)
        let bg = mc |> in_(gated)
        let bring = mc |> in_(ring)
        let bpanel = mc |> in_(panel)
        let bwn = mc |> in_(wn)
        var ka = GkPleConvArgs(dim = uint(dim), hc = uint(hc), kern = uint(kern), dil = uint(dil), rows = uint(nrows), pos0 = uint(pos0),
            direct = direct ? 1u : 0u, coff = uint(coff_rows * hcd), ringoff = uint(roff_rows * hcd))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bres], mc.buf[bg], mc.buf[bring], mc.buf[bwn], mc.buf[bpanel], ka, int64(nrows * hcd))
            }
        }
        return if (!ran)
        let rows_shape = Shape(row_width = hcd, head_width = dim)
        check_buf(t, tag, mc.buf[bres], want, hc_bar(BAR_TIGHT, nrows * hcd / 2), rows_shape)
        let g0 = (mc |> plane_run(bres))[0]
        t |> success(abs(g0 - res[0]) > 0.5, "{tag}: the row moved off its input at [0] ({g0} from {res[0]})")
        check_buf(t, "{tag} ring", mc.buf[bring], ring, BAR_BITS, rows_shape)   //! the conv reads the ring and the panel and writes neither
        check_buf(t, "{tag} panel", mc.buf[bpanel], panel, BAR_BITS, rows_shape)
    }
}

// The [metal_dispatch] multi-kernel mechanism, end to end: MtlToy's two kernel= instances
// dispatch through their GENERATED builders (kn_ rail, not hand binds) chained in one encoder
// — scale (ys = xs*gain) then shift (ys += gain). The per-kernel STAGING divergence (shift
// stages no xs) is proven at compile time — ast_dump of the builders + the lens cover rule;
// the hazard rail is un-armed in suites, so this gate witnesses binds/kargs/grid, not staging.
var private g_toy_trips : array<string>   // what the requires= tripwire reported (the hook target)

def private record_toy_trip(msg : string) {
    g_toy_trips |> push(msg)
}

def private mtl_toy_lens_gate(t : T?; var dev, queue; n : int) {
    let tag = "mtl_toy multi-kernel n={n}"
    var err : string
    g_mtl_toy_scale_pso = pso_stamp(dev, mtl_toy_scale_msl, err)
    t |> success(g_mtl_toy_scale_pso != null, "{tag}: scale pipeline: {err}")
    g_mtl_toy_shift_pso = pso_stamp(dev, mtl_toy_shift_msl, err)
    t |> success(g_mtl_toy_shift_pso != null, "{tag}: shift pipeline: {err}")
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        // the builders dispatch on the fixture's global PSO slots: the cell releases them and nulls the slots after
        mc |> keep_pso(g_mtl_toy_scale_pso)
        mc |> keep_pso(g_mtl_toy_shift_pso)
        return if (g_mtl_toy_scale_pso == null || g_mtl_toy_shift_pso == null)
        let gain = 0.5
        var inscope xv : array<float>
        xv |> resize(n)
        for (i in range(n)) {
            xv[i] = 0.11 * float(i % 73) - 4.2
        }
        var inscope want : array<float>
        want |> resize(n + 16)
        for (i in range(n + 16)) {
            want[i] = i < n ? xv[i] * gain + gain : PAD_SENTINEL   // the ka.n guard must leave the pad untouched
        }
        let bxs = mc |> in_(xv)
        let bys = mc |> out_words(n + 16, PAD_SENTINEL)
        var ka = MtToyArgs(n = uint(n), gain = gain)
        let saved_hook = metal_requires_hook()
        set_metal_requires_hook(@@record_toy_trip)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            enc_mtl_toy_scale(enc, mc.buf[bxs], mc.buf[bys], ka, int64(n))
            enc_mtl_toy_shift(enc, mc.buf[bxs], mc.buf[bys], ka, int64(n))
        }
        if (ran) {
            check_buf(t, tag, mc.buf[bys], want, BAR_BITS, FLAT_SHAPE)
        }
        // the requires= tripwire: n % 8 (params) on scale, ka.n % 8 (kargs) on shift - an aligned n
        // passes silently, n + 4 trips both with the builder's name and the broken contract
        t |> equal(length(g_toy_trips), 0, "{tag}: aligned dispatches raise no requires trip")
        var kbad = MtToyArgs(n = uint(n + 4), gain = gain)
        let ran_bad = with_compute_encoder(queue, err) $(enc : MetalComputeEncoder?) {
            enc_mtl_toy_scale(enc, mc.buf[bxs], mc.buf[bys], kbad, int64(n + 4))
            enc_mtl_toy_shift(enc, mc.buf[bxs], mc.buf[bys], kbad, int64(n + 4))
        }
        t |> success(ran_bad, "{tag}: misaligned encode still runs under the hook: {err}")
        t |> equal(length(g_toy_trips), 2, "{tag}: both misaligned dispatches trip requires=")
        if (length(g_toy_trips) == 2) {
            t |> equal(g_toy_trips[0], "enc_mtl_toy_scale: n % 8 != 0")
            t |> equal(g_toy_trips[1], "enc_mtl_toy_shift: ka.n % 8 != 0")
        }
        restore_metal_requires_hook(saved_hook)
        delete g_toy_trips
    }
    g_mtl_toy_scale_pso = null
    g_mtl_toy_shift_pso = null
}

// The alignments the ringed attention, router, PLE projection and per-32 gather builders declare (`requires =`): an aligned value
// passes every builder silently, a misaligned one trips each builder whose contract it breaks, by the builder's name and the
// broken item. The builders record into a graph capture the cell discards, so no misaligned dispatch reaches the device.
var private g_align_trips : array<string>

def private record_align_trip(msg : string) {
    g_align_trips |> push(msg)
}

def private want_trips(var want : array<string>; names : array<string>; item : string) {
    want |> reserve(length(want) + length(names))
    for (n in names) {
        want |> push("{n}: {item} != 0")
    }
}

def private dispatch_align_gate(t : T?; var dev, queue) {
    let ring64 <- [ "enc_attnp16_c", "enc_attnp32_c", "enc_attnp_q8_c", "enc_attnp_tq4_c", "enc_attnpb16_c", "enc_attnpb32_c",
                    "enc_attnpb_q8_c", "enc_attnpb_tq4_c", "enc_qk_dev_c", "enc_qk_dev128_c" ]
    let ring32 <- [ "enc_attnd16_c", "enc_attnd32_c", "enc_attndw16_c", "enc_attndw32_c", "enc_attndx16_c", "enc_attndx32_c",
                    "enc_attnd_q8_c", "enc_attnd_tq4_c", "enc_attndw_q8_c", "enc_attndw_tq4_c", "enc_attndx_q8_c", "enc_attndx_tq4_c" ]
    let routers <- [ "enc_moe_router", "enc_moe_router_b" ]
    let projs <- [ "enc_ple_proj_bf16", "enc_ple_proj_bf16_one", "enc_moe_router_half", "enc_moe_router_half_n", "enc_moe_router_half_b" ]
    let gathers <- [ "enc_q51_embed_b32", "enc_iq4nl32_embed_b32", "enc_q4032_embed_b32", "enc_q5032_embed_b32" ]
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        let b = mc.buf[mc |> out_words(64, 0.0)]
        let saved_hook = metal_requires_hook()
        set_metal_requires_hook(@@record_align_trip)
        var inscope want : array<string>
        gr_arm(true)
        for (ring in fixed_array(0u, 128u, 96u, 48u)) {
            var pk = SqAttnPartArgs(ring = ring)
            var pb = SqAttnPartBArgs(ring = ring)
            var dk = SqAttnDArgs(ring = ring)
            var qk = AttnArgs(ring = ring)
            enc_attnp16_c(null, b, 0ul, b, 0ul, b, b, pk, 1l, 32l)
            enc_attnp32_c(null, b, 0ul, b, 0ul, b, b, pk, 1l, 32l)
            enc_attnp_q8_c(null, b, 0ul, b, b, 0ul, b, b, b, pk, 1l, 32l)
            enc_attnp_tq4_c(null, b, 0ul, b, b, 0ul, b, b, b, pk, 1l, 32l)
            enc_attnpb16_c(null, b, b, b, b, b, 0ul, pb, 1l, 32l)
            enc_attnpb32_c(null, b, b, b, b, b, 0ul, pb, 1l, 32l)
            enc_attnpb_q8_c(null, b, b, b, b, b, b, b, 0ul, pb, 1l, 32l)
            enc_attnpb_tq4_c(null, b, b, b, b, b, b, b, 0ul, pb, 1l, 32l)
            enc_qk_dev_c(null, b, 0ul, b, 0ul, b, qk, 32l, 64l, 1l)
            enc_qk_dev128_c(null, b, 0ul, b, 0ul, b, qk, 128l, 64l, 1l)
            enc_attnd16_c(null, b, b, b, 0ul, b, b, 0ul, dk, 1l, 4l, 1l)
            enc_attnd32_c(null, b, b, b, 0ul, b, b, 0ul, dk, 1l, 4l, 1l)
            enc_attndw16_c(null, b, b, b, 0ul, b, b, 0ul, dk, 1l, 4l, 1l)
            enc_attndw32_c(null, b, b, b, 0ul, b, b, 0ul, dk, 1l, 4l, 1l)
            enc_attndx16_c(null, b, b, b, 0ul, b, b, 0ul, dk, 1l, 4l, 1l)
            enc_attndx32_c(null, b, b, b, 0ul, b, b, 0ul, dk, 1l, 4l, 1l)
            enc_attnd_q8_c(null, b, b, b, b, b, 0ul, b, b, 0ul, dk, 1l, 4l, 1l)
            enc_attnd_tq4_c(null, b, b, b, b, b, 0ul, b, b, 0ul, dk, 1l, 4l, 1l)
            enc_attndw_q8_c(null, b, b, b, b, b, 0ul, b, b, 0ul, dk, 1l, 4l, 1l)
            enc_attndw_tq4_c(null, b, b, b, b, b, 0ul, b, b, 0ul, dk, 1l, 4l, 1l)
            enc_attndx_q8_c(null, b, b, b, b, b, 0ul, b, b, 0ul, dk, 1l, 4l, 1l)
            enc_attndx_tq4_c(null, b, b, b, b, b, 0ul, b, b, 0ul, dk, 1l, 4l, 1l)
            if (ring % 64u != 0u) {
                want |> want_trips(ring64, "ka.ring % 64")
            }
            if (ring % 32u != 0u) {
                want |> want_trips(ring32, "ka.ring % 32")
            }
        }
        //! the nvfp4 stamps' (ring, head, K/V row blocks): the aligned control, a ring off both lattices, a head and a row off the 64-element group
        for (s in fixed_array((0u, 64u, 2u), (48u, 64u, 2u), (0u, 96u, 3u))) {
            var sk = SqAttnArgs(hs = s._1)
            var pk = SqAttnPartArgs(ring = s._0, hs = s._1)
            var bk = SqAttnBArgs(hs = s._1)
            var pb = SqAttnPartBArgs(ring = s._0, hs = s._1)
            var dk = SqAttnDArgs(ring = s._0, hs = s._1)
            var rk = RopeStoreQ8Args(head_size = s._1)
            var rb = RopeStoreBQ8Args(head_size = s._1)
            var fk = PfKvStoreArgs(hs = 32u, kvd = s._2 * 32u)
            enc_attn_nv4_c(null, b, 0ul, b, b, 0ul, b, b, b, sk, b, 1l, 32l)
            enc_attnp_nv4_c(null, b, 0ul, b, b, 0ul, b, b, b, pk, 1l, 32l)
            enc_attnb_nv4_c(null, b, b, b, b, b, b, b, 0ul, bk, b, 1l, 32l)
            enc_attnpb_nv4_c(null, b, b, b, b, b, b, b, 0ul, pb, 1l, 32l)
            enc_attnd_nv4_c(null, b, b, b, b, b, 0ul, b, b, 0ul, dk, 1l, 4l, 1l)
            enc_attndw_nv4_c(null, b, b, b, b, b, 0ul, b, b, 0ul, dk, 1l, 4l, 1l)
            enc_attndx_nv4_c(null, b, b, b, b, b, 0ul, b, b, 0ul, dk, 1l, 4l, 1l)
            enc_rpst_nv4_c(null, b, b, 0ul, b, 0ul, b, 0ul, b, b, b, rk, b, 64l)
            enc_rpstb_nv4_c(null, b, b, b, b, b, b, 0ul, b, rb, b, 64l, 1l)
            enc_pf_kv_store_nv4(null, b, b, b, b, b, fk, b, 0ul, b, 0ul, 2l, 1l, 32l)
            if (s._0 % 64u != 0u) {
                want |> want_trips(["enc_attnp_nv4_c", "enc_attnpb_nv4_c"], "ka.ring % 64")
                want |> want_trips(["enc_attnd_nv4_c", "enc_attndw_nv4_c", "enc_attndx_nv4_c"], "ka.ring % 32")
            }
            if (s._1 % 64u != 0u) {
                want |> want_trips(["enc_attn_nv4_c", "enc_attnp_nv4_c", "enc_attnb_nv4_c", "enc_attnpb_nv4_c", "enc_attnd_nv4_c"], "ka.hs % 64")
                want |> want_trips(["enc_rpst_nv4_c", "enc_rpstb_nv4_c"], "ka.head_size % 64")
            }
            if (s._2 % 2u != 0u) {
                want |> want_trips(["enc_pf_kv_store_nv4"], "ka.kvd % 64")
            }
        }
        //! the all-queries and pick-list stamps over a block codec's region: a head of 256 trips none, 128 the 256-wide six, 192 all nine
        for (hsv in fixed_array(256u, 128u, 192u)) {
            var tk = SqAttnTileArgs(hs = hsv)
            enc_attn_all_q8_c(null, b, b, b, b, b, 0ul, tk, b, b, b, 1l, 1l, 1l)
            enc_attn_all_tq4_c(null, b, b, b, b, b, 0ul, tk, b, b, b, 1l, 1l, 1l)
            enc_attn_all_nv4_c(null, b, b, b, b, b, 0ul, tk, b, b, b, 1l, 1l, 1l)
            enc_attn_gather_q8_c(null, b, b, b, b, b, 0ul, tk, b, b, b, b, 1l, 1l, 1l)
            enc_attn_gather_tq4_c(null, b, b, b, b, b, 0ul, tk, b, b, b, b, 1l, 1l, 1l)
            enc_attn_gather_nv4_c(null, b, b, b, b, b, 0ul, tk, b, b, b, b, 1l, 1l, 1l)
            enc_attn_gather128_q8_c(null, b, b, b, b, b, 0ul, tk, b, b, b, b, 1l, 1l, 1l)
            enc_attn_gather128_tq4_c(null, b, b, b, b, b, 0ul, tk, b, b, b, b, 1l, 1l, 1l)
            enc_attn_gather128_nv4_c(null, b, b, b, b, b, 0ul, tk, b, b, b, b, 1l, 1l, 1l)
            if (hsv % 256u != 0u) {
                want |> want_trips(["enc_attn_all_q8_c", "enc_attn_all_tq4_c", "enc_attn_all_nv4_c", "enc_attn_gather_q8_c", "enc_attn_gather_tq4_c",
                    "enc_attn_gather_nv4_c"], "ka.hs % 256")
            }
            if (hsv % 128u != 0u) {
                want |> want_trips(["enc_attn_gather128_q8_c", "enc_attn_gather128_tq4_c", "enc_attn_gather128_nv4_c"], "ka.hs % 128")
            }
        }
        //! (dim, woff, xs): the aligned control, an even dim and woff off the float4 lattice, an odd pair, an xs off the lattice
        for (s in fixed_array((8l, 4u, 0u), (6l, 2u, 0u), (5l, 1u, 0u), (8l, 0u, 6u))) {
            var pa = moe_router_args(4l, s._0, 1l, int64(s._2))
            pa.woff = s._1
            enc_moe_router(null, b, b, b, b, pa, 4l, 1l)
            enc_moe_router_b(null, b, b, b, b, pa, 4l, 1l)
            enc_ple_proj_bf16(null, b, b, b, pa, 4l, 1l)
            enc_ple_proj_bf16_one(null, b, b, b, pa, 4l, 1l)
            enc_moe_router_half(null, b, b, b, b, pa, 4l, 1l)
            enc_moe_router_half_n(null, b, b, b, b, b, pa, 4l, 1l)
            enc_moe_router_half_b(null, b, b, b, b, pa, 4l, 1l)
            for (n in routers) {
                want |> want_trips(s._0 % 4l != 0l ? [n] : array<string>(), "pa.dim % 4")
                want |> want_trips(s._1 % 4u != 0u ? [n] : array<string>(), "pa.woff % 4")
                want |> want_trips(s._2 % 4u != 0u ? [n] : array<string>(), "pa.xs % 4")
            }
            for (n in projs) {
                want |> want_trips(s._0 % 2l != 0l ? [n] : array<string>(), "pa.dim % 2")
                want |> want_trips(s._1 % 2u != 0u ? [n] : array<string>(), "pa.woff % 2")
            }
        }
        //! the per-32 gathers' row width: the aligned control, then one off the 32-block (the body counts a row's blocks as dim / 32)
        for (dim in fixed_array(64u, 48u)) {
            var ga = EmbedB32Args(dim = dim, escale = 1.0)
            enc_q51_embed_b32(null, b, 0ul, b, 0ul, b, 0ul, b, 0ul, ga, 4l, 1l)
            enc_iq4nl32_embed_b32(null, b, 0ul, b, 0ul, b, 0ul, b, 0ul, ga, 4l, 1l)
            enc_q4032_embed_b32(null, b, 0ul, b, 0ul, b, 0ul, b, 0ul, ga, 4l, 1l)
            enc_q5032_embed_b32(null, b, 0ul, b, 0ul, b, 0ul, b, 0ul, ga, 4l, 1l)
            if (dim % 32u != 0u) {
                want |> want_trips(gathers, "ka.dim % 32")
            }
        }
        //! the selector walks' codebook offsets (halves: a Q8_0 block's scale reads at pq0 / 2): the aligned control, then an odd
        //! predecessor offset and an odd successor offset
        var err : string
        let kw = kernel_of(@@enc_dflash_walk)
        let kws = kernel_of(@@enc_dflash_walk_soft)
        var wpso = mc |> keep_stamp(kw, err)
        var spso = mc |> keep_stamp(kws, err)
        if (pso_ok(t, "dispatch_align: the selector walks", wpso, err) && pso_ok(t, "dispatch_align: the sampled walk", spso, err)) {
            for (q0 in fixed_array((2u, 0u), (1u, 2u), (2u, 3u))) {
                var wa = GkDflashWalkArgs(pq0 = q0._0, nq0 = q0._1, temp = 1.0)
                invoke(kw.enc, null, wpso, b, b, b, b, b, b, b, b, b, b, b, b, b, wa)
                invoke(kws.enc, null, spso, b, b, b, b, b, b, b, b, b, b, b, b, b, b, b, wa)
                for (n in ["enc_dflash_walk", "enc_dflash_walk_soft"]) {
                    want |> want_trips(q0._0 % 2u != 0u ? [n] : array<string>(), "ka.pq0 % 2")
                    want |> want_trips(q0._1 % 2u != 0u ? [n] : array<string>(), "ka.nq0 % 2")
                }
            }
        }
        gr_arm(false)
        restore_metal_requires_hook(saved_hook)
        t |> equal(length(want), 88, "dispatch_align: the misaligned rings, nvfp4 groups, block-codec heads, router shapes, gather widths and walk offsets owe 88 trips")
        t |> equal(join(g_align_trips, "\n"), join(want, "\n"), "dispatch_align: each builder trips on exactly the items its value breaks")
        delete g_align_trips
    }
}

//! The verify's tape kernel (`MetalDnTape`): `ng` groups of `n` rows, group g's slot its conv rows, its qkv rows, its beta rows
//! and its alpha rows - the beta and alpha rows from two planes, or (`ba_rows`) from one plane holding a group's
//! [beta rows ; alpha rows] - past a lead of `toff` bytes left at the sentinel; the other plane layout's tape the control
def private dn_tape_gate(t : T?; var dev, queue; ba_rows : bool; cd, nvh, n, ng : int) {
    let tag = "dn_tape ba_rows={ba_rows} cd={cd} nvh={nvh} n={n} ng={ng}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_dn_tape)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let gcd = n * cd
        let gnv = n * nvh
        let slot = 2 * (gcd + gnv)
        let lead = 12
        var inscope cv <- [for (i in range(ng * gcd)); 0.5 + float(i)]
        var inscope qkv <- [for (i in range(ng * gcd)); -0.25 - float(i)]
        var inscope bb <- [for (i in range(ng * 2 * gnv)); 1000.0 + float(i)]
        var inscope ba <- [for (i in range(ng * gnv)); 5000.0 + float(i)]
        var inscope want, other : array<float>
        want |> resize(lead + ng * slot)
        other |> resize(lead + ng * slot)
        for (i in range(lead)) {
            want[i] = -1000.0
            other[i] = -1000.0
        }
        for (g in range(ng)) {
            let tb = lead + g * slot
            for (w in range(gcd)) {
                want[tb + w] = cv[g * gcd + w]
                want[tb + gcd + w] = qkv[g * gcd + w]
                other[tb + w] = cv[g * gcd + w]
                other[tb + gcd + w] = qkv[g * gcd + w]
            }
            for (w in range(gnv)) {
                let joint = (beta = bb[g * 2 * gnv + w], alpha = bb[g * 2 * gnv + gnv + w])
                let split = (beta = bb[g * gnv + w], alpha = ba[g * gnv + w])
                want[tb + 2 * gcd + w] = ba_rows ? joint.beta : split.beta
                want[tb + 2 * gcd + gnv + w] = ba_rows ? joint.alpha : split.alpha
                other[tb + 2 * gcd + w] = ba_rows ? split.beta : joint.beta
                other[tb + 2 * gcd + gnv + w] = ba_rows ? split.alpha : joint.alpha
            }
        }
        t |> success(mismatch_exact(want, other) > 0, "{tag}: the other plane layout's tape differs (the control)")
        let bcv = mc |> in_(cv)
        let bqkv = mc |> in_(qkv)
        let bbb = mc |> in_(bb)
        let bba = mc |> in_(ba)
        let btape = mc |> out_words(lead + ng * slot, -1000.0)
        var ka = DnTapeArgs(cd = uint(cd), nvh = uint(nvh), n = uint(n), ng = uint(ng), ba_rows = ba_rows ? 1u : 0u)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bcv], mc.buf[bqkv], mc.buf[bbb], mc.buf[ba_rows ? bbb : bba], mc.buf[btape], uint64(lead * 4), ka,
                    int64(ng * n * max(cd, nvh)))
            }
        }
        return if (!ran)
        check_buf_exact(t, tag, mc.buf[btape], want)
    }
}

//! the block drafter's two-tap convolution against the reference: `side` its taps, blocks of `blk` rows (0 = one) - a block's
//! first row has no predecessor, one block over the panel the control - and the taps' base past a foreign layer's at `boff`
def private df_conv_gate(t : T?; var dev, queue; dim, g, rows, side, blk, boff : int) {
    let tag = "dflash conv dim={dim} g={g} rows={rows} side={side} blk={blk}"
    let convk = 2
    var inscope x <- row_fill(rows * dim, 37, 5, 0.03, -1.4)
    var inscope dyn <- row_fill(rows * 2 * convk * (dim / g), 13, 9, 0.02, -0.9)
    var inscope base <- row_fill(boff + 2 * convk * dim, 29, 3, 0.01, -0.5)
    var pa = GkDflashConvArgs(dim = uint(dim), g = uint(g), side = uint(side), convk = uint(convk), rows = uint(rows), blk = uint(blk),
        boff = uint(boff))
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kc = kernel_of(@@enc_dflash_conv)
        var pso = mc |> keep_stamp(kc, err)
        return if (!pso_ok(t, tag, pso, err))
        let px = mc |> in_(x)
        let py = mc |> out_(rows * dim, 0, 8)
        let pd = mc |> in_(dyn)
        let pb = mc |> in_(base)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(kc.enc, enc, pso, mc.buf[px], mc.buf[py], mc.buf[pd], mc.buf[pb], pa, int64(rows * dim))
        }
        return if (!ran)
        var inscope got <- df_plane_and_past(mc, "{tag} y", py, rows * dim, NAN_SENTINEL)
        var inscope want <- df_conv_ref(x, dyn, base, pa)
        check_rows(t, "{tag} vs the two-tap loop", got.run, want, BAR_APPROX, dim)
        t |> equal(got.moved, 0, "{tag}: the slots past the rows keep their sentinel")
        if (blk != 0) {
            var one = pa
            one.blk = 0u
            var inscope y_one <- df_conv_ref(x, dyn, base, one)
            check_exceeds(t, "{tag} control: one block over the panel reads a predecessor at a block's first row", got.run, y_one, BAR_APPROX)
        }
    }
}

//! the block drafter's head norm and rope against the reference, into a plane of its own off rows a stride past their width or
//! - `in_place`, the pass's own bind - over the rows it reads; the rows roped one position on the control
def private df_qkn_gate(t : T?; var dev, queue; hs, nheads, rows, pos0 : int; in_place : bool) {
    let tag = "dflash qkn hs={hs} heads={nheads} rows={rows} pos={pos0}{in_place ? " in place" : ""}"
    let ys = nheads * hs
    let xs = in_place ? ys : ys + 5
    let xoff = in_place ? 16 : 3
    let yoff = 16
    let woff = 7
    var inscope x <- row_fill(xoff + rows * xs, 41, 7, 0.05, -2.1)
    var inscope w <- row_fill(woff + hs, 7, 1, 0.01, 0.6)
    var inscope invf <- [for (i in range(hs / 2)); pow(10000.0, -float(2 * i) / float(hs))]
    var pa = GkDflashQknArgs(hs = uint(hs), nheads = uint(nheads), xs = uint(xs), ys = uint(ys), pos0 = uint(pos0), xoff = uint(xoff),
        woff = uint(woff), yoff = uint(yoff), eps = 1.0e-6)
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kq = kernel_of(@@enc_dflash_qkn)
        var pso = mc |> keep_stamp(kq, err)
        return if (!pso_ok(t, tag, pso, err))
        let px = mc |> in_(x)
        let pw = mc |> in_(w)
        let pf = mc |> in_(invf)
        let py = in_place ? px : (mc |> out_(yoff + rows * ys))
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            invoke(kq.enc, enc, pso, mc.buf[px], mc.buf[pw], mc.buf[pf], mc.buf[py], pa, int64(nheads * rows))
        }
        return if (!ran)
        var inscope whole <- mc |> plane_as(py, type<float>, yoff + rows * ys)
        var inscope got <- [for (i in range(rows * ys)); whole[yoff + i]]
        var inscope want <- df_qkn_ref(x, w, invf, pa, rows)
        check_rows(t, "{tag} vs the in-test form", got, want, BAR_APPROX, ys, hs)
        var on = pa
        on.pos0++
        var inscope next <- df_qkn_ref(x, w, invf, on, rows)
        check_exceeds(t, "{tag} control: the rows roped one position on land off the stamp's", got, next, BAR_APPROX)
    }
}

//! the block drafter's attention on Metal - the scalar tiles (`GkDflashAttnTile`), or with `flash` the matrix kernel
//! (`MetalDflashFlash`), each joined by `GkDflashAttnMerge` - against the in-test softmax over the halves the ring holds: `rows` rows of
//! `nheads` query heads `hs` wide over `nheads / grp` key-value heads at `pos0` .., the `nctx` ring positions from `lo` under
//! the window `w`. The block sits `rbase` rows into the q, K, V and output panels, the rows ahead of it poisoned: they and
//! the slots past the partials keep their sentinel. Controls, each of which must land outside the bar: the rows' answers a
//! row over (a row read another's query), with `window_ctl` the softmax with no window (the shapes whose window masks
//! enough to show), and with `causal` - a row attends no block row past its own - the softmax that attends both ways (a
//! causal shape keeps its ring keys few: over a long ring the block's rows weigh under the bar)
def private df_attn_gate(t : T?; var dev, queue; hs, nheads, grp, rows, w, pos0, lo, nctx : int; window_ctl : bool; flash : bool = false; rbase : int = 0;
                         causal : bool = false) {
    let tag = "dflash attention{flash ? " on the matrix kernel" : ""}{causal ? ", causal," : ""} hs={hs} heads={nheads}/{grp} rows={rows} w={w} keys={nctx + rows} block at row {rbase}"
    let kvd = (nheads / grp) * hs
    let qd = nheads * hs
    let tiles = int(gk_dflash_attn_tiles(int64(nctx + rows)))
    let scale = 1.0 / sqrt(float(hs))
    let ringoff = w * kvd + 9
    let nkeys = nctx + rows
    var inscope q <- row_fill(rows * qd, 31, 11, 0.02, -1.0)
    var inscope kb <- row_fill((rows + 64) * kvd, 17, 5, 0.02, -0.9)   // a step of rows past the block's: the matrix kernel's loads
    var inscope vb <- row_fill((rows + 64) * kvd, 23, 3, 0.03, -1.3)
    var inscope rk <- row_fill(ringoff + w * kvd, 43, 7, 0.02, -1.1)
    var inscope rv <- row_fill(ringoff + w * kvd, 19, 13, 0.03, -1.2)
    var inscope rkh <- [for (v in rk); uint16(f32_to_f16(v))]   // the rings are halves on the device: the oracle reads what they hold
    var inscope rvh <- [for (v in rv); uint16(f32_to_f16(v))]
    for (k, kh, v, vh in rk, rkh, rv, rvh) {
        k = f16_to_f32(uint(kh))
        v = f16_to_f32(uint(vh))
    }
    var inscope o_ref <- plane_of(rows * qd, 0.0)
    var inscope o_open <- plane_of(rows * qd, 0.0)
    var inscope o_both <- plane_of(rows * qd, 0.0)
    var inscope sc : array<float>
    sc |> resize(nkeys)
    for (arm in range(causal ? 3 : 2)) {   // no window; the device's rule; under `causal` the windowed softmax both ways
        let windowed = arm == 0 ? 0 : 1
        let masked = causal && arm != 2
        for (r in range(rows)) {
            for (h in range(nheads)) {
                let kh = (h / grp) * hs
                var mx = -3.0e38
                for (j in range(nkeys)) {
                    let kpos = j < nctx ? lo + j : pos0 + (j - nctx)
                    sc[j] = -3.0e38
                    if ((windowed == 0 || abs(pos0 + r - kpos) < w) && (!masked || kpos <= pos0 + r)) {
                        var dot = 0.0
                        for (e in range(hs)) {
                            let kv = j < nctx ? rk[ringoff + (kpos % w) * kvd + kh + e] : kb[(j - nctx) * kvd + kh + e]
                            dot += q[r * qd + h * hs + e] * kv
                        }
                        sc[j] = dot * scale
                        mx = max(mx, sc[j])
                    }
                }
                var tot = 0.0
                for (j in range(nkeys)) {
                    sc[j] = sc[j] <= -1.0e38 ? 0.0 : exp(sc[j] - mx)
                    tot += sc[j]
                }
                for (i in range(hs)) {
                    var acc = 0.0
                    for (j in range(nkeys)) {
                        let kpos = j < nctx ? lo + j : pos0 + (j - nctx)
                        acc += sc[j] * (j < nctx ? rv[ringoff + (kpos % w) * kvd + kh + i] : vb[(j - nctx) * kvd + kh + i])
                    }
                    if (arm == 1) {
                        o_ref[r * qd + h * hs + i] = acc / tot
                    } elif (arm == 0) {
                        o_open[r * qd + h * hs + i] = acc / tot
                    } else {
                        o_both[r * qd + h * hs + i] = acc / tot
                    }
                }
            }
        }
    }
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let kt = kernel_of(@@enc_dflash_attn_tile)
        let kf = kernel_of(@@enc_dflash_flash)
        let km = kernel_of(@@enc_dflash_attn_merge)
        var pso_t = flash ? (mc |> keep_stamp(kf, err)) : (mc |> keep_stamp(kt, err))
        return if (!pso_ok(t, "{tag} tile", pso_t, err))
        var pso_m = mc |> keep_stamp(km, err)
        return if (!pso_ok(t, "{tag} merge", pso_m, err))
        let pq = mc |> in_(q, rbase * qd)
        let pkb = mc |> in_(kb, rbase * kvd)
        let pvb = mc |> in_(vb, rbase * kvd)
        let prk = mc |> in_plain(rkh)
        let prv = mc |> in_plain(rvh)
        let pieces = int(df_flash_pieces(int64(lo), int64(nctx)))
        let partials = nheads * rows * (flash ? pieces : tiles) * (hs + 2)
        let ptp = mc |> out_(partials, 0, 8)
        let po = mc |> out_(rows * qd, rbase * qd, 8)
        var ka = GkDflashAttnArgs(rows = uint(rows), pos0 = uint(pos0), lo = uint(lo), nctx = uint(nctx), w = uint(w), hs = uint(hs),
            nheads = uint(nheads), grp = uint(grp), scale = scale, rbase = uint(rbase), koff = uint(ringoff), voff = uint(ringoff),
            causal = causal ? 1u : 0u)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            if (flash) {
                var fa = DfFlashArgs(rows = uint(rows), pos0 = uint(pos0), lo = uint(lo), nctx = uint(nctx), w = uint(w), nheads = uint(nheads),
                    grp = uint(grp), scale = scale, rbase = uint(rbase), koff = uint(ringoff), voff = uint(ringoff), pieces = uint(pieces),
                    causal = ka.causal)
                if (pieces == 1) {   // one piece: the kernel writes the joined rows itself
                    fa.direct = 1u
                    invoke(kf.enc, enc, pso_t, mc.buf[pq], mc.buf[pkb], mc.buf[pvb], mc.buf[prk], mc.buf[prv], mc.buf[po], fa, 1l,
                        gk_dflash_attn_tile_wgs(int64(rows), int64(nheads), int64(grp), 1l))
                } else {
                    invoke(kf.enc, enc, pso_t, mc.buf[pq], mc.buf[pkb], mc.buf[pvb], mc.buf[prk], mc.buf[prv], mc.buf[ptp], fa, int64(pieces),
                        gk_dflash_attn_tile_wgs(int64(rows), int64(nheads), int64(grp), 1l))
                    var kma = ka   // the merge reads the pieces as its key tiles
                    kma.nctx = uint(pieces * int(GK_DFLASH_ATTN_TILE) - rows)
                    invoke(km.enc, enc, pso_m, mc.buf[ptp], mc.buf[po], kma, int64(nheads * rows))
                }
            } else {
                invoke(kt.enc, enc, pso_t, mc.buf[pq], mc.buf[pkb], mc.buf[pvb], mc.buf[prk], mc.buf[prv], mc.buf[ptp], ka,
                    gk_dflash_attn_tile_wgs(int64(rows), int64(nheads), int64(grp), int64(tiles)))
                invoke(km.enc, enc, pso_m, mc.buf[ptp], mc.buf[po], ka, int64(nheads * rows))
            }
        }
        return if (!ran)
        let lead = rbase * qd
        var inscope o_all <- df_plane_and_past(mc, "{tag} po", po, lead + rows * qd, NAN_SENTINEL)
        var inscope o_run <- [for (i in range(rows * qd)); o_all.run[lead + i]]
        var ahead_moved = 0
        for (i in range(lead)) {
            ahead_moved += o_all.run[i] == o_all.run[i] ? 1 : 0
        }
        var inscope tp_all <- df_plane_and_past(mc, "{tag} ptp", ptp, partials, NAN_SENTINEL)
        check_rows(t, "{tag} vs the in-test softmax", o_run, o_ref, BAR_APPROX, qd, hs)
        t |> equal(o_all.moved + ahead_moved, 0, "{tag}: the rows ahead of the block and the slots past it keep their sentinel")
        t |> equal(tp_all.moved, 0, "{tag}: no workgroup lands past the partials")
        var inscope o_next <- [for (i in range(rows * qd)); o_ref[(i + qd) % (rows * qd)]]
        check_exceeds(t, "{tag} control: each row's answer a row over lands off the device's rows", o_run, o_next, BAR_APPROX)
        if (window_ctl) {
            check_exceeds(t, "{tag} control: the softmax with no window lands off the device's rows", o_run, o_open, BAR_APPROX)
        }
        if (causal) {
            check_exceeds(t, "{tag} control: the softmax that attends both ways lands off the device's rows", o_run, o_both, BAR_APPROX)
        }
    }
}

//! one element of a table row by the format's own arithmetic, off the table's bytes: an IQ4_NL block's f16 d times its nibble's
//! codebook value, or the sharded affine table's bf16 scale times its 4-bit code plus its bf16 bias
def private ngram_oracle_elem(tab : array<uint8>; row, e, hd, shard : int64; a4g32 : bool) : float {
    let g = e / 32l
    let j = e % 32l
    if (!a4g32) {
        let kv = fixed_array<int>(-127, -104, -83, -65, -49, -35, -22, -10, 1, 13, 25, 38, 53, 69, 89, 113)
        let bp = row * (hd / 32l) * 18l + g * 18l
        let nib = int(tab[bp + 2l + j % 16l])
        return float(kv[j < 16l ? nib & 15 : nib >> 4]) * f16_to_f32(uint(tab[bp]) | (uint(tab[bp + 1l]) << 8u))
    }
    let code_row = hd / 2l
    let pair_row = hd / 16l
    let sbase = (row / shard) * shard * (code_row + 2l * pair_row)
    let lr = row % shard
    let sp = sbase + shard * code_row + lr * pair_row + g * 2l
    let bp = sp + shard * pair_row
    let code = (int(tab[sbase + lr * code_row + g * 16l + j / 2l]) >> (int(j & 1l) * 4)) & 15
    let scale = uint_bits_to_float((uint(tab[sp]) | (uint(tab[sp + 1l]) << 8u)) << 16u)
    let bias = uint_bits_to_float((uint(tab[bp]) | (uint(tab[bp + 1l]) << 8u)) << 16u)
    return scale * float(code) + bias
}

let private ORACLE_NO_ID = 0xffffffffu   //! a context slot with no token, as the oracle reads it: the kernel's `NGRAM_ID_NONE`

//! the heads of the token at `own` of `stream` by plain arithmetic: each head's table row off the hash of the token and its
//! predecessors - an EOS or a missing id cuts the context, itself and every older slot reading as EOS - then the row's elements
def private ngram_oracle_row(m : Model; stream : array<uint>; own : int64; a4g32 : bool; var dst : array<float>; at : int64) {
    let c = m.config
    let per = c.ple_heads_per_ngram
    let hd = c.ple_head_dim
    let eos = uint(c.ple_eos_token)
    for (h in range64((c.ple_ngram_size - 1l) * per)) {
        var mixed = uint64(stream[own]) * m.ple_mult[0]
        var cut = false
        for (k in range64(1l, h / per + 2l)) {
            let raw = stream[own - k]
            cut = cut || raw == ORACLE_NO_ID || raw == eos
            mixed ^= uint64(cut ? eos : raw) * m.ple_mult[k]
        }
        let row = int64(mixed % uint64(m.ple_head_vocab[h])) + m.ple_head_off[h]
        for (e in range64(hd)) {
            dst[at + h * hd + e] = ngram_oracle_elem(m.ngram_tab, row, e, hd, m.ngram_shard_rows, a4g32)
        }
    }
}

//! the device's n-gram gather against the plain-arithmetic oracle - which the engine's `ngram_gather` is held to as well - over a
//! table of one form: eight rows of one batch behind a session window whose older id is missing, an EOS in the batch - so a row's own EOS, an EOS one back and an EOS two back, and the missing id two back;
//! each row has its own context, or under `nhost` above 0 the rows are one token list split - its first `nhost` ids in the id
//! buffer, the rest in the token buffer
def private ngram_gather_gate(t : T?; var dev, queue; a4g32 : bool; nhost : int = 0; hd : int = 128) {
    let tag = "ngram_gather {a4g32 ? "a4g32" : "iq4nl"} {nhost > 0 ? "one list" : "a context a row"} nhost={nhost} hd={hd}"
    with_metal_cell(dev, queue) $(var mc : MetalCell) {
        var err : string
        let st = stamp_of(@@enc_ngram_gather_c)
        var pso = mc |> keep_stamp(st, err)
        return if (!pso_ok(t, tag, pso, err))
        let NS = 3l
        let PER = 8l
        let HEADS = (NS - 1l) * PER
        let HD = int64(hd)
        let EOS = 7l
        let SHARD = 64l
        var inscope m = Model()
        m.config.ple_ngram_size = NS
        m.config.ple_heads_per_ngram = PER
        m.config.ple_head_dim = HD
        m.config.ple_eos_token = EOS
        m.ple_mult <- [23703573157769ul, 20109073645365ul, 8052911324071ul]
        var rows = 0l
        for (h in range64(HEADS)) {
            m.ple_head_off |> push(rows)
            m.ple_head_vocab |> push(199l + 6l * h)
            rows += 199l + 6l * h
        }
        rows = ((rows + SHARD - 1l) / SHARD) * SHARD
        let groups = HD / 32l
        m.ngram_rows = rows
        m.ngram_type = a4g32 ? GGML_TYPE_NGRAM_A4G32 : GGML_TYPE_IQ4_NL
        m.ngram_row_bytes = a4g32 ? HD / 2l + 4l * groups : 18l * groups
        m.ngram_shard_rows = a4g32 ? SHARD : 0l
        m.ngram_tab |> resize(rows * m.ngram_row_bytes)
        var seed = 0x5eedu
        for (b in m.ngram_tab) {
            seed = seed * 1664525u + 1013904223u
            b = uint8(seed >> 24u)
        }
        //! the scale halves hold finite values of mixed sign: the byte fill alone would land infinities and NaNs among them
        if (a4g32) {
            let code_row = HD / 2l
            let pair_row = groups * 2l
            for (sh in range64(rows / SHARD)) {
                let pairs = sh * SHARD * (code_row + 2l * pair_row) + SHARD * code_row
                for (i in range64(SHARD * pair_row)) {   //! the shard's scales, then its biases: a bf16 is a float's high half
                    seed = seed * 1664525u + 1013904223u
                    let w = float_bits_to_uint((float(seed >> 20u) - 2048.0) * 0.001) >> 16u
                    m.ngram_tab[pairs + i * 2l] = uint8(w & 0xffu)
                    m.ngram_tab[pairs + i * 2l + 1l] = uint8(w >> 8u)
                }
            }
        } else {
            for (blk in range64(rows * groups)) {
                seed = seed * 1664525u + 1013904223u
                let w = uint(f32_to_f16((float(seed >> 20u) - 2048.0) * 0.001))
                m.ngram_tab[blk * 18l] = uint8(w & 0xffu)
                m.ngram_tab[blk * 18l + 1l] = uint8(w >> 8u)
            }
        }
        var inscope s = Session()
        s.ple_prev <- [-1l, 5l]
        let toks <- [11l, 900l, 4321l, EOS, 17l, 248000l, 3l, 3l]
        let nr = long_length(toks)
        t |> equal(nr, 8l, "{tag}: the batch is the eight rows the cell names")
        t |> equal(NGRAM_ID_NONE, ORACLE_NO_ID, "{tag}: the oracle's missing id is the kernel's")
        let TAIL = 64l   //! past the last head's row: the lanes of its last threadgroup past the row's end write nothing there
        var inscope engine : array<float>
        engine |> resize(nr * HEADS * HD)
        var inscope ids : array<uint>
        for (r in range64(nr)) {
            unsafe {
                ngram_gather(m, s, toks, r, addr(engine[r * HEADS * HD]))
            }
        }
        //! the stream's tokens behind its window, oldest first, where -1 is none: the split list, or a row's NS ids cut from it
        var inscope stream : array<uint>
        for (w in s.ple_prev) {
            stream |> push(w < 0l ? NGRAM_ID_NONE : uint(w))
        }
        for (tok in toks) {
            stream |> push(uint(tok))
        }
        var inscope want : array<float>
        want |> resize(nr * HEADS * HD + TAIL)
        for (r in range64(nr)) {
            ngram_oracle_row(m, stream, r + NS - 1l, a4g32, want, r * HEADS * HD)
        }
        var off_engine = 0
        for (i in range64(nr * HEADS * HD)) {
            off_engine += want[i] != engine[i] ? 1 : 0
        }
        t |> equal(off_engine, 0, "{tag}: the engine's gather is the oracle's bit for bit")
        for (i in range64(nr * HEADS * HD, nr * HEADS * HD + TAIL)) {
            want[i] = PAD_SENTINEL
        }
        var inscope toklist : array<uint>
        if (nhost > 0) {
            for (j in range(length(stream))) {
                if (j < nhost) {
                    ids |> push(stream[j])
                } else {
                    toklist |> push(stream[j])
                }
            }
        } else {
            for (r in range64(nr)) {
                for (k in range64(NS)) {
                    ids |> push(stream[r + k])
                }
            }
        }
        var inscope meta : array<uint64>
        meta |> push_from(m.ple_mult)
        for (v in m.ple_head_vocab) {
            meta |> push(uint64(v))
        }
        for (o in m.ple_head_off) {
            meta |> push(uint64(o))
        }
        var pa = NgramGatherArgs(nsize = uint(NS), nhost = uint(nhost), per = uint(PER), heads = uint(HEADS), hd = uint(HD), eos = uint(EOS),
            form = a4g32 ? NGRAM_FORM_A4G32 : NGRAM_FORM_IQ4NL, shard_rows = uint(SHARD))
        let bids = mc |> in_plain(ids)
        let btok = nhost > 0 ? mc |> in_plain(toklist) : bids   //! unsplit, the token buffer is never read: any buffer binds
        let bmeta = mc |> in_plain(meta)
        let btab = mc |> in_plain(m.ngram_tab)
        let bemb = mc |> out_words(int(nr * HEADS * HD + TAIL), PAD_SENTINEL)
        let ran = mc |> cell_record(t, tag) $(enc : MetalComputeEncoder?) {
            stamp_run(st, pso) {
                invoke(st.enc, enc, mc.buf[bids], 0ul, mc.buf[bmeta], 0ul, mc.buf[btab], mc.buf[bemb], 0ul, pa, mc.buf[btok], 0ul, (HD + 63l) / 64l, nr * HEADS)
            }
        }
        return if (!ran)
        //! control: the rows the cuts reach differ from their uncut neighbours' - row 0 and row 1 share no head row by the hash alone
        var same01 = 0
        for (i in range64(HEADS * HD)) {
            same01 += want[i] == want[HEADS * HD + i] ? 1 : 0
        }
        t |> success(same01 * 2 < int(HEADS * HD), "{tag}: control - two rows' gathers differ ({same01} of {HEADS * HD} elements equal)")
        check_buf(t, tag, mc.buf[bemb], want, BAR_BITS, Shape(row_width = int(HD)))
    }
}

[test(description = "The Metal decode and tower elementwise corpus - argmax and draft top-k, accept and draw, embed gathers, add-rms and norms, activations, im2col, whisper-decoder, hyper-connection mixer and PLE kernels - matches direct CPU oracles on served and tail shapes.")]
def test_metal_misc_kernels(t : T?) {
    t |> run("decode elementwise/misc kernels == direct CPU oracles") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            with_metal_gate(t) $(var dev : MetalDevice?; var queue : MetalCommandQueue?) {
                copy_row_gate(t, dev, queue, 1000)
                copy_row_gate(t, dev, queue, 1000, far = true)
                copy_bytes_gate(t, dev, queue, 1000, 4, 8)
                copy_bytes_gate(t, dev, queue, 1027, 3, 6)   //! both offsets and the count off the 4-byte grid: a 102-byte codec row's run
                dn_tape_gate(t, dev, queue, false, 96, 16, 4, 3)
                dn_tape_gate(t, dev, queue, true, 96, 16, 4, 3)
                dn_tape_gate(t, dev, queue, true, 40, 72, 7, 2)   //! the beta rows wider than the conv rows: the grid follows the wider
                argmax_rows_gate(t, dev, queue, 5, 5000)        // the same-slab verify's per-row accept walk
                argmax_rows_gate(t, dev, queue, 9, 700)         // MTP_MAX_ROWS rows, n below one threadgroup
                argmax_two_pass_gate(t, dev, queue, 1, 248320)  // the served vocab, one row: the token step's pick
                argmax_two_pass_gate(t, dev, queue, 9, 5000)    // the verify's rows, slices of 79 ids
                argmax_two_pass_gate(t, dev, queue, 5, 700)     // slices of 11 ids, under a threadgroup's threads
                argmax_two_pass_gate(t, dev, queue, 3, 40)      // fewer ids than slices: most slices empty
                cls_select_gate(t, dev, queue, 262144)
                cls_select_gate(t, dev, queue, 1000)
                cls_select_gate(t, dev, queue, 248320)   //! the served vocab: a tail stride under a whole subgroup's worth
                for (leg in df_topk_legs()) {
                    df_topk_gate(t, dev, queue, leg)
                }
                df_conv_gate(t, dev, queue, 96, 8, 8, 0, 0, 0)
                df_conv_gate(t, dev, queue, 96, 8, 8, 1, 4, 395)        // the output side's taps past a foreign layer's, two blocks of four rows
                df_conv_gate(t, dev, queue, 5120, 16, 8, 1, 0, 20480)   // the 27B drafter's shape: the FFN's base behind the attention's
                df_qkn_gate(t, dev, queue, 64, 3, 4, 37, false)
                df_qkn_gate(t, dev, queue, 128, 32, 8, 3000, true)      // the 27B drafter's queries, over the plane they lie in
                df_attn_gate(t, dev, queue, 128, 12, 3, 8, 2048, 3000, 953, 2047, false)   // the E2B drafter's shape: 24 queries a key-value head in three chunks, nine key tiles, the window masking the later rows' furthest keys
                df_attn_gate(t, dev, queue, 64, 4, 2, 5, 300, 400, 101, 299, true)       // ten queries a head: a short last chunk, two tiles, the window's edge inside the ring
                df_attn_gate(t, dev, queue, 128, 12, 3, 8, 2048, 3000, 953, 2047, false, true)   // the matrix kernel at the E2B drafter's shape: eight pieces, a ring that wraps inside the context
                df_attn_gate(t, dev, queue, 128, 4, 2, 5, 128, 400, 273, 127, true, true)        // ... ten queries a head in two chunks, one piece, the window's edge inside the ring
                df_attn_gate(t, dev, queue, 128, 12, 3, 8, 6000, 4500, 0, 4500, false, true)     // ... a dense layer: no window, sixteen pieces, the context from position 0
                df_attn_gate(t, dev, queue, 64, 4, 2, 5, 300, 400, 101, 299, true, false, 5)        // the panel's second block: the scalar tiles
                df_attn_gate(t, dev, queue, 128, 12, 3, 8, 2048, 3000, 953, 2047, false, true, 8)   // ... the matrix kernel's pieces and the merge
                df_attn_gate(t, dev, queue, 128, 4, 2, 5, 128, 400, 273, 127, true, true, 5)        // ... the matrix kernel's one piece, written by the kernel
                df_attn_gate(t, dev, queue, 128, 16, 8, 8, 2048, 3000, 2997, 3, false, false, 0, true)   // a causal drafter (Qwen4's heads: sixteen on two) over three ring keys, so the block's own rows carry the softmax: the scalar tiles
                df_attn_gate(t, dev, queue, 128, 16, 8, 8, 2048, 3000, 2997, 3, false, true, 0, true)    // ... the matrix kernel
                df_attn_gate(t, dev, queue, 128, 4, 2, 5, 128, 400, 397, 3, false, true, 0, true)        // ... ten queries a head in two chunks
                df_walk_gate(t, dev, queue, KqFmt.q8, KqFmt.q8, 64, 300, 16)
                df_walk_gate(t, dev, queue, KqFmt.k4, KqFmt.k6, 256, 300, 16)
                df_walk_gate(t, dev, queue, KqFmt.k5, KqFmt.k4, 512, 200, 7)    //! two superblocks a row, the products under the 4096 a position stages
                df_walk_gate(t, dev, queue, KqFmt.k6, KqFmt.k5, 256, 200, 16)
                df_walk_gate(t, dev, queue, KqFmt.q8, KqFmt.k4, 256, 10, 16)   //! a candidate list past the row's ids: empty slots skipped
                df_walk_gate(t, dev, queue, KqFmt.nv4, KqFmt.nv4, 256, 300, 16)
                df_walk_gate(t, dev, queue, KqFmt.k4, KqFmt.nv4, 512, 200, 7)
                df_walk_split_gate(t, dev, queue, KqFmt.q8, KqFmt.q8, 64, 300, 16)
                df_walk_split_gate(t, dev, queue, KqFmt.q8, KqFmt.q8, 256, 300, 16)   //! the served drafters' rank: every lane a product row
                df_walk_split_gate(t, dev, queue, KqFmt.k4, KqFmt.k6, 256, 300, 16)
                df_walk_split_gate(t, dev, queue, KqFmt.k5, KqFmt.k4, 512, 200, 7)
                df_walk_split_gate(t, dev, queue, KqFmt.q8, KqFmt.k4, 256, 10, 16)    //! a candidate list past the row's ids: empty slots are no predecessor and no candidate
                df_walk_split_gate(t, dev, queue, KqFmt.nv4, KqFmt.nv4, 256, 300, 16)
                df_walk_soft_gate(t, dev, queue, KqFmt.q8, KqFmt.q8, 64, 300, 16, 1.0)
                df_walk_soft_gate(t, dev, queue, KqFmt.k4, KqFmt.k6, 256, 300, 16, 0.7)   //! the drafter's planes, the stream's temperature
                df_walk_soft_gate(t, dev, queue, KqFmt.q8, KqFmt.k4, 256, 10, 16, 1.0)    //! empty slots: no mass, never drawn
                df_accept_gate(t, dev, queue, 8, 248320, 3, false)   //! the 27B round's shape: eight rows of the served vocab
                df_accept_gate(t, dev, queue, 8, 248320, 0, false)
                df_accept_gate(t, dev, queue, 8, 248320, 7, false)   //! every draft accepted: the last row committed
                df_accept_gate(t, dev, queue, 5, 300, 2, true)       //! a draft slot the walk left empty
                df_accept_gate(t, dev, queue, 2, 1000, 1, false)
                df_accept_gate(t, dev, queue, 8, 300, 5, false, 4)    //! the kept depth ends inside the matching run: three accepted, not five
                df_accept_gate(t, dev, queue, 8, 300, 2, false, 6)    //! ... and past the mismatch: the count is the drafts'
                df_depth_gate(t, dev, queue, KqFmt.q8, KqFmt.q8, 64, 300, 16, [0.0, 1.0e-6, 0.05, 0.25, 0.5, 0.9, 0.999])
                df_depth_gate(t, dev, queue, KqFmt.k4, KqFmt.k6, 256, 300, 16, [0.0, 0.01, 0.1, 0.25, 0.5, 0.75, 0.95])
                df_next_gate(t, dev, queue, 8, 7, 0, 0, 0)     //! every draft accepted: the full count's block
                df_next_gate(t, dev, queue, 8, 3, 0, 0, 0)
                df_next_gate(t, dev, queue, 8, 0, 0, 3, 0)     //! the first draft rejected: count 0, stop ids that match nothing
                df_next_gate(t, dev, queue, 8, 5, 4, 0, 0)     //! the kept depth ends inside the matching run
                df_next_gate(t, dev, queue, 8, 6, 0, 5, 2)     //! a stop among the accepted drafts: the round commits through it
                df_next_gate(t, dev, queue, 8, 2, 0, 5, 4)     //! ... past the run: it cuts nothing
                df_next_gate(t, dev, queue, 6, 5, 0, 32, 5)    //! the run's last draft the stop, the stop list full
                df_cap_rows_gate(t, dev, queue, 8, 8, 2048, 8)   //! the 35B round's captures: eight layers of eight rows
                df_cap_rows_gate(t, dev, queue, 8, 5, 96, 6)     //! rows taken short of the image's, a width off the threadgroup's
                df_cap_rows_gate(t, dev, queue, 2, 3, 64, 2)
                df_take_gate(t, dev, queue, 8, 256, 0, 3)
                df_take_gate(t, dev, queue, 5, 100, 2, 3)        //! rows off the threadgroup's width, into the last part
                df_cap_rows_gate(t, dev, queue, 4, 3, 64, 3)     //! the kargs block gate's shape
                kargs_block_gate(t, dev, queue)
                sel_draw_gate(t, dev, queue, 1000)
                sel_draw_gate(t, dev, queue, 248320)
                embed_q8_gate(t, dev, queue, 512, 3, 2)
                for (f in [KqFmt.q51, KqFmt.iq4nl32, KqFmt.q4032, KqFmt.q5032]) {
                    embed_b32_gate(t, dev, queue, f, 96, 5, 0)
                    embed_b32_gate(t, dev, queue, f, 2048, 7, 7 * 64)   //! past a whole other table's blocks: an untied table's offset
                    embed_b32_gate(t, dev, queue, f, 96, 5, 3, 3)       //! a table off a superblock: three blocks past the bind
                    //! ... and a row of nine blocks past a bind every four blocks (q51's 20- and 4-byte blocks) or eight (the 2-byte scales)
                    embed_b32_gate(t, dev, queue, f, 288, 4, 7 * 64 + 13, f == KqFmt.q51 ? 1 : 5)
                }
                for (f in [KqFmt.mlx4, KqFmt.mlx8, KqFmt.mlx4b, KqFmt.mlx8b, KqFmt.mlx6b]) {   //! the affine tables: whole 64-groups, so a table and its rows start on an even block
                    embed_b32_gate(t, dev, queue, f, 128, 5, 0)
                    embed_b32_gate(t, dev, queue, f, 2048, 7, 7 * 64)
                    embed_b32_gate(t, dev, queue, f, 192, 5, 6, 6)                //! three groups a row, six blocks past the bind
                    embed_b32_gate(t, dev, queue, f, 320, 4, 7 * 64 + 14, 6)      //! five groups a row past a bind every eight blocks
                }
                for (f in [KqFmt.q20, KqFmt.q10]) {   //! the low-bit tables: whole scale groups, a bind every 16 blocks (q20) or 32 (q10)
                    embed_b32_gate(t, dev, queue, f, 128, 5, 0)
                    embed_b32_gate(t, dev, queue, f, 2048, 7, 7 * 64)
                    embed_b32_gate(t, dev, queue, f, 256, 5, 12, 12)                              //! two groups a row (four on q20), twelve blocks past the bind
                    embed_b32_gate(t, dev, queue, f, 384, 4, 7 * 64 + 20, f == KqFmt.q20 ? 4 : 20)   //! three groups a row past a table at block 468
                }
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_k4), 4, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_k5), 5, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_k6), 6, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_iq4xs), 44, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_iq3s4), 35, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_iq4nl), 45, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_q40), 40, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_nv4), 49, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_k3), 3, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_k2), 2, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_tq2), 22, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_iq1s), 13, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_iq1m), 16, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_tq1), 21, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_iq3s), 33, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_iq3xxs), 34, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_iq2s), 23, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_iq2xs), 24, 512, 5)
                embed_kq_gate(t, dev, queue, stamp_of(@@enc_embed_kq_iq2xxs), 25, 768, 5)
                embed_f32_gate(t, dev, queue, 96, 5, 3, 0)
                embed_f32_gate(t, dev, queue, 512, 3, 2, 64)
                for (st in fixed_array(ArStamp.plain, ArStamp.pre, ArStamp.pre_add)) {
                    add_rms_gate(t, dev, queue, st, true, 1500, 1, 1.0)
                    add_rms_gate(t, dev, queue, st, true, 1024, 1, 0.5)    //! the gemma4 layer_out_scale slot
                    add_rms_gate(t, dev, queue, st, false, 1500, 3, 0.75)
                    add_rms_gate(t, dev, queue, st, false, 4096, 2, 1.0)    //! the slab's whole width
                    add_rms_gate(t, dev, queue, st, true, 5376, 1, 0.75)    //! past the slab: the gemma-4 31B's row
                    add_rms_gate(t, dev, queue, st, false, 5376, 3, 0.75)
                    add_rms_gate(t, dev, queue, st, false, 8192, 2, 1.0)    //! twice the slab
                }
                for (st in fixed_array(ArStamp.plain_hx, ArStamp.pre_hx)) {
                    add_rms_gate(t, dev, queue, st, false, 1500, 3, 0.75)
                    add_rms_gate(t, dev, queue, st, false, 5376, 3, 0.75)
                }
                for (st in fixed_array(ArStamp.plain, ArStamp.plain_hx, ArStamp.pre, ArStamp.pre_hx, ArStamp.pre_add)) {
                    add_rms_gate(t, dev, queue, st, false, 2560, 5, 0.75, true)
                    add_rms_gate(t, dev, queue, st, false, 4096, 2, 1.0, true)
                    add_rms_gate(t, dev, queue, st, false, 5376, 5, 0.75, true)
                    add_rms_gate(t, dev, queue, st, false, 5376, 1, 0.75, false, true)
                    add_rms_gate(t, dev, queue, st, false, 5376, 4, 0.75, false, true)
                    add_rms_gate(t, dev, queue, st, false, 8192, 2, 1.0, false, true)
                }
                qk_norm_gate(t, dev, queue, 64, 4, 2, 2, false)     // in-place decode shape
                qk_norm_gate(t, dev, queue, 64, 4, 2, 2, true)      // the no-wv V-fusion shape
                qk_norm_gate(t, dev, queue, 128, 2, 1, 1, false)
                qk_norm_gate(t, dev, queue, 512, 2, 1, 2, false)     // past the 256 lanes: a second element a lane (gemma-4's global heads)
                qk_norm_gate(t, dev, queue, 96, 3, 1, 2, true)       // a head off the lane lattice
                qk_norm_gate(t, dev, queue, 256, 4, 2, 2, false, QKN_V_NORM)   // gemma-4's v-norm in the same dispatch (the block-codec decode)
                qk_norm_gate(t, dev, queue, 512, 2, 1, 2, false, QKN_V_FK)     // ... and its no-wv global layers: V off the pre-norm K
                // the tanh-form CPU geglu; the GPU's exp identity agrees inside the approx bar
                ew2_act_gate(t, dev, queue, "geglu", stamp_of(@@enc_geglu), 800) $(var want : array<float>; g, u : array<float>) {
                    geglu(want, u, int64(length(g)))
                }

                // ===== tower primitives =====
                layernorm_gate(t, dev, queue, 384, 4, 1.0e-5, false)    // whisper-tiny d; strided tail
                layernorm_gate(t, dev, queue, 896, 2, 1.0e-5, false)    // qwen3a d
                layernorm_gate(t, dev, queue, 1280, 2, 1.0e-5, false)   // whisper-large d
                layernorm_gate(t, dev, queue, 3840, 3, 1.0e-5, false)   // gemma4uv n_embd
                layernorm_gate(t, dev, queue, 6912, 3, 1.0e-5, false)   // gemma4uv patch_dim - widest row
                layernorm_gate(t, dev, queue, 1280, 1, 1.0e-5, false)   // single-row grid
                layernorm_gate(t, dev, queue, 100, 2, 1.0e-5, false)    // smaller than a simdgroup stride
                layernorm_gate(t, dev, queue, 1280, 2, 1.0e-3, false)   // non-default eps: the uniform is live
                layernorm_gate(t, dev, queue, 1280, 2, 1.0e-5, true)    // IN PLACE - the gemma4uv production shape
                gelu_flavor_gate(t, dev, queue, 800, true)     // %64 != 0 tail guard
                gelu_flavor_gate(t, dev, queue, 1000, true)
                gelu_flavor_gate(t, dev, queue, 5120, true)    // whisper-large n_ff
                gelu_flavor_gate(t, dev, queue, 800, false)
                gelu_flavor_gate(t, dev, queue, 5120, false)
                gelu_form_delta(t)
                rms_gate(t, dev, queue, 3840, 3, 1.0e-6, false, RmsStamp.rows)
                rms_gate(t, dev, queue, 2048, 3, 1.0e-6, true, RmsStamp.hx)
                rms_gate(t, dev, queue, 300, 5, 1.0e-6, true, RmsStamp.tw)   //! the row past the 256-thread stride
                rms_gate(t, dev, queue, 70, 3, 1.0e-6, true, RmsStamp.tw)
                rms_gate(t, dev, queue, 512, 2, 1.0e-6, true, RmsStamp.tw)   //! two whole trips of the stride, no tail
                ew2_hx_gate(t, dev, queue, false, true, false, 3, 2048, 3)
                ew2_hx_gate(t, dev, queue, true, true, false, 3, 2048, 3)
                // the bound-total stamps: 40 live rows of 64 inside a 96-row launch, all four combine/twin arms
                ew2_hx_gate(t, dev, queue, false, true, true, 40, 64, 96)
                ew2_hx_gate(t, dev, queue, false, false, true, 40, 64, 96)
                ew2_hx_gate(t, dev, queue, true, true, true, 40, 64, 96)
                ew2_hx_gate(t, dev, queue, true, false, true, 40, 64, 96)
                pos_add_gate(t, dev, queue, 98, 64, 14, 1120)   // 672x336 grid: NON-square, axis order visible
                pos_add_gate(t, dev, queue, 49, 64, 7, 1120)
                q3v_stem_gate(t, dev, queue, 6, 4, 70)   //! a non-square grid at a width off the 64-thread group
                patch_im2col_gate(t, dev, queue, 24, 16, 4, 0, 1.0, 0.0)
                patch_im2col_gate(t, dev, queue, 28, 14, 7, 13, 2.0, -1.0)   //! the padded stride, gemma4v's pixel map
                q3v_stem_gate(t, dev, queue, 8, 8, 64)    // square control
                clamp_gate(t, dev, queue, 1000, CLAMP_IN, false)    // separate dst, %64 tail
                clamp_gate(t, dev, queue, 1000, CLAMP_OUT, true)    // in place
                // the CPU's f16-table GEGLU-quick: the kernel's binary16 round trips land on its table values, so the approx bar (one f16 ulp of form slack)
                geglu_gate(t, dev, queue, 3072 * 3, 3072)   // the E2B ffn width
                geglu_gate(t, dev, queue, 100, 100)         // %64 tail
                rope2d_gate(t, dev, queue, 36, 12, 64)         // the E2B 96x96 grid shape (6x6 patches)
                rope2d_gate(t, dev, queue, 5, 2, 8)            // tiny: one head pair, q = 2
                head_restride_gate(t, dev, queue, 7, 16, 72, 128)   // the gemma3v pad and its compact back
                head_restride_gate(t, dev, queue, 3, 2, 5, 5)       // identity at an odd width, %64 tail
                wdec_kv_h_gate(t, dev, queue, 3, 16, 2, 5, 20, true)    // the append into the resident f16 plane
                wdec_kv_h_gate(t, dev, queue, 3, 16, 2, 5, 20, false)   // ... with no bias row: the K store's form
                wdec_kv_h_gate(t, dev, queue, 1, 16, 2, 4, 20, false, 16, 48)   // the fused-QKV row's K pick (soff = d, a 3d row)
                wdec_kv_h_gate(t, dev, queue, 1, 16, 2, 4, 20, true, 32, 48)    // ... its V pick with the bias row
                wdec_kv_h_gate(t, dev, queue, 5, 16, 2, 1, 12, true)            // a total of 80, off the 64-thread group: the grid guard
                wdec_kv_h_gate(t, dev, queue, 96, 128, 2, 0, 96, false)         // the cross K/V shape (t0 = 0, tstride = ta), whisper's head of 64
                wdec_kv_h_gate(t, dev, queue, 96, 128, 2, 0, 96, true)          // ... the V store's bias row
                wdec_attn_pc_gate(t, dev, queue, 1, 128, 2, 600, 600, false)   // 3 chunks, full last chunk boundary
                wdec_attn_pc_gate(t, dev, queue, 3, 128, 2, 300, 259, true)    // causal rows crossing a chunk edge
                wdec_attn_pc_gate(t, dev, queue, 1, 128, 2, 256, 256, false)   // exactly one chunk
                bias_rows_gate(t, dev, queue, 3, 128, false)
                bias_rows_gate(t, dev, queue, 2, 640, true)
                im2col3_gate(t, dev, queue, 20, 16, 20, 1, true)    // conv1 shape: chmajor, s1, same len
                im2col3_gate(t, dev, queue, 10, 32, 20, 2, false)   // conv2 shape: row-major, s2, halved rows
                im2col3_gate(t, dev, queue, 7, 16, 13, 2, true)     // odd tail + the right pad edge
                im2col2d_gate(t, dev, queue, 10, 12, 1, 32, 1)      // conv1 shape: cin 1, K padded 9->32
                im2col2d_gate(t, dev, queue, 10, 8, 4, 36, 8)       // dense K, strided source (padded rows)
                im2col2d_gate(t, dev, queue, 5, 6, 4, 36, 4)        // odd grid, tight source
                cls_epi_gate(t, dev, queue, 900, 3, 7, 30.0)   //! a row off the threadgroup grid, three rows in the one dispatch
                cls_epi_gate(t, dev, queue, 2000, 1, 37, 0.0)  //! the pins alone
                cls_epi_gate(t, dev, queue, 900, 2, 0, 30.0)   //! the cap alone
                // ===== the hyper-connection mixer + the n-gram side input (qwen4exp) =====
                hc_norm_gate(t, dev, queue, 2560, 4, 1)      // the served shape, the single row
                hc_norm_gate(t, dev, queue, 100, 3, 5)       // under one threadgroup stride, five rows
                hc_lo_gate(t, dev, queue, 320, 4)
                hc_lo_gate(t, dev, queue, 100, 4)            // %64 tail
                hc_init_gate(t, dev, queue, 2560, 4, 1)
                hc_init_gate(t, dev, queue, 100, 3, 5)       // %64 tail, five rows
                hc_mix_gate(t, dev, queue, 2560, 4, 1)
                hc_mix_gate(t, dev, queue, 100, 3, 5)
                hc_combine_gate(t, dev, queue, 2560, 4, 1)
                hc_combine_gate(t, dev, queue, 100, 3, 5)
                hc_stream_mean_gate(t, dev, queue, 2560, 4, 1)
                hc_stream_mean_gate(t, dev, queue, 100, 3, 8)
                gemv_hcn_gate(t, dev, queue, 2560, 4, 320, true)   // the served mixer shape
                gemv_hcn_gate(t, dev, queue, 64, 3, 64, true)      // three streams: the inject pair's second row guarded off
                gemv_hcn_gate(t, dev, queue, 64, 3, 64, false)     // the head mixer: no inject rows
                gemv_hcn_gate(t, dev, queue, 2560, 4, 320, true, 2)   // the verify's two rows: the grid's y the row
                gemv_hcn_gate(t, dev, queue, 64, 3, 64, false, 3)
                gemv_sg_lo_gate(t, dev, queue, 320, 2560, 4)   // the served mixer shape
                gemv_sg_lo_gate(t, dev, queue, 64, 52, 2)      // two streams: four columns a threadgroup
                gemv_sg_lo_gate(t, dev, queue, 64, 96, 1)      // one stream: the mean is the gated row itself
                gemv_sg_lo_gate(t, dev, queue, 320, 2560, 4, 2)   // the verify's two rows
                gemv_sg_lo_gate(t, dev, queue, 64, 52, 2, 3)
                for (fa in [KqFmt.mlx4b, KqFmt.mlx6b, KqFmt.mlx8b]) {   //! the fused pair's affine arms: the pack's 6-bit trunk and 8-bit head mixers
                    gemv_hcn_aff_gate(t, dev, queue, fa, 2560, 4, 320, true)   // the served mixer shape
                    gemv_hcn_aff_gate(t, dev, queue, fa, 64, 3, 64, true)      // three streams: the inject pair's second row guarded off
                    gemv_hcn_aff_gate(t, dev, queue, fa, 64, 3, 64, false)     // the head mixer: no inject rows
                    gemv_hcn_aff_gate(t, dev, queue, fa, 2560, 4, 320, true, 2)   // the verify's two rows
                    gemv_sg_lo_aff_gate(t, dev, queue, fa, 320, 2560, 4)
                    gemv_sg_lo_aff_gate(t, dev, queue, fa, 64, 64, 2)          // two streams: four columns a threadgroup
                    gemv_sg_lo_aff_gate(t, dev, queue, fa, 64, 128, 1)         // one stream
                    gemv_sg_lo_aff_gate(t, dev, queue, fa, 320, 2560, 4, 2)    // the verify's two rows
                }
                hc_mix8_gate(t, dev, queue, 8)   // the eight-row mixer at Flash-Next's shape, the verify's eight rows
                hc_mix8_gate(t, dev, queue, 5)   // five live rows: the pad tokens' NaN table rows stay off the landing
                gemv_hc_gate(t, dev, queue, 2560, 3072, 4)   // wo's shape
                gemv_hc_gate(t, dev, queue, 101, 1664, 3)    // an odd row count: the pair's second row guarded off
                combine_sh_hc_gate(t, dev, queue, 2560, 10, 513, 512, 4)
                combine_sh_hc_gate(t, dev, queue, 300, 3, 5, 4, 3)
                ple_gate_gate(t, dev, queue, 2560, 4, 10, 17, 3, 1, false)   // the decode form: the ring bound three rows in, slot 7
                ple_gate_gate(t, dev, queue, 100, 4, 10, 0, 0, 1, false)     // slot 0 at offset 0, under a stride
                ple_gate_gate(t, dev, queue, 100, 4, 10, 30, 2, 6, true)     // the window form: six rows into the panel
                ple_conv_gate(t, dev, queue, 256, 4, 4, 3, 10, 0, 1, false)     // one live tap
                ple_conv_gate(t, dev, queue, 256, 4, 4, 3, 10, 5, 1, false)     // two live taps
                ple_conv_gate(t, dev, queue, 256, 4, 4, 3, 10, 25, 1, false)    // every tap live, the ring wrapped
                ple_conv_gate(t, dev, queue, 100, 3, 4, 3, 10, 12, 1, false)    // %64 tail, the first wrap
                ple_conv_gate(t, dev, queue, 100, 3, 4, 3, 10, 0, 14, true)     // the window form from position 0: taps before the sequence and inside the panel
                ple_conv_gate(t, dev, queue, 100, 3, 4, 3, 10, 23, 6, true)     // a later window: taps in the ring (wrapped) and in the panel
                ngram_gather_gate(t, dev, queue, false)
                ngram_gather_gate(t, dev, queue, true)
                ngram_gather_gate(t, dev, queue, false, 0, 160)   //! a head's row off the 64-lane threadgroup: the last one half live
                ngram_gather_gate(t, dev, queue, true, 0, 160)
                for (a4g32 in [false, true]) {   //! the list split after the window, and one token past it
                    ngram_gather_gate(t, dev, queue, a4g32, 2)
                    ngram_gather_gate(t, dev, queue, a4g32, 3)
                }
                mtl_toy_lens_gate(t, dev, queue, 1000)      // n%64 != 0 — the tail workgroup's guard
                dispatch_align_gate(t, dev, queue)
            }
        } else {
            t |> skip("das_metal is not built on this platform; misc kernel checks skipped")
        }
    }
}

// writes `src` into a per-tag temp directory and compiles it with this binary - the shared half
// of every lens-refusal fixture, whose claim is the child's exit code plus its diagnostic text
def private spawn_lens_compile(tag, src : string) : tuple<rc : int; out : string> =>
    spawn_compile_only(src, "lens_{tag}", 120.0)

//! the require preamble every lens fixture opens with
def private lens_fixture_head : string {
    return join([
        "options gen2",
        "options _dasllama_internal = true",
        "",
        "require dasllama/dasllama_lint public",
        "require das_metal",
        "require metal/msl_shader",
        "require dasllama/dasllama_metal_common",
        "require dasllama/dasllama_metal_lens",
        ""], "\n")
}

//! one [metal_kernel] method of the fixture class - `kann` is the annotation line, so a named
//! kernel and a derived one share this body
def private wg_kernel_method(kann, mname : string) : string {
    return join([kann,
        "    def {mname} \{",
        "        let i = gl_GlobalInvocationID.x",
        "        acc[gl_LocalInvocationID.x] = 1.0",
        "        ys[i] = acc[gl_LocalInvocationID.x]",
        "    \}"], "\n")
}

//! spawns a compile of a one-class [metal_dispatch] program carrying @workgroup state; `extra`
//! is spliced verbatim into the dispatch attribute list (the requires= grammar gate rides it).
//! A non-empty `stamp` replaces the hand-written attribute with that `stamp =` spec, so the
//! class's threadgroup memory can only come from the lens's own derivation - which the program's
//! main then names. `kname` gives the kernel the emitter's `name =` form, which moves every msl
//! global of that kernel onto the given stem; `twins` gives the class a second kernel method of
//! the stamp family's prefix.
def private spawn_wg_fixture(with_tgmem : bool; tag : string; extra : string = ""; stamp : string = "";
                             kname : string = ""; twins : bool = false; params : string = "n : int64";
                             kargs : string = "") : tuple<rc : int; out : string> {
    let tgarg = (with_tgmem ? "tgmem = \"wg_fixture_msl_tgmem\", " : "") + extra
    let attr = (empty(stamp)
        ? "[metal_dispatch(name = \"enc_wg_fixture\", pso = \"g_wg_fixture_pso\", {tgarg}tg = 64, grid = \"n/64\", params = \"{params}\")]"
        : "[metal_dispatch(stamp = \"{stamp}\", pso = \"g_wg_fixture_pso\")]")
    let kernname = !empty(kname) ? kname : (empty(stamp) ? "wg_fixture_msl" : "")
    let more = empty(kargs) ? "" : ", " + kargs
    let kann = (empty(kernname)
        ? (empty(kargs) ? "    [metal_kernel]" : "    [metal_kernel({kargs})]")
        : "    [metal_kernel(name = \"{kernname}\"{more})]")
    let kmethods = (twins
        ? wg_kernel_method(kann, "metal_moe_mulmm_one") + "\n" + wg_kernel_method(kann, "metal_moe_mulmm_two")
        : wg_kernel_method(kann, "kmain"))
    let derived = empty(kernname) ? "WgFixture_kmain_msl" : kernname
    let probe = (empty(stamp) || twins) ? "" : "    assert({derived}_tgmem > 0ul)"
    let src = join([
        lens_fixture_head(),
        attr,
        "class WgFixture \{",
        "    @ssbo @binding = 0 @role = \"write\" ys : array<float>",
        "    @workgroup acc : float[64]",
        "",
        kmethods,
        "\}",
        "",
        "var g_wg_fixture_pso : MetalComputePipeline?",
        "",
        "[export]",
        "def main() \{",
        probe,
        "    print(\"ok\\n\")",
        "\}"], "\n")
    return spawn_lens_compile(tag, src)
}

//! spawns a compile of a one-function program whose main carries `body` - the lens's host-side
//! call macros are refused at a call site, where no class annotation can reach them
def private spawn_lens_call(tag, body : string) : tuple<rc : int; out : string> {
    let src = join([
        lens_fixture_head(),
        "var g_wgf_slot : MetalBuffer?",
        "let g_wgf_source = \"msl source text\"",
        "",
        "[export]",
        "def main() \{",
        body,
        "\}"], "\n")
    return spawn_lens_compile(tag, src)
}

//! device-free: a driver's forward answer through `metal_served` - only a served one opens the GPU-served spin window
[test(description = "`metal_served` passes a forward's served or declined answer through unchanged; a served one opens the GPU-served dispatch window, a decline never opens it, and a later decline does not close it.")]
def test_metal_served(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let was = get_dispatch_gpu_served()
        set_dispatch_gpu_served(false)
        t |> success(!metal_served(false), "a declined forward passes through as declined")
        t |> success(!get_dispatch_gpu_served(), "and leaves the pool on the CPU window")
        t |> success(metal_served(true), "a served forward passes through as served")
        t |> success(get_dispatch_gpu_served(), "and opens the GPU-served window")
        t |> success(!metal_served(false), "a later decline still passes through")
        t |> success(get_dispatch_gpu_served(), "and the window stays until the next weights load")
        set_dispatch_gpu_served(was)
    } else {
        t |> skip("das_metal is not built on this platform; the Metal drivers are not compiled")
    }
}

//! the concatenated weight regions key on every piece: two concats over one first piece and two different second pieces each
//! hold their own bytes, and a repeat of either is its cached buffer
[test(description = "`upload_region_cat` keys its cache on every piece: two concats sharing a first piece hold their own second piece's bytes, a repeat returns the cached buffer, and exactly two regions are added.")]
def test_metal_region_cat_keys(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        with_metal_decode_gate(t) $(var _queue) {
            var inscope a <- [for (i in range(64)); float(i)]
            var inscope b <- [for (i in range(64)); 100.0 + float(i)]
            var inscope c <- [for (i in range(64)); 200.0 + float(i)]
            let rb = 256ul
            let regions0 = weight_regions_cached()
            unsafe {
                let ab = upload_region_cat(addr<void?>(a[0]), rb, addr<void?>(b[0]), rb)
                let ac = upload_region_cat(addr<void?>(a[0]), rb, addr<void?>(c[0]), rb)
                var inscope got_ab <- buf_download(ab, 128, type<float>)
                var inscope got_ac <- buf_download(ac, 128, type<float>)
                t |> equal(got_ab[64], 100.0, "the first concat's second piece is b's")
                t |> equal(got_ac[64], 200.0, "the second concat's second piece is c's, not the first concat's")
                t |> equal(got_ac[63], 63.0, "both concats lead with a")
                t |> success(upload_region_cat(addr<void?>(a[0]), rb, addr<void?>(b[0]), rb) == ab, "a repeat of the first concat is its cached buffer")
                t |> success(upload_region_cat(addr<void?>(a[0]), rb, addr<void?>(c[0]), rb) == ac, "... and of the second")
            }
            t |> equal(weight_regions_cached() - regions0, 2l, "two concats, two cached regions")
            bump_weights_epoch()
        }
    } else {
        t |> skip("das_metal is not built on this platform; the Metal drivers are not compiled")
    }
}

//! a weight region drops with its backing: a plain region over one owned plane and a concat over two others stay cached while
//! an unrelated plane and an unrelated image chunk are let go, and each drops (running the reload preps) when its own backing goes
[test(description = "The Metal region caches drop when a backing a cached region reads is let go - a plain region's plane, a concat's second piece - and stay cached, with no reload prep run, while an unrelated owned plane or an unrelated image chunk is let go")]
def test_metal_region_drop_follows_its_backing(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        with_metal_decode_gate(t) $(var _queue) {
            bump_weights_epoch()
            var held <- [for (i in range(64)); float(i)]
            var lead <- [for (i in range(64)); 100.0 + float(i)]
            var tail <- [for (i in range(64)); 200.0 + float(i)]
            var other <- [for (i in range(64)); 300.0 + float(i)]
            let rb = 256ul
            unsafe {
                plane_buffer(dasllama_metal_common::g_dev, addr<void?>(held[0]), rb, false)
                upload_region_cat(addr<void?>(lead[0]), rb, addr<void?>(tail[0]), rb)
            }
            t |> equal(weight_regions_cached(), 2l, "a plain region and a concat cached")
            let preps0 = reload_preps_run()
            release_plane(other)
            let chunk = image_chunk_alloc(16384ul, 16384ul)
            image_backing_release(chunk, 16384ul)
            t |> equal(weight_regions_cached(), 2l, "an unrelated plane and an unrelated image chunk let go leave both cached")
            t |> equal(reload_preps_run(), preps0, "... and run no reload prep")
            release_plane(held)
            t |> equal(weight_regions_cached(), 0l, "the plain region's plane let go drops the caches")
            t |> success(reload_preps_run() > preps0, "... through the reload preps")
            unsafe {
                upload_region_cat(addr<void?>(lead[0]), rb, addr<void?>(tail[0]), rb)
            }
            let preps1 = reload_preps_run()
            release_plane(tail)
            t |> equal(weight_regions_cached(), 0l, "a concat's second piece let go drops it")
            t |> success(reload_preps_run() > preps1, "... through the reload preps")
            release_plane(lead)
        }
    } else {
        t |> skip("das_metal is not built on this platform; the Metal drivers are not compiled")
    }
}

//! a four-layer shell, every other layer sliding at `window`, one 64-wide K/V head a layer
def private layout_shell(window : int64) : Model {
    var t = Model()
    t.config.n_layers = 4l
    t.config.n_heads = 1l
    t.config.n_kv_heads = 1l
    t.config.head_size = 64l
    t.config.dim = 64l
    t.config.sliding_window = window
    t.config.swa_pattern = 2l
    t.kv_row_prefix <- [0l, 64l, 128l, 192l]
    return <- t
}

//! device-free: the region's layout key names its layout - one field moved, the key moves
[test(description = "`kv_region_layout_key_of` is equal for two shells of one layout and moves when the sliding window, a row prefix, the layer count, the context, the KV ring pin or the prompt window changes; a ring that reaches the context lays flat.")]
def test_metal_region_layout_key(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        var a <- layout_shell(512l)
        var b <- layout_shell(512l)
        with_gpu_kv_ring(1) {
            let ka = kv_region_layout_key_of(a)
            t |> equal(kv_region_layout_key_of(b), ka, "two shells of one layout share a key (the control)")
            b.config.sliding_window = 256l
            t |> success(kv_region_layout_key_of(b) != ka, "another sliding window is another key")
            b.config.sliding_window = 512l
            b.kv_row_prefix[3] = 256l
            t |> success(kv_region_layout_key_of(b) != ka, "another row prefix is another key")
            b.kv_row_prefix[3] = 192l
            b.kv_row_prefix |> push(256l)
            t |> success(kv_region_layout_key_of(b) != ka, "another layer count is another key")
            set_gpu_kv_ring(0)
            t |> success(kv_region_layout_key_of(a) != ka, "the ring pin off is another key")
            set_gpu_kv_ring(1)
            a.config.seq_len += 64l
            t |> success(kv_region_layout_key_of(a) != ka, "another context is another key")
            a.config.seq_len -= 64l
            t |> equal(kv_region_layout_key_of(a), ka, "the context put back is the first key again")
            let pin0 = pf_window_rows_pin()
            set_pf_window_rows_pin(2l * PF_WINDOW_MIN)
            t |> success(kv_region_layout_key_of(a) != ka, "another prompt window - the rings' slack - is another key")
            let seq0 = a.config.seq_len
            a.config.seq_len = 8192l
            t |> success(kv_region_rings(a) > 0l, "a ring of the window and the prompt window under the context rings its layers")
            a.config.seq_len = 512l + 2l * PF_WINDOW_MIN
            t |> equal(kv_region_rings(a), 0l, "a ring that reaches the context lays its layers flat")
            a.config.seq_len = seq0
            set_pf_window_rows_pin(pin0)
            t |> equal(kv_region_layout_key_of(a), ka, "the window put back is the first key again")
        }
        delete a
        delete b
    } else {
        t |> skip("das_metal is not built on this platform; the Metal drivers are not compiled")
    }
}

//! device-free: the K-quant MoE twins' pick - a crowned family takes the twin at every shape, an uncrowned
//! box at or under the knee's mean rows an expert (the adaptive op's region), never past it
[test(description = "`metal_moe_kq_twin_pick` gives a crowned family the K-quant MoE twin at every shape, and an uncrowned box the twin only at or under the knee's mean rows per expert, never at a knee of 0.")]
def test_metal_moe_kq_twin_pick(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let was = set_metal_moe_kq_twin_avg(16l)
        t |> success(metal_moe_kq_twin_pick(true, 1024l, 8l, 256l), "a crowned family takes the twin at 32 rows an expert")
        t |> success(metal_moe_kq_twin_pick(false, 375l, 8l, 256l), "uncrowned, the house window's 11.7 rows an expert take the twin")
        t |> success(metal_moe_kq_twin_pick(false, 512l, 8l, 256l), "uncrowned, 16 rows an expert is the knee's last twin shape")
        t |> success(!metal_moe_kq_twin_pick(false, 544l, 8l, 256l), "uncrowned, 17 rows an expert take the base form")
        t |> equal(16l, set_metal_moe_kq_twin_avg(0l), "the knob answers the value it replaced")
        t |> success(!metal_moe_kq_twin_pick(false, 2l, 8l, 256l), "at a knee of 0 an uncrowned box never takes the twin")
        t |> success(metal_moe_kq_twin_pick(true, 2l, 8l, 256l), "and a crowned family still does")
        set_metal_moe_kq_twin_avg(was)
    } else {
        t |> skip("das_metal is not built on this platform; the Metal drivers are not compiled")
    }
}

[test(description = "The indexer's pick-list gather takes heads of 128 and 256 at 16 query heads a K/V head at most, naming the shape it has no stamp for; the home's indexer decline is empty for a model with no indexer and names the seat when it is off.")]
def test_metal_qsa_gather_heads(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        t |> success(qsa_gather_heads_ok(Config(head_size = 128l, n_heads = 32l, n_kv_heads = 2l)), "a head of 128 at 16 query heads a K/V head has a stamp")
        t |> success(qsa_gather_heads_ok(Config(head_size = 256l, n_heads = 16l, n_kv_heads = 2l)), "so does a head of 256")
        t |> success(!qsa_gather_heads_ok(Config(head_size = 64l, n_heads = 16l, n_kv_heads = 2l)), "a head of 64 has none")
        t |> success(find(qsa_gather_heads_why(Config(head_size = 64l, n_heads = 16l, n_kv_heads = 2l)), "a head of 64") >= 0, "and its reason names the head")
        t |> success(!qsa_gather_heads_ok(Config(head_size = 128l, n_heads = 34l, n_kv_heads = 2l)), "17 query heads a K/V head have none")
        t |> success(find(qsa_gather_heads_why(Config(head_size = 128l, n_heads = 34l, n_kv_heads = 2l)), "17 q heads") >= 0, "and its reason names the count")
        var m = Model()
        t |> equal(metal_qsa_decline_why(m, KVDtype.f16, KVDtype.f16), "", "a model with no indexer has no decline to say")
        m.config.indexer_ratio = 4l
        let was = get_metal_qsa()
        set_metal_qsa(false)
        let why = metal_qsa_decline_why(m, KVDtype.f16, KVDtype.f16)
        set_metal_qsa(was)
        t |> success(find(why, "seat is off") >= 0, "an indexer model under the seat off names it: '{why}'")
    } else {
        t |> skip("das_metal is not built on this platform; the Metal drivers are not compiled")
    }
}

[test(description = "A spawned compile of a `metal_dispatch` class with workgroup state and no tgmem= fails naming the gate, while the tgmem= twin, a stamped class and a stamped class with a named kernel all compile.")]
def test_lens_tgmem_gate(t : T?) {
    t |> run("[metal_dispatch] on @workgroup state refuses to compile without tgmem=") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            let bad = spawn_wg_fixture(false, "bad")
            t |> success(bad.rc != 0, "the tgmem-less fixture must not compile")
            t |> success(find(bad.out, "no tgmem=") >= 0, "the refusal names the gate: {bad.out}")
            let good = spawn_wg_fixture(true, "ok")
            t |> equal(0, good.rc, "the tgmem= twin compiles: {good.out}")
            // the stamped arm: no tgmem= to give, so the builder can only bind the name the lens
            // derives - main names that same global, and an unresolved one fails the compile
            let stamped = spawn_wg_fixture(false, "stamp", "", "kq_mm:wgfix:t")
            t |> equal(0, stamped.rc, "a stamped class derives its tgmem instead of refusing: {stamped.out}")
            t |> success(find(stamped.out, "no tgmem=") < 0, "the stamped class is not refused: {stamped.out}")
            // a named kernel moves every msl global off the <Class>_<method>_msl stem, so the
            // derivation must read the name= the emitter read; main names only wgf_named_tgmem,
            // and a builder binding the derived spelling cannot resolve it
            let named = spawn_wg_fixture(false, "stamp_named", "", "kq_mm:wgfix:t", "wgf_named")
            t |> equal(0, named.rc, "a stamped class with a named kernel binds <name>_tgmem: {named.out}")
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}

[test(description = "A spawned compile refuses `metal_kernel` max_threads = 0 or a string with the positive-int diagnostic, and compiles max_threads = 64 as the control.")]
def test_lens_max_threads_gate(t : T?) {
    t |> run("[metal_kernel] max_threads= takes a positive int, the threadgroup the entry declares") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            for (arg in ["max_threads = 0", "max_threads = \"wide\""]) {
                let bad = spawn_wg_fixture(true, "mt_bad", "", "", "", false, "n : int64", arg)
                t |> success(bad.rc != 0, "`{arg}` must not compile")
                t |> success(find(bad.out, "max_threads must be a positive int") >= 0, "the refusal names the knob: {bad.out}")
            }
            let good = spawn_wg_fixture(true, "mt_ok", "", "", "", false, "n : int64", "max_threads = 64")
            t |> equal(0, good.rc, "`max_threads = 64` compiles (the control): {good.out}")
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}

//! a one-class [metal_rail_dispatch] program: `tg` and the `@kargs` member each droppable, the two refusals the rail lens owns
def private rail_fixture_src(with_tg, with_kargs : bool) : string {
    return join([
        "options gen2",
        "options _dasllama_internal = true",
        "",
        "require dasllama/dasllama_lint public",
        "require metal/msl_shader",
        "require metal/das_metal_boost",
        "require daslib/shader_lingua_franca",
        "require dasllama/dasllama_metal_rail public",
        "require dasllama/dasllama_metal_dispatch",
        "",
        "struct RdFixArgs \{",
        "    n : uint",
        "\}",
        "",
        "[metal_rail_dispatch(name = \"rd_fixture_cls\", kernel = \"run\", grid = \"n/64\", params = \"n : int64\"{with_tg ? ", tg = 64" : ""})]",
        "class RdFixture \{",
        "    @ssbo @binding = 0 x : array<float>",
        with_kargs ? "    @kargs pa : RdFixArgs" : "",
        "",
        "    [metal_kernel(name = \"rd_fixture_cls_msl\")]",
        "    def run \{",
        "        let i = gl_GlobalInvocationID.x",
        "        if (i < {with_kargs ? "pa.n" : "64u"}) \{",
        "            x[i] = 1.0",
        "        \}",
        "    \}",
        "\}",
        "",
        "[export]",
        "def main() \{",
        "\}",
        ""], "\n")
}

[test(description = "A spawned compile refuses a `metal_rail_dispatch` class with no `@kargs` struct member and one with no `tg=`, each refusal naming what is missing, and compiles the twin that carries both.")]
def test_lens_rail_gate(t : T?) {
    t |> run("[metal_rail_dispatch] takes a class with a @kargs member and a tg=") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            let no_kargs = spawn_lens_compile("rail_nokargs", rail_fixture_src(true, false))
            t |> success(no_kargs.rc != 0, "a class with no @kargs member must not compile")
            t |> success(find(no_kargs.out, "no @kargs struct member") >= 0, "the refusal names the member: {no_kargs.out}")
            let no_tg = spawn_lens_compile("rail_notg", rail_fixture_src(false, true))
            t |> success(no_tg.rc != 0, "a class with no tg= must not compile")
            t |> success(find(no_tg.out, "'tg' (the threads a threadgroup) is required") >= 0, "the refusal names the argument: {no_tg.out}")
            let good = spawn_lens_compile("rail_ok", rail_fixture_src(true, true))
            t |> equal(0, good.rc, "the twin with both compiles (the control): {good.out}")
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}

[test(description = "A spawned compile refuses a `metal_dispatch` requires= item with a non-integer modulus or no percent sign, naming the item grammar, and compiles the well-formed n % 64 twin.")]
def test_lens_requires_gate(t : T?) {
    t |> run("[metal_dispatch] requires= takes only 'lhs % int' items") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            let bad = spawn_wg_fixture(true, "req_bad", "requires = \"n % x\", ")
            t |> success(bad.rc != 0, "a non-integer modulus must not compile")
            t |> success(find(bad.out, "requires item") >= 0, "the refusal names the item grammar: {bad.out}")
            let bad2 = spawn_wg_fixture(true, "req_bad2", "requires = \"n\", ")
            t |> success(bad2.rc != 0, "an item without '%' must not compile")
            let good = spawn_wg_fixture(true, "req_ok", "requires = \"n % 64\", ")
            t |> equal(0, good.rc, "the well-formed twin compiles: {good.out}")
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}

[test(description = "A spawned compile refuses a `metal_dispatch` params= name no grid=, tg=, requires= or span reads, matching whole identifiers so a substring of another name is still unread, and accepts a requires-only param.")]
def test_lens_params_gate(t : T?) {
    t |> run("[metal_dispatch] params= names only values a grid=, tg=, requires= or @span reads") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            let unread = spawn_wg_fixture(true, "params_unread", "", "", "", false, "n : int64, zz : int64")
            t |> success(unread.rc != 0, "a param nothing reads must not compile")
            t |> success(find(unread.out, "is read by no grid=, tg=, requires= or @span") >= 0, "the refusal names the readers: {unread.out}")
            let req_only = spawn_wg_fixture(true, "params_req", "requires = \"zz % 64\", ", "", "", false, "n : int64, zz : int64")
            t |> equal(0, req_only.rc, "a param only a requires= item reads compiles: {req_only.out}")
            let substr = spawn_wg_fixture(true, "params_substr", "requires = \"rows % 64\", ", "", "", false, "n : int64, row : int64, rows : int64")
            t |> success(substr.rc != 0, "a param read only as a substring of another name is unread")
            t |> success(find(substr.out, "param 'row' is read by no") >= 0, "the refusal names the whole-identifier miss, not its longer neighbour: {substr.out}")
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}

[test(description = "A `metal_dispatch` with workgroup state compiles with no tgmem= when tgmem_param= names a params= entry, and a spawned compile refuses a tgmem_param= naming no param.")]
def test_lens_tgmem_param_gate(t : T?) {
    t |> run("[metal_dispatch] tgmem_param= sizes the threadgroup memory off a params= name") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            let named = spawn_wg_fixture(false, "tgmem_param_ok", "tgmem_param = \"tgb\", ", "", "", false, "n : int64, tgb : int64")
            t |> equal(0, named.rc, "@workgroup members under a tgmem_param= naming a param compile with no tgmem=: {named.out}")
            let missing = spawn_wg_fixture(false, "tgmem_param_missing", "tgmem_param = \"zz\", ", "", "", false, "n : int64, tgb : int64")
            t |> success(missing.rc != 0, "a tgmem_param= naming no param must not compile")
            t |> success(find(missing.out, "is not a params= name") >= 0, "the refusal names the missing param: {missing.out}")
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}

[test(description = "A spawned compile refuses a `metal_dispatch` stamp= spec of two tokens, an unknown family, an unserved form, or a class with two kernel methods under one stamp, each with its own diagnostic.")]
def test_lens_stamp_gate(t : T?) {
    t |> run("[metal_dispatch] stamp= takes a three-token spec naming a served family and form") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            let two = spawn_wg_fixture(false, "stamp_two", "", "kq_mm:wgfix")
            t |> success(two.rc != 0, "a two-token stamp must not compile")
            t |> success(find(two.out, "must be '<family>:<fmt>:<form>'") >= 0, "the refusal names the spec grammar: {two.out}")
            let fam = spawn_wg_fixture(false, "stamp_fam", "", "no_such_family:wgfix:t")
            t |> success(fam.rc != 0, "an unknown family must not compile")
            t |> success(find(fam.out, "names no family+form") >= 0, "the refusal names the served set: {fam.out}")
            let form = spawn_wg_fixture(false, "stamp_form", "", "kq_mm:wgfix:zz")
            t |> success(form.rc != 0, "an unserved form must not compile")
            t |> success(find(form.out, "names no family+form") >= 0, "the refusal names the served set: {form.out}")
            // the family matches its kernels by prefix, so a class carrying two of them leaves the
            // stamp with no one kernel to derive access and threadgroup memory from
            let twins = spawn_wg_fixture(false, "stamp_twins", "", "moe_mm_split:wgfix:t", "", true)
            t |> success(twins.rc != 0, "two kernel methods under one stamp must not compile")
            t |> success(find(twins.out, "one stamp dispatches one kernel") >= 0, "the refusal names the rule: {twins.out}")
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}

[test(description = "Spawned compiles refuse `compile_stamp`, `race_pso_pair_stamp`, `race_stems` and `release_handles` at a wrong arity or a source global off the _msl stem, while one named release_handles slot compiles as the control.")]
def test_lens_call_macro_gates(t : T?) {
    t |> run("compile_stamp and release_handles refuse a shape they cannot spell") @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            let arity = spawn_lens_call("cs_arity", "    compile_stamp(g_wgf_source)")
            t |> success(arity.rc != 0, "compile_stamp at one argument must not compile")
            t |> success(find(arity.out, "compile_stamp expects") >= 0, "the refusal names the form: {arity.out}")
            let lit = spawn_lens_call("cs_lit", "    var ok = true\n    compile_stamp(\"not a global\", ok)")
            t |> success(lit.rc != 0, "compile_stamp on a non-variable must not compile")
            t |> success(find(lit.out, "compile_stamp expects") >= 0, "the refusal names the form: {lit.out}")
            let stem = spawn_lens_call("cs_stem", "    var ok = true\n    compile_stamp(g_wgf_source, ok)")
            t |> success(stem.rc != 0, "a source global off the _msl stem must not compile")
            t |> success(find(stem.out, "is not a kernel source global") >= 0, "the refusal names the stem rule: {stem.out}")
            let pair = spawn_lens_call("rp_arity", "    race_pso_pair_stamp(g_wgf_slot, \"fam\", g_wgf_source)")
            t |> success(pair.rc != 0, "race_pso_pair_stamp at three arguments must not compile")
            t |> success(find(pair.out, "race_pso_pair_stamp expects") >= 0, "the refusal names the form: {pair.out}")
            let pstem = spawn_lens_call("rp_stem", "    race_pso_pair_stamp(g_wgf_slot, \"fam\", g_wgf_source, g_wgf_source)")
            t |> success(pstem.rc != 0, "a race arm off the _msl stem must not compile")
            t |> success(find(pstem.out, "is not a kernel source global") >= 0, "the refusal names the stem rule: {pstem.out}")
            let rs = spawn_lens_call("rs_arity", "    race_stems(g_wgf_slot)")
            t |> success(rs.rc != 0, "race_stems with no arguments past the race must not compile")
            t |> success(find(rs.out, "race_stems expects") >= 0, "the refusal names the form: {rs.out}")
            let none = spawn_lens_call("rh_none", "    release_handles()")
            t |> success(none.rc != 0, "release_handles with no slots must not compile")
            t |> success(find(none.out, "expects one or more handle slots") >= 0, "the refusal names the rule: {none.out}")
            let slot = spawn_lens_call("rh_ok", "    release_handles(g_wgf_slot)")
            t |> equal(0, slot.rc, "one named slot compiles - the control that the fixture program itself is sound: {slot.out}")
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}

[test(description = "The decode race times both arms for every K-quant rows and half-x format in the race table, which covers every served superblock format, with no twin output mismatch, and the crown held after it is the verdict returned."), arch(at="../ARCHITECTURE_GPU_MTP_DECODE_ROWS.md#kq-rows-crown")]
def test_kq_rows_race_verdicts(t : T?) {
    t |> run("the decode race returns a small-batch verdict per K-quant format") <| @(t : T?) {
        static_if (typeinfo builtin_module_exists(das_metal)) {
            if (!metal_decode_init()) {
                t |> skip("no Metal device")
                return
            }
            let res <- metal_tensor_race_decode()
            var seen = 0
            var form = 0
            var half = 0
            for (r in res) {
                if (r.family == "kq_mvb2_k4_r2") {
                    form++
                } elif (r.family |> starts_with(KQ_HALF_CROWN_PREFIX)) {
                    half++
                } else {
                    continue if (!(r.family |> starts_with("kq_rows_")))
                    seen++
                }
                to_log(LOG_INFO, "race {r.family}: {r.winner} (base {r.base_ms:.3f} ms, twin {r.twin_ms:.3f} ms) {r.note}\n")
                t |> success(r.base_ms > 0.0lf && r.twin_ms > 0.0lf, "{r.family}: both arms timed (base {r.base_ms:.3f} ms, twin {r.twin_ms:.3f} ms) {r.note}")
                t |> success(r.winner == "tensor" || r.winner == "simdgroup", "{r.family}: a verdict, not a dispatch failure ({r.winner}: {r.note})")
                t |> success(!(r.note |> starts_with("twin OUTPUT MISMATCH")), "{r.family}: the twin's output agreed with the base arm's ({r.note})")
            }
            t |> equal(seen, length(KQ_ROWS_RACE_FORMATS), "every K-quant format with a small-batch twin raced")
            t |> equal(form, 1, "the k4 twin's two-row tile raced its two-column form")
            t |> equal(half, length(KQ_ROWS_RACE_FORMATS), "every K-quant format's half-x route raced the box's f32 rows route")
            //! every superblock format the Metal tier serves races its rows, so the table can drop no format; iq3s4's small-batch
            //! forms ship no half-x twin, so it alone has no row
            for (slot in range(KQ_FMT_COUNT)) {
                let kf = kq_fmt_of_slot(slot)
                continue if (kf == KqFmt.q8 || kf == KqFmt.iq3s4 || !kq_sb(kf) || !kq_fmt_gpu_supported(kf))
                var raced = false
                for (r in KQ_ROWS_RACE_FORMATS) {
                    raced = raced || r.fmt == kf
                }
                t |> success(raced, "{kf}: a served superblock format has its row in the race table")
            }
            // every rows verdict is written back before the half races, so each half race's base arm is the rows route
            // the box will run: the crown the process holds after the race is the verdict the race returned
            for (r in res) {
                continue if (!(r.family |> starts_with("kq_rows_")) || (r.family |> starts_with(KQ_HALF_CROWN_PREFIX)))
                for (f in KQ_ROWS_RACE_FORMATS) {
                    if (r.family == "kq_rows_{f.fmt}") {
                        t |> equal(r.winner == "tensor", metal_kq_rows_crowned(f.fmt), "{r.family}: the rows verdict the race returned is the one the process holds")
                    }
                }
            }
        } else {
            t |> skip("das_metal is not built on this platform")
        }
    }
}
