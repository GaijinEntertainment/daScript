options gen2
options persistent_heap
options _dasllama_internal = true   // tts_pack_names: the engine's answer the route test hands

// The curated catalog + download rail, model-free: table invariants (pinned URLs, unique
// ids, one default), the models-dir precedence, local-presence detection, and the
// download-start refusals that need no network.

require dastest/testing_boost public
require model_catalog
require daslib/fio
require daslib/json_boost
require strings
require main                                            // the program root: ModelEntry, apply_model_override, boot_default_index (sibling by bare name)
require dasllama/dasllama_tts   // tts_pack_names: the engine's answer for the /catalog route
require serving_knobs   // tts_missing_file: the boot's speech file check
require _server_rig   // models_dir / model_missing: the server suites' model roots and gate

[test(description = "a catalog row's served companion resolves under the models root for a model path with forward slashes, with backslashes, and with a backslash before the file alone; a file of no row resolves to none")]
def test_catalog_head_path(t : T?) {
    t |> run("the Flash-Next coder's split head resolves whatever separators the model path carries") @(t : T?) {
        let folder = "Qwen3.8-Flash-Next-GSQ-RCO-Coder-Uncen-IQ1_M-GGUF"
        let file = "Qwen3.8-Flash-Next-GSQ-RCO-Coder-Uncen-IQ1_M-00001-of-00002.gguf"
        let want = "D:/models/Qwen3.8-Flash-Next-GGUF/MTP/mtp-Qwen3.8-Flash-Next-shared-Q8_0.gguf"
        t |> equal(to_generic_path(catalog_head_path("D:/models/{folder}/{file}")), want, "forward slashes")
        t |> equal(to_generic_path(catalog_head_path("D:\\models\\{folder}\\{file}")), want, "backslashes")
        t |> equal(to_generic_path(catalog_head_path("D:/models/{folder}\\{file}")), want, "a backslash before the file alone: the path a Windows join makes")
        t |> equal(catalog_head_path("D:/models/no-such-model.gguf"), "", "a file of no row")
        t |> equal(catalog_head_path("D:/models/elsewhere/{file}"), "", "the row's file outside the row's folder")
    }
}

[test(description = "every assistant drafter resolves pinned and the gemma-4 26B card carries the upstream head")]
def test_catalog_drafters(t : T?) {
    t |> run("every assistant drafter resolves pinned, and the gemma-4 26B card carries the upstream head") @(t : T?) {
        var found = false
        for (e in model_catalog()) {
            continue if (empty(e.drafter.file))
            t |> equal(length(e.drafter.sha256), 64, "{e.name}: drafter sha256 must be 64 hex chars")
            t |> success(e.drafter.bytes > 0l, "{e.name}: drafter canonical size missing")
            t |> success(e.drafter.url |> starts_with("https://"), "{e.name}: drafter url must be https")
            t |> success(find(e.drafter.url, "/resolve/main/") < 0, "{e.name}: drafter url is not commit-pinned")
            if (e.name == "gemma-4-26b-a4b") {
                found = true
                t |> equal(e.drafter.file, "mtp-gemma-4-26B-A4B-it-Q8_0.gguf", "the 26B card's drafter is the upstream Q8_0 head")
            }
        }
        t |> success(found, "the gemma-4 26B card carries its assistant drafter")
    }
}

//! every file the published text-to-speech set carries - the catalog test holds the set to this list
let private TTS_SET_FILES <- ["kitten-nano.gguf", "kitten-mini.gguf", "kokoro-82m.gguf", "kokoro-ru.gguf", "tts_g2p.bin", "tts_g2p_en_us.bin", "tts_postag.bin", "tts_g2p_ru.bin",
                              "kitten-nano-q8.gguf", "kitten-nano-kq.gguf", "kitten-mini-q8.gguf", "kitten-mini-kq.gguf", "kokoro-82m-q8.gguf", "kokoro-82m-kq.gguf", "kokoro-ru-q8.gguf", "kokoro-ru-kq.gguf",
                              "pocket-tts-de-kq.gguf", "pocket-tts-es-kq.gguf", "pocket-tts-it-kq.gguf", "pocket-tts-pt-kq.gguf", "pocket-tts-fr-kq.gguf",
                              "pocket-tts-en-q8.gguf", "pocket-tts-de-q8.gguf", "pocket-tts-es-q8.gguf", "pocket-tts-it-q8.gguf", "pocket-tts-pt-q8.gguf", "pocket-tts-fr-q8.gguf", "pocket-tts-en-kq.gguf", "pocket-tts-en-stuart-kq.gguf",
                              "pocket-tts-en-18m-q8.gguf", "pocket-tts-en-18m-kq.gguf", "pocket-tts-en-18m-stuart-kq.gguf", "pocket-tts-en-7m-q8.gguf", "pocket-tts-en-2m.gguf",
                              "pocket-tts-en-18m-refl-q8.gguf", "pocket-tts-en-7m-refl-q8.gguf", "pocket-tts-en-2m-refl.gguf"]

[test(description = "catalog entries are pinned, unique, carry towers and exactly one is the default, and the text-to-speech set is pinned like any carrier")]
def test_catalog_table(t : T?) {
    t |> run("entries are pinned, unique, and exactly one is the default") @(t : T?) {
        var names, files : table<string>
        var defaults = 0
        var count = 0
        for (e in model_catalog()) {
            count++
            t |> success(!key_exists(names, e.name), "duplicate name {e.name}")
            names |> insert(e.name)
            t |> success(!key_exists(files, e.file), "duplicate file {e.file}")
            files |> insert(e.file)
            t |> equal(length(e.sha256), 64, "{e.name}: sha256 must be 64 hex chars")
            t |> success(e.bytes > 0l, "{e.name}: canonical size missing")
            t |> success(e.url |> starts_with("https://"), "{e.name}: url must be https")
            // commit-pinned: /resolve/<40-hex>/, never /resolve/main/ (a re-upload under the
            // same name would silently change the bytes the sha then rejects)
            t |> success(find(e.url, "/resolve/main/") < 0, "{e.name}: url is not commit-pinned")
            t |> success(e.ctx > 0, "{e.name}: ctx missing")
            if (e.is_default) {
                defaults++
            }
        }
        t |> equal(defaults, 1, "exactly one recommended default")
        t |> success(count >= 5, "curated list shrank: {count} entries, expected at least 5")
        // presence pins: a floor alone would let a whole card vanish green
        for (want in ["gemma-4-e2b", "qwen3.8-27b", "qwen3-vl-4b", "qwen2.5-omni-3b"]) {
            var found = false
            for (e in model_catalog()) {
                found ||= e.name == want
            }
            t |> success(found, "curated card '{want}' is on the roster")
        }
    }
    t |> run("every vision tower resolves pinned, and the default model carries one") @(t : T?) {
        var towers = 0
        for (e in model_catalog()) {
            if (e.is_default) {
                t |> success(!empty(e.vision.file), "the getting-started default must carry a vision tower")
            }
            continue if (empty(e.vision.file))
            towers++
            t |> equal(length(e.vision.sha256), 64, "{e.name}: tower sha256 must be 64 hex chars")
            t |> success(e.vision.bytes > 0l, "{e.name}: tower canonical size missing")
            t |> success(e.vision.url |> starts_with("https://"), "{e.name}: tower url must be https")
            t |> success(find(e.vision.url, "/resolve/main/") < 0, "{e.name}: tower url is not commit-pinned")
        }
        t |> success(towers >= 2, "vision towers shrank: {towers}, expected at least 2")
    }
    t |> run("the ASR tower (parakeet v3) is pinned like any carrier") @(t : T?) {
        let tower <- serve_asr_tower()
        t |> success(!empty(tower.name), "asr tower has a file name")
        t |> equal(length(tower.sha256), 64, "asr tower sha256 must be 64 hex chars")
        t |> success(tower.bytes > 0l, "asr tower canonical size missing")
        t |> success(tower.url |> starts_with("https://"), "asr tower url must be https")
        t |> success(find(tower.url, "/resolve/main/") < 0, "asr tower url is not commit-pinned")
    }
    t |> run("the text-to-speech set is pinned like any carrier: thirty-three models, four packs") @(t : T?) {
        var inscope set <- serve_tts_set()
        var packs = 0
        var names : table<string>
        for (item in set) {
            t |> success(!key_exists(names, item.entry.name), "duplicate tts file {item.entry.name}")
            names |> insert(item.entry.name)
            t |> equal(length(item.entry.sha256), 64, "{item.entry.name}: sha256 must be 64 hex chars")
            t |> success(item.entry.bytes > 0l, "{item.entry.name}: canonical size missing")
            t |> success(item.entry.url |> starts_with("https://"), "{item.entry.name}: url must be https")
            t |> success(find(item.entry.url, "/resolve/main/") < 0, "{item.entry.name}: url is not commit-pinned")
            if (item.pack) {
                packs++
            }
        }
        t |> equal(length(set), 37, "the set is thirty-three models (three phoneme families and the Russian fine-tune, each again as the file that stores its Q8_0 lane and its recipe lane; six Pocket languages, the small form of each, the one-voice small form of the 100M English model, the eight 2026-10 small English files) and four packs")
        t |> equal(packs, 4, "four front-end packs: the full phoneme pack, its American-only twin, the tagger, the Russian stress pack")
        for (want in TTS_SET_FILES) {
            t |> success(key_exists(names, want), "the set carries {want}")
        }
    }
}

[test(description = "the models dir resolves env over config over the home default and the wrapper yields a usable absolute path")]
def test_models_dir_resolution(t : T?) {
    t |> run("the pure core: env > config > home default, separators stripped, roots kept") @(t : T?) {
        t |> equal(catalog_models_dir_from("D:/somewhere/models/", "", "H:/u"), "D:/somewhere/models")
        t |> equal(catalog_models_dir_from("D:\\somewhere\\models\\", "", "H:/u"), "D:\\somewhere\\models")
        t |> equal(catalog_models_dir_from("D:/cfg-models", "E:/env-models/", "H:/u"), "E:/env-models")
        t |> equal(catalog_models_dir_from("", "", "H:/u/.dasllama"), path_join("H:/u/.dasllama", "models"))
        // bare roots must keep their separator - stripping "/" or "C:\\" retargets the cwd/drive
        t |> equal(catalog_models_dir_from("", "/", "H:/u"), "/")
        t |> equal(catalog_models_dir_from("", "C:\\", "H:/u"), "C:\\")
    }
    t |> run("the wrapper resolves through the env rail to a usable absolute default") @(t : T?) {
        let dflt = catalog_models_dir("")
        t |> success(!empty(dflt), "wrapper resolves a dir")
        if (empty(catalog_env_override())) {
            t |> success(find(dflt, ".dasllama") >= 0, "default lands under ~/.dasllama, got {dflt}")
        }
    }
}

[test(description = "an absent file reads not present and a planted one reads present at its path")]
def test_local_presence(t : T?) {
    t |> run("an absent file is not present; a planted one is, at its path") @(t : T?) {
        let dir = path_join(test_temp_dir(), "presence")
        mkdir_rec(dir)
        let probe = CatalogEntry(name = "probe", file = "probe.gguf")
        t |> equal(catalog_local_path(dir, probe), "")
        let planted = path_join(dir, "probe.gguf")
        fopen(planted, "wb") $(f) {
            if (f != null) {
                f |> fwrite("GGUF")
            }
        }
        t |> equal(catalog_local_path(dir, probe), planted)
    }
}

[test(description = "a download without an events channel, of a present file, of a file outside the TTS set, or of an unpinned tower or drafter is refused")]
def test_download_refusals(t : T?) {
    t |> run("no events channel refuses instead of spawning a doomed worker") @(t : T?) {
        let dir = path_join(test_temp_dir(), "chan")
        mkdir_rec(dir)
        let e = CatalogEntry(name = "x", file = "x.gguf", bytes = 4l, sha256 = "00", url = "https://example.invalid/x")
        let refusal = catalog_download_start(dir, e)
        t |> success(find(refusal, "not initialized") >= 0, "got: {refusal}")
    }
    t |> run("an already-present file refuses the re-download") @(t : T?) {
        catalog_events_init()
        let dir = path_join(test_temp_dir(), "present")
        mkdir_rec(dir)
        let e = CatalogEntry(name = "x", file = "x.gguf", bytes = 4l, sha256 = "00", url = "https://example.invalid/x")
        let planted = path_join(dir, "x.gguf")
        fopen(planted, "wb") $(f) {
            if (f != null) {
                f |> fwrite("GGUF")
            }
        }
        let refusal = catalog_download_start(dir, e)
        t |> success(find(refusal, "already present") >= 0, "got: {refusal}")
        catalog_events_shutdown()
    }
    t |> run("a file outside the text-to-speech set refuses its download by name") @(t : T?) {
        let dir = path_join(test_temp_dir(), "tts")
        mkdir_rec(dir)
        let refusal = catalog_download_start_tts(dir, "nobody.gguf")
        t |> success(find(refusal, "not in the text-to-speech set") >= 0, "got: {refusal}")
    }
    t |> run("a towerless entry refuses the vision download; an unpinned item refuses too") @(t : T?) {
        let dir = path_join(test_temp_dir(), "tower")
        mkdir_rec(dir)
        let bare = CatalogEntry(name = "x", file = "x.gguf", bytes = 4l, sha256 = "00", url = "https://example.invalid/x")
        let r1 = catalog_download_start_companion(dir, bare, CatalogCompanionKind.vision)
        t |> success(find(r1, "no vision tower") >= 0, "got: {r1}")
        var unpinned = bare
        unpinned.vision.file = "mmproj-x.gguf"
        let r2 = catalog_download_start_companion(dir, unpinned, CatalogCompanionKind.vision)
        t |> success(find(r2, "no pinned artifact") >= 0, "got: {r2}")
    }
    t |> run("an entry with no assistant drafter refuses the drafter download; an unpinned drafter refuses too") @(t : T?) {
        let dir = path_join(test_temp_dir(), "drafter")
        mkdir_rec(dir)
        let bare = CatalogEntry(name = "x", file = "x.gguf", bytes = 4l, sha256 = "00", url = "https://example.invalid/x")
        let r1 = catalog_download_start_companion(dir, bare, CatalogCompanionKind.drafter)
        t |> success(find(r1, "no assistant drafter") >= 0, "got: {r1}")
        var unpinned = bare
        unpinned.drafter.file = "mtp-x-Q8_0.gguf"
        let r2 = catalog_download_start_companion(dir, unpinned, CatalogCompanionKind.drafter)
        t |> success(find(r2, "no pinned artifact") >= 0, "got: {r2}")
    }
}

def private tts_pack_names_by_name(path : string) : array<string> =>
    <- (find(base_name(path), "pocket-tts-") >= 0 ? array<string>()
        : ["tts_g2p.bin", "tts_postag.bin"])

[test(description = "the /catalog document carries every entry with presence and an idle download machine, and a planted tower reads present")]
def test_state_json(t : T?) {
    t |> run("the /catalog document carries every entry with presence and an idle machine") @(t : T?) {
        let dir = path_join(test_temp_dir(), "doc")
        mkdir_rec(dir)
        var jerr = ""
        var doc = read_json(catalog_state_json(dir, 64, 8192l, @@tts_pack_names_by_name), jerr)
        t |> success(doc != null, "state json parses: {jerr}")
        if (doc != null) {
            t |> equal(doc?["models_dir"] ?? "", dir)
            let entries = doc?["entries"]
            t |> success(entries != null && (entries.value is _array), "entries is an array")
            if (entries != null && (entries.value is _array)) {
                t |> equal(length(entries.value as _array), length(model_catalog()))
                for (e in entries.value as _array) {
                    t |> equal(e?["present"] ?? true, false, "nothing is present in a fresh dir")
                    t |> equal(e?["vision_present"] ?? true, false, "no tower is present in a fresh dir")
                    t |> equal(e?["drafter_present"] ?? true, false, "no drafter is present in a fresh dir")
                }
            }
            t |> equal(doc?["asr"]?["present"] ?? true, false, "the asr tower is absent in a fresh dir")
            t |> success(!empty("{doc?["asr"]?["file"] ?? ""}"), "the asr tower file is named")
            t |> equal(int(doc?["box"]?["ram_gb"] ?? 0l), 64, "the box facts pass through")
            t |> equal(doc?["box"]?["vram_mb"] ?? 0l, 8192l)
            t |> equal(doc?["download"]?["state"] ?? "", "idle")
        }
        unsafe {
            delete doc
        }
    }
    t |> run("a planted tower reads present at its path") @(t : T?) {
        let dir = path_join(test_temp_dir(), "towerdoc")
        mkdir_rec(dir)
        var first_tower = ""
        for (e in model_catalog()) {
            if (empty(first_tower) && !empty(e.vision.file)) {
                first_tower = e.vision.file
            }
        }
        t |> success(!empty(first_tower), "the catalog carries at least one vision tower")
        let planted = path_join(dir, first_tower)
        fopen(planted, "wb") $(f) {
            if (f != null) {
                f |> fwrite("GGUF")
            }
        }
        var jerr = ""
        var doc = read_json(catalog_state_json(dir, 0, 0l, @@tts_pack_names_by_name), jerr)
        t |> success(doc != null, "state json parses: {jerr}")
        let entries = doc?["entries"]
        if (entries != null && (entries.value is _array)) {
            var seen = false
            for (e in entries.value as _array) {
                if ("{e?["vision_file"] ?? ""}" == first_tower) {
                    seen = true
                    t |> equal(e?["vision_present"] ?? false, true, "the planted tower reads present")
                    t |> equal(e?["vision_path"] ?? "", planted)
                }
            }
            t |> success(seen, "the tower-carrying entry is in the document")
        }
        unsafe {
            delete doc
        }
    }
}

[test(description = "a planted drafter reads present with its file and canonical bytes while other rows' drafters read absent")]
def test_state_json_drafter(t : T?) {
    t |> run("a planted drafter reads present, its file and canonical bytes named; the other rows' drafters read absent") @(t : T?) {
        let dir = path_join(test_temp_dir(), "drafterdoc")
        mkdir_rec(dir)
        var want : CatalogEntry
        for (e in model_catalog()) {
            if (empty(want.name) && !empty(e.drafter.file)) {
                want = e
            }
        }
        t |> success(!empty(want.name), "the catalog carries at least one assistant drafter")
        let planted = path_join(dir, want.drafter.file)
        fopen(planted, "wb") $(f) {
            if (f != null) {
                f |> fwrite("GGUF")
            }
        }
        var jerr = ""
        var doc = read_json(catalog_state_json(dir, 0, 0l, @@tts_pack_names_by_name), jerr)
        t |> success(doc != null, "state json parses: {jerr}")
        let entries = doc?["entries"]
        var seen = false
        if (entries != null && (entries.value is _array)) {
            for (e in entries.value as _array) {
                let name = "{e?["name"] ?? ""}"
                if (name == want.name) {
                    seen = true
                    t |> equal(e?["drafter_present"] ?? false, true, "the planted drafter reads present")
                    t |> equal(e?["drafter_file"] ?? "", want.drafter.file, "the row names its drafter's file")
                    t |> equal(e?["drafter_bytes"] ?? 0l, want.drafter.bytes, "the row carries the drafter's canonical bytes, not the model's")
                    t |> success(want.drafter.bytes != want.bytes, "the fixture tells the drafter's bytes from the model's")
                } else {
                    t |> equal(e?["drafter_present"] ?? true, false, "{name}: a row whose drafter is not planted reads it absent")
                }
            }
        }
        t |> success(seen, "the drafter-carrying entry is in the document")
        unsafe {
            delete doc
        }
    }
}

[test(description = "the ACCEPTED body echoes the download id the state machine registers and the bytes of what downloads")]
def test_download_accepted_json(t : T?) {
    t |> run("the ACCEPTED body echoes the download id the state machine registers and the bytes of what downloads") @(t : T?) {
        var e = CatalogEntry(name = "x", file = "x.gguf", bytes = 11l)
        e.vision.bytes = 22l
        e.drafter.bytes = 33l
        for (tower, name, bytes in fixed_array("", "vision", "drafter"), fixed_array("x", "vision:x", "drafter:x"), fixed_array(11l, 22l, 33l)) {
            var jerr = ""
            var doc = read_json(catalog_download_accepted_json(e, tower), jerr)
            t |> success(doc != null, "'{tower}': the body parses: {jerr}")
            t |> equal(doc?["ok"] ?? false, true, "'{tower}': ok")
            t |> equal(doc?["name"] ?? "", name, "'{tower}': the echoed name is the download id")
            t |> equal(doc?["name"] ?? "", catalog_download_id(e, tower), "'{tower}': ... the id the state machine registers")
            t |> equal(doc?["bytes"] ?? 0l, bytes, "'{tower}': the echoed bytes are the downloaded file's")
            unsafe {
                delete doc
            }
        }
    }
}

def private row_packs(item : JsonValue?) : array<string> {
    var out : array<string>
    let packs = item?["packs"]
    if (packs != null && (packs.value is _array)) {
        out |> reserve(length(packs.value as _array))
        for (p in packs.value as _array) {
            out |> push("{p ?? ""}")
        }
    }
    return <- out
}

def private row_packs_of(items : array<JsonValue?>; file : string) : array<string> {
    for (item in items) {
        return <- row_packs(item) if ("{item?["file"] ?? ""}" == file)
    }
    return <- array<string>()
}

def private row_packs_none_absent(items : array<JsonValue?>; file : string) : bool {
    for (item in items) {
        continue if ("{item?["file"] ?? ""}" != file)
        for (name in row_packs(item)) {
            for (pack in items) {
                let named = (pack?["pack"] ?? false) && "{pack?["file"] ?? ""}" == name
                return false if (named && !(pack?["present"] ?? false))
            }
        }
    }
    return true
}

[test(description = "a speech row names the packs its file reads: English complete without the Russian pack")]
def test_state_json_tts_packs(t : T?) {
    let english = "kitten-nano-kq.gguf"
    let russian = "kokoro-ru-kq.gguf"
    let models = models_dir()
    return if (model_missing(t, [path_join(models, english), path_join(models, russian)]))
    t |> run("an English model's packs are here without the Russian one; a Russian voice's are not") @(t : T?) {
        let dir = path_join(test_temp_dir(), "ttspacks")
        mkdir_rec(dir)
        for (file in fixed_array(english, russian)) {
            var err = ""
            let copied = copy_file(path_join(models, file), path_join(dir, file), true, err)
            t |> success(copied, "{file} copied into the scratch dir: {err}")
        }
        for (pack in fixed_array("tts_g2p.bin", "tts_postag.bin")) {   // stat-only: never read
            fopen(path_join(dir, pack), "wb") $(f) {
                if (f != null) {
                    f |> fwrite("pack")
                }
            }
        }
        var jerr = ""
        var doc = read_json(catalog_state_json(dir, 0, 0l, @@tts_pack_names), jerr)
        t |> success(doc != null, "state json parses: {jerr}")
        let items = doc?["tts"]
        if (items != null && (items.value is _array)) {
            for (item in items.value as _array) {
                let file = "{item?["file"] ?? ""}"
                if (file == english) {
                    t |> equal(row_packs(item), ["tts_g2p.bin", "tts_postag.bin"],
                        "{file}: an English voice reads the English pair")
                } elif (file == russian) {
                    t |> success(has_value(row_packs(item), "tts_g2p_ru.bin"),
                        "{file}: a Russian voice reads the Russian pack")
                }
            }
            let rows & = unsafe(items.value as _array)
            t |> success(row_packs_none_absent(rows, english), "{english}: its packs are here")
            t |> success(!row_packs_none_absent(rows, russian), "{russian}: its Russian pack is absent")
            t |> equal(tts_missing_file(path_join(dir, english)), "",
                "{english}: the boot's file check serves it without the Russian pack")
            t |> equal(base_name(tts_missing_file(path_join(dir, russian))), "tts_g2p_ru.bin",
                "{russian}: the boot's file check names the Russian pack")
        }
        unsafe {
            delete doc
        }
    }
}

[test(description = "a speech row states the packs the engine reads, each a pack the card serves")]
def test_stated_packs_match_engine(t : T?) {
    t |> run("a speech row's stated packs are front-end pack rows of the tts list") @(t : T?) {
        var inscope set <- serve_tts_set()
        for (item in set) {
            continue if (item.pack)
            var inscope spec <- spec_by_file(item.entry.name)
            for (pack in spec.serve_packs) {
                let pinned = find_index_if(set) $(other) => other.pack && other.entry.name == pack
                t |> success(has_value(TTS_FRONT_END_PACKS, pack) && pinned >= 0,
                    "{item.entry.name}: its stated pack {pack} is a front-end pack the set pins")
            }
        }
    }
    for (item in serve_tts_set()) {
        continue if (item.pack)
        let file = item.entry.name
        t |> run("{file}: the stated packs are the engine's") @(t : T?) {
            let path = path_join(models_dir(), file)
            return if (model_missing(t, path))
            var inscope spec <- spec_by_file(file)
            t |> equal(spec.serve_packs, tts_pack_names(path),
                "{file}: its row's serve_packs against tts_pack_names")
        }
    }
}

[test(description = "the tts list names the front-end packs and the models, each saying whether it reads them and naming the ones it does")]
def test_state_json_tts(t : T?) {
    t |> run("the tts list: the front-end packs the route loads, then the models, each saying whether it reads them and naming the ones it does") @(t : T?) {
        let dir = path_join(test_temp_dir(), "ttsdoc")
        mkdir_rec(dir)
        let planted = path_join(dir, "pocket-tts-en-stuart-kq.gguf")
        fopen(planted, "wb") $(f) {
            if (f != null) {
                f |> fwrite("GGUF")
            }
        }
        var jerr = ""
        var doc = read_json(catalog_state_json(dir, 0, 0l, @@tts_pack_names_by_name), jerr)
        t |> success(doc != null, "state json parses: {jerr}")
        let items = doc?["tts"]
        t |> success(items != null && (items.value is _array), "tts is an array")
        if (items != null && (items.value is _array)) {
            var packs : array<string>
            var models = 0
            for (item in items.value as _array) {
                let file = "{item?["file"] ?? ""}"
                if (item?["pack"] ?? false) {
                    packs |> push(file)
                    t |> equal(item?["needs_packs"] ?? true, false, "{file}: a pack reads no pack")
                } else {
                    models++
                    let present = item?["present"] ?? false
                    t |> equal(present, file == "pocket-tts-en-stuart-kq.gguf", "{file}: presence follows the dir")
                    t |> equal(item?["needs_packs"] ?? false, !present, "{file}: an absent model reads as needing the packs, the planted Pocket file as not")
                    var inscope spec <- spec_by_file(file)
                    var inscope want <- present ? array<string>() : clone_to_move(spec.serve_packs)
                    t |> equal(row_packs(item), want,
                        "{file}: an absent model names its stated packs, the Pocket file none")
                }
            }
            let rows & = unsafe(items.value as _array)
            t |> equal(row_packs_of(rows, "kitten-nano-kq.gguf"), ["tts_g2p.bin", "tts_postag.bin"],
                "an absent English model names the English pair")
            t |> equal(row_packs_of(rows, "kokoro-ru-kq.gguf"), ["tts_g2p_ru.bin"],
                "an absent Russian-voiced model names the Russian pack")
            t |> equal(packs, TTS_FRONT_END_PACKS, "the pack rows are the route's own list, in its order - the browser's American twin rides no ladder")
            var served = 0
            for (item in serve_tts_set()) {
                served += item.pack ? 0 : 1
            }
            t |> equal(models, served, "every served model is a row")
        }
        unsafe {
            delete doc
        }
    }
}

[test(description = "the captured catalog fixtures carry only normalized paths")]
def test_fixture_path_normalization(t : T?) {
    t |> run("the captured catalog fixtures carry only normalized paths") @(t : T?) {
        // pins capture_catalog.das's normalize_paths ON ITS ARTIFACTS: every path value in
        // a committed fixture is the windows convention, never a capture box's local path
        for (fx in ["catalog_idle", "catalog_empty", "catalog_downloading", "catalog_done"]) {
            let text = fread("utils/dasllama-server/tests/fixtures/{fx}.json")
            t |> success(!empty(text), "{fx}.json reads")
            t |> success(find(text, "C:\\\\Users\\\\user\\\\.dasllama\\\\models") >= 0,
                         "{fx}: the normalized models dir is present")
            for (leak in ["/var/folders/", "/tmp/", "/Users/", "/home/"]) {
                t |> success(find(text, "\"{leak}") < 0, "{fx}: no machine-local path ({leak})")
            }
        }
    }
}

// Model-free unit coverage for the --model-over-roster override (the match arm, the append
// arm, and the two warn-and-degrade arms: missing file, route-name collision) and for the
// boot's default pick past embedding models. Runs fully in CI — no GGUF, no JIT.

def private plant(name : string) : string {
    var terr = ""
    let td = temp_directory(terr)
    let p = path_join(empty(td) ? "/tmp" : td, name)
    fwrite(p, "x")
    return p
}

[test(description = "--model over a roster matches, appends as the default, or warns and degrades on a missing file or route-name collision")]
def test_model_override(t : T?) {
    t |> run("--model over a roster: match, append, and the warn-and-degrade arms") @(t : T?) {
        let a = plant("dasllama_ovr_a.gguf")
        let b = plant("dasllama_ovr_b.gguf")
        var models <- [ModelEntry(path = a, is_default = true), ModelEntry(path = b)]
        apply_model_override(models, path_join(dir_name(a), "dasllama_ovr_missing.gguf"))
        t |> success(length(models) == 2 && models[0].is_default && !models[1].is_default,
                     "a missing --model leaves the roster untouched")
        apply_model_override(models, to_generic_path(b))
        t |> success(length(models) == 2 && !models[0].is_default && models[1].is_default,
                     "a spelling-variant match flips the default onto the matched entry")
        let c = plant("dasllama_ovr_c.gguf")
        apply_model_override(models, c)
        t |> success(length(models) == 3 && models[2].is_default && !models[0].is_default && !models[1].is_default,
                     "an unlisted --model joins the roster AS the default")
        var collide <- [ModelEntry(path = a, name = "kept", is_default = true),
                        ModelEntry(path = b, name = "dasllama_ovr_c.gguf")]
        apply_model_override(collide, c)
        t |> success(length(collide) == 2 && collide[0].is_default && !collide[1].is_default,
                     "a route-name collision leaves the roster untouched")
        remove(a)
        remove(b)
        remove(c)
        delete models
        delete collide
    }
}

[test(description = "the default slot is always a chat entry and an embedding model never takes the default mark")]
def test_boot_default_index(t : T?) {
    t |> run("the default slot is a chat entry: an embedding model never takes the mark") @(t : T?) {
        var inscope models <- [ModelEntry(path = "chat_a.gguf"), ModelEntry(path = "emb.gguf", is_default = true), ModelEntry(path = "chat_b.gguf")]
        t |> equal(boot_default_index(models, [false, false, false]), 1, "a marked chat entry is the default")
        t |> equal(boot_default_index(models, [false, true, false]), 0, "a marked embedding model hands the default to the first chat entry")
        t |> equal(boot_default_index(models, [true, true, false]), 2, "the first chat entry, past every embedding model")
        t |> equal(boot_default_index(models, [true, true, true]), -1, "an all-embedding roster has no default slot")
        var inscope unmarked <- [ModelEntry(path = "emb.gguf"), ModelEntry(path = "chat.gguf")]
        t |> equal(boot_default_index(unmarked, [true, false]), 1, "with no mark, the first chat entry")
    }
}
