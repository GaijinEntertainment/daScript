options gen2
options persistent_heap   // the server thread loads/frees a multi-GB model once; explicit deletes below
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options fast_math = true  // ggml-parity FP laxity — this is an inference tool test, not the bit-exact suite
options _dasllama_internal = true

require dastest/testing_boost public
require _server_rig                                     // serve_clients (sibling)
require openai_server                                   // the server: OpenAiServer + set_model + run_server (sibling)
require dasllama/dasllama                               // load_model / QuantMode / embed
require daslib/jobque_boost                             // with_job_status (server-thread lifecycle)
require daslib/json_boost                               // read_json / from_JV
require daslib/fio                                      // get_env_variable / stat / path_join / sleep / base_name
require daslib/toml                                     // read_toml: POST /config round-trip check
require math                                            // sqrt
require strings                                         // find (control-page content-type/body checks)
require daslib/utf8_utils                               // is_utf8_string_valid: a sanitized tool call's name and arguments
require daslib/strings_boost                            // split: the SSE body into its data lines
require daslib/env_registry                             // env_value_of: the stress cell's saved DASLLAMA_GC_STRESS
require serving_knobs                                   // vulkan_serving_want: the GPU slot's want (sibling)
require dasllama/dasllama_common                        // kq_plane_pair, KqFmt: the planes a slot holds
require dasllama/dasllama_gpu_resident                  // moe_gpu_resident_serves: what the card serves
require daslib/enum_trait                               // for (f in type<KqFmt>): every format's plane pair
require dasllama/dasllama_scheduler                     // PendingReq, submit: a request queued on a slot's scheduler

// End-to-end conformance for the OpenAI-compatible server: spin it up on its own thread (a separate
// context — so the model loads INSIDE that thread, since g_model is a per-context module global),
// then drive /v1/models, /v1/embeddings and /v1/chat/completions over the real dashv HTTP client.
// Model-gated (tinyllama-1.1b-chat-v1.0.Q8_0.gguf; the preserve_thinking cell Qwen3-0.6B-Q8_0; the recurrent-checkpoint
// cells Qwen3.5-0.8B-Q8_0; the held-engine cell also skips on a box that runs its embeddings forward in under 400 ms)
// + JIT-only, so it's a real regression locally and a clean skip in CI (no GGUF). A model_missing cell also skips on an
// incomplete split and above the model tier unless DASLLAMA_PARITY_FULL=1. The collection cells boot main.das
// as a child and also skip where main.das is not beside this file or the child's config cannot be written.
// Lives here (not modules/dasLLAMA/tests/) because a require path can't contain the '-' in "dasllama-server":
// a require_module_name is NAME tokens joined by / . % .. — so hyphenated-dir tools keep tests in-dir
// and require the sibling module by BARE name (same convention as detect-dupe / find-dupe / mcp).

let TEST_PORT = 18099
// POST /config target; under the platform temp dir so a mid-test failure leaves no stray file
// in the repo. Module-level let evaluates per context, but the temp dir is stable — both agree.
def private test_save_path() : string {
    var err = ""
    let d = temp_directory(err)
    return path_join(empty(d) ? "/tmp" : d, "dasllama_test_config.toml")
}
let TEST_SAVE_PATH = test_save_path()

let MODEL_PATH = path_join(models_dir(), "tinyllama-1.1b-chat-v1.0.Q8_0.gguf")

// Response shapes we assert on (from_JV ignores the object/model/usage fields we don't check).
struct private EmbItem {
    embedding : array<float>
    index : int
}
struct private EmbResp {
    data : array<EmbItem>
}

def private l2(v : array<float>) : float {
    var s = 0.0
    for (x in v) {
        s += x * x
    }
    return sqrt(s)
}

//! two vectors within `tol` per component; a NaN on either side, or two lengths, read as outside every tolerance
def private vecs_close(a, b : array<float>; tol : float) : bool {
    if (length(a) != length(b)) {
        return false
    }
    for (x, y in a, b) {
        if (!(abs(x - y) <= tol)) {
            return false
        }
    }
    return true
}

def private vecs_equal(a, b : array<float>) : bool => vecs_close(a, b, 0.0)

// Start the server on a dedicated thread (model loaded in-thread), wait until it answers /v1/models,
// run the block, then POST /shutdown (flips the server context's stop flag) and join. `mode`
// arms the Metal pipeline in the server thread's context BEFORE the load (the --metal flag's
// engine effect — the != off backend pin must precede load_model).
def private with_llama_server(model_path : string; port : int; mode : MetalMode = MetalMode.off; page_rows : int64 = 64l; prefix_states : int64 = -1l; prefix_state_mb : int64 = 0l; slot_dir : string = ""; blk : block<(base_url : string) : void>) {
    with_job_status(1) $(finished) {
        new_thread() @() {
            set_metal_mode(mode)
            // the Metal-build CPU-prefill guard panics on an undeclared CPU prefill; the metal
            // arm keeps it ARMED — there it is the silent-GPU-fallback detector
            if (mode == MetalMode.off) {
                allow_cpu_prefill()
            }
            var m <- load_model(model_path, QuantMode.q8)
            set_model(m, "test-llm")
            set_default_max_tokens(4l)   // per-context global — exercised by the default-budget completion test
            set_stream_keepalive_ms(0l)   // every tick an empty delta on a streaming wire - the keep-alive cell counts them
            set_slot_save_path(slot_dir)   // per-context global, as main.das registers --slot-save-path
            // the /config surface as main.das registers it (per-context globals — set in-thread)
            var surf <- {
                "config" => JV((port = port, model = model_path, streams = 4)),
                "sources" => JV((port = "cli")),
                "authoritative" => JV(false),
                "config_path" => JV(""),
                "save_path" => JV(TEST_SAVE_PATH)
            }
            var sdoc = JV(surf)
            set_config_surface(write_json_compact(sdoc), TEST_SAVE_PATH, model_path)
            unsafe {
                delete sdoc
            }
            // blocks (with_job_que + tick loop) until POST /shutdown. The default page size takes the bare call: with any
            // explicit argument here, the bench cell followed by the held-engine cell dies on a SIGSEGV in the second
            // boot's first embeddings request - same values, fresh JIT, 1 MB stack alike - an open item of its own
            if (page_rows == 64l && prefix_states < 0l && prefix_state_mb == 0l) {
                run_server(port)
            } else {
                run_server(port, 4l, 32l, 0l, page_rows, 0l, KVDtype.f16, true, -1, -1, -1l, DEFAULT_BIND_HOST,
                           prefix_states < 0l ? PREFIX_STATES_AUTO : prefix_states, prefix_state_mb)
            }
            finished |> notify_and_release
        }
        let ready = serve_clients(port, 1200, "/v1/models", blk)   // up to ~2 min: a cold Vulkan load mints the device image first
        finished |> join
        assert(ready, "dasllama server became ready")
    }
}

[test(description = "a served tinyllama answers models, embeddings and chat requests across every endpoint cell", timeout = 1200)]
def test_openai_server(t : T?) {   // nolint:STYLE038 — one live server session per test: every endpoint assertion runs against that one boot
    t |> run("OpenAI server: models + embeddings + chat (needs tinyllama q8)") @(t : T?) {
        if (!jit_enabled()) {
            t |> skip("interpreted (dasLLAMA server test is JIT-only)")
            return
        }
        if (!stat(MODEL_PATH).is_valid) {
            t |> skip("{base_name(MODEL_PATH)} not present (set DASLLAMA_MODELS_DIR)")
            return
        }
        with_llama_server(MODEL_PATH, TEST_PORT) $(base_url) {
            // /v1/models
            GET("{base_url}/v1/models") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null, "models JSON parses")
                if (js != null) {
                    t |> equal(js?["object"] ?? "", "list")
                    unsafe {
                        delete js
                    }
                }
            }
            // GET / — the control page ships beside the server sources and serves as text/html
            GET("{base_url}/") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                t |> success(find(get_header(resp, "Content-Type"), "text/html") >= 0, "control page is text/html")
                t |> success(find(string(resp.body), "dasllama-server") >= 0, "control page body served")
            }
            // /v1/stats — identity fields the control page polls
            GET("{base_url}/v1/stats") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null, "stats JSON parses")
                if (js != null) {
                    t |> equal(js?["model"] ?? "", "test-llm")
                    t |> success((js?["ctx"] ?? 0l) > 0l, "stats reports ctx")
                    t |> success(!(js?["draining"] ?? true), "not draining while serving")
                    t |> success((js?["max_streams"] ?? 0l) > 0l, "stats reports max_streams")
                    unsafe {
                        delete js
                    }
                }
            }
            // /v1/images — the .dlim inventory surface (set_model registers no path, so the
            // slot reports an empty inventory; the SHAPE is what the page contracts on)
            GET("{base_url}/v1/images") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null, "images JSON parses")
                if (js != null) {
                    t |> equal(js?["baking"] ?? "?", "")
                    let ms = js?["models"]
                    t |> success(ms != null && ms is _array && length(ms as _array) == 1, "one slot listed")
                    if (ms != null && ms is _array && length(ms as _array) == 1) {
                        t |> equal((ms as _array)[0]?["model"] ?? "", "test-llm")
                    }
                    unsafe {
                        delete js
                    }
                }
            }
            // /bake — idle state; POST declines cleanly without a configured spawner
            GET("{base_url}/bake") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null && (js?["state"] ?? "") == "idle", "bake starts idle")
                unsafe {
                    delete js
                }
            }
            POST("{base_url}/bake", "\{}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
                t |> success(find(string(resp.body), "source-tree daslang") >= 0, "bake declines without a spawner")
            }
            // /v1/embeddings — single input: unit-normalized vector of the model's hidden dim
            POST("{base_url}/v1/embeddings", "\{\"input\":\"the quick brown fox\"}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null, "embeddings JSON parses")
                if (js != null) {
                    t |> equal(js?["object"] ?? "", "list")
                    let r = from_JV(js, type<EmbResp>)
                    t |> success(length(r.data) == 1, "one embedding returned")
                    if (length(r.data) == 1) {
                        t |> success(!empty(r.data[0].embedding), "embedding is non-empty")
                        t |> success(abs(l2(r.data[0].embedding) - 1.0) < 1.0e-4, "embedding is L2-normalized")
                    }
                    unsafe {
                        delete js
                    }
                }
            }
            // /v1/embeddings — batch: identical inputs give identical vectors (deterministic), distinct differ
            POST("{base_url}/v1/embeddings",
                 "\{\"input\":[\"hello world\",\"a different sentence\",\"hello world\"]}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                if (js != null) {
                    let r = from_JV(js, type<EmbResp>)
                    t |> success(length(r.data) == 3, "three embeddings returned")
                    if (length(r.data) == 3) {
                        t |> success(vecs_equal(r.data[0].embedding, r.data[2].embedding),
                                     "identical inputs -> identical vectors")
                        t |> success(!vecs_equal(r.data[0].embedding, r.data[1].embedding),
                                     "distinct inputs -> distinct vectors")
                    }
                    unsafe {
                        delete js
                    }
                }
            }
            // /v1/embeddings - the pooling override and the Matryoshka cut: a chat model's file names no pooling, so
            // the default is the mean; "last" reads one row, a unit vector that differs from the mean's; "dimensions"
            // keeps the leading components, renormalized; a pooling nobody defines is refused
            var mean_vec : array<float>
            POST("{base_url}/v1/embeddings", "\{\"input\":\"the quick brown fox\",\"pooling\":\"mean\"}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                if (js != null) {
                    let r = from_JV(js, type<EmbResp>)
                    if (length(r.data) == 1) {
                        mean_vec := r.data[0].embedding
                    }
                    unsafe {
                        delete js
                    }
                }
            }
            POST("{base_url}/v1/embeddings", "\{\"input\":\"the quick brown fox\",\"pooling\":\"last\"}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                if (js != null) {
                    let r = from_JV(js, type<EmbResp>)
                    t |> success(length(r.data) == 1, "last-pooled: one embedding returned")
                    if (length(r.data) == 1) {
                        t |> success(abs(l2(r.data[0].embedding) - 1.0) < 1.0e-4, "last-pooled embedding is L2-normalized")
                        t |> success(!vecs_equal(r.data[0].embedding, mean_vec), "the last row's vector differs from the mean's")
                    }
                    unsafe {
                        delete js
                    }
                }
            }
            POST("{base_url}/v1/embeddings", "\{\"input\":\"the quick brown fox\",\"dimensions\":8}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                if (js != null) {
                    let r = from_JV(js, type<EmbResp>)
                    if (length(r.data) == 1) {
                        t |> equal(8, length(r.data[0].embedding), "dimensions=8 keeps eight components")
                        t |> success(abs(l2(r.data[0].embedding) - 1.0) < 1.0e-4, "the cut vector is renormalized")
                        var lead <- [for (i in range(8)); mean_vec[i]]
                        var ss = 0.0
                        for (x in lead) {
                            ss += x * x
                        }
                        let rn = 1.0 / sqrt(ss)
                        for (x in lead) {
                            x *= rn
                        }
                        t |> success(vecs_close(r.data[0].embedding, lead, 1.0e-5), "... and they are the full vector's leading components, renormalized")
                        delete lead
                    }
                    unsafe {
                        delete js
                    }
                }
            }
            POST("{base_url}/v1/embeddings", "\{\"input\":\"the quick brown fox\",\"pooling\":\"median\"}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST), "an unknown pooling is refused")
            }
            POST("{base_url}/v1/embeddings", "\{\"input\":\"the quick brown fox\",\"dimensions\":0}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST), "an explicit zero dimensions is refused, not read as absent")
            }
            POST("{base_url}/v1/embeddings", "\{\"input\":\"the quick brown fox\",\"dimensions\":1000000}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST), "dimensions past the model's width is refused")
            }
            POST("{base_url}/v1/embeddings", "\{\"input\":\"the quick brown fox\",\"pooling\":\"cls\"}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK), "the first-row read is a pooling")
                var err : string
                var js = read_json(string(resp.body), err)
                if (js != null) {
                    let r = from_JV(js, type<EmbResp>)
                    if (length(r.data) == 1) {
                        t |> success(!vecs_close(r.data[0].embedding, mean_vec, 1.0e-6), "... and a different vector from the mean read")
                    }
                    unsafe {
                        delete js
                    }
                }
            }
            delete mean_vec
            // /v1/chat/completions (non-streaming) — end-to-end generation smoke
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":\"Say hi.\"}],\"max_tokens\":8}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null, "chat JSON parses")
                if (js != null) {
                    t |> equal(js?["object"] ?? "", "chat.completion")
                    unsafe {
                        delete js
                    }
                }
            }
            // `stop`: the greedy counting reply read once, then its second half as a stop string ends the same request
            // where it begins, finish_reason "stop"; a `stop` of the wrong shape is a 400
            let count_msgs = "[\{\"role\":\"user\",\"content\":\"Count from one to ten in words.\"}]"
            var count_reply = ""
            POST("{base_url}/v1/chat/completions", "\{\"messages\":{count_msgs},\"max_tokens\":16}") $(resp) {
                var err : string
                var js = read_json(string(resp.body), err)
                if (js != null) {
                    count_reply = js?["choices"]?[0]?["message"]?["content"] ?? ""
                    unsafe {
                        delete js
                    }
                }
            }
            let cut = length(count_reply) / 2
            if (cut > 0 && ascii_only(count_reply)) {
                let stop_s = slice(count_reply, cut)
                POST("{base_url}/v1/chat/completions", "\{\"messages\":{count_msgs},\"max_tokens\":16,\"stop\":[{json_str(stop_s)}]}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.OK))
                    var err : string
                    var js = read_json(string(resp.body), err)
                    t |> success(js != null, "stop-string chat JSON parses")
                    if (js != null) {
                        to_log(LOG_INFO, "stop: reference {count_reply}\n")
                        to_log(LOG_INFO, "stop: stopped   {js?["choices"]?[0]?["message"]?["content"] ?? ""}\n")
                        t |> equal(slice(count_reply, 0, cut), js?["choices"]?[0]?["message"]?["content"] ?? "", "the reply ends where the stop string begins")
                        t |> equal("stop", js?["choices"]?[0]?["finish_reason"] ?? "", "... as a stop")
                        unsafe {
                            delete js
                        }
                    }
                }
            } else {
                t |> success(false, "the greedy counting reply gives no ASCII text to cut a stop string from: {count_reply}")
            }
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":\"Say hi.\"}],\"max_tokens\":4,\"stop\":5}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST), "a stop of the wrong shape is refused")
            }
            // the field's shapes: a bare string and the end token's own spelling are taken; an empty entry, a non-string entry,
            // more than STOP_MAX entries and an entry past STOP_MAX_BYTES are refused
            let hi_msgs = "[\{\"role\":\"user\",\"content\":\"Say hi.\"}]"
            t |> equal(int(http_status.OK), chat_status(base_url, "\{\"messages\":{hi_msgs},\"max_tokens\":2,\"stop\":\"zzzz\"}"), "a bare string stop")
            t |> equal(int(http_status.OK), chat_status(base_url, "\{\"messages\":{hi_msgs},\"max_tokens\":2,\"stop\":[\"</s>\"]}"), "a special token's spelling stops on its id")
            t |> equal(int(http_status.BAD_REQUEST), chat_status(base_url, "\{\"messages\":{hi_msgs},\"max_tokens\":2,\"stop\":[\"\"]}"), "an empty entry")
            t |> equal(int(http_status.BAD_REQUEST), chat_status(base_url, "\{\"messages\":{hi_msgs},\"max_tokens\":2,\"stop\":[1]}"), "a non-string entry")
            t |> equal(int(http_status.BAD_REQUEST), chat_status(base_url, "\{\"messages\":{hi_msgs},\"max_tokens\":2,\"stop\":[\"a\",\"b\",\"c\",\"d\",\"e\",\"f\",\"g\",\"h\",\"i\"]}"), "nine entries")
            let long_stop = build_string() $(var w) {
                for (_i in range(300)) {
                    w |> write("x")
                }
            }
            t |> equal(int(http_status.BAD_REQUEST), chat_status(base_url, "\{\"messages\":{hi_msgs},\"max_tokens\":2,\"stop\":[\"{long_stop}\"]}"), "an entry past the byte cap")
            // `stop` on the completions route: the counting prompt's second half ends the text where it begins
            let count_prompt = "Count from one to ten in words:"
            let compl_full = compl_text(base_url, "\{\"prompt\":{json_str(count_prompt)},\"max_tokens\":16}")
            let ccut = length(compl_full) / 2
            if (ccut > 0 && ascii_only(compl_full)) {
                let got = compl_text(base_url, "\{\"prompt\":{json_str(count_prompt)},\"max_tokens\":16,\"stop\":[{json_str(slice(compl_full, ccut))}]}")
                to_log(LOG_INFO, "completions stop: reference {compl_full}\n")
                to_log(LOG_INFO, "completions stop: stopped   {got}\n")
                t |> equal(slice(compl_full, 0, ccut), got, "a completion ends where its stop string begins")
            } else {
                t |> success(false, "the greedy completion gives no ASCII text to cut a stop string from: {compl_full}")
            }
            // a streaming completion gets the empty keep-alive chunk a chat stream gets (the window is 0 here)
            let compl_keepalives = stream_compl_keepalives(base_url, "\{\"prompt\":\"Say hi.\",\"max_tokens\":6,\"stream\":true}")
            t |> success(compl_keepalives > 0, "a completions stream gets empty keep-alive chunks ({compl_keepalives})")
            // an embeddings input past the model's context is refused, not cut
            let long_input = build_string() $(var w) {
                for (i in range(1200)) {
                    w |> write("word{i} ")
                }
            }
            POST("{base_url}/v1/embeddings", "\{\"input\":{json_str(long_input)}}") $(resp) {
                t |> equal(int(http_status.BAD_REQUEST), int(resp.status_code), "an input past the context is a 400")
            }
            // two user messages in a row are two user turns: the prompt grows by the first one's tokens, where a renderer
            // that kept one pending user turn dropped it
            let note = "The house note: it is Friday, the kitchen light is on, the bedroom lights are off, the garden sprinkler is running, and the guests arrive at seven."
            let lone = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"user\",\"content\":\"Say hi.\"}],\"max_tokens\":1}")
            let pair = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"user\",\"content\":\"{note}\"},\{\"role\":\"user\",\"content\":\"Say hi.\"}],\"max_tokens\":1}")
            t |> success(pair.prompt >= lone.prompt + 24, "a user message ahead of the last one renders as its own turn ({pair.prompt} prompt tokens against {lone.prompt} alone)")
            // a streaming reply gets an empty delta whenever it stays silent past the keep-alive window (0 here: one a
            // tick), tools or no tools; a client with a no-bytes timeout survives a long prefill on them
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":\"Say hi.\"}],\"max_tokens\":6,\"stream\":true}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var keepalives = 0
                var content_chunks = 0
                var finished = false
                for (line in split(string(resp.body), "\n")) {
                    continue if (!starts_with(line, "data: ") || line == "data: [DONE]")
                    var err : string
                    var js = read_json(slice(line, 6), err)
                    continue if (js == null)
                    let finish = js?["choices"]?[0]?["finish_reason"] ?? ""
                    let content = js?["choices"]?[0]?["delta"]?["content"] ?? ""
                    let role = js?["choices"]?[0]?["delta"]?["role"] ?? ""
                    if (!empty(finish)) {
                        finished = true
                    } elif (!empty(content)) {
                        content_chunks ++
                    } elif (empty(role)) {
                        keepalives ++   // neither the opening role nor content nor a finish: the empty keep-alive delta
                    }
                    unsafe {
                        delete js
                    }
                }
                t |> success(content_chunks > 0, "the stream carried content ({content_chunks} chunks)")
                t |> success(finished, "... and a finish")
                t |> success(keepalives > 0, "a plain stream gets empty keep-alive deltas ({keepalives})")
            }
            // /v1/completions WITHOUT max_tokens — the configured default budget applies (4 in this
            // harness; llm-cli-style clients omit the field, raw completions run to the budget)
            POST("{base_url}/v1/completions", "\{\"prompt\":\"Once\"}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null, "default-budget completion JSON parses")
                if (js != null) {
                    t |> equal(int(js?["usage"]?["completion_tokens"] ?? 0l), 4)
                    unsafe {
                        delete js
                    }
                }
            }
            // content-parts array form (what pi/opencode send even for pure text): the text
            // must reach the prompt — an empty-parse would render a near-empty user turn
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":[\{\"type\":\"text\",\"text\":\"Please repeat the word strawberry twenty times, then count the letters in it, then explain why.\"}]}],\"max_tokens\":4}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null, "parts-form chat JSON parses")
                if (js != null) {
                    t |> success(int(js?["usage"]?["prompt_tokens"] ?? 0l) > 40, "parts text reached the prompt")
                    unsafe {
                        delete js
                    }
                }
            }
            // tools on a template with no tool format (TinyLlama resolves Zephyr) — honest 400
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":\"hi\"}],\"tools\":[\{\"type\":\"function\",\"function\":\{\"name\":\"f\"}}]}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
            }
            // response_format json_schema + strict: the reply is sampled through the schema's grammar, so it
            // parses and carries the required key whatever the model would have said
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":\"How many legs does a dog have? Answer in JSON.\"}],\"max_tokens\":32," +
                 "\"response_format\":\{\"type\":\"json_schema\",\"json_schema\":\{\"name\":\"legs\",\"strict\":true,\"schema\":" +
                 "\{\"type\":\"object\",\"properties\":\{\"answer\":\{\"type\":\"integer\",\"minimum\":0,\"maximum\":99}},\"required\":[\"answer\"],\"additionalProperties\":false}}}}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null, "json_schema chat JSON parses")
                if (js != null) {
                    let content = js?["choices"]?[0]?["message"]?["content"] ?? ""
                    t |> equal(js?["choices"]?[0]?["finish_reason"] ?? "", "stop", "the grammar completes the object within the budget: {content}")
                    var cerr : string
                    var cj = read_json(content, cerr)
                    t |> success(cj != null && cj.value is _object, "the reply is a JSON object: {content}")
                    if (cj != null) {
                        let a = cj?["answer"]
                        t |> success(a != null && (a.value is _longint || a.value is _number), "... with the required integer key: {content}")
                        unsafe {
                            delete cj
                        }
                    }
                    unsafe {
                        delete js
                    }
                }
            }
            // response_format json_object: the reply is one JSON object, closed within the budget
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":\"Reply with the JSON object \{\\\"ok\\\": true\} and nothing else.\"}],\"max_tokens\":64,\"response_format\":\{\"type\":\"json_object\"}}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null, "json_object chat JSON parses")
                if (js != null) {
                    let content = js?["choices"]?[0]?["message"]?["content"] ?? ""
                    t |> equal(js?["choices"]?[0]?["finish_reason"] ?? "", "stop", "the object closes within the budget: {content}")
                    var cerr : string
                    var cj = read_json(content, cerr)
                    t |> success(cj != null && cj.value is _object, "the reply is a JSON object: {content}")
                    unsafe {
                        delete cj
                        delete js
                    }
                }
            }
            // the constraint fields' refusals: an unknown response_format type, and a forced tool call with no tools
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":\"hi\"}],\"response_format\":\{\"type\":\"xml\"}}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
                t |> success(find(string(resp.body), "response_format.type") >= 0, "the refusal names the field")
            }
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":\"hi\"}],\"tool_choice\":\"required\"}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
                t |> success(find(string(resp.body), "declares no tools") >= 0, "the refusal says why")
            }
            // an image_url part on a slot with NO vision arm: a named 400, never a silent drop
            let one_img = "\{\"role\":\"user\",\"content\":[\{\"type\":\"image_url\",\"image_url\":\{\"url\":\"data:image/png;base64,AAAA\"}},\{\"type\":\"text\",\"text\":\"what is this\"}]}"
            POST("{base_url}/v1/chat/completions", "\{\"messages\":[{one_img}]}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
                t |> success(find(string(resp.body), "no vision arm") >= 0, "the 400 names the missing vision arm")
            }
            // two images on a TEXT-ONLY slot: the missing arm is the more useful error, so it
            // outranks the count (the one-image rule is pinned on the ARMED slot in the vision test)
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":[\{\"type\":\"image_url\",\"image_url\":\{\"url\":\"data:image/png;base64,AAAA\"}},\{\"type\":\"image_url\",\"image_url\":\{\"url\":\"data:image/png;base64,BBBB\"}}]}]}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
                t |> success(find(string(resp.body), "no vision arm") >= 0, "the missing arm outranks the image count")
            }
            // an input_audio part on a slot with NO audio arm: same named-400 contract as vision
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":[\{\"type\":\"input_audio\",\"input_audio\":\{\"data\":\"AAAA\",\"format\":\"wav\"}},\{\"type\":\"text\",\"text\":\"what is said\"}]}]}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
                t |> success(find(string(resp.body), "no audio arm") >= 0, "the 400 names the missing audio arm")
            }
            // an image AND audio in one message: a request may carry both, so the refusal here is the missing arm
            POST("{base_url}/v1/chat/completions", "\{\"messages\":[\{\"role\":\"user\",\"content\":[\{\"type\":\"image_url\",\"image_url\":\{\"url\":\"data:image/png;base64,AAAA\"}},\{\"type\":\"input_audio\",\"input_audio\":\{\"data\":\"AAAA\",\"format\":\"wav\"}}]}]}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
                t |> success(find(string(resp.body), " arm ") >= 0, "the 400 names a missing arm")
            }
            // /v1/stats declares the arms the page reads: the vision/audio flags and the thinking default
            GET("{base_url}/v1/stats") $(resp) {
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null && !(js?["vision"] ?? true), "stats reports no vision arm for a text-only slot")
                t |> success(js != null && !(js?["audio"] ?? true), "stats reports no audio arm for a text-only slot")
                // the VALUE, not just presence: tinyllama neither defaults to thinking nor has the
                // reply markers in its vocab, so a true here means the vocab gate fell off
                t |> success(js != null && js?["thinking_default"] != null, "stats declares the family thinking default")
                t |> success(js != null && !(js?["thinking_default"] ?? true), "the declared default is OFF for this family")
                if (js != null) {
                    unsafe {
                        delete js
                    }
                }
            }
            // unknown endpoint hits the ANY("*") catch-all: logged server-side, OpenAI-shaped 404 back
            POST("{base_url}/v1/responses", "\{\"input\":\"hi\"}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.NOT_FOUND))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null && js?["error"] != null, "404 body is an OpenAI error object")
                if (js != null) {
                    unsafe {
                        delete js
                    }
                }
            }
            // prefix-cache round trip: a >1-page completion donates its pages at reap; the SAME
            // prompt re-sent attaches them without prefill (the TTFT-collapse demo's backing)
            var long_prompt = ""
            for (_i in range(12)) {
                long_prompt += "The quick brown fox jumps over the lazy dog. "
            }
            let cache_body = "\{\"prompt\":\"{long_prompt}\",\"max_tokens\":4}"
            POST("{base_url}/v1/completions", cache_body) $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
            }
            POST("{base_url}/v1/completions", cache_body) $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
            }
            GET("{base_url}/v1/stats") $(resp) {
                var err : string
                var js = read_json(string(resp.body), err)
                if (js != null) {
                    t |> success((js?["cached_tokens"] ?? 0l) > 0l, "re-sent prompt hit the prefix cache")
                    unsafe {
                        delete js
                    }
                }
            }
            let compl_off = compl_usage(base_url, "\{\"prompt\":\"{long_prompt}\",\"max_tokens\":4,\"cache_prompt\":false}")
            t |> equal(compl_off.cached, 0, "/v1/completions: cache_prompt false attaches nothing of its {compl_off.prompt} prompt tokens")
            let compl_on = compl_usage(base_url, cache_body)
            t |> success(compl_on.cached > 0, "control: the same completion without the field attaches ({compl_on.cached} of {compl_on.prompt})")
            let chat_long = "\{\"messages\":[\{\"role\":\"user\",\"content\":\"{long_prompt}\"}],\"max_tokens\":2"
            let chat_first = chat_usage(base_url, "{chat_long}}")
            let chat_off = chat_usage(base_url, "{chat_long},\"cache_prompt\":false}")
            let chat_on = chat_usage(base_url, "{chat_long}}")
            t |> success(chat_first.prompt > 0, "the chat that fills the cache answered ({chat_first.prompt} prompt tokens)")
            t |> equal(chat_off.cached, 0, "/v1/chat/completions: cache_prompt false attaches nothing of its {chat_off.prompt} prompt tokens")
            t |> success(chat_on.cached > 0, "control: the same chat without the field attaches ({chat_on.cached} of {chat_on.prompt})")
            // GET /config — launcher-registered surface + live status (model picker, gpu badge)
            GET("{base_url}/config") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null, "config JSON parses")
                if (js != null) {
                    t |> equal(js?["surface"]?["config"]?["port"] ?? 0l, int64(TEST_PORT))
                    t |> equal(js?["surface"]?["sources"]?["port"] ?? "", "cli")
                    t |> success(js?["status"]?["gpu"] != null, "gpu status object present")
                    t |> success(find(string(resp.body), "model_files") >= 0, "model files enumerated")
                    unsafe {
                        delete js
                    }
                }
            }
            // POST /config — validated body writes an authoritative TOML to the registered path
            POST("{base_url}/config", "\{\"model\":\"m.gguf\",\"port\":8123,\"mtp\":true,\"mtp_calls_only\":true,\"gpu\":\"vulkan\",\"image_mmproj\":\"mm.gguf\",\"audio_mmproj\":\"am.gguf\",\"tts_voices_dir\":\"voices\",\"chunk_idle\":1024}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                t |> success(find(string(resp.body), "restart_required") >= 0, "save response flags restart")
            }
            {
                let saved = fread(TEST_SAVE_PATH)
                t |> success(!empty(saved), "saved config readable")
                var terr : string
                var troot = read_toml(saved, terr)
                t |> success(troot != null, "saved config re-parses as TOML")
                if (troot != null) {
                    t |> success(troot?["authoritative"] ?? false, "saved config is authoritative")
                    t |> equal(troot?["port"] ?? 0l, 8123l)
                    t |> equal(troot?["model"] ?? "", "m.gguf")
                    t |> success(troot?["mtp"] ?? false, "bool key round-trips")
                    t |> success(troot?["mtp_calls_only"] ?? false, "the tool-call policy is a key the save takes")
                    t |> equal(troot?["image_mmproj"] ?? "", "mm.gguf")   // a save must not eat the vision arm
                    t |> equal(troot?["audio_mmproj"] ?? "", "am.gguf")   // nor the audio arm
                    t |> equal(troot?["tts_voices_dir"] ?? "", "voices")   // every key the page's field list carries is a key the save takes
                    t |> equal(troot?["chunk_idle"] ?? 0l, 1024l)
                    unsafe {
                        delete troot
                    }
                }
                remove(TEST_SAVE_PATH)
            }
            // POST /config validation — unknown keys and wrong types are honest 400s
            GET("{base_url}/v1/chat/completions") $(resp) {   // a known path under a method it does not take is no route
                t |> equal(int(resp.status_code), int(http_status.NOT_FOUND))
            }
            POST("{base_url}/config", "\{\"bogus\":1}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
            }
            POST("{base_url}/config", "\{\"port\":\"eight\"}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
            }
            // operator-route CSRF gate: a cross-site Origin is refused, and a spoofed non-loopback
            // Host is refused header-less (the DNS-rebinding defense — Origin==Host alone would pass)
            with_http_request() $(var req) {
                req.method = http_method.POST
                req.url := "{base_url}/config"
                set_header(req, "Origin", "http://evil.example")
                req.body := "\{\"port\":8123}"
                request(req) $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.FORBIDDEN), "cross-site /config refused")
                }
            }
            with_http_request() $(var req) {
                req.method = http_method.POST
                req.url := "{base_url}/config"
                set_header(req, "Host", "evil.example:{TEST_PORT}")
                req.body := "\{\"port\":8123}"
                request(req) $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.FORBIDDEN), "rebound non-loopback Host refused")
                }
            }
            // /v1/streams — finished chat streams linger ~10 s with counters + text tails
            GET("{base_url}/v1/streams") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null, "streams JSON parses")
                if (js != null) {
                    t |> success((js?["max_streams"] ?? 0l) > 0l, "streams reports max_streams")
                    var saw_finished = false
                    var saw_tail = false
                    if (js?["streams"] != null && ((js?["streams"]).value is _array)) {
                        for (e in ((js?["streams"]).value as _array)) {
                            if ((e?["state"] ?? "") == "finished") {
                                saw_finished = true
                                saw_tail = saw_tail || ((e?["n_gen"] ?? 0l) > 0l && !empty(e?["gen_tail"] ?? ""))
                            }
                        }
                    }
                    t |> success(saw_finished, "finished streams linger on the poll surface")
                    t |> success(saw_tail, "a finished stream carries generated text tail")
                    var cache_rows = 0l
                    var cache_hit = false
                    var cache_preview = false
                    if (js?["cache"] != null && ((js?["cache"]).value is _array)) {
                        for (e in ((js?["cache"]).value as _array)) {
                            cache_rows ++
                            cache_hit = cache_hit || (e?["hits"] ?? 0l) > 0l
                            cache_preview = cache_preview || !empty(e?["preview"] ?? "")
                        }
                    }
                    t |> success(cache_rows > 0l, "prefix-cache chains surfaced")
                    t |> success(cache_hit, "a cache chain records its hit")
                    t |> success(cache_preview, "a cache chain carries a detokenized preview")
                    t |> success(js?["asr"] != null && ((js?["asr"]).value is _array), "asr job array present (empty without --asr)")
                    unsafe {
                        delete js
                    }
                }
            }
            // /v1/stats S2 depth — after real work went through the scheduler
            GET("{base_url}/v1/stats") $(resp) {
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null, "stats JSON parses (post-work)")
                if (js != null) {
                    t |> success((js?["prefill_tokens"] ?? 0l) > 0l, "prefill tokens counted")
                    t |> success((js?["weights_bytes"] ?? 0l) > 100000000l, "weights bytes reported")
                    t |> success((js?["kv_bytes"] ?? 0l) > 0l, "kv pool bytes reported")
                    t |> success((js?["ttft_avg_ms"] ?? 0.0lf) > 0.0lf, "ttft aggregate reported")
                    t |> success(!empty(js?["hardware"] ?? ""), "hardware line composed")
                    t |> equal(js?["asr_done_jobs"] ?? -1l, 0l)
                    unsafe {
                        delete js
                    }
                }
            }
            // POST /cache/drop - the finished turns' donated pages leave the prompt cache on an idle server, the model stays
            var held_pages = -1l
            GET("{base_url}/v1/stats") $(resp) {
                var err : string
                var js = read_json(string(resp.body), err)
                held_pages = js?["prefix_pages"] ?? -1l
                unsafe {
                    delete js
                }
            }
            t |> success(held_pages > 0l, "the finished turns left pages in the prompt cache (held {held_pages})")
            POST("{base_url}/cache/drop", "") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK), "an idle server drops its prompt cache")
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null && (js?["ok"] ?? false), "the drop answers ok")
                t |> equal(js?["pages_dropped"] ?? -1l, held_pages, "the drop reports the pages the stats held")
                unsafe {
                    delete js
                }
            }
            GET("{base_url}/v1/stats") $(resp) {
                var err : string
                var js = read_json(string(resp.body), err)
                t |> equal(js?["prefix_pages"] ?? -1l, 0l, "the prompt cache is empty after the drop")
                unsafe {
                    delete js
                }
            }
            POST("{base_url}/v1/chat/completions", "\{\"messages\":[\{\"role\":\"user\",\"content\":\"hi\"}],\"max_tokens\":4}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK), "the server serves on after the drop")
            }
            POST("{base_url}/slots/0?action=save", "\{\"filename\":\"a.bin\"}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.NOT_IMPLEMENTED), "a slot route with no --slot-save-path answers 501: {resp.body}")
            }
            POST("{base_url}/v1/models/unload", "\{\"model\":\"test-llm\"}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST), "unloading the default is refused")
            }
            // a load that panics inside load_model answers 400, not a dead server (the next cell
            // proves the tick thread survived)
            var tderr = ""
            let td = temp_directory(tderr)
            let junk = to_generic_path(path_join(empty(td) ? "/tmp" : td, "dasllama_test_junk.gguf"))
            fwrite(junk, "not a gguf at all")
            POST("{base_url}/v1/models/load", "\{\"path\":\"{junk}\"}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST), "a corrupt GGUF load answers 400")
                t |> success(find(string(resp.body), "load failed") >= 0, "the 400 names the load failure")
            }
            GET("{base_url}/v1/models") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK), "the server serves on after a failed load")
            }
            POST("{base_url}/v1/models/load", "\{\"path\":\"{junk}\",\"backend\":\"gpu\"}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST), "an unknown backend value is refused, not auto-ed")
                t |> success(find(string(resp.body), "auto") >= 0, "the 400 names the accepted values")
            }
            POST("{base_url}/v1/models/load", "\{\"path\":\"{junk}\",\"quant\":\"q3_banana\"}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST), "an unknown quant value is refused, not q8-ed")
                t |> success(find(string(resp.body), "not known") >= 0, "the 400 names the quant rejection")
            }
            POST("{base_url}/v1/models/load", "\{\"path\":\"{junk}\",\"quant\":\"q4_k_m\"}") $(resp) {
                t |> success(find(string(resp.body), "not known") < 0, "a boot-legal quant spelling passes the route's validation")
            }
            // the runtime-model routes share /config's operator gate: a rebound Host is refused
            with_http_request() $(var req) {
                req.method = http_method.POST
                req.url := "{base_url}/v1/models/load"
                set_header(req, "Host", "evil.example:{TEST_PORT}")
                req.body := "\{\"path\":\"{junk}\"}"
                request(req) $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.FORBIDDEN), "rebound-Host /v1/models/load refused")
                }
            }
            with_http_request() $(var req) {
                req.method = http_method.POST
                req.url := "{base_url}/v1/models/activate"
                set_header(req, "Host", "evil.example:{TEST_PORT}")
                req.body := "\{\"model\":\"test-llm\"}"
                request(req) $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.FORBIDDEN), "rebound-Host /v1/models/activate refused")
                }
            }
            // runtime slot lifecycle: load a second model live (activate=false keeps the boot
            // slot default), route a completion to it BY NAME, then move the default onto it and
            // unload the BOOT slot — the branch where every index above the hole shifts down
            let smol = to_generic_path(path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf"))   // forward slashes: a backslash path dies inside the JSON body
            if (stat(smol).is_valid) {
                POST("{base_url}/v1/models/load", "\{\"path\":\"{smol}\",\"id\":\"smol-live\",\"activate\":false,\"ctx\":512}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.OK), "a live load answers 200")
                    t |> success(find(string(resp.body), "smol-live") >= 0, "the load echoes the new slot id")
                    t |> success(find(string(resp.body), "\"ctx\":512") >= 0, "the body ctx clamps the KV pool")
                }
                POST("{base_url}/v1/models/load", "\{\"path\":\"{smol}\",\"id\":\"smol-live\"}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.CONFLICT), "a taken id is a 409")
                }
                POST("{base_url}/v1/models/load", "\{\"path\":\"{smol}\",\"id\":\"smol-other\"}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.CONFLICT), "one slot per GGUF — a second id on the same file is a 409")
                    t |> success(find(string(resp.body), "smol-live") >= 0, "the 409 names the slot already serving the file")
                }
                POST("{base_url}/v1/completions", "\{\"model\":\"smol-live\",\"prompt\":\"The capital of France is\",\"max_tokens\":4}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.OK), "the runtime slot serves by name")
                }
                GET("{base_url}/v1/stats") $(resp) {
                    var err : string
                    var js = read_json(string(resp.body), err)
                    var boot_is_default = false
                    if (js != null && js?["models"] != null && ((js?["models"]).value is _array)) {
                        for (e in ((js?["models"]).value as _array)) {
                            if ((e?["name"] ?? "") == "test-llm") {
                                boot_is_default = e?["is_default"] ?? false
                            }
                        }
                    }
                    t |> success(boot_is_default, "activate=false leaves the boot slot default")
                    if (js != null) {
                        unsafe {
                            delete js
                        }
                    }
                }
                POST("{base_url}/v1/models/activate", "\{\"model\":\"smol-live\"}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.OK), "activate moves the default to the runtime slot")
                }
                POST("{base_url}/v1/models/unload", "\{\"model\":\"test-llm\"}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.OK), "the boot slot unloads once it is not default")
                }
                POST("{base_url}/v1/completions", "\{\"model\":\"smol-live\",\"prompt\":\"hi\",\"max_tokens\":2}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.OK), "the shifted-down slot still serves by name")
                }
                POST("{base_url}/v1/completions", "\{\"prompt\":\"hi\",\"max_tokens\":2}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.OK), "the model-less route follows the shifted default")
                }
                POST("{base_url}/v1/models/unload", "\{\"model\":\"smol-live\"}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST), "the shifted default still refuses to unload")
                }
                POST("{base_url}/v1/completions", "\{\"model\":\"test-llm\",\"prompt\":\"hi\",\"max_tokens\":2}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.NOT_FOUND), "the unloaded boot slot 404s")
                }
                // the tower probe panic is caught, not fatal
                POST("{base_url}/v1/models/load", "\{\"path\":\"{to_generic_path(MODEL_PATH)}\",\"id\":\"boot-back\",\"activate\":false,\"ctx\":512,\"image_mmproj\":\"{junk}\"}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.OK), "a load with a corrupt mmproj still loads the model")
                    t |> success(find(string(resp.body), "\"tower_note\":\"\"") < 0 && find(string(resp.body), "tower_note") >= 0,
                                 "the tower_note carries the arm failure")
                }
                POST("{base_url}/v1/completions", "\{\"model\":\"boot-back\",\"prompt\":\"hi\",\"max_tokens\":2}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.OK), "the text-only degraded slot serves")
                }
            } else {
                t |> success(true, "skipped the runtime-load cells: SmolLM2-135M not present")
            }
            remove(junk)
            // POST /restart — LAST in the block: the server starts draining after this. The exit-4
            // half of the contract lives in main.das + utils/watchdog (not exercisable here).
            POST("{base_url}/restart", "") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                t |> success(find(string(resp.body), "\"restarting\":true") >= 0, "restart response flags restarting")
            }
        }
    }
}

//! `s` as a quoted JSON string literal, every byte escaped as JSON wants it
def private json_str(s : string) : string {
    var sj = JV(s)
    let lit = write_json_compact(sj)
    unsafe {
        delete sj
    }
    return lit
}

//! true when every byte of `s` is ASCII, so any byte index is a character boundary
def private ascii_only(s : string) : bool {
    var ascii = true
    peek_data(s) $(d) {
        for (b in d) {
            ascii = ascii && int(b) < 128
        }
    }
    return ascii
}

let TEST_PORT_PRESERVE = 18190   // 18140-18141 are the bench and catalog cells', 18150-18157 test_openai_server_mtp.das's
let QWEN3_PATH = path_join(models_dir(), "Qwen3-0.6B-Q8_0.gguf")

[test(description = "preserve_thinking replays the think block so the next turn attaches the whole first exchange off the prefix cache", timeout = 1200)]
def test_openai_server_preserve_thinking(t : T?) {
    t |> run("preserve_thinking replays the think block, so the next turn attaches the whole first exchange off the prefix cache (needs Qwen3-0.6B q8)") @(t : T?) {
        if (!jit_enabled()) {
            t |> skip("interpreted (dasLLAMA server test is JIT-only)")
            return
        }
        if (!stat(QWEN3_PATH).is_valid) {
            t |> skip("{base_name(QWEN3_PATH)} not present (set DASLLAMA_MODELS_DIR)")
            return
        }
        // pages of 8 rows, so a divergence inside the first prompt and a match through the whole exchange land on different pages
        with_llama_server(QWEN3_PATH, TEST_PORT_PRESERVE, MetalMode.off, 8l) $(base_url) {
            let sys = "You are a terse assistant. Answer with the words asked for and nothing else."
            let user1 = "Count from one to twelve in words, separated by commas."
            let head = "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"{user1}\"}"
            let first = chat_usage(base_url, "{head}],\"max_tokens\":24,\"chat_template_kwargs\":\{\"enable_thinking\":false}}")
            t |> success(first.prompt > 0 && first.completion > 0, "the first turn answered ({first.prompt} prompt, {first.completion} completion tokens): {first.reply}")
            // the same exchange replayed, then a second user turn: without preserve_thinking the replayed assistant turn
            // lacks the empty think block the generation prompt carried, so the match stops inside the first prompt
            let replay = "{head},\{\"role\":\"assistant\",\"content\":{json_str(first.reply)}},\{\"role\":\"user\",\"content\":\"And thirteen?\"}],\"max_tokens\":1"
            let plain = chat_usage(base_url, "{replay},\"chat_template_kwargs\":\{\"enable_thinking\":false}}")
            let kept = chat_usage(base_url, "{replay},\"chat_template_kwargs\":\{\"enable_thinking\":false,\"preserve_thinking\":true}}")
            to_log(LOG_INFO, "preserve_thinking: first prompt {first.prompt} + {first.completion} generated; cached without {plain.cached}, with {kept.cached}\n")
            t |> success(plain.cached >= 0 && plain.cached < first.prompt, "without preserve_thinking the cache hit stops inside the first prompt ({plain.cached} of {first.prompt})")
            t |> success(kept.cached >= first.prompt - 8, "with it the first prompt attaches whole, think block included ({kept.cached} of {first.prompt})")
            t |> success(kept.cached > plain.cached, "... more than the replay without it ({kept.cached} > {plain.cached})")
        }
    }
}

//! how many content deltas a streaming chat request puts on the wire
def private stream_content_chunks(base_url, body : string) : int =>
    stream_tally(base_url, body).n_content

//! how many empty keep-alive chunks a streaming completion puts on the wire
def private stream_compl_keepalives(base_url, body : string) : int {
    var n = 0
    POST("{base_url}/v1/completions", body) $(resp) {
        for (line in split(string(resp.body), "\n")) {
            continue if (!starts_with(line, "data: ") || line == "data: [DONE]")
            var err : string
            var js = read_json(slice(line, 6), err)
            continue if (js == null)
            if (empty(js?["choices"]?[0]?["text"] ?? "") && empty(js?["choices"]?[0]?["finish_reason"] ?? "")) {
                n ++
            }
            unsafe {
                delete js
            }
        }
    }
    return n
}

//! a chat request's status code
def private chat_status(base_url, body : string) : int {
    var status = 0
    POST("{base_url}/v1/chat/completions", body) $(resp) {
        status = int(resp.status_code)
    }
    return status
}

//! a buffered completion's text
def private compl_text(base_url, body : string) : string => compl_usage(base_url, body).text

//! a buffered completion's usage counts - prompt tokens and the prefix-cache hit - and its text
def private compl_usage(base_url, body : string) : tuple<prompt : int; cached : int; text : string> {
    var prompt = -1
    var cached = -1
    var text = ""
    POST("{base_url}/v1/completions", body) $(resp) {
        var err : string
        var js = read_json(string(resp.body), err)
        if (js != null) {
            prompt = int(js?["usage"]?["prompt_tokens"] ?? -1l)
            cached = int(js?["usage"]?["prompt_tokens_details"]?["cached_tokens"] ?? -1l)
            text = clone_string(js?["choices"]?[0]?["text"] ?? "")
            unsafe {
                delete js
            }
        }
    }
    return (prompt = prompt, cached = cached, text = text)
}

let TEST_PORT_CKPT = 18191   // beside 18190, the preserve_thinking boot
let QWEN35_PATH = path_join(models_dir(), "Qwen3.5-0.8B-Q8_0.gguf")

[test(description = "a recurrent model attaches each conversation's shared opening and then its own earlier turn, and a shared opening outlives other conversations' tails", timeout = 1200)]
def test_openai_server_recurrent_checkpoints(t : T?) {   // nolint:STYLE038 - one boot of the recurrent model, every checkpoint claim against it
    t |> run("a recurrent model: two conversations on one system prompt each attach its shared opening, then each attaches its own earlier turn (needs Qwen3.5-0.8B q8)") @(t : T?) {
        if (!jit_enabled()) {
            t |> skip("interpreted (dasLLAMA server test is JIT-only)")
            return
        }
        if (!stat(QWEN35_PATH).is_valid) {
            t |> skip("{base_name(QWEN35_PATH)} not present (set DASLLAMA_MODELS_DIR)")
            return
        }
        // pages of 8 rows: the system block and the per-conversation tails land on pages of their own
        with_llama_server(QWEN35_PATH, TEST_PORT_CKPT, MetalMode.off, 8l) $(base_url) {
            let sys = "You are the assistant of a house with a kitchen, a bedroom and a garden. Devices: the kitchen ceiling light, the bedroom wall lights, the garden sprinkler. Answer in one short sentence and nothing else."
            // Qwen3.5's template puts the tool block AHEAD of the system text, so two conversations share their opening
            // only under the same tool set: B declares A's tools, C another set
            let tool_a = "\{\"type\":\"function\",\"function\":\{\"name\":\"control\",\"description\":\"Switch a device.\",\"parameters\":\{\"type\":\"object\",\"properties\":\{\"point\":\{\"type\":\"string\"},\"value\":\{\"type\":\"string\"}},\"required\":[\"point\",\"value\"]}}}"
            let tool_b = "\{\"type\":\"function\",\"function\":\{\"name\":\"house_status\",\"description\":\"The state of the house.\",\"parameters\":\{\"type\":\"object\",\"properties\":\{\"query\":\{\"type\":\"string\"}},\"required\":[\"query\"]}}}"
            let kw = "\"max_tokens\":12,\"chat_template_kwargs\":\{\"enable_thinking\":false}"
            let a1 = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"What is the capital of France? One word.\"}],\"tools\":[{tool_a}],{kw}}")
            t |> success(a1.prompt > 16 && a1.cached == 0, "conversation A's first turn prefills cold ({a1.prompt} prompt, {a1.cached} cached): {a1.reply}")
            let a1_again = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"What is the capital of France? One word.\"}],\"tools\":[{tool_a}],{kw}}")
            t |> success(a1_again.cached >= a1.prompt - 16 && a1_again.cached < a1.prompt - 1, "the same prompt asked again attaches through its last message's close, the generation prompt alone left to eval - more than the one token the prompt's end would leave ({a1_again.cached} of {a1.prompt})")
            // a raw completion names no message end: its last stop is the prompt's end less one token, so the same prompt
            // again attaches everything but that token
            let raw = "\{\"prompt\":\"{sys} The kitchen light is on, the bedroom lights are off, the sprinkler runs at seven. Name the device that runs on a schedule:\",\"max_tokens\":4}"
            let raw1 = compl_usage(base_url, raw)
            let raw2 = compl_usage(base_url, raw)
            t |> success(raw1.prompt > 16 && raw2.cached == raw1.prompt - 1, "a completion repeated attaches everything but its last token ({raw2.cached} of {raw1.prompt}; first {raw1.cached})")
            let a_next = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"What is the capital of France? One word.\"},\{\"role\":\"assistant\",\"content\":{json_str(a1.reply)}},\{\"role\":\"user\",\"content\":\"And its river? One word.\"}],\"tools\":[{tool_a}],{kw}}")
            t |> success(a_next.cached >= a1.prompt - 16, "A's follow-up, no preserve_thinking, attaches the earlier exchange through its last message's close - the replayed turn renders no think block and the checkpoint sits ahead of where that divides ({a_next.cached} cached of {a_next.prompt}, the first prompt {a1.prompt})")
            let b1 = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"What is two plus two? One word.\"}],\"tools\":[{tool_a}],{kw}}")
            t |> success(b1.cached >= 16, "conversation B's first turn, A's tools, attaches A's opening ({b1.cached} cached of {b1.prompt})")
            t |> success(b1.cached < b1.prompt - 8, "... and not B's own turn ({b1.cached} of {b1.prompt})")
            let c1 = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"Name a color. One word.\"}],\"tools\":[{tool_b}],{kw}}")
            t |> equal(0, c1.cached, "conversation C, other tools, shares nothing past the turn's first tokens: the tools open the turn ({c1.cached} cached of {c1.prompt})")
            // a stream with tools declared puts its text on the wire as it comes - several content deltas, not one at the
            // finish - the family's call marker the only thing held back
            let live = stream_content_chunks(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"Count from one to six in words.\"}],\"tools\":[{tool_a}],\"stream\":true,{kw}}")
            t |> success(live >= 2, "a tool-capable stream carries its text piece by piece ({live} content deltas)")
            let f1 = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"You are the assistant of a boat with a cabin lamp and a bilge pump. Answer in one short sentence and nothing else.\"},\{\"role\":\"user\",\"content\":\"Name a fruit. One word.\"}],\"tools\":[{tool_a}],{kw}}")
            t |> success(f1.cached >= 16 && f1.cached < b1.cached, "conversation F, A's tools on another system prompt, attaches the tool block ahead of the text ({f1.cached} cached of {f1.prompt}, under the whole opening's {b1.cached})")
            // with thinking on, the generation prompt opens the think block and the live stream splits the reply there: reasoning
            // deltas, and content that carries neither marker
            let thinking = stream_tally(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"Is the kitchen light on? One word.\"}],\"tools\":[{tool_a}],\"stream\":true,\"max_tokens\":48,\"chat_template_kwargs\":\{\"enable_thinking\":true}}")
            t |> success(thinking.n_reasoning > 0, "a thinking stream with tools puts reasoning deltas on the wire ({thinking.n_reasoning})")
            t |> success(find(thinking.content, "think>") < 0, "... and no think marker in its content: {thinking.content}")
            // a forced call streams no content: the marker is held from the first byte, the call arrives framed at the finish
            let forced = stream_tally(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"Switch the kitchen light off.\"}],\"tools\":[{tool_a}],\"tool_choice\":\"required\",\"stream\":true,\"max_tokens\":64,\"chat_template_kwargs\":\{\"enable_thinking\":false}}")
            t |> equal(0, forced.n_content, "a forced call puts no content on the wire: {forced.content}")
            t |> equal(1, forced.n_calls, "... one tool_calls chunk")
            // a tool message followed by a user message renders (the tool turn is no pending user turn)
            let after_tool = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"Switch the kitchen light off.\"},\{\"role\":\"assistant\",\"content\":\"\",\"tool_calls\":[\{\"id\":\"c1\",\"type\":\"function\",\"function\":\{\"name\":\"control\",\"arguments\":\"\{\\\"point\\\":\\\"light.1\\\",\\\"value\\\":\\\"false\\\"}\"}}]},\{\"role\":\"tool\",\"tool_call_id\":\"c1\",\"content\":\"ok\"},\{\"role\":\"user\",\"content\":\"Thanks. Anything else on?\"}],\"tools\":[{tool_a}],{kw}}")
            t |> success(after_tool.prompt > a1.prompt, "a user message after a tool result renders after it ({after_tool.prompt} prompt tokens)")
            // a replayed assistant turn's reasoning_content rides the think block under preserve_thinking: the prompt grows by it
            let kw3 = "\"max_tokens\":4,\"chat_template_kwargs\":\{\"enable_thinking\":true,\"preserve_thinking\":true}"
            let bare_replay = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"What is the capital of France? One word.\"},\{\"role\":\"assistant\",\"content\":\"Paris.\"},\{\"role\":\"user\",\"content\":\"And of Spain?\"}],{kw3}}")
            let with_reasoning = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"What is the capital of France? One word.\"},\{\"role\":\"assistant\",\"content\":\"Paris.\",\"reasoning_content\":\"The capital of France is Paris, so the answer is Paris.\"},\{\"role\":\"user\",\"content\":\"And of Spain?\"}],{kw3}}")
            t |> success(with_reasoning.prompt >= bare_replay.prompt + 8, "the replayed reasoning is in the prompt ({with_reasoning.prompt} against {bare_replay.prompt} without it)")
            // with no tools the opening has no head: two conversations on one system prompt share the system stop itself
            let g1 = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys} Keep it to one word.\"},\{\"role\":\"user\",\"content\":\"Name a vegetable.\"}],{kw}}")
            let g2 = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys} Keep it to one word.\"},\{\"role\":\"user\",\"content\":\"Name a river.\"}],{kw}}")
            t |> success(g1.cached == 0 && g2.cached >= 16, "with no tools the second conversation attaches the system stop ({g2.cached} cached of {g2.prompt})")
            // a note under a page past the opening: the request's own stop yields to the opening, which the next request on
            // another note attaches
            let k1 = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys} One word only.\"},\{\"role\":\"user\",\"content\":\"Note: 8 pm.\"},\{\"role\":\"user\",\"content\":\"Name a color.\"}],{kw}}")
            let k2 = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys} One word only.\"},\{\"role\":\"user\",\"content\":\"Note: 9 am.\"},\{\"role\":\"user\",\"content\":\"Name a tree.\"}],{kw}}")
            t |> success(k1.cached == 0 && k2.cached >= 16, "a short note's stop yielded to the system opening, which the next note attaches ({k2.cached} cached of {k2.prompt})")
            // the second turns, interleaved, replayed with preserve_thinking (the think block the first prompt carried):
            // each attaches its own first exchange whole
            let kw2 = "\"max_tokens\":12,\"chat_template_kwargs\":\{\"enable_thinking\":false,\"preserve_thinking\":true}"
            let a2 = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"What is the capital of France? One word.\"},\{\"role\":\"assistant\",\"content\":{json_str(a1.reply)}},\{\"role\":\"user\",\"content\":\"And the bedroom.\"}],\"tools\":[{tool_a}],{kw2}}")
            t |> success(a2.cached >= a1.prompt, "A's second turn attaches A's whole first exchange ({a2.cached} cached, first prompt {a1.prompt})")
            let b2 = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"What is two plus two? One word.\"},\{\"role\":\"assistant\",\"content\":{json_str(b1.reply)}},\{\"role\":\"user\",\"content\":\"Stop it.\"}],\"tools\":[{tool_a}],{kw2}}")
            t |> success(b2.cached >= b1.prompt, "B's second turn attaches B's whole first exchange after A's ran ({b2.cached} cached, first prompt {b1.prompt})")
            to_log(LOG_INFO, "recurrent checkpoints: A1 {a1.prompt}/{a1.cached} B1 {b1.prompt}/{b1.cached} A2 {a2.prompt}/{a2.cached} B2 {b2.prompt}/{b2.cached}\n")
        }
    }
    t |> run("a shared opening outlives a budget of other conversations' tails: the request's own stable stop is a tail, the system stop an opening (needs Qwen3.5-0.8B q8)") @(t : T?) {
        if (!jit_enabled()) {
            t |> skip("interpreted (dasLLAMA server test is JIT-only)")
            return
        }
        if (!stat(QWEN35_PATH).is_valid) {
            t |> skip("{base_name(QWEN35_PATH)} not present (set DASLLAMA_MODELS_DIR)")
            return
        }
        // four checkpoints fit. A's first turn leaves two openings (its tool block, its system opening) and three of its own
        // (the stable stop after the note, the end stop, the finished turn); D, on other tools, leaves as many. Tails go
        // first, so A's system opening stands for E - where a conversation's own stop kinded as an opening makes A's
        // openings the least recently used ones and the budget drops them
        with_llama_server(QWEN35_PATH, TEST_PORT_CKPT_BUDGET, MetalMode.off, 8l, 4l) $(base_url) {
            let sys = "You are the assistant of a house with a kitchen, a bedroom and a garden. Devices: the kitchen ceiling light, the bedroom wall lights, the garden sprinkler. Answer in one short sentence and nothing else."
            let tool_a = "\{\"type\":\"function\",\"function\":\{\"name\":\"control\",\"description\":\"Switch a device.\",\"parameters\":\{\"type\":\"object\",\"properties\":\{\"point\":\{\"type\":\"string\"},\"value\":\{\"type\":\"string\"}},\"required\":[\"point\",\"value\"]}}}"
            let tool_b = "\{\"type\":\"function\",\"function\":\{\"name\":\"house_status\",\"description\":\"The state of the house.\",\"parameters\":\{\"type\":\"object\",\"properties\":\{\"query\":\{\"type\":\"string\"}},\"required\":[\"query\"]}}}"
            let note = "House note: it is Friday evening, the kitchen light is on, the bedroom lights are off, the garden sprinkler is running. Answer in English."
            let kw = "\"max_tokens\":12,\"chat_template_kwargs\":\{\"enable_thinking\":false}"
            let a1 = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"{note}\"},\{\"role\":\"user\",\"content\":\"What is the capital of France? One word.\"}],\"tools\":[{tool_a}],{kw}}")
            t |> success(a1.prompt > 32 && a1.cached == 0, "A's first turn prefills cold ({a1.prompt} prompt)")
            let d1 = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"{note}\"},\{\"role\":\"user\",\"content\":\"Name a color. One word.\"}],\"tools\":[{tool_b}],{kw}}")
            t |> equal(0, d1.cached, "D's first turn, other tools, prefills cold")
            let e1 = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"House note: it is Saturday morning, every light is off.\"},\{\"role\":\"user\",\"content\":\"What is two plus two? One word.\"}],\"tools\":[{tool_a}],{kw}}")
            t |> success(e1.cached >= 16, "E, A's tools, attaches A's system opening after D's five checkpoints ({e1.cached} cached of {e1.prompt})")
        }
    }
}

//! a slot route's answer: its status, its body, and the counts the body carries (-1 where it names none)
struct private SlotAnswer {
    status : int
    text : string
    tokens : int64 = -1l
    bytes : int64 = -1l
}

def private slot_post(base_url, tail, body : string) : SlotAnswer {
    var a = SlotAnswer()
    POST("{base_url}/slots/{tail}", body) $(resp) {
        a.status = int(resp.status_code)
        a.text = string(resp.body)
        var err : string
        var js = read_json(a.text, err)
        if (js != null) {
            a.tokens = max(max(js?["n_saved"] ?? -1l, js?["n_restored"] ?? -1l), js?["n_erased"] ?? -1l)
            a.bytes = max(js?["n_written"] ?? -1l, js?["n_read"] ?? -1l)
            unsafe {
                delete js
            }
        }
    }
    return a
}

[test(description = "The slot routes carry a recurrent model's context through a file: with no finished request a save refuses, as do an unknown action, an unknown slot, a file name with a folder part, a body that is not JSON and a restore of a file that is not there; after a completion a save writes its tokens and the file's bytes, an erase empties the prompt cache so the same prompt prefills cold, and a restore of the file into the emptied cache makes that prompt attach everything but its last token and answer as it did over the rows the save took", timeout = 1200)]
def test_openai_server_slot_files(t : T?) {
    t |> run("the slot routes on a recurrent model: save, erase, restore, and the refusals (needs Qwen3.5-0.8B q8)") @(t : T?) {
        if (!jit_enabled()) {
            t |> skip("interpreted (dasLLAMA server test is JIT-only)")
            return
        }
        if (!stat(QWEN35_PATH).is_valid) {
            t |> skip("{base_name(QWEN35_PATH)} not present (set DASLLAMA_MODELS_DIR)")
            return
        }
        let dir = path_join(test_temp_dir(), "dasllama_slot_files")
        mkdir(dir)
        with_llama_server(QWEN35_PATH, TEST_PORT_SLOT, MetalMode.off, 8l, -1l, 0l, dir) $(base_url) {
            let named = "\{\"filename\":\"a.bin\"}"
            with_http_request() $(var req) {
                req.method = http_method.POST
                req.url := "{base_url}/slots/0?action=erase"
                set_header(req, "Origin", "http://evil.example")
                request(req) $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.FORBIDDEN), "a cross-site slot route is refused")
                }
            }
            let early = slot_post(base_url, "0?action=save", named)
            t |> success(early.status == int(http_status.BAD_REQUEST) && find(early.text, "no request has finished") >= 0, "a save before any request refuses: {early.text}")
            for (k in [(tail = "0?action=keep", body = named, want = "is not save, restore or erase"),
                       (tail = "7?action=save", body = named, want = "is not one of the 1 this server holds"),
                       (tail = "x?action=save", body = named, want = "is not one of the 1 this server holds"),
                       (tail = "0?action=save", body = "\{\"filename\":\"../a.bin\"}", want = "is not one file name"),
                       (tail = "0?action=save", body = "\{\"filename\":\"..\\\\a.bin\"}", want = "is not one file name"),
                       (tail = "0?action=save", body = "\{\"filename\":\"C:a.bin\"}", want = "is not one file name"),
                       (tail = "0?action=restore", body = "\{\"filename\":\"..\"}", want = "is not one file name"),
                       (tail = "0?action=restore", body = "\{\"filename\":\".\"}", want = "is not one file name"),
                       (tail = "0?action=save", body = "nope", want = "invalid JSON"),
                       (tail = "0?action=restore", body = "\{\"filename\":\"absent.bin\"}", want = "does not open")]) {
                let a = slot_post(base_url, k.tail, k.body)
                t |> success(a.status == int(http_status.BAD_REQUEST) && find(a.text, k.want) >= 0, "POST /slots/{k.tail} refuses naming '{k.want}': {a.text}")
            }
            let raw = "\{\"prompt\":\"The house has a kitchen, a bedroom and a garden. The kitchen light is on, the bedroom lights are off, the sprinkler runs at seven. Name the device that runs on a schedule:\",\"max_tokens\":4}"
            let first = compl_usage(base_url, raw)
            t |> success(first.prompt > 16 && first.cached == 0, "the first completion prefills cold ({first.prompt} prompt, {first.cached} cached)")
            let before_save = compl_usage(base_url, raw)
            t |> equal(before_save.cached, first.prompt - 1,
                "the same prompt again attaches everything but its last token")
            let saved = slot_post(base_url, "0?action=save", named)
            t |> equal(saved.status, int(http_status.OK), "the save answers: {saved.text}")
            t |> success(saved.tokens >= int64(first.prompt), "it holds the prompt and what the turn added ({saved.tokens} tokens of a {first.prompt}-token prompt)")
            t |> equal(saved.bytes, int64(stat(path_join(dir, "a.bin")).size), "its n_written is the file's size")
            t |> success(find(saved.text, "\"filename\":\"a.bin\"") >= 0 && find(saved.text, "\"save_ms\":") >= 0, "it names the file and the time: {saved.text}")
            let erased = slot_post(base_url, "0?action=erase", "")
            t |> success(erased.status == int(http_status.OK) && erased.tokens == saved.tokens, "the erase answers the tokens the slot held: {erased.text}")
            let gone = slot_post(base_url, "0?action=save", named)
            t |> success(gone.status == int(http_status.BAD_REQUEST) && find(gone.text, "no request has finished") >= 0, "an erased slot has no context to save: {gone.text}")
            let cold = compl_usage(base_url, raw)
            t |> equal(cold.cached, 0, "the erased cache prefills the same prompt cold")
            slot_post(base_url, "0?action=erase", "")
            let back = slot_post(base_url, "0?action=restore", named)
            t |> equal(back.status, int(http_status.OK), "the restore answers: {back.text}")
            t |> success(back.tokens == saved.tokens && back.bytes == saved.bytes, "it took the tokens and bytes the save wrote ({back.tokens}, {back.bytes})")
            let again = slot_post(base_url, "0?action=save", "\{\"filename\":\"b.bin\"}")
            t |> success(again.status == int(http_status.OK) && again.tokens == saved.tokens && again.bytes == saved.bytes, "a save after the restore writes the same context back: {again.text}")
            let warm = compl_usage(base_url, raw)
            t |> equal(warm.cached, first.prompt - 1, "the restored context serves the prompt's stop: the same prompt attaches everything but its last token")
            t |> success(!empty(before_save.text) && warm.text == before_save.text,
                "the reply over the restored rows is the one over the saved rows: '{warm.text}' against '{before_save.text}'")
        }
    }
}

let TEST_PORT_SLOT = 18194
let TEST_PORT_CKPT_BUDGET = 18192   // beside 18191, the recurrent-checkpoints boot
let TEST_PORT_CKPT_BYTES = 18193    // the byte-budget boot

[test(description = "a byte budget that fits no checkpoint keeps only the newest, so a second conversation attaches nothing", timeout = 1200)]
def test_openai_server_checkpoint_bytes(t : T?) {
    t |> run("the byte budget binds through the server: under a budget no checkpoint fits, only the newest stands, so a second conversation attaches nothing (needs Qwen3.5-0.8B q8)") @(t : T?) {
        if (!jit_enabled()) {
            t |> skip("interpreted (dasLLAMA server test is JIT-only)")
            return
        }
        if (!stat(QWEN35_PATH).is_valid) {
            t |> skip("{base_name(QWEN35_PATH)} not present (set DASLLAMA_MODELS_DIR)")
            return
        }
        with_llama_server(QWEN35_PATH, TEST_PORT_CKPT_BYTES, MetalMode.off, 8l, 32l, 1l) $(base_url) {
            let sys = "You are the assistant of a house with a kitchen, a bedroom and a garden. Answer in one short sentence and nothing else."
            let kw = "\"max_tokens\":6,\"chat_template_kwargs\":\{\"enable_thinking\":false}"
            let a1 = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"What is the capital of France? One word.\"}],{kw}}")
            let b1 = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"system\",\"content\":\"{sys}\"},\{\"role\":\"user\",\"content\":\"What is two plus two? One word.\"}],{kw}}")
            t |> success(a1.prompt > 16 && b1.cached == 0, "under a 1 MB budget A's opening did not outlive A's finished turn: B attaches nothing ({b1.cached} cached of {b1.prompt}); the 32-checkpoint boot attaches the opening")
        }
    }
}

let TEST_PORT_BENCH = 18140   // 18097/18098/18099/18101/18102/18120/18121/18131/18135-18139 are the other server suites'

//! the state GET /bench reports, "" on any failure
def private bench_state(base_url : string) : string {
    var state = ""
    GET("{base_url}/bench") $(resp) {
        if (resp != null && resp.status_code == http_status.OK) {
            var err : string
            var js = read_json(string(resp.body), err)
            state = js?["state"] ?? ""
            unsafe {
                delete js
            }
        }
    }
    return state
}

[test(description = "the in-process bench reports pp512 and tg128 on the served model while the text routes hold and leaves its card in the history folder, and a context below pp512 refuses the run", timeout = 1200)]
def test_bench_inprocess(t : T?) {   // nolint:STYLE038 — one live server session per test: every endpoint assertion runs against that one boot
    t |> run("the in-process bench: pp512 and tg128 on the served model, the text routes holding meanwhile (needs tinyllama q8)") @(t : T?) {
        if (!jit_enabled()) {
            t |> skip("interpreted (dasLLAMA server test is JIT-only)")
            return
        }
        if (!stat(MODEL_PATH).is_valid) {
            t |> skip("{base_name(MODEL_PATH)} not present (set DASLLAMA_MODELS_DIR)")
            return
        }
        let slot_dir = path_join(test_temp_dir(), "dasllama_slot_bench")
        mkdir(slot_dir)
        let history = to_generic_path(path_join(test_temp_dir(), "dasllama_bench_history_{ref_time_ticks()}"))
        mkdir(history)
        let history_was = env_value_of("DASLLAMA_BENCH_HISTORY")
        set_env_variable("DASLLAMA_BENCH_HISTORY", history)   // the server's context reads it at its start: the run's card stays out of the box's own history
        with_llama_server(MODEL_PATH, TEST_PORT_BENCH, MetalMode.off, 64l, -1l, 0l, slot_dir) $(base_url) {
            GET("{base_url}/bench") $(resp) {   // no daslang and no lcpp_bin registered: the in-process mode
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> equal(js?["state"] ?? "", "idle")
                t |> equal(js?["mode"] ?? "", "inprocess", "a server with nothing to spawn benches in process")
                unsafe {
                    delete js
                }
            }
            POST("{base_url}/bench", "") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.ACCEPTED), "the run starts")
            }
            var state = bench_state(base_url)
            t |> equal(state, "running", "the run is observed running right after the start")
            if (state == "running") {   // the holds, while it runs: the text and embedding routes 503, the switching and bake routes 409
                POST("{base_url}/v1/chat/completions", "\{\"messages\":[\{\"role\":\"user\",\"content\":\"hi\"}],\"max_tokens\":4}") $(resp) {
                    if (resp != null) {
                        t |> equal(int(resp.status_code), int(http_status.SERVICE_UNAVAILABLE), "a chat during the run is held")
                        t |> success(find(string(resp.body), "benchmark is running") >= 0, "and the reply says why: {resp.body}")
                    }
                }
                POST("{base_url}/v1/embeddings", "\{\"input\":\"hi\"}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.SERVICE_UNAVAILABLE), "an embedding during the run is held")
                }
                POST("{base_url}/v1/models/activate", "\{\"model\":\"test-llm\"}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.CONFLICT), "a model switch during the run is refused")
                }
                POST("{base_url}/bake", "") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.CONFLICT), "a bake during the run is refused")
                }
                POST("{base_url}/cache/drop", "") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.CONFLICT), "a cache drop during the run is refused")
                }
                POST("{base_url}/slots/0?action=erase", "") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.CONFLICT), "a slot route during the run is refused")
                }
            }
            let started = ref_time_ticks()
            while (state == "running" && int64(get_time_usec(started)) < 240000000l) {
                sleep(500u)
                state = bench_state(base_url)
            }
            t |> equal(state, "done", "the run finished")
            GET("{base_url}/bench") $(resp) {
                var err : string
                var js = read_json(string(resp.body), err)
                let r = js?["result"]
                t |> success(r != null, "a result is reported")
                if (r != null) {
                    t |> equal(r?["mode"] ?? "", "inprocess")
                    let pp : double = r?["ours_pp"] ?? 0.0lf
                    let tg : double = r?["ours_tg"] ?? 0.0lf
                    t |> success(pp > 0.0lf, "pp512 measured: {pp} tok/s")
                    t |> success(tg > 0.0lf, "tg128 measured: {tg} tok/s")
                    t |> equal(int(r?["npl"] ?? 0l), 4, "the slot serves four streams, so the batched row rides host-cached through the CPU batched stack")
                    let tgb : double = r?["ours_tgb"] ?? 0.0lf
                    t |> success(tgb > 0.0lf, "tg128@4 measured: {tgb} tok/s summed")
                    t |> success(find(r?["ref_cmd"] ?? "", "llama-batched-bench") >= 0, "the batched reference's command line rides along")
                    t |> equal(int(r?["reps"] ?? 0l), 3, "three reps per row")
                    t |> success(find(r?["ref_cmd"] ?? "", "llama-bench") >= 0, "the llama-bench comparison line rides along")
                    t |> equal(r?["model"] ?? "", "test-llm", "the row names the slot it ran on")
                    t |> equal(r?["backend"] ?? "", "cpu", "the harness serves on the CPU, and the row says so")
                    t |> success(find(r?["ref_cmd"] ?? "", "-ngl 0") >= 0, "so the comparison line asks llama.cpp for the CPU too")
                    t |> equal(r?["kv"] ?? "", "f16", "the row names the slot's KV codec")
                    t |> equal(r?["exec"] ?? "", "jit", "and the exec tier it ran under")
                    t |> success(!empty(r?["tune"] ?? ""), "and the tune state: {r?["tune"] ?? ""}")
                    t |> success(int(r?["threads"] ?? 0l) > 0, "and the lanes it dispatched on")
                    t |> success((r?["theirs_pp"]).value is _null && (r?["record"]).value is _null, "an in-process result carries no llama.cpp row and no record")   // a missing key reads as the null sentinel, never a null pointer
                }
                let logs = js?["log"]
                var sanity = false
                var warned = false
                var carded = false
                if (logs != null && logs is _array) {
                    for (lv in logs as _array) {
                        let line : string = lv ?? ""
                        sanity = sanity || find(line, "sanity (pp512)") >= 0
                        warned = warned || find(line, "the device handed back") >= 0
                        carded = carded || (find(line, "card: {history}/") == 0 && find(line, "-server_bench-") > 0)
                    }
                }
                t |> success(carded, "the run's card is written under the folder the knob names, and the log says where")
                t |> success(sanity, "the pp warmup passed the logit sanity check and said so")
                t |> success(!warned, "a CPU slot's rows pass nothing to the CPU from a GPU: no warning line")
                unsafe {
                    delete js
                }
            }
            POST("{base_url}/v1/chat/completions", "\{\"messages\":[\{\"role\":\"user\",\"content\":\"hi\"}],\"max_tokens\":4}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK), "the text routes serve again once the run is done")
            }
            // a default slot whose context is shorter than the pp row is refused, not prefilled into a
            // capacity panic (a runtime load of a second file, activated, so it is the default)
            t |> run("a context below pp512 refuses the run (needs SmolLM2-135M q8)") @(t : T?) {
                let smol = to_generic_path(path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf"))
                if (!stat(smol).is_valid) {
                    t |> skip("{base_name(smol)} not present (set DASLLAMA_MODELS_DIR)")
                    return
                }
                POST("{base_url}/v1/models/load", "\{\"path\":\"{smol}\",\"id\":\"smol-256\",\"ctx\":256,\"activate\":true}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.OK), "a 256-token slot loads and becomes the default")
                }
                POST("{base_url}/bench", "") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST), "a context below pp512 refuses the run")
                    t |> success(find(string(resp.body), "context is 256") >= 0, "and names the context: {resp.body}")
                }
            }
        }
        set_env_variable("DASLLAMA_BENCH_HISTORY", history_was)
        rmdir_rec(history)
    }
}

let TEST_PORT_HELD = 18161   // 18150-18156 are test_openai_server_mtp.das's, 18170-18176 test_openai_server_speech_multi.das's

//! The HTTP front answers a status route from the engine's last answer while a handler holds the engine: an embeddings
//! forward over a long input runs in-handler for hundreds of milliseconds, and /v1/stats still answers in a fraction of
//! that, marked stale. The control is a route the engine answers itself (/config), asked inside the hold: it waits the
//! hold out, and every status answer lands in under a quarter of that wait.
[test(description = "a status route answers from the last answer while a handler holds the engine", timeout = 1200)]
def test_status_answers_while_engine_held(t : T?) {
    t |> run("a status route answers from the last answer while a handler holds the engine (needs tinyllama q8)") @(t : T?) {
        return if (model_missing(t, MODEL_PATH))
        with_llama_server(MODEL_PATH, TEST_PORT_HELD) $(base_url) {
            var primed = false
            GET("{base_url}/v1/stats") $(resp) {
                primed = resp != null && resp.status_code == http_status.OK && empty(get_header(resp, "X-Dasllama-Stale-Ms"))
            }
            t |> success(primed, "an idle engine answers /v1/stats itself, with no stale mark")
            var asked = 0
            var stale = 0
            let read = hold_engine(base_url, 10) {
                GET("{base_url}/v1/stats") $(resp) {
                    if (resp != null && resp.status_code == http_status.OK) {
                        asked++
                        if (!empty(get_header(resp, "X-Dasllama-Stale-Ms"))) {
                            stale++
                        }
                    }
                }
            }
            to_log(LOG_INFO, "engine held {read.hold_ms} ms by the embeddings forward: {asked} /v1/stats answers, {stale} stale, the slowest {read.worst_ms} ms; /config waited {read.engine_ms} ms\n")
            return if (!held_engine_bars(t, read))
            t |> success(asked >= 2 && stale >= 1, "status answers landed during the hold ({asked}), from the last answer ({stale} stale)")
            var fresh = false
            GET("{base_url}/v1/stats") $(resp) {
                fresh = resp != null && resp.status_code == http_status.OK && empty(get_header(resp, "X-Dasllama-Stale-Ms"))
            }
            t |> success(fresh, "the engine answers itself again once the handler returns")
        }
    }
}

[test(description = "model path identity ignores separators and dot-dot segments and, on Windows, case")]
def test_same_model_path(t : T?) {
    t |> run("path identity: separators, dot-dot, and (windows) case") @(t : T?) {
        // real files: the POSIX canonicalizer is realpath, which resolves only paths that exist
        var terr = ""
        let td = temp_directory(terr)
        let base = empty(td) ? "/tmp" : td
        let a = path_join(base, "dasllama_smp_a.gguf")
        let b = path_join(base, "dasllama_smp_b.gguf")
        fwrite(a, "x")
        fwrite(b, "x")
        let fwd = to_generic_path(a)
        let dir = dir_name(a)   // NOT temp_directory's raw value: that ends in a separator, which empties base_name
        let dotdot = path_join(path_join(path_join(dir, ".."), base_name(dir)), "dasllama_smp_a.gguf")
        t |> success(same_model_path(fwd, a), "spelling variants of one file match")
        t |> success(same_model_path(dotdot, a), "a dot-dot spelling resolves before comparing")
        t |> success(!same_model_path(a, b), "different files stay different")
        if (get_platform_name() == "windows") {
            t |> success(same_model_path(fwd, replace(fwd, "/", "\\")), "separator spelling is identity")
            t |> success(same_model_path(fwd, to_upper(fwd)), "windows case-folds")
        }
        remove(a)
        remove(b)
    }
}

[test(description = "the ASR worker boundary reports a forced panic as a failure and lets successful work through unreported")]
def test_asr_worker_panic_boundary(t : T?) {
    t |> run("ASR worker boundary returns normally after a panic") @(t : T?) {
        var failure = ""
        var failed = false
        with (module openai_server) {
            failed = catch_worker_panic(failure) {
                panic("forced ASR worker failure")
            }
        }
        t |> success(failed, "panic was caught")
        t |> equal(failure, "forced ASR worker failure")
    }
    t |> run("ASR worker boundary preserves successful execution") @(t : T?) {
        var invoked = false
        var failure = ""
        var failed = true
        with (module openai_server) {
            failed = catch_worker_panic(failure) {
                invoked = true
            }
        }
        t |> success(invoked, "work block ran")
        t |> success(!failed, "successful work was not reported as failed")
        t |> equal(failure, "")
    }
}

// ===== parse_tool_calls (model-free) =====

[test(description = "a server in metal mode required serves on the Metal home, which is the --metal flag's engine effect", timeout = 1200)]
def test_openai_server_metal_mode(t : T?) {
    t |> run("OpenAI server: metal mode required serves (the --metal flag's engine effect)") @(t : T?) {
        if (!jit_enabled()) {
            t |> skip("interpreted (dasLLAMA server test is JIT-only)")
            return
        }
        if (!stat(MODEL_PATH).is_valid) {
            t |> skip("{base_name(MODEL_PATH)} not present (set DASLLAMA_MODELS_DIR)")
            return
        }
        if (!has_decode_override("metal")) {
            t |> skip("no Metal driver in this build: the mode panics there")
            return
        }
        with_llama_server(MODEL_PATH, TEST_PORT + 2, MetalMode.required) $(base_url) {
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":\"Say hi\"}],\"max_tokens\":8}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null, "chat JSON parses under metal mode")
                if (js != null) {
                    t |> success(!empty(js?["choices"]?[0]?["message"]?["content"] ?? ""),
                        "chat completion returns content under metal mode")
                    unsafe {
                        delete js
                    }
                }
            }
        }
    }
}

[test(description = "parse_tool_calls extracts single and multiple calls with compact arguments, sanitizes invalid UTF-8, and keeps malformed spans as content")]
def test_parse_tool_calls(t : T?) {
    t |> run("single call: content prefix, name, compact arguments, id/type") @(t : T?) {
        var calls : array<OaiToolCall>
        let pre = parse_tool_calls("Let me check.\n<tool_call>\n\{\"name\": \"get_weather\", \"arguments\": \{\"city\": \"Paris\"}}\n</tool_call>",
                                   "<tool_call>", "</tool_call>", "call_7", calls)
        t |> equal(pre, "Let me check.")
        t |> equal(length(calls), 1)
        if (length(calls) == 1) {
            t |> equal(calls[0]._function.name, "get_weather")
            t |> equal(calls[0]._function.arguments, "\{\"city\": \"Paris\"}")
            t |> equal(calls[0].id, "call_7_0")
            t |> equal(calls[0]._type, "function")
        }
        delete calls
    }
    t |> run("two calls parse in order; empty content strips clean") @(t : T?) {
        var calls : array<OaiToolCall>
        let pre = parse_tool_calls("<tool_call>\n\{\"name\": \"a\", \"arguments\": \{}}\n</tool_call>\n<tool_call>\n\{\"name\": \"b\", \"arguments\": \{\"n\": 1}}\n</tool_call>",
                                   "<tool_call>", "</tool_call>", "call_1", calls)
        t |> equal(pre, "")
        t |> equal(length(calls), 2)
        if (length(calls) == 2) {
            t |> equal(calls[0]._function.name, "a")
            t |> equal(calls[0]._function.arguments, "\{}")
            t |> equal(calls[1]._function.name, "b")
            t |> equal(calls[1].id, "call_1_1")
        }
        delete calls
    }
    t |> run("a call's name and arguments pass through utf8_sanitize: an invalid byte becomes U+FFFD") @(t : T?) {
        var calls : array<OaiToolCall>
        let bad = string([uint8(0xC3), uint8(0x28)])   //! a lead with no continuation, then a letter
        let fixed = string([uint8(0xEF), uint8(0xBF), uint8(0xBD), uint8(0x28)])   //! U+FFFD, then the letter
        let full = "<tool_call>\n\{\"name\": \"f{bad}\", \"arguments\": \{\"s\": \"x{bad}y\"}}\n</tool_call>"
        parse_tool_calls(full, "<tool_call>", "</tool_call>", "c", calls)
        t |> equal(length(calls), 1)
        if (length(calls) == 1) {
            t |> success(is_utf8_string_valid(calls[0]._function.name), "the name is valid UTF-8")
            t |> success(is_utf8_string_valid(calls[0]._function.arguments), "the arguments are valid UTF-8")
            t |> equal(calls[0]._function.name, "f{fixed}")
            t |> success(find(calls[0]._function.arguments, "x{fixed}y") >= 0, "the replacement sits where the bad byte was")
        }
        delete calls
    }
    t |> run("malformed spans keep the reply as content") @(t : T?) {
        var calls : array<OaiToolCall>
        // unterminated span (token budget cut): no calls, full text back
        let full1 = "text <tool_call>\n\{\"name\": \"a\""
        t |> equal(parse_tool_calls(full1, "<tool_call>", "</tool_call>", "c", calls), full1)
        t |> equal(length(calls), 0)
        // unparseable JSON inside a well-formed span: no calls, full text back
        let full2 = "<tool_call>\nnot json\n</tool_call>"
        t |> equal(parse_tool_calls(full2, "<tool_call>", "</tool_call>", "c", calls), full2)
        t |> equal(length(calls), 0)
        delete calls
    }
    t |> run("arguments emitted as a JSON string pass through verbatim") @(t : T?) {
        var calls : array<OaiToolCall>
        parse_tool_calls("<tool_call>\n\{\"name\": \"a\", \"arguments\": \"\{\\\"x\\\": 1}\"}\n</tool_call>",
                         "<tool_call>", "</tool_call>", "c", calls)
        t |> equal(length(calls), 1)
        if (length(calls) == 1) {
            t |> equal(calls[0]._function.arguments, "\{\"x\": 1}")
        }
        delete calls
    }
}

[test(description = "the auto parsers normalize Mistral and Llama call formats to OpenAI calls and leave ordinary JSON as assistant content")]
def test_parse_tool_calls_auto(t : T?) {
    t |> run("Mistral TOOL_CALLS array normalizes to OpenAI calls") @(t : T?) {
        var calls : array<OaiToolCall>
        let pre = parse_tool_calls_auto("checking\n[TOOL_CALLS][\{\"name\":\"search_messages\",\"arguments\":\{\"query\":\"zephyr\"}}]",
                                        "", "", "m", calls)
        t |> equal(pre, "checking")
        t |> equal(length(calls), 1)
        if (length(calls) == 1) {
            t |> equal(calls[0]._function.name, "search_messages")
            t |> equal(calls[0]._function.arguments, "\{\"query\": \"zephyr\"}")
        }
        delete calls
    }
    t |> run("Llama python tag maps parameters to arguments") @(t : T?) {
        var calls : array<OaiToolCall>
        let pre = parse_tool_calls_auto("<|python_tag|>\{\"name\":\"message_timeline\",\"parameters\":\{\"query\":\"x\"}}",
                                        "", "", "l", calls)
        t |> equal(pre, "")
        t |> equal(length(calls), 1)
        if (length(calls) == 1) {
            t |> equal(calls[0]._function.name, "message_timeline")
            t |> equal(calls[0]._function.arguments, "\{\"query\": \"x\"}")
        }
        delete calls
    }
    t |> run("strict bare OpenAI call object is accepted") @(t : T?) {
        var calls : array<OaiToolCall>
        let pre = parse_tool_calls_auto("\{\"function\":\{\"name\":\"get_message_context\",\"arguments\":\{\"message_id\":7}}}",
                                        "", "", "b", calls)
        t |> equal(pre, "")
        t |> equal(length(calls), 1)
        delete calls
    }
    t |> run("ordinary JSON remains assistant content") @(t : T?) {
        var calls : array<OaiToolCall>
        let full = "\{\"answer\":42}"
        t |> equal(parse_tool_calls_auto(full, "", "", "n", calls), full)
        t |> equal(length(calls), 0)
        delete calls
    }
}

// ===== multi-model: two slots, "model" routing, per-slot caches surviving interleaved traffic =====

let MODEL2_PATH = path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf")
let TEST_PORT_MM = 18129   // 18120-18127 are test_openai_server_think.das's

// Two-slot variant of with_llama_server: tinyllama as the default slot "tiny", SmolLM2-135M as
// "smol" (backend pinned cpu — asserts the requested-vs-effective surface). Same thread/context
// discipline: both models load INSIDE the server thread.
def private with_llama_server2(path_a, path_b : string; port : int; blk : block<(base_url : string) : void>) {
    with_job_status(1) $(finished) {
        new_thread() @() {
            set_metal_mode(MetalMode.off)
            allow_cpu_prefill()   // multi-slot routing test: both slots serve on the CPU arm
            with_cpu_home() {   //! both slots load and serve on the CPU home, asked by name
                var ma <- load_model(path_a, QuantMode.q8)
                add_model(ma, "tiny")
                var mb <- load_model(path_b, QuantMode.q8)
                add_model(mb, "smol", SlotOpts(backend = "cpu"))
                set_default_model("tiny")
                set_default_max_tokens(4l)
                var surf <- {
                    "config" => JV((port = port, model = path_a, streams = 4)),
                    "sources" => JV((port = "cli")),
                    "authoritative" => JV(false),
                    "config_path" => JV(""),
                    "save_path" => JV(TEST_SAVE_PATH)
                }
                var sdoc = JV(surf)
                set_config_surface(write_json_compact(sdoc), TEST_SAVE_PATH, path_a)
                unsafe {
                    delete sdoc
                }
                run_server(port)   // blocks until POST /shutdown
            }
            finished |> notify_and_release
        }
        let ready = serve_clients(port, 600, "/v1/models", blk)   // up to ~60s: two loads + JIT
        finished |> join
        assert(ready, "dasllama two-slot server became ready")
    }
}

// POST /config with a speech roster: `asr` / `tts` saved as [[asr]] / [[tts]] tables, the one-path
// spelling of the same key still a string, and a bad roster an honest 400
def private check_speech_roster_save(t : T?; base_url : string) {
    POST("{base_url}/config",
         "\{\"asr\":[\{\"path\":\"a.gguf\",\"mmproj\":\"mm.gguf\",\"workers\":2},\{\"id\":\"big\",\"path\":\"b.gguf\"}],\"tts\":\"k.gguf\"}") $(resp) {
        t |> equal(int(resp.status_code), int(http_status.OK), string(resp.body))
    }
    var terr : string
    var troot = read_toml(fread(TEST_SAVE_PATH), terr)
    t |> success(troot != null, "the saved speech roster re-parses as TOML: {terr}")
    if (troot != null) {
        let av = troot?["asr"]
        t |> success(av != null && av.value is _array && length(av.value as _array) == 2, "[[asr]] survives the TOML round-trip")
        if (av != null && av.value is _array) {
            t |> equal((av.value as _array)[0]?["workers"] ?? 0l, 2l)
            t |> equal((av.value as _array)[1]?["id"] ?? "", "big")
        }
        t |> equal(troot?["tts"] ?? "", "k.gguf", "one TTS path stays the flat key")
        unsafe {
            delete troot
        }
    }
    remove(TEST_SAVE_PATH)
    let refused <- [
        "\{\"tts\":[\{\"path\":\"a.gguf\"},\{\"path\":\"dir/a.gguf\"}]}",       // two entries, one id (the stem)
        "\{\"asr\":[\{\"id\":\"x\"}]}",                                         // no path
        "\{\"tts\":[\{\"path\":\"a.gguf\",\"workers\":2}]}",                    // an ASR key on a TTS entry
        "\{\"asr\":[\{\"path\":\"a.gguf\",\"workers\":\"two\"}]}",              // a key of the wrong kind
        "\{\"models\":[\{\"path\":\"a.gguf\",\"default\":true},\{\"path\":\"b.gguf\",\"default\":true}]}"   // two defaults
    ]
    for (body in refused) {
        POST("{base_url}/config", body) $(resp) {
            t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST), body)
        }
    }
}

[test(description = "a two-model server routes each request to its own slot and keeps per-slot caches", timeout = 1200)]
def test_openai_server_multimodel(t : T?) {   // nolint:STYLE038 — one live two-slot server session per test: the routing assertions share that one boot
    t |> run("multi-model: routing + per-slot caches (needs tinyllama + SmolLM2-135M q8)") @(t : T?) {
        if (!jit_enabled()) {
            t |> skip("interpreted (dasLLAMA server test is JIT-only)")
            return
        }
        if (!stat(MODEL_PATH).is_valid || !stat(MODEL2_PATH).is_valid) {
            t |> skip("tinyllama/SmolLM2-135M not present (set DASLLAMA_MODELS_DIR)")
            return
        }
        with_llama_server2(MODEL_PATH, MODEL2_PATH, TEST_PORT_MM) $(base_url) {
            // /v1/models lists both slots
            GET("{base_url}/v1/models") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                let body = string(resp.body)
                t |> success(find(body, "\"tiny\"") >= 0, "default slot listed")
                t |> success(find(body, "\"smol\"") >= 0, "second slot listed")
            }
            // routed by "model": the response echoes the slot id
            POST("{base_url}/v1/chat/completions",
                 "\{\"model\":\"smol\",\"messages\":[\{\"role\":\"user\",\"content\":\"Say hi.\"}],\"max_tokens\":4}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null, "routed chat JSON parses")
                if (js != null) {
                    t |> equal(js?["model"] ?? "", "smol")
                    unsafe {
                        delete js
                    }
                }
            }
            // no "model" field -> the default slot serves and is echoed
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":\"Say hi.\"}],\"max_tokens\":4}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                if (js != null) {
                    t |> equal(js?["model"] ?? "", "tiny")
                    unsafe {
                        delete js
                    }
                }
            }
            // unknown model -> OpenAI-shaped 404
            POST("{base_url}/v1/chat/completions",
                 "\{\"model\":\"nope\",\"messages\":[\{\"role\":\"user\",\"content\":\"hi\"}]}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.NOT_FOUND))
                t |> success(find(string(resp.body), "model_not_found") >= 0, "404 carries model_not_found")
            }
            // POST /v1/models/activate: admin warm-switch — 200 flips the active slot; 404 on an
            // unknown id. The GPU rebind inside is a no-op on this rig (no tier armed).
            POST("{base_url}/v1/models/activate", "\{\"model\":\"smol\"}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                t |> success(find(string(resp.body), "\"model\":\"smol\"") >= 0, "activate echoes the slot")
            }
            GET("{base_url}/v1/stats") $(resp) {
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null, "post-activate stats JSON parses")
                if (js != null) {
                    t |> equal(js?["active_model"] ?? "", "smol")
                    unsafe {
                        delete js
                    }
                }
            }
            POST("{base_url}/v1/models/activate", "\{\"model\":\"nope\"}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.NOT_FOUND))
                t |> success(find(string(resp.body), "model_not_found") >= 0, "activate 404 carries model_not_found")
            }
            // THE directive test: slot caches survive interleaved traffic on another slot.
            // Same >1-page prompt on tiny twice, a smol request between them — the re-send must
            // hit tiny's prefix cache even though smol served in between.
            var long2 = ""
            for (_i in range(12)) {
                long2 += "Pack my box with five dozen liquor jugs. "
            }
            let body_a = "\{\"model\":\"tiny\",\"prompt\":\"{long2}\",\"max_tokens\":4}"
            POST("{base_url}/v1/completions", body_a) $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
            }
            POST("{base_url}/v1/completions", "\{\"model\":\"smol\",\"prompt\":\"Hello\",\"max_tokens\":2}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
            }
            POST("{base_url}/v1/completions", body_a) $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
            }
            // per-slot stats: roster present, the activation moved the default to smol,
            // smol's requested backend recorded, tiny's cache hit counted, smol's cache untouched
            GET("{base_url}/v1/stats") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var err : string
                var js = read_json(string(resp.body), err)
                t |> success(js != null, "stats JSON parses")
                if (js != null) {
                    let mv = js?["models"]
                    t |> success(mv != null && mv.value is _array, "stats carries a models roster")
                    if (mv != null && mv.value is _array) {
                        t |> equal(length(mv.value as _array), 2)
                        for (e in mv.value as _array) {
                            let nm = e?["name"] ?? ""
                            if (nm == "tiny") {
                                t |> success(!(e?["is_default"] ?? true), "the activate moved the default off tiny")
                                t |> success((e?["cached_tokens"] ?? 0l) > 0l, "tiny's prefix cache hit across the smol interleave")
                            } elif (nm == "smol") {
                                t |> success(e?["is_default"] ?? false, "the activate made smol the default")
                                t |> equal(e?["backend"] ?? "", "cpu")
                                t |> equal(e?["backend_effective"] ?? "", "cpu")
                                t |> equal(e?["cached_tokens"] ?? -1l, 0l)
                                t |> equal(e?["holds_gpu"] ?? true, false)
                                t |> equal(e?["served"] ?? "", "CPU")
                                t |> equal(e?["served_note"] ?? "?", "", "a slot that asked for the CPU has nothing holding it back")
                                t |> equal(e?["device_kv"] ?? true, false)
                            }
                        }
                    }
                    unsafe {
                        delete js
                    }
                }
            }
            // /v1/streams entries carry the model tag
            GET("{base_url}/v1/streams") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                t |> success(find(string(resp.body), "\"model\":\"tiny\"") >= 0, "stream cards tag their slot")
            }
            // POST /config with a [[models]] roster — validated, TOML round-trips as array-of-tables
            POST("{base_url}/config",
                 "\{\"port\":8123,\"models\":[\{\"name\":\"a\",\"path\":\"a.gguf\",\"backend\":\"cpu\",\"default\":true},\{\"name\":\"b\",\"path\":\"b.gguf\"}]}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
            }
            {
                let saved = fread(TEST_SAVE_PATH)
                t |> success(!empty(saved), "saved roster config readable")
                var terr : string
                var troot = read_toml(saved, terr)
                t |> success(troot != null, "saved roster config re-parses as TOML")
                if (troot != null) {
                    let mv = troot?["models"]
                    t |> success(mv != null && mv.value is _array, "[[models]] survives the TOML round-trip")
                    if (mv != null && mv.value is _array) {
                        t |> equal(length(mv.value as _array), 2)
                        t |> equal((mv.value as _array)[0]?["name"] ?? "", "a")
                        t |> equal((mv.value as _array)[0]?["backend"] ?? "", "cpu")
                    }
                    unsafe {
                        delete troot
                    }
                }
                remove(TEST_SAVE_PATH)
            }
            // roster validation: duplicate names, bad backend, missing path — honest 400s
            POST("{base_url}/config",
                 "\{\"models\":[\{\"name\":\"x\",\"path\":\"p.gguf\"},\{\"name\":\"x\",\"path\":\"q.gguf\"}]}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
            }
            POST("{base_url}/config",
                 "\{\"models\":[\{\"name\":\"x\",\"path\":\"p.gguf\",\"backend\":\"turbo\"}]}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
            }
            POST("{base_url}/config", "\{\"models\":[\{\"name\":\"x\"}]}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
            }
            check_speech_roster_save(t, base_url)
        }
    }
}

// S3/S4 conformance for the continuous-batching server wiring: SSE chunk framing on a streaming
// chat, the mandatory 400 on a prompt that cannot fit the context (the scheduler would panic), two
// client THREADS batching on one server (proven by /v1/stats peak_active >= 2), and disconnect
// eviction (an abandoned client's stream finishes "evicted", proven via stats), and graceful
// shutdown draining accepted work while rejecting new work. Same skip contract
// as test_openai_server; SmolLM2-135M — small, chatml template (real stop ids). In-dir like its
// siblings: a require path can't contain the '-' of "dasllama-server".

let STREAM_PORT = 18105   // 18099 + 2 = 18101 is test_openai_server.das's; 18097-18147 and 18150-18156 belong to the sibling suites
let STREAM_CTX = 1024l   // big enough that the eviction arm's 900-token budget outlasts a 1s client timeout

//! the bytes `t` holds on the host in a planar CPU-layout weight family (the planes a trimmed load drops)
def private host_plane_bytes(var t : Model) : int64 {
    var n = long_length(t.qblob) + long_length(t.qscales) + long_length(t.qscales16) + long_length(t.wblob)
    for (f in type<KqFmt>) {
        kq_plane_pair(t, f) $(var q : array<uint8>; var s : array<uint8>) {
            n += long_length(q) + long_length(s)
        }
    }
    return n
}

def private same_ids(a, b : array<int64>) : bool {
    return false if (length(a) != length(b))
    for (x, y in a, b) {
        return false if (x != y)
    }
    return true
}

//! slot `si`'s greedy tokens over a fixed prompt on a device-home session, or the panic text a step raised
def private slot_greedy(si : int; var why : string&) : array<int64> {
    var ids : array<int64>
    var s <- create_device_session(g_slots[si].model, KVDtype.f16)
    var prompt <- encode(g_slots[si].model, "Once upon a time, in a small village", true, false)
    try {
        generate(g_slots[si].model, s, prompt, SamplingParams(), 8l) $(id, _piece) {
            ids |> push(id)
            return true
        }
    } recover {
        why = clone_string(this_context().last_exception)
    }
    delete prompt
    delete s
    return <- ids
}

//! true where a discrete home takes `want`; on a box with none the asked load would fail by name before the claim, so
//! the want is withdrawn and the cell skips
def private discrete_home_takes(t : T?; want : GpuTierWant) : bool {
    set_gpu_tier_want(want)
    return true if (moe_gpu_tier_arm())
    set_gpu_tier_want(GpuTierWant())
    t |> skip("no discrete GPU home on this box (needs DASLLAMA_GPU=1 on a Vulkan or CUDA card)")
    return false
}

//! one GPU slot loaded the way main.das loads a non-cpu roster entry on a discrete home
def private boot_gpu_slot(path, name : string; want : GpuTierWant) {
    gpu_slot_load_begin()
    set_gpu_tier_want(want)
    gpu_residency_ask(1l, 256l)
    var m <- load_model(path, QuantMode.q8)
    add_model(m, name, SlotOpts(backend = "auto"), path)
    set_slot_gpu_want(name, want)
}

//! the two test files are present under JIT and a discrete GPU home takes the serving want, the runtime load policy set to
//! it; false with the skip said
def private discrete_home_ready(t : T?) : bool {
    if (!jit_enabled()) {
        t |> skip("interpreted (dasLLAMA server test is JIT-only)")
        return false
    }
    if (!stat(MODEL_PATH).is_valid || !stat(MODEL2_PATH).is_valid) {
        t |> skip("tinyllama/SmolLM2-135M not present (set DASLLAMA_MODELS_DIR)")
        return false
    }
    let want = vulkan_serving_want(GpuKnobs())
    set_runtime_load_policy(want, 256l)
    return discrete_home_takes(t, want)
}

//! slot "b" then the default slot "a" up on the discrete home, slot 0 switched in for its first turn and the card switched
//! back: that turn's greedy tokens, or none with the skip said and the server shut down
def private two_gpu_slots_up(t : T?) : array<int64> {
    var ref : array<int64>
    if (!discrete_home_ready(t)) {
        return <- ref
    }
    let want = vulkan_serving_want(GpuKnobs())
    boot_gpu_slot(MODEL_PATH, "b", want)
    if (g_gpu_owner != 0) {
        t |> skip("the discrete home did not take the slot (needs DASLLAMA_GPU=1 on a Vulkan or CUDA card)")
        shutdown_server()
        return <- ref
    }
    boot_gpu_slot(MODEL2_PATH, "a", want)
    set_default_model("a")
    t |> success(init_server(0, max_streams = 1l), "the start's check passes every GPU slot: {server_boot_refusal()}")
    t |> equal(g_gpu_owner, 1, "the default GPU slot holds the card after the start")
    activate_slot(0)
    var ref_why = ""
    ref <- slot_greedy(0, ref_why)
    t |> success(empty(ref_why) && length(ref) == 8, "the first turn on the card serves: {ref} {ref_why}")
    activate_slot(1)
    if (empty(ref)) {
        shutdown_server()
    }
    return <- ref
}

[test(description = "a two-GPU-slot start loads both slots on the discrete home: the slot that does not hold the card holds no CPU-layout weight plane and nothing on the card, and its switch-in serves the tokens its first turn on the card served", timeout = 1200)]
def test_openai_server_gpu_slot_park(t : T?) {
    t |> run("the non-holder holds its home's image alone and its switch-in serves (needs tinyllama + SmolLM2-135M q8, a discrete GPU home)") @(t : T?) {
        var ref <- two_gpu_slots_up(t)
        return if (empty(ref))
        var probe = Model()
        probe.qblob |> resize(16)
        t |> equal(host_plane_bytes(probe), 16l, "control: the plane count sees a planar family's bytes")
        delete probe
        t |> equal(g_gpu_owner, 1, "the switch back moved the card")
        t |> success(g_slots[0].model.planes_trimmed, "the non-holder loaded its home's trimmed image, not the CPU image")
        t |> equal(host_plane_bytes(g_slots[0].model), 0l, "the non-holder holds no CPU-layout weight plane")
        t |> success(!moe_gpu_resident_serves(g_slots[0].model), "the non-holder holds nothing on the card")
        activate_slot(0)
        t |> equal(g_gpu_owner, 0, "the switch-in moved the card")
        t |> equal(g_slots[0].backend_effective, "gpu:resident", "the switch-in armed the whole-model driver: {g_slots[0].resident_decline}")
        var why = ""
        var ids <- slot_greedy(0, why)
        t |> success(empty(why) && same_ids(ids, ref), "the switch-in serves the first turn's own tokens ({ids} vs {ref}; {why})")
        t |> equal(host_plane_bytes(g_slots[1].model), 0l, "the slot the switch-in evicted holds no CPU-layout weight plane either")
        delete ref
        delete ids
        shutdown_server()
    }
}

let private REGIONS_PAST_THE_CARD = 4_000_000l   //! K/V regions at a slot's context whose bytes pass any card's memory

[test(description = "a GPU slot with no weight plane on the host whose switch-in lands no driver on the card refuses a request that arrives after it, the server stepping on with no engine call made for it; once the card has changed hands its switch-in arms again and serves the first turn's tokens", timeout = 1200)]
def test_openai_server_gpu_slot_rearm_failed(t : T?) {
    t |> run("a slot whose re-arm failed keeps refusing, then serves after the card changed hands (needs tinyllama + SmolLM2-135M q8, a discrete GPU home)") @(t : T?) {
        var ref <- two_gpu_slots_up(t)
        return if (empty(ref))
        t |> success(g_slots[0].model.planes_trimmed, "the slot holds no weight plane on the host")
        let streams_asked = g_slots[0].gpu_ask_streams
        g_slots[0].gpu_ask_streams = REGIONS_PAST_THE_CARD
        activate_slot(0)
        t |> equal(g_gpu_owner, 0, "the failed switch-in left the slot the card's holder")
        t |> success(g_slots[0].backend_effective != "gpu:resident", "... with no driver armed ({g_slots[0].backend_effective}: {g_slots[0].resident_decline})")
        let evals0 = g_slots[0].sched.prefill_evals
        var late <- PendingReq(id = 900001l, params = SamplingParams(), max_new = 4l)
        late.prompt <- encode(g_slots[0].model, "Once upon a time, in a small village", true, false)
        t |> success(submit(g_slots[0].model, g_slots[0].sched, late), "a request arrives after the failed switch-in")
        let why = panic_text() $ {
            for (_ in range(8)) {
                update_server()
            }
        }
        t |> success(empty(why), "the server steps on past the request: '{why}'")
        t |> equal(n_active(g_slots[0].sched) + n_queued(g_slots[0].sched), 0l, "the request left the slot refused, not waiting")
        t |> equal(g_slots[0].sched.prefill_evals, evals0, "... with no engine call made for it")
        t |> success(g_slots[0].backend_effective != "gpu:resident", "the refusal re-armed nothing: the card has not changed hands")
        g_slots[0].gpu_ask_streams = streams_asked
        activate_slot(1)
        activate_slot(0)
        t |> equal(g_slots[0].backend_effective, "gpu:resident", "after the card changed hands the switch-in arms the driver: {g_slots[0].resident_decline}")
        var served_why = ""
        var ids <- slot_greedy(0, served_why)
        t |> success(empty(served_why) && same_ids(ids, ref), "... and serves the first turn's own tokens ({ids} vs {ref}; {served_why})")
        delete ref
        delete ids
        shutdown_server()
    }
}

//! slot `si`'s greedy tokens over the fixed prompt on a host session (a CPU slot's), or the panic text a step raised
def private slot_greedy_host(si : int; var why : string&) : array<int64> {
    var ids : array<int64>
    var s <- create_session(g_slots[si].model, KVDtype.f16)
    var prompt <- encode(g_slots[si].model, "Once upon a time, in a small village", true, false)
    try {
        generate(g_slots[si].model, s, prompt, SamplingParams(), 8l) $(id, _piece) {
            ids |> push(id)
            return true
        }
    } recover {
        why = clone_string(this_context().last_exception)
    }
    delete prompt
    delete s
    return <- ids
}

[test(description = "a start with a GPU slot and a `backend = \"cpu\"` slot loads the cpu slot on the CPU home - the planar image, whatever the environment asks - the start passing and its turn serving on the host, while the same file loaded under the GPU ask takes its home's trimmed image (the control)", timeout = 1200)]
def test_openai_server_cpu_slot_on_cpu_home(t : T?) {
    t |> run("the cpu slot loads and serves on the CPU home beside a GPU slot (needs tinyllama + SmolLM2-135M q8, a discrete GPU home)") @(t : T?) {
        return if (!discrete_home_ready(t))
        let want = vulkan_serving_want(GpuKnobs())
        set_gpu_tier_want(want)
        gpu_residency_ask(1l, 256l)
        var gpu_load <- slot_load_model(MODEL_PATH, QuantMode.q8, "auto")
        if (!gpu_load.planes_trimmed) {
            t |> skip("the discrete home did not take the load (needs DASLLAMA_GPU=1 on a Vulkan or CUDA card)")
            delete gpu_load
            return
        }
        t |> equal(host_plane_bytes(gpu_load), 0l, "the control: the same file under the GPU ask is its home's trimmed image")
        moe_gpu_drop_model()
        delete gpu_load
        boot_gpu_slot(MODEL2_PATH, "a", want)
        t |> equal(g_gpu_owner, 0, "the GPU slot holds the card")
        set_gpu_tier_want(GpuTierWant())
        var c <- slot_load_model(MODEL_PATH, QuantMode.q8, "cpu")
        t |> success(!c.planes_trimmed && host_plane_bytes(c) > 0l, "the cpu slot loaded the CPU home's planar image")
        add_model(c, "c", SlotOpts(backend = "cpu"), MODEL_PATH)
        set_default_model("a")
        t |> success(init_server(0, max_streams = 1l), "the start passes with the cpu slot: {server_boot_refusal()}")
        activate_slot(1)
        t |> equal(g_slots[1].backend_effective, "cpu", "the cpu slot serves on the CPU home")
        var why = ""
        var ids <- slot_greedy_host(1, why)
        t |> success(empty(why) && length(ids) == 8, "the cpu slot's turn serves on the host: {ids} {why}")
        delete ids
        shutdown_server()
    }
}

let TEST_PORT_CPU_SLOT = 18232           //! beside 18230-18231, the collection boots
let TEST_PORT_CPU_SLOT_CONTROL = 18233

//! how /v1/stats says the one slot of a spawned boot whose roster entry asks `backend` is served, once a prompt longer than
//! the CPU-prefill guard's length answered; "" when the boot never served
def private spawned_slot_served(t : T?; port : int; backend : string) : string {
    var served = ""
    let config = "[[models]]\nname = \"smol\"\npath = \"{MODEL2_PATH}\"\nbackend = \"{backend}\"\n"
    let none : array<string>
    //! no CPU intent declared by the environment: the Metal build's CPU-prefill tripwire stands down for the CPU home alone
    let env <- ["DASLLAMA_IMAGE=0", "DASLLAMA_CPU_PREFILL=0"]
    with_spawned_server(t, "the backend = {backend} boot", port, none, config, env) $(base_url) {
        let u = chat_usage(base_url, "\{\"messages\":[\{\"role\":\"user\",\"content\":\"The lighthouse keeper climbed the spiral stairs every evening at dusk, lit the great lamp, wound the clockwork that turned the lens, and wrote the weather in his log. Say what he wrote tonight.\"}],\"max_tokens\":8}")
        t |> success(u.prompt > 32 && u.completion > 0, "backend = {backend}: a {u.prompt}-token prompt answered {u.completion} tokens")
        with_stats(base_url) $(js) {
            served = js?["models"]?[0]?["served"] ?? ""
        }
    }
    return served
}

[test(description = "on a box whose GPU home is Metal a `backend = \"cpu\"` slot loads and serves on the CPU home, a long prompt prefilling on the host, where the same entry with backend = auto takes the Metal home (the control)", timeout = 1200)]
def test_openai_server_cpu_slot_on_a_metal_box(t : T?) {
    return if (model_missing(t, MODEL2_PATH))
    if (!has_prefill_override("metal")) {
        t |> skip("no Metal driver in this build: the box's GPU home is not Metal")
        return
    }
    t |> equal(spawned_slot_served(t, TEST_PORT_CPU_SLOT, "cpu"), "CPU", "backend = cpu: the slot is the CPU home's")
    let control = spawned_slot_served(t, TEST_PORT_CPU_SLOT_CONTROL, "auto")
    t |> success(starts_with(control, "GPU (Metal)"), "the control: backend = auto takes the Metal home ({control})")
}

let TEST_PORT_WORKERS = 18234   //! 18234 .. 18237: the worker-home boots, beside 18232-18233
let KITTEN_PATH = path_join(models_dir(), "kitten-nano.gguf")
let RU_EN_PATH = path_join(models_dir(), "bergamot/ru-en-base-memory/model.ruen.intgemm.alphas.bin")
let EMB_PATH = path_join(models_dir(), "Qwen3-Embedding-0.6B-Q8_0.gguf")

//! `body` POSTed to `route`: whether it answered 200
def private post_ok(base_url, route, body : string) : bool {
    var ok = false
    POST("{base_url}{route}", body) $(resp) {
        ok = resp != null && resp.status_code == http_status.OK
    }
    return ok
}

//! the Metal objects a boot under the Metal mode leaves live once its workers answered a request each - the TTS and
//! translation workers where `speech`, and the embedder whose entry asks `embed_backend` - over the count before it;
//! `server_cpu` is the server's CPU home (`gpu = off`). -1 when the boot never served.
def private worker_boot_metal_growth(t : T?; port : int; server_cpu, speech : bool; embed_backend : string) : int64 {
    var grown = -1l
    let image_was = env_value_of("DASLLAMA_IMAGE")
    set_env_variable("DASLLAMA_IMAGE", "0")   // the workers' contexts read it at their start: no image beside the stocked models
    let before = metal_objects_live()
    with_job_status(1) $(finished) {
        new_thread() <| @capture(= finished, = port, = server_cpu, = speech, = embed_backend) {
            set_metal_mode(MetalMode.required)   // the engine's mode the workers would take
            set_server_cpu_home(server_cpu)
            if (speech) {
                add_tts_model(KITTEN_PATH)
                configure_translators([RU_EN_PATH])
            }
            add_embedding_model(EMB_PATH, "embedder", QuantMode.q8, 64l, GpuTierWant(), embed_backend)
            run_server(port, max_streams = 1l)   // blocks until POST /shutdown
            finished |> notify_and_release
        }
        let ready = serve_clients(port, 1200, "/v1/models") $(base_url) {
            if (speech) {
                t |> success(post_ok(base_url, "/v1/audio/speech", "\{\"model\":\"kitten-nano\",\"input\":\"Hello there.\"}"), "the TTS worker speaks")
                t |> success(post_ok(base_url, "/translate", "\{\"q\":\"Привет, мир.\",\"source\":\"ru\",\"target\":\"en\"}"), "the translator answers")
            }
            t |> success(post_ok(base_url, "/v1/embeddings", "\{\"model\":\"embedder\",\"input\":\"hello\"}"), "the embedder answers")
            grown = metal_objects_live() - before
        }
        finished |> join
        t |> success(ready, "the worker boot on {port} served")
    }
    set_env_variable("DASLLAMA_IMAGE", image_was)
    return grown
}

[test(description = "a server on the CPU home (gpu = off) loads and serves its TTS, translation and embedding workers there and leaves no Metal object, where the same boot under the Metal mode puts them on Metal (the control)", timeout = 1200)]
def test_openai_server_cpu_home_workers(t : T?) {
    return if (model_missing(t, [KITTEN_PATH, path_join(models_dir(), "tts_g2p.bin"), RU_EN_PATH, EMB_PATH]))
    if (metal_objects_live() < 0l) {
        t |> skip("no Metal driver in this build: the CPU home is the only home")
        return
    }
    t |> equal(worker_boot_metal_growth(t, TEST_PORT_WORKERS, true, true, ""), 0l, "gpu = off: no worker put an object on Metal")
    let control = worker_boot_metal_growth(t, TEST_PORT_WORKERS + 1, false, true, "")
    t |> success(control > 0l, "the control: under the Metal mode the workers serve on Metal ({control} objects)")
}

[test(description = "an embedding entry with backend = cpu loads and serves on the CPU home beside a Metal-mode engine and leaves no Metal object, where backend = auto puts it on Metal (the control)", timeout = 1200)]
def test_openai_server_cpu_embedder(t : T?) {
    return if (model_missing(t, EMB_PATH))
    if (metal_objects_live() < 0l) {
        t |> skip("no Metal driver in this build: the CPU home is the only home")
        return
    }
    t |> equal(worker_boot_metal_growth(t, TEST_PORT_WORKERS + 2, false, false, "cpu"), 0l, "backend = cpu: the embedder put no object on Metal")
    let control = worker_boot_metal_growth(t, TEST_PORT_WORKERS + 3, false, false, "")
    t |> success(control > 0l, "the control: backend = auto serves it on Metal ({control} objects)")
}

let E2B_PATH = path_join(models_dir(), "gemma-4-E2B-it-Q8_0.gguf")
let E2B_MMPROJ_PATH = path_join(models_dir(), "mmproj-gemma-4-E2B-it-bf16.gguf")
let TEST_PORT_GPU_LOAD = 18195   // beside 18194, the slot-files boot

[test(description = "a runtime load of a GPU slot whose streams cannot all live on the card - an image projector armed on it - answers 400 naming the projector, the slot unwound and the server still serving, where the same route loads a plain GPU model onto the card", timeout = 1800)]
def test_openai_server_runtime_load_refusal(t : T?) {
    t |> run("the runtime load refuses a projector-armed GPU slot by name (needs tinyllama, SmolLM2-135M, gemma-4-E2B + its mmproj, a discrete GPU home)") @(t : T?) {
        if (!jit_enabled()) {
            t |> skip("interpreted (dasLLAMA server test is JIT-only)")
            return
        }
        if (!stat(MODEL_PATH).is_valid || !stat(MODEL2_PATH).is_valid || !stat(E2B_PATH).is_valid || !stat(E2B_MMPROJ_PATH).is_valid) {
            t |> skip("tinyllama / SmolLM2-135M / gemma-4-E2B-it-Q8_0 + mmproj not present (set DASLLAMA_MODELS_DIR)")
            return
        }
        let takes = discrete_home_takes(t, vulkan_serving_want(GpuKnobs()))
        set_gpu_tier_want(GpuTierWant())   //! the server's own thread asks for itself
        return if (!takes)
        with_job_status(1) $(finished) {
            new_thread() @() {
                let want = vulkan_serving_want(GpuKnobs())
                set_runtime_load_policy(want, 256l)
                boot_gpu_slot(MODEL_PATH, "tiny", want)
                set_default_max_tokens(4l)
                run_server(TEST_PORT_GPU_LOAD, 1l)
                finished |> notify_and_release
            }
            let ready = serve_clients(TEST_PORT_GPU_LOAD, 600, "/v1/models") $(base_url) {
                var on_card = false
                POST("{base_url}/v1/models/load", "\{\"path\":{json_str(MODEL2_PATH)},\"id\":\"smol\",\"ctx\":256}") $(resp) {
                    let body = string(resp.body)
                    t |> equal(int(resp.status_code), int(http_status.OK), body)
                    on_card = find(body, "gpu:resident") >= 0
                }
                if (!on_card) {
                    t |> skip("the discrete home did not take the runtime load (needs DASLLAMA_GPU=1 on a Vulkan or CUDA card)")
                    return
                }
                POST("{base_url}/v1/models/load", "\{\"path\":{json_str(E2B_PATH)},\"id\":\"e2b\",\"ctx\":256,\"image_mmproj\":{json_str(E2B_MMPROJ_PATH)},\"activate\":false}") $(resp) {
                    let body = string(resp.body)
                    t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST), body)
                    t |> success(find(body, "refused") >= 0 && find(body, "projector") >= 0, "the refusal names the projector: {body}")
                }
                GET("{base_url}/v1/models") $(resp) {
                    let body = string(resp.body)
                    t |> success(find(body, "\"e2b\"") < 0 && find(body, "\"smol\"") >= 0, "the refused slot is unwound, the loaded one stays: {body}")
                }
                POST("{base_url}/v1/chat/completions", "\{\"model\":\"smol\",\"messages\":[\{\"role\":\"user\",\"content\":\"Say hi.\"}],\"max_tokens\":4}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.OK), "the server still serves on the card after the refusal: {resp.body}")
                }
            }
            finished |> join
            t |> success(ready, "the GPU server became ready")
        }
    }
}

let STREAM_MODEL_PATH = path_join(models_dir(), "SmolLM2-135M-Instruct-Q8_0.gguf")

def private stream_model_missing(t : T?) : bool => model_missing(t, STREAM_MODEL_PATH)

// Start the server on a dedicated thread (model loaded in-thread — g_model is per-context), wait
// until it answers /v1/models, run the block, POST /shutdown, join. Caps the context to STREAM_CTX.
// `streams` and the stream `interval` are the server context's own: set in-thread, they end with it.
def private with_stream_server(t : T?; model_path : string; port : int; streams : int64 = 4l; interval : int64 = 1l; blk : block<(base_url : string) : void>) {
    with_job_status(1) $(finished) {
        new_thread() @() {
            allow_cpu_prefill()   // SSE-framing test: CPU serving is the intent
            var m <- load_model(model_path, QuantMode.q8)
            m.config.seq_len = min(m.config.seq_len, STREAM_CTX)
            set_model(m, "test-llm-stream")
            set_stream_interval(interval)
            run_server(port, streams)
            finished |> notify_and_release
        }
        let ready = serve_clients(port, 300, "/v1/models", blk)   // up to ~30s for load + JIT
        finished |> join
        t |> success(ready, "dasllama server became ready")
    }
}


// chat.completion.chunk mirror shapes (from_JV defaults the fields a chunk omits)
struct private ChunkDelta {
    @optional role : string
    @optional content : string
}
struct private ChunkChoice {
    delta : ChunkDelta
    @optional finish_reason : string
}
struct private Chunk {
    @rename = "object" _object : string
    choices : array<ChunkChoice>
}

// non-streaming chat.completion mirror shapes
struct private RespMsg {
    content : string
}
struct private RespChoice {
    message : RespMsg
    finish_reason : string
}
struct private RespUsage {
    prompt_tokens : int64
    completion_tokens : int64
    total_tokens : int64
}
struct private ChatResp {
    @rename = "object" _object : string
    choices : array<RespChoice>
    usage : RespUsage
}

// one concurrent client's verdict, shipped back over the channel (asserts live on the main thread)
struct ClientResult {
    status : int
    ok : int   // 1 = valid chat.completion with non-empty content
}

[test(description = "streaming chat frames SSE correctly, reports usage on request, truncates or refuses long prompts, batches concurrent clients, evicts disconnects and drains on shutdown", timeout = 1200)]
def test_openai_server_stream(t : T?) {   // nolint:STYLE038 — one live server session: every SSE-framing assertion runs against that one boot
    if (stream_model_missing(t)) {
        return
    }
    with_stream_server(t, STREAM_MODEL_PATH, STREAM_PORT) $(base_url) {
        t |> run("streaming chat: SSE framing (role delta, content chunks, finish, [DONE])") @(t : T?) {
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":\"Say hi.\"}],\"max_tokens\":6,\"stream\":true}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var datas <- sse_datas(string(resp.body))
                t |> success(length(datas) >= 3, "role + terminating chunk + [DONE] at minimum (got {length(datas)} events)")
                if (length(datas) < 3) {
                    return
                }
                t |> equal(datas[length(datas) - 1], "[DONE]")
                var perr = ""
                var js0 = read_json(datas[0], perr)
                t |> success(js0 != null, "first chunk parses")
                if (js0 != null) {
                    let c = from_JV(js0, type<Chunk>)
                    t |> equal(c._object, "chat.completion.chunk")
                    t |> success(length(c.choices) == 1, "one choice per chunk")
                    if (length(c.choices) == 1) {
                        t |> equal(c.choices[0].delta.role, "assistant")
                    }
                    unsafe {
                        delete js0
                    }
                }
                var content_events = 0
                var finish = ""
                for (i in range(1, length(datas) - 1)) {
                    var jsi = read_json(datas[i], perr)
                    if (jsi != null) {
                        let c = from_JV(jsi, type<Chunk>)
                        if (length(c.choices) == 1) {
                            if (!empty(c.choices[0].delta.content)) {
                                content_events ++
                            }
                            if (!empty(c.choices[0].finish_reason)) {
                                finish = c.choices[0].finish_reason
                            }
                        }
                        unsafe {
                            delete jsi
                        }
                    }
                }
                t |> success(content_events >= 1, "at least one content delta ({content_events})")
                t |> success(finish == "stop" || finish == "length", "terminating chunk carries finish_reason (got '{finish}')")
                delete datas
            }
        }
        t |> run("stream_options.include_usage: the stream ends on a usage chunk, and only when asked") @(t : T?) {
            for (route, payload in ["chat/completions", "completions"],
                 ["\"messages\":[\{\"role\":\"user\",\"content\":\"Say hi.\"}]", "\"prompt\":\"Once upon a time\""]) {
                POST("{base_url}/v1/{route}",
                     "\{{payload},\"max_tokens\":6,\"stream\":true,\"stream_options\":\{\"include_usage\":true}}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.OK))
                    var inscope datas <- sse_datas(string(resp.body))
                    t |> success(length(datas) >= 3, "{route}: a usage chunk and [DONE] behind the reply ({length(datas)} events)")
                    if (length(datas) >= 3) {
                        t |> equal(datas[length(datas) - 1], "[DONE]")
                        var perr = ""
                        var js = read_json(datas[length(datas) - 2], perr)
                        t |> success(js != null, "{route}: the usage chunk parses")
                        if (js != null) {
                            let np = js?["usage"]?["prompt_tokens"] ?? 0l
                            let ng = js?["usage"]?["completion_tokens"] ?? 0l
                            t |> success(np > 0l, "{route}: prompt tokens counted ({np})")
                            t |> success(ng >= 1l && ng <= 6l, "{route}: completion tokens inside the budget ({ng})")
                            t |> equal(js?["usage"]?["total_tokens"] ?? 0l, np + ng, "{route}: the total is the sum")
                            t |> success((js?["usage"]?["prompt_tokens_details"]?["cached_tokens"] ?? -1l) >= 0l, "{route}: the cache hit rides the details")
                            t |> success((js?["timings"]?["ttft_ms"] ?? 0.0) > 0.0, "{route}: the server's own time to first token")
                            t |> equal(length((js?["choices"]).value as _array), 0, "{route}: the usage chunk carries no choice")
                            unsafe {
                                delete js
                            }
                        }
                    }
                    delete datas
                }
                POST("{base_url}/v1/{route}", "\{{payload},\"max_tokens\":6,\"stream\":true}") $(resp) {
                    t |> success(find(string(resp.body), "\"usage\"") < 0, "{route}: a stream that did not ask carries no usage chunk")
                }
            }
        }
        t |> run("over-long prompt answers 400 before the scheduler (mandatory pre-check)") @(t : T?) {
            let big = build_string() $(w) {
                for (_i in range(1400)) {   // ~1400 tokens — far beyond the STREAM_CTX-token context
                    w |> write("word ")
                }
            }
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":\"{big}\"}],\"max_tokens\":4}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.BAD_REQUEST))
                var perr = ""
                var js = read_json(string(resp.body), perr)
                t |> success(js != null, "error body parses")
                if (js != null) {
                    t |> equal(js?["error"]?["type"] ?? "", "invalid_request_error")
                    unsafe {
                        delete js
                    }
                }
            }
        }
        t |> run("auto truncation drops oldest turns and reserves output space") @(t : T?) {
            let old_turn = build_string() $(w) {
                for (_i in range(1400)) {
                    w |> write("obsolete ")
                }
            }
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":\"{old_turn}\"}," +
                 "\{\"role\":\"assistant\",\"content\":\"Understood.\"}," +
                 "\{\"role\":\"user\",\"content\":\"Answer with OK.\"}]," +
                 "\"max_tokens\":4,\"truncation\":\"auto\"}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var perr = ""
                var js = read_json(string(resp.body), perr)
                t |> success(js != null, "response body parses")
                if (js != null) {
                    let cr = from_JV(js, type<ChatResp>)
                    t |> equal(cr._object, "chat.completion")
                    t |> equal(length(cr.choices), 1)
                    t |> success(cr.usage.prompt_tokens < 128l,
                                 "old turn was removed from the rendered prompt ({cr.usage.prompt_tokens} tokens remain)")
                    unsafe {
                        delete js
                    }
                }
            }
        }
        t |> run("two concurrent clients batch on one server (peak_active >= 2 via /v1/stats)") @(t : T?) {
            with_channel(2) $(ch) {
                for (ti in range(2)) {
                    let prompt_txt = ti == 0 ? "Once upon a time" : "The little robot"
                    new_thread() @() {
                        var r = ClientResult()
                        POST("{base_url}/v1/chat/completions",
                             "\{\"messages\":[\{\"role\":\"user\",\"content\":\"{prompt_txt}\"}],\"max_tokens\":48}") $(resp) {
                            if (resp != null) {
                                r.status = int(resp.status_code)
                                var perr = ""
                                var js = read_json(string(resp.body), perr)
                                if (js != null) {
                                    let cr = from_JV(js, type<ChatResp>)
                                    if (cr._object == "chat.completion" && length(cr.choices) == 1) {
                                        r.ok = !empty(cr.choices[0].message.content) ? 1 : 0
                                    }
                                    unsafe {
                                        delete js
                                    }
                                }
                            }
                        }
                        ch |> push_clone(r)
                        ch |> notify_and_release
                    }
                }
                var got = 0
                var all_ok = true
                ch |> for_each_clone() $(r : ClientResult#) {
                    got ++
                    all_ok &&= r.status == 200 && r.ok == 1
                }
                t |> equal(got, 2)
                t |> success(all_ok, "both concurrent chat requests returned a valid completion")
            }
            GET("{base_url}/v1/stats") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
                var perr = ""
                var js = read_json(string(resp.body), perr)
                t |> success(js != null, "stats parses")
                if (js != null) {
                    let peak = js?["peak_active"] ?? 0l
                    let steps = js?["decode_steps"] ?? 0l
                    let gen = js?["gen_tokens"] ?? 0l
                    let fin = js?["finished"] ?? 0l
                    t |> success(peak >= 2l, "peak_active >= 2 — the streams were concurrent (got {peak})")
                    t |> success(steps > 0l, "decode steps counted ({steps})")
                    t |> success(gen > 0l, "generated tokens counted ({gen})")
                    t |> success(fin >= 3l, "finished streams counted across the run ({fin})")
                    unsafe {
                        delete js
                    }
                }
            }
        }
        t |> run("disconnected client is evicted mid-generation (observed via /v1/stats)") @(t : T?) {
            // Non-streaming: the client receives ZERO bytes until finish, so its 1s idle-read
            // timeout fires deterministically while the server is still generating the 900-token
            // budget (a 135M model is nowhere near 900 tok/s); the serve loop's
            // is_writer_connected poll then evicts the stream and reaps its session.
            with_http_request() $(var req) {
                req.method = http_method.POST
                req.url := "{base_url}/v1/chat/completions"
                req.body := "\{\"messages\":[\{\"role\":\"user\",\"content\":\"Tell me a very long story.\"}],\"max_tokens\":900}"
                set_content_type(req, "application/json")
                set_timeout(req, 1)
                request(req) $(_resp) {}   // times out — the abort IS the test stimulus
            }
            var evicted = 0l
            for (_attempt in range(300)) {   // up to ~30s; generation stops at eviction, so usually instant
                GET("{base_url}/v1/stats") $(resp) {
                    if (resp != null && resp.status_code == http_status.OK) {
                        var perr = ""
                        var js = read_json(string(resp.body), perr)
                        if (js != null) {
                            evicted = js?["evicted"] ?? 0l
                            unsafe {
                                delete js
                            }
                        }
                    }
                }
                if (evicted >= 1l) {
                    break
                }
                sleep(100u)
            }
            t |> success(evicted >= 1l, "the abandoned stream was evicted (evicted = {evicted})")
            // the server survives the eviction and still serves
            POST("{base_url}/v1/chat/completions",
                 "\{\"messages\":[\{\"role\":\"user\",\"content\":\"Hi\"}],\"max_tokens\":4}") $(resp) {
                t |> equal(int(resp.status_code), int(http_status.OK))
            }
        }
        t |> run("prefix cache: a request served off the cache repeats itself token for token, warm run cached") @(t : T?) {
            // The rendered prompt spans whole pages (server default P = 64). The cold run prefills the prompt as a
            // batch; a cached run attaches every row but the last token's and evals that one alone, and a row
            // evaled alone and in a batch differ in rounding - so the two cached runs must agree token for token,
            // and the cold run need not match them.
            let user = ("Tell me about a little robot who lives in a small village near the mountains" +
                " and spends every evening counting the birds that cross the sky above the old bakery" +
                " while dreaming about the day it will finally learn to fly like them." +
                " The robot keeps a careful notebook of every sparrow, swallow and crow it has ever" +
                " counted, and the baker sometimes leaves a warm roll on the windowsill for it." +
                " In winter the birds are fewer, so the robot recounts the old pages and wonders" +
                " whether the mountains are lonely too. Please tell the story slowly and gently.")
            let body = "\{\"messages\":[\{\"role\":\"user\",\"content\":\"{user}\"}],\"max_tokens\":24}"
            var replies : array<string>
            for (_round in range(3)) {
                POST("{base_url}/v1/chat/completions", body) $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.OK))
                    var perr = ""
                    var js = read_json(string(resp.body), perr)
                    if (js != null) {
                        let cr = from_JV(js, type<ChatResp>)
                        if (length(cr.choices) == 1) {
                            replies |> push("{cr.choices[0].message.content}\t{cr.choices[0].finish_reason}")
                        }
                        unsafe {
                            delete js
                        }
                    }
                }
            }
            t |> equal(3, length(replies))
            if (length(replies) == 3) {
                t |> success(!empty(replies[0]), "cold reply non-empty")
                t |> success(!empty(replies[1]), "cached reply non-empty")
                t |> equal(replies[1], replies[2])
            }
            GET("{base_url}/v1/stats") $(resp) {
                var perr = ""
                var js = read_json(string(resp.body), perr)
                t |> success(js != null, "stats parses")
                if (js != null) {
                    let cached = js?["cached_tokens"] ?? 0l
                    let pages = js?["prefix_pages"] ?? 0l
                    t |> success(cached >= 64l, "the warm run attached at least one full page ({cached} tokens)")
                    t |> success(pages > 0l, "the prefix cache retains pages ({pages})")
                    unsafe {
                        delete js
                    }
                }
            }
            delete replies
        }
        t |> run("graceful shutdown drains accepted work and rejects new work") @(t : T?) {
            with_channel(1) $(ch) {
                new_thread() @() {
                    var result = ClientResult()
                    POST("{base_url}/v1/completions",
                         "\{\"prompt\":\"Once upon a time\",\"max_tokens\":900}") $(resp) {
                        if (resp != null) {
                            result.status = int(resp.status_code)
                            result.ok = !empty(resp.body) ? 1 : 0
                        }
                    }
                    ch |> push_clone(result)
                    ch |> notify_and_release
                }
                var active = 0l
                for (_attempt in range(300)) {
                    GET("{base_url}/v1/stats") $(resp) {
                        if (resp != null && resp.status_code == http_status.OK) {
                            var perr = ""
                            var js = read_json(string(resp.body), perr)
                            if (js != null) {
                                active = js?["active"] ?? 0l
                                unsafe {
                                    delete js
                                }
                            }
                        }
                    }
                    if (active >= 1l) {
                        break
                    }
                    sleep(100u)
                }
                t |> success(active >= 1l, "a completion was active before shutdown")
                POST("{base_url}/shutdown", "") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.OK))
                }
                POST("{base_url}/v1/completions",
                     "\{\"prompt\":\"new work\",\"max_tokens\":4}") $(resp) {
                    t |> equal(int(resp.status_code), int(http_status.SERVICE_UNAVAILABLE))
                }
                var completed = 0
                ch |> for_each_clone() $(result : ClientResult#) {
                    completed++
                    t |> equal(result.status, int(http_status.OK))
                    t |> equal(result.ok, 1)
                }
                t |> equal(completed, 1)
            }
        }
    }
}

let STREAM_INTERVAL_FIRST_PORT = 18106   //! the interval-4 boot takes the next port, the two-slot boot the one after

[test(description = "while a server's one stream slot is busy, a greedy streamed chat under stream interval 4 arrives in fewer content events than under interval 1 and no fewer than a quarter of them, its first event the interval-1 reply's first, every event's JSON parsing and its joined content byte-identical to the interval-1 reply's; with a stream slot free, interval 4 sends every token alone", timeout = 1200)]
def test_openai_server_stream_interval(t : T?) {
    return if (stream_model_missing(t))
    let body = "\{\"messages\":[\{\"role\":\"user\",\"content\":\"Count from one to forty in words, separated by commas.\"}],\"max_tokens\":24,\"temperature\":0,\"stream\":true}"
    var replies : array<StreamTally>
    for (interval, slots, port in fixed_array(1l, 4l, 4l), fixed_array(1l, 1l, 2l), range(STREAM_INTERVAL_FIRST_PORT, STREAM_INTERVAL_FIRST_PORT + 3)) {
        with_stream_server(t, STREAM_MODEL_PATH, port, slots, interval) $(base_url) {
            replies |> push(stream_tally(base_url, body))
        }
    }
    t |> equal(length(replies), 3, "the three boots answered")
    return if (length(replies) != 3)
    let each = replies[0]
    let held = replies[1]
    let free = replies[2]
    to_log(LOG_INFO, "stream interval: {each.n_content} content events at 1, {held.n_content} at 4\n")
    t |> success(each.n_content >= 8, "interval 1 sends a reply long enough to hold ({each.n_content} content events)")
    t |> success(held.n_content < each.n_content, "interval 4 sends fewer content events ({held.n_content} < {each.n_content})")
    t |> success(held.n_content * 4 >= each.n_content, "... and no event holds more than four steps' tokens ({held.n_content} x 4 >= {each.n_content})")
    t |> equal(held.first_content, each.first_content, "the turn's first token leaves alone")
    t |> equal(held.content, each.content, "the joined content is the interval-1 reply's, byte for byte")
    t |> equal(free.n_content, each.n_content, "with a stream slot free, interval 4 sends every token as it is made")
    t |> equal(free.content, each.content, "... and the same reply")
    t |> equal(each.n_unparsed + held.n_unparsed + free.n_unparsed, 0, "every event's JSON parses")
    delete replies
}

let TEST_PORT_GC = 18230
let TEST_PORT_GC_STRESS = 18231
let GC_SAFE_POINT_WAIT_MS = 1500u

def private four_chats_at_once(base_url : string; cycle : int) : int {
    var answered = 0
    with_atomic32() $(ok_count) {
        with_job_status(4) $(done) {
            for (k in range(4)) {
                new_thread() <| @capture(= base_url, = ok_count, = done, = cycle, = k) {
                    POST("{base_url}/v1/chat/completions",
                         "\{\"messages\":[\{\"role\":\"user\",\"content\":\"Request {cycle}-{k}. Write three short sentences about the sea in winter.\"}],\"max_tokens\":8}") $(resp) {
                        if (resp != null && resp.status_code == http_status.OK) {
                            ok_count |> inc
                        }
                    }
                    done |> notify_and_release
                }
            }
            done |> join
        }
        answered = ok_count |> get
    }
    return answered
}

def private stats_answer(base_url : string) : bool {
    var answered = false
    GET("{base_url}/v1/stats") $(resp) {
        answered = resp != null && resp.status_code == http_status.OK
    }
    return answered
}

[test(description = "a validated collection after four chats asked at once finds no session pointer their prefills left behind", timeout = 1200)]
def test_openai_server_gc_after_prefill(t : T?) {
    return if (model_missing(t, MODEL_PATH))
    with_spawned_server(t, "the four-stream boot", TEST_PORT_GC, ["--model", MODEL_PATH, "--gpu", "off"], "streams = 4\n") $(base_url) {
        for (cycle in range(3)) {
            t |> equal(four_chats_at_once(base_url, cycle), 4, "cycle {cycle}: the four chats answered 200")
            var gc_accepted = false
            POST("{base_url}/gc", "") $(resp) {
                gc_accepted = resp != null && resp.status_code == http_status.ACCEPTED
            }
            t |> success(gc_accepted, "cycle {cycle}: POST /gc was accepted")
            sleep(GC_SAFE_POINT_WAIT_MS)
            let alive = stats_answer(base_url)
            t |> success(alive, "cycle {cycle}: GET /v1/stats answers after the collection")
            break if (!alive)
        }
    }
}

[test(description = "under DASLLAMA_GC_STRESS the server collects at every lifecycle safe point with no POST /gc, and four chats asked at once pass every one", timeout = 1200)]
def test_openai_server_gc_stress(t : T?) {
    return if (model_missing(t, MODEL_PATH))
    let stress_was = env_value_of("DASLLAMA_GC_STRESS")
    set_env_variable("DASLLAMA_GC_STRESS", "1")
    with_spawned_server(t, "the stressed boot", TEST_PORT_GC_STRESS, ["--model", MODEL_PATH, "--gpu", "off"], "streams = 4\n") $(base_url) {
        for (cycle in range(3)) {
            t |> equal(four_chats_at_once(base_url, cycle), 4, "cycle {cycle}: the four chats answered 200")
            sleep(GC_SAFE_POINT_WAIT_MS)
            let alive = stats_answer(base_url)
            t |> success(alive, "cycle {cycle}: GET /v1/stats answers with a collection after every tick")
            break if (!alive)
        }
    }
    set_env_variable("DASLLAMA_GC_STRESS", stress_was)
}
