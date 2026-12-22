options gen2
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options persistent_heap   // each test frees its model/scheduler before the next loads
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_llm_adapter   // the scheduler under test
require dasllama/dasllama   // Model, gpu_device_sessions: the regions refusal's planes-trimmed shell
require strings
require daslib/strings_boost   // split: a reasoning span fed a word at a time
require _fake_llm
require math

// The continuous-batching scheduler's model-free tests: the stop scan,
// the idle chunk, the checkpoint stops' plan. The model cells of
// `_scheduler_cells.das` run on their models' blocks - the Metal n-gram
// capture cell on the Flash-Next trunk's (`test_gpu_resident_hc.das`).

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

[test(description = "`idle_chunk_default` on a GPU is the larger of the 2048-token floor and the driver's prompt window, and on the CPU is the default chunk whatever the window")]
def test_idle_chunk_follows_the_window(t : T?) {
    t |> run("the idle chunk on a GPU is the wider of the 2048 floor and the driver's prompt window; the CPU's is one window") @(t : T?) {
        t |> equal(idle_chunk_default(true, 4096l), 4096l, "the wide window picks the chunk: a 3k prompt sweeps the expert stacks once")
        t |> equal(idle_chunk_default(true, 2048l), GPU_IDLE_CHUNK_TOKENS, "the narrow window is the floor")
        t |> equal(idle_chunk_default(true, 512l), GPU_IDLE_CHUNK_TOKENS, "a window under the floor never lowers it")
        t |> equal(idle_chunk_default(false, 4096l), DEFAULT_CHUNK_TOKENS, "the CPU's idle chunk is one window whatever a device would say")
    }
}

[test(description = "`window_take` gives a stream its odd part first: a prompt that fits one window goes whole, one past it takes what is left over a whole number of windows and then whole windows to its end, and a prompt of whole windows takes a whole one; the chunk of a Metal-served model is its whole window, a discrete GPU's and the CPU's the short ones")]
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
    t |> run("the chunk beside a decoding stream by home") @(t : T?) {
        t |> equal(chunk_default(true, true), METAL_IDLE_CHUNK_TOKENS, "Metal: its whole window")
        t |> equal(chunk_default(true, false), GPU_CHUNK_TOKENS, "a discrete GPU: the wide window")
        t |> equal(GPU_CHUNK_TOKENS, 4096l, "which is 4096 rows")
        t |> equal(chunk_default(false), CPU_CHUNK_TOKENS, "the CPU: the short chunk")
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

[test(description = "A Metal-image scheduler's device fit: `device_fit_why` refuses streams whose weights, regions and recurrent states pass the working set, naming the bytes, and `device_pool_choice` keeps the host pool on, off, or - auto - where it fits beside them")]
def test_scheduler_device_fit(t : T?) {
    let mib = 1048576ul
    let fit = DeviceFit(working_set = 1000ul * mib, image = 400ul * mib, regions = 500ul * mib, states = 50ul * mib)
    t |> equal(device_fit_why(fit, 8l, 4096l, KVDtype.f16), "", "weights, regions and states under the working set: served")
    let over = DeviceFit(working_set = 1000ul * mib, slices = 12l, image = 400ul * mib, regions = 600ul * mib, states = 50ul * mib)
    let why = device_fit_why(over, 8l, 4096l, KVDtype.f16)
    t |> success(find(why, "8 stream(s) of 4096 rows of f16 K/V in 12 region(s)") == 0 && find(why, "600 MiB of regions") >= 0 && find(why, "1050 MiB, past the device's working set of 1000 MiB") >= 0,
        "past the working set: refused with the bytes named: {why}")
    t |> equal(device_fit_why(DeviceFit(image = 1ul << 40ul), 8l, 4096l, KVDtype.f16), "", "a device that names no working set refuses nothing")
    let wide = DeviceFit(working_set = 1000ul * mib, buffer_max = 520ul * mib, slices = 12l, image = 400ul * mib, regions = 500ul * mib, states = 50ul * mib)
    let past = device_fit_why(wide, 8l, 4096l, KVDtype.f16)
    t |> success(find(past, "550 MiB of regions and recurrent state, past the device's largest buffer of 520 MiB") >= 0,
        "under the working set but past the largest buffer, which holds the arena: refused by name: {past}")
    var room = fit
    room.buffer_max = 550ul * mib
    t |> equal(device_fit_why(room, 8l, 4096l, KVDtype.f16), "", "... the arena at the largest buffer: served (the control)")
    t |> success(device_pool_choice(DevicePoolMode.auto_fit, fit, 40ul * mib), "auto: a pool that fits beside them is kept")
    t |> success(!device_pool_choice(DevicePoolMode.auto_fit, fit, 60ul * mib), "auto: a pool past the working set is not kept")
    t |> success(device_pool_choice(DevicePoolMode.on, fit, 60ul * mib), "on: the pool is kept past the working set")
    t |> success(!device_pool_choice(DevicePoolMode.off, fit, 0ul), "off: no pool, however small")
    t |> success(device_pool_choice(DevicePoolMode.auto_fit, DeviceFit(image = 1ul << 40ul), 1ul << 40ul), "auto: a device that names no working set keeps the pool")
    let pin = get_device_pool_pin_()
    for (spelled, mode in ["0", "false", "off", "no", "OFF", "1", "on", "true", "yes", "auto", "AUTO"],
            [DevicePoolMode.off, DevicePoolMode.off, DevicePoolMode.off, DevicePoolMode.off, DevicePoolMode.off,
             DevicePoolMode.on, DevicePoolMode.on, DevicePoolMode.on, DevicePoolMode.on, DevicePoolMode.auto_fit, DevicePoolMode.auto_fit]) {
        set_device_pool_pin_(spelled)
        t |> equal(device_pool_mode(), mode, "DASLLAMA_DEVICE_POOL={spelled} reads as {mode}")
    }
    set_device_pool_pin_(pin)
}

[test(description = "A scheduler over a model that holds no weight plane on the host is refused at creation, by name, where its streams outnumber the armed driver's device regions - the text the server's slot refusal gives, with the library's remedy; one stream, or a model that holds its planes, is served")]
def test_scheduler_regions_refusal(t : T?) {
    var shell = Model()
    shell.arch = "llama"
    shell.planes_trimmed = true
    let regions = gpu_device_sessions()
    let why = scheduler_regions_why(shell, regions + 2l)
    t |> success(find(why, "its {regions + 2l} streams cannot each hold a device region ({regions} regions): load it with a region a stream") == 0
        && find(why, "set_device_kv") >= 0, "the refusal names the streams, the regions and the calls: {why}")
    t |> equal(scheduler_regions_why(shell, 1l), "", "one stream is served")
    t |> equal(streams_regions_why(4l, 1l, "serve fewer"), "its 4 streams cannot each hold a device region (1 regions): serve fewer", "the shared sentence, the caller's remedy last")
    t |> equal(streams_regions_why(2l, 2l, "serve fewer"), "", "a region a stream: no refusal")
    let refused = panic_text() $ {
        var sch <- create_scheduler(shell, regions + 2l)
        delete sch
    }
    t |> success(find(refused, "dasllama_scheduler: a llama model that holds no weight plane on the host - its ") >= 0, "create_scheduler refuses the shape at creation: {refused}")
    shell.planes_trimmed = false
    t |> equal(scheduler_regions_why(shell, regions + 2l), "", "a model that holds its planes is not this rule's")
    delete shell
}

[test(description = "`cache_drop` forgets a finished turn parked in a device region and the context `context_save` would write, not the host pages alone, and says what it let go of")]
def test_scheduler_cache_drop(t : T?) {
    var eng <- LlmEngine()
    eng.parked |> emplace(ParkedKv(claim = 0l, tokens <- [1l, 2l, 3l]))
    eng.last_toks <- [1l, 2l, 3l]
    let gone = cache_drop(eng)
    t |> equal(gone.parked, 1l)
    t |> equal(gone.context, 3l)
    t |> equal(length(eng.parked), 0, "no parked turn is left to match the next prompt")
    t |> equal(length(eng.last_toks), 0)
    delete eng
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

//! `n` tokens the fake says after `prompt`, `forced` standing in for its own from reply position `at`
def private lone(prompt : array<int64>; n : int64; at : int64 = 0l; forced : array<int64> = array<int64>()) : array<int64> {
    var fed := prompt
    var out : array<int64>
    out |> reserve(n)
    fed |> reserve(long_length(fed) + n)
    for (i in range64(n)) {
        let tok = i >= at && i < at + long_length(forced) ? forced[i - at] : fake_next(fed)
        out |> push(tok)
        fed |> push(tok)
    }
    return <- out
}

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
