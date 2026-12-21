options gen2
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends
require dastest/testing_boost public
require ../performance/profile_common.das
require ../performance/fetch_models.das   // FetchArgs - the settling command's flags
require daslib/clargs
require dasllama/dasllama_gguf   // MODEL_TIER_CEILING_BYTES: a file past it is a category's
require _model_categories   // model_category: the category that holds a file
require run   // spec_files_of: the runner census's text read of the table
require ../../../utils/common/verified_download.das   // verified_download: the rail fetch_models downloads through
require daslib/fio
require ../../../utils/serverbench/_model_bench.das   // CARD_CORPUS: the files the model bench's card pass cuts its base from
require ../../../tests/dasHV/_dashv_test_common.das   // with_test_server: the hub stand-in a failed fetch reads
require ../../../utils/common/tests/_gzip_fixture.das   // gzip_stored: the .gz a gzipped row's fetch unpacks

// The shape invariants of the model-set table (../performance/model_specs.das, re-exported by
// profile_common — the one source of truth behind llm_catalog / official_catalog /
// models_provenance). Model-free data checks: a malformed row reds every PR before any box
// fetches or measures against it. The online fetch skips (OFFLINE) where huggingface.co does not answer.

[test(description = "Every model_specs row has a unique file key and unique display name, every official row pins provenance and parity evidence, and evidence carries exactly one prompt form while arm flags never appear without evidence")]
def test_model_specs_invariants(t : T?) {
    t |> run("spec rows are keyed, unique, and facet-coherent") @(t : T?) {
        var inscope specs <- model_specs()
        var seen, displays : table<string>
        for (s in specs) {
            t |> success(!empty(s.file), "every spec is keyed by file")
            t |> success(!key_exists(seen, s.file), "file keys are unique: {s.file}")
            seen |> insert(s.file)
            if (!empty(s.display)) {
                t |> success(!key_exists(displays, s.display), "display names are unique: {s.display}")
                displays |> insert(s.display)
            }
            if (s.official) {
                t |> success(!empty(s.url) || !empty(s.recipe),
                    "an official-board spec pins its provenance: {s.file}")
                // the board pregate refuses evidence-less models, so an official spec without
                // a frozen fixture could never board — catch it here, not mid-sweep
                t |> success(!empty(s.parity.gen),
                    "an official-board spec carries parity evidence: {s.file}")
            }
        }
        delete seen
        delete displays
    }
    t |> run("parity evidence is well-formed") @(t : T?) {
        var inscope specs <- model_specs()
        for (s in specs) {
            if (!empty(s.parity.gen)) {
                t |> success(empty(s.parity.prompt) != empty(s.parity.prompt_text),
                    "evidence carries exactly one prompt form (pinned ids, or text encoded in-model): {s.file}")
                t |> success(!s.parity.prefix_bar || length(s.parity.gen) >= 2,
                    "a prefix_bar fixture holds at least two ids, so its half-span bar is a token or more: {s.file}")
            } else {
                t |> success(!(s.parity.dn_chunked || s.parity.moe_reference
                        || s.parity.moe_per_expert || s.parity.require_dn_kq || s.parity.prefix_bar),
                    "arm flags without evidence are dead data: {s.file}")
            }
        }
    }
}

[test(description = "`prefix_match_len` stops at the first differing id and at the shorter row's length, and `fixture_ok` holds a whole match under both forms but a partial one only under prefix_bar when it covers at least half the span")]
def test_fixture_bar_rule(t : T?) {
    t |> run("the fixture compare: token for token, or a matching prefix of half the span under prefix_bar") @(t : T?) {
        let want <- [for (i in range(12)); 100l + int64(i)]
        var got := want
        t |> equal(prefix_match_len(got, want), 12l, "equal rows match whole")
        t |> success(fixture_ok(false, 12l, 12l) && fixture_ok(true, 12l, 12l), "a whole match holds under both forms")
        got[11] = 7l
        t |> equal(prefix_match_len(got, want), 11l, "a flipped last id stops the prefix there")
        t |> success(!fixture_ok(false, 11l, 12l), "the strict form reds a flipped last id")
        t |> success(fixture_ok(true, 11l, 12l), "the half-span form holds a flipped last id")
        t |> success(fixture_ok(true, 6l, 12l), "the bar sits at half the span: 6 of 12 hold")
        t |> success(!fixture_ok(true, 5l, 12l), "5 of 12 red the half-span form")
        got[11] = want[11]
        got[3] = 7l
        t |> equal(prefix_match_len(got, want), 3l, "a flip inside the first half stops the prefix there")
        t |> success(!fixture_ok(true, 3l, 12l) && !fixture_ok(false, 3l, 12l), "a flip inside the first half reds both forms")
        let short <- [for (i in range(5)); 100l + int64(i)]
        t |> equal(prefix_match_len(short, want), 5l, "a shorter row matches no further than its own length")
        t |> equal(prefix_match_len(want, short), 5l, "nor does a longer one")
    }
}

//! a row whose cell consumes a companion pinned on another row names it too: with the same url, bytes and sha256, or with
//! none of them, the pin left to the row that carries it - a bare name with no recipe that no row pins is a file no box gets
def private check_companion_pins(t : T?; specs : array<ModelSpec>) {
    var seen : table<string; string>
    var unpinned : array<string>
    for (s in specs) {
        for (c in s.companions) {
            if (empty(c.url)) {
                if (empty(c.recipe)) {
                    unpinned |> push(c.name)
                }
                continue
            }
            let prov = "{c.url}|{c.bytes}|{c.sha256}"
            let prev = seen?[c.name] ?? ""
            t |> success(empty(prev) || prev == prov, "a companion pinned on two rows carries the same provenance on both: {c.name}")
            seen[c.name] = prov
        }
    }
    for (name in unpinned) {
        t |> success(key_exists(seen, name), "a companion named with neither url nor recipe is pinned on another row: {name}")
    }
    var bare_english_pack = false
    for (s in specs) {
        for (c in s.companions) {
            bare_english_pack = bare_english_pack || (c.name == "tts_g2p.bin" && empty(c.url))
        }
    }
    t |> success(bare_english_pack && key_exists(seen, "tts_g2p.bin"), "the kokoro-ru row names the English phoneme pack bare, the kitten-nano row pins it")
    delete seen
}

[test(description = "`llm_catalog` and `official_catalog` are exact filters of the spec table, `spec_by_file` finds rows by path or base name, `mmproj_companion` pairs vision rows by name, and the image fixture and every companion are pinned on some row")]
def test_model_spec_views(t : T?) {
    t |> run("llm_catalog / official_catalog are exact filters over the table") @(t : T?) {
        var inscope specs <- model_specs()
        var inscope prof <- llm_catalog()
        var inscope off <- official_catalog()
        var want_prof = 0
        var want_off = 0
        for (s in specs) {
            want_prof += empty(s.display) ? 0 : 1
            want_off += s.official ? 1 : 0
        }
        t |> equal(length(prof), want_prof, "the profiled view keeps every displayed row and nothing else")
        t |> equal(length(off), want_off, "the official view keeps every official row and nothing else")
        for (s in prof) {
            t |> success(!empty(s.display), "a profiled row has a display name: {s.file}")
        }
        for (s in off) {
            t |> success(s.official, "an official view row is flagged official: {s.file}")
        }
    }
    t |> run("spec_by_file: a table row comes back whole, an off-table name comes back empty") @(t : T?) {
        var inscope hit <- spec_by_file("Qwen3-0.6B-Q8_0.gguf")
        t |> equal(hit.file, "Qwen3-0.6B-Q8_0.gguf")
        t |> success(!empty(hit.parity.gen), "the row's evidence rides along")
        var inscope miss <- spec_by_file("no-such-model.gguf")
        t |> equal(miss.file, "", "a miss is the empty spec")
        t |> success(empty(miss.parity.gen), "a miss carries no evidence")
        let shard = "Qwen3.8-Flash-Next-GGUF/UD-IQ4_XS/Qwen3.8-Flash-Next-UD-IQ4_XS-00001-of-00003.gguf"
        var inscope by_path <- spec_by_file(shard)
        t |> equal(by_path.file, shard, "a subfolder row comes back by its models-dir path")
        var inscope by_base <- spec_by_file("Qwen3.8-Flash-Next-UD-IQ4_XS-00001-of-00003.gguf")
        t |> equal(by_base.file, shard, "and by the base name the pregate holds")
    }
    t |> run("counting_prompt renders 1..N with the trailing comma") @(t : T?) {
        t |> equal(counting_prompt(3), "1, 2, 3,")
        t |> equal(counting_prompt(1), "1,")
    }
    t |> run("mmproj_companion pairs the vision rows and only them") @(t : T?) {
        var inscope g12 <- spec_by_file("gemma-4-12B-it-Q4_K_M.gguf")
        t |> equal(mmproj_companion(g12), "mmproj-gemma-4-12B-it-BF16.gguf")
        var inscope oss <- spec_by_file("gpt-oss-20b-mxfp4.gguf")
        t |> equal(mmproj_companion(oss), "", "a text-only row has no vision pairing")
        var shuffled <- ModelSpec(file = "toy.gguf", companions <- [
            ProvEntry(name = "coco-val2017-000000039769.jpg"),
            ProvEntry(name = "mmproj-toy.gguf")])
        t |> equal(mmproj_companion(shuffled), "mmproj-toy.gguf", "the mmproj is found by name, not by companion position")
        delete shuffled
        // the board's image legs need real coverage: at least two official vision decoders
        var inscope off <- official_catalog()
        var vision = 0
        for (s in off) {
            vision += empty(mmproj_companion(s)) ? 0 : 1
        }
        t |> success(vision >= 2, "the official board carries >= 2 vision rows (got {vision})")
    }
    t |> run("the image fixture is provenanced (some spec row owns its pin)") @(t : T?) {
        var inscope entries <- models_provenance()
        var pinned = false
        for (e in entries) {
            pinned ||= e.name == bench_image_fixture()
        }
        t |> success(pinned, "{bench_image_fixture()} rides a companion list, so every box provisions it")
        var inscope specs <- model_specs()
        check_companion_pins(t, specs)
    }
}

[test(description = "Every `models_provenance` entry is uniquely named under a known root with sha256 or a recipe, fetched entries are https with bytes and sha, and the view holds exactly the pinned text and ASR rows and companions, each once")]
def test_models_provenance_invariants(t : T?) {
    t |> run("the provenance view is well-formed") @(t : T?) {
        var inscope entries <- models_provenance()
        var seen : table<string>
        for (e in entries) {
            t |> success(!empty(e.name), "every entry is named")
            t |> success(!key_exists(seen, e.name), "names are unique")
            seen |> insert(e.name)
            t |> success(e.root == "llm" || e.root == "whisper", "root is a known symbol: {e.name}")
            // a registry-served file pins bytes AND sha; a converted file carries its recipe —
            // one of the two provenance stories must hold for every entry
            let sha_ok = length(e.sha256) == 64
            t |> success(sha_ok || !empty(e.recipe), "sha256 or recipe present: {e.name}")
            if (!empty(e.url)) {
                t |> success(starts_with(e.url, "https://"), "url is https: {e.name}")
                t |> success(e.bytes > 0l && sha_ok, "a fetched entry pins bytes and sha256: {e.name}")
            }
        }
        delete seen
    }
    t |> run("the provenance view is exactly the pinned rows of both halves") @(t : T?) {
        var inscope entries <- models_provenance()
        var names : table<string>
        for (e in entries) {
            names |> insert(e.name)
        }
        var want = 0
        var inscope aspecs <- asr_catalog()
        var asr_pins : table<string>
        for (a in aspecs) {
            if (!empty(a.prov.name)) {
                want++
                asr_pins |> insert(a.prov.name)
                t |> success(key_exists(names, a.prov.name), "an ASR carrier's pin is in the view: {a.prov.name}")
            }
            for (c in a.companions) {
                want++
                t |> success(key_exists(names, c.name), "an ASR companion is in the view: {c.name}")
            }
        }
        var inscope specs <- model_specs()
        var inscope counted : table<string>   // a companion two rows pin is one entry of the view
        for (s in specs) {
            if (!empty(s.url) || !empty(s.recipe)) {
                want++
                t |> success(key_exists(names, s.file), "a pinned text row is in the view: {s.file}")
            } elif (!key_exists(asr_pins, s.file)) {   // an audio-chat carrier's pin rides its asr_catalog spec
                t |> success(!key_exists(names, s.file), "an unpinned text row stays out of the view: {s.file}")
            }
            for (c in s.companions) {
                if (!key_exists(counted, c.name)) {
                    counted |> insert(c.name)
                    want++
                }
                t |> success(key_exists(names, c.name), "a text companion is in the view: {c.name}")
            }
        }
        t |> equal(length(entries), want, "the view carries every pin once and nothing else")
        delete asr_pins
        delete names
    }
}

[test(description = "Two provenance entries of one name merge so the url + sha entry wins in either order, two that state different pins name the fields, and the Russian stress copy carries its url wherever its rows sit")]
def test_prov_merge(t : T?) {
    let bare = ProvEntry(name = "x.gguf", root = "llm", recipe = "convert")
    let pinned = ProvEntry(name = "x.gguf", root = "llm", url = "https://h/x.gguf", bytes = 7l, sha256 = "s")
    for (pair in [(a = bare, b = pinned), (a = pinned, b = bare)]) {
        let m = prov_merge(pair.a, pair.b)
        t |> equal(m.differ, "", "a bare entry and a pinned one agree")
        t |> equal(m.merged.url, pinned.url, "the url entry wins whichever comes first")
        t |> equal(m.merged.bytes, 7l, "its bytes ride along")
        t |> equal(m.merged.sha256, "s", "its sha256 rides along")
        t |> equal(m.merged.recipe, "convert", "the bare entry's recipe fills the pinned one's gap")
    }
    var other = pinned
    other.url = "https://h/y.gguf"
    other.sha256 = "t"
    t |> equal(prov_merge(pinned, other).differ, "url, sha256", "different pins are named by field")
    var inscope entries <- models_provenance()
    var ru_url = ""
    for (e in entries) {
        ru_url = e.name == "tts_ctx_ru.gguf" ? e.url : ru_url
    }
    t |> success(!empty(ru_url), "tts_ctx_ru.gguf is fetched by its pinned url, not converted on-box")
}

[test(description = "Every ASR catalog entry a rig derive makes - a CrispASR-derived companion or a whisper.cpp q8 reference - says so in `rig_derived`, and no carrier and no other companion does: the field the fetch tool's convert arm reads")]
def test_rig_derived_rows(t : T?) {
    var derived = 0
    for (a in asr_catalog()) {
        t |> success(!a.prov.rig_derived, "{a.prov.name}: a row's carrier is fetched or converted, never rig-derived")
        for (c in a.companions) {
            let by_rig = !empty(c.crisp.args) || c.recipe == REF_Q8_RECIPE
            t |> equal(c.rig_derived, by_rig, "{c.name}: rig_derived says whether setup_asr_rig --refs derives it")
            derived += by_rig ? 1 : 0
        }
    }
    t |> success(derived > 0, "the catalog carries rig-derived entries: {derived}")
}

[test(description = "Every CrispASR-derived companion (`ProvEntry.crisp`) reads an f16 GGUF its own ASR row carries - the row's carrier or a companion no derive makes - and its recipe spells that source and the quantize arguments")]
def test_crisp_derived_companions(t : T?) {
    var derived = 0
    for (a in asr_catalog()) {
        var inscope row_files <- [for (o in a.companions); o.name; where empty(o.crisp.args)]
        row_files |> push(a.das_model)
        for (c in a.companions) {
            continue if (empty(c.crisp.args))
            derived++
            t |> success(has_value(row_files, c.crisp.source), "{c.name} derives from a file its row carries: {c.crisp.source}")
            t |> success(find(c.recipe, "from {c.crisp.source} beside it") >= 0 && find(c.recipe, "crispasr-quantize {c.crisp.args}:") >= 0,
                "{c.name}'s recipe spells its source and arguments")
        }
    }
    t |> success(derived > 0, "the catalog carries CrispASR-derived companions: {derived}")
}

[test(description = "Every `models_provenance` entry - a spec row's own pin, its companions, an ASR carrier - whose `bytes` put its file past `MODEL_TIER_CEILING_BYTES` is a model category's file, so no run opens it unless the run names its category")]
def test_large_rows_have_a_category(t : T?) {
    var inscope entries <- models_provenance()
    var large = 0
    for (e in entries) {
        continue if (e.bytes <= int64(MODEL_TIER_CEILING_BYTES))
        large++
        t |> success(!empty(model_category(e.name)),
            ("{e.name} pins {e.bytes >> 30l} GiB, past MODEL_TIER_CEILING_BYTES, and no category "
                + "holds it - add it to a model_categories() row (_model_categories.das) and that "
                + "row of ../TEST_CATEGORIES.md"))
    }
    t |> success(large > 0, "the table pins files past the line (the control the check needs)")
}

[test(description = "A provenance entry that pins a sha256 names its source at a revision, never at `resolve/main`, where the hub may serve other bytes under the same URL")]
def test_provenance_urls_pin_a_revision(t : T?) {
    var inscope entries <- models_provenance()
    var pinned = 0
    for (e in entries) {
        continue if (empty(e.sha256))
        pinned++
        t |> success(find(e.url, "/resolve/main/") < 0,
            "a sha256-pinned entry names its source at a revision, not resolve/main: {e.name}")
    }
    t |> success(pinned > 0, "the view holds sha256-pinned entries (the control the check needs)")
}

[test(description = "Every quantize-minted spec row names a fetched source, pins bytes and sha256 where it is also published, and carries the recipe its quantize spells into the provenance view, `convert_route` picks quantize, canary, no-recipe or a Windows refusal, and `mint_steps` refuses a missing source")]
def test_quantize_rows(t : T?) {
    t |> run("a quantize-minted row names a fetched source and reaches fetch_models with its recipe") @(t : T?) {
        var inscope entries <- models_provenance()
        var fetched : table<string>
        for (e in entries) {
            if (!empty(e.url) && length(e.sha256) == 64) {
                fetched |> insert(e.name)
            }
        }
        var minted = 0
        var inscope specs <- model_specs()
        for (s in specs) {
            continue if (empty(s.quantize.fmt))
            minted++
            t |> success(key_exists(fetched, s.quantize.source), "{s.file} mints from the fetched row {s.quantize.source}")
            t |> success(empty(s.url) || key_exists(fetched, s.file),
                "{s.file}: a published mint pins its bytes and sha256 beside the recipe that remakes it")
            let steps = quantize_commands(s.quantize, s.file, "", "calib.txt", "llama-imatrix", "llama-quantize")
            t |> equal(s.recipe, "{steps.imatrix}; {steps.quantize}", "{s.file}'s recipe spells its quantize")
            var reached = false
            for (e in entries) {
                if (e.name == s.file) {
                    reached = e.quantize.fmt == s.quantize.fmt && e.quantize.source == s.quantize.source && e.quantize.token_type == s.quantize.token_type
                }
            }
            t |> success(reached, "{s.file} reaches the provenance view with its quantize")
        }
        t |> success(minted > 0, "the table carries quantize-minted rows ({minted})")
        delete fetched
    }
    t |> run("fetch_models --convert routes a quantize row to the mint, a canary row to its conversion, any other to a warning, and Windows to a refusal") @(t : T?) {
        var minted = ProvEntry(name = "fmt-ladder/x-Q4_K-pure-local.gguf", quantize = QuantizeRecipe(source = "x-f16.gguf", imatrix = "fmt-ladder/x.imatrix", fmt = "Q4_K", token_type = "q4_k"))
        t |> equal(convert_route(minted, "darwin"), ConvertRoute.quantize, "a row with a quantize format mints")
        t |> equal(convert_route(minted, "windows"), ConvertRoute.refuse_platform, "... and refuses on Windows")
        let canary = ProvEntry(name = "canary-qwen-2.5b-decoder-q8_0.gguf", recipe = "convert_canary_to_ggml.py")
        t |> equal(convert_route(canary, "linux"), ConvertRoute.canary, "a canary row converts")
        let other = ProvEntry(name = "parakeet-tdt-0.6b-v2.gguf", recipe = "historic note")
        t |> equal(convert_route(other, "linux"), ConvertRoute.no_recipe, "any other row has no recipe to run")
        minted.name = "canary-Q4_K-local.gguf"
        t |> equal(convert_route(minted, "linux"), ConvertRoute.quantize, "the quantize format wins over a canary name")
    }
    t |> run("a quantize mint refuses without its source, builds the importance matrix only where it is absent") @(t : T?) {
        t |> equal(mint_steps(false, true), MintSteps.refuse_no_source, "no source: refused, whatever the matrix")
        t |> equal(mint_steps(false, false), MintSteps.refuse_no_source, "no source and no matrix: refused")
        t |> equal(mint_steps(true, false), MintSteps.imatrix_then_quantize, "no matrix: built, then the quantize")
        t |> equal(mint_steps(true, true), MintSteps.quantize, "a matrix on disk: the quantize alone")
    }
}

[test(description = "`board_provenance` holds every official row, the image fixture, every ASR carrier and mmproj and every TTS model, and excludes off-board rows and the tts_oracle parity files")]
def test_board_provenance(t : T?) {
    t |> run("a board box's fetch holds every file the board sweeps read, and no test-only carrier") @(t : T?) {
        var names : table<string>
        for (e in board_provenance()) {
            names |> insert(e.name)
        }
        for (s in official_catalog()) {
            t |> success(key_exists(names, s.file), "official row {s.file}")
        }
        t |> success(key_exists(names, bench_image_fixture()), "the image fixture")
        for (a in asr_catalog()) {
            t |> success(key_exists(names, a.das_model), "ASR carrier {a.das_model}")
            t |> success(empty(a.das_mmproj) || key_exists(names, a.das_mmproj), "ASR mmproj {a.das_mmproj}")
        }
        for (s in tts_catalog()) {
            t |> success(key_exists(names, s.file), "TTS model {s.file}")
        }
        t |> success(!key_exists(names, "Mistral-7B-Instruct-v0.3-Q8_0.gguf"), "a row off the board stays out")
        for (n in keys(names)) {
            t |> success(!(n |> starts_with("tts_oracle")), "the on-box parity oracles stay out: {n}")
        }
        delete names
    }
}

[test(description = "fetch_models parses -o NAME into a one-row scope with no board set and --board into the board set with no row scope")]
def test_fetch_models_flags(t : T?) {
    t |> run("-o names one row by substring; --board asks the board set") @(t : T?) {
        let one <- parse_args(default<FetchArgs>, ["-o", "kokoro-82m"])
        t |> success(one |> is_ok, "-o parses")
        let a = one |> unwrap
        t |> equal(a.only, "kokoro-82m", "-o is the one-row scope")
        t |> success(!a.board, "-o asks no board set")
        let board <- parse_args(default<FetchArgs>, ["--board"])
        t |> success(board |> is_ok, "--board parses")
        let b = board |> unwrap
        t |> success(b.board && empty(b.only), "--board is the board set, no row scope")
    }
}

[test(description = "fetch_models --run classifies a listed file by its provenance entry - a url fetches, a quantize recipe mints, any other recipe converts, no row or a row pinning nothing is unfetchable -, adds a fetched row's companions the directory lacks once, sums the fetched bytes, reads the runner's list, says each kind's line, refuses a plan short of room by how much, and names a gated file's 401 or 403 a file that needs access")]
def test_fetch_plan(t : T?) {
    let fetched = ProvEntry(name = "a.gguf", root = "llm", url = "https://huggingface.co/o/r/resolve/0123/a.gguf", bytes = 100l, sha256 = "aa")
    let minted = ProvEntry(name = "m.gguf", root = "llm", quantize = QuantizeRecipe(source = "src.gguf", imatrix = "m.imatrix", fmt = "IQ1_S", token_type = "q8_0"))
    let converted = ProvEntry(name = "v.gguf", root = "llm", recipe = "convert: a script")
    let bare = ProvEntry(name = "r.gguf", root = "llm")
    t |> run("each kind is its entry's: a url first, then a quantize recipe, then any recipe, else none") @(t : T?) {
        t |> equal(fetch_kind(fetched), FetchKind.fetch, "a url fetches")
        var both = minted
        both.url = "https://huggingface.co/x"
        t |> equal(fetch_kind(both), FetchKind.fetch, "a published mint fetches")
        t |> equal(fetch_kind(minted), FetchKind.mint, "a quantize recipe with no url mints")
        t |> equal(fetch_kind(converted), FetchKind.convert, "another recipe converts")
        t |> equal(fetch_kind(bare), FetchKind.unfetchable, "a row pinning nothing is unfetchable")
    }
    t |> run("the runner's list reads back as (name, asked), a line a file, the lines with no tab left out") @(t : T?) {
        let listed <- missing_list_parse("a.gguf\ttest_x.das, test_y.das\nsub/b.gguf\ttest_z.das\nnoise\n\n")
        t |> equal(length(listed), 2, "two files: {listed}")
        t |> equal(listed[0].name, "a.gguf", "the first file")
        t |> equal(listed[0].asked, "test_x.das, test_y.das", "with the files that name it")
        t |> equal(listed[1].name, "sub/b.gguf", "a subfolder's file by its path")
    }
    t |> run("the plan: a kind a file, a fetched row's absent companions once, the fetched bytes summed") @(t : T?) {
        let dir = path_join(test_temp_dir(), "dasllama_fetch_plan")
        mkdir_rec(dir)
        fopen(path_join(dir, "c_have.gguf"), "wb") $(f) {
            f |> fwrite("x")
        }
        let c_have = ProvEntry(name = "c_have.gguf", root = "llm", url = "https://huggingface.co/c_have", bytes = 7l, sha256 = "cc")
        let c_new = ProvEntry(name = "c_new.gguf", root = "llm", url = "https://huggingface.co/c_new", bytes = 20l, sha256 = "dd")
        var inscope entries <- [fetched, minted, converted, bare, c_have, c_new]
        var inscope companions : table<string; array<string>>
        companions["a.gguf"] <- ["c_have.gguf", "c_new.gguf", "m.gguf"]
        let listed <- [(name = "a.gguf", asked = "t1.das"), (name = "m.gguf", asked = "t2.das"), (name = "v.gguf", asked = "t3.das"),
                       (name = "r.gguf", asked = "t4.das"), (name = "u.gguf", asked = "t5.das")]
        var inscope plan <- fetch_plan(listed, entries, companions, dir)
        let names <- [for (item in plan.items); item.name]
        t |> equal(join(names, ","), "a.gguf,c_new.gguf,m.gguf,v.gguf,r.gguf,u.gguf", "each listed file once, a fetched row's absent companion beside it, the one on disk and the one listed already not again")
        let kinds <- [for (item in plan.items); int(item.kind)]
        t |> equal(join([for (k in kinds); "{k}"], ","), "{int(FetchKind.fetch)},{int(FetchKind.fetch)},{int(FetchKind.mint)},{int(FetchKind.convert)},{int(FetchKind.unfetchable)},{int(FetchKind.unfetchable)}", "the kinds in order")
        t |> equal(plan.fetch_bytes, 120l, "the fetched bytes: the file and its absent companion")
        t |> success(find(plan_line(plan.items[0], dir), "FETCH a.gguf: 100 bytes") == 0 && find(plan_line(plan.items[0], dir), fetched.url) > 0
            && find(plan_line(plan.items[0], dir), "named by t1.das") > 0, "a fetch line: the bytes, the url, the files naming it: {plan_line(plan.items[0], dir)}")
        t |> success(find(plan_line(plan.items[1], dir), "a companion on the row of a.gguf") > 0, "a companion's line names the row it rides: {plan_line(plan.items[1], dir)}")
        let mint = plan_line(plan.items[2], dir)
        t |> success(find(mint, "MINT m.gguf") == 0 && find(mint, "IQ1_S from src.gguf, not on the box") > 0 && find(mint, "--convert -o m.gguf") > 0, "a mint line: the format, its source's state, the command that mints it: {mint}")
        t |> success(find(plan_line(plan.items[3], dir), "CONVERT v.gguf: no url - converted on-box, by hand: convert: a script") == 0, "a convert line with no route carries the recipe to run by hand")
        t |> success(find(plan_line(plan.items[4], dir), "UNFETCHABLE r.gguf: its row has no url and no recipe") == 0, "a row pinning nothing is said so")
        t |> success(find(plan_line(plan.items[5], dir), "UNFETCHABLE u.gguf: no model_specs or asr_catalog row names it (named by t5.das)") == 0, "a file no row names, with the files that name it")
        var why : string
        rmdir_rec(dir, why)
    }
    t |> run("a plan short of room is refused by how much; one that fits with the headroom, an empty one and an unknown room are not") @(t : T?) {
        let total = 5000000000l
        t |> equal(fetch_space_refusal("/m", total, total + DOWNLOAD_HEADROOM), "", "the files and the headroom fit exactly")
        let short = fetch_space_refusal("/m", total, total)
        t |> success(find(short, "REFUSED the plan needs 6.1 GB under /m") == 0 && find(short, "5.0 GB is free: 1.1 GB short") > 0, "short by the headroom: {short}")
        t |> equal(fetch_space_refusal("/m", 0l, 0l), "", "nothing to fetch fits anywhere")
        t |> equal(fetch_space_refusal("/m", total, -1l), "", "an unknown room refuses nothing")
    }
    t |> run("a gated file's 401 or 403 needs access, another HTTP error and each other end say what failed, a landed file says nothing") @(t : T?) {
        t |> equal(fetch_failure(fetched, DownloadOutcome(end = DownloadEnd.done, http = 200)), "", "a landed file")
        for (code in [401, 403]) {
            let gated = fetch_failure(fetched, DownloadOutcome(end = DownloadEnd.incomplete, have_bytes = 29l, http = code))
            t |> success(find(gated, "NEEDS-ACCESS a.gguf: ") == 0 && find(gated, "HTTP {code}") > 0 && find(gated, "without a token") > 0, "HTTP {code}: {gated}")
        }
        t |> success(find(fetch_failure(fetched, DownloadOutcome(end = DownloadEnd.incomplete, http = 404)), "FAILED a.gguf: {fetched.url} answered HTTP 404") == 0, "another HTTP error names its status")
        t |> success(find(fetch_failure(fetched, DownloadOutcome(end = DownloadEnd.incomplete, have_bytes = 60l, http = 206)), "60 of 100 bytes arrived") > 0, "a short transfer names what arrived")
        t |> success(find(fetch_failure(fetched, DownloadOutcome(end = DownloadEnd.sha_mismatch, have_sha = "ff", http = 200)), "sha256 ff, its row pins aa") > 0, "a wrong hash names both")
        t |> success(find(fetch_failure(fetched, DownloadOutcome(end = DownloadEnd.no_curl)), "curl is not on the box") > 0, "no curl")
        t |> success(find(fetch_failure(fetched, DownloadOutcome(end = DownloadEnd.no_rename, http = 200)), "could not be renamed") > 0, "no rename")
    }
}

//! the hub stand-in of the fetch run's cell: every path answers HTTP 404 with a body, as a hub answers a revision it lost
class FetchGoneServer : HvWebServer {
    def override onInit {
        ANY("*") <| @ [unused_argument(req)] (var req : HttpRequest?; var resp : HttpResponse?) : http_status {
            return resp |> JSON("\{\"error\":\"gone\"}", http_status.NOT_FOUND)
        }
    }
}

[test(description = "fetch_models --run exits 2 where the runner's census failed or the plan does not fit the room, 0 where it fits and no fetch is asked, and 1 where a fetch failed, whose partial file holding the HTTP error's body is removed")]
def test_fetch_census_exits(t : T?) {
    let dir = path_join(test_temp_dir(), "dasllama_fetch_census")
    let partial = path_join(dir, "gone.gguf.partial")
    var inscope companions : table<string; array<string>>
    let listed = "gone.gguf\ttest_x.das\n"
    with_test_server(type<FetchGoneServer>) $(base) {
        var inscope entries <- [ProvEntry(name = "gone.gguf", root = "llm", url = "{base}/gone.gguf", bytes = 10l, sha256 = "aa")]
        t |> equal(fetch_census((text = listed, rc = 3), "--suite x", entries, companions, dir, 1000, true), 2, "a failed census exits 2")
        t |> equal(fetch_census((text = listed, rc = 0), "--suite x", entries, companions, dir, 0, true), 2, "a plan past the room exits 2")
        t |> success(!stat(partial).is_valid, "... and fetches nothing")
        t |> equal(fetch_census((text = listed, rc = 0), "--suite x", entries, companions, dir, 1000, false), 0, "a plan that fits with no fetch asked exits 0")
        t |> equal(fetch_census((text = listed, rc = 0), "--suite x", entries, companions, dir, 1000, true), 1, "a fetch the hub answers HTTP 404 exits 1")
        t |> success(!stat(partial).is_valid, "and the partial file holding the error's body is removed")
    }
    var why : string
    rmdir_rec(dir, why)
}

[test(description = "fetch_models --run spawns the runner's census by argv over the run's arguments as a shell parts them: spaces and tabs part words, a single- or double-quoted span is part of its word without its quotes, an empty quoted span is an empty word, blanks alone no word")]
def test_run_words(t : T?) {
    t |> equal(join(run_words("--suite stocked  --only a,b"), "|"), "--suite|stocked|--only|a,b", "spaces part words, a run of them once")
    t |> equal(join(run_words("--only 'a b' --base \"x y\"\t--changed"), "|"), "--only|a b|--base|x y|--changed", "a quoted span with a space is one word; a tab parts words")
    t |> equal(join(run_words("--only=' a'b"), "|"), "--only= ab", "a quoted span inside a word joins it")
    t |> equal(join(run_words("--x ''"), "|"), "--x|", "an empty quoted span is an empty word")
    t |> equal(length(run_words(" \t ")), 0, "blanks alone are no word")
}

//! the hub stand-in of the gzipped fetch's cell: every path answers HTTP 416, as a hub answers a range past a file's end
class FetchWholeServer : HvWebServer {
    def override onInit {
        ANY("*") <| @ [unused_argument(req)] (var req : HttpRequest?; var resp : HttpResponse?) : http_status {
            return resp |> JSON("\{\"error\":\"range\"}", http_status.RANGE_NOT_SATISFIABLE)
        }
    }
}

[test(description = "A row whose url serves its file gzipped - the url ends in .gz, the file's name does not: every Bergamot row and vocabulary - downloads into `<file>.partial.gz` and lands unpacked: a whole .gz partial met again, the hub answering HTTP 416, unpacks into place at the row's bytes and sha256 with its sidecar; each end of the gzipped rail says what failed, and an HTTP status speaks only for a transfer that stopped short", timeout = 1200)]
def test_fetch_gzipped_rows(t : T?) {
    t |> run("a .gz url for a file not named .gz is gzipped, every Bergamot row's among them") @(t : T?) {
        t |> success(gzipped_source(ProvEntry(name = "m/x.bin", url = "https://h/x.bin.gz")), "a .gz url, a .bin file")
        t |> success(!gzipped_source(ProvEntry(name = "x.tar.gz", url = "https://h/x.tar.gz")), "a .gz file named .gz downloads as it is")
        t |> success(!gzipped_source(ProvEntry(name = "x.bin", url = "https://h/x.bin")), "a plain url")
        var inscope entries <- models_provenance()
        var bergamot = 0
        for (e in entries) {
            if (e.recipe == BERGAMOT_RECIPE) {
                bergamot++
                t |> success(gzipped_source(e), "a Bergamot entry is gzipped: {e.name}")
            }
        }
        t |> equal(bergamot, 10, "the five students and their vocabularies")
    }
    t |> run("a whole .gz partial the hub answers HTTP 416 for unpacks into place") @(t : T?) {
        let dir = path_join(test_temp_dir(), "dasllama_fetch_gz")
        var why : string
        rmdir_rec(dir, why)
        mkdir_rec(dir)
        let raw <- [for (i in range(3000)); uint8(i * 13 % 251)]
        let raw_path = path_join(dir, "raw.bin")
        write_fixture_bytes(raw_path, raw)
        let sha = file_sha256(raw_path)
        let final_path = path_join(dir, "student.bin")
        write_fixture_bytes("{final_path}.partial.gz", gzip_stored(raw))
        with_test_server(type<FetchWholeServer>) $(base) {
            var inscope entries <- [ProvEntry(name = "student.bin", root = "llm", url = "{base}/student.bin.gz", bytes = long_length(raw), sha256 = sha)]
            var inscope companions : table<string; array<string>>
            t |> equal(fetch_census((text = "student.bin\ttest_x.das\n", rc = 0), "--suite x", entries, companions, dir, 1000, true), 0,
                "the whole partial lands")
        }
        t |> equal(file_sha256(final_path), sha, "at the row's sha256")
        t |> success(fread("{final_path}.sha") |> starts_with("{sha}\t"), "its sidecar names the unpacked file's sha256")
        t |> success(!stat("{final_path}.partial.gz").is_valid && !stat("{final_path}.partial").is_valid, "no partial left")
        rmdir_rec(dir, why)
    }
    t |> run("each end of the gzipped rail says what failed; an HTTP status speaks only for a transfer that stopped short") @(t : T?) {
        let e = ProvEntry(name = "s.bin", root = "llm", url = "https://h/s.bin.gz", bytes = 100l, sha256 = "aa")
        let no_tool = fetch_failure(e, DownloadOutcome(end = DownloadEnd.no_gunzip))
        t |> success(find(no_tool, "FAILED s.bin: ") == 0 && find(no_tool, "{gunzip_tool()} is not on the box") > 0, no_tool)
        let bad = fetch_failure(e, DownloadOutcome(end = DownloadEnd.bad_gzip, have_bytes = 60l, http = 416, unpack_said = "not in gzip format"))
        t |> success(find(bad, "did not unpack") > 0 && find(bad, "not in gzip format") > 0 && find(bad, "HTTP") < 0, bad)
        let size = fetch_failure(e, DownloadOutcome(end = DownloadEnd.unpacked_size, have_bytes = 99l, http = 200))
        t |> success(find(size, "unpacked to 99 bytes, its row pins 100") > 0, size)
        let sha = fetch_failure(e, DownloadOutcome(end = DownloadEnd.sha_mismatch, have_sha = "ff", http = 416))
        t |> success(find(sha, "sha256 ff, its row pins aa") > 0, "a whole partial's hash off the pin says the hash, not the 416: {sha}")
        let short = fetch_failure(e, DownloadOutcome(end = DownloadEnd.incomplete, http = 404))
        t |> success(find(short, "answered HTTP 404") > 0, "a transfer stopped short names its status: {short}")
    }
}

[test(description = "A file no row names that a row's recipe makes with its type swapped - the same stem, the recipe spelling the type - plans as unfetchable, said so and hosted nowhere; another stem or a name with no type has no such row")]
def test_fetch_plan_type_sibling(t : T?) {
    let q2 = ProvEntry(name = "moe/m-exps-Q2_0.gguf", root = "llm", url = "https://huggingface.co/q2", bytes = 9l, sha256 = "ee",
        recipe = "llama-quantize --tensor-type ffn_up_exps=Q2_0 m.Q8_0.gguf m-exps-Q2_0.gguf Q8_0")
    let other = ProvEntry(name = "moe/m-exps3-Q1_0.gguf", root = "llm", recipe = "llama-quantize --tensor-type x=Q1_0 a b Q8_0")
    let fetched_only = ProvEntry(name = "moe/n-exps-Q2_0.gguf", root = "llm", url = "https://huggingface.co/n", bytes = 9l, sha256 = "ff")
    var inscope entries <- [q2, other, fetched_only]
    t |> equal(type_sibling("moe/m-exps-Q4_K.gguf", entries), q2.name, "the row of the same stem whose recipe spells its type")
    t |> equal(type_sibling("moe/n-exps-Q4_K.gguf", entries), "", "a row of the same stem with no recipe spelling its type makes nothing")
    t |> equal(type_sibling("moe/m-exps9-Q4_K.gguf", entries), "", "another stem has no sibling")
    t |> equal(type_sibling("plain.gguf", entries), "", "a name with no type has none")
    var inscope companions : table<string; array<string>>
    var inscope plan <- fetch_plan([(name = "moe/m-exps-Q4_K.gguf", asked = "t.das")], entries, companions, test_temp_dir())
    t |> equal(plan.items[0].kind, FetchKind.unfetchable, "still nothing to fetch")
    let line = plan_line(plan.items[0], test_temp_dir())
    t |> success(find(line, "UNFETCHABLE moe/m-exps-Q4_K.gguf: no row; made by the recipe of moe/m-exps-Q2_0.gguf with its type swapped; hosted nowhere") == 0, line)
}

[test(description = "The smallest pinned model file on huggingface.co fetches into the test's scratch directory through the download rail at its row's bytes and sha256; an offline box skips loudly", timeout = 1200)]
def test_fetch_download_online(t : T?) {
    var probe = ""
    let online = run_and_capture(["curl", "-sSI", "--max-time", "15", "-o", "/dev/null", "-w", "%\{http_code\}", "https://huggingface.co"], probe, 30.0)
    if (online != 0 || !(probe |> starts_with("2") || probe |> starts_with("3"))) {
        t |> skip("OFFLINE: huggingface.co did not answer (curl exit {online}, '{probe}') - the real fetch is unproven on this box")
        return
    }
    var inscope entries <- models_provenance()
    var at = -1
    for (e, i in entries, count()) {
        if (e.url |> starts_with("https://huggingface.co/") && (at < 0 || e.bytes < entries[at].bytes)) {
            at = i
        }
    }
    t |> success(at >= 0, "a pinned file lives on huggingface.co")
    return if (at < 0)
    let e = entries[at]
    let dir = path_join(test_temp_dir(), "dasllama_fetch_online")
    var why : string
    rmdir_rec(dir, why)
    mkdir_rec(dir)
    let dest = path_join(dir, base_name(e.name))
    let got = verified_download(e.url, "{dest}.partial", dest, "{dest}.sha", e.sha256, e.bytes) $ {
        pass
    }
    t |> equal(fetch_failure(e, got), "", "{e.name} ({e.bytes} bytes) lands")
    t |> equal(file_sha256(dest), e.sha256, "at its row's sha256")
    rmdir_rec(dir, why)
}

//! `s` is digits and lower-case hex letters alone: a commit's spelling
def private is_lower_hex(s : string) : bool {
    for (c in s) {
        return false if (!is_number(c) && (c < 'a' || c > 'f'))
    }
    return true
}

[test(description = "Every test fixture pins its source at a commit (no branch name) with bytes and sha256, each tokenizer vocabulary carries its .inp and .out corpora beside it, llama2.c's checkpoint and tokenizer are fixtures, each snapshot tokenizer folder holds the three files a snapshot's tokenizer reads, and no fixture is a spec row, a provenance entry or a catalog row - no sweep loads one")]
def test_fixtures_pinned(t : T?) {
    var inscope fixtures <- test_fixtures()
    let names <- {for (f in fixtures); f.name}
    var inscope provenance <- models_provenance()
    let pinned <- {for (e in provenance); e.name}
    var inscope full <- full_catalog()
    let rows <- {for (s in full); s.file}
    var vocabs = 0
    for (f in fixtures) {
        var inscope revs <- [for (part in split(f.url, "/")); part; where length(part) == 40 && is_lower_hex(part)]
        t |> success(f.url |> starts_with("https://") && length(revs) == 1, "{f.name} names its source at a commit: {f.url}")
        t |> success(f.bytes > 0l && length(f.sha256) == 64, "{f.name} pins bytes and sha256")
        t |> success(!key_exists(pinned, f.name) && !key_exists(rows, f.name), "{f.name} is no spec row and no provenance entry")
        if (f.name |> ends_with(".gguf")) {
            vocabs++
            t |> success(key_exists(names, "{f.name}.inp") && key_exists(names, "{f.name}.out"), "{f.name} carries its corpora")
        }
    }
    t |> equal(vocabs, 7, "the seven vocabularies test_tokenizer.das reads")
    for (rel in CARD_CORPUS) {
        t |> success(key_exists(names, rel), "the model bench's card pass reads {rel}: a fixture a box fetches")
    }
    t |> success(key_exists(names, "stories15M.bin") && key_exists(names, "tokenizer.bin"), "llama2.c's checkpoint and tokenizer")
    for (snap in fixed_array("Llama-3.2-1B-Instruct-8bit", "Qwen3.8-27B-4bit")) {
        var inscope held <- [for (f in fixtures); base_name(f.name); where dir_name(f.name) == "hf-tokenizers/{snap}"]
        sort(held)
        t |> equal(join(held, ","), "config.json,tokenizer.json,tokenizer_config.json", "{snap}'s snapshot tokenizer: the files it reads")
    }
}

[test(description = "fetch_models' verify walk reads every provenance entry and every test fixture once, so `-o <fixture>` checks a fixture at its pin, and the board's walk reads no fixture")]
def test_fetch_walk_holds_the_fixtures(t : T?) {
    var inscope walk <- walk_entries(false)
    let walked <- {for (e in walk); e.name}
    var inscope fixtures <- test_fixtures()
    var inscope provenance <- models_provenance()
    t |> equal(length(walk), length(provenance) + length(fixtures), "the provenance entries and the fixtures, each once")
    var inscope board <- walk_entries(true)
    let boarded <- {for (e in board); e.name}
    for (f in fixtures) {
        t |> success(key_exists(walked, f.name), "the verify walk reads the fixture {f.name}")
        t |> success(!key_exists(boarded, f.name), "the board's walk reads no fixture: {f.name}")
    }
}

[test(description = "`tts_catalog` holds exactly the spec rows carrying a TTS voice, at least five, each found by file through `tts_spec_of`, and an off-board TTS model has no cell")]
def test_tts_catalog_is_a_view(t : T?) {
    t |> run("the TTS board is exactly the model rows carrying a TTS cell") @(t : T?) {
        var inscope specs <- model_specs()
        var inscope cat <- tts_catalog()
        var n = 0
        for (s in specs) {
            if (!empty(s.tts.voice)) {
                n++
                t |> equal(tts_spec_of(s.file).voice, s.tts.voice, "{s.file} found by file")
            }
        }
        t |> equal(length(cat), n, "one catalog row a TTS cell")
        t |> success(n >= 5, "the board's five TTS models")
        t |> success(empty(tts_spec_of("pocket-tts-de-q8.gguf").file), "a served TTS model off the board has no cell")
    }
}

//! the TTS parity rail's reference files: published at TTS_HF_REFS_REVISION once it is set
let private TTS_REFERENCE_FILES = fixed_array("ru-stress-rubert-base.gguf", "ru-stress-rubert-base-f32.gguf",
    "pocket-tts-en.gguf", "pocket-tts-en-18m.gguf", "pocket-tts-en-7m.gguf", "pocket-tts-en-2m-f32.gguf")

[test(description = "`tts_ref_url` names a file at the TTS repository's given commit and nothing for an empty revision; each TTS reference file is one provenance entry pinning bytes, sha256 and its recipe - a Pocket file with its url at TTS_HF_REFS_REVISION, an f32 ru-stress file with none, since those are never published -, none of them in the served TTS set; tts_ctx_ru.gguf fetches as the published rubert q4 file")]
def test_tts_reference_rows(t : T?) {
    t |> equal(tts_ref_url("", "pocket-tts-en.gguf"), "", "an empty revision names no url: the row reads as converted on-box")
    t |> equal(tts_ref_url("abc123", "pocket-tts-en.gguf"),
        "https://huggingface.co/borisbat/dasllama-tts/resolve/abc123/pocket-tts-en.gguf", "a revision names the file at that commit")
    var inscope entries <- models_provenance()
    var inscope served <- serve_tts_set()
    for (name in TTS_REFERENCE_FILES) {
        let at = find_index_if(entries) $(e) => e.name == name
        t |> success(at >= 0, "{name} is a provenance entry")
        continue if (at < 0)
        let e = entries[at]
        t |> success(e.bytes > 0l && length(e.sha256) == 64 && !empty(e.recipe), "{name} pins bytes, sha256 and its recipe")
        let published = !(name |> starts_with("ru-stress-"))
        t |> equal(e.url, published ? tts_ref_url(TTS_HF_REFS_REVISION, name) : "",
            "{name}'s url is the file at TTS_HF_REFS_REVISION, or none for a file a box holds privately")
        let in_served = find_index_if(served) $(s) => s.entry.name == name
        t |> equal(in_served, -1, "{name} is no served TTS file")
    }
    let ctx = find_index_if(entries) $(e) => e.name == "tts_ctx_ru.gguf"
    let q4 = find_index_if(entries) $(e) => e.name == "ru-stress-rubert-base-q4.gguf"
    t |> success(ctx >= 0 && q4 >= 0, "tts_ctx_ru.gguf and the rubert q4 file are entries")
    if (ctx >= 0 && q4 >= 0) {
        t |> equal(entries[ctx].url, entries[q4].url, "tts_ctx_ru.gguf fetches the published rubert q4 file")
        t |> success(entries[ctx].bytes == entries[q4].bytes && entries[ctx].sha256 == entries[q4].sha256, "byte for byte")
    }
}

[test(description = "The runner's census reads the spec table as text (`spec_files_of`): its walked rows are exactly the table's rows carrying a parity fixture, and its hosted names exactly the `.bin` rows, companions (none whose url is a `.gz` the fetch does not unpack), fixtures and provenance entries the table's source spells, and the `.json` fixtures")]
def test_census_reads_the_spec_table(t : T?) {
    var inscope text <- spec_files_of(fread(SPEC_TABLE), "")
    var inscope specs <- model_specs()
    var inscope walked <- [for (s in specs); s.file; where !empty(s.parity.gen)]
    var inscope read <- clone_to_move(text.walked)
    sort(walked)
    sort(read)
    t |> equal(join(read, ","), join(walked, ","), "the walked rows")
    var hosted : table<string>
    for (s in specs) {
        if (s.file |> ends_with(".bin")) {
            hosted |> insert(s.file)
        }
        for (cp in s.companions) {
            if (cp.name |> ends_with(".bin") && !(cp.url |> ends_with(".gz"))) {
                hosted |> insert(cp.name)
            }
        }
    }
    var inscope fixtures <- test_fixtures()
    for (f in fixtures) {
        if (f.name |> ends_with(".bin") || f.name |> ends_with(".json")) {
            hosted |> insert(f.name)
        }
    }
    var inscope provenance <- models_provenance()
    for (e in provenance) {
        if (e.name |> ends_with(".bin") && !empty(e.url) && !(e.url |> ends_with(".gz"))) {
            hosted |> insert(e.name)   //! a provenance entry the table's source spells, as the ASR carriers' views do
        }
    }
    var inscope missed <- [for (n in keys(hosted)); n; where !key_exists(text.hosted, n) && find(fread(SPEC_TABLE), "\"{n}\"") >= 0]
    var inscope extra <- [for (n in keys(text.hosted)); n; where !key_exists(hosted, n)]
    t |> success(empty(missed), "every hosted file the table's source spells is read: {missed}")
    t |> success(empty(extra), "every file read is a hosted one: {extra}")
    t |> success(key_exists(text.hosted, "stories15M.bin") && key_exists(text.hosted, "tts_g2p.bin"), "the fixtures and the companions")
    t |> success(key_exists(text.hosted, "hf-tokenizers/Qwen3.8-27B-4bit/tokenizer.json"), "a snapshot tokenizer's file")
}
