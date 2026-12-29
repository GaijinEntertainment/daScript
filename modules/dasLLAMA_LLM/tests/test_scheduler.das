options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options persistent_heap   // each test frees its model/scheduler before the next loads
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama_llm/dasllama_scheduler
require dasllama/dasllama_chat_text   // ThinkBudgetMarks, media_position_id
require dasllama/dasllama_vision   // VisionImage
require strings
require daslib/strings_boost   // split: a reasoning span fed a word at a time
require daslib/fio   // sleep
require _book_llm
require _fake_llm
require daslib/random
require math

// ===== stop strings: the hold-back scan on its own, then the stream it ends =====

[test(description = "`stop_scan` releases bytes that cannot begin a stop string, holds a growing partial match across pieces, cuts at a completed match, and with two stop strings cuts at the earliest")]
def test_scheduler_stop_scan(t : T?) {
    t |> run("stop_scan releases what cannot begin a stop string, holds what can, cuts at the first match") @(t : T?) {
        let stops <- ["</think", "STOP"]
        var hold = ""
        var emit = ""
        t |> success(!stop_scan(hold, "hello <", stops, emit), "no match in the first piece")
        t |> equal("hello ", emit, "the bytes that cannot begin a stop string are released")
        t |> equal("<", hold, "... the one that can is held")
        t |> success(!stop_scan(hold, "/thi", stops, emit), "still no match")
        t |> equal("", emit, "a hold that is all partial match releases nothing")
        t |> equal("</thi", hold, "the partial match grows")
        t |> success(stop_scan(hold, "nk> and more", stops, emit), "the match completes across three pieces")
        t |> equal("", emit, "nothing stood before it")
        t |> equal("", hold, "the hold is spent")
        t |> success(!stop_scan(hold, "a<b", stops, emit), "a false start")
        t |> equal("a<b", emit, "released whole: no suffix begins a stop string")
        t |> success(!stop_scan(hold, "xS", stops, emit), "the second stop string's first byte")
        t |> equal("x", emit)
        t |> equal("S", hold)
        t |> success(stop_scan(hold, "TOPPED", stops, emit), "completed by the next piece")
        t |> equal("", emit)
        t |> success(stop_scan(hold, "say STOP now", stops, emit), "a match inside one piece")
        t |> equal("say ", emit, "the text before the match")
        let two <- ["TOP", "ST"]
        t |> success(stop_scan(hold, "xSTOP", two, emit), "two stop strings match")
        t |> equal("x", emit, "the earliest match cuts")
    }
}

[test(description = "`window_take` gives a stream its odd part first: a prompt that fits one window goes whole, one past it takes what is left over a whole number of windows and then whole windows to its end, and a prompt of whole windows takes a whole one; a finished turn closes as the scheduler asks, else by its stream's kind")]
def test_window_take_odd_part_first(t : T?) {
    t |> run("a prompt's windows: the odd part, then whole ones") @(t : T?) {
        t |> equal(window_take(4087l, 4096l), 4087l, "a prompt inside one window goes whole")
        t |> equal(window_take(4096l, 4096l), 4096l, "a prompt of exactly one window")
        t |> equal(window_take(4188l, 4096l), 92l, "one window and 92 rows: the 92 first")
        t |> equal(window_take(4188l - 92l, 4096l), 4096l, "... then the whole window")
        t |> equal(window_take(30405l, 4096l), 30405l - 7l * 4096l, "a long prompt's odd part first ({30405l - 7l * 4096l} rows)")
        t |> equal(window_take(8192l, 4096l), 4096l, "a prompt of whole windows takes a whole one")
        var left = 30405l
        var windows = 0
        var short = 0
        while (left > 0l) {
            let take = window_take(left, 4096l)
            short += take < 4096l ? 1 : 0
            t |> success(windows == 0 || take == 4096l, "window {windows} past the first is a whole one ({take})")
            left -= take
            windows++
        }
        t |> equal(windows, 8, "the prompt went in eight windows")
        t |> equal(short, 1, "one of them short, the first (the control: a short window at the end would be the eighth)")
        t |> equal(window_take(100l, 0l), 100l, "no quantum: what is left")
        t |> equal(window_take(0l, 4096l), 0l, "nothing left")
    }
    t |> run("a finished turn's close: the scheduler's ask where it names one, else by the stream's kind, never with the knob off") @(t : T?) {
        t |> success(turn_closes(TURN_CLOSE_BY_KIND, false, true), "unnamed, a paged stream closes its turn")
        t |> success(!turn_closes(TURN_CLOSE_BY_KIND, true, true), "unnamed, a device-home stream parks with no close")
        t |> success(turn_closes(1, true, true) && turn_closes(1, false, true), "named on, both kinds close")
        t |> success(!turn_closes(0, true, true) && !turn_closes(0, false, true), "named off, neither does")
        t |> success(!turn_closes(1, false, false) && !turn_closes(TURN_CLOSE_BY_KIND, false, false), "DASLLAMA_TURN_CLOSE=0 turns it off whatever is asked")
    }
}

[test(description = "`take_within_stops` leaves a window whole while it holds no more checkpoint stops strictly inside it than a region keeps rows, ends it at the stop past that count, takes the stops in any order, and counts neither a stop on the window's first row nor one on its end")]
def test_take_within_stops(t : T?) {
    t |> run("a window holding more stops than a region keeps rows ends at the stop past the rows") @(t : T?) {
        let stops = fixed_array(48l, 96l, 160l, 239l)
        t |> equal(take_within_stops(stops, 0l, 240l, 4l), 240l, "four rows hold the four stops: the window stands whole")
        t |> equal(take_within_stops(stops, 0l, 240l, 2l), 160l, "two rows: the window ends at the third stop")
        t |> equal(take_within_stops(stops, 0l, 240l, 1l), 96l, "one row: at the second")
        t |> equal(take_within_stops(stops, 160l, 80l, 2l), 80l, "from the third stop the one stop left rides its window whole")
        t |> equal(take_within_stops(stops, 48l, 112l, 1l), 112l, "a stop on the window's first row and one on its end are not inside it: 96 alone is")
        t |> equal(take_within_stops(fixed_array(160l, 48l, 0l, 96l), 0l, 240l, 2l), 160l, "the stops out of order, an unset one among them: still the third by row")
    }
}

def private stops_are(got : int64[4]; a, b, c, d : int64) : bool => got[0] == a && got[1] == b && got[2] == c && got[3] == d

[test(description = "`checkpoint_stops_plan` answers a device-home stream's stops ascending, takes the request's markers in the order given until a region's rows are spent, and drops a marker at or under the matched rows, at or past the prompt's end, or equal to one already taken")]
def test_checkpoint_stops_plan(t : T?) {
    t |> run("a region of one row keeps the messages' end, the stop the conversation's next turn attaches at") @(t : T?) {
        var req = PendingReq(system_head_at = 48l, system_at = 96l, stable_at = 160l, messages_end_at = 239l)
        let marks = device_checkpoint_marks(req)
        t |> success(stops_are(checkpoint_stops_plan(marks, 96l, 240l, 1l), 239l, 0l, 0l, 0l), "one row past the adopted opening: the messages' end, not the last message's start")
        t |> success(stops_are(checkpoint_stops_plan(marks, 0l, 240l, 2l), 96l, 239l, 0l, 0l), "two rows: the system opening and the messages' end")
        delete req
    }
    t |> run("a region of fewer rows than markers keeps the first markers in the order given, ascending") @(t : T?) {
        let marks = fixed_array(96l, 160l, 239l, 48l)   // a request's markers in the order given: the first rows' worth are kept
        let whole = checkpoint_stops_plan(marks, 0l, 240l, 4l)
        t |> success(stops_are(whole, 48l, 96l, 160l, 239l), "four rows: every marker a stop, ascending ({whole})")
        let two = checkpoint_stops_plan(marks, 0l, 240l, 2l)
        t |> success(stops_are(two, 96l, 160l, 0l, 0l), "two rows: the first two markers given, the lowest marker - the last given - not among them ({two})")
        let one = checkpoint_stops_plan(marks, 0l, 240l, 1l)
        t |> success(stops_are(one, 96l, 0l, 0l, 0l), "one row: the first marker alone ({one})")
        let past = checkpoint_stops_plan(marks, 96l, 240l, 4l)
        t |> success(stops_are(past, 160l, 239l, 0l, 0l), "a marker at or under the matched rows is no stop ({past})")
        let ended = checkpoint_stops_plan(marks, 0l, 239l, 4l)
        t |> success(stops_are(ended, 48l, 96l, 160l, 0l), "a marker at the prompt's end is no stop ({ended})")
        let twice = checkpoint_stops_plan(fixed_array(96l, 96l, 239l, 48l), 0l, 240l, 2l)
        t |> success(stops_are(twice, 96l, 239l, 0l, 0l), "a marker equal to one taken spends no row ({twice})")
    }
}

// ===== reasoning that loops: the paragraph reader, then the span read as it is written =====

def private paragraph_of(text : string) : ThinkParagraph {
    var read = ThinkParagraph()
    peek_data(text) $(bytes) {
        read = think_paragraph(bytes, 0, length(bytes))
    }
    return read
}

[test(description = "`think_paragraph` counts a paragraph's words, says whether it is one line and holds a letter, and keys it the same whatever its edge whitespace and ASCII case")]
def test_scheduler_think_paragraph(t : T?) {
    let plain = paragraph_of("Let me fix it.")
    t |> equal(plain.words, 4)
    t |> success(plain.one_line && plain.lettered, "one line holding a letter")
    t |> equal(paragraph_of("  LET ME FIX IT.\n").key, plain.key, "edge whitespace and case do not change the key")
    t |> success(paragraph_of("Let me fix it!").key != plain.key, "another paragraph has another key")
    t |> success(!paragraph_of("one\ntwo").one_line, "a line break inside is two lines")
    t |> success(!paragraph_of("--- 12 ---").lettered, "digits and punctuation are no letter")
    t |> success(paragraph_of("\xd0\xb4\xd0\xb0").lettered, "a byte past ASCII counts as a letter")
}

[test(description = "`think_repeat_feed` says a span loops at the blank line that ends its second repeated one-line paragraph, however the pieces split, and never for a long or a many-line paragraph")]
def test_scheduler_think_repeat_feed(t : T?) {
    let stem = "I need to fix the lexer, which drops the last token of every line it reads from the file."
    t |> run("the second repeat fires at its closing blank line, fed a word at a time") @(t : T?) {
        var inscope track : ThinkRepeatTrack
        var inscope pieces <- split("{stem}\n\nLet me fix it.\n\nI will do it now.\n\nLet me fix it.\n\n i will do it NOW.", " ")
        var fired = false
        for (piece in pieces) {
            fired ||= think_repeat_feed(track, "{piece} ")
        }
        t |> success(!fired, "one repeat, and a second not yet ended, is no loop")
        t |> success(!think_repeat_feed(track, "\n"), "half of the blank line")
        t |> success(think_repeat_feed(track, "\nLet me"), "the blank line ends the second repeat")
        t |> equal(track.repeats, 2)
    }
    t |> run("a paragraph past the byte limit that ends where a piece ends still ends at its blank line") @(t : T?) {
        var inscope track : ThinkRepeatTrack
        t |> success(!think_repeat_feed(track, "{repeat("word ", 1000)}\n"), "the long paragraph and the first half of its blank line")
        t |> success(!think_repeat_feed(track, "\nLet me fix it.\n\n"), "the blank line's second half, then a first sight")
        t |> success(!think_repeat_feed(track, "Let me fix it.\n\n"), "one repeat")
        t |> success(think_repeat_feed(track, "Let me fix it.\n\n"), "the second repeat")
    }
    t |> run("a paragraph past the word limit and a paragraph of several lines never count") @(t : T?) {
        var inscope track : ThinkRepeatTrack
        let wordy = "{stem} It also drops the first token of every other line, and the tests cover neither of the two cases."
        var fired = false
        for (_ in range(4)) {
            fired ||= think_repeat_feed(track, "{wordy}\n\none\ntwo\n\n")
        }
        t |> success(!fired, "nothing the rule counts repeated")
        t |> equal(track.repeats, 0)
    }
}

let FORCE_AT = 4l       // the server swaps its own token in here, as the reasoning budget does
let FORCED = 7777l
let SHARED = 5l         // every prompt opens with the same five tokens

struct Seen {
    shared_calls : int64
    widest : int64
    cached : table<int64; int64>
}

// prefill first: every waiting prompt goes in, several streams a call, then one decode batch over all of them
def run(var m : LlmModel?; prompts : array<array<int64>>; n_gen : int64; var seen : Seen) : array<array<int64>> {
    var got : array<array<int64>>
    got |> resize(length(prompts))
    var waiting <- [for (i in range64(long_length(prompts))); i]
    var filling, live : array<int64>
    var have : table<int64; int64>
    let window = m->info().prefill_rows
    live |> reserve(length(prompts))
    while (!empty(waiting) || !empty(live)) {
        while (!empty(waiting)) {
            var ask = StreamAsk(id = waiting[0], prompt := prompts[waiting[0]])
            let began = m->begin(ask)
            break if (began.state != BeginState.ok)
            have[waiting[0]] = began.cached
            seen.cached[waiting[0]] = began.cached
            filling |> push(waiting[0])
            waiting |> erase(0)
        }
        while (!empty(filling)) {
            var inscope asks : array<PrefillAsk>
            var room = window
            while (room > 0l && !empty(filling)) {
                let id = filling[0]
                let lo = have[id]
                let left = long_length(prompts[id]) - lo
                let take = min(room, left)
                var ask = PrefillAsk(id = id, rows = take)
                if (SHARED > lo && SHARED <= lo + take) {
                    ask.keep_at |> push(KeepAt(at = SHARED, opening = true))
                }
                asks |> emplace(ask)
                have[id] = lo + take
                room -= take
                if (take == left) {
                    filling |> erase(0)
                    live |> push(id)
                }
            }
            seen.shared_calls += length(asks) > 1 ? 1l : 0l
            m->prefill(asks)
        }
        seen.widest = max(seen.widest, long_length(live))
        var inscope asks : array<DecodeAsk>
        asks |> reserve(length(live))
        for (id in live) {
            let n = long_length(got[id])
            let feed = n > 0l ? got[id][n - 1l] : -1l
            asks |> push(DecodeAsk(id = id, feed = feed, max_tokens = n <= FORCE_AT ? FORCE_AT - n + 1l : n_gen - n))
        }
        var inscope ans : array<DecodeAnswer>
        m->decode(asks, ans)
        for (a in ans) {
            for (tok in a.toks) {
                let n = long_length(got[a.id])
                if (n < n_gen) {
                    got[a.id] |> push(n == FORCE_AT ? FORCED : tok)
                }
            }
            if (long_length(got[a.id]) >= n_gen) {   // the last token is not fed: the close carries it
                var inscope how <- StreamEnd(keep = true, feed <- [got[a.id][n_gen - 1l]])
                m->end(a.id, how)
                live |> erase(find_index(live, a.id))
            }
        }
    }
    return <- got
}

def truth(prompt : array<int64>; n_gen : int64) : array<int64> {
    var fed := prompt
    var out : array<int64>
    out |> reserve(n_gen)
    fed |> reserve(long_length(fed) + n_gen)
    for (i in range64(n_gen)) {
        let t = i == FORCE_AT ? FORCED : fake_next(fed)
        out |> push(t)
        fed |> push(t)
    }
    return <- out
}

def make_prompts : array<array<int64>> {
    var prompts : array<array<int64>>
    prompts |> reserve(6)
    for (i in range(6)) {
        prompts |> emplace <| [for (k in range(7 + i * 7)); int64(k < int(SHARED) ? k : k * 31 + i)]
    }
    return <- prompts
}

[test(description = "Batched, chunked, speculative, forced and cached runs all give each stream its own lone answer")]
def test_calls(t : T?) {
    var prompts <- make_prompts()
    for (recurrent in [false, true]) {
        for (depth in range64(1l, 5l)) {
            var m = new FakeModel(depth = depth, recurrent = recurrent)
            var seen = Seen()
            for (_round in range(2)) {   // the second round starts from cached openings
                var inscope got <- run(m, prompts, 10l, seen)
                for (g, p in got, prompts) {
                    var inscope want <- truth(p, 10l)
                    t |> equal(length(g), 10)
                    for (a, b in g, want) {
                        t |> equal(a, b)
                    }
                }
            }
            t |> success(seen.shared_calls > 0l, "some prefill calls carried several streams")
            t |> equal(seen.widest, 4l, "decode ran a full batch")
            // a recurrent model resumes at the checkpoint the server asked for, a plain one anywhere
            t |> equal(seen.cached[5l], recurrent ? SHARED : long_length(prompts[5]) - 1l)
            var inscope next := prompts[5]
            next |> push_from(truth(prompts[5], 10l))
            next |> push(1l)
            t |> equal(m->cached_len(next), long_length(next) - 1l, "the next turn starts at the finished turn's end")
            unsafe {
                delete m
            }
        }
    }
}

[test(description = "A prompt past the context is refused with a reason, and nothing starts")]
def test_refused(t : T?) {
    var m = new FakeModel()
    var ask = StreamAsk(id = 1l, prompt <- [for (i in range(5000)); int64(i)])
    let began = m->begin(ask)
    t |> equal(began.state, BeginState.refused)
    t |> success(!empty(began.why))
    t |> equal(length(m.streams), 0)
    unsafe {
        delete m
    }
}

// ===== the scheduler over the fake model =====

struct Reply {
    toks : array<int64>
    text : string
    finish : string
    why : string
    cached : int64
    ttft_us : int64
    encode_us : int64
}

//! ticks until nothing is left, `on_tick` between them; each stream's reply by its id
def private drain(var sch : Scheduler; on_tick : block<(var sch : Scheduler; var events : array<SchedEvent>; tick : int) : void>) : table<int64; Reply> {
    var got : table<int64; Reply>
    var inscope events : array<SchedEvent>
    var tick = 0
    var busy = true
    while (busy) {
        busy = scheduler_step(sch, events)
        invoke(on_tick, sch, events, tick)
        for (ev in events) {
            var r & = unsafe(got[ev.stream])
            if (ev.kind == SchedEventKind.finished) {
                r.finish = ev.finish
                r.why = ev.text
                r.cached = ev.n_cached
                r.ttft_us = ev.ttft_us
                r.encode_us = ev.encode_us
            } else {
                r.toks |> push(ev.token)
                r.text += ev.text
            }
        }
        events |> clear()
        tick++
        if (tick > 5000) {
            panic("the scheduler is still busy after {tick} ticks")
        }
    }
    return <- got
}

def private drain(var sch : Scheduler) : table<int64; Reply>
    => <- drain(sch, $ [unused_argument(live, events, tick)] (var live : Scheduler; var events : array<SchedEvent>; tick : int) {
        pass
    })

def private same(a, b : array<int64>) : bool {
    return false if (length(a) != length(b))
    for (x, y in a, b) {
        return false if (x != y)
    }
    return true
}

def private fake_scheduler(recurrent : bool; depth : int64; seats : int64 = 4l; decode_steps : int64 = 0l) : Scheduler
    => <- create_scheduler(new FakeModel(depth = depth, recurrent = recurrent, seats = seats), 32l, [prefill_decode_steps = decode_steps])

[test(description = "Over a model that hashes every token it is fed, each of ten streams gets the reply it gets alone - prefill first or shared with decoding, drafted or not, resumed anywhere or at a checkpoint, seats short of the streams asked")]
def test_scheduler_fake_lone_answers(t : T?) {
    var inscope prompts : array<array<int64>>
    prompts |> reserve(10)
    for (i in range(10)) {
        prompts |> emplace <| [for (k in range(7 + i * 9)); int64(k < int(SHARED) ? k : k * 31 + i)]
    }
    for (recurrent in [false, true]) {
        for (depth in [1l, 4l]) {
            for (steps in [0l, 2l]) {
                for (seats in [2l, 4l]) {
                    let tag = "recurrent {recurrent}, depth {depth}, {steps} decode steps between, {seats} seats"
                    var sch <- fake_scheduler(recurrent, depth, seats, steps)
                    for (round in range(2)) {
                        for (p, i in prompts, count()) {
                            var req = PendingReq(id = int64(i), prompt := p, max_new = int64(1 + i * 2), system_at = SHARED, close_toks <- [1l])
                            t |> success(submit(sch, req), "{tag}: queued")
                        }
                        var inscope got <- drain(sch)
                        for (p, i in prompts, count()) {
                            var inscope want <- lone(p, int64(1 + i * 2))
                            got |> get(int64(i)) $(r) {
                                t |> success(same(r.toks, want), "{tag}, round {round}: stream {i} says {r.toks}, alone {want}")
                                t |> equal(r.finish, "length")
                                t |> success(round == 0 || r.cached == (recurrent ? SHARED : long_length(p) - 1l), "{tag}: stream {i} resumed at {r.cached}")
                            }
                        }
                    }
                    t |> equal(sch.n_finished, 20l)
                    t |> equal(sch.peak_active, seats, "{tag}: every seat was used")
                    t |> success(depth == 1l || sch.gen_tokens > sch.sum_batch, "{tag}: a drafted step gave several tokens")
                    delete sch
                }
            }
        }
    }
}

[test(description = "A next turn over the fake resumes where the last one ended: after its close where the reply ran to its length, and after the stop where a drafted stop token was fed already")]
def test_scheduler_fake_next_turn(t : T?) {
    for (recurrent in [false, true]) {
        for (depth in [1l, 4l]) {
            for (stop_at in [-1l, 6l, 8l]) {   // of a drafted reply the seventh token is fed when it is said, the ninth is not
                var sch <- fake_scheduler(recurrent, depth)
                let stopped = stop_at >= 0l
                let n_said = stopped ? stop_at + 1l : 9l
                var inscope prompt <- [for (k in range(20)); int64(k)]
                var inscope says <- lone(prompt, n_said)
                var first = PendingReq(id = 1l, prompt := prompt, max_new = stopped ? 40l : 9l, close_toks <- [stopped ? says[stop_at] : 2000l, 2001l])
                if (stopped) {
                    first.stop_ids <- [says[stop_at]]
                }
                submit(sch, first)
                var inscope one <- drain(sch)
                one |> get(1l) $(r) {
                    t |> equal(r.finish, stopped ? "stop" : "length")
                    t |> equal(length(r.toks), stopped ? int(stop_at) : 9, "a stop token is not said")
                }
                var inscope whole := prompt
                whole |> push_from(says)
                if (!stopped) {
                    whole |> push(2000l)
                }
                whole |> push(2001l)
                let ended = long_length(whole)
                whole |> push(3000l)
                var inscope want <- lone(whole, 5l)
                var next = PendingReq(id = 2l, prompt := whole, max_new = 5l)
                t |> equal(sch.mtp_stop_rows, stop_at == 6l && depth > 1l ? 1l : 0l, "the seventh token was a draft its round fed")
                submit(sch, next)
                var inscope two <- drain(sch)
                two |> get(2l) $(r) {
                    t |> success(same(r.toks, want), "recurrent {recurrent}, depth {depth}, stop at {stop_at}: the next turn's reply is its lone one")
                    t |> equal(r.cached, ended, "recurrent {recurrent}, depth {depth}, stop at {stop_at}: every token of the finished turn stood")
                }
                delete sch
            }
        }
    }
}

[test(description = "A reasoning budget spent over the fake forces the span's close at the budget's token, drafted or not, and the reply goes on from the forced tokens")]
def test_scheduler_fake_think_budget(t : T?) {
    for (depth in [1l, 4l]) {
        for (budget in [3l, 4l]) {
            var sch <- fake_scheduler(false, depth)
            var inscope prompt <- [for (k in range(12)); int64(k)]
            var inscope close <- [7001l, 7002l]
            var req = PendingReq(id = 1l, prompt := prompt, max_new = 12l, think_budget = budget,
                                 think_marks = ThinkBudgetMarks(open <- [7000l], close <- [7001l, 7002l], close_tok = 7002l, opened = true))
            submit(sch, req)
            var inscope got <- drain(sch)
            var inscope want <- lone(prompt, 12l, budget, close)
            got |> get(1l) $(r) {
                t |> success(same(r.toks, want), "depth {depth}, budget {budget}: {r.toks} for {want}")
            }
            delete sch
        }
    }
}

[test(description = "Streams the fake turns away end with their reason and are never ended on it: no room with nothing running, media the cache does not hold; one evicted while it runs or waits leaves the others' replies alone")]
def test_scheduler_fake_turned_away(t : T?) {
    t |> run("a model with no room, and nothing running to make some") @(t : T?) {
        var sch <- fake_scheduler(false, 1l, 0l)
        var req = PendingReq(id = 1l, prompt <- [1l, 2l, 3l])
        submit(sch, req)
        var inscope got <- drain(sch)
        got |> get(1l) $(r) {
            t |> equal(r.finish, "unserved")
            t |> success(!empty(r.why), "with a reason: {r.why}")
        }
        delete sch
    }
    t |> run("a media span goes in whole; one with no rows is asked for again") @(t : T?) {
        var sch <- fake_scheduler(false, 1l)
        var prompt <- [for (k in range(60)); int64(k)]
        for (r in range64(20l)) {
            prompt[10l + r] = media_position_id(77ul, r)
        }
        for (id, rows in [1l, 2l, 3l], [0, 160, 0]) {
            var req = PendingReq(id = id, prompt := prompt, max_new = 4l)
            req.spans |> emplace(MediaSpan(at = 10l, n = 20l, rows <- [for (x in range(rows)); float(x)]))
            submit(sch, req)
            var inscope got <- drain(sch)
            var inscope want <- lone(prompt, 4l)
            got |> get(id) $(r) {
                t |> equal(r.finish, id == 1l ? "media_lost" : "length", "request {id}")
                t |> success(id == 1l || same(r.toks, want), "request {id} says its lone reply")
            }
        }
        delete sch
        delete prompt
    }
    t |> run("evicted running, evicted waiting") @(t : T?) {
        var sch <- fake_scheduler(false, 1l, 2l)
        for (id in range64(1l, 5l)) {
            var req = PendingReq(id = id, prompt <- [for (k in range64(9l)); k * id], max_new = 8l)
            submit(sch, req)
        }
        var inscope got <- drain(sch) $(var live : Scheduler; var events : array<SchedEvent>; tick : int) {
            if (tick == 3) {
                t |> success(evict(live, 1l, events) && evict(live, 4l, events), "both are known")
            }
        }
        for (id in range64(1l, 5l)) {
            var inscope prompt <- [for (k in range64(9l)); k * id]
            var inscope want <- lone(prompt, 8l)
            got |> get(id) $(r) {
                t |> equal(r.finish, id == 1l || id == 4l ? "evicted" : "length", "stream {id}")
                t |> success(id == 1l || id == 4l || same(r.toks, want), "stream {id} says its lone reply")
            }
        }
        t |> equal(sch.n_evicted, 2l)
        delete sch
    }
}

[test(description = "A picture goes to the model as it is, on the grid the model lays it on; one with no pixels that the cache does not hold ends media_lost, and one on another grid, of another length, on top of another or with pixels short or over is a caller's mistake")]
def test_scheduler_fake_picture(t : T?) {
    var sch <- create_scheduler(new FakeModel(sees = true), 32l)
    var prompt <- [for (k in range(40)); int64(k)]
    for (r in range64(6l)) {
        prompt[10l + r] = media_position_id(78ul, r)
    }
    for (id, pixels, grid, n, twice in [1l, 2l, 3l, 4l, 5l, 6l, 7l], [0, 1800, 1800, 1800, 1800, 1797, 1803],
            [int2(3, 2), int2(3, 2), int2(2, 3), int2(3, 2), int2(3, 2), int2(3, 2), int2(3, 2)], [6l, 6l, 6l, 5l, 6l, 6l, 6l], [false, false, false, false, true, false, false]) {
        var req = PendingReq(id = id, prompt := prompt, max_new = 4l)
        var picture = VisionImage(width = pixels > 0 ? 30 : 0, height = pixels > 0 ? 20 : 0)
        picture.rgb <- [for (_ in range(pixels)); 0u8]
        if (twice) {
            var under := picture
            req.spans |> emplace(MediaSpan(at = 10l, n = n, non_causal = true, grid = grid, picture <- under))
        }
        req.spans |> emplace(MediaSpan(at = 10l, n = n, non_causal = true, grid = grid, picture <- picture))
        var refused = false
        try {
            submit(sch, req)
        } recover {
            refused = true
        }
        t |> equal(refused, id >= 3l, "request {id}")
        continue if (refused)
        var inscope got <- drain(sch)
        var inscope want <- lone(prompt, 4l)
        got |> get(id) $(r) {
            t |> equal(r.finish, id == 1l ? "media_lost" : "length", "request {id}")
            t |> success(id == 1l || same(r.toks, want), "request {id} says its lone reply")
        }
    }
    delete sch
    delete prompt
}

[test(description = "A long picture is read a chunk at a time where the model cuts media spans, and a stream that decodes has a token between two of them; where it does not, the span's one call holds the stream up")]
def test_scheduler_fake_cut_picture(t : T?) {
    let SPAN = 90l
    for (cuts in [true, false]) {
        var model = new FakeModel(cuts = cuts)
        var sch <- create_scheduler(model, 32l, [prefill_decode_steps = 1l])
        submit(sch, PendingReq(id = 1l, prompt <- [for (k in range64(9l)); k], max_new = 40l))
        var prompt <- [for (k in range64(SPAN + 20l)); k >= 10l && k < SPAN + 10l ? media_position_id(79ul, k - 10l) : k]
        var req = PendingReq(id = 2l, prompt := prompt, max_new = 4l)
        req.spans |> emplace(MediaSpan(at = 10l, n = SPAN, rows <- [for (x in range64(SPAN * 8l)); float(x)]))
        submit(sch, req)
        var between = 0         // the other stream's tokens ahead of this one's first
        var started = false
        var inscope got <- drain(sch) $(var _live : Scheduler; var events : array<SchedEvent>; tick : int) {
            for (e in events) {
                started ||= e.stream == 2l
                between += !started && e.stream == 1l && tick > 0 ? 1 : 0
            }
        }
        t |> equal(model.widest, cuts ? 16l : SPAN + 16l, "the most rows of a call")
        t |> success(cuts ? between >= 6 : between <= 3, "{cuts ? "cut" : "whole"}: {between} tokens of the other stream while the picture is read")
        var inscope want <- lone(prompt, 4l)
        got |> get(2l) $(r) {
            t |> success(same(r.toks, want), "its lone reply")
        }
        delete sch
        delete prompt
    }
}

[test(description = "A request's end says what its media took to be made into rows, the caller's part and the model's together; one with no media asks the model nothing")]
def test_scheduler_fake_encode_time(t : T?) {
    var sch <- create_scheduler(new FakeModel(sees = true), 32l)
    var prompt <- [for (k in range(40)); int64(k)]
    for (id, pictured in [1l, 2l], [true, false]) {
        for (r in range64(6l)) {
            prompt[10l + r] = pictured ? media_position_id(78ul, r) : r
        }
        var req = PendingReq(id = id, prompt := prompt, max_new = 4l, encode_us = 500l)
        if (pictured) {
            var picture = VisionImage(width = 30, height = 20)
            picture.rgb <- [for (_ in range(1800)); 0u8]
            req.spans |> emplace(MediaSpan(at = 10l, n = 6l, non_causal = true, grid = int2(3, 2), picture <- picture))
        }
        submit(sch, req)
        var inscope got <- drain(sch)
        got |> get(id) $(r) {
            t |> equal(r.encode_us, pictured ? 500l + FAKE_ENCODE_US : 500l, "request {id}")
        }
    }
    delete sch
    delete prompt
}

[test(description = "a span's picture is refused, with the reason, on a grid that is not the model's for its size or has no rows, in another length than the grid's, and with pixels short or over; one with no pixels goes by its own grid")]
def test_refuse_picture(t : T?) {
    for (pixels, grid, n, want in [1800, 1800, 1800, 1797, 1803, 0, 0, 0, 0], [int2(3, 2), int2(64, 64), int2(3, 2), int2(3, 2), int2(3, 2), int2(64, 64), int2(0, 0), int2(-3, -2), int2(3, 2)],
            [6l, 4096l, 7l, 6l, 6l, 4096l, 0l, 6l, 5l], ["", "takes it on 3,2", "a 7-row picture", "of 1797 bytes", "of 1803 bytes", "", "a 0-row picture", "a 6-row picture", "a 5-row picture"]) {
        var span = MediaSpan(n = n, grid = grid, non_causal = true, picture <- VisionImage(width = 30, height = 20))
        span.picture.rgb <- [for (_ in range(pixels)); 0u8]
        let why = refuse_picture(span, int2(3, 2))
        t |> success(empty(want) ? empty(why) : find(why, want) >= 0, "{n} rows on {grid}, {pixels} bytes: '{why}'")
    }
}

[test(description = "A model that says a whole prompt is in place, leaving no window to sample from, loses that request alone: it ends with the reason, the model is told, and a sound model's request is served")]
def test_scheduler_fake_whole_prompt_cached(t : T?) {
    for (broken in [true, false]) {
        var fake = new FakeModel(holds_all = broken)
        var sch <- create_scheduler(fake, 32l)
        for (id in range64(1l, 4l)) {
            var req = PendingReq(id = id, prompt <- [id, 2l, 3l], max_new = 4l)
            submit(sch, req)
        }
        var inscope got <- drain(sch)
        for (id in range64(1l, 4l)) {
            got |> get(id) $(r) {
                t |> equal(r.finish, broken ? "unserved" : "length", "request {id}")
                t |> equal(find(r.why, "holds 3 of a 3-token prompt") >= 0, broken, "the reason names it: {r.why}")
            }
        }
        t |> equal(length(fake.streams), 0, "the model was told each stream ended")
        delete sch
    }
}

[test(description = "The time to a first token counts what the model spends on taking the request in, a cache attach among it")]
def test_scheduler_fake_ttft_counts_begin(t : T?) {
    var sch <- create_scheduler(new FakeModel(begin_ms = 40u), 32l)
    var req = PendingReq(id = 1l, prompt <- [1l, 2l, 3l], max_new = 2l)
    submit(sch, req)
    var inscope got <- drain(sch)
    got |> get(1l) $(r) {
        t |> success(r.ttft_us >= 40000l, "{r.ttft_us} us, 40 ms of them in `begin`")
    }
    delete sch
}

[test(description = "A served request leaves nothing on the heap: what stands after 200 more of them is what stood after the first 100")]
def test_scheduler_fake_keeps_no_heap(t : T?) {
    var sch <- fake_scheduler(false, 1l)
    var stood : uint64
    for (n in [100l, 200l]) {
        stood = heap_bytes_allocated()   // read before the second round: the first one grew what the scheduler reuses
        for (_ in range64(n)) {
            var req = PendingReq(id = 1l, prompt <- [1l, 2l, 3l], max_new = 3l, no_cache = true)
            submit(sch, req)
            var inscope got <- drain(sch)
        }
    }
    t |> equal(heap_bytes_allocated(), stood)
    delete sch
}

[test(description = "A request an hour old reports an hour to its first token: microseconds in 32 bits wrap past 35 minutes")]
def test_scheduler_fake_long_wait(t : T?) {
    let t0 = ref_time_ticks()
    sleep(20u)
    let ticks_ns = double(ref_time_ticks() - t0) / double(get_time_nsec(t0))
    var sch <- fake_scheduler(false, 1l)
    var req = PendingReq(id = 1l, prompt <- [1l, 2l, 3l], max_new = 2l)
    submit(sch, req)
    var inscope got <- drain(sch) $(var live : Scheduler; var _events : array<SchedEvent>; tick : int) {
        if (tick == 0) {
            t |> equal(length(live.streams), 1, "admitted, its first token still to come")
            live.streams[0].t_admit -= int64(ticks_ns * 3.6e12lf)
        }
    }
    got |> get(1l) $(r) {
        t |> success(r.ttft_us > 3_500_000_000l && r.ttft_us < 3_700_000_000l, "{r.ttft_us} us, 3.6 billion expected")
    }
    delete sch
}

// ===== the scheduler over the slot book, set up the way a served family sets it up =====

def private book_model(any_row : bool; streams, extra : int64) : BookModel? {
    let own = any_row ? 0l : 3l
    return new BookModel(MemPlan(ctx = 1500l, streams = streams, checkpoints = own, extra_tokens = extra, extra_checkpoints = extra > 0l ? own * 2l : 0l), any_row, 64l)
}

[test(description = "Of requests on one system prompt sent together, one reads it and the others start behind it, from the rows there are or from the checkpoint it leaves")]
def test_scheduler_book_shared_opening(t : T?) {
    for (any_row in [true, false]) {
        var m = book_model(any_row, 3l, 0l)
        var sch <- create_scheduler(m, 64l)
        for (id in range64(1l, 4l)) {
            var req = PendingReq(id = id, max_new = 4l, system_at = 300l, messages_end_at = 340l)
            req.prompt <- [for (i in range64(350l)); i < 300l ? 1000l + i : id * 10000l + i]
            submit(sch, req)
        }
        var inscope got <- drain(sch)
        var inscope behind <- [for (id in range64(1l, 4l)); got?[id]?.cached ?? -1l]
        if (any_row) {      // no wait is worth the last 256 rows of the opening
            t |> success(behind[0] == 0l && behind[1] >= 300l - 256l && behind[2] >= 300l - 256l, "any row: started behind {behind}")
        } else {
            t |> equal(behind, [0l, 300l, 300l], "from the checkpoint")
        }
        t |> equal(m.broken, "")
        delete sch
    }
}

struct private Talk {
    prompt : array<int64>
    said : array<int64>
    budget : int64
    of : int                //! where its conversation is kept, past the last = a new one
    system_at : int64       //! where the request says its system prompt ends; of a later turn, any of the three lengths
}

//! a turn of a made-up conversation: a new one on one of three system prompts, one more turn, or the last prompt again
def private next_turn(var seed : int4&; talks : array<array<int64>>; id : int64) : Talk {
    let of = random_int(seed) % 7
    var talk = Talk(of = of, budget = 1l + int64(random_int(seed) % 30))
    let system = 100l + int64(random_int(seed) % 3) * 180l
    talk.system_at = system
    var more = 1l + int64(random_int(seed) % 160)
    if (of < length(talks) && random_int(seed) % 5 != 0) {
        talk.prompt := talks[of]
        more = random_int(seed) % 5 == 0 ? 0l : 1l + more % 60l
    } else {
        talk.prompt <- [for (i in range64(system)); system * 1000l + i]
    }
    talk.prompt |> push_from([for (i in range64(more)); 1000000l + id * 200l + i])
    if (long_length(talk.prompt) >= 1500l) {
        talk.prompt |> resize(1300l)
    }
    return <- talk
}

[test(description = "Conversations that come, go on, repeat themselves and are cancelled at any tick get the reply each would get alone, with and without an extra cache")]
def test_scheduler_book_any_order(t : T?) {
    for (any_row, extra in [true, true, false, false], [0l, 4096l, 0l, 4096l]) {
        let say = "any row {any_row}, extra cache {extra}"
        var m = book_model(any_row, 3l, extra)
        var sch <- create_scheduler(m, 64l)
        var seed = random_seed(77)
        var inscope talks : array<array<int64>>
        var inscope asked : table<int64; Talk>
        var id, cancelled = 0l
        var inscope wrong : array<int64>
        for (_ in range(300)) {
            let burst = 1l + int64(random_int(seed) % 5)
            for (_i in range64(burst)) {
                id++
                var talk <- next_turn(seed, talks, id)
                var req = PendingReq(id = id, max_new = talk.budget, system_at = talk.system_at, messages_end_at = max(long_length(talk.prompt) - 5l, 1l), no_cache = random_int(seed) % 11 == 0)
                req.prompt := talk.prompt
                asked[id] <- talk
                submit(sch, req)
            }
            var inscope events : array<SchedEvent>
            var ticks = 0
            var busy = true
            while (busy && ticks < 5000) {
                busy = scheduler_step(sch, events)
                if (random_int(seed) % 12 == 0 && evict(sch, id - int64(random_int(seed)) % burst, events)) {
                    cancelled++
                    busy = true
                }
                ticks++
            }
            t |> success(!busy, "{say}: a burst comes to its end")
            for (e in events) {
                asked |> get(e.stream) $(var talk) {
                    if (e.kind == SchedEventKind.piece) {
                        talk.said |> push(e.token)
                    } else {
                        let whole = e.finish == "evicted" ? e.n_gen : min(talk.budget, 1500l - long_length(talk.prompt) + 1l)
                        var inscope alone <- said_alone(talk.prompt, long_length(talk.said))
                        if (e.finish == "unserved" || e.n_gen != whole || !same(talk.said, alone)) {
                            wrong |> push(e.stream)
                        }
                        talk.prompt |> push_from(talk.said)
                        if (talk.of < length(talks)) {
                            talks[talk.of] := talk.prompt
                        } else {
                            talks |> push_clone(talk.prompt)
                        }
                    }
                }
            }
        }
        t |> success(empty(wrong), "{say}: of {id} requests these got a wrong reply: {wrong}")
        t |> equal(m.broken, "", say)
        t |> success(cancelled > 10l && sch.cached_tokens > sch.prefill_tokens / 2l, "{say}: {cancelled} cancelled, {sch.cached_tokens} tokens cached, {sch.prefill_tokens} read")
        t |> success((m.from_extra > 0l) == (extra > 0l), "{say}: {m.from_extra} streams started from the extra cache")
        delete sch
    }
}
