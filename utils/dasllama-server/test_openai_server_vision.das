options gen2
options persistent_heap   // the server thread loads/frees a multi-GB model once; explicit deletes below
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options fast_math = true  // ggml-parity FP laxity — this is an inference tool test, not the bit-exact suite
options _dasllama_internal = true

require dastest/testing_boost public
require openai_server                                   // set_model / set_model_vision / run_server (sibling)
require _server_rig                                     // models_dir / image_data_uri (sibling)
require dasllama/dasllama                               // load_model / QuantMode
require daslib/jobque_boost                             // with_job_status (server-thread lifecycle)
require daslib/json_boost                               // read_json
require openai/openai_chat                              // chat_stream: a message with a picture, the reply's timings
require daslib/base64                                   // the BMP header probes' payloads
require daslib/fio
require strings
require dasllama/dasllama_env
require daslib/env_registry                             // env_value_of: the cell's saved DASLLAMA_IMAGE

// The image route end to end: data URI -> vision worker -> soft tokens spliced between the two
// rendered spans -> a caption.
// Asserts: 200; usage counts the soft-token rows as prompt positions; the reply says "cat".
// Splice arithmetic is pinned unit-side (dasLLAMA tests/test_scheduler.das media arms).
// Model-gated (DASLLAMA_PARITY_FULL tier: 6.87 GiB decoder) + JIT-only; skips cleanly otherwise.

let TEST_PORT = 18097

let DEC_PATH = path_join(models_dir(), "gemma-4-12B-it-Q4_K_M.gguf")
let MM_PATH = path_join(models_dir(), "mmproj-gemma-4-12B-it-BF16.gguf")
let CATS_PATH = path_join(models_dir(), "coco-val2017-000000039769.jpg")

// 640x480 letterboxes to 624x480 = 13x10 superpatches (mtmd oracle: image_tokens->nx = 130)
let CATS_ROWS = 130

def private with_vision_server(port : int; blk : block<(base_url : string) : void>;
                               dec : string = DEC_PATH; mm : string = MM_PATH) {
    with_job_status(1) $(finished) {
        new_thread() @() {
            allow_cpu_prefill()   // planar q8 model: every prefill is CPU here, span included
            var m <- load_model(dec, QuantMode.q8)
            set_model(m, "test-vlm")
            set_model_vision("test-vlm", mm)
            set_default_max_tokens(24l)
            run_server(port)   // blocks until POST /shutdown
            finished |> notify_and_release
        }
        let ready = serve_clients(port, 1200, "/v1/models", blk)   // up to ~120s: a 12B load + mmproj + JIT
        finished |> join
        assert(ready, "dasllama vision server became ready")
    }
}

// a valid 54-byte BMP header (BITMAPINFOHEADER, 24bpp) declaring w x h, with NO pixel data —
// header probes answer without any pixels (test_vision.das builds the same stub)
def private bmp_header_stub(w, h : int) : array<uint8> {
    var bytes : array<uint8>
    bytes |> resize(54)
    bytes[0] = uint8('B')
    bytes[1] = uint8('M')
    bytes[10] = 54u8         // pixel-data offset
    bytes[14] = 40u8         // BITMAPINFOHEADER size
    for (i in range(4)) {
        bytes[18 + i] = uint8((w >> (i * 8)) & 0xFF)
        bytes[22 + i] = uint8((h >> (i * 8)) & 0xFF)
    }
    bytes[26] = 1u8          // planes
    bytes[28] = 24u8         // bits per pixel
    return <- bytes
}

[test(description = "the image route turns a data URI into soft tokens and a caption", timeout = 1200)]
def test_openai_server_vision(t : T?) {   // nolint:STYLE038 — one server boot, every route-proof cell against it
    t |> run("the image route: data URI -> soft tokens -> a caption (needs gemma-4-12B + its mmproj)") @(t : T?) {
        if (!jit_enabled()) {
            t |> skip("interpreted (dasLLAMA server tests are JIT-only)")
            return
        }
        for (p in [DEC_PATH, MM_PATH, CATS_PATH]) {
            if (!stat(p).is_valid) {
                t |> skip("{base_name(p)} not present (set DASLLAMA_MODELS_DIR)")
                return
            }
        }
        if (!g_env_test.parity_full) {   // 6.87 GiB decoder: over the 6 GiB tier line
            t |> skip("the 12B pair runs under DASLLAMA_PARITY_FULL=1 (final pre-PR gate, not the iteration loop)")
            return
        }
        let uri = image_data_uri(CATS_PATH)
        t |> success(length(uri) > 1000, "the cats jpeg encoded to a data URI ({length(uri)} chars)")
        with_vision_server(TEST_PORT) $(base_url) {
            // the arm is declared on the stats surface (the page gates its attach button on this)
            GET("{base_url}/v1/stats") $(resp) {
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null && (js?["vision"] ?? false), "stats reports the vision arm")
                if (js != null) {
                    unsafe {
                        delete js
                    }
                }
            }
            // enable_thinking: false — the 12B's family default THINKS, and a 32-token budget
            // never closes the think block, leaving content honestly empty (the reply sits in
            // reasoning_content); the caption bar reads content, so pin the instruct render
            var body = "\{\"messages\":[\{\"role\":\"user\",\"content\":["
            body += "\{\"type\":\"image_url\",\"image_url\":\{\"url\":\"{uri}\"}},"
            body += "\{\"type\":\"text\",\"text\":\"What animals are in this picture? Answer in one short sentence.\"}"
            body += "]}],\"max_tokens\":32,\"temperature\":0,\"enable_thinking\":false}"
            POST("{base_url}/v1/chat/completions", body) $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null, "the image chat response parses")
                if (js != null) {
                    // usage counts the soft-token rows as prompt positions: a text-only render of
                    // this turn is well under 100 tokens, so 130 rows have to be in there
                    let np = int(js?["usage"]?["prompt_tokens"] ?? 0l)
                    t |> success(np > CATS_ROWS, "prompt_tokens {np} includes the {CATS_ROWS} image rows")
                    let reply = to_lower(js?["choices"]?[0]?["message"]?["content"] ?? "")
                    t |> success(!empty(reply), "the reply is not empty")
                    t |> success(find(reply, "cat") >= 0, "the model calls the cats cats: '{reply}'")
                    unsafe {
                        delete js
                    }
                }
            }
            // the admitted span rows land on the stats surface
            GET("{base_url}/v1/stats") $(resp) {
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null && (js?["media_rows"] ?? 0l) >= int64(CATS_ROWS),
                    "stats media_rows counts the admitted span rows ({js?["media_rows"] ?? 0l})")
                if (js != null) {
                    unsafe {
                        delete js
                    }
                }
            }
            // a malformed data URI is a 400 from the decode arm, not a panic on the tick thread
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":[\{\"type\":\"image_url\",\"image_url\":\{\"url\":\"data:image/png;base64,bm90YW5pbWFnZQ==\"}},\{\"type\":\"text\",\"text\":\"hi\"}]}]}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
                t |> success(find(string(resp.body), "could not decode") >= 0, "the 400 names the decode failure")
            }
            // a remote URL is refused by name — the server never fetches on its request thread
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":[\{\"type\":\"image_url\",\"image_url\":\{\"url\":\"https://example.com/cat.png\"}},\{\"type\":\"text\",\"text\":\"hi\"}]}]}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
                t |> success(find(string(resp.body), "data: URI") >= 0, "the 400 names the data-URI requirement")
            }
            // TWO images on the ARMED slot: the one-image rule fires here (the text-only twin in
            // test_openai_server answers "no vision arm" instead — the arm check outranks the count)
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":[\{\"type\":\"image_url\",\"image_url\":\{\"url\":\"data:image/png;base64,AAAA\"}},\{\"type\":\"image_url\",\"image_url\":\{\"url\":\"data:image/png;base64,BBBB\"}},\{\"type\":\"text\",\"text\":\"hi\"}]}]}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
                t |> success(find(string(resp.body), "one media clip per request") >= 0, "the 400 names the one-clip rule")
            }
            // a data URI with no base64 marker, and one with garbage payload — each its own 400
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":[\{\"type\":\"image_url\",\"image_url\":\{\"url\":\"data:image/png,rawbytes\"}},\{\"type\":\"text\",\"text\":\"hi\"}]}]}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
                t |> success(find(string(resp.body), "base64-encoded") >= 0, "the 400 names the missing base64 marker")
            }
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":[\{\"type\":\"image_url\",\"image_url\":\{\"url\":\"data:image/png;base64,@@@@\"}},\{\"type\":\"text\",\"text\":\"hi\"}]}]}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
                t |> success(find(string(resp.body), "not valid base64") >= 0, "the 400 names the bad payload")
            }
            // an over-cap image names its size, not a decode failure: a 54-byte BMP header
            // declaring 16384x16384 (268 MP) probes as huge without carrying any pixels
            var inscope huge_stub <- bmp_header_stub(16384, 16384)
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":[\{\"type\":\"image_url\",\"image_url\":\{\"url\":\"data:image/bmp;base64,{base64_encode(huge_stub)}\"}},\{\"type\":\"text\",\"text\":\"hi\"}]}]}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
                t |> success(find(string(resp.body), "over the") >= 0 && find(string(resp.body), "MP cap") >= 0,
                             "the 400 names the pixel cap, with the declared size")
            }
            // an image on an EARLIER message drops with a warning; the request still serves as text
            var early = "\{\"messages\":[\{\"role\":\"user\",\"content\":["
            early += "\{\"type\":\"image_url\",\"image_url\":\{\"url\":\"{uri}\"}},"
            early += "\{\"type\":\"text\",\"text\":\"look at this\"}]},"
            early += "\{\"role\":\"assistant\",\"content\":\"ok\"},"
            early += "\{\"role\":\"user\",\"content\":\"say hi\"}],\"max_tokens\":8,\"temperature\":0}"
            POST("{base_url}/v1/chat/completions", early) $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                if (js != null) {
                    let np = int(js?["usage"]?["prompt_tokens"] ?? 0l)
                    t |> success(np < CATS_ROWS, "no rows spliced for a dropped earlier-message image (prompt_tokens {np})")
                    unsafe {
                        delete js
                    }
                }
            }
            // the per-slot stats carry the arm and the thinking default the page's roster reads
            GET("{base_url}/v1/stats") $(resp) {
                var err : string
                var js = read_json(string(resp.body), err)
                let slot0 = js?["models"]?[0]
                t |> success(slot0?["vision"] ?? false, "the slot row reports its vision arm")
                t |> success(slot0?["thinking_default"] != null, "the slot row reports its thinking default")
                if (js != null) {
                    unsafe {
                        delete js
                    }
                }
            }
        }
    }
}

// ===== the qwen mrope leg: the worker's grid crosses the wire into the scheduler =====

let OMNI_TEST_PORT = 18102
let OMNI_DEC_PATH = path_join(models_dir(), "Qwen3-Omni-30B-A3B-Instruct-Q8_0.gguf")
let OMNI_MM_PATH = path_join(models_dir(), "mmproj-Qwen3-Omni-30B-A3B-Instruct-bf16.gguf")
let OMNI_CATS_ROWS = 300   // 640x480 -> the qwen letterbox -> a 20x15 merged grid

[test(description = "the Qwen image route runs worker grid, mrope quantum and caption end to end", timeout = 1200)]
def test_openai_server_vision_mrope(t : T?) {
    t |> run("the qwen image route: worker grid -> mrope quantum -> caption (needs Qwen3-Omni-30B + its mmproj)") @(t : T?) {
        if (!jit_enabled()) {
            t |> success(true, "skipped: interpreted (dasLLAMA server tests are JIT-only)")
            return
        }
        for (p in [OMNI_DEC_PATH, OMNI_MM_PATH, CATS_PATH]) {
            if (!stat(p).is_valid) {
                t |> success(true, "skipped: {base_name(p)} not present (set DASLLAMA_MODELS_DIR)")
                return
            }
        }
        if (!g_env_test.parity_full) {   // 30B MoE decoder: far over the 6 GiB tier line
            t |> success(true, "skipped: the Omni pair runs under DASLLAMA_PARITY_FULL=1 (final pre-PR gate, not the iteration loop)")
            return
        }
        let uri = image_data_uri(CATS_PATH)
        t |> success(length(uri) > 1000, "the cats jpeg encoded to a data URI ({length(uri)} chars)")
        with_vision_server(OMNI_TEST_PORT, dec = OMNI_DEC_PATH, mm = OMNI_MM_PATH) $(base_url) {
            var body = "\{\"messages\":[\{\"role\":\"user\",\"content\":["
            body += "\{\"type\":\"image_url\",\"image_url\":\{\"url\":\"{uri}\"}},"
            body += "\{\"type\":\"text\",\"text\":\"What animals are in this picture? Answer in one short sentence.\"}"
            body += "]}],\"max_tokens\":32,\"temperature\":0}"
            // the builder, not the POST helper: the 30B's CPU tower encode + CPU mrope prefill
            // (slice G moves it to Metal) dwarf the outbound default timeout
            with_http_request() $(var req) {
                req.method = http_method.POST
                req.url := "{base_url}/v1/chat/completions"
                req.timeout = 600
                req.body := body
                request(req) $(resp) {
                    t |> success(resp != null, "the image chat request completed")
                    return if (resp == null)
                    t |> equal(int(resp.status_code), int(http_status.OK))
                    var err : string
                    var js = read_json(string(resp.body), err)
                    t |> success(js != null, "the image chat response parses")
                    if (js != null) {
                        let np = int(js?["usage"]?["prompt_tokens"] ?? 0l)
                        t |> success(np > OMNI_CATS_ROWS, "prompt_tokens {np} includes the {OMNI_CATS_ROWS} image rows")
                        let reply = to_lower(js?["choices"]?[0]?["message"]?["content"] ?? "")
                        t |> success(find(reply, "cat") >= 0, "the model calls the cats cats: '{reply}'")
                        unsafe {
                            delete js
                        }
                    }
                }
            }
            // the load-bearing wire proof: the scheduler admitted the stream ON the grid walk —
            // a dropped grid would still caption (sequential positions degrade, not break)
            GET("{base_url}/v1/stats") $(resp) {
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null && (js?["mrope_streams"] ?? 0l) == 1l,
                    "stats mrope_streams counts the grid-walked stream ({js?["mrope_streams"] ?? 0l})")
                if (js != null) {
                    unsafe {
                        delete js
                    }
                }
            }
        }
    }
}

// Two vision models of different families on ONE server - gemma-4-E2B (the gemma4v tower) and
// Qwen3-VL-4B (the qwen3v tower, grid positions) - each slot with its own mmproj: an image request
// routes by its `model` field to that slot's encoder and decoder, each alone and both at once, and
// both captions name the cats. Model-gated (both decoders, both mmprojs, the cats photo) and
// JIT-only; skips cleanly otherwise.

let MULTI_PORT = 18162   // 18097-18161 belong to the sibling suites

let GEMMA = "gemma-4-E2B-it-Q8_0.gguf"
let GEMMA_MM = "mmproj-gemma-4-E2B-it-bf16.gguf"
let QWEN = "Qwen3VL-4B-Instruct-Q8_0.gguf"
let QWEN_MM = "mmproj-Qwen3VL-4B-Instruct-F16.gguf"
let CATS = "coco-val2017-000000039769.jpg"

def private with_two_vision_models(port : int; blk : block<(base_url : string) : void>) {
    with_job_status(1) $(finished) {
        new_thread() @() {
            set_metal_mode(MetalMode.off)
            allow_cpu_prefill()   // both slots serve on the CPU arm: the cell is the routing, not a backend
            with_cpu_home() {   //! both slots load and serve on the CPU home, asked by name
                var ma <- load_model_(path_join(models_dir(), GEMMA), QuantMode.q8)
                add_model(ma, "gemma")
                set_model_vision("gemma", path_join(models_dir(), GEMMA_MM))
                var mb <- load_model_(path_join(models_dir(), QWEN), QuantMode.q8)
                add_model(mb, "qwen", SlotOpts(backend = "cpu"))
                set_model_vision("qwen", path_join(models_dir(), QWEN_MM))
                set_default_model("gemma")
                set_default_max_tokens(32l)
                run_server(port)   // blocks until POST /shutdown
            }
            finished |> notify_and_release
        }
        let ready = serve_clients(port, 2400, "/v1/models", blk)   // up to ~240 s: two loads, two mmprojs, the JIT
        finished |> join
        assert(ready, "the two-vision-model server became ready")
    }
}

//! one image question to `model`: the reply's content, lowered, "" with the status in `why` when it failed
//! (the body is built here, not by the client library's `chat_vision`: the cell pins greedy sampling and thinking off, which that call does not send)
def private caption(base_url, model, uri : string; var why : string&) : string {
    var body = "\{\"model\":\"{model}\",\"messages\":[\{\"role\":\"user\",\"content\":["
    body += "\{\"type\":\"image_url\",\"image_url\":\{\"url\":\"{uri}\"}},"
    body += "\{\"type\":\"text\",\"text\":\"What animals are in this picture? Answer in one short sentence.\"}"
    body += "]}],\"max_tokens\":32,\"temperature\":0,\"enable_thinking\":false}"
    var reply = ""
    POST("{base_url}/v1/chat/completions", body) $(resp) {
        if (resp == null || resp.status_code != http_status.OK) {
            why = "status {resp != null ? int(resp.status_code) : 0}: {resp != null ? string(resp.body) : ""}"
            return
        }
        var err = ""
        var js = read_json(string(resp.body), err)
        reply = to_lower(js?["choices"]?[0]?["message"]?["content"] ?? "")
        let served = js?["model"] ?? ""
        if (served != model) {
            why = "answered by '{served}'"
        }
        unsafe {
            delete js
        }
    }
    return reply
}

// both models asked at once, a thread each; the count of captions that name the cats
def private both_at_once(base_url, uri : string) : int {
    var named = 0
    with_stream() $(var jobs : Stream?) {
        var ask = (base = base_url, uri = uri)
        jobs |> push_archive(ask)
        jobs |> push_archive(ask)
        with_atomic32() $(good) {
            with_job_status(2) $(done) {
                for (k in range(2)) {
                    new_thread() @() {
                        jobs |> pop_archive() $(var job : tuple<base : string; uri : string>) {
                            var why = ""
                            let reply = caption(job.base, k == 0 ? "gemma" : "qwen", job.uri, why)
                            if (empty(why) && find(reply, "cat") >= 0) {
                                good |> inc
                            }
                        }
                        jobs |> release
                        done |> notify_and_release
                    }
                }
                done |> join
            }
            named = good |> get
        }
    }
    return named
}

[test(description = "two vision models each caption the photo through their own encoder, singly and at once, an unserved id is a 404, and a streamed reply says what its picture's encode took", timeout = 1200)]
def test_two_vision_models_serve_at_once(t : T?) {
    var inscope files <- [for (f in [GEMMA, GEMMA_MM, QWEN, QWEN_MM, CATS]); path_join(models_dir(), f)]
    return if (model_missing(t, files))
    let uri = image_data_uri(path_join(models_dir(), CATS))
    with_two_vision_models(MULTI_PORT) $(base_url) {
        t |> run("each model captions the photo through its own encoder, and an id no slot carries is a 404") @(t : T?) {
            for (model in ["gemma", "qwen"]) {
                var why = ""
                let reply = caption(base_url, model, uri, why)
                t |> equal(why, "", "{model} answered")
                t |> success(find(reply, "cat") >= 0, "{model} calls the cats cats: '{reply}'")
            }
            var why = ""
            caption(base_url, "nobody", uri, why)
            t |> success(find(why, "status 404") >= 0, "an id no slot carries: {why}")
        }
        t |> run("a streamed reply ends on the time its picture took the encoder, and one with no picture on none") @(t : T?) {
            for (pictured in [true, false]) {
                var req = ChatCompletionRequest(model = "gemma", greedy = true, max_tokens = 8, chat_template_kwargs = "\{\"enable_thinking\":false}",
                    stream_options = StreamOptions(include_usage = true), messages <- [ChatMessage(role = "user", content = "What animals are in this picture?", image_url = pictured ? uri : "")])
                req.cache_prompt = "false"
                let done <- chat_stream(openai_client("{base_url}/v1"), req) $(_delta) {
                }
                t |> success(done.ok && done.timings.ttft_ms > 0.0, "the stream ended on its timings ({done.error.message})")
                t |> equal(done.timings.encode_ms > 0.0, pictured, "{done.timings.encode_ms} ms of them the encoder's")
                delete req
            }
        }
        t |> run("both models caption the photo when asked at once") @(t : T?) {
            t |> equal(both_at_once(base_url, uri), 2, "gemma and qwen each named the cats")
        }
    }
}

let CPU_ARMS_PORT = 18240   //! the cpu slots' arms boot; 18230-18237 belong to test_openai_server.das
let E2B_BOOT = "gemma-4-E2B-it-Q4_K_M.gguf"   //! the boot slot's file
let E2B_RUNTIME = "gemma-4-E2B-it-Q4_0.gguf"   //! the runtime load's: one slot a file
let E2B_DRAFTER = "drafters/gemma-4-E2B-it-dflash2-GGUF/gemma-4-E2B-it-dflash2-Q8_0.gguf"

//! A `backend = "cpu"` slot takes the CPU home with everything attached to it, beside an engine under the Metal mode: the
//! boot slot's vision arm (`set_model_vision`) and block drafter, a runtime load's vision arm (`/v1/models/load`), and the
//! media worker's load and encode of both arms. Each slot captions the photo, and the boot leaves no Metal object.
[test(description = "a cpu slot's vision arm - at boot and at a runtime load - its block drafter and the media worker's encodes load and run on the CPU home under a Metal-mode engine, leaving no Metal object", timeout = 2400)]
def test_cpu_slot_arms_on_the_cpu_home(t : T?) {
    var inscope files <- [for (f in [E2B_BOOT, E2B_RUNTIME, GEMMA_MM, E2B_DRAFTER, CATS]); path_join(models_dir(), f)]
    return if (model_missing(t, files))
    if (metal_objects_live() < 0l) {
        t |> skip("no Metal driver in this build: the CPU home is the only home")
        return
    }
    let image_was = env_value_of("DASLLAMA_IMAGE")
    set_env_variable("DASLLAMA_IMAGE", "0")   // the contexts read it at their start: no image beside the stocked models
    let before = metal_objects_live()
    let mm = path_join(models_dir(), GEMMA_MM)
    let boot_path = path_join(models_dir(), E2B_BOOT)
    let drafter = path_join(models_dir(), E2B_DRAFTER)
    with_job_status(1) $(finished) {
        new_thread() <| @capture(= finished, = mm, = boot_path, = drafter) {
            set_metal_mode(MetalMode.required)   // the engine's mode: every GPU slot would serve on Metal
            var m <- slot_load_model(boot_path, QuantMode.q8, "cpu")
            add_model(m, "boot", SlotOpts(backend = "cpu", drafter = drafter), boot_path)
            set_model_vision("boot", mm)
            set_default_max_tokens(32l)
            run_server(CPU_ARMS_PORT, max_streams = 1l)   // blocks until POST /shutdown
            finished |> notify_and_release
        }
        let ready = serve_clients(CPU_ARMS_PORT, 2400, "/v1/models") $(base_url) {
            let body = "\{\"path\":\"{path_join(models_dir(), E2B_RUNTIME)}\",\"id\":\"runtime\",\"backend\":\"cpu\",\"image_mmproj\":\"{mm}\",\"activate\":false}"
            var loaded = false
            POST("{base_url}/v1/models/load", body) $(resp) {
                if (resp != null && resp.status_code == http_status.OK) {
                    peek(resp.body) $(answer) {
                        loaded = find(answer, "\"tower_note\":\"\"") >= 0
                    }
                }
            }
            t |> success(loaded, "the runtime load of a cpu slot armed its vision")
            let uri = image_data_uri(path_join(models_dir(), CATS))
            for (model in ["boot", "runtime"]) {
                var why = ""
                let reply = caption(base_url, model, uri, why)
                t |> success(empty(why) && find(reply, "cat") >= 0, "{model} captions the photo: '{reply}' {why}")
            }
            t |> equal(metal_objects_live() - before, 0l, "the cpu slots and their arms put no object on Metal")
        }
        finished |> join
        t |> success(ready, "the cpu slots' boot served")
    }
    set_env_variable("DASLLAMA_IMAGE", image_was)
}
