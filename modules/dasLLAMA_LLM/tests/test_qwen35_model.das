options gen2
options stack = 1048576
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama
require dasllama_llm/dasllama_llm
require qwen35/qwen35
require ?cuda dasllama/dasllama_cuda_common
require daslib/fio
require strings
require daslib/jobque_boost
require math

// Qwen3.5 0.8B on this box's GPU, driven the way the scheduler drives it. Runs when this family's folder changes; a box without
// the files or without a GPU the family serves skips it.

let private MODELS = empty(get_env_variable("DASLLAMA_MODELS_DIR")) ? "/Users/borisbatkin/Work/llama.cpp/models" : get_env_variable("DASLLAMA_MODELS_DIR")
let private FILES = ["Qwen3.5-0.8B-Q8_0.gguf", "Qwen3.5-0.8B-Q4_K_M.gguf"]
// each goes on in one way alone, both files sure of every token of it: no kernel's rounding changes what is said
let private PROMPTS = ["1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12,", "a b c d e f g a b c d e f g a b c d e f g a b c",
    "Monday, Tuesday, Wednesday, Thursday, Friday, Saturday, Sunday, Monday, Tuesday, Wednesday,", "one two three one two three one two three one two",
    "10 20 30 40 50 60 70 80 90 100 110 120", "100, 99, 98, 97, 96, 95, 94, 93,", "List of prime numbers: 2, 3, 5,", "A1 B2 C3 D4 E5 F6 G7 H8"]

def private greedy(var m : LlmModel?; prompts : array<array<int64>>; steps, window : int64) : array<array<int64>> {
    var out : array<array<int64>>
    out |> resize(length(prompts))
    for (p, id in prompts, count()) {
        var ask = StreamAsk(id = int64(id))
        ask.prompt := p
        m->begin(ask)
    }
    var at = 0l
    var more = true
    while (more) {
        var inscope asks <- [for (p, id in prompts, count()); PrefillAsk(id = int64(id), rows = min(long_length(p) - at, window)); where at < long_length(p)]
        more = !empty(asks)
        if (more) {
            m->prefill(asks)
        }
        at += window
    }
    var inscope asks <- [for (id in range64(long_length(prompts))); DecodeAsk(id = id)]
    var inscope answers : array<DecodeAnswer>
    for (_ in range64(steps)) {
        m->decode(asks, answers)
        for (a, k, o in answers, asks, out) {
            o |> push(a.toks[0])
            k.feed = a.toks[0]
        }
    }
    for (id in range64(long_length(prompts))) {
        m->end(id, StreamEnd())
    }
    return <- out
}

let private HOME = home_here()

def private home_here : string {
    static_if (typeinfo builtin_module_exists(das_metal)) {
        return "metal"
    } static_elif (typeinfo builtin_module_exists(cuda)) {
        return cud_init() ? "cuda" : ""
    } else {
        return ""
    }
}

let private EIGHT = LlmSettings(home = HOME, ctx = 4096l, streams = 8l)

def private with_qwen35(t : T?; how : LlmSettings; blk : block<(var m : LlmModel?) : void>) {
    var family = find_llm_family("qwen35")
    let paths <- [for (f in FILES); path_join(MODELS, f); where !empty(HOME) && stat(path_join(MODELS, f)).is_valid]
    if (length(paths) < length(FILES)) {
        t |> skip("needs Metal or CUDA, and {FILES} in {MODELS}")
        return
    }
    with_job_que() {
        setup_dasllama_jobque()
        for (path in paths) {
            if (!family->image_ready(path, how)) {
                t |> equal(family->bake(path, how), "", "{base_name(path)} is baked")
            }
            var why = ""
            var m = family->load(path, how, why)
            t |> equal(why, "", "the family serves {base_name(path)}")
            if (m != null) {
                invoke(blk, m)
                unsafe {
                    delete m
                }
            }
        }
    }
}

[test(description = "eight streams decoded together say what each says alone, whatever the prefill window, and the primes go on", timeout = 120)]
def test_qwen35_streams_and_windows(t : T?) {
    with_qwen35(t, EIGHT) $(var m) {
        let words & = unsafe(*(m->text()->words()))
        var inscope prompts <- [for (p in PROMPTS); encode(words, p)]
        var inscope together <- greedy(m, prompts, 24l, 2048l)
        t |> success(find(decode(words, together[6]), "7, 11") >= 0, "'{decode(words, together[6])}'")
        for (p, i in prompts, count()) {
            var inscope one : array<array<int64>>
            one |> push_clone(p)
            var inscope alone <- greedy(m, one, 24l, 2048l)
            t |> equal(alone[0], together[i], "stream {i} alone and together")
        }
        for (window in [1l, 3l, 16l]) {
            var inscope cut <- greedy(m, prompts, 24l, window)
            t |> equal(cut[0], together[0], "windows of {window} rows")
        }
    }
}

[test(description = "one stream goes on right past two thousand tokens of context, where its step walks the keys another way", timeout = 120)]
def test_qwen35_long_context(t : T?) {
    with_qwen35(t, EIGHT) $(var m) {
        let words & = unsafe(*(m->text()->words()))
        let round = encode(words, " a b c d e f g", false)
        var inscope one : array<array<int64>>
        one |> emplace([for (i in range64(2400l)); round[i % long_length(round)]])
        var inscope said <- greedy(m, one, 21l, 2048l)
        t |> equal(said[0], [for (i in range64(2400l, 2421l)); round[i % long_length(round)]], "'{decode(words, said[0])}'")
    }
}

//! opens stream `id` on `prompt` and answers its first token
def private open_stream(var m : LlmModel?; id : int64; prompt : array<int64>) : int64 {
    var ask = StreamAsk(id = id)
    ask.prompt := prompt
    m->begin(ask)
    var inscope rows <- [PrefillAsk(id = id, rows = long_length(prompt))]
    m->prefill(rows)
    var inscope asks <- [DecodeAsk(id = id)]
    var inscope answers : array<DecodeAnswer>
    m->decode(asks, answers)
    return answers[0].toks[0]
}

[test(description = "a step sent ahead that nobody takes leaves no trace: a stream fed another token than its pick, one that loses its neighbour and one that joins say what they say alone", timeout = 120)]
def test_qwen35_dropped_step(t : T?) {
    with_qwen35(t, EIGHT) $(var m) {
        let words & = unsafe(*(m->text()->words()))
        var inscope first <- encode(words, PROMPTS[1])
        var inscope second <- encode(words, PROMPTS[5])
        let odd = encode(words, " dragon", false)[0]
        // alone, the odd token part of the prompt
        var inscope asks <- [DecodeAsk(id = 0l, feed = open_stream(m, 0l, first))]
        var inscope answers : array<DecodeAnswer>
        var inscope longer := first
        for (_ in range(3)) {
            longer |> push(asks[0].feed)
            m->decode(asks, answers)
            asks[0].feed = answers[0].toks[0]
        }
        t |> success(asks[0].feed != odd, "control: the odd token is not the pick")
        longer |> push(odd)
        m->end(0l, StreamEnd())
        var inscope alone : array<array<int64>>
        alone |> push_clone(longer)
        alone |> push_clone(second)
        var inscope want <- greedy(m, alone, 12l, 2048l)
        // the same, the odd token fed over the pick, a neighbour coming and going on the way
        var inscope both <- [DecodeAsk(id = 0l, feed = open_stream(m, 0l, first))]
        for (_ in range(3)) {
            m->decode(both, answers)
            both[0].feed = answers[0].toks[0]
        }
        both[0].feed = odd
        var inscope said, joined : array<int64>
        for (step in range(12)) {
            if (step == 4) {
                both |> emplace(DecodeAsk(id = 1l, feed = open_stream(m, 1l, second)))
                joined |> push(both[1].feed)
            }
            if (step == 8) {
                m->end(1l, StreamEnd())
                both |> resize(1)
            }
            m->decode(both, answers)
            said |> push(answers[0].toks[0])
            for (b, a in both, answers) {
                b.feed = a.toks[0]
            }
            if (length(both) > 1) {
                joined |> push(both[1].feed)
            }
        }
        m->end(0l, StreamEnd())
        t |> equal(said, want[0], "the stream that was there all along")
        for (i in range(length(joined))) {
            t |> equal(joined[i], want[1][i], "the one that joined, token {i}")
        }
    }
}

//! the next `n` tokens of stream `id`, `feed` first
def private go_on(var m : LlmModel?; id, feed : int64; n : int) : array<int64> {
    var inscope asks <- [DecodeAsk(id = id, feed = feed)]
    var inscope answers : array<DecodeAnswer>
    return <- [for (_ in range(n)); next_of(m, asks, answers)]
}

def private next_of(var m : LlmModel?; var asks : array<DecodeAsk>; var answers : array<DecodeAnswer>) : int64 {
    m->decode(asks, answers)
    asks[0].feed = answers[0].toks[0]
    return asks[0].feed
}

//! what the prompt is answered with nothing kept to start from
def private fresh(var m : LlmModel?; prompt : array<int64>; n : int64) : array<int64> {
    m->cache_clear()
    var inscope one : array<array<int64>>
    one |> push_clone(prompt)
    var inscope said <- greedy(m, one, n, 2048l)
    return <- clone_to_move(said[0])
}

def private opens(var m : LlmModel?; id : int64; prompt : array<int64>; no_cache : bool = false) : BeginAnswer {
    var ask = StreamAsk(id = id, no_cache = no_cache)
    ask.prompt := prompt
    return m->begin(ask)
}

//! prefills the rest of stream `id`'s prompt and answers with `n` tokens
def private reply(var m : LlmModel?; id, rows : int64; n : int) : array<int64> {
    var inscope asks <- [PrefillAsk(id = id, rows = rows)]
    m->prefill(asks)
    return <- go_on(m, id, -1l, n)
}

//! prefills `prompt` from row `from` on in stream `id`, a checkpoint after each of `marks`: the server ends a call at each
def private feed(var m : LlmModel?; id, from : int64; prompt, marks : array<int64>) {
    var at = from
    for (to in [for (x in marks); x; where x > from]) {
        var inscope asks <- [PrefillAsk(id = id, rows = to - at, keep_at <- [KeepAt(at = to, opening = to == marks[0])])]
        m->prefill(asks)
        at = to
    }
    var inscope rest <- [PrefillAsk(id = id, rows = long_length(prompt) - at)]
    m->prefill(rest)
}

[test(description = "a prompt starts from a state another stream has or left - its end or a checkpoint, never between - and says what it says without it", timeout = 120)]
def test_qwen35_reuse(t : T?) {
    with_qwen35(t, EIGHT) $(var m) {
        let words & = unsafe(*(m->text()->words()))
        var inscope opening : array<int64>
        while (long_length(opening) < 300l) {
            opening |> push_from(encode(words, PROMPTS[long_length(opening) % 8l]))
        }
        let common = long_length(opening)
        var inscope first := opening
        first |> push_from(encode(words, PROMPTS[1]))
        var inscope other := opening
        other |> push_from(encode(words, PROMPTS[5]))
        let n = long_length(first)
        var inscope first_says <- fresh(m, first, 12l)
        var inscope other_says <- fresh(m, other, 12l)
        var inscope turn := first
        turn |> push_from(first_says, encode(words, PROMPTS[7], false))
        var inscope turn_says <- fresh(m, turn, 12l)
        var inscope edited := first
        edited |> resize(n - 4l)
        edited |> push_from(encode(words, PROMPTS[3], false))
        var inscope edited_says <- fresh(m, edited, 12l)
        var inscope marks <- [common, n - 4l]
        m->cache_clear()
        // without a checkpoint the opening is there and of no use
        opens(m, 1l, first)
        feed(m, 1l, 0l, first, array<int64>())
        t |> equal(m->cached_len(other), 0l, "no state stands after the shared rows")
        m->end(1l, StreamEnd())
        // off the running stream's checkpoint
        t |> success(opens(m, 1l, first).keeps >= 2l, "room for the checkpoints")
        feed(m, 1l, 0l, first, marks)
        var inscope said <- go_on(m, 1l, -1l, 6)
        let joined = opens(m, 2l, other)
        t |> equal(joined.cached, common, "the shared rows")
        var inscope other_said <- reply(m, 2l, long_length(other) - joined.cached, 12)
        t |> equal(other_said, other_says, "over a copied opening")
        said |> push_from(go_on(m, 1l, said[5], 6))
        t |> equal(said, first_says, "the stream it was copied off")
        // the next turn of a finished stream goes on in its slot, from its last state
        m->end(1l, StreamEnd(keep = true, head = "first"))
        m->end(2l, StreamEnd())
        t |> equal([for (c in m->cache_list()); c.preview], ["first"])
        t |> equal(m->cached_len(turn), n + 11l, "the prompt and all of the reply that was fed")
        // a next turn that writes the prompt's end otherwise goes on from the checkpoint ahead of it
        t |> equal(m->cached_len(edited), n - 4l, "the checkpoint past the shared one")
        let next = opens(m, 4l, turn)
        t |> equal(next.cached, n + 11l)
        t |> equal(length(m->cache_list()), 0, "in place")
        var inscope turn_said <- reply(m, 4l, long_length(turn) - next.cached, 12)
        t |> equal(turn_said, turn_says, "the next turn")
        m->end(4l, StreamEnd(keep = true, head = "turn"))
        let back = opens(m, 5l, edited)
        t |> equal(back.cached, n - 4l)
        var inscope edited_said <- reply(m, 5l, long_length(edited) - back.cached, 12)
        t |> equal(edited_said, edited_says, "from the checkpoint")
        m->end(5l, StreamEnd(keep = true, head = "edited"))
        // nothing of a stream that asked for it, or of a cleared cache
        t |> equal(opens(m, 6l, turn, true).cached, 0l)
        m->end(6l, StreamEnd())
        t |> success(m->cache_clear().checkpoints > 0l)
        t |> equal(m->cached_len(turn), 0l)
        m->drop_all()
        t |> equal(length(m->cache_list()), 0)
    }
}

[test(description = "a slot out of room for checkpoints lets a conversation's own go ahead of a shared opening's", timeout = 60)]
def test_qwen35_checkpoints_make_room(t : T?) {
    with_qwen35(t, EIGHT) $(var m) {
        var inscope prompt <- [for (i in range64(200l)); 1000l + i * 7l]
        let room = opens(m, 1l, prompt).keeps
        t |> success(room >= 2l && room < 9l, "{room} checkpoints a stream")
        feed(m, 1l, 0l, prompt, [for (i in range64(room + 2l)); 20l + i * 16l])
        m->end(1l, StreamEnd(keep = true))
        let last = 20l + (room + 1l) * 16l
        for (at, stands in [20l, 36l, 52l, last - 16l, last], [true, false, false, true, true]) {
            var inscope cut <- [for (x, i in prompt, count()); int64(i) < at ? x : 9l]
            t |> equal(m->cached_len(cut) == at, stands, "the checkpoint after {at} rows")
        }
        m->drop_all()
    }
}

[test(description = "a conversation that lost the one slot there is comes back from the extra cache and says what it says fresh, as does another on its opening", timeout = 120)]
def test_qwen35_extra_cache(t : T?) {
    with_qwen35(t, LlmSettings(home = HOME, ctx = 1024l, streams = 1l, extra_tokens = 2048l, checkpoints = 2l, extra_checkpoints = 4l)) $(var m) {
        let words & = unsafe(*(m->text()->words()))
        var inscope opening : array<int64>
        while (long_length(opening) < 300l) {
            opening |> push_from(encode(words, PROMPTS[long_length(opening) % 8l]))
        }
        let common = long_length(opening)
        var inscope first := opening
        first |> push_from(encode(words, PROMPTS[1]))
        var inscope other := opening
        other |> push_from(encode(words, PROMPTS[5]))
        var inscope apart <- encode(words, PROMPTS[3])
        var inscope first_says <- fresh(m, first, 12l)
        var inscope other_says <- fresh(m, other, 12l)
        var inscope apart_says <- fresh(m, apart, 12l)
        var inscope turn := first
        turn |> push_from(first_says, encode(words, PROMPTS[7], false))
        var inscope turn_says <- fresh(m, turn, 12l)
        m->cache_clear()
        var inscope marks <- [common]
        opens(m, 1l, first)
        feed(m, 1l, 0l, first, marks)
        t |> equal(go_on(m, 1l, -1l, 12), first_says)
        m->end(1l, StreamEnd(keep = true, head = "first"))
        t |> equal(m->stats().cache_pages, 0l, "nothing is filed while the slot has it")
        t |> equal(opens(m, 2l, apart).cached, 0l)
        t |> equal(reply(m, 2l, long_length(apart), 12), apart_says, "in the slot of the one that is filed")
        m->end(2l, StreamEnd())
        t |> equal(m->stats().cache_pages, 2l)
        t |> equal(m->cached_len(other), common, "the state after the shared opening")
        let cached = opens(m, 3l, other).cached
        t |> success(cached >= common, "{cached} of {common} shared")
        t |> equal(reply(m, 3l, long_length(other) - cached, 12), other_says, "another on the filed opening")
        m->end(3l, StreamEnd(keep = true, head = "other"))
        let back = opens(m, 4l, turn)
        t |> equal(back.cached, long_length(first) + 11l, "the prompt and all of the reply that was fed")
        t |> equal(reply(m, 4l, long_length(turn) - back.cached, 12), turn_says, "the next turn")
        m->end(4l, StreamEnd(keep = true, head = "turn"))
        t |> success(m->cache_clear().pages >= 2l)
        t |> equal(m->cached_len(turn), 0l)
    }
}

[test(description = "the family refuses, with a reason, a home, a mode, a drafter and a file it does not serve")]
def test_qwen35_refusals(t : T?) {
    var family = find_llm_family("qwen35")
    if (empty(HOME)) {
        t |> skip("needs Metal or CUDA")
        return
    }
    t |> success(find(family->refuses(path_join(MODELS, FILES[0]), LlmSettings(home = "cpu")), "cpu") >= 0, "a home")
    t |> success(find(family->refuses(path_join(MODELS, FILES[0]), LlmSettings(home = HOME, mode = "hybrid")), "hybrid") >= 0, "a mode")
    t |> success(find(family->refuses(path_join(MODELS, FILES[0]), LlmSettings(home = HOME, drafter = "d.gguf")), "drafter") >= 0, "a drafter")
    t |> success(find(family->refuses("no_such.gguf", LlmSettings(home = HOME)), "no_such.gguf") >= 0, "a file")
}
