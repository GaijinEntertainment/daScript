options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends

require dastest/testing_boost public
require dasllama/dasllama_transformer   // the umbrella: hc_mix_row / hc_combine_row + the qwen4exp registration
require dasllama/dasllama_arch_qwen4exp   // ngram_gather
require dasllama/dasllama_kqformat   // GGML_TYPE_* + iq4nl_lut
require dasllama/dasllama_math   // rmsnorm - the reference's grouped norm
require dasllama/dasllama_math_gen   // bf16_bits - the affine fixture's scale and bias halves
require dasllama/dasllama_gpu_math
require dasllama/dasllama_par   // get_disp_count - the split legs' witness
require dasllama/dasllama_load   // touch_mapped_span, stream_ngram_groups, merged_src
require dasllama/dasllama_gpu_kernels_discrete   // ngram_table_form, ngram_table_admits: the discrete homes' device gather's admission
require dasllama/dasllama_gguf   // GGUFMeta, GGUFTensorInfo: a tensor list built in memory
require daslib/jobque_boost   // with_job_que - the threaded leg
require math
require strings   // nolint:STYLE030,LINT019 - find: the fit rule's reason words, inside the das_metal half
require _compares
require dasllama/dasllama_env   // nolint:STYLE030,LINT019 - g_env_metal.ngram_dev: the Metal gather's own knob, read inside the das_metal half
require ?das_metal dasllama/dasllama_metal_decode   // nolint:STYLE030,LINT019 - metal_ngram_dev_fits, metal_ngram_dev_ws_why, metal_ngram_dev_why: the device gather's fit rule and its home, inside the das_metal half

// Model-free gates for the qwen4exp mechanisms: the hyper-connection mixer and scatter against a
// scalar reference on a synthetic fp32 model, and the n-gram hash gather (the hash, the EOS cut,
// the missing-predecessor rule, the three row decoders) on a hand-built table.

let private DIM = 32l
let private HC = 4l
let private LR = 32l
let private HCD = HC * DIM

def private lcg(var seed : uint&) : float {
    seed = seed * 1664525u + 1013904223u
    return float(seed >> 9u) / float(1u << 23u) - 0.5
}

//! a tiny hyper-connection model in fp32 mode: the mixer's four weights at fixed offsets
def private hc_fixture(var t : Model) {
    let c = Config(dim = DIM, hidden_dim = DIM, n_layers = 1l, n_heads = 1l, n_kv_heads = 1l, head_size = DIM, kv_dim = DIM,
        vocab_size = 16l, seq_len = 8l, hyper_conn = true, hc_count = HC, hc_low_rank = LR)
    t.config = c
    t.quant = QuantMode.fp32
    t.fblob |> resize(HCD + HC * HCD)
    t.wblob |> resize(LR * HCD + HCD * LR)
    var seed = 12345u
    for (i in range64(long_length(t.fblob))) {
        t.fblob[i] = i < HCD ? 1.0 + 0.5 * lcg(seed) : lcg(seed)
    }
    for (i in range64(long_length(t.wblob))) {
        t.wblob[i] = lcg(seed) * 0.2
    }
}

//! the mixer written out: grouped norm, down, silu(lo / hc), up, sigmoid-gated mean, inject
def private hc_mix_reference(t : Model; res : array<float>; var mixed : array<float>; var inject : array<float>) {
    let c = t.config
    var xn : array<float>
    xn |> resize(HCD)
    unsafe {
        for (ch in range64(HC)) {
            rmsnorm(addr(xn[ch * DIM]), addr < float const? >(res[ch * DIM]), addr < float const? >(t.fblob[ch * DIM]), DIM, c.norm_eps)
        }
    }
    var lo : array<float>
    lo |> resize(LR)
    for (j in range64(LR)) {
        var acc = 0.0
        for (i in range64(HCD)) {
            acc += t.wblob[j * HCD + i] * xn[i]
        }
        let v = acc / float(HC)
        lo[j] = v * sigmoid_f32(v)
    }
    var gate : array<float>
    gate |> resize(HCD)
    for (k in range64(HCD)) {
        var acc = 0.0
        for (j in range64(LR)) {
            acc += t.wblob[LR * HCD + k * LR + j] * lo[j]
        }
        gate[k] = acc
    }
    mixed |> resize(DIM)
    for (i in range64(DIM)) {
        var acc = 0.0
        for (ch in range64(HC)) {
            acc += xn[ch * DIM + i] * sigmoid_f32(gate[ch * DIM + i])
        }
        mixed[i] = acc / float(HC)
    }
    inject |> resize(HC)
    for (ch in range64(HC)) {
        var acc = 0.0
        for (i in range64(HCD)) {
            acc += t.fblob[HCD + ch * HCD + i] * xn[i]
        }
        inject[ch] = acc
    }
    delete xn
    delete lo
    delete gate
}

def private maxdiff(a, b : array<float>; n : int64) : float {
    var m = 0.0
    for (i in range64(n)) {
        m = max(m, nan_wide_diff(a[i], b[i]))
    }
    return m
}

[test(description = "`hc_mix_row` matches a scalar hyper-connection reference within 1e-5 on the mixed row and 1e-4 on the inject logits, the head mixer leaves inject alone, and `hc_combine_row` adds out times 2 sigmoid(inject over hc) per stream")]
def test_hc_mixer(t : T?) {
    t |> run("hc_mix_row: the sigmoid-gated stream mean and the scatter logits match the scalar reference") @(t : T?) {
        var m = Model()
        hc_fixture(m)
        var s <- make_run_state(m.config)
        t |> equal(long_length(s.hc_res), HCD)
        var seed = 777u
        for (i in range64(HCD)) {
            s.hc_res[i] = lcg(seed) * 4.0
        }
        var want_mixed, want_inject : array<float>
        hc_mix_reference(m, s.hc_res, want_mixed, want_inject)
        hc_mix_row(m, s, s.hc_res, 0l, 0l, 0l, LR * HCD, HCD, 0l)
        let dm = maxdiff(s.xb, want_mixed, DIM)
        let di = maxdiff(s.hc_inject, want_inject, HC)
        t |> success(dm < 1.0e-5, "mixed row within 1e-5 of the reference (maxdiff {dm})")
        t |> success(di < 1.0e-4, "inject logits within 1e-4 of the reference (maxdiff {di})")
        var nz = 0
        for (i in range64(DIM)) {
            if (abs(s.xb[i]) > 1.0e-3) {
                nz++
            }
        }
        t |> success(int64(nz) > DIM / 2l, "the mixed row is not degenerate ({nz} of {DIM} live)")
        // the head mixer (no inject) leaves the scatter logits alone
        s.hc_inject[0] = 123.0
        hc_mix_row(m, s, s.hc_res, 0l, 0l, 0l, LR * HCD, -1l, hc_head_site(m.config))
        t |> equal(s.hc_inject[0], 123.0)
        delete want_mixed
        delete want_inject
        delete s
        delete m
    }
    t |> run("hc_combine_row: res_c += out * 2 sigmoid(inject_c / hc); a zero logit is a plain residual add") @(t : T?) {
        var m = Model()
        hc_fixture(m)
        var s <- make_run_state(m.config)
        var out : array<float>
        out |> resize(DIM)
        for (i in range64(DIM)) {
            out[i] = float(i) * 0.25
            for (ch in range64(HC)) {
                s.hc_res[ch * DIM + i] = float(ch)
            }
        }
        var inj <- [0.0, 4.0, -4.0, 40.0]
        unsafe {
            hc_combine_row(m, s.hc_res, 0l, addr < float const? >(out[0]), addr < float const? >(inj[0]))
        }
        var bad = 0
        for (i in range64(DIM)) {
            for (ch in range64(HC)) {
                let w = 2.0 * sigmoid_f32(inj[ch] / float(HC))
                if (abs(s.hc_res[ch * DIM + i] - (float(ch) + out[i] * w)) > 1.0e-5) {
                    bad++
                }
            }
        }
        t |> success(bad == 0, "every stream took its own scatter weight ({bad} mismatches)")
        t |> success(abs(s.hc_res[5l] - (0.0 + out[5])) < 1.0e-6, "stream 0 (zero logit) is the plain residual add")
        delete out
        delete inj
        delete s
        delete m
    }
}

//! the fixture's down plane [LR x HCD] as an mlx8b triplet in the member's planes at element 0, tagged on site 0: each 64-group
//! affine over its span (BF16 scale and bias), and the f32 down region overwritten with the planes' exact weights, so the
//! scalar reference reads what the member serves; with `zero_scales` every scale is 0 (the control)
def private hc_down_affine(var m : Model; zero_scales : bool) {
    let groups = HCD / 64l
    m.hc_down_fmt <- [KqFmt.mlx8b, KqFmt.q8, KqFmt.q8, KqFmt.q8]
    m.hc_up_fmt <- [KqFmt.q8, KqFmt.q8, KqFmt.q8, KqFmt.q8]
    kq_plane_pair(m, KqFmt.mlx8b) $(var q : array<uint8>; var s : array<uint8>) {
        q |> resize(LR * HCD)
        s |> resize(LR * groups * 4l)
        for (r in range64(LR)) {
            for (g in range64(groups)) {
                let base = r * HCD + g * 64l
                var lo = m.wblob[base]
                var hi = lo
                for (k in range64(64l)) {
                    lo = min(lo, m.wblob[base + k])
                    hi = max(hi, m.wblob[base + k])
                }
                let sh16 = zero_scales ? uint16(0) : bf16_bits((hi - lo) / 255.0)
                let bh16 = bf16_bits(lo)
                let sc = bf16_value(sh16)
                let bi = bf16_value(bh16)
                let sh = uint(sh16)
                let bh = uint(bh16)
                for (k in range64(64l)) {
                    let code = sc > 0.0 ? clamp(int(round((m.wblob[base + k] - bi) / sc)), 0, 255) : 0
                    q[base + k] = uint8(code)
                    m.wblob[base + k] = sc * float(code) + bi
                }
                let p = (r * groups + g) * 4l
                s[p] = uint8(sh & 255u)
                s[p + 1l] = uint8(sh >> 8u)
                s[p + 2l] = uint8(bh & 255u)
                s[p + 3l] = uint8(bh >> 8u)
            }
        }
    }
}

[test(description = "An mlx8b-tagged hyper-connection down plane is named by `hc_planes_unserved_by`, and `hc_mix_row` served off its planes lands within 1e-2 of the reference while zeroed scales land outside it")]
def test_hc_mixer_tagged(t : T?) {
    t |> run("hc_mix_row on an mlx8b-tagged down plane: the member's planes serve the site, within the activations' Q8_0 rounding of the reference") @(t : T?) {
        for (zero_scales in [false, true]) {
            var m = Model()
            hc_fixture(m)
            var want_mixed, want_inject : array<float>
            var s <- make_run_state(m.config)
            var seed = 777u
            for (i in range64(HCD)) {
                s.hc_res[i] = lcg(seed) * 4.0
            }
            t |> equal(hc_planes_unserved_by(m) $(f : KqFmt; _k, _r : int64; _mixer : bool) => f == KqFmt.q8, "", "untagged mixers are q8 throughout")
            hc_down_affine(m, false)
            t |> equal(hc_planes_unserved_by(m) $(f : KqFmt; _k, _r : int64; _mixer : bool) => f == KqFmt.q8, "mixer site 0's down plane is mlx8b",
                "a tagged plane names its site to a home's gate that refuses the member")
            hc_mix_reference(m, s.hc_res, want_mixed, want_inject)
            if (zero_scales) {
                hc_down_affine(m, true)
            }
            hc_mix_row(m, s, s.hc_res, 0l, 0l, 0l, LR * HCD, HCD, 0l)
            let dm = maxdiff(s.xb, want_mixed, DIM)
            if (zero_scales) {
                t |> success(dm > 1.0e-2, "the control - the planes' scales zeroed - lands outside the bar ({dm})")
            } else {
                t |> success(dm < 1.0e-2, "the mixed row within 1e-2 of the reference over the planes' own weights ({dm})")
            }
            delete want_mixed
            delete want_inject
            delete s
            delete m
        }
    }
}

let private NPOS = 2048l   //! HCD x NPOS past g_norm_par_threshold: the batched mixer and scatter split over positions
let private HC_ROWS_SEED = 4242u   //! the seed both the batched run and the scalar reference fill the wide rows from

struct private HcBatch {
    mixed : array<float>
    inject : array<float>
    res : array<float>
    mix_dispatches : int64    //! the batched mixer's, its two GEMMs included
    gemm_dispatches : int64   //! the same two GEMMs run alone on the mixer's shapes
    resid_dispatches : int64  //! the batched scatter's, which has no GEMM
}

//! the batched mixer then the batched scatter over NPOS seeded wide rows; `out_b` rows are the block output
def private hc_batch_run(m : Model) : HcBatch {
    var s <- make_run_state(m.config)
    s.hc_res_b |> resize(NPOS * HCD)
    s.hc_xn_b |> resize(NPOS * HCD)
    s.hc_gate_b |> resize(NPOS * HCD)
    s.hc_lo_b |> resize(NPOS * LR)
    s.hc_inject_b |> resize(NPOS * HC)
    s.xb_b |> reserve_resize(NPOS * DIM)
    var seed = HC_ROWS_SEED
    for (i in range64(NPOS * HCD)) {
        s.hc_res_b[i] = lcg(seed) * 4.0
    }
    var out_b <- [for (_i in range64(NPOS * DIM)); lcg(seed)]
    let d0 = get_disp_count()
    hc_mix_b(m, s, 0l, 0l, LR * HCD, HCD, 0l, NPOS)
    let d1 = get_disp_count()
    var r = HcBatch(mixed := s.xb_b, inject := s.hc_inject_b, mix_dispatches = d1 - d0)
    block_resid_b(m, s, out_b, NPOS)
    r.resid_dispatches = get_disp_count() - d1
    r.res := s.hc_res_b
    let d2 = get_disp_count()
    mm_b_f(s, s.hc_lo_b, m, KqFmt.q8, 0l, s.hc_xn_b, HCD, LR, NPOS)
    mm_b_f(s, s.hc_gate_b, m, KqFmt.q8, LR * HCD, s.hc_lo_b, LR, HCD, NPOS)
    r.gemm_dispatches = get_disp_count() - d2
    delete out_b
    delete s
    return <- r
}

[test(description = "Over 2048 positions the threaded `hc_mix_b` and `block_resid_b` dispatch yet bit-match the inline leg, and rows at the ends and middle match the scalar mixer while the neighbor row's reference misses")]
def test_hc_mixer_batched(t : T?) {
    t |> run("hc_mix_b and block_resid_b split over positions without moving a bit, and each row is the mixer's") @(t : T?) {
        var m = Model()
        hc_fixture(m)
        var inline_leg <- hc_batch_run(m)
        var threaded <- HcBatch()
        with_dasllama_jobque_() {
            delete threaded
            threaded <- hc_batch_run(m)
        }
        t |> success(!is_job_que_available(), "the inline leg needs a que-less process to be one lane")
        t |> equal(inline_leg.mix_dispatches + inline_leg.resid_dispatches, 0l, "a que-less process must run the batched mixer and scatter inline")
        t |> equal(threaded.mix_dispatches, threaded.gemm_dispatches + 2l, "the threaded mixer dispatches its norm pass and its tail pass beside its two GEMMs")
        t |> success(threaded.resid_dispatches > 0l, "the threaded scatter must dispatch, else both legs are the same one lane")
        t |> equal(mismatch_exact(threaded.mixed, inline_leg.mixed), 0, "mixed rows differing between the split and the inline leg")
        t |> equal(mismatch_exact(threaded.inject, inline_leg.inject), 0, "scatter logits differing between the split and the inline leg")
        t |> equal(mismatch_exact(threaded.res, inline_leg.res), 0, "wide rows differing after the split scatter")
        // rows at the ends and the middle against the scalar mixer: a misplaced row offset lands elsewhere
        var seed = HC_ROWS_SEED
        var res0 <- [for (_i in range64(NPOS * HCD)); lcg(seed) * 4.0]   // the seed walk hc_batch_run filled the rows with
        for (p in [0l, 1l, NPOS / 2l, NPOS - 1l]) {
            var inscope row <- [for (i in range64(HCD)); res0[p * HCD + i]]
            var inscope want_mixed, want_inject : array<float>
            hc_mix_reference(m, row, want_mixed, want_inject)
            var dm = 0.0
            for (i in range64(DIM)) {
                dm = max(dm, nan_wide_diff(threaded.mixed[p * DIM + i], want_mixed[i]))
            }
            var di = 0.0
            for (ch in range64(HC)) {
                di = max(di, nan_wide_diff(threaded.inject[p * HC + ch], want_inject[ch]))
            }
            t |> success(dm < 1.0e-5, "row {p}: mixed within 1e-5 of the reference (maxdiff {dm})")
            t |> success(di < 1.0e-4, "row {p}: inject within 1e-4 of the reference (maxdiff {di})")
            // control: the reference row one position over must miss both bars
            if (p + 1l < NPOS) {
                var inscope next <- [for (i in range64(HCD)); res0[(p + 1l) * HCD + i]]
                var inscope off_mixed, off_inject : array<float>
                hc_mix_reference(m, next, off_mixed, off_inject)
                var dc = 0.0
                for (i in range64(DIM)) {
                    dc = max(dc, nan_wide_diff(threaded.mixed[p * DIM + i], off_mixed[i]))
                }
                var dci = 0.0
                for (ch in range64(HC)) {
                    dci = max(dci, nan_wide_diff(threaded.inject[p * HC + ch], off_inject[ch]))
                }
                t |> success(dc >= 1.0e-5, "row {p}: the next row's reference misses the mixed bar (maxdiff {dc})")
                t |> success(dci >= 1.0e-4, "row {p}: the next row's reference misses the inject bar (maxdiff {dci})")
                delete next
                delete off_mixed
                delete off_inject
            }
            delete row
            delete want_mixed
            delete want_inject
        }
        delete res0
        delete inline_leg
        delete threaded
        delete m
    }
}

// ===== the n-gram gather =====

let private HD = 32l   // the hash table's row width (one 32-block per row)

//! a table of `rows` F32 rows, row r = r + 0.001 i; hash constants: multipliers 3/5/7,
//! heads_per_ngram 2 over ngram 3 (bigram heads 0-1, trigram heads 2-3), head h owns rows [50h, 50h + 50)
def private ngram_fixture(var t : Model; eos : int64) {
    let c = Config(dim = DIM, hidden_dim = DIM, n_layers = 1l, n_heads = 1l, n_kv_heads = 1l, head_size = DIM, kv_dim = DIM,
        vocab_size = 16l, seq_len = 8l, hyper_conn = true, hc_count = HC, hc_low_rank = LR,
        ple_layer = 0l, ple_ngram_size = 3l, ple_heads_per_ngram = 2l, ple_head_dim = HD, ple_conv_kernel = 4l, ple_eos_token = eos)
    t.config = c
    t.quant = QuantMode.fp32
    t.ngram_type = GGML_TYPE_F32
    t.ngram_rows = 200l
    t.ngram_row_bytes = HD * 4l
    t.ngram_tab |> resize(t.ngram_rows * t.ngram_row_bytes)
    unsafe {
        var fp = addr<float?>(t.ngram_tab[0])
        for (r in range64(t.ngram_rows)) {
            for (i in range64(HD)) {
                fp[r * HD + i] = float(r) + 0.001 * float(i)
            }
        }
    }
    t.ple_mult <- [3ul, 5ul, 7ul]
    t.ple_head_off <- [0l, 50l, 100l, 150l]
    t.ple_head_vocab <- [50l, 50l, 50l, 50l]
}

//! the row each head landed on, read back off the gathered F32 values
def private gathered_rows(dst : array<float>) : array<int64> =>
    <- [for (h in range64(4l)); int64(dst[h * HD] + 0.5)]

[test(description = "A tensor some files store merged resolves to the merged tensor at its element offset where the file carries one, and to its own tensor at offset 0 where it does not")]
def test_merged_tensor_source(t : T?) {
    t |> run("merged_src reads a half out of the merged tensor, or the tensor of its own (model-free)") @(t : T?) {
        var m <- GGUFMeta(tensors <- [GGUFTensorInfo(name = "blk.0.ssm_beta_alpha.weight", n_elem = 128l),
            GGUFTensorInfo(name = "blk.1.ssm_beta.weight", n_elem = 64l), GGUFTensorInfo(name = "blk.1.ssm_alpha.weight", n_elem = 64l)])
        let merged = merged_src(m, "blk.0.ssm_alpha.weight", "blk.0.ssm_beta_alpha.weight", 64l)
        t |> equal(merged.name, "blk.0.ssm_beta_alpha.weight", "the half lives in the merged tensor")
        t |> equal(merged.off, 64l, "... at the offset asked")
        let lead = merged_src(m, "blk.0.ssm_beta.weight", "blk.0.ssm_beta_alpha.weight", 0l)
        t |> equal(lead.name, "blk.0.ssm_beta_alpha.weight", "the leading half reads the same tensor")
        t |> equal(lead.off, 0l, "... from its start")
        let apart = merged_src(m, "blk.1.ssm_alpha.weight", "blk.1.ssm_beta_alpha.weight", 64l)
        t |> equal(apart.name, "blk.1.ssm_alpha.weight", "control: a layer stored apart reads its own tensor")
        t |> equal(apart.off, 0l, "... from its start, whatever the offset asked")
        delete m
    }
}

[test(description = "`ngram_gather` lands each head on the hand-computed XOR-hash row of a 200-row table and copies the whole row, an EOS predecessor cuts older context, and the token's own EOS cuts nothing")]
def test_ngram_gather(t : T?) {
    t |> run("the hash: bigram heads XOR two scaled tokens, trigram heads three; row = mixed % vocab + offset") @(t : T?) {
        var m = Model()
        ngram_fixture(m, 7l)
        var s <- make_run_state(m.config)
        var dst : array<float>
        dst |> resize(4l * HD)
        var toks <- [4l, 9l, 2l]
        ngram_gather(m, s, toks, 2l, unsafe(addr(dst[0])))
        // ctx = [2, 9, 4]: bigram 2*3 ^ 9*5 = 43; trigram 43 ^ 4*7 = 43 ^ 28 = 55
        var rows <- gathered_rows(dst)
        t |> equal(rows[0], 43l)
        t |> equal(rows[1], 93l)
        t |> equal(rows[2], 105l)   // (43 ^ 28) % 50 = 5, + 100
        t |> equal(rows[3], 155l)
        t |> success(abs(dst[HD - 1l] - (43.0 + 0.031)) < 1.0e-4, "the whole row came along (last element {dst[HD - 1l]})")
        delete rows
        delete toks
        delete dst
        delete s
        delete m
    }
    t |> run("an EOS predecessor reads as EOS and cuts everything older; the token's own EOS cuts nothing") @(t : T?) {
        var m = Model()
        ngram_fixture(m, 7l)
        var s <- make_run_state(m.config)
        var dst : array<float>
        dst |> resize(4l * HD)
        var toks <- [4l, 7l, 9l, 2l]
        ngram_gather(m, s, toks, 3l, unsafe(addr(dst[0])))
        // ctx = [2, 9, eos]: the eos two back replaces 4; bigram 6 ^ 45 = 43; trigram 43 ^ 49 = 26
        var rows <- gathered_rows(dst)
        t |> equal(rows[0], 43l)
        t |> equal(rows[2], 126l)
        delete rows
        var toks2 <- [4l, 9l, 7l]
        ngram_gather(m, s, toks2, 2l, unsafe(addr(dst[0])))
        // ctx = [eos, 9, 4]: the token's own eos keeps its predecessors; bigram 21 ^ 45 = 56 -> row 6 / 56; trigram 56 ^ 28 = 36
        var rows2 <- gathered_rows(dst)
        t |> equal(rows2[0], 6l)
        t |> equal(rows2[1], 56l)
        t |> equal(rows2[2], 136l)
        delete rows2
        delete toks
        delete toks2
        delete dst
        delete s
        delete m
    }
}

[test(description = "A fresh session's n-gram window is two -1 slots read as EOS, so a first token hashes to the hand-computed rows, and filling the newest slot feeds it as the immediate predecessor")]
def test_ngram_window(t : T?) {
    t |> run("a missing predecessor reads as EOS: the session window feeds the batch's first rows, -1 slots cut") @(t : T?) {
        var m = Model()
        ngram_fixture(m, 7l)
        var s <- make_run_state(m.config)
        t |> equal(long_length(s.ple_prev), 2l)
        t |> equal(s.ple_prev[0], -1l)
        var dst : array<float>
        dst |> resize(4l * HD)
        var toks <- [8l]
        ngram_gather(m, s, toks, 0l, unsafe(addr(dst[0])))
        // an empty window: ctx = [8, eos, eos]: bigram 24 ^ 35 = 59 -> 9; trigram 59 ^ 49 = 10
        var rows <- gathered_rows(dst)
        t |> equal(rows[0], 9l)
        t |> equal(rows[2], 110l)
        delete rows
        s.ple_prev[1] = 5l   // the newest window slot is the immediate predecessor; the older one is still missing
        ngram_gather(m, s, toks, 0l, unsafe(addr(dst[0])))
        // ctx = [8, 5, eos]: bigram 24 ^ 25 = 1; trigram 1 ^ 49 = 48
        var rows2 <- gathered_rows(dst)
        t |> equal(rows2[0], 1l)
        t |> equal(rows2[2], 148l)
        delete rows2
        delete toks
        delete dst
        delete s
        delete m
    }
}

[test(description = "The n-gram gather's Q8_0 row decoder yields f16 scale times int8 exactly, and its IQ4_NL decoder maps every low and high nibble through the codebook exactly")]
def test_ngram_row_decoders(t : T?) {
    t |> run("the Q8_0 and IQ4_NL row decoders: f16 scale x int8 / x the nibble codebook") @(t : T?) {
        var m = Model()
        ngram_fixture(m, 0l)
        // one head over two rows (mixed % 2): multipliers 1, heads_per_ngram 1 over ngram 2
        m.config.ple_ngram_size = 2l
        m.config.ple_heads_per_ngram = 1l
        m.ple_mult <- [1ul, 1ul]
        m.ple_head_off <- [0l]
        m.ple_head_vocab <- [2l]
        var s <- make_run_state(m.config)
        var dst : array<float>
        dst |> resize(HD)
        // Q8_0: d = 1.0 (0x3C00), row 0 = 0..31, row 1 = -1..-32
        m.ngram_type = GGML_TYPE_Q8_0
        m.ngram_rows = 2l
        m.ngram_row_bytes = 34l
        m.ngram_tab |> resize(68)
        for (r in range64(2l)) {
            m.ngram_tab[r * 34l] = 0x00u8
            m.ngram_tab[r * 34l + 1l] = 0x3Cu8
            for (k in range64(32l)) {
                m.ngram_tab[r * 34l + 2l + k] = uint8(r == 0l ? k : 256l - (k + 1l))
            }
        }
        var toks <- [3l]   // ctx = [3, eos = 0]: mixed = 3 -> row 1
        ngram_gather(m, s, toks, 0l, unsafe(addr(dst[0])))
        t |> equal(dst[0], -1.0)
        t |> equal(dst[31], -32.0)
        var toks0 <- [2l]   // mixed = 2 -> row 0
        ngram_gather(m, s, toks0, 0l, unsafe(addr(dst[0])))
        t |> equal(dst[5], 5.0)
        // IQ4_NL: d = 1.0, nibble j in the low half, 15 - j in the high half of byte j
        m.ngram_type = GGML_TYPE_IQ4_NL
        m.ngram_row_bytes = 18l
        m.ngram_tab |> resize(36)
        for (r in range64(2l)) {
            m.ngram_tab[r * 18l] = 0x00u8
            m.ngram_tab[r * 18l + 1l] = 0x3Cu8
            for (k in range64(16l)) {
                m.ngram_tab[r * 18l + 2l + k] = uint8(k | ((15l - k) << 4l))
            }
        }
        ngram_gather(m, s, toks0, 0l, unsafe(addr(dst[0])))
        let lut = iq4nl_lut()
        var bad = 0
        for (k in range64(16l)) {
            if (dst[k] != float(lut[k]) || dst[k + 16l] != float(lut[15l - k])) {
                bad++
            }
        }
        t |> success(bad == 0, "every nibble decoded through the codebook ({bad} mismatches)")
        delete toks
        delete toks0
        delete dst
        delete s
        delete m
    }
}

let private TOUCH_CHUNK = 65536l   //! the touch cells' chunk: sixteen touch steps

//! `nb` bytes of a pattern whose neighbouring touch steps differ
def private touch_pattern(nb : int64) : array<uint8> =>
    <- [for (i in range64(nb)); uint8((i * 131l + (i >> 12l) * 7l) & 255l)]

//! one byte a 4096-byte step of `buf`, summed on this thread: the touch's reference
def private serial_touch_sum(buf : array<uint8>) : uint {
    var sum = 0u
    var i = 0l
    while (i < long_length(buf)) {
        sum += uint(buf[i])
        i += 4096l
    }
    return sum
}

[test(description = "`touch_token_table` sums one byte a 4096-byte step over both planes of a table, a plane alone where the other is empty, and nothing over none")]
def test_token_table_touch(t : T?) {
    var quants <- touch_pattern(3l * 4096l + 77l)
    var scales <- touch_pattern(4096l + 5l)
    var none : array<uint8>
    let want_q = serial_touch_sum(quants)
    let want_s = serial_touch_sum(scales)
    t |> equal(touch_token_table(quants, scales, false), want_q + want_s, "both planes: the two serial walks' sums")
    t |> equal(touch_token_table(quants, none, true), want_q, "the quants alone, read ahead")
    t |> equal(touch_token_table(none, scales, false), want_s, "the scales alone")
    t |> equal(touch_token_table(none, none, false), 0u, "no plane: nothing read")
    scales[4096l] = uint8(int(scales[4096l]) ^ 255)
    t |> success(touch_token_table(quants, scales, false) != want_q + want_s, "the control - a changed touched byte of the scales moves the sum")
    delete quants
    delete scales
}

[test(description = "`touch_mapped_span` over five chunks and a ragged tail, on one job, two or eight, sums one byte a 4096-byte step exactly as one serial walk does, with the read-ahead on and off, inline and over a job queue; a changed byte between two steps moves nothing and a changed touched byte moves the sum")]
def test_ngram_touch_chunks(t : T?) {
    let nb = 5l * TOUCH_CHUNK + 12345l
    var buf <- touch_pattern(nb)
    let want = serial_touch_sum(buf)
    let base = unsafe(addr<void?>(buf[0]))
    t |> success(!is_job_que_available(), "the inline leg needs a que-less process")
    t |> equal(touch_mapped_span(base, nb, TOUCH_CHUNK, 8, false), want, "inline: the serial walk's sum")
    t |> equal(touch_mapped_span(base, nb, TOUCH_CHUNK, 8, true), want, "inline, each chunk read ahead: the same sum")
    with_dasllama_jobque_() {
        t |> equal(touch_mapped_span(base, nb, TOUCH_CHUNK, 1, false), want, "over the job queue on one job: the same sum")
        t |> equal(touch_mapped_span(base, nb, TOUCH_CHUNK, 2, false), want, "... on two jobs, three chunks each")
        t |> equal(touch_mapped_span(base, nb, TOUCH_CHUNK, 8, false), want, "... on a job a chunk")
        t |> equal(touch_mapped_span(base, nb, TOUCH_CHUNK, 8, true), want, "... each chunk read ahead")
        let between = 3l * TOUCH_CHUNK + 8193l
        buf[between] = uint8(int(buf[between]) ^ 255)
        t |> equal(touch_mapped_span(base, nb, TOUCH_CHUNK, 8, false), want, "a byte between two steps is not read")
        let touched = 3l * TOUCH_CHUNK + 8192l
        buf[touched] = uint8(int(buf[touched]) ^ 255)
        t |> success(touch_mapped_span(base, nb, TOUCH_CHUNK, 8, false) != want, "the control - a changed touched byte moves the sum")
    }
    delete buf
}

//! what a stream handed its sink
struct private StreamSeen {
    lens : array<int64>    //!< the groups' lengths, in the order they came
    bytes : array<uint8>   //!< the groups' bytes, in the order they came
    off_order : int = -1   //!< the first group whose pointer was not the buffer's next byte; -1: none
    jobs : int64           //!< the read-ahead jobs the stream asked
}

def private stream_collect(base : void?; nb, group : int64; read_ahead : bool) : StreamSeen {
    var seen = StreamSeen()
    var at = 0l
    let jobs0 = ngram_stream_ahead_jobs()
    stream_ngram_groups(base, nb, group, read_ahead) $(p : void?; len : int64) {
        let was = long_length(seen.bytes)
        seen.bytes |> resize(was + len)
        unsafe {
            if (seen.off_order < 0 && p != reinterpret<void?>(reinterpret<uint8?>(base) + at)) {
                seen.off_order = length(seen.lens)
            }
            memcpy(addr(seen.bytes[was]), p, len)
        }
        seen.lens |> push(len)
        at += len
    }
    seen.jobs = ngram_stream_ahead_jobs() - jobs0
    return <- seen
}

def private stream_checks(t : T?; seen : StreamSeen; buf : array<uint8>; lens : array<int64>; leg : string) {
    t |> equal(length(seen.lens), length(lens), "{leg}: the groups handed on")
    for (got, want in seen.lens, lens) {
        t |> equal(got, want, "{leg}: a group's length")
    }
    t |> equal(seen.off_order, -1, "{leg}: every group starts at the buffer's next byte")
    t |> equal(mismatch_exact(seen.bytes, buf, 0, 0, length(seen.bytes)), 0, "{leg}: every byte handed on is the buffer's")
}

[test(description = "`stream_ngram_groups` hands a buffer to its sink in order as whole groups and a ragged last one, every byte once; over a job queue with the read-ahead on a job is asked for every group but the first, none inline, none in single-thread mode and none with the read-ahead off; an empty buffer reaches no sink")]
def test_ngram_stream_groups(t : T?) {
    let group = 4l * TOUCH_CHUNK
    let nb = 3l * group + 777l
    var buf <- touch_pattern(nb)
    let base = unsafe(addr<void?>(buf[0]))
    t |> success(!is_job_que_available(), "the inline leg needs a que-less process")
    var solo <- stream_collect(base, nb, group, true)
    stream_checks(t, solo, buf, [group, group, group, 777l], "inline")
    t |> equal(solo.jobs, 0l, "with no job queue the stream asks no job")
    delete solo
    with_dasllama_jobque_() {
        var ahead <- stream_collect(base, nb, group, true)
        stream_checks(t, ahead, buf, [group, group, group, 777l], "read ahead")
        t |> equal(ahead.jobs, 3l, "a job reads each group but the first ahead")
        delete ahead
        var plain <- stream_collect(base, nb, group, false)
        stream_checks(t, plain, buf, [group, group, group, 777l], "no read-ahead")
        t |> equal(plain.jobs, 0l, "with the read-ahead off the stream asks no job")
        delete plain
        let single_mode = get_single_thread_()
        set_single_thread_(true)
        var single <- stream_collect(base, nb, group, true)
        set_single_thread_(single_mode)
        stream_checks(t, single, buf, [group, group, group, 777l], "single-thread")
        t |> equal(single.jobs, 0l, "in single-thread mode the stream asks no job")
        delete single
        var whole <- stream_collect(base, 2l * group, group, true)
        stream_checks(t, whole, buf, [group, group], "two whole groups")
        t |> equal(whole.jobs, 1l, "two groups ask one job")
        delete whole
        var none <- stream_collect(base, 0l, group, true)
        t |> equal(length(none.lens), 0, "an empty buffer reaches no sink")
        t |> equal(none.jobs, 0l, "... and asks no job")
        delete none
    }
    delete buf
}

[test(description = "The Metal device n-gram gather's fit rule: an image at three quarters of the device's working set fits with no reason and a byte past it does not, its reason naming the image's and the working set's megabytes; a skip on a build without das_metal")]
def test_ngram_dev_fits(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        let gb = 1073741824ul
        t |> success(metal_ngram_dev_fits(96ul * gb, 128ul * gb), "an image at three quarters of the working set fits")
        t |> success(!metal_ngram_dev_fits(96ul * gb + 1ul, 128ul * gb), "a byte past three quarters does not")
        t |> equal(metal_ngram_dev_ws_why(96ul * gb, 128ul * gb), "", "a fitting image gives no reason")
        let why = metal_ngram_dev_ws_why(96ul * gb + 1ul, 128ul * gb)
        t |> success(find(why, "98304 MB") >= 0 && find(why, "131072 MB") >= 0 && find(why, "three quarters") >= 0,
            "an image past three quarters gives the reason the host gathers: '{why}'")
    } else {
        t |> skip("das_metal is not built on this platform")
    }
}

[test(description = "The Metal device n-gram gather stands down where the table's home is named the host: the reason names the knob and its word; with the home named the card the same shell is refused for another reason")]
def test_metal_ngram_host_word(t : T?) {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        if (!g_env_metal.ngram_dev) {
            t |> skip("DASLLAMA_METAL_NGRAM_DEV=0 answers ahead of the table's home")
            return
        }
        var m = Model()
        let named0 = ngram_table_named()
        t |> success(set_ngram_table_("host"), "`host` names a home")
        let host_why = metal_ngram_dev_why(m)
        t |> success(set_ngram_table_("card"), "`card` names a home")
        let card_why = metal_ngram_dev_why(m)
        t |> success(set_ngram_table_(named0), "the word read before the cell is put back (`{named0}`)")
        t |> success(find(host_why, "the n-gram table's home is the host") >= 0 && find(host_why, "DASLLAMA_GPU_NGRAM=0") >= 0,
            "the host word stands the device gather down by name: '{host_why}'")
        t |> success(!empty(card_why) && find(card_why, "home is the host") < 0,
            "a shell under the card word is refused for another reason: '{card_why}'")
    } else {
        t |> skip("das_metal is not built on this platform")
    }
}

[test(description = "`ngram_table_form` names the table a discrete home's device gather stamps: an FP8 E4M3 table at a byte an element, a half-float one at two bytes an element, an IQ4_NL one at whole 32-element blocks of 18 bytes, and none for any other - each form one byte a row off its own row bytes, IQ4_NL at a head off whole blocks, and a type the gather has no stamp for refused")]
def test_ngram_table_form(t : T?) {
    t |> equal(ngram_table_form(GGML_TYPE_F8_E4M3, 128l, 128l), NGRAM_FORM_F8, "FP8 at a byte an element")
    t |> equal(ngram_table_form(GGML_TYPE_F8_E4M3, 129l, 128l), NGRAM_FORM_NONE, "FP8 a byte past its row: refused")
    t |> equal(ngram_table_form(GGML_TYPE_F16, 96l, 48l), NGRAM_FORM_F16, "a half float at two bytes an element")
    t |> equal(ngram_table_form(GGML_TYPE_F16, 48l, 48l), NGRAM_FORM_NONE, "a half-float table at a byte an element: refused")
    t |> equal(ngram_table_form(GGML_TYPE_IQ4_NL, 90l, 160l), NGRAM_FORM_NL4, "IQ4_NL at five blocks of 18 bytes, a head of 160")
    t |> equal(ngram_table_form(GGML_TYPE_IQ4_NL, 91l, 160l), NGRAM_FORM_NONE, "IQ4_NL a byte past its blocks: refused")
    t |> equal(ngram_table_form(GGML_TYPE_IQ4_NL, 90l, 150l), NGRAM_FORM_NONE, "IQ4_NL at a head off whole 32-element blocks: refused")
    t |> equal(ngram_table_form(GGML_TYPE_Q8_0, 136l, 128l), NGRAM_FORM_NONE, "a Q8_0 table, which no stamp decodes: refused")
}

[test(description = "`ngram_table_admits` takes a table in the form `ngram_table_form` names where the n-gram's ctx words, the hash constants and the heads fit the gather, and refuses an n-gram of one word or past the ctx plane's eight, too few multipliers or heads' rows, heads that do not fill the side row, an empty head, a head past the table's rows, and a form the gather does not stamp")]
def test_ngram_table_admits(t : T?) {
    let n = 3l
    let per = 2l
    let hd = 32l
    let heads = (n - 1l) * per
    var inscope mult <- [for (j in range64(NGRAM_CTX_WORDS)); uint64(j + 1l) * 0x9E3779B97F4A7C15ul]
    var inscope vocab <- [100l, 120l, 90l, 110l]
    var inscope off <- [0l, 100l, 220l, 310l]
    let rows = 420l
    let rb = hd
    t |> equal(ngram_table_admits(rows, rb, GGML_TYPE_F8_E4M3, mult, vocab, off, n, per, hd, heads * hd), NGRAM_FORM_F8, "the fitting FP8 table is taken")
    t |> equal(ngram_table_admits(rows, rb, GGML_TYPE_Q8_0, mult, vocab, off, n, per, hd, heads * hd), NGRAM_FORM_NONE, "a form the gather does not stamp")
    t |> equal(ngram_table_admits(rows, rb, GGML_TYPE_F8_E4M3, mult, vocab, off, 1l, per, hd, 0l), NGRAM_FORM_NONE, "an n-gram of one word")
    t |> equal(ngram_table_admits(rows, rb, GGML_TYPE_F8_E4M3, mult, vocab, off, NGRAM_CTX_WORDS + 1l, 1l, hd, NGRAM_CTX_WORDS * hd), NGRAM_FORM_NONE, "an n-gram past the ctx plane's words")
    var inscope short_mult <- [for (j in range(2)); mult[j]]
    t |> equal(ngram_table_admits(rows, rb, GGML_TYPE_F8_E4M3, short_mult, vocab, off, n, per, hd, heads * hd), NGRAM_FORM_NONE, "fewer multipliers than the n-gram's words")
    t |> equal(ngram_table_admits(rows, rb, GGML_TYPE_F8_E4M3, mult, vocab, off, n, per, hd, heads * hd + 1l), NGRAM_FORM_NONE, "heads that do not fill the side row")
    var inscope empty_head := vocab
    empty_head[2] = 0l
    t |> equal(ngram_table_admits(rows, rb, GGML_TYPE_F8_E4M3, mult, empty_head, off, n, per, hd, heads * hd), NGRAM_FORM_NONE, "a head with no rows")
    t |> equal(ngram_table_admits(rows - 1l, rb, GGML_TYPE_F8_E4M3, mult, vocab, off, n, per, hd, heads * hd), NGRAM_FORM_NONE, "the last head's rows a row past the table's")
}
