options gen2
options stack = 524288
options _dasllama_internal = true
options persistent_heap   // a dastest root frees what it deletes only on this heap; the linear heap holds every carrier a cell deleted until the context ends
require dastest/testing_boost public
require dasllama/dasllama_exchange_schema
require dasllama/dasllama_gpu_knee   // the knees a runtime section lists
require dasllama/dasllama_kernel_sources   // card_line
require dasllama/dasllama_kqformat
require dasllama/dasllama_lever   // with_put_back
require ../performance/profile_common.das   // the REAL record writer — the anti-drift arm
require ../harness/tuner_phrases.das   // the provenance phrase leaf test_writer_phrases pins
require dasllama/dasllama_version
require daslib/json_boost   // the %json~ fixtures + write_json
require daslib/fio

// The exchange validator's net: the ENTIRE in-tree corpus must pass shape-level validation
// (schema drift between the writers and the validator fails here first), the live writer's
// stamped output must pass submission-grade, and hostile documents must be rejected.

let RECORDS_DIR = "modules/dasLLAMA/performance/records"
let TMP = "{RECORDS_DIR}/_test_exchange.json"   // _ prefix: excluded from the site merge

def private read_text(path : string) : string {
    var text = ""
    fopen(path, "rb") $(f) {
        if (f != null) {
            text = fread(f)
        }
    }
    return text
}

def private report(t : T?; tag : string; ok : bool; errors : array<string>) {
    t |> success(ok, tag)
    if (!ok) {
        for (e in errors) {
            t |> failure("{tag}: {e}")
        }
    }
}

[test(description = "Every in-tree bench record store under performance/records, at least five of them, passes the exchange validator's shape-level validation")]
def test_corpus_records(t : T?) {
    t |> run("every in-tree record store passes shape validation") @(t : T?) {
        var stores <- list_record_stores(RECORDS_DIR)
        t |> success(length(stores) >= 5, "the corpus is present")
        for (p in stores) {
            var inscope errors : array<string>
            let ok = validate_record_store(read_text(p), errors)
            report(t, base_name(p), ok, errors)
            delete errors
        }
        delete stores
    }
}

[test(description = "Every current-format tune sidecar in records parses with kernels and a box identity and is named by the sha12 of its own bytes, with at least four current sidecars outnumbering the legacy ones")]
def test_corpus_sidecars(t : T?) {
    t |> run("every in-tree sidecar archive hashes to its own address and indexes") @(t : T?) {
        // parse_sidecar_info is the format discriminator: pre-box / four-field-box sidecars are
        // frozen history the exchange can never serve, so only indexable files carry the claim
        var current = 0
        var legacy = 0
        dir(RECORDS_DIR) $(name) {
            if (find(name, ".tune.") >= 0 && ends_with(name, ".json")) {
                let text = read_text("{RECORDS_DIR}/{name}")
                var info : SidecarInfo
                if (!parse_sidecar_info(text, info)) {
                    legacy++
                } else {
                    current++
                    t |> success(info.kernel_count > 0, "{name} has kernels")
                    t |> success(!empty(info.identity.platform) && !empty(info.identity.cpu), "{name} box identity parses")
                    // a records/ sidecar is a frozen mint, content-addressed by its own bytes:
                    // a name whose sha12 no longer re-derives from the file is a hand-edited
                    // archive. Validator grades bind the WRITER (test_writer_round_trip,
                    // test_writer_phrases) and submissions — never history: an archive minted
                    // by an older writer stays exactly as minted.
                    let sha = sidecar_generation_sha("{RECORDS_DIR}/{name}")
                    t |> success(ends_with(name, "{slice(sha, 0, 12)}.json"), "{name} hashes to its own address")
                }
            }
        }
        t |> success(current >= 4, "the current-format sidecar corpus is present ({current})")
        t |> success(current > legacy, "current format dominates ({current} current, {legacy} legacy)")
    }
}

// a fully stamped das run, as lcpp_bench emits since the release counter landed
def private make_das_run() : BenchRun {
    var r = BenchRun(engine = "das", backend = "cpu", flavor = "tuned", box = "testbox",
        threads = 8, date = "2026-08-10", cmd = "daslang -jit bench.das", env = "DASLLAMA_BOX=test",
        sha = "abc123def", version = "0.6.4", dasllama_version = DASLLAMA_RELEASE,
        tune = "k4q8_tile_gen=mr8 (manifest)", tune_sha = "cafe0123beef", exec_fmt = "q8 blob")
    r.hardware.cpu = "Test CPU 9000"
    r.tests |> insert("pp512", BenchTest(tok_s = 100.0lf, stddev = 1.0lf))
    r.tests |> insert("tg128", BenchTest(tok_s = 50.0lf, stddev = 0.5lf))
    return <- r
}

def private make_ref_run() : BenchRun {
    var r = BenchRun(engine = "llama.cpp", backend = "cpu", flavor = "clean-cpu", box = "testbox",
        threads = 8, date = "2026-08-10", cmd = "llama-bench -m m.gguf", sha = "ebd048fc5")
    r.hardware.cpu = "Test CPU 9000"
    r.tests |> insert("pp512", BenchTest(tok_s = 80.0lf, stddev = 1.0lf))
    return <- r
}

def private write_store(var runs : array<BenchRun>) : string {
    var models : array<BenchModel>
    models |> emplace(BenchModel(gguf = "test-model-Q8_0.gguf", runs <- runs))
    write_bench_records(TMP, models)
    delete models
    return read_text(TMP)
}

[test(description = "The real bench record writer's stamped output passes shape and submission validation, while a store claiming official, an unstamped das run, or reference runs only is refused at submission grade")]
def test_writer_round_trip(t : T?) {
    t |> run("the live writer's stamped output is submission-grade") @(t : T?) {
        var runs <- [ <- make_das_run(), <- make_ref_run()]
        let text = write_store(runs)
        var errors : array<string>
        report(t, "shape", validate_record_store(text, errors), errors)
        delete errors
        var serrors : array<string>
        report(t, "submission", validate_record_submission(text, serrors), serrors)
        delete serrors
        remove(TMP)
    }
    t |> run("a submission claiming official is rejected") @(t : T?) {
        var r <- make_das_run()
        r.source = "official"
        var runs : array<BenchRun>
        runs |> emplace(r)
        let text = write_store(runs)
        var errors : array<string>
        t |> success(validate_record_store(text, errors), "shape still fine")
        delete errors
        var serrors : array<string>
        t |> success(!validate_record_submission(text, serrors), "submission refused")
        delete serrors
        remove(TMP)
    }
    t |> run("an unstamped das run is rejected at submission grade") @(t : T?) {
        var r <- make_das_run()
        r.dasllama_version = 0
        r.tune_sha = ""
        var runs : array<BenchRun>
        runs |> emplace(r)
        let text = write_store(runs)
        var serrors : array<string>
        t |> success(!validate_record_submission(text, serrors), "submission refused")
        delete serrors
        remove(TMP)
    }
    t |> run("a reference-only store is rejected at submission grade") @(t : T?) {
        var runs : array<BenchRun>
        runs |> emplace(make_ref_run())
        let text = write_store(runs)
        var serrors : array<string>
        t |> success(!validate_record_submission(text, serrors), "no das run - refused")
        delete serrors
        remove(TMP)
    }
}

[test(description = "The record validator refuses garbage, wrong-shape roots and non-object models, and through the real writer refuses zero threads, a malformed date, a rateless or negative test row, and over-long parity or noise stamps")]
def test_hostile_records(t : T?) {
    t |> run("malformed documents are rejected with named paths") @(t : T?) {
        var errors : array<string>
        t |> success(!validate_record_store("not json at all", errors), "garbage text")
        errors |> clear()
        t |> success(!validate_record_store("\{}", errors), "root object instead of array")
        errors |> clear()
        t |> success(!validate_record_store("[1, 2]", errors), "models are not objects")
        errors |> clear()
        t |> success(validate_record_store("[]", errors), "an empty store is shape-valid")
        t |> success(!validate_record_submission("[]", errors), "but not submission-grade")
        delete errors
    }
    t |> run("bad field values are rejected through the real writer") @(t : T?) {
        // each case rides the genuine writer so the validator sees real serializer output
        var r1 <- make_das_run()
        r1.threads = 0
        var runs1 : array<BenchRun>
        runs1 |> emplace(r1)
        var e1 : array<string>
        t |> success(!validate_record_store(write_store(runs1), e1), "threads 0")
        delete e1
        var r2 <- make_das_run()
        r2.date = "2026-8-1"
        var runs2 : array<BenchRun>
        runs2 |> emplace(r2)
        var e2 : array<string>
        t |> success(!validate_record_store(write_store(runs2), e2), "malformed date")
        delete e2
        var r3 <- make_das_run()
        r3.tests |> insert("weird", BenchTest(stddev = 1.0lf))
        var runs3 : array<BenchRun>
        runs3 |> emplace(r3)
        var e3 : array<string>
        t |> success(!validate_record_store(write_store(runs3), e3), "test row with neither tok_s nor ms")
        delete e3
        var r4 <- make_das_run()
        r4.tests |> insert("pp512", BenchTest(tok_s = -5.0lf))
        var runs4 : array<BenchRun>
        runs4 |> emplace(r4)
        var e4 : array<string>
        t |> success(!validate_record_store(write_store(runs4), e4), "negative tok/s")
        delete e4
        // the two verdict stamps are bounded strings: an over-long value is a hostile record,
        // and the writer's own "ok" round-trips clean
        var r5 <- make_das_run()
        r5.parity = "ok"
        r5.noise = "ok"
        var runs5 : array<BenchRun>
        runs5 |> emplace(r5)
        var e5 : array<string>
        t |> success(validate_record_store(write_store(runs5), e5), "parity/noise 'ok' pass")
        delete e5
        var r6 <- make_das_run()
        r6.parity = repeat("x", 65)
        var runs6 : array<BenchRun>
        runs6 |> emplace(r6)
        var e6 : array<string>
        t |> success(!validate_record_store(write_store(runs6), e6), "over-long parity stamp")
        delete e6
        var r7 <- make_das_run()
        r7.noise = repeat("x", 65)
        var runs7 : array<BenchRun>
        runs7 |> emplace(r7)
        var e7 : array<string>
        t |> success(!validate_record_store(write_store(runs7), e7), "over-long noise stamp")
        delete e7
        remove(TMP)
    }
}

[test(description = "The record validator accepts an exec tier word on a run and rejects one past 64 characters")]
def test_exec_tier_bound(t : T?) {
    t |> run("the exec tier is a bounded string") @(t : T?) {
        var r1 <- make_das_run()
        r1.exec_tier = "jit"
        var runs1 : array<BenchRun>
        runs1 |> emplace(r1)
        var e1 : array<string>
        t |> success(validate_record_store(write_store(runs1), e1), "a tier word passes (the control)")
        delete e1
        var r2 <- make_das_run()
        r2.exec_tier = repeat("x", 65)
        var runs2 : array<BenchRun>
        runs2 |> emplace(r2)
        var e2 : array<string>
        t |> success(!validate_record_store(write_store(runs2), e2), "an over-long tier word is refused")
        delete e2
        remove(TMP)
    }
}

[test(description = "The record validator accepts a held reason string and rejects a numeric held and one past 1024 characters, naming the .held path in both errors")]
def test_held_bound(t : T?) {
    t |> run("the held annotation is a bounded string") @(t : T?) {
        var r1 <- make_das_run()
        r1.held = "the row's test is broken"
        var runs1 : array<BenchRun>
        runs1 |> emplace(r1)
        var e1 : array<string>
        t |> success(validate_record_store(write_store(runs1), e1), "a reason string passes (the control)")
        delete e1
        var r2 <- make_das_run()
        r2.held = "HELD_PLACEHOLDER"
        var runs2 : array<BenchRun>
        runs2 |> emplace(r2)
        let numeric = replace(write_store(runs2), "\"HELD_PLACEHOLDER\"", "7")
        t |> success(find(numeric, "HELD_PLACEHOLDER") < 0, "the fixture's held value is the number 7")
        var e2 : array<string>
        t |> success(!validate_record_store(numeric, e2), "a numeric held is a hostile record")
        t |> success(has_error_at(e2, ".held"), "... named at its path: {join(e2, "; ")}")
        delete e2
        var r3 <- make_das_run()
        r3.held = repeat("x", 1025)
        var runs3 : array<BenchRun>
        runs3 |> emplace(r3)
        var e3 : array<string>
        t |> success(!validate_record_store(write_store(runs3), e3), "an over-long held is a hostile record")
        t |> success(has_error_at(e3, ".held"), "... named at its path: {join(e3, "; ")}")
        delete e3
        remove(TMP)
    }
}

def private has_error_at(errors : array<string>; key : string) : bool {
    for (e in errors) {
        return true if (find(e, key) >= 0)
    }
    return false
}

[test(description = "The record validator accepts a seventeen-family amx tune stamp and rejects a tune stamp past its own 8192-character bound")]
def test_tune_stamp_bound(t : T?) {
    t |> run("the tune stamp names a perm a tile family, under a bound of its own") @(t : T?) {
        var r1 <- make_das_run()
        r1.tune = repeat("iq3xxsq8_tile_gen=dot_amx_bf16_width512_mr16_kstep1_nrsplit2 (manifest); ", 17)
        let stamp_len = length(r1.tune)
        var runs1 : array<BenchRun>
        runs1 |> emplace(r1)
        var e1 : array<string>
        t |> success(validate_record_store(write_store(runs1), e1), "a seventeen-family amx tune stamp ({stamp_len} characters) passes")
        delete e1
        var r2 <- make_das_run()
        r2.tune = repeat("x", 8193)
        var runs2 : array<BenchRun>
        runs2 |> emplace(r2)
        var e2 : array<string>
        t |> success(!validate_record_store(write_store(runs2), e2), "a tune stamp past the bound is a hostile record")
        delete e2
        remove(TMP)
    }
}

[test(description = "A sidecar whose runtime section names the card its Vulkan picks were raced on and lists every format's knee, or a few hundred Metal kernels, passes submission; one that names the card in its own words, or so many winners of one family, is refused")]
def test_raced_card_sidecar(t : T?) {
    let card = card_line(["NVIDIA GeForce RTX 5060 Ti (R)", "driver 610.47", "0x1f"])
    t |> equal(card, "nvidia_geforce_rtx_5060_ti__r_,driver_610.47,0x1f")
    let picks = vk_box_picks()
    var own <- take_vk_splits()
    with_put_back(${ put_vk_splits(own); put_vk_box_picks(picks); }) {
        set_vk_card(card)
        for (i in range(KQ_FMT_COUNT)) {
            set_vk_split_k_tgs(kq_fmt_of_slot(i), 1024l)
        }
        let knees = vk_knee_list()
        let crowns = join([for (i in range(300)); "-step_tile_{i}"], ",")
        for (on, winner, passes in [knees.on, "NVIDIA GeForce RTX 5060 Ti", knees.on], ["vec8", "vec8", crowns], [true, false, false]) {
            var doc = JV((kernels = JV((dot = winner)), runtime = JV((vk_raced_on = on, vk_split_on = on, vk_split_own = knees.list, metal_tensor = crowns)),
                provenance = JV((box = "a|b|c|d|e", engine_sha = "x", dasllama_version = "3"))))
            var inscope errors : array<string>
            let passed = validate_sidecar_submission(write_json(doc), errors)
            t |> equal(passed, passes, "{length(winner)} characters of winners on '{on}': {join(errors, "; ")}")
            delete_json(doc)
        }
    }
}

[test(description = "A sidecar that holds the few rows of two hundred models passes submission")]
def test_few_rows_sidecar(t : T?) {
    var own <- take_vk_splits()
    with_put_back(${ put_vk_splits(own); }) {
        for (i in range64(200l)) {
            set_vk_few_rows("{hash(i)}", i % 33l)
        }
        var doc = JV((kernels = JV((dot = "vec8")), runtime = JV((vk_few_rows = vk_few_rows_list())),
            provenance = JV((box = "a|b|c|d|e", engine_sha = "x", dasllama_version = "3"))))
        var inscope errors : array<string>
        let passed = validate_sidecar_submission(write_json(doc), errors)
        t |> success(passed, "{length(vk_few_rows_list())} characters: {join(errors, "; ")}")
        delete_json(doc)
    }
}

[test(description = "A minimal versioned sidecar passes both grades and parses its info, while injection-shaped names, non-string winners, nested knobs, bad boxes, unknown sections, markup, and bad race demotion fields are rejected")]
def test_hostile_sidecars(t : T?) {   // nolint:STYLE038 - flat one-shape-per-arm rejection list; no arm stands alone
    t |> run("a minimal versioned sidecar passes both grades") @(t : T?) {
        var good = %json~
        {
            "kernels" : { "dot" : "vec8_u8", "softmax" : "vec8_u2" },
            "runtime" : { "jobque_spin_us" : 30000 },
            "provenance" : {
                "box" : "darwin|arm64|MacBookPro18,2|25F84|Apple M1 Max",
                "engine_sha" : "8a538d795",
                "written" : "2026-08-10T00:00:00Z",
                "noise" : "ok",
                "dasllama_version" : "3"
            }
        }
        %%
        let text = write_json(good)
        var errors : array<string>
        report(t, "shape", validate_sidecar(text, errors), errors)
        delete errors
        var serrors : array<string>
        report(t, "submission", validate_sidecar_submission(text, serrors), serrors)
        delete serrors
        var info : SidecarInfo
        t |> success(parse_sidecar_info(text, info), "info parses")
        t |> equal(info.dasllama_version, 3)
        t |> equal(info.identity.cpu, "Apple M1 Max")
        t |> equal(info.kernel_count, 2)
        t |> equal(info.noise, "ok")
    }
    t |> run("hostile sidecar shapes are rejected") @(t : T?) {
        var errors : array<string>
        t |> success(!validate_sidecar("\{}", errors), "empty object")
        errors |> clear()
        var inj = %json~
        {
            "kernels" : { "dot; DROP TABLE users" : "vec8" },
            "provenance" : { "box" : "a|b|c|d|e", "engine_sha" : "x" }
        }
        %%
        t |> success(!validate_sidecar(write_json(inj), errors), "injection-shaped kernel name")
        errors |> clear()
        var numwin = %json~
        {
            "kernels" : { "dot" : 42 },
            "provenance" : { "box" : "a|b|c|d|e", "engine_sha" : "x" }
        }
        %%
        t |> success(!validate_sidecar(write_json(numwin), errors), "non-string winner")
        errors |> clear()
        var nested = %json~
        {
            "kernels" : { "dot" : "vec8" },
            "runtime" : { "knob" : { "deep" : 1 } },
            "provenance" : { "box" : "a|b|c|d|e", "engine_sha" : "x" }
        }
        %%
        t |> success(!validate_sidecar(write_json(nested), errors), "nested runtime knob")
        errors |> clear()
        var badbox = %json~
        {
            "kernels" : { "dot" : "vec8" },
            "provenance" : { "box" : "darwin|arm64|nocpu", "engine_sha" : "x" }
        }
        %%
        t |> success(!validate_sidecar(write_json(badbox), errors), "box string with three fields")
        errors |> clear()
        // an unknown top-level section would bypass the privacy strip (it only walks provenance)
        var extra = %json~
        {
            "kernels" : { "dot" : "vec8" },
            "provenance" : { "box" : "a|b|c|d|e", "engine_sha" : "x" },
            "notes" : { "binary" : "/Users/victim/bin/daslang" }
        }
        %%
        t |> success(!validate_sidecar(write_json(extra), errors), "unknown top-level section")
        errors |> clear()
        // a provenance value carrying markup: the charset is the injection guard for the page
        var xss = %json~
        {
            "kernels" : { "dot" : "vec8" },
            "provenance" : { "box" : "linux|x86_64|<img src=x onerror=alert(1)>|b|cpu", "engine_sha" : "x" }
        }
        %%
        t |> success(!validate_sidecar(write_json(xss), errors), "markup in a provenance value")
        errors |> clear()
        var badsha = %json~
        {
            "kernels" : { "dot" : "vec8" },
            "provenance" : { "box" : "a|b|c|d|e", "engine_sha" : "<svg onload=alert(1)>" }
        }
        %%
        t |> success(!validate_sidecar(write_json(badsha), errors), "non-identifier engine_sha")
        errors |> clear()
        // the race row's demotion fields: an identifier and a number, or the row is refused
        var good_race = %json~
        {
            "kernels" : { "dot" : "vec8_u2" },
            "provenance" : { "box" : "a|b|c|d|e", "engine_sha" : "x" },
            "race" : { "dot" : { "winner" : "vec8_u2", "fallback" : "vec8_u2", "margin_pct" : 0.0, "demoted" : "vec16", "rows" : { "vec16" : { "med_us" : 100 } } } }
        }
        %%
        t |> success(validate_sidecar(write_json(good_race), errors), "a demoted race row validates: {join(errors, "; ")}")
        errors |> clear()
        var bad_demoted = %json~
        {
            "kernels" : { "dot" : "vec8_u2" },
            "provenance" : { "box" : "a|b|c|d|e", "engine_sha" : "x" },
            "race" : { "dot" : { "winner" : "vec8_u2", "demoted" : "<b>x</b>", "rows" : { "vec16" : { "med_us" : 100 } } } }
        }
        %%
        t |> success(!validate_sidecar(write_json(bad_demoted), errors), "non-identifier demoted")
        errors |> clear()
        var bad_margin = %json~
        {
            "kernels" : { "dot" : "vec8_u2" },
            "provenance" : { "box" : "a|b|c|d|e", "engine_sha" : "x" },
            "race" : { "dot" : { "winner" : "vec8_u2", "margin_pct" : "lots", "rows" : { "vec16" : { "med_us" : 100 } } } }
        }
        %%
        t |> success(!validate_sidecar(write_json(bad_margin), errors), "non-numeric margin_pct")
        delete errors
    }
}

[test(description = "`redact_record_paths` strips usernames and leading directories from cmd, env and file paths while keeping flags, env keys and basenames, is idempotent, and returns empty on unparseable input")]
def test_record_redaction(t : T?) {
    t |> run("cmd/env/file paths lose their leading directories") @(t : T?) {
        var store = %json~
        [ {
            "gguf" : "x-Q8_0.gguf",
            "runs" : [ {
                "engine" : "das", "backend" : "cpu", "flavor" : "tuned", "box" : "b",
                "cmd" : "/home/boris/llama.cpp/build/bin/llama-bench -m /home/boris/models/x.gguf -t 8",
                "env" : "DAS_TUNE_MANIFEST=/home/boris/x.tune.json DAS_JOBQUE_THREADS=16",
                "date" : "2026-08-11", "threads" : 8,
                "hardware" : { "cpu" : "Test" }, "tests" : { "pp512" : { "tok_s" : 1.0 } },
                "files" : [ { "role" : "weights", "name" : "/home/boris/models/x.gguf" } ]
            } ]
        } ]
        %%
        let red = redact_record_paths(write_json(store))
        t |> success(find(red, "boris") < 0, "no username anywhere")
        t |> success(find(red, "/home/") < 0, "no home path")
        t |> success(find(red, "llama-bench -m x.gguf -t 8") >= 0, "cmd keeps flags + model basename")
        t |> success(find(red, "DAS_TUNE_MANIFEST=x.tune.json") >= 0, "env keeps the key, redacts the value")
        t |> success(find(red, "models") < 0, "the file name lost its directory")
        t |> success(find(red, "x.gguf") >= 0, "the file basename survives")
        // idempotent: redacting the redacted store is a no-op
        t |> equal(redact_record_paths(red), red, "idempotent")
        t |> equal(redact_record_paths("not json"), "", "unparseable returns empty")
    }
}

[test(description = "`parse_box_string` reads platform, model id and cpu from a five-field box, allows blank model id and os build, and refuses four fields, an empty cpu and an empty string")]
def test_box_parse(t : T?) {
    t |> run("box identity parsing") @(t : T?) {
        var b : BoxIdentity
        t |> success(parse_box_string("darwin|arm64|MacBookPro18,2|25F84|Apple M1 Max", b))
        t |> equal(b.platform, "darwin")
        t |> equal(b.model_id, "MacBookPro18,2")
        t |> equal(b.cpu, "Apple M1 Max")
        t |> success(parse_box_string("linux|x86_64|||AMD Ryzen 7 3700X", b), "blank model_id/os_build allowed")
        t |> success(!parse_box_string("darwin|arm64|m|b", b), "four fields refused")
        t |> success(!parse_box_string("darwin|arm64|m|b|", b), "empty cpu refused")
        t |> success(!parse_box_string("", b), "empty refused")
    }
}

// The writer seam: every phrase a tuner writes into sidecar provenance reaches the exchange
// verbatim, so the phrase leaf (harness/tuner_phrases.das) is pinned against the validator's
// render charset HERE — an archive carrying a pre-fix phrase is frozen history, but a writer
// emitting one is a regression this test reds on.
[test(description = "The tuner's `settle_note` provenance phrase passes sidecar submission validation, while the pre-fix arrow-and-percent spelling is refused with an error naming noise_probes")]
def test_writer_phrases(t : T?) {
    t |> run("tuner provenance phrases clear the render charset") @(t : T?) {
        var doc = %json~
        {
            "kernels" : { "dot" : "vec8_u8" },
            "runtime" : { "jobque_spin_us" : 30000 },
            "provenance" : {
                "box" : "darwin|arm64|MacBookPro18,2|25F84|Apple M1 Max",
                "engine_sha" : "8a538d795",
                "written" : "2026-08-10T00:00:00Z",
                "noise" : "ok",
                "noise_probes" : "PHRASE",
                "dasllama_version" : "4"
            }
        }
        %%
        let base = write_json(doc)
        var errors : array<string>
        let ok = replace(base, "PHRASE", settle_note("mid1", 3.09lf, 1.12lf))
        report(t, "settle note is render-safe", validate_sidecar_submission(ok, errors), errors)
        delete errors
        var berrors : array<string>
        let bad = replace(base, "PHRASE", "mid1 cv 3.09% -> settled 1.12%")
        t |> success(!validate_sidecar_submission(bad, berrors), "the pre-fix arrow spelling is refused")
        t |> success(find(join(berrors, ";"), "noise_probes") >= 0, "the refusal names the field")
        delete berrors
    }
}

[test(description = "A textual pin: `dasllama_tune_scope.das` versions the tune scope off DASLLAMA_RELEASE under the wire key dasllama_version, so archived sidecars do not all read version-stale")]
def test_tune_scope_wire_key(t : T?) {
    t |> run("the tune scope pins staleness under the schema-stable wire key") @(t : T?) {
        // the rename's load-bearing compensator: without version_key= the scope's staleness
        // pin silently becomes "dasllama_release" - a key no sidecar in records/ carries, so
        // every box re-tunes; daslib/tune exposes no runtime reader, so the pin is textual
        let src = fread("modules/dasLLAMA/dasllama/dasllama_tune_scope.das")
        t |> success(find(src, "version_of = \"dasllama_version/DASLLAMA_RELEASE\"") >= 0,
                     "the scope versions off DASLLAMA_RELEASE")
        t |> success(find(src, "version_key = \"dasllama_version\"") >= 0,
                     "the wire key stays 'dasllama_version' (drop this and every sidecar reads version-stale)")
    }
}
