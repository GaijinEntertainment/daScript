// Shared model-presence + size-tier gate (+ the parity eyeball rail) for the dasLLAMA
// model-loading tests.
//
// The parity/audio fixtures load multi-GB GGUFs; loading every one on every iteration is the
// suite's main time sink. This gate keeps the fast iteration loop to each arch's small carrier;
// every model past the large-tier line is a category's (`_model_categories.das`) and runs only
// where a run names its category (`--category`). CI has no models on disk, so
// every case skips there regardless of tier — the gate only ever bites on a local box.

options gen2
options _dasllama_internal = true

module _model_tier shared public

require dasllama/dasllama_lint public
require dastest/testing_boost public
require daslib/fio public
require strings public
require daslib/strings_boost   // split — the DASLLAMA_TEST_ARMS comma list
require daslib/utf8_utils   // each_word - the transcript compares' word tokens
require math   // the tower-parity statistics
require dasllama/dasllama_gguf   // gguf_shard_paths — split models tier on their TOTAL size
require dasllama/dasllama_common   // decode_ — the eyeball rail detokenizes through the model
require dasllama/dasllama_tokenizer   // TokKind — a model loaded without its tokenizer logs ids
require dasllama/dasllama_env
require dasllama/dasllama_math
require dasllama/dasllama_audio_io   // load_audio_16k_mono: a corpus clip's samples
require dasllama/dasllama_load   // load_checkpoint: the stories15M load-once blocks
require dasllama/dasllama_gpu_resident   // resident_mirror_dtype — the mirror codec the box arms
require ../performance/model_specs.das   // prefix_match_len / fixture_ok — the fixture compare the board gates read too
require _compares public
require _model_categories public   // category_gate - the files a run opens only when it names their category

//! The KV codec a session takes to be served by the mirror the last load armed - a session on another codec rides the CPU rails.
def mirror_kv_dtype() : KVDtype => gpu_device_session_dtype_()

let SUPPRESSED_LOGIT = -1.0e30   //! a pinned id's logit on both arms

//! the log-probability of `target` under the logits row `v`: a NaN anywhere reads NaN (`hmax` and `hlse` fold with `max`, which drops
//! a NaN operand, so the row is scanned first); a pinned id at SUPPRESSED_LOGIT drops out of the sum on its own; the floor keeps an all-pinned or empty row finite
def target_logp(v : array<float>; target : int64) : float {
    for (x in v) {
        return x if (is_nan(x))
    }
    let m = max(SUPPRESSED_LOGIT, hmax(unsafe(addr<float const?>(v[0])), long_length(v)))
    return v[target] - m - float(log(hlse(v, m)))
}

//! the largest |logit| among the live ones: a suppressed id (`SUPPRESSED_LOGIT`) would set a relative bar to nonsense
def live_maxabs(v : array<float>) : float {
    var m = 0.0
    for (x in v) {
        let a = abs(x)
        if (a < -SUPPRESSED_LOGIT * 0.1 && a > m) {
            m = a
        }
    }
    return m
}

//! the bar a CPU row `cpu` holds a device row to: `rel` of its
//! largest live |logit| - a suppressed id and a NaN scale no bar, so
//! a NaN in the reference row reads past the bar its finite elements
//! set
def row_bar(cpu : array<float>; rel : float) : float => rel * live_maxabs(cpu)

//! a machine-local root: `set` (an environment record's field) where it is set, else the default `dflt`
def root_or(set, dflt : string) : string => empty(set) ? dflt : set

// Machine-local model root; override with DASLLAMA_MODELS_DIR (e.g. the x64 handoff box).
def models_dir() : string => root_or(g_env_harness.models_dir, "/Users/borisbatkin/Work/llama.cpp/models/")

//! the snapshot directory of hub repo `org/name` in the Hugging Face cache (HF_HOME, else HOME's default); "" where it is not stocked
def hf_snapshot_dir(repo : string) : string {
    let hub = !empty(g_env_core.hf_home) ? "{g_env_core.hf_home}/hub" : "{g_env_core.home}/.cache/huggingface/hub"
    let snaps = path_join(hub, "models--{replace(repo, "/", "--")}/snapshots")
    var found = ""
    if (stat(snaps).is_dir) {
        dir(snaps) $(name) {
            if (empty(found) && name != "." && name != ".." && fexist(path_join(path_join(snaps, name), "config.json"))) {
                found = path_join(snaps, name)
            }
        }
    }
    return found
}

//! the ASR corpus: the clips `../performance/setup_asr_rig.das --corpus` fetches and `benchmarks/asr/corpus.sha256` pins;
//! override with DASLLAMA_CORPUS_DIR
def corpus_dir() : string => root_or(g_env_test.corpus_dir, "{get_das_root()}/modules/dasLLAMA/benchmarks/asr/corpus/")

//! one corpus file by name (`jfk.wav`, `ru_fleurs.json`, `librispeech/<clip>.wav`)
def asr_clip(name : string) : string => path_join(corpus_dir(), name)

//! whether the corpus holds the clip `name`
def asr_clip_present(name : string) : bool => fexist(asr_clip(name))

//! true, with `t` skipped loudly, where the corpus does not hold the clip `name`
def asr_clip_absent(t : T?; name : string) : bool {
    return false if (asr_clip_present(name))
    t |> skip("{name} not present")
    return true
}

//! the corpus clip `name` at 16 kHz mono, empty after a loud skip of `t` where the corpus does not hold it
def asr_samples(t : T?; name : string) : array<float> {
    var samples <- load_audio_16k_mono(asr_clip(name))
    if (empty(samples)) {
        t |> skip("{name} not present")
    }
    return <- samples
}

//! an ASR family's oracle dumps under the model root, beside the TTS families' `tts_oracle/`
def asr_oracle_dir(family : string) : string => path_join(models_dir(), "asr_oracle/{family}")

//! where llama2.c's stories15M.bin and tokenizer.bin sit: the models directory, as `test_fixtures` pins them; DASLLAMA_LLAMA2C_DIR
//! names another folder
def llama2c_dir() : string => root_or(g_env_test.llama2c_dir, models_dir())

//! `body` with the half rows' form pinned and no bake target armed, both put back after it
def with_rows_f32(floats : bool; body : block<() : void>) {
    let armed = bake_cpu_override_active()
    var inscope target <- bake_cpu_override_config()
    clear_bake_backend_override()
    set_rows_f32(floats)
    invoke(body)
    reset_rows_f32()
    if (armed) {
        pin_backend_for_bake(target)
    }
}

// Arm filter for the metal suites: DASLLAMA_TEST_ARMS = comma-separated substrings; when set,
// only arm blocks whose name matches a token run. The skip is LOUD (t |> skip) so a filtered
// run can never masquerade as full coverage. Unset/empty = every arm runs. Drive through
// modules/dasLLAMA/tests/run.das — see modules/dasLLAMA/tests/CLAUDE.md.
def arm_on(t : T?; name : string) : bool => filter_on(t, g_env_test.test_arms, "DASLLAMA_TEST_ARMS", "arm", name, false)

//! `arm_on` with no skip registered: why the arm filter leaves the arm `name` out, "" where the arm runs - for a block whose
//! other cells run whatever the filter says, the arm's cell held as a skip
def arm_why(name : string) : string => filter_why(g_env_test.test_arms, "DASLLAMA_TEST_ARMS", "arm", name, false)

// Family filter for the model-loading suites: DASLLAMA_TEST_FAMILY = comma-separated family
// tokens (the list is CLAUDE.md's family filter section) matched EXACTLY — not
// substrings, so "llama" can never accidentally select a non-llama block. When set, only blocks tagged with a
// listed family run; model-free blocks (kernel units, the image mechanics arm) carry no tag and
// always run. Loud-skip contract identical to arm_on. Drive through run.das --family — the
// profiling cadence gate: a llama-format round re-verifies the llama family only.
def family_on(t : T?; name : string) : bool => filter_on(t, g_env_test.test_family, "DASLLAMA_TEST_FAMILY", "family", name, true)

//! whether a stripped token of the comma list `filter` is a
//! substring of `name`
def private token_in(filter, name : string) : bool {
    for (tok in split(filter, ",")) {
        let tk = strip(tok)   // "arm12, batch" — the comma-adjacent space must not defeat the match
        return true if (!empty(tk) && find(name, tk) >= 0)
    }
    return false
}

//! true when `filter` (the comma list `env` holds) is empty or one of its stripped tokens matches `name` - equal to it
//! when `exact`, a substring of it otherwise; else the cell has registered the loud skip naming `what`
def private filter_on(t : T?; filter, env, what, name : string; exact : bool) : bool {
    let why = filter_why(filter, env, what, name, exact)
    return true if (empty(why))
    t |> skip(why)
    return false
}

//! why the filter `filter` (the environment's `env`) leaves the `what` `name` out - matched exactly or as a token - "" where
//! it runs
def private filter_why(filter, env, what, name : string; exact : bool) : string {
    return "" if (empty(filter) || (exact ? list_names(filter, name) : token_in(filter, name)))
    return "{what} '{name}' filtered out ({env}={filter})"
}

//! whether the arm filter `filter` (a DASLLAMA_TEST_ARMS value) reaches any of `names`: it is empty, or one of its tokens
//! is a substring of one of them
def arms_reached(filter : string; names) : bool {
    return true if (empty(filter))
    for (name in names) {
        return true if (token_in(filter, name))
    }
    return false
}

//! `arm_why` over a list: whether the arm filter reaches any of `names`, no skip registered
def any_arm_on(names) : bool => arms_reached(g_env_test.test_arms, names)

//! `arm_on` over every arm one load serves: true where the arm
//! filter reaches any of `names`; else the cell has registered the
//! one loud skip naming them all
def arms_on(t : T?; names : array<string>) : bool {
    return true if (any_arm_on(names))
    t |> skip("arms {names} filtered out (DASLLAMA_TEST_ARMS={g_env_test.test_arms})")
    return false
}

// EYEBALL RAIL (REVIEW: "Every test that compares logits also logs decoded text"): every token-for-token generate cell logs both decoded
// streams — a red (or a stale-cache green) should read as TEXT in the log, not as an id diff.
// Decoded model text may carry raw newlines that would split a one-line log record, so every
// eyeball string renders through the \n escape.

def eyeball_str(s : string) : string => replace(s, "\n", "\\n")

//! temp files beside the image `path`, named `<path>.*.tmp`
def image_tmp_count(path : string) : int {
    var found : array<string>
    expand_glob("{path}.*.tmp", found)
    return length(found)
}

//! a model loaded without its tokenizer (`load_gguf`) logs the ids themselves, since there is no vocabulary to decode them through
//! a cut's claims off its load: the trunk blocks its name states and, where `arch` is named, its family; `cut_within`
//! asserts them on a cell, `cut_held` (`_resident_feed.das`) collects them into a block's recorder
def cut_claim(m : Model; blocks : int64; arch : string = "") : tuple<ok : bool; msg : string> {
    let family = empty(arch) ? "" : ", a {arch}-family model ({m.arch})"
    return (ok = m.config.n_layers == blocks && (empty(arch) || m.arch == arch),
        msg = "the cut holds the {blocks} trunk blocks its name claims ({m.config.n_layers} loaded){family}")
}

//! `cut_claim` asserted on `t`, `tag` opening its message
def cut_within(t : T?; tag : string; m : Model; blocks : int64; arch : string = "") {
    let c = cut_claim(m, blocks, arch)
    t |> success(c.ok, "{tag}{c.msg}")
}

//! `id` decoded into `pieces` once - the readable side of a compare's log; an id outside the vocabulary keeps nothing
def keep_piece(var pieces : table<int64; string>; m : Model; id : int64) {
    if (id >= 0l && id < m.config.vocab_size && !key_exists(pieces, id)) {
        pieces |> insert(id, decode_(m, [id]))
    }
}

def eyeball_text(m : Model; ids : array<int64>) : string => m.tok.kind == TokKind.unset ? "ids {ids}" : eyeball_str(decode_(m, ids))

def log_gen_texts(m : Model; tag : string; cpu_ids, gpu_ids : array<int64>) {
    to_log(LOG_INFO, "{tag} CPU text: {eyeball_text(m, cpu_ids)}\n")
    to_log(LOG_INFO, "{tag} GPU text: {eyeball_text(m, gpu_ids)}\n")
}

//! a logits row's argmax id and its decoded piece
def pick_text(m : Model; row : array<float>) : string {
    var inscope one <- [argmax_of(row)]
    return "{one[0]} '{eyeball_text(m, one)}'"
}

//! a logits compare's log line: each side's argmax piece beside the measured max difference
def log_logits_pair(m : Model; tag : string; got, want : array<float>; diff : float) {
    to_log(LOG_INFO, "{tag}: argmax {pick_text(m, got)} against {pick_text(m, want)}, maxdiff {diff}\n")
}

//! a device-gathered run's rows against the host-embedded run's (`per_step` a step): the counts equal, every row's logits pair
//! logged and its maxdiff 0
def gathered_rows_bit_same(t : T?; m : Model; tag : string; dev, host : array<array<float>>; per_step : int64) {
    log_gathered_rows(m, tag, dev, host, per_step)
    gathered_rows_bit_same(t, tag, dev, host, per_step)
}

//! the gathered rows' compare log alone, read while the model `m` decodes the picks
def log_gathered_rows(m : Model; tag : string; dev, host : array<array<float>>; per_step : int64) {
    for (i in range64(min(long_length(dev), long_length(host)))) {
        let at = "{tag} step {i / per_step}, row {i % per_step}"
        log_logits_pair(m, "{at}: the gathered row against the host row", dev[i], host[i], logits_maxdiff(dev[i], host[i]))
    }
}

//! the gathered rows' asserts alone, after the model is gone
def gathered_rows_bit_same(t : T?; tag : string; dev, host : array<array<float>>; per_step : int64) {
    t |> equal(long_length(dev), long_length(host), "{tag}: both runs stepped every row")
    for (i in range64(min(long_length(dev), long_length(host)))) {
        let diff = logits_maxdiff(dev[i], host[i])
        let at = "{tag} step {i / per_step}, row {i % per_step}"
        t |> equal(diff, 0.0, "{at}: the gathered rows' logits bit for bit the host rows' (maxdiff {diff})")
    }
}

//! the first `n` ids of `ids` evaluated on `s` in calls of `chunk` ids or fewer
def eval_chunked(t : Model; var s : Session; ids : array<int64>; n, chunk : int64) {
    var p = 0l
    while (p < n) {
        let e = min(p + chunk, n)
        var part <- [for (i in range64(p, e)); ids[i]]
        eval_(t, s, part)
        delete part
        p = e
    }
}

//! the bytes two sessions' K and V caches differ in over their first `npos` positions, trunk layer by layer (a paged session
//! read through its block table): a flat slab past the rows a store wrote holds whatever its pages held, so a cache compare
//! reads the written rows and no others - a NextN head's slab among those left out, its rows a draft round's
def kv_rows_differ(var sa : Session; var sb : Session; c : Config; npos : int64) : tuple<k : int64; v : int64> {
    var dk = 0l
    var dv = 0l
    unsafe {
        for (l in range64(c.n_layers)) {
            let kvd = layer_kv_dim(c, l)
            let krb = kv_row_bytes(sa.kv_dtype_k, kvd)
            let vrb = kv_row_bytes(sa.kv_dtype_v, kvd)
            let ak = kv_layer_kbase(sa, l, c.seq_len)
            let bk = kv_layer_kbase(sb, l, c.seq_len)
            let av = kv_layer_vbase(sa, l, c.seq_len)
            let bv = kv_layer_vbase(sb, l, c.seq_len)
            for (pos in range64(npos)) {
                let ar = kv_phys_row(sa, pos)
                let br = kv_phys_row(sb, pos)
                for (b in range64(krb)) {
                    dk += ak[ar * krb + b] != bk[br * krb + b] ? 1l : 0l
                }
                for (b in range64(vrb)) {
                    dv += av[ar * vrb + b] != bv[br * vrb + b] ? 1l : 0l
                }
            }
        }
    }
    return (k = dk, v = dv)
}

//! the K/V codec a test session on `tr` takes: the armed mirror's where the model holds no host plane (the device serves
//! every call), else f32 - the CPU rails' exact reference
def served_session_kv(tr : Model) : KVDtype => tr.planes_trimmed ? mirror_kv_dtype() : KVDtype.f32

//! `prompt` greedily continued `n_gen` ids through `generate` on a fresh session (`served_session_kv`): the prompt's echo past
//! its first id, then the continuation
def greedy_gen(tr : Model; prompt : array<int64>; n_gen : int) : array<int64> {
    var out : array<int64>
    with_dasllama_jobque_() {
        var s = make_run_state(tr.config, served_session_kv(tr), served_session_kv(tr))
        delete out
        out <- generate(tr, s, prompt, length(prompt) + n_gen)
        delete s
    }
    return <- out
}

//! A fresh f16 session's two prefill windows - `w1`, then `w2` - and `n` greedy steps after them: the last window's
//! logits and the steps' tokens, the reference a segmented-window cell holds a session to.
struct TwoWindowRun {
    logits : array<float>
    ids : array<int64>
}

def two_window_greedy(tr : Model; w1, w2 : array<int64>; n : int64) : TwoWindowRun {
    var r : TwoWindowRun
    var s = make_run_state(tr.config, KVDtype.f16, KVDtype.f16)
    eval_(tr, s, w1)
    eval_(tr, s, w2)
    r.logits := s.logits
    r.ids <- greedy_from(tr, s, long_length(w1) + long_length(w2), n)
    delete s
    return <- r
}

//! `p` with its first id kept and the rest reversed: another prompt of the same length
def decoy_ids(p : array<int64>) : array<int64> {
    let n = long_length(p)
    return <- [for (i in range64(n)); i == 0l ? p[0] : p[n - i]]
}

//! A decoy session of codec `kdt`: `decoy_ids` of `w1` then `w2` as ONE window, which writes its own rows over panels
//! as long as a continuation of `w2` behind `w1` takes - so the panels that continuation gets off the buffer pool hold
//! another prompt's rows wherever it does not write them; returns the decoy's last row
def decoy_window(tr : Model; kdt : KVDtype; w1, w2 : array<int64>) : array<float> {
    var inscope whole := w1
    whole |> push_from(w2)
    var inscope d <- decoy_ids(whole)
    var s = make_run_state(tr.config, kdt, kdt)
    eval_(tr, s, d)
    var row := s.logits
    delete s
    return <- row
}

//! `n` greedy steps through `s` from position `pos`, each pick the argmax of the logits the step before left
def greedy_from(tr : Model; var s : Session; pos, n : int64) : array<int64> {
    var ids : array<int64>
    ids |> reserve(n)
    for (i in range64(n)) {
        let next = argmax(s, tr.config.vocab_size)
        ids |> push(next)
        forward(tr, s, next, pos + i)
    }
    return <- ids
}

//! `n` greedy picks through `eval_` from the logits `s` holds: each
//! pick the first argmax of the row the eval before it left, every
//! pick fed back. Takes no job queue
def greedy_eval_steps(m : Model; var s : Session; n : int) : array<int64> {
    let vocab = m.config.vocab_size
    var ids : array<int64>
    ids |> reserve(n)
    var one <- [argmax_of(s.logits, vocab)]
    for (_i in range(n)) {
        ids |> push(one[0])
        eval_(m, s, one)
        one[0] = argmax_of(s.logits, vocab)
    }
    delete one
    return <- ids
}

//! the last row's logits after one window of `prompt` on a fresh session of `m` with `kdt` K/V, under a job queue of its own
def window_last_logits(m : Model; prompt : array<int64>; kdt : KVDtype = KVDtype.f16) : array<float> {
    var out : array<float>
    with_dasllama_jobque_() {
        var s = make_run_state(m.config, kdt, kdt)
        eval_(m, s, prompt)
        out := s.logits
        delete s
    }
    return <- out
}

//! `body` under the bit-exact kernel modes a token-exact oracle needs - classic prefill attention, the scalar libm activations and
//! the per-token recurrent deltanet prefill (chunked under `dn_chunked`) - the previous modes put back after
def with_pinned_kernels(dn_chunked : bool; body : block) {
    let prev_attn = get_prefill_attn_mode()
    set_prefill_attn_mode(AttnPrefillMode.classic)
    let prev_act = get_act_vec()
    set_act_vec(false)
    let prev_dn = get_deltanet_prefill_mode()
    set_deltanet_prefill_mode(dn_chunked ? DnPrefillMode.chunked : DnPrefillMode.recurrent)
    invoke(body)
    set_prefill_attn_mode(prev_attn)
    set_act_vec(prev_act)
    set_deltanet_prefill_mode(prev_dn)
}

//! `body` under the pinned kernels with the recurrent deltanet prefill
def with_pinned_kernels(body : block) {
    with_pinned_kernels(false, body)
}

//! `prompt` greedily continued on a fresh session under the pinned kernels, the continuation against `want` token for token (the
//! first generated id sits at `length(prompt) - 1`, past generate's echo); `eyeball` logs both decoded. Free of T?, so it JITs
//! and the engine chain runs on the native stack.
def parity_gen_ok(tr : Model; prompt, want : array<int64>; dn_chunked : bool = false; eyeball : bool = false; prefix_bar : bool = false) : bool {
    let n_gen = length(want)
    let got <- parity_gen_ids(tr, prompt, n_gen, dn_chunked)
    if (eyeball) {
        to_log(LOG_INFO, "eyeball want: {eyeball_text(tr, want)}\n")
        to_log(LOG_INFO, "eyeball got:  {eyeball_text(tr, got)}\n")
    }
    return length(got) == n_gen && fixture_ok(prefix_bar, prefix_match_len(got, want), int64(n_gen))
}

//! `prompt` greedily continued for `n_gen` ids on a fresh session under the pinned kernels - the continuation alone, past
//! generate's echo (shorter than `n_gen` where the stream stopped early)
def parity_gen_ids(tr : Model; prompt : array<int64>; n_gen : int; dn_chunked : bool = false) : array<int64> {
    var got : array<int64>
    with_pinned_kernels(dn_chunked) {
        let ids <- greedy_gen(tr, prompt, n_gen)
        let echo = length(prompt) - 1
        delete got
        got <- [for (i in range(n_gen)); ids[echo + i]; where echo + i < length(ids)]
    }
    return <- got
}

//! `steps` greedy decode steps through `s` from BOS at position 0: each step's pick into `ids`, the last step's logits into `logits`
def greedy_ids(tr : Model; var s : Session; steps : int; var ids : array<int64>; var logits : array<float>) {
    ids |> reserve(steps)
    var token = 1l   // BOS
    var pos = 0l
    for (_i in range(steps)) {
        forward(tr, s, token, pos)
        pos++
        token = argmax(s, tr.config.vocab_size)
        ids |> push(token)
    }
    logits := s.logits
}

//! `a`'s root mean square, accumulated in double; 0 for an empty row
def rms(a : array<float>) : float {
    var ss = 0.0lf
    for (v in a) {
        ss += double(v) * double(v)
    }
    return float(sqrt(ss / double(max(long_length(a), 1l))))
}

//! sqrt(sum (got - ref)^2 / sum ref^2), accumulated in double: `got`'s distance from `ref` in `ref`'s magnitude; two lengths panic
def rel_l2(got, ref : array<float>) : float {
    if (long_length(got) != long_length(ref)) {
        panic("rel_l2: {length(got)} elements against the reference's {length(ref)}")
    }
    var num = 0.0lf
    var den = 0.0lf
    for (g, r in got, ref) {
        let d = double(g) - double(r)
        num += d * d
        den += double(r) * double(r)
    }
    return float(sqrt(num / max(den, 1e-30lf)))
}

//! `rel_l2` over the first min(length) elements of each - the deliberate trim of two runs whose lengths may part (a free run, a control)
def rel_l2_common(got, ref : array<float>) : float {
    let n = min(long_length(got), long_length(ref))
    return rel_l2(copy_span(got, 0l, n), copy_span(ref, 0l, n))
}

// the shared statistic core of the two tower_parity forms below
struct TowerParityStats {
    max_ad : double
    rms : double
    rel_elem : double
    rel_l2 : double
    cos : double
    norm_dev : double
}

def tower_parity_stats(t : T?; tag : string; ref, got : array<float>; var st : TowerParityStats) : bool {
    t |> equal(long_length(ref), long_length(got), "{tag}: length")
    if (long_length(ref) != long_length(got) || empty(ref)) {
        return false
    }
    var na = 0.0lf
    var nb = 0.0lf
    var dot = 0.0lf
    for (rv, gv in ref, got) {
        let a = double(rv)
        let b = double(gv)
        st.max_ad = max(st.max_ad, abs(a - b))
        na += a * a
        nb += b * b
        dot += a * b
    }
    st.rms = double(rms(ref))
    st.rel_elem = st.max_ad / max(st.rms, 1e-30lf)
    st.rel_l2 = double(rel_l2(got, ref))
    st.cos = dot / max(sqrt(na) * sqrt(nb), 1e-30lf)
    st.norm_dev = abs(sqrt(nb) - sqrt(na)) / max(sqrt(na), 1e-30lf)
    to_log(LOG_INFO, "{tag}: rel_elem={st.rel_elem} rel_l2={st.rel_l2} cos={st.cos} norm_dev={st.norm_dev} maxdiff={st.max_ad} rms={st.rms} n={long_length(ref)}\n")
    return true
}

//! The GPU-tower parity block, embedder-scale bars (derived from the f16-staging model, LOGGED
//! on green so a drifting margin is visible before it reds). rel_elem is SCALE-relative (max
//! abs diff over the CPU tensor rms).
def tower_parity(t : T?; tag : string; cpu, gpu : array<float>) {
    var st = TowerParityStats()
    return if (!tower_parity_stats(t, tag, cpu, gpu, st))
    t |> success(st.rel_elem <= 8e-3lf, "{tag}: rel_elem <= 8e-3")
    t |> success(st.rel_l2 <= 4e-3lf, "{tag}: rel_l2 <= 4e-3")
    t |> success(st.cos >= 1.0lf - 1e-5lf, "{tag}: cos >= 1-1e-5")
    t |> success(st.norm_dev <= 4e-3lf, "{tag}: norm_dev <= 4e-3")
}

//! the deep-tower bar on rel_l2 and the norm deviation: 3e-3 scaled by the square root of the depth
def tower_deep_bar(n_layers : int64) : double => 3e-3lf * sqrt(double(n_layers))

//! The deep-tower form: depth-scaled bars (rel_l2/norm <= 3e-3*sqrt(n_layers), cos within
//! 1e-4). rel_elem is LOGGED, never asserted — the worst single element rides attention
//! near-ties, which diverge O(1) under staging noise while the tensor stays structurally
//! identical.
def tower_parity_deep(t : T?; tag : string; cpu, gpu : array<float>; n_layers : int64) {
    var st = TowerParityStats()
    return if (!tower_parity_stats(t, tag, cpu, gpu, st))
    let bar = tower_deep_bar(n_layers)
    t |> success(st.rel_l2 <= bar, "{tag}: rel_l2 <= 3e-3*sqrt({n_layers})")
    t |> success(st.cos >= 1.0lf - 1e-4lf, "{tag}: cos >= 1-1e-4")
    t |> success(st.norm_dev <= bar, "{tag}: norm_dev <= 3e-3*sqrt({n_layers})")
}

// Machine-local whisper-model root; override with DASLLAMA_WHISPER_DIR.
def whisper_dir() : string => root_or(g_env_test.whisper_dir, "/Users/borisbatkin/Work/whisper.cpp/models/")


//! The TTS cells' data gate: the model, then the g2p pack (and the tagger pack when `postag`); a missing one skips loudly and answers true.
def tts_data_missing(t : T?; gguf : string; postag : bool = true) : bool {
    if (!model_available(t, gguf)) {
        return true
    }
    return tts_pack_missing(t, postag ? ["tts_g2p.bin", "tts_postag.bin"] : ["tts_g2p.bin"])
}

//! The Russian front end's data gate: its stress pack under models_dir(); absent skips loudly and answers true.
def ru_pack_missing(t : T?) : bool => tts_pack_missing(t, ["tts_g2p_ru.bin"])

def tts_pack_missing(t : T?; packs : array<string>) : bool {
    for (pack in packs) {
        if (!stat(path_join(models_dir(), pack)).is_valid) {
            t |> skip("{pack} not present")
            return true
        }
    }
    return false
}

// Presence + tier gate for a model-loading test. Returns true if the caller should proceed to
// load `path`; otherwise registers a LOUD skip on `t` (a category the run did not name, model absent, or
// large-tier without DASLLAMA_PARITY_FULL) and returns false — the arm lands in the suite's skipped count instead
// of masquerading as a pass (two real x64 failures hid behind the passing form for months).
// `skip` does NOT unwind: the caller's `if (!model_available(t, path)) return` exits the arm.
def model_available(t : T?; path : string) : bool {
    let gate = category_gate(path, g_env_test.test_categories)
    var why = empty(gate.why) ? family_skip_reason(path, g_env_test.test_family) : gate.why
    if (empty(why)) {
        why = model_tier_skip_reason(path, parity_full_mode() || gate.lifts_tier)
    }
    return true if (empty(why))
    t |> skip(why)
    return false
}

//! `model_available` for a snapshot directory (an HF-cache snapshot, a pack): `dir` holds a `config.json`, and its files total
//! under `MODEL_TIER_CEILING_BYTES` unless DASLLAMA_PARITY_FULL=1 is set; else a loud skip on `t` and false
def snapshot_available(t : T?; snap : string) : bool {
    if (!fexist(path_join(snap, "config.json"))) {
        t |> skip("snapshot {snap} not present")
        return false
    }
    var total = 0ul
    dir(snap) $(name) {
        if (name != "." && name != "..") {
            total += stat(path_join(snap, name)).size
        }
    }
    if (!parity_full_mode() && total > MODEL_TIER_CEILING_BYTES) {
        t |> skip("snapshot {base_name(snap)} is large-tier ({int64(total / (1024ul * 1024ul * 1024ul))} GB) - set DASLLAMA_PARITY_FULL=1 to run")
        return false
    }
    return true
}

//! true under the JIT with the model at `path` stocked; else the cell has registered the loud skip and its caller returns
def jit_model_available(t : T?; path : string) : bool => jit_only(t) && model_available(t, path)

//! true where the image rail is on (`DASLLAMA_IMAGE` not 0); else the cell has registered the loud skip and its caller
//! returns - a cell that asserts on a baked image has none to mint or map with the rail off
def image_rail_on(t : T?) : bool {
    return true if (g_env_engine.image)
    t |> skip("the image rail is off (DASLLAMA_IMAGE=0) - a model arm has no image to mint or map")
    return false
}

//! `blk` inside the engine's job queue with dispatch forced threaded (a chunk threshold of 1: every work count takes the
//! lanes), the threshold put back after
def with_threaded_jobque(blk : block<void>) {
    let prev_thresh = get_target_chunk_work()
    with_dasllama_jobque_() {
        set_target_chunk_work(1l)
        invoke(blk)
    }
    set_target_chunk_work(prev_thresh)
}

//! llama2.c's stories15M.bin, loaded once as Q8_0 on the CPU home for `blk`'s cells, then deleted; a `backend` pinned for the
//! load and the cells and cleared after. Skips off the JIT or without the file
def with_stories15m(t : T?; backend : string; blk : block<(var tr : Model) : void>) {
    return if (!jit_only(t))
    let path = path_join(llama2c_dir(), "stories15M.bin")
    if (!stat(path).is_valid) {
        t |> skip("stories15M.bin not present")
        return
    }
    if (!empty(backend)) {
        pin_kernel_backend(backend)
    }
    with_cpu_home_() {   //! the llama2.c oracle's cells read the CPU rails: the checkpoint loads on the CPU home, asked by name
        var tr <- load_checkpoint(path, QuantMode.q8)
        invoke(blk, tr)
        delete tr
    }
    if (!empty(backend)) {
        clear_kernel_backend_pin()
    }
}

//! the same on the box's own backend
def with_stories15m(t : T?; blk : block<(var tr : Model) : void>) {
    with_stories15m(t, "", blk)
}

//! a transcript's lower-cased word tokens, the punctuation and casing a near-tie token can flip left
//! out - what two rails of the same model must agree on
def transcript_words(text : string) : array<string> {
    var words : array<string>
    each_word(text, words)
    return <- words
}

//! The words two word lists share in order - their longest common subsequence - over the longer list's count, so a dropped
//! word and an inserted one each cost one word: the word-agreement floor's measure
def word_agreement(got, want : array<string>) : float {
    let ng = length(got)
    let nw = length(want)
    var inscope row, prev : array<int>
    row |> resize(nw + 1)
    prev |> resize(nw + 1)
    for (g in got) {
        for (j in range(nw)) {
            row[j + 1] = g == want[j] ? prev[j] + 1 : max(prev[j + 1], row[j])
        }
        swap(row, prev)
    }
    return float(prev[nw]) / float(max(max(nw, ng), 1))
}

let JFK_LINE = "And so, my fellow Americans, ask not what your country can do for you, ask what you can do for your country."   //! jfk.wav's words
let JFK_WORD_AGREE = 0.9   //! the jfk floor: two of its 22 words lost

//! a jfk transcript at `JFK_WORD_AGREE` of `JFK_LINE`'s words, the line's words reversed under the floor (the control)
def jfk_words_floor(t : T?; tag, text : string) {
    var inscope want <- transcript_words(JFK_LINE)
    var inscope got <- transcript_words(text)
    var inscope reversed <- [for (i in range(length(want))); want[length(want) - 1 - i]]
    let agree = word_agreement(got, want)
    let control = word_agreement(got, reversed)
    to_log(LOG_INFO, "{tag}: words {agree} (control {control}) of jfk's: '{text}'\n")
    t |> success(agree >= JFK_WORD_AGREE, "{tag}: the transcript holds {agree} of jfk's words in order, at least {JFK_WORD_AGREE}")
    t |> success(control < JFK_WORD_AGREE, "{tag}: against jfk's words reversed it holds {control}, under the floor (the control)")
}
