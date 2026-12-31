options gen2
options _dasllama_internal = true

module _qwen35_chats shared public

require _qwen35_rig public
require _made_tower
require dasllama/dasllama_chat_text   // media_position_id
require dasllama/dasllama_math   // with_dasllama_jobque_
require daslib/jobque_boost
require daslib/strings_boost   // join

// What a home says to chats of Qwen3.5 0.8B, driven the way the scheduler drives it: each function here is one model loaded, or a few
// where the settings are what is asked about, and the checks a home's test file has made of it.

// each goes on in one way alone, both files sure of every token of it: no kernel's rounding changes what is said
let PROMPTS = ["1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12,", "a b c d e f g a b c d e f g a b c d e f g a b c",
    "Monday, Tuesday, Wednesday, Thursday, Friday, Saturday, Sunday, Monday, Tuesday, Wednesday,", "one two three one two three one two three one two",
    "10 20 30 40 50 60 70 80 90 100 110 120", "100, 99, 98, 97, 96, 95, 94, 93,", "List of prime numbers: 2, 3, 5,", "A1 B2 C3 D4 E5 F6 G7 H8"]
// what goes on from this shows a lost opening, which the prompts above do not: they go on from their own last words
let TALE = "Mira kept seven goats on a hill above the harbour, and each goat wore a bell of a different metal. The smith Oren had cast them in the winter the lake froze, trading them for cheese and for one old map. On the map a road ran out past the last pier and simply stopped, with a small red cross where the sea began. Nobody in the village would say what the cross meant, though the ferryman Tobias turned pale when he saw it. "
let ENDINGS = ["One evening Mira", "The smith Oren told her that", "Tobias finally said: \""]

def greedy(var m : LlmModel?; prompts : array<array<int64>>; steps, window : int64) : array<array<int64>> =>
    <- replies(m, prompts, steps, window, [SamplingParams()])

//! streams 0 on opened on `prompts`, stream `i` sampled by `how[i % length(how)]`, and all of them read, `window` rows of each at a time
def opens_all(var m : LlmModel?; prompts : array<array<int64>>; window : int64; how : array<SamplingParams>) {
    for (p, id in prompts, count()) {
        var ask = StreamAsk(id = int64(id), sampler = how[id % length(how)])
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
}

//! ... and `steps` more tokens of each, behind those already in `out`
def say_on(var m : LlmModel?; steps : int64; var out : array<array<int64>>) {
    var inscope asks <- [for (o, id in out, range64(long_length(out))); DecodeAsk(id = id, feed = empty(o) ? -1l : back(o))]
    var inscope answers : array<DecodeAnswer>
    for (_ in range64(steps)) {
        m->decode(asks, answers)
        for (a, k, o in answers, asks, out) {
            o |> push(a.toks[0])
            k.feed = a.toks[0]
        }
    }
}

//! each prompt's reply, stream `i` sampled by `how[i % length(how)]`
def replies(var m : LlmModel?; prompts : array<array<int64>>; steps, window : int64; how : array<SamplingParams>) : array<array<int64>> {
    var out : array<array<int64>>
    out |> resize(length(prompts))
    opens_all(m, prompts, window, how)
    say_on(m, steps, out)
    for (id in range64(long_length(prompts))) {
        m->end(id, StreamEnd())
    }
    return <- out
}

//! `n` tokens of the tale told over and over, from its token `from` on
def told(tale : array<int64>; from, n : int64) : array<int64> =>
    <- [for (i in range64(from, from + n)); tale[i % long_length(tale)]]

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

//! the next `n` tokens of stream `id`, `feed` first
def go_on(var m : LlmModel?; id, feed : int64; n : int) : array<int64> {
    var inscope asks <- [DecodeAsk(id = id, feed = feed)]
    var inscope answers : array<DecodeAnswer>
    return <- [for (_ in range(n)); next_of(m, asks, answers)]
}

def next_of(var m : LlmModel?; var asks : array<DecodeAsk>; var answers : array<DecodeAnswer>) : int64 {
    m->decode(asks, answers)
    asks[0].feed = answers[0].toks[0]
    return asks[0].feed
}

//! what the prompt is answered with nothing kept to start from
def fresh(var m : LlmModel?; prompt : array<int64>; n : int64) : array<int64> {
    m->cache_clear()
    var inscope one : array<array<int64>>
    one |> push_clone(prompt)
    var inscope said <- greedy(m, one, n, 2048l)
    return <- clone_to_move(said[0])
}

def opens(var m : LlmModel?; id : int64; prompt : array<int64>; no_cache : bool = false) : BeginAnswer {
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

//! prefills `prompt` from row `from` on in stream `id`, a checkpoint after each of `marks`, as the server does: in one call where a home
//! keeps so many inside it
def private feed(var m : LlmModel?; id, from : int64; prompt, marks : array<int64>) {
    if (long_length(marks) > m->info().keep_inside) {
        feed_cut(m, id, from, prompt, marks)
        return
    }
    var inscope whole <- [PrefillAsk(id = id, rows = long_length(prompt) - from, keep_at <- [for (x in marks); KeepAt(at = x, opening = x == marks[0]); where x > from])]
    m->prefill(whole)
}

//! ... in calls that end at each of them
def private feed_cut(var m : LlmModel?; id, from : int64; prompt, marks : array<int64>) {
    var at = from
    for (to in [for (x in marks); x; where x > from]) {
        var inscope asks <- [PrefillAsk(id = id, rows = to - at, keep_at <- [KeepAt(at = to, opening = to == marks[0])])]
        m->prefill(asks)
        at = to
    }
    var inscope rest <- [PrefillAsk(id = id, rows = long_length(prompt) - at)]
    m->prefill(rest)
}

//! what `prompt` is answered with nothing kept to start from, cut where a run that starts at the last of `marks` is, so both round alike;
//! `at_each` = that run left more of them than a home keeps inside a call, and its calls ended at each
def private cut_fresh(var m : LlmModel?; prompt, marks : array<int64>; n : int; at_each : bool = false) : array<int64> {
    let at = marks[long_length(marks) - 1l]
    m->cache_clear()
    opens(m, 90l, prompt)
    if (at_each) {
        feed_cut(m, 90l, 0l, prompt, marks)
    } else {
        var inscope ahead <- [for (x, i in prompt, count()); x; where int64(i) < at]
        feed(m, 90l, 0l, ahead, marks)
        var inscope rest <- [PrefillAsk(id = 90l, rows = long_length(prompt) - at)]
        m->prefill(rest)
    }
    var inscope said <- go_on(m, 90l, -1l, n)
    m->end(90l, StreamEnd())
    m->cache_clear()
    return <- said
}

//! the next turn's prompt off what is kept: the rows it finds in place, then 12 tokens of its reply
def private taken_up(var m : LlmModel?; prompt : array<int64>) : array<int64> {
    let next = opens(m, 9l, prompt)
    var said <- [next.cached]
    said |> push_from(reply(m, 9l, long_length(prompt) - next.cached, 12))
    m->end(9l, StreamEnd())
    return <- said
}

// ===== eight streams of 4096 tokens =====

let EIGHT = LlmSettings(ctx = 4096l, streams = 8l)

def in_any_windows(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompts <- [for (p in PROMPTS); encode_(words, p)]
    var inscope together <- greedy(m, prompts, 24l, 2048l)
    t |> success(find(decode_(words, together[6]), "7, 11") >= 0, "'{decode_(words, together[6])}'")
    for (p, i in prompts, count()) {
        var inscope one : array<array<int64>>
        one |> push_clone(p)
        var inscope alone <- greedy(m, one, 24l, 2048l)
        t |> equal(alone[0], together[i], "stream {i} alone and together")
    }
    for (window in [1l, 3l, 16l]) {
        var inscope cut <- greedy(m, prompts, 24l, window)
        for (said, want, i in cut, together, count()) {
            t |> equal(said, want, "windows of {window} rows, stream {i}")
        }
    }
}

def private picked_by_the_host(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompts <- [for (p in PROMPTS); encode_(words, p)]
    var inscope together <- greedy(m, prompts, 24l, 2048l)
    // a penalty too small to change a word has the host pick from the logits: every stream's, then every other's
    let by_host = SamplingParams(presence_penalty = 1.0e-6)
    var inscope sampled <- replies(m, prompts, 24l, 2048l, [by_host])
    var inscope mixed <- replies(m, prompts, 24l, 2048l, [SamplingParams(), by_host])
    for (every, other, want, i in sampled, mixed, together, count()) {
        t |> equal(every, want, "stream {i}, all picked by the host")
        t |> equal(other, want, "stream {i}, every other one picked by the host")
    }
}

def private sampled(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompts <- [for (p, i in PROMPTS, count()); encode_(words, p); where i < 4]
    t |> success(m->info().picks_top)
    let best = SamplingParams()
    let chat = SamplingParams(temp = 1.2, top_k = 20l, top_p = 0.95, min_p = 0.3)
    let nucleus = SamplingParams(temp = 1.0, top_p = 0.8)
    let kept_down = SamplingParams(temp = 0.9, min_p = 0.05, penalty = 1.1, presence_penalty = 0.2)
    let every = SamplingParams(temp = 1.0)
    let flat = SamplingParams(temp = 50.0, top_p = 0.999)        // its nucleus is wider than what is picked out
    let steps = 11l     // of a reply's 12 tokens the first is drawn from the prompt's logits
    for (how, top_streams, gpu_steps, what in [[chat], [chat, nucleus, kept_down, chat], [best, chat], [every, chat, best, nucleus], [flat, best]], [4l, 4l, 2l, 2l, 0l], [steps, 0l, steps, 0l, 0l],
            ["chats", "samplers of three kinds", "every other one greedy", "greedy ones and one with no cut", "a flat row"]) {
        set_select_landing(false)
        let served_before = sel_served()
        var inscope want <- replies(m, prompts, 12l, 2048l, how)
        t |> equal(sel_served(), served_before, "{what}: the control reads whole rows")
        set_select_landing(true)
        let ahead_before = m->stats().steps_ahead
        var inscope said <- replies(m, prompts, 12l, 2048l, how)
        // now and then a nucleus is wider than what was picked out: that row lands whole
        let served = sel_served() - served_before
        let most = top_streams * steps
        t |> success(served <= most && served >= most * 9l / steps, "{what}: {served} tokens of {most} drawn from the largest logits")
        let ahead = m->stats().steps_ahead - ahead_before
        t |> success(m->info().home == "metal" && gpu_steps > 0l ? ahead >= gpu_steps - 2l : ahead == 0l, "{what}: {ahead} steps went ahead")
        for (x, y, i in said, want, count()) {
            t |> equal(x, y, "{what}, stream {i}")
        }
    }
}

def private goes_on_far(t : T?; var m : LlmModel?; words : ModelText) {
    let round = encode_(words, " a b c d e f g", false)
    var inscope one : array<array<int64>>
    one |> emplace([for (i in range64(2400l)); round[i % long_length(round)]])
    var inscope said <- greedy(m, one, 21l, 2048l)
    t |> equal(said[0], [for (i in range64(2400l, 2421l)); round[i % long_length(round)]], "'{decode_(words, said[0])}'")
    let own = g_home->repeats()
    var inscope tale <- encode_(words, empty(own) ? TALE : own, false)
    for (n, streams in [3200l, 700l], [1l, 4l]) {
        var inscope far <- [for (s in range64(streams)); told(tale, 0l, n + s * 9l)]
        var inscope on <- greedy(m, far, 40l, 2048l)
        for (x, s in on, count()) {
            t |> equal(x, told(tale, n + int64(s) * 9l, 40l), "{streams} streams past {n} tokens, stream {s}")
        }
    }
}

def private a_step_nobody_takes(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope first <- encode_(words, PROMPTS[1])
    var inscope second <- encode_(words, PROMPTS[5])
    let odd = encode_(words, " dragon", false)[0]
    // alone, the odd token part of the prompt
    var inscope asks <- [DecodeAsk(id = 0l, feed = open_stream(m, 0l, first))]
    var inscope answers : array<DecodeAnswer>
    var inscope longer := first
    longer |> reserve(length(first) + 4)
    for (_ in range(3)) {
        longer |> push(asks[0].feed)
        m->decode(asks, answers)
        asks[0].feed = answers[0].toks[0]
    }
    t |> success(asks[0].feed != odd, "control: the odd token is not the pick")
    longer |> push(odd)
    m->end(0l, StreamEnd())
    var ask = StreamAsk(id = 0l)
    ask.prompt := longer
    m->begin(ask)
    for (rows in [long_length(first), 1l, 1l, 1l, 1l]) {    // as the stream below reads them: kernels of one row and of several round otherwise
        var inscope read <- [PrefillAsk(id = 0l, rows = rows)]
        m->prefill(read)
    }
    var inscope want <- go_on(m, 0l, -1l, 12)
    m->end(0l, StreamEnd())
    var inscope joins <- [clone_to_move(second)]
    var inscope joined_want <- greedy(m, joins, 12l, 2048l)
    // the same, the odd token fed over the pick, a neighbour coming and going on the way
    var inscope both <- [DecodeAsk(id = 0l, feed = open_stream(m, 0l, first))]
    for (_ in range(3)) {
        m->decode(both, answers)
        both[0].feed = answers[0].toks[0]
    }
    both[0].feed = odd
    var inscope said, joined : array<int64>
    said |> reserve(12)
    joined |> reserve(12)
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
    t |> equal(said, want, "the stream that was there all along")
    for (i in range(length(joined))) {
        t |> equal(joined[i], joined_want[0][i], "the one that joined, token {i}")
    }
}

def private started_from_a_state(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope opening : array<int64>
    while (long_length(opening) < 300l) {
        opening |> push_from(encode_(words, PROMPTS[long_length(opening) % 8l]))
    }
    let common = long_length(opening)
    var inscope first := opening
    first |> push_from(encode_(words, PROMPTS[1]))
    var inscope other := opening
    other |> push_from(encode_(words, PROMPTS[5]))
    let n = long_length(first)
    var inscope first_says <- fresh(m, first, 12l)
    var inscope other_says <- fresh(m, other, 12l)
    var inscope turn := first
    turn |> push_from(first_says, encode_(words, PROMPTS[7], false))
    var inscope turn_says <- fresh(m, turn, 12l)
    var inscope edited := first
    edited |> resize(n - 4l)
    edited |> push_from(encode_(words, PROMPTS[3], false))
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

def private free_text_from_checkpoints(t : T?; var m : LlmModel?; words : ModelText) {
    let common = 140l           // a call of so many rows is padded as one with an ending behind them: both round alike
    var inscope opening <- told(encode_(words, TALE), 0l, common)
    var inscope marks <- [common]
    var inscope prompts, want : array<array<int64>>
    prompts |> reserve(length(ENDINGS))
    want |> reserve(length(ENDINGS))
    for (e in ENDINGS) {
        var inscope p := opening
        p |> push_from(encode_(words, e, false))
        want |> emplace(cut_fresh(m, p, marks, 40))
        prompts |> emplace(p)
    }
    opens(m, 0l, prompts[0])
    feed(m, 0l, 0l, prompts[0], marks)
    var inscope whole_says <- go_on(m, 0l, -1l, 40)
    m->drop_all()
    opens(m, 1l, prompts[0])
    feed(m, 1l, 0l, prompts[0], marks)
    t |> equal(opens(m, 2l, prompts[1]).cached, common)
    t |> equal(reply(m, 2l, long_length(prompts[1]) - common, 40), want[1], "off a running stream's checkpoint")
    t |> equal(go_on(m, 1l, -1l, 40), whole_says, "the stream it was copied off")
    m->end(1l, StreamEnd())
    t |> equal(opens(m, 3l, prompts[2]).cached, common)
    t |> equal(reply(m, 3l, long_length(prompts[2]) - common, 40), want[2], "off the copy's own checkpoint")
    m->drop_all()
    // a next turn that writes the prompt's end another way goes on in the slot it has, from the checkpoint ahead of the change
    let changed = long_length(prompts[0]) - 2l
    marks |> push(changed)
    var inscope edited <- [for (x, i in prompts[0], count()); x; where int64(i) < changed]
    edited |> push_from(encode_(words, ENDINGS[2], false))
    var inscope edited_says <- cut_fresh(m, edited, marks, 40)
    opens(m, 4l, prompts[0])
    feed(m, 4l, 0l, prompts[0], marks)
    go_on(m, 4l, -1l, 40)
    m->end(4l, StreamEnd(keep = true, head = "evening"))
    t |> equal(opens(m, 5l, edited).cached, changed)
    t |> equal(length(m->cache_list()), 0, "in place")
    t |> equal(reply(m, 5l, long_length(edited) - changed, 40), edited_says, "from its own slot's checkpoint")
    m->drop_all()
}

def private checkpoints_make_room(t : T?; var m : LlmModel?; _words : ModelText) {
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

def private takes_no_pictures(t : T?; var m : LlmModel?; _words : ModelText) {
    t |> equal(m->picture_grid(320l, 256l), int2(0), "no tower, no pictures")
    var ask = StreamAsk(id = 1l)
    ask.prompt <- [for (r in range64(20l)); media_position_id(1ul, r)]
    ask.spans |> emplace(MediaSpan(at = 0l, n = 4l, grid = int2(2, 2), non_causal = true))
    t |> success(find(m->begin(ask).why, "no tower") >= 0, "a picture for it")
}

def private saved_and_back(t : T?; var m : LlmModel?; words : ModelText) {
    in_a_folder(t) $(folder) {
        let path = path_join(folder, "saved.ctx")
        var inscope none <- m->context_save(path)
        t |> success(find(none.why, "no finished conversation") >= 0, "nothing ended yet: {none.why}")
        var inscope first : array<int64>
        while (long_length(first) < 600l) {
            first |> push_from(encode_(words, PROMPTS[long_length(first) % 8l]))
        }
        let mark = long_length(first) - 200l
        for (edited in [false, true]) {
            opens(m, 1l, first)
            feed(m, 1l, 0l, first, [mark])
            var inscope said <- go_on(m, 1l, -1l, 8)
            m->end(1l, StreamEnd(keep = true, head = "the first"))
            let kept = m->cache_list()[0].tokens
            var inscope saved <- m->context_save(path)
            t |> equal(saved.why, "")
            t |> equal(saved.tokens, kept, "every row")
            t |> equal(saved.bytes, int64(stat(path).size), "as many bytes as it says")
            var inscope prompt <- [for (i in range64(edited ? mark + 40l : long_length(first))); first[i]]
            if (!edited) {
                prompt |> push_from(said)
            }
            prompt |> push_from(encode_(words, PROMPTS[7], false))
            var inscope in_place <- taken_up(m, prompt)
            t |> equal(in_place[0], edited ? mark : kept, "from its checkpoint, or its last row")
            m->cache_clear()
            t |> equal(m->cached_len(prompt), 0l, "nothing is left")
            var inscope back <- m->context_restore(path)
            t |> equal(back.why, "")
            t |> equal(back.tokens, kept)
            t |> equal([for (c in m->cache_list()); "{c.preview} {c.tokens}"], ["the first {kept}"], "listed as it was")
            t |> equal(taken_up(m, prompt), in_place, edited ? "from the checkpoint" : "the next turn")
            m->cache_clear()
        }
        // a file it does not take leaves what is kept
        var inscope whole <- m->context_restore(path)
        t |> equal(length(m->cache_list()), 1)
        var inscope bytes <- [for (_ in range64(whole.bytes)); 0u8]
        fopen(path, "rb") $(f) {
            long_fread(f, bytes)
        }
        for (what, why in ["cut", "home", "version"], ["is cut short", "another model recorded the file, or another home", "not a context file of this version"]) {
            var inscope other := bytes
            if (what == "cut") {
                other |> resize(length(other) - 1)
            } else {
                let at = what == "home" ? 8 : 0
                other[at] = uint8(uint(other[at]) ^ 1u)
            }
            fopen(path, "wb") $(f) {
                long_fwrite(f, other)
            }
            var inscope back <- m->context_restore(path)
            t |> success(find(back.why, why) >= 0, "{what}: {back.why}")
            t |> equal(length(m->cache_list()), 1, "{what}: nothing kept went")
        }
        var inscope gone <- m->context_restore("{path}.none")
        t |> success(find(gone.why, "does not open") >= 0)
        t |> success(m->cache_clear().context > 0l, "a clear tells how many tokens it let go of")
    }
}

def private keeps_no_file(t : T?; var m : LlmModel?; _words : ModelText) {
    t |> success(find(m->context_save("nowhere.ctx").why, "keeps no context file") >= 0)
}

//! `more` = what this home alone is asked
def eight_streams(t : T?; more : array<Asked> = array<Asked>(); path : string = MODEL) {
    var inscope all <- [
        ("together they say what each says alone, whatever the prefill window, and the primes go on", @@in_any_windows),
        ("one goes on right past two and three thousand tokens, and four past seven hundred, where a step walks the keys other ways", @@goes_on_far),
        ("a step sent ahead that nobody takes leaves no trace: a stream fed another token than its pick, one that loses its neighbour and one that joins say what they say alone", @@a_step_nobody_takes),
        ("a prompt starts from a state another stream has or left - its end or a checkpoint, never between - and says what it says without it", @@started_from_a_state),
        ("free text goes on the same from a running stream's checkpoint, from the one its copy keeps after that stream is gone, and from its own slot's", @@free_text_from_checkpoints),
        ("a slot out of room for checkpoints lets a conversation's own go ahead of a shared opening's", @@checkpoints_make_room),
        ("a model served with no tower takes no pictures", @@takes_no_pictures)]
    if (g_home->name() == "cpu") {          // it picks every token by the host, and has nothing on a card to save
        all |> push(("a conversation is kept in no file, and it says so", @@keeps_no_file))
    } else {
        all |> push(("streams say the same whoever picks their tokens, the card or the host", @@picked_by_the_host))
        all |> push(("streams that sample say the same whether the card picks a row's largest logits out or the host reads them all: alone, among greedy streams and unlimited ones, under penalties, and where the largest do not settle it", @@sampled))
        all |> push(("a finished conversation goes to a file and comes back into an emptied model: its next turn says what it says in place, from its last row and from a checkpoint; a file cut short, another home's or no context file is refused with everything kept as it was", @@saved_and_back))
    }
    all |> push_from(more)
    ask_model(t, path, EIGHT, all)
}

//! the same of a file in another format, whose multiplies are other kernels
def eight_of_q4_k(t : T?) {
    ask_model(t, MODEL_K, EIGHT, [("together they say what each says alone, whatever the prefill window, and the primes go on", @@in_any_windows)])
}

// ===== the settings of the cache =====

let private ALL_FORMATS = [KVDtype.f16, KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4]
let BLOCK_FORMATS = [KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4]

def private says_it_in_blocks(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompts <- [for (p in PROMPTS); encode_(words, p)]
    var inscope whole <- greedy(m, prompts, 24l, 2048l)
    t |> success(find(decode_(words, whole[6]), "7, 11") >= 0, "'{decode_(words, whole[6])}'")
    for (window in [1l, 16l]) {
        var inscope cut <- greedy(m, prompts, 24l, window)
        for (said, want, i in cut, whole, count()) {
            t |> equal(said, want, "windows of {window} rows, stream {i}")
        }
    }
}

//! A model a format of the cache. In blocks each says and goes on as it should; of what a cache of f16 takes one of q8_0 saves 30 parts in 64
//! and one of tq4 or nvfp4 46; the sixteen spare rows of a card's cache are planned at their own bytes; and a conversation kept in one format
//! is refused by the next, two formats of as many bytes among them
def cache_formats(t : T?) {
    in_a_folder(t) $(folder) {
        let path = path_join(folder, "saved.ctx")
        let saves = g_home->name() != "cpu"
        var bytes : table<KVDtype; int64>
        var beside : table<KVDtype; uint64>
        var was = KVDtype.automatic
        for (kv in ALL_FORMATS) {
            var how := EIGHT
            how.kv = kv
            with_model(t, MODEL, how) $(var m; words) {
                t |> success(starts_with(m->stats().kept, "{kv} rows"), "{m->stats().kept}")
                bytes |> insert(kv, m->stats().kv_bytes)
                beside |> insert(kv, g_home->bytes_beside_cache(m, kv))
                if (saves) {
                    if (was != KVDtype.automatic) {
                        t |> equal(m->context_restore(path).why, "the file's keys and values are {was}, this model's cache keeps {kv}")
                    }
                    var inscope tale <- encode_(words, TALE)
                    opens(m, 1l, tale)
                    reply(m, 1l, long_length(tale), 2)
                    m->end(1l, StreamEnd(keep = true))
                    t |> equal(m->context_save(path).why, "", "{kv} is kept")
                    was = kv
                }
                if (kv != KVDtype.f16) {        // f16 is what a card keeps unasked
                    ask_all(t, m, [("{kv}: a model counts up the primes, and says the same in windows of one row, of sixteen and of all", @@says_it_in_blocks),
                        ("{kv}: it goes on right past three thousand tokens", @@goes_on_far)])
                }
            }
        }
        return if (length(bytes) < 3)           // no such home here
        let (halves, eights, fours) = (bytes?[KVDtype.f16] ?? 0l, bytes?[KVDtype.q8_0] ?? 0l, bytes?[KVDtype.tq4] ?? 0l)
        t |> success(halves > eights && abs((halves - eights) * 46l - (halves - fours) * 30l) * 100l < (halves - fours) * 30l, "{bytes}")
        t |> equal(bytes?[KVDtype.nvfp4] ?? fours, fours)
        let whole = beside?[KVDtype.q8_0] ?? 0ul
        t |> equal(beside?[KVDtype.nvfp4] ?? whole, whole, "what no stream and no spare row adds to")
    }
}

//! a conversation that lost the model's one slot to another goes on from the extra cache, and so does a third on its opening
def private lost_and_back(t : T?; var m : LlmModel?; words : ModelText) {
    let kept = m->stats().kept
    var inscope opening : array<int64>
    while (long_length(opening) < 300l) {
        opening |> push_from(encode_(words, PROMPTS[long_length(opening) % 8l]))
    }
    let common = long_length(opening)
    var inscope first := opening
    first |> push_from(encode_(words, PROMPTS[1]))
    var inscope other := opening
    other |> push_from(encode_(words, PROMPTS[5]))
    var inscope apart <- encode_(words, PROMPTS[3])
    var inscope first_says <- fresh(m, first, 12l)
    var inscope other_says <- fresh(m, other, 12l)
    var inscope apart_says <- fresh(m, apart, 12l)
    var inscope turn := first
    turn |> push_from(first_says, encode_(words, PROMPTS[7], false))
    var inscope turn_says <- fresh(m, turn, 12l)
    m->cache_clear()
    var inscope marks <- [common]
    opens(m, 1l, first)
    feed(m, 1l, 0l, first, marks)
    t |> equal(go_on(m, 1l, -1l, 12), first_says, kept)
    m->end(1l, StreamEnd(keep = true, head = "first"))
    t |> equal(m->stats().cache_pages, 0l, "nothing is filed while the slot has it")
    t |> equal(opens(m, 2l, apart).cached, 0l)
    t |> equal(reply(m, 2l, long_length(apart), 12), apart_says, "in the slot of the one that is filed, {kept}")
    m->end(2l, StreamEnd())
    t |> equal(m->stats().cache_pages, 2l)
    t |> equal(m->cached_len(other), common, "the state after the shared opening")
    let cached = opens(m, 3l, other).cached
    t |> success(cached >= common, "{cached} of {common} shared")
    t |> equal(reply(m, 3l, long_length(other) - cached, 12), other_says, "another on the filed opening, {kept}")
    m->end(3l, StreamEnd(keep = true, head = "other"))
    let back = opens(m, 4l, turn)
    t |> equal(back.cached, long_length(first) + 11l, "the prompt and all of the reply that was fed")
    t |> equal(reply(m, 4l, long_length(turn) - back.cached, 12), turn_says, "the next turn, {kept}")
    m->end(4l, StreamEnd(keep = true, head = "turn"))
    t |> success(m->cache_clear().pages >= 2l)
    t |> equal(m->cached_len(turn), 0l)
}

def private a_tale_on_a_filed_opening(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope apart <- encode_(words, PROMPTS[3])
    var inscope marks <- [320l]
    var inscope tale <- told(encode_(words, TALE, false), 0l, 320l)      // free text: what a lost row or state changes
    var inscope evening := tale
    evening |> push_from(encode_(words, ENDINGS[0], false))
    var inscope smith := tale
    smith |> push_from(encode_(words, ENDINGS[1], false))
    var inscope smith_says <- cut_fresh(m, smith, marks, 40)
    opens(m, 5l, evening)
    feed(m, 5l, 0l, evening, marks)
    m->end(5l, StreamEnd(keep = true, head = "evening"))
    opens(m, 6l, apart)
    reply(m, 6l, long_length(apart), 12)
    m->end(6l, StreamEnd())
    t |> equal(opens(m, 7l, smith).cached, 320l, "off the extra cache")
    t |> equal(reply(m, 7l, long_length(smith) - 320l, 40), smith_says, "a tale on the filed opening")
    m->drop_all()
}

//! one slot, and an extra cache for what loses it; again in each of `formats` of the cache
def extra_cache(t : T?; path : string = MODEL; formats : array<KVDtype> = BLOCK_FORMATS) {
    var how = LlmSettings(ctx = 1024l, streams = 1l, extra_tokens = 2048l, checkpoints = 2l, extra_checkpoints = 4l)
    ask_model(t, path, how, [("a conversation that lost the one slot there is comes back from the extra cache and says what it says fresh, as does another on its opening", @@lost_and_back),
        ("free text on a filed opening says what it says fresh", @@a_tale_on_a_filed_opening)])
    for (kv in formats) {
        how.kv = kv
        ask_model(t, path, how, [("{kv}: a conversation that lost its slot comes back from the extra cache", @@lost_and_back)])
    }
}

//! each of `many` streams says what it says among eight
def many_as_eight(t : T?; var m : LlmModel?; words : ModelText; many : int) {
    var inscope eight <- [for (p in PROMPTS); encode_(words, p)]
    var inscope all <- [for (i in range(many)); clone_to_move(eight[(i * 3) % 8])]
    var inscope want <- greedy(m, eight, 24l, 2048l)
    var inscope said <- greedy(m, all, 24l, 2048l)
    for (x, i in said, count()) {
        t |> equal(x, want[(i * 3) % 8], "stream {i} of {many}")
    }
}

def twenty_as_eight(t : T?; var m : LlmModel?; words : ModelText) {
    many_as_eight(t, m, words, 20)
}

//! what two streams go on from: the states `goes_on_from` reads, then the logits
def stand_alike(t : T?; a, b : array<array<float>>; most : float; what : string) {
    for (x, y, nth in a, b, count()) {
        let off = apart(x, y)
        t |> success(off < most, "{what}, {nth < 4 ? GOES_ON[nth] : "the logits"}: {off} apart")
    }
}

//! `many` prompts end in one window, whose streams `in_window` counts, and each leaves its stream where a window of its own does: at what `stands_on`
//! reads as it ends the stream
def prompts_of_one_window(t : T?; var m : LlmModel?; words : ModelText; many : int64; in_window : block<() : int>; stands_on : block<(id : int64) : array<array<float>>>) {
    var inscope tale <- encode_(words, TALE, false)
    var inscope asks <- [for (id in range64(many)); PrefillAsk(id = id, rows = 30l)]
    for (id in range64(many)) {
        opens(m, id, told(tale, id, 30l), true)
    }
    m->prefill(asks)
    t |> equal(int64(invoke(in_window)), many, "every prompt ends in one window")
    var inscope all <- [for (id in range64(many)); invoke(stands_on, id)]
    for (one_of, id in all, range64(many)) {
        opens(m, id, told(tale, id, 30l), true)
        var inscope one <- [PrefillAsk(id = id, rows = 30l)]
        m->prefill(one)
        var inscope alone <- invoke(stands_on, id)
        stand_alike(t, one_of, alone, 0.05, "prompt {id}")
    }
}

//! `many` streams drawn from the largest logits the GPU picks out say what they say drawn from whole rows. Answers how many of their steps went
//! ahead of the asking
def many_drawn(t : T?; var m : LlmModel?; words : ModelText; many : int) : int64 {
    var inscope prompts <- [for (i in range(many)); encode_(words, PROMPTS[(i * 3) % 8])]
    let chat = SamplingParams(temp = 0.7, top_k = 20l, top_p = 0.95, min_p = 0.3)
    set_select_landing(false)
    var inscope want <- replies(m, prompts, 12l, 2048l, [chat])
    set_select_landing(true)
    let served = sel_served()
    let ahead = m->stats().steps_ahead
    var inscope said <- replies(m, prompts, 12l, 2048l, [chat])
    t |> success(sel_served() - served >= int64(many) * 9l, "{sel_served() - served} tokens drawn from the largest logits")
    for (x, y, i in said, want, count()) {
        t |> equal(x, y, "stream {i} of {many}")
    }
    return m->stats().steps_ahead - ahead
}

//! ... twenty, whose steps go ahead
def twenty_drawn(t : T?; var m : LlmModel?; words : ModelText) {
    let ahead = many_drawn(t, m, words, 20)
    t |> success(ahead >= 9l, "{ahead} steps went ahead")
}

def twenty_streams(t : T?) {
    ask_model(t, MODEL, LlmSettings(ctx = 512l, streams = 20l, checkpoints = 1l), [("each says what it says among eight", @@twenty_as_eight)])
}

def private each_of_its_own_row(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompt <- told(encode_(words, TALE), 0l, 2200l)
    var inscope marks <- [for (i in range64(125l)); 20l + i * 16l]
    for (k in [3l, 111l, 112l, 124l]) {
        var inscope cut <- [for (x, i in prompt, count()); x; where int64(i) < marks[k]]
        cut |> push_from(encode_(words, ENDINGS[0], false))
        var inscope ahead <- [for (x in marks); x; where x <= marks[k]]
        var inscope want <- cut_fresh(m, cut, ahead, 24, true)
        opens(m, 1l, prompt)
        feed(m, 1l, 0l, prompt, marks)
        t |> equal(opens(m, 2l, cut).cached, marks[k], "checkpoint {k}")
        t |> equal(reply(m, 2l, long_length(cut) - marks[k], 24), want, "from checkpoint {k}")
        m->drop_all()
    }
}

def private each_out_and_back(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompt <- told(encode_(words, TALE), 0l, 1800l)
    var inscope apart <- encode_(words, PROMPTS[3])
    var inscope marks <- [for (i in range64(100l)); 20l + i * 16l]
    for (k in [3l, 97l]) {
        var inscope cut <- [for (x, i in prompt, count()); x; where int64(i) < marks[k]]
        cut |> push_from(encode_(words, ENDINGS[0], false))
        var inscope ahead <- [for (x in marks); x; where x <= marks[k]]
        var inscope want <- cut_fresh(m, cut, ahead, 24, true)
        opens(m, 1l, prompt)
        feed(m, 1l, 0l, prompt, marks)
        go_on(m, 1l, -1l, 1)
        m->end(1l, StreamEnd(keep = true, head = "first"))
        opens(m, 2l, apart)
        reply(m, 2l, long_length(apart), 2)
        m->end(2l, StreamEnd())
        t |> success(m->stats().cache_pages > 0l, "it went to the extra cache")
        t |> equal(opens(m, 3l, cut).cached, marks[k], "checkpoint {k}")
        t |> equal(reply(m, 3l, long_length(cut) - marks[k], 24), want, "from checkpoint {k}")
        m->drop_all()
        m->cache_clear()
    }
}

//! more checkpoints than one buffer of a card holds, the slots' own and the extra cache's
def many_checkpoints(t : T?) {
    ask_model(t, MODEL, LlmSettings(ctx = 4096l, streams = 2l, checkpoints = 125l), [("each checkpoint is the state of its own row", @@each_of_its_own_row)])
    ask_model(t, MODEL, LlmSettings(ctx = 2048l, streams = 1l, checkpoints = 100l, extra_tokens = 4096l, extra_checkpoints = 101l),
        [("a conversation goes to the extra cache and comes back from a checkpoint in each buffer", @@each_out_and_back)])
}

def private saved_in_pieces(t : T?; var m : LlmModel?; words : ModelText) {
    in_a_folder(t) $(folder) {
        let path = path_join(folder, "long.ctx")
        var inscope turn <- told(encode_(words, TALE), 0l, 17000l)       // a layer's keys are 17 MB
        opens(m, 1l, turn)
        turn |> push_from(reply(m, 1l, long_length(turn), 4))
        m->end(1l, StreamEnd(keep = true, head = "long"))
        var inscope saved <- m->context_save(path)
        t |> equal(saved.why, "")
        turn |> push_from(encode_(words, ENDINGS[0], false))
        var inscope in_place <- taken_up(m, turn)
        m->cache_clear()
        opens(m, 2l, [for (i in range64(17000l)); 1000l + i % 50l])     // the slot gets rows of another
        reply(m, 2l, 17000l, 1)
        m->end(2l, StreamEnd())
        var inscope back <- m->context_restore(path)
        t |> equal(back.why, "")
        t |> equal(taken_up(m, turn), in_place, "the next turn")
    }
}

//! a conversation whose rows and states are more than a card's desk takes at once, and one saved with more checkpoints than the next model has places for
def saved_long_and_into_fewer(t : T?) {
    ask_model(t, MODEL, LlmSettings(ctx = 18432l, streams = 1l, checkpoints = 1l), [("a long conversation goes to a file and comes back whole", @@saved_in_pieces)])
    in_a_folder(t) $(folder) {
        let path = path_join(folder, "fewer.ctx")
        var inscope turn, want : array<int64>
        with_model(t, MODEL, LlmSettings(ctx = 2048l, streams = 2l, checkpoints = 4l)) $(var m; words) {
            while (long_length(turn) < 600l) {
                turn |> push_from(encode_(words, PROMPTS[long_length(turn) % 8l]))
            }
            opens(m, 1l, turn)
            feed(m, 1l, 0l, turn, [150l, 300l, 450l])
            turn |> push_from(go_on(m, 1l, -1l, 8))
            m->end(1l, StreamEnd(keep = true, head = "of three"))
            t |> equal(m->context_save(path).why, "")
            turn |> push_from(encode_(words, PROMPTS[7], false))
            want |> push_from(taken_up(m, turn))
        }
        return if (empty(want))
        with_model(t, MODEL, LlmSettings(ctx = 2048l, streams = 2l, checkpoints = 1l)) $(var m; _words) {
            t |> equal(m->context_restore(path).why, "")
            t |> equal(taken_up(m, turn), want, "the next turn of one saved with three checkpoints, where there is a place for one")
        }
    }
}

// ===== pictures =====

//! what stream `id` says of its prompt read `window` rows at a time from row `from`
def private says(var m : LlmModel?; id, from, rows, window : int64; words : ModelText; tokens : int = 24) : string {
    var at = from
    while (at < rows) {
        let n = min(window, rows - at)
        var inscope asks <- [PrefillAsk(id = id, rows = n)]
        m->prefill(asks)
        at += n
    }
    return colour_of(m, id, words, tokens)
}

//! the colours stream `id` names in its next `n` tokens, up to the end of its turn: past that it says what it likes
def private colour_of(var m : LlmModel?; id : int64; words : ModelText; n : int = 24) : string {
    let over = special_id(words, "<|im_end|>")
    var ids <- go_on(m, id, -1l, n)
    let end = find_index(ids, over)
    if (end >= 0) {
        ids |> resize(end)
    }
    let said = to_lower(decode_(words, ids))
    let named = join([for (c in ["red", "green"]); c; where find(said, c) >= 0], " and ")
    return empty(named) ? said : named
}

def private sees_colours(t : T?; var m : LlmModel?; words : ModelText) {
    let none : array<int64>
    let colours = [uint3(230u, 20u, 20u), uint3(20u, 200u, 40u)]
    t |> equal(m->info().cuts_media, m->info().home != "cpu", "a window may end inside a picture")
    t |> equal(m->picture_grid(320l, 256l), int2(10, 8))
    t |> equal(m->picture_grid(4096l, 4096l), int2(45, 45), "half the context, where the tower's cap is past it")
    for (colour, name in colours, ["red", "green"]) {
        for (window in [2048l, 100l, 33l]) {
            var ask <- ask_of_picture(m, 1l, words, colour, colour, none)
            let rows = long_length(ask.prompt)
            m->cache_clear()
            t |> equal(m->begin(ask).state, BeginState.ok)
            t |> equal(says(m, 1l, 0l, rows, window, words), name, "windows of {window}")
            t |> equal(m->encode_us(1l) > 0l, window == 2048l, "a picture's encode takes time, one the tower still holds none")
            m->end(1l, StreamEnd())
        }
    }
    // one of two colours, each where it stands however the picture is cut
    for (opening, name in ["The top half is", "The bottom half is"], ["red", "green"]) {
        for (window in [2048l, 100l, 33l]) {
            var ask <- ask_of_picture(m, 1l, words, colours[0], colours[1], none)
            ask.prompt |> push_from(encode_(words, opening, false))
            let rows = long_length(ask.prompt)
            m->cache_clear()
            t |> equal(m->begin(ask).state, BeginState.ok)
            t |> equal(says(m, 1l, 0l, rows, window, words, 1), name, "{opening}, windows of {window}")
            m->end(1l, StreamEnd())
        }
    }
    // two at once in one window, then one behind the other's picture in one prompt
    var red <- ask_of_picture(m, 1l, words, colours[0], colours[0], none)
    var green <- ask_of_picture(m, 2l, words, colours[1], colours[1], none)
    let rows = long_length(red.prompt)
    var inscope answered := red.prompt
    answered |> push_from(chat_tokens(words, ["Red.", "<|im_end|>", "\n"]))
    m->begin(red)
    m->begin(green)
    var inscope both <- [PrefillAsk(id = 1l, rows = rows, keep_at <- [KeepAt(at = rows)]), PrefillAsk(id = 2l, rows = rows)]
    m->prefill(both)
    t |> equal([for (id in [1l, 2l]); colour_of(m, id, words)], ["red", "green"], "side by side")
    m->end(2l, StreamEnd())
    m->end(1l, StreamEnd(keep = true, head = "red"))
    var anew <- ask_of_picture(m, 6l, words, colours[0], colours[0], none, false)
    anew.no_cache = true
    t |> equal(m->begin(anew).state, BeginState.need_media, "its rows stand, and it may not have them")
    var again <- ask_of_picture(m, 3l, words, colours[1], colours[1], answered)
    var first <- ask_of_picture(m, 3l, words, colours[0], colours[0], none, false)
    again.spans |> emplace(first.spans[0], 0)
    let whole = long_length(again.prompt)
    let begun = m->begin(again)
    t |> equal(begun.state, BeginState.ok, "the first picture is not asked for again")
    t |> equal(begun.cached, rows, "its rows stand")
    t |> equal(says(m, 3l, begun.cached, whole, 2048l, words), "green", "behind a red one")
    m->end(3l, StreamEnd())
    m->cache_clear()
    var lost <- ask_of_picture(m, 4l, words, colours[0], colours[0], none, false)
    t |> equal(m->begin(lost).state, BeginState.need_media, "nothing has it any more")
    var sound <- ask_of_picture(m, 5l, words, colours[0], colours[0], none)
    sound.spans[0].non_causal = false
    t |> success(find(m->begin(sound).why, "no audio") >= 0, "a span of sound")
    var wide <- ask_of_picture(m, 6l, words, colours[0], colours[0], none)
    wide.spans[0].grid = int2(128, 128)
    t |> success(find(m->begin(wide).why, "the model takes it on 10,8") >= 0, "more rows than the tower has room for")
    m->drop_all()
}

def private sees_past_a_window(t : T?; var m : LlmModel?; words : ModelText) {
    var ask <- ask_of_picture(m, 1l, words, uint3(20u, 200u, 40u), uint3(230u, 20u, 20u), array<int64>(), true, true)
    let rows = long_length(ask.prompt)
    t |> equal(ask.spans[0].n, 1280l)
    t |> equal(m->begin(ask).state, BeginState.ok)
    t |> equal(says(m, 1l, 0l, rows, 2048l, words, 40), "red and green")
    m->end(1l, StreamEnd())
}

//! `more` = what this home alone is asked
def pictures(t : T?; more : array<Asked> = array<Asked>(); path : string = MODEL; tower : string = TOWER) {
    var inscope all <- [
        ("it says what colour a picture is, whatever windows cut it, beside another picture's stream and behind another picture; one it has read needs no picture again, one it has not does; every card says that a window may end inside one", @@sees_colours),
        ("a picture of more rows than a prompt's window has is seen to its last ones, which are of another colour", @@sees_past_a_window)]
    all |> push_from(more)
    ask_model(t, path, LlmSettings(ctx = 4096l, streams = 4l, tower = tower), all)
}

//! a tower's file with no image keeps the model's from being ready and is what is still to bake; the driver bakes it, and refuses the model for a
//! tower that sees for another. `kind` is the home's name in an image's: a CPU's says which kind it is for
def tower_image(t : T?; kind : string) {
    return if (lacks(t, [MODEL]))
    in_a_folder(t) $(folder) {
        let how = LlmSettings(home = g_home->name(), tower = path_join(folder, "made_mmproj.gguf"))
        let image = "made_mmproj.qwen35-tower-{kind}.dlim"
        write_tower(t, how.tower, made_tower_shape(128l, 2l, 200l, 1024l))
        t |> equal(g_home->refuses(MODEL, how), "")
        t |> success(!g_home->image_ready(MODEL, how), "nothing is baked")
        t |> success(find(g_home->image_name(MODEL, how), image) >= 0, "'{g_home->image_name(MODEL, how)}'")
        t |> equal(g_home->bake(MODEL, how), "")
        t |> success(g_home->image_ready(MODEL, how) && stat(path_join(folder, image)).is_valid, "baked")
        write_tower(t, how.tower, made_tower_shape(128l, 2l, 200l, 192l))
        t |> success(!g_home->image_ready(MODEL, how), "another file, and the image of the first is not its")
        t |> success(find(g_home->refuses(MODEL, how), "sees for a model of 192 values a row") >= 0, "'{g_home->refuses(MODEL, how)}'")
    }
}

// ===== refusals =====

//! a file, a tower and, where the home drafts, a drafter that is not there is refused by its name; the family refuses the rest ahead of the driver
def refusals(t : T?; drafts : bool) {
    return if (lacks(t, [MODEL]))
    let on = g_home->name()
    let none = g_home->refuses("no_such.gguf", LlmSettings(home = on))
    t |> success(find(none, "no_such.gguf") >= 0, "a file: '{none}'")
    let blind = g_home->refuses(MODEL, LlmSettings(home = on, tower = "eye.gguf"))
    t |> success(find(blind, "eye.gguf") >= 0, "a tower: '{blind}'")
    if (drafts) {
        let undrafted = g_home->refuses(MODEL, LlmSettings(home = on, drafter = "d.gguf"))
        t |> success(find(undrafted, "d.gguf") >= 0, "a drafter: '{undrafted}'")
    }
}

//! an extra cache in main memory is refused by a home whose one memory is all there is
def extra_host_refused(t : T?) {
    let how = LlmSettings(home = g_home->name(), ctx = 512l, streams = 1l, extra_tokens = 1024l, extra_host = true)
    return if (lacks(t, [MODEL]))
    with_dasllama_jobque_() {
        var why = g_home->refuses(MODEL, how)
        t |> equal(why, "")
        if (!g_home->image_ready(MODEL, how)) {
            t |> equal(g_home->bake(MODEL, how), "")
        }
        let m = g_home->load(MODEL, how, why)
        t |> success(m == null && find(why, "one memory for it all") >= 0, why)
    }
}
