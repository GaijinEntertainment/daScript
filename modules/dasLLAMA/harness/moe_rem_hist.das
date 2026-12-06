options gen2
options persistent_heap
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true
options _function_length = 0

require dasllama/dasllama_transformer   // nolint:STYLE029,STYLE030,LINT019 — umbrella fires each arch [init] registration
require dasllama/dasllama_common
require dasllama/dasllama_load
require dasllama/dasllama_math
require dasllama/dasllama_image   // nolint:STYLE030,LINT019 — load_model_cached
require ?das_metal dasllama/dasllama_metal_prefill
require ../performance/profile_common.das
require daslib/jobque_boost
require daslib/fio   // nolint:STYLE030,LINT019 - used inside the Apple half alone
require math
require strings   // nolint:STYLE030,LINT019 - used inside the Apple half alone
require ?das_metal _prefill_probe_fixture

// MOE REMAINDER HISTOGRAM - the routed rows an expert of every layer of one window, as the tall pair's tiles see them:
// whole 128-row tiles, the remainder's 32-row tiles and their live rows. One window a size; prints a per-layer table for
// a few layers and the whole-window sums, and writes the counts (one line a layer) for moe_rem_race.das.
//
//   bin/daslang -jit modules/dasLLAMA/harness/moe_rem_hist.das -- <gguf> <out_dir> <npos,npos,..> [text_file]

struct Tally {
    touched : int
    rows : int
    tall_tiles : int
    tall_rows : int
    rem_rows : int
    rem_tiles : int
    live1_8 : int
    live9_16 : int
    live17_31 : int
    full32 : int
    multi_rem : int   //! experts with 2+ remainder tiles (the remainder decoded more than once)
    rem_decodes : int //! remainder tiles past the first of an expert
}

def add_expert(var t : Tally; n : int) {
    return if (n == 0)
    t.touched++
    t.rows += n
    t.tall_tiles += n / 128
    t.tall_rows += n / 128 * 128
    let rem = n % 128
    t.rem_rows += rem
    let tiles = (rem + 31) / 32
    t.rem_tiles += tiles
    t.multi_rem += tiles >= 2 ? 1 : 0
    t.rem_decodes += max(tiles - 1, 0)
    for (i in range(tiles)) {
        let live = min(rem - i * 32, 32)
        if (live <= 8) {
            t.live1_8++
        } elif (live <= 16) {
            t.live9_16++
        } elif (live < 32) {
            t.live17_31++
        } else {
            t.full32++
        }
    }
}

def show(tag : string; t : Tally) {
    print("{tag}: touched {t.touched} rows {t.rows} | tall: {t.tall_tiles} tiles {t.tall_rows} rows | rem: {t.rem_rows} rows in {t.rem_tiles} tiles (pad {t.rem_tiles * 32 - t.rem_rows}) live 1-8 {t.live1_8} 9-16 {t.live9_16} 17-31 {t.live17_31} 32 {t.full32} | experts with 2+ rem tiles {t.multi_rem}, extra rem decodes {t.rem_decodes}\n")
}

[export, cold_path]
def main {
    let args <- get_command_line_arguments()
    var at = 0
    for (i, a in count(), args) {
        if (a == "--") {
            at = i + 1
        }
    }
    let path = args[at]
    let out_dir = args[at + 1]
    let sizes = args[at + 2]
    let text = length(args) > at + 3 ? args[at + 3] : ""
    static_if (typeinfo builtin_module_exists(das_metal)) {
        set_metal_mode(MetalMode.required)
        var tr <- load_model_cached(path, QuantMode.q8)
        tr.config.seq_len = 8192l
        apply_box_profile_runtime()
        if (!tune_gate()) {
            panic("moe_rem_hist: tune_gate refused")
        }
        if (!empty(text)) {
            var toks <- encode_(tr, fread(text), true, false)
            print("prompt: {long_length(toks)} tokens of {text}\n")
            probe_set_text(toks)
            delete toks
        }
        let ne = int(tr.config.n_expert)
        let nl = int(tr.config.n_layers)
        with_dasllama_jobque_() {
            measure_one(tr, 512l, 1)
            for (ns in split(sizes, ",")) {
                let npos = to_int64(ns, false)
                metal_prefill_keep_moe_rows(true)
                var s <- make_run_state(tr.config)
                var toks <- probe_tokens(0l, npos)
                eval_(tr, s, toks)
                metal_prefill_keep_moe_rows(false)
                var inscope all <- metal_prefill_moe_rows_layers()
                var inscope last <- metal_prefill_moe_rows()
                if (length(all) != nl * ne) {
                    panic("moe_rem_hist: {length(all)} counts, want {nl * ne}")
                }
                // the stash's last layer against the engine's own last-layer readback, and every layer's sum
                var lastl = -1
                for (l in range(nl)) {
                    var sum = 0
                    for (e in range(ne)) {
                        sum += int(all[l * ne + e])
                    }
                    if (sum > 0) {
                        lastl = l
                    }
                    if (sum != 0 && sum != int(npos * tr.config.n_expert_used)) {
                        print("WARNING layer {l}: {sum} rows, want {npos * tr.config.n_expert_used}\n")
                    }
                }
                var same = true
                for (e in range(ne)) {
                    same = same && all[lastl * ne + e] == last[e]
                }
                print("\n== npos {npos}{empty(text) ? " (synthetic ids)" : " (text)"}: last routed layer {lastl}, stash vs engine readback {same ? "EQUAL" : "DIFFER"}\n")
                var whole = Tally()
                let tag = empty(text) ? "syn" : "txt"
                fopen(path_join(out_dir, "hist_{tag}_{npos}.txt"), "wb") $(f) {
                    for (l in range(nl)) {
                        var t = Tally()
                        let line = build_string() $(w) {
                            for (e in range(ne)) {
                                let n = int(all[l * ne + e])
                                add_expert(t, n)
                                add_expert(whole, n)
                                w |> write(e == 0 ? "" : ",")
                                w |> write(n)
                            }
                        }
                        fwrite(f, "{line}\n")
                        if (l == 0 || l == 1 || l == nl / 2 || l == nl - 1) {
                            show("layer {l}", t)
                        }
                    }
                }
                show("all {nl} layers", whole)
                delete toks
                delete s
            }
        }
        delete tr
    } else {
        panic("moe_rem_hist: no das_metal")
    }
}
