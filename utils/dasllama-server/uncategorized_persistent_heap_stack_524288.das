options gen2
options persistent_heap
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)

// Setup mode end to end, model-free: a slotless server boots, the page surface reports
// setup, every inference route fails closed, and the catalog routes serve.

require dastest/testing_boost public
require _server_rig                                     // serve_clients (sibling)
require openai_server
require model_catalog
require dashv/dashv_boost
require daslib/jobque_boost
require daslib/json_boost
require daslib/fio
require strings

let TEST_PORT = 18135   // 18097/18098/18099/18101/18102/18120/18121/18131 belong to the sibling suites

// the test_openai_server harness minus the model: setup mode is exactly a slotless boot
var private g_picker_dir = ""   // planted per run, removed by with_setup_server's teardown

let private SIDE_FILES = fixed_array("planted-mmproj.gguf", "planted-gigaam.gguf")   //! GGUFs of arch clip and gigaam: no chat model, kept off the picker

def private put_le(var b : array<uint8>; v : uint64; nbytes : int) {
    b |> reserve(length(b) + nbytes)
    for (i in range(nbytes)) {
        b |> push(uint8((v >> uint64(i * 8)) & 0xfful))
    }
}

def private put_bytes(var b : array<uint8>; s : string) {
    b |> reserve(length(b) + length(s))
    for (c in s) {
        b |> push(uint8(c))
    }
}

//! a GGUF v3 header with no tensors and one key, `general.architecture` = `arch`
def private gguf_of_arch(arch : string) : array<uint8> {
    var b : array<uint8>
    put_bytes(b, "GGUF")
    put_le(b, 3ul, 4)
    put_le(b, 0ul, 8)
    put_le(b, 1ul, 8)
    let key = "general.architecture"
    put_le(b, uint64(long_length(key)), 8)
    put_bytes(b, key)
    put_le(b, 8ul, 4)   // GGUF_TYPE_STRING
    put_le(b, uint64(long_length(arch)), 8)
    put_bytes(b, arch)
    return <- b
}

def private plant_picker_dir : string {
    var terr : string
    let tmp = temp_directory(terr)
    g_picker_dir = path_join(empty(tmp) ? "." : tmp, "dasllama_setup_picker_{ref_time_ticks()}")
    mkdir_rec(g_picker_dir)
    for (fname in ["planted.gguf", "planted.gguf.0xdead.dlim"]) {
        fopen(path_join(g_picker_dir, fname), "wb") $(f) {
            if (f != null) {
                f |> fwrite("GGUF")
            }
        }
    }
    for (fname, arch in SIDE_FILES, fixed_array("clip", "gigaam")) {
        var inscope bytes <- gguf_of_arch(arch)
        fopen(path_join(g_picker_dir, fname), "wb") $(f) {
            if (f != null) {
                f |> fwrite(bytes)
            }
        }
    }
    return path_join(g_picker_dir, "planted.gguf")
}

let private PINNED_ROW = "pinned-companion-row"   //! a catalog row the server thread pins, its drafter at a local file:// source
let private PINNED_HEAD = "pinned-head.bin"
let private PINNED_BYTES = "not the pinned head"

//! the row whose drafter POST /catalog/download fetches offline: its source in the picker dir, its sha a value no bytes carry
def private pin_companion_row {
    let src = path_join(g_picker_dir, PINNED_HEAD)
    fopen(src, "wb") $(f) {
        if (f != null) {
            f |> fwrite(PINNED_BYTES)
        }
    }
    var row = CatalogEntry(name = PINNED_ROW, file = "pinned-row.gguf", bytes = 4l, sha256 = "00", url = "https://example.invalid/pinned-row")
    row.drafter = CatalogCompanion(file = "mtp-pinned-row-Q8_0.gguf", url = "file://{src}", bytes = long_length(PINNED_BYTES),
        sha256 = "0000000000000000000000000000000000000000000000000000000000000000")
    catalog_pin_row(row)
}

def private remove_picker_dir {
    if (empty(g_picker_dir)) {
        return
    }
    for (fname in ["planted.gguf", "planted.gguf.0xdead.dlim", PINNED_HEAD]) {
        remove(path_join(g_picker_dir, fname))
    }
    for (fname in SIDE_FILES) {
        remove(path_join(g_picker_dir, fname))
    }
    rmdir(g_picker_dir)
    g_picker_dir = ""
}

def private with_setup_server(port : int; blk : block<(base_url : string) : void>) {
    with_job_status(1) $(finished) {
        new_thread() @() {
            set_setup_mode(true)
            var terr : string
            let tmp = temp_directory(terr)
            set_catalog_dir(path_join(empty(tmp) ? "." : tmp, "dasllama_setup_test_{ref_time_ticks()}"))
            let picker_gguf = plant_picker_dir()
            pin_companion_row()
            var surf <- {
                "config" => JV((port = port, model = "", streams = 4)),
                "sources" => JV((port = "cli")),
                "authoritative" => JV(false),
                "config_path" => JV(""),
                "save_path" => JV("")
            }
            var sdoc = JV(surf)
            set_config_surface(write_json_compact(sdoc), "", picker_gguf)
            unsafe {
                delete sdoc
            }
            run_server(port)   // blocks until POST /shutdown
            finished |> notify_and_release
        }
        let ready = serve_clients(port, 300, "/v1/stats", blk)
        finished |> join
        remove_picker_dir()
        assert(ready, "setup-mode server became ready")
    }
}

def private check_tower_routes(t : T?; base_url, cat_dir, asr_file : string) {
    POST("{base_url}/catalog/download", "\{\"name\":\"x\",\"tower\":\"bogus\"}") $(resp) {
        t |> success(resp != null && resp.status_code == http_status.BAD_REQUEST, "an unknown tower kind is a 400")
    }
    var inscope cat <- model_catalog()
    for (kind in fixed_array("vision", "drafter")) {   //! each companion route reaches its own kind: a row without one refuses by that kind's name
        let want = kind == "vision" ? "no vision tower" : "no assistant drafter"
        let bare = find_index_if(cat) $(e) => empty((kind == "vision" ? e.vision : e.drafter).file)
        t |> success(bare >= 0, "a catalog row carries no {kind}")
        continue if (bare < 0)
        POST("{base_url}/catalog/download", "\{\"name\":\"{cat[bare].name}\",\"tower\":\"{kind}\"}") $(resp) {
            t |> success(resp != null && resp.status_code == http_status.CONFLICT && find(string(resp.body), want) >= 0,
                "the {kind} route refuses '{cat[bare].name}' as having {want}")
        }
    }
    t |> success(!empty(cat_dir) && !empty(asr_file), "the catalog names its dir and the asr tower file")
    mkdir_rec(cat_dir)
    let planted_asr = path_join(cat_dir, asr_file)
    fopen(planted_asr, "wb") $(f) {
        if (f != null) {
            f |> fwrite("BIN")
        }
    }
    POST("{base_url}/catalog/download", "\{\"tower\":\"asr\"}") $(resp) {
        t |> success(resp != null && resp.status_code == http_status.CONFLICT, "a present asr tower refuses the re-download")
    }
    GET("{base_url}/catalog") $(resp) {
        var jerr = ""
        var js = read_json(resp != null ? string(resp.body) : "", jerr)
        t |> equal(js?["asr"]?["present"] ?? false, true, "the planted asr tower reads present")
        t |> equal(js?["asr"]?["path"] ?? "", planted_asr)
        unsafe {
            delete js
        }
    }
    remove(planted_asr)
    GET("{base_url}/favicon.ico") $(resp) {
        t |> success(resp != null && resp.status_code == http_status.OK, "the tray mark serves as the tab icon (404 = tray.ico missing)")
    }
}

//! the download machine's `download` record off GET /catalog
def private download_record(base_url, key : string) : string {
    var v = ""
    GET("{base_url}/catalog") $(resp) {
        var jerr = ""
        var js = read_json(resp != null ? string(resp.body) : "", jerr)
        v = "{js?["download"]?[key] ?? ""}"
        unsafe {
            delete js
        }
    }
    return v
}

//! the drafter route's ACCEPTED arm: the pinned row's companion starts under its download id, the 202 body names it and the bytes
//! it brings, and the worker refuses the source's bytes off the pinned sha, leaving no drafter in the models dir
def private check_pinned_companion(t : T?; base_url, cat_dir : string) {
    POST("{base_url}/catalog/download", "\{\"name\":\"{PINNED_ROW}\",\"tower\":\"drafter\"}") $(resp) {
        t |> success(resp != null && resp.status_code == http_status.ACCEPTED, "the pinned drafter's download starts (202)")
        var jerr = ""
        var js = read_json(resp != null ? string(resp.body) : "", jerr)
        t |> equal(js?["ok"] ?? false, true, "the 202 body reads ok")
        t |> equal(js?["name"] ?? "", "drafter:{PINNED_ROW}", "the 202 body names the companion's download id")
        t |> equal(js?["bytes"] ?? -1l, long_length(PINNED_BYTES), "the 202 body carries the companion's bytes")
        unsafe {
            delete js
        }
    }
    t |> equal(download_record(base_url, "name"), "drafter:{PINNED_ROW}", "the machine names the download by the id the 202 body echoed")
    var state = download_record(base_url, "state")
    for (_ in range(600)) {
        break if (state != "downloading" && state != "verifying")
        sleep(100u)
        state = download_record(base_url, "state")
    }
    t |> equal(state, "failed", "bytes off the pinned sha fail the verify")
    t |> success(find(download_record(base_url, "error"), "sha256 MISMATCH") >= 0, "the failure names the sha mismatch")
    t |> success(!stat(path_join(cat_dir, "mtp-pinned-row-Q8_0.gguf")).is_valid, "no drafter file lands in the models dir")
}

//! A host the server cannot hold (past its 63-byte field) stops the start: before the check, the refused
//! string fell through to libhv's every-interface default while the log claimed the configured address
[test(description = "a refused bind host fails init_server instead of listening on every interface", timeout = 1200)]
def test_refused_bind_host_stops_the_start(t : T?) {
    t |> run("a refused bind host fails init_server instead of listening on every interface") @(t : T?) {
        set_setup_mode(true)
        let long_host = build_string() $(var wr) {
            for (_ in range(64)) {
                wr |> write("a")
            }
        }
        t |> success(!init_server(0, host = long_host), "init_server refuses a 64-byte host")
        shutdown_server()   // a failed init is torn down like a finished one - run_server's own shape
        t |> success(init_server(0, host = DEFAULT_BIND_HOST), "... and the same context starts on loopback after the refusal")
        shutdown_server()
        set_setup_mode(false)
    }
}

[test(description = "a speech model neither of whose two workers can load stops the start with the load failure, and the same context starts after it", timeout = 1200)]
def test_asr_load_failure_stops_the_start(t : T?) {
    let broken = path_join(test_temp_dir(), "broken-asr.gguf")
    t |> success(fwrite(broken, "not a speech model"), "planted the broken model")
    configure_asr_workers(broken, "", 2)
    let failure = panic_text() $ {
        init_server(0, host = DEFAULT_BIND_HOST)
    }
    t |> success(find(failure, "an ASR worker failed to load") >= 0, "the start fails with the load failure: {failure}")
    shutdown_server()
    configure_asr_workers("", "")
    set_setup_mode(true)
    t |> success(init_server(0, host = DEFAULT_BIND_HOST), "... and the same context starts without the model")
    shutdown_server()
    set_setup_mode(false)
}

[test(description = "a slotless boot serves setup stats, fails inference closed and serves the catalog routes", timeout = 1200)]
def test_setup_mode(t : T?) {
    t |> run("a slotless boot serves setup stats, fail-closed inference, and the catalog") @(t : T?) {
        // no jit gate: setup mode never infers, so the interpreted tier serves it fine -
        // this is the one server suite CI runs END TO END rather than compile-only
        with_setup_server(TEST_PORT) $(base_url) {
            GET("{base_url}/v1/stats") $(resp) {
                t |> success(resp != null && resp.status_code == http_status.OK, "stats answers")
                var jerr = ""
                var js = read_json(resp != null ? string(resp.body) : "", jerr)
                t |> equal(js?["setup"] ?? false, true, "stats carries setup:true")
                t |> equal(js?["model"] ?? "", "(no model)")
                unsafe {
                    delete js
                }
            }
            POST("{base_url}/v1/chat/completions", "\{\"messages\":[\{\"role\":\"user\",\"content\":\"hi\"}]}") $(resp) {
                t |> success(resp != null && resp.status_code == http_status.NOT_FOUND, "chat fails closed (404), server survives")
            }
            POST("{base_url}/v1/models/load", "\{\"path\":\"whatever.gguf\"}") $(resp) {
                t |> success(resp != null && resp.status_code == http_status.CONFLICT, "runtime loads refuse setup mode (409)")
                t |> success(resp != null && find(string(resp.body), "serving server") >= 0, "the 409 names the serving-server precondition")
            }
            GET("{base_url}/v1/models") $(resp) {
                t |> success(resp != null && resp.status_code == http_status.OK, "models lists")
                t |> success(resp != null && find(string(resp.body), "\"data\":[]") >= 0, "empty served set")
            }
            var cat_dir = ""
            var asr_file = ""
            GET("{base_url}/catalog") $(resp) {
                t |> success(resp != null && resp.status_code == http_status.OK, "catalog answers")
                var jerr = ""
                var js = read_json(resp != null ? string(resp.body) : "", jerr)
                let entries = js?["entries"]
                t |> success(entries != null && (entries.value is _array)
                    && length(entries.value as _array) == length(model_catalog()), "every curated entry served")
                t |> equal(js?["download"]?["state"] ?? "", "idle")
                t |> success(int(js?["box"]?["ram_gb"] ?? -1l) >= 0, "the box RAM fact is present")
                t |> equal(js?["box"]?["vram_mb"] ?? -1l, 0l, "no armed tier reports no VRAM budget")
                t |> equal(js?["asr"]?["present"] ?? true, false, "the asr tower is absent in a fresh dir")
                cat_dir = js?["models_dir"] ?? ""
                asr_file = js?["asr"]?["file"] ?? ""
                unsafe {
                    delete js
                }
            }
            POST("{base_url}/catalog/download", "\{\"name\":\"no-such-entry\"}") $(resp) {
                t |> success(resp != null && resp.status_code == http_status.NOT_FOUND, "unknown catalog entry is a 404")
            }
            check_tower_routes(t, base_url, cat_dir, asr_file)
            check_pinned_companion(t, base_url, cat_dir)
            GET("{base_url}/v1/stats") $(resp) {
                t |> success(resp != null && resp.status_code == http_status.OK, "still serving after the fail-closed round")
            }
            GET("{base_url}/config") $(resp) {
                t |> success(resp != null && resp.status_code == http_status.OK, "config answers")
                let body = resp != null ? string(resp.body) : ""
                t |> success(find(body, "planted.gguf") >= 0, "the picker lists the planted gguf")
                t |> success(find(body, ".dlim") < 0, "a .dlim beside it never enters the model picker")
                for (fname in SIDE_FILES) {
                    t |> success(find(body, fname) < 0, "{fname}, a GGUF that serves no chat, never enters the model picker")
                }
            }
        }
    }
}
