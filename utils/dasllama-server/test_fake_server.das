options gen2
options stack = 1048576   // the server's slot carries a whole Model and Scheduler
options persistent_heap
options _dasllama_internal = true

require dastest/testing_boost public
require openai_server
require ../../modules/dasLLAMA_LLM/tests/_fake_llm.das
require _server_rig
require dasllama/dasllama
require dashv/dashv_boost
require openai/openai_common   // post_json
require daslib/base64
require daslib/jobque_boost
require daslib/json_boost
require daslib/strings_boost
require strings
require daslib/fio

// The whole server with no model file: the front, the prompt renderer, the scheduler and the reply's framing are the real ones,
// the model is the fake whose every token hashes all the tokens it was fed. A reply is right when it is the one a client computes
// for its own prompt alone.

let TEST_PORT = 18250

def private with_fake_server(port : int; recurrent : bool; depth : int64; ctx : int64; holds_all : bool; blk : block<(base_url : string) : void>; sees : bool = false; media_leave_ms : uint = 0u;
                             daslang_bin : string = "") : bool {
    var ready = false
    with_job_status(1) $(finished) {
        new_thread() @() {
            var seam_was = worker_seam()
            set_worker_seam(WorkerSeam(media_leave_ms = media_leave_ms))
            var shell = Model()   // no words in it: the server renders with the served model's own
            shell.config.seq_len = ctx
            shell.config.dim = 8l
            set_model(shell, "fake", new FakeModel(words = new FakeText(sees), recurrent = recurrent, depth = depth, from = FAKE_WORDS, ctx = ctx, pause_ms = 2u, holds_all = holds_all, sees = sees), SlotOpts(chunk = 24l))
            if (!empty(daslang_bin)) {
                g_slots[0].path = "no-such-model.gguf"
                set_daslang_bin(daslang_bin)
            }
            set_default_max_tokens(4l)
            set_slot_save_path(".")     // with no folder the slot routes answer 501 and never ask the model; the fake writes nothing
            run_server(port)
            set_worker_seam(seam_was)
            finished |> notify_and_release
        }
        ready = serve_clients(port, 300, "/v1/models", blk)
        finished |> join
    }
    return ready
}

struct Said {
    status : int
    text : string
    finish : string
    prompt : int64
    cached : int64
}

def private ask(base_url, route, body : string) : Said {
    var out = Said()
    POST("{base_url}{route}", body) $(resp) {
        return if (resp == null)
        out.status = int(resp.status_code)
        var err = ""
        var js = read_json(string(resp.body), err)
        return if (js == null)
        let one = js?["choices"]?[0]
        out.text = clone_string(one?["text"] ?? (one?["message"]?["content"] ?? ""))
        out.finish = clone_string(one?["finish_reason"] ?? "")
        out.prompt = js?["usage"]?["prompt_tokens"] ?? 0l
        out.cached = js?["usage"]?["prompt_tokens_details"]?["cached_tokens"] ?? 0l
        unsafe {
            delete js
        }
    }
    return out
}

def private words_of(toks : array<int64>) : string => build_string() $(var w) {
    for (tok in toks) {
        w |> write(" t{tok}")
    }
}

def private expected(prompt : array<int64>; n : int64) : string {
    var inscope toks <- lone(prompt, n, [from = FAKE_WORDS])
    return words_of(toks)
}

//! the prompt a chat of `said` - user, assistant, user, .. - renders to
def private rendered(words : ModelText; said : array<string>) : array<int64> {
    var chat <- create_chat_renderer(words, "", 1l)
    var out : array<int64>
    for (i in range(length(said) / 2)) {
        add_user(chat, said[i * 2])
        render_assistant(words, chat, said[i * 2 + 1], out)
    }
    add_user(chat, said[length(said) - 1])
    var inscope turn <- render_turn(words, chat)
    out |> push_from(turn)
    delete chat
    return <- out
}

def private chat_body(said : array<string>; more : string) : string {
    let msgs = join([for (s, i in said, count()); "\{\"role\":\"{i % 2 == 0 ? "user" : "assistant"}\",\"content\":\"{s}\"}"], ",")
    return "\{\"messages\":[{msgs}]{more}}"
}

def private long_text(k : int) : string => build_string() $(var w) {
    for (i in range(20 + k * 13)) {
        w |> write("item {i * 7 + k}; ")
    }
}

def private fake_chat(t : T?; base_url : string; words : ModelText; kind : string) {
    var said <- ["Where is it?"]
    said |> reserve(9)
    var before = 0l
    for (turn in range(4)) {
        var inscope prompt <- rendered(words, said)
        let got = ask(base_url, "/v1/chat/completions", chat_body(said, ",\"max_tokens\":{7 + turn}"))
        t |> equal(got.status, 200)
        t |> equal(got.prompt, long_length(prompt), "{kind}, turn {turn}: the prompt a client renders is the one the server counts")
        t |> equal(got.text, expected(prompt, int64(7 + turn)), "{kind}, turn {turn}: the reply is its prompt's own")
        t |> success(got.cached >= before, "{kind}, turn {turn}: {got.cached} of {got.prompt} stood, {before} were asked for before")
        before = long_length(prompt)
        said |> push(got.text)
        said |> push("And item {turn}?")
    }
    delete said
}

struct Rendered {
    status : int
    prompt : string
    tokens : array<int64>
}

//! a text route's answer: `prompt` is the text it holds, whatever the route calls it
def private ask_text(base_url, route, body : string) : Rendered {
    var out = Rendered()
    POST("{base_url}{route}", body) $(resp) {
        return if (resp == null)
        out.status = int(resp.status_code)
        var err = ""
        var js = read_json(string(resp.body), err)
        return if (js == null)
        out.prompt = clone_string(js?["prompt"] ?? (js?["content"] ?? ""))
        let toks = js?["tokens"]
        if (toks != null && toks.value is _array) {
            out.tokens <- [for (v in toks.value as _array); v ?? -1l]
        }
        unsafe {
            delete js
        }
    }
    return <- out
}

//! /tokenize and /detokenize: the served model's own words, there and back
def private fake_tokenize(t : T?; base_url : string; words : ModelText) {
    let text = "item 7; t42 \u00e9"
    var inscope bare <- encode(words, text, false, false)
    var inscope got <- ask_text(base_url, "/tokenize", "\{\"content\":\"{text}\"}")
    t |> equal(got.status, 200)
    t |> equal(join(got.tokens, " "), join(bare, " "))
    var inscope opened <- ask_text(base_url, "/tokenize", "\{\"content\":\"{text}\",\"add_special\":true}")
    t |> equal(join(opened.tokens, " "), "1 {join(bare, " ")}", "add_special puts the BOS ahead")
    var inscope back <- ask_text(base_url, "/detokenize", "\{\"tokens\":[{join(got.tokens, ",")}]}")
    t |> equal(back.prompt, text)
}

//! /apply-template: the prompt the chat route runs
def private fake_template(t : T?; base_url : string; words : ModelText) {
    let said <- ["Where is it?", "Here.", "And item 3?"]
    let body = chat_body(said, ",\"max_tokens\":1")
    var inscope want <- rendered(words, said)
    var inscope got <- ask_text(base_url, "/apply-template", body)
    t |> equal(join(got.tokens, " "), join(want, " "))
    t |> equal(got.prompt, spell_tokens(words, want))
    t |> success(find(got.prompt, "</s>") > 0, "a control token is spelled out")
    t |> equal(ask(base_url, "/v1/chat/completions", body).prompt, long_length(got.tokens))
}

def private fake_text_refusals(t : T?; base_url : string) {
    t |> equal(ask_text(base_url, "/tokenize", "\{\"content\":7}").status, 400)
    t |> equal(ask_text(base_url, "/tokenize", "\{").status, 400)
    t |> equal(ask_text(base_url, "/tokenize", "\{\"model\":\"nobody\",\"content\":\"a\"}").status, 404)
    t |> equal(ask_text(base_url, "/detokenize", "\{\"tokens\":[1,1000]}").status, 400, "the vocabulary ends at 999")
    t |> equal(ask_text(base_url, "/detokenize", "\{\"tokens\":\"1\"}").status, 400)
    t |> equal(ask_text(base_url, "/apply-template", "\{\"messages\":7}").status, 400)
    t |> equal(ask_text(base_url, "/apply-template", "\{\"messages\":[\{\"role\":\"user\",\"content\":[\{\"type\":\"image_url\",\"image_url\":\{\"url\":\"data:,x\"}}]}]}").status, 400)
}

def private fake_together(t : T?; base_url : string) {
    with_atomic32() $(right) {
        with_atomic32() $(ready) {
            with_job_status(12) $(done) {
                for (k in range(12)) {   // three times the streams: the rest wait their turn
                    new_thread() <| @capture(= base_url, = right, = ready, = done, = k) {
                        var words <- fake_words()
                        let text = long_text(k)
                        var inscope prompt <- encode(words, text, true, false)
                        let want = expected(prompt, int64(40 + k))
                        ready |> inc
                        while (ready |> get < 12) {   // all of them ask at once
                            sleep(1u)
                        }
                        let got = ask(base_url, "/v1/completions", "\{\"prompt\":\"{text}\",\"max_tokens\":{40 + k}}")
                        if (got.status == 200 && got.finish == "length" && got.text == want) {
                            right |> inc
                        }
                        delete words
                        done |> notify_and_release
                    }
                }
                done |> join
            }
        }
        t |> equal(right |> get, 12, "twelve clients at once each got their own prompt's reply")
        GET("{base_url}/v1/stats") $(resp) {
            var err = ""
            var js = read_json(string(resp.body), err)
            t |> equal(js?["peak_active"] ?? 0l, 4l, "the control: every stream ran beside the others")
            t |> equal(js?["chunk_tokens"] ?? 0l, 24l, "the model's own chunk, not the server's")
            unsafe {
                delete js
            }
        }
    }
}

def private fake_one_by_one(t : T?; base_url : string; words : ModelText) {
    let text = "Say something short."
    var inscope prompt <- encode(words, text, true, false)
    let whole = expected(prompt, 12l)
    let open = "\{\"prompt\":\"{text}\",\"max_tokens\":12"
    t |> run("a streamed reply's pieces are the plain reply") @(t : T?) {
        var streamed = ""
        POST("{base_url}/v1/completions", "{open},\"stream\":true}") $(resp) {
            var inscope lines <- sse_datas(string(resp.body))
            t |> equal(lines[length(lines) - 1], "[DONE]")
            for (ln in lines) {
                var err = ""
                var js = read_json(ln, err)
                continue if (js == null)
                streamed += js?["choices"]?[0]?["text"] ?? ""
                unsafe {
                    delete js
                }
            }
        }
        t |> equal(streamed, whole)
    }
    t |> run("a stop string ends the reply ahead of itself") @(t : T?) {
        let at = 5 * 5   // the sixth word: each is five bytes
        let got = ask(base_url, "/v1/completions", "{open},\"stop\":[\"{slice(whole, at, at + 5)}\"]}")
        t |> equal(got.text, slice(whole, 0, at))
        t |> equal(got.finish, "stop")
    }
    t |> run("a prompt past the context is refused, and the next request served") @(t : T?) {
        let long_one = repeat("x", 5000)
        t |> equal(ask(base_url, "/v1/completions", "\{\"prompt\":\"{long_one}\"}").status, 400)
        t |> equal(ask(base_url, "/v1/completions", "{open}}").text, whole)
    }
    t |> run("a dropped cache starts the same prompt cold, with the same reply") @(t : T?) {
        t |> success(ask(base_url, "/v1/completions", "{open}}").cached > 0l, "the control: the repeat stood")
        POST("{base_url}/cache/drop", "") $(resp) {
            t |> equal(int(resp.status_code), 200)
        }
        let cold = ask(base_url, "/v1/completions", "{open}}")
        t |> equal(cold.cached, 0l)
        t |> equal(cold.text, whole)
    }
}

//! routes a family's model has no answer for say so, and the next chat is served
def private fake_other_routes(t : T?; base_url : string) {
    for (route, body, word in ["/v1/embeddings", "/slots/0?action=save"], ["\{\"input\":\"hello\"}", "\{\"filename\":\"kept\"}"], ["makes no embeddings", "context file"]) {
        let got = openai_client(base_url) |> post_json(route, body)
        t |> equal(got.status, 400, "{route}: {got.body}")
        t |> success(find(got.body, word) >= 0, "{route}: {got.body}")
    }
    t |> equal(ask(base_url, "/v1/completions", "\{\"prompt\":\"Go on.\",\"max_tokens\":2}").status, 200)
}

[test(description = "A reply the model could not give ends with its reason: status 503 on a plain request, an error event and the closing mark on a streamed one")]
def test_fake_server_unserved(t : T?) {
    let ready = with_fake_server(TEST_PORT + 2, false, 1l, 4096l, true) $(base_url) {
        let open = "\{\"prompt\":\"Say something.\",\"max_tokens\":4"
        let client = openai_client(base_url)
        let plain = client |> post_json("/v1/completions", "{open}}")
        t |> equal(plain.status, 503, plain.body)
        t |> success(find(plain.body, "the model says it holds") >= 0, plain.body)
        let streamed = client |> post_json("/v1/completions", "{open},\"stream\":true}")
        var inscope lines <- sse_datas(streamed.body)
        t |> success(length(lines) == 2 && find(lines[0], "the model says it holds") >= 0 && lines[1] == "[DONE]", streamed.body)
    }
    t |> success(ready, "the server came up")
}

//! a picture of one colour as a data URL
def private picture_url(width, height : int; colour : uint8) : string {
    let row = (width * 3 + 3) / 4 * 4
    var inscope b <- [0x42u8, 0x4Du8]
    let head = [54 + row * height, 0, 54, 40, width, height, 1 | (24 << 16), 0, row * height, 2835, 2835, 0, 0]
    b |> reserve(54 + row * height)
    for (v in head) {
        for (i in range(4)) {
            b |> push(uint8(v >> (i * 8)))
        }
    }
    b |> push_from([for (_ in range(row * height)); colour])
    return "data:image/bmp;base64,{base64_encode(b)}"
}

def private picture_chat(urls : array<string>) : string {
    let pictures = join([for (u in urls); "\{\"type\":\"image_url\",\"image_url\":\{\"url\":\"{u}\"}},"], "")
    return "\{\"max_tokens\":5,\"messages\":[\{\"role\":\"user\",\"content\":[{pictures}\{\"type\":\"text\",\"text\":\"What is it?\"}]}]}"
}

def private media_rows(base_url : string) : int64 {
    var rows = -1l
    GET("{base_url}/v1/stats") $(resp) {
        var err = ""
        var js = read_json(string(resp.body), err)
        rows = js?["media_rows"] ?? -1l
        unsafe {
            delete js
        }
    }
    return rows
}

[test(description = "a chat's pictures reach a model that takes them as they are, each as many tokens as the model says it is, the same one the same each time; one the cache has is not read again, and one that is no picture is refused")]
def test_fake_server_pictures(t : T?) {
    let ready = with_fake_server(TEST_PORT + 3, false, 1l, 4096l, false, $(base_url) {
        let route = "/v1/chat/completions"
        let dark = picture_url(40, 20, 9u8)         // 4 by 2 tokens
        let light = picture_url(30, 30, 200u8)      // 3 by 3
        let words = ask(base_url, route, picture_chat(array<string>())).prompt
        let one = ask(base_url, route, picture_chat([dark]))
        t |> equal(one.status, 200)
        let marks = one.prompt - words - 8l
        t |> success(marks >= 2l, "the picture's 8 tokens, and {marks} around them")
        t |> equal(media_rows(base_url), 8l)
        let other = ask(base_url, route, picture_chat([light]))
        t |> equal(other.prompt, words + marks + 9l)
        t |> success(other.text != one.text, "another picture, another reply")
        let both = ask(base_url, route, picture_chat([light, dark]))
        t |> equal(both.prompt, words + 2l * marks + 17l)
        t |> success(both.cached >= 9l, "the picture ahead stood: {both.cached}")
        let before = media_rows(base_url)
        let again = ask(base_url, route, picture_chat([dark]))
        t |> equal(again.text, one.text, "the same picture, the same reply")
        t |> success(again.cached >= 8l, "{again.cached} of it stood")
        t |> equal(media_rows(base_url), before, "and nobody read it again")
        t |> equal(ask(base_url, route, picture_chat(["data:image/bmp;base64,AAAA"])).status, 400)
    }, true, 300u)   // the media worker holds its channels past its last event: the teardown waits for it
    t |> success(ready, "the server came up")
}

def private bake_state(base_url : string) : string {
    var state = ""
    GET("{base_url}/bake") $(resp) {
        return if (resp == null)
        var err = ""
        var js = read_json(string(resp.body), err)
        state = clone_string(js?["state"] ?? "")
        unsafe {
            delete js
        }
    }
    return state
}

[test(description = "a bake that fails says so, a second one starts after it, and the server stops", timeout = 1200)]
def test_fake_server_bakes(t : T?) {
    let ready = with_fake_server(TEST_PORT + 4, false, 1l, 4096l, false, $(base_url) {
        for (turn in range(2)) {
            t |> equal(ask(base_url, "/bake", "\{}").status, 202, "bake {turn} starts")
            for (_ in range(3000)) {
                break if (bake_state(base_url) != "running")
                sleep(1u)
            }
            t |> equal(bake_state(base_url), "failed", "bake {turn}: there is no such converter")
        }
    }, false, 0u, "no-such-daslang")
    t |> success(ready, "the server came up")
}

[test(description = "The whole server over the fake model, no model file: chats, twelve clients at once, streaming, stop strings, a refused prompt and a dropped cache each give the reply a client computes for its own prompt, the text routes its tokens, and the routes a family has no answer for a refusal, on a model that resumes anywhere and on one that drafts and resumes at checkpoints", timeout = 300, standalone = "a CI target runs it under the JIT, where the folder's other server tests need a model file")]
def test_fake_server(t : T?) {
    for (hard in [false, true]) {
        let ready = with_fake_server(TEST_PORT + (hard ? 1 : 0), hard, hard ? 4l : 1l, 4096l, false) $(base_url) {
            var words <- fake_words()
            fake_chat(t, base_url, words, hard ? "drafted, at checkpoints" : "plain")
            t |> run("twelve clients{hard ? ", drafted and at checkpoints" : ""}") @(t : T?) {
                fake_together(t, base_url)
            }
            fake_one_by_one(t, base_url, words)
            fake_tokenize(t, base_url, words)
            fake_template(t, base_url, words)
            fake_text_refusals(t, base_url)
            fake_other_routes(t, base_url)
            delete words
        }
        t |> success(ready, "the server came up")
    }
}
