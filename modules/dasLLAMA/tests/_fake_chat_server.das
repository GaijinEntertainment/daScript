options gen2
options persistent_heap
options gc

module _fake_chat_server public

require ../../../tests/dasHV/_dashv_test_common.das public   // HvWebServer and its routes, the dasHV suites' helper
require daslib/fio
require strings
require math   // max
require daslib/strings_boost
require daslib/json_boost   // a slot route's body
require daslib/base64
require stbimage/stbimage_boost   // the picture of a request, read back

// The fake chat server of the served instruments' cells: the SSE lines it answers with and the server itself, in the test
// process (`with_test_server`) or as a child (`_fake_chat_root.das`).

let ROLE = "data: \{\"choices\":[\{\"index\":0,\"delta\":\{\"role\":\"assistant\"}}]}"
let STOPPED = "data: \{\"choices\":[\{\"index\":0,\"delta\":\{},\"finish_reason\":\"stop\"}]}"
let USAGE = "data: \{\"choices\":[],\"usage\":\{\"prompt_tokens\":100,\"completion_tokens\":3,\"total_tokens\":103,\"prompt_tokens_details\":\{\"cached_tokens\":40}},\"timings\":\{\"ttft_ms\":12.5,\"gen_ms\":20}}"

let SEEN = "\{\"id\":\"c\",\"object\":\"chat.completion\",\"created\":0,\"model\":\"m\",\"choices\":[\{\"index\":0,\"message\":\{\"role\":\"assistant\",\"content\":\"cats\"},\"finish_reason\":\"length\"}],\"usage\":\{\"prompt_tokens\":300,\"completion_tokens\":1,\"total_tokens\":301}}"

def private piece(key, text : string) : string => "data: \{\"choices\":[\{\"index\":0,\"delta\":\{\"{key}\":\"{text}\"}}]}"

var private g_fake_name = "fake"   //! the one id the model list answers
var private g_fake_sized = false    //! every request is the `fakesized` model's
var private g_fake_word_ms = 100u   //! the pause ahead of every word of a reply
var private g_fake_sky_asks = 0     //! the eyeball's sky asks answered: `fakedrift` ends each reply on its count

let FAKE_STATS_TUNE = "untuned (3 of 40 on fallback)"
let FAKE_STATS_EXEC = "jit"

//! what a process serving the fake sets before it starts: its model list's id, whether every request is sized, and
//! the pause ahead of a word
def set_fake_chat(name : string; sized : bool; word_ms : int = 100) {
    g_fake_name = name
    g_fake_sized = sized
    g_fake_word_ms = uint(word_ms)
}

//! which of the model bench's eyeball asks a request body carries: the sky 0, the count 1, the capital 2, the sum 3; -1 for none
def private eyeball_ask_of(body : string) : int {
    for (mark, at in ["sky blue", "Count from 1 to 20", "capital of France", "2 + 2"], count()) {
        return at if (find(body, mark) >= 0)
    }
    return -1
}

//! the reply to a row's check: the count, and the code its prompt states, but under `fakelost`; the stock words to any other request
def private check_words(body : string) : array<string> {
    let count_on = "1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20"
    let mark = "The secret phrase is: "
    let at = find(body, mark)
    if (at < 0) {
        return <- find(body, "Write the numbers from 1 to 20 separated by commas. Write nothing else.") >= 0 ? [count_on] : eyeball_words(-1)
    }
    let code = slice(body, at + length(mark), find(body, ".", at))
    return <- [count_on, "\\n", find(body, "fakelost") >= 0 ? "None" : code]
}

//! a reply's three words: a working model's to eyeball ask `at`, the stock ones to any other request (-1)
def private eyeball_words(at : int) : array<string> {
    if (at == 0) {
        return <- ["Rayleigh", " scattering", " wins"]
    } elif (at == 1) {
        return <- ["1, 2, 3, 4,", " 5, 6, 7, 8,", " 9, 10, 11"]
    } elif (at == 2) {
        return <- ["Paris", " of", " course"]
    } elif (at == 3) {
        return <- ["4", " is", " it"]
    }
    return <- ["one", " two", " three"]
}

let FAKE_ENCODE_MS = 7.5   //! the `timings.encode_ms` of a streamed turn with a picture

//! the color in the middle of the request's picture, a PNG `data:` URL, by its strongest channels; "nothing" for a request with none
//! that reads
def private fake_seen_color(body : string) : string {
    let head = "data:image/png;base64,"
    let at = find(body, head)
    return "nothing" if (at < 0)
    var inscope png : array<uint8>
    base64_decode(slice(body, at + length(head), find(body, "\"", at)), png)
    var inscope img : Image
    return "nothing" if (!img->load_from_memory(png, 3)._0)
    let mid = (img.height / 2 * img.width + img.width / 2) * 3
    let red = int(img.bytes[mid]) > 128
    let green = int(img.bytes[mid + 1]) > 128
    return red ? (green ? "yellow" : "red") : (green ? "green" : "blue")
}

//! the words of a picture's turn: the color it shows where the turn asks for one, but under `fakeblind`; the stock ones past that ask
def private picture_words(body : string) : array<string> {
    return <- eyeball_words(-1) if (find(body, "What color") < 0)
    return <- [find(body, "fakeblind") >= 0 ? "Purple" : fake_seen_color(body), " it", " is"]
}

var private g_fake_slots : table<string>   //! the slot files this server's life saved

//! a slot route's answer to `action` over the request `body`: a save of any file name but one holding "noslot" is kept and
//! answered, a restore answers a name this life saved, anything else is a 400
def private fake_slot_answer(action, body : string; var status : http_status&) : string {
    var err = ""
    var js = read_json(body, err)
    let name = js?["filename"] ?? ""
    unsafe {
        delete js
    }
    status = http_status.OK
    if (action == "save" && !empty(name) && find(name, "noslot") < 0) {
        g_fake_slots |> insert(name)
        return "\{\"id_slot\":0,\"filename\":\"{name}\",\"n_saved\":120,\"n_written\":480,\"timings\":\{\"save_ms\":2.0}}"
    }
    if (action == "restore" && key_exists(g_fake_slots, name)) {
        return "\{\"id_slot\":0,\"filename\":\"{name}\",\"n_restored\":120,\"n_read\":480,\"timings\":\{\"restore_ms\":1.0}}"
    }
    status = http_status.BAD_REQUEST
    return "\{\"error\":\{\"message\":\"slot 0 did not {action}: '{name}'\"}}"
}

//! the prompt tokens a sized turn reads off the cache: the request's bytes ahead of a replayed assistant message, four a
//! token - none under `fakecoldbase`, none where the request says `cache_prompt` false, none for a turn that replays nothing
def private fake_replayed_tokens(body : string) : int {
    let at = max(find(body, "\"role\":\"assistant\""), find(body, "\"role\": \"assistant\""))   // either client's JSON spacing
    let uncached = find(body, "fakecoldbase") >= 0 || find(body, "\"cache_prompt\":false") >= 0 || find(body, "\"cache_prompt\": false") >= 0
    return at < 0 || uncached ? 0 : at / 4
}

var private g_fake_openings : table<uint64>   //! the system openings this server's life has served, by their text's hash

//! the prompt tokens a sized turn reads off the cache as a shared opening: the request's bytes ahead of its first user
//! message, four a token, where an earlier turn of this life opened on the same system message - none under
//! `fakecoldbase`, none where the request says `cache_prompt` false, none for a turn with no system message. The
//! opening is the server's from this turn on
def private fake_opening_tokens(body : string) : int {
    let sys = max(find(body, "\"role\":\"system\""), find(body, "\"role\": \"system\""))
    let user = max(find(body, "\"role\":\"user\""), find(body, "\"role\": \"user\""))
    let uncached = find(body, "fakecoldbase") >= 0 || find(body, "\"cache_prompt\":false") >= 0 || find(body, "\"cache_prompt\": false") >= 0
    return 0 if (sys < 0 || user < sys || uncached)
    let key = hash(slice(body, sys, user))
    let held = key_exists(g_fake_openings, key)
    g_fake_openings |> insert(key)
    return held ? user / 4 : 0
}

let FAKE_STOP_TOKENS = 20   //! the completion tokens of a reply `fakestop` ends by itself

var private g_fake_early : table<uint64; int>   //! the replies this server's life has ended early, by the mode and what follows it in the model field

//! whether the reply to the request `body` ends early under `mode`, a name the model field follows with one digit
//! (`fakestop3`): the request is stream 0 of a based wave - its message opens on that label - and this server's life has
//! ended fewer than that many of the mode's replies early. The count is kept by the model field from the mode's name on,
//! so two runs told apart by a word after the digit each get their own
def private fake_ends_early(body, mode : string) : bool {
    let at = find(body, mode)
    return false if (at < 0 || find(body, "Stream 0, reference id") < 0)
    let most = to_int(slice(body, at + length(mode), at + length(mode) + 1))
    let key = hash(slice(body, at, find(body, "\"", at)))
    let ended = g_fake_early?[key] ?? 0
    return false if (ended >= most)
    g_fake_early |> insert(key, ended + 1)
    return true
}

//! the request's `max_tokens`, in either client's JSON spacing; 0 where it names none
def private fake_max_tokens(body : string) : int {
    let at = find(body, "\"max_tokens\":")
    return at < 0 ? 0 : to_int(strip(slice(body, at + 13, at + 25)))
}

//! the usage line of a reply under `fakecut` or `fakestop`: a reply `fakecut` cut after its first word counts that one
//! token, one `fakestop` ended by itself `FAKE_STOP_TOKENS`, and a whole reply the request's `max_tokens`; any other
//! request's line is `usage` as it stands
def private fake_early_usage(usage, body : string; cut, stopped : bool) : string {
    return usage if (find(body, "fakecut") < 0 && find(body, "fakestop") < 0)
    let tokens = cut ? 1 : (stopped ? FAKE_STOP_TOKENS : fake_max_tokens(body))
    return replace(usage, "\"completion_tokens\":3", "\"completion_tokens\":{tokens}")
}

//! the prompt tokens a sized turn counts: a quarter of the request's bytes - under `fakedensebase` with an eighth of the
//! bytes ahead of its first user message on top, so a text counts half again as many tokens in a system message as the
//! same text does in a user message
def private fake_sized_tokens(body : string) : int {
    let sys = max(find(body, "\"role\":\"system\""), find(body, "\"role\": \"system\""))
    let user = max(find(body, "\"role\":\"user\""), find(body, "\"role\": \"user\""))
    let dense = find(body, "fakedensebase") >= 0 && sys >= 0 && user > sys
    return length(body) / 4 + (dense ? (user - sys) / 8 : 0)
}

//! a chat server that answers by the request's "model" field: `fail` every turn an error, `fakefailreps` every turn but
//! an 8-token one, `fakefaileight` every 8-token turn, `fakefailkept` every turn that replays an assistant message, `notext`, `oneword`, `nousage`, `cached` (90 cached tokens), `fakenocache` (90 unless the request says
//! `cache_prompt` false), `drafts`, `fakestall` (a pause ahead of the last word), `fakellama` (llama.cpp's timing names),
//! `fakesized` (prompt tokens a quarter of the request's bytes, a replayed turn or a system opening an earlier turn sent
//! read off the cache), `fakedensebase` (a sized turn's system message counts half again as many tokens), `fakecut<n>` and
//! `fakestop<n>` (the first n replies to stream 0 of a based wave end early - cut after one token, or ended by the model's
//! own stop at `FAKE_STOP_TOKENS` - and every whole reply counts the request's `max_tokens`); the model bench's eyeball
//! asks get a working model's replies, but under `fakewrongeyes`, `fakefailreps` serves them, and `fakedrift` words every sky reply apart from the one before;
//! a row's check gets the count and the code its prompt states, no code under `fakelost`;
//! a streamed question for a picture's color is answered off the picture, wrongly under `fakeblind`
class FakeChatServer : HvWebServer {
    def override onInit {
        POST("/slots/0") <| @(var req : HttpRequest?; var resp : HttpResponse?) : http_status {
            var status = http_status.OK
            let text = fake_slot_answer(get_param(req, "action"), string(req.body), status)
            return resp |> JSON(text, status)
        }
        GET("/v1/models") <| @(var req : HttpRequest?; var resp : HttpResponse?) : http_status {
            return resp |> JSON("\{\"object\":\"list\",\"data\":[\{\"id\":\"{g_fake_name}\"}]}")
        }
        GET("/v1/stats") <| @(var req : HttpRequest?; var resp : HttpResponse?) : http_status {
            return resp |> JSON("\{\"tune\":\"{FAKE_STATS_TUNE}\",\"exec\":\"{FAKE_STATS_EXEC}\"}")
        }
        STREAM("/v1/chat/completions") <| @(var req : HttpRequest?; var writer : HttpResponseWriter?) {
            let body = string(req.body)
            let warm = find(body, "\"max_tokens\":8") >= 0 || find(body, "\"max_tokens\": 8") >= 0
            let sees = find(body, "fakewrongeyes") >= 0 ? -1 : eyeball_ask_of(body)
            let replays = max(find(body, "\"role\":\"assistant\""), find(body, "\"role\": \"assistant\"")) >= 0
            let fails_later = (find(body, "fakefailkept") >= 0 && replays) || (find(body, "fakefaileight") >= 0 && warm)
            if (find(body, "\"fail\"") >= 0 || fails_later || (find(body, "fakefailreps") >= 0 && !warm && sees < 0)) {   // the model named fail, in either client's JSON spacing
                respond(server, writer, int(http_status.INTERNAL_SERVER_ERROR), "application/json", "\{\"error\":\"down\"}")
                return
            }
            let streamed = find(body, "\"stream\":true") >= 0 || find(body, "\"stream\": true") >= 0
            let has_picture = find(body, "image_url") >= 0
            let pictured = streamed && has_picture
            if (!pictured && (has_picture || find(body, "input_audio") >= 0)) {   // the media question: one buffered completion, the part's rows in its prompt count
                respond(server, writer, int(http_status.OK), "application/json", find(body, "\"nousage\"") >= 0 ? replace(SEEN, "\"prompt_tokens\":300", "\"prompt_tokens\":0") : SEEN)
                return
            }
            sse_event(server, writer, slice(ROLE, 6), "")
            let cut = fake_ends_early(body, "fakecut")
            let stopped = !cut && fake_ends_early(body, "fakestop")
            let oneword = cut || find(body, "\"model\":\"oneword\"") >= 0
            if (find(body, "\"model\":\"notext\"") < 0) {
                var inscope words <- pictured ? picture_words(body) : (sees < 0 ? check_words(body) : eyeball_words(sees))
                if (sees == 0 && find(body, "fakedrift") >= 0) {
                    words[2] = " wins {g_fake_sky_asks++}"
                }
                for (word in words) {
                    sleep(word == " three" && find(body, "fakestall") >= 0 ? 700u : g_fake_word_ms)
                    sse_event(server, writer, slice(piece("content", word), 6), "")
                    break if (oneword)
                }
            }
            if (stopped) {
                sse_event(server, writer, slice(STOPPED, 6), "")
            }
            if (find(body, "\"model\":\"nousage\"") < 0) {
                var usage = oneword && !cut ? replace(USAGE, "\"completion_tokens\":3", "\"completion_tokens\":1") : fake_early_usage(USAGE, body, cut, stopped)
                if (find(body, "\"model\":\"cached\"") >= 0) {
                    usage = replace(usage, "\"cached_tokens\":40", "\"cached_tokens\":90")
                }
                if (find(body, "fakenocache") >= 0 && find(body, "\"cache_prompt\":false") < 0 && find(body, "\"cache_prompt\": false") < 0) {
                    usage = replace(usage, "\"cached_tokens\":40", "\"cached_tokens\":90")
                }
                if (g_fake_sized || find(body, "fakesized") >= 0) {
                    usage = replace(replace(usage, "\"prompt_tokens\":100", "\"prompt_tokens\":{fake_sized_tokens(body)}"), "\"cached_tokens\":40", "\"cached_tokens\":{max(fake_replayed_tokens(body), fake_opening_tokens(body))}")
                }
                if (pictured) {
                    usage = replace(usage, "\"timings\":\{", "\"timings\":\{\"encode_ms\":{FAKE_ENCODE_MS},")
                }
                if (find(body, "fakellama") >= 0) {
                    usage = replace(usage, "\"ttft_ms\":12.5,\"gen_ms\":20", "\"prompt_ms\":12.5,\"predicted_ms\":20")
                }
                if (find(body, "\"model\":\"drafts\"") >= 0 || find(body, "fakedrafts") >= 0) {
                    usage = replace(usage, "\"timings\":\{", "\"timings\":\{\"draft_n\":8,\"draft_n_accepted\":5,")
                }
                sse_event(server, writer, slice(usage, 6), "")
            }
            sse_event(server, writer, "[DONE]", "")
            close_writer(server, writer)
        }
    }
}
