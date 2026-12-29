options gen2
options stack = 1048576
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama
require dasllama/dasllama_cpu_weight_image   // cpu_image_kind
require dasllama/dasllama_prefix   // ContextFile
require dasllama/dasllama_sampler   // sel_served
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_slots   // held
require _made_tower
require qwen35/qwen35
require qwen35/qwen35_file
require qwen35/qwen35_cpu
require ?cuda dasllama/dasllama_cuda_common
require ?cuda qwen35/qwen35_cuda
require qwen35/qwen35_card   // prompt_rope
require dasllama/dasllama_gpu_kernels_discrete
require ?vulkan dasllama/dasllama_vulkan_common
require ?vulkan qwen35/qwen35_vulkan
require ?vulkan vulkan
require daslib/fio
require strings
require daslib/strings_boost   // join
require daslib/jobque_boost
require math

// Qwen3.5 0.8B driven the way the scheduler drives it, on each of its homes this box has. Runs when this family's folder changes; a
// box without the files skips it.

let private MODELS = empty(get_env_variable("DASLLAMA_MODELS_DIR")) ? "/Users/borisbatkin/Work/llama.cpp/models" : get_env_variable("DASLLAMA_MODELS_DIR")
let private FILES = ["Qwen3.5-0.8B-Q8_0.gguf", "Qwen3.5-0.8B-Q4_K_M.gguf"]
// each goes on in one way alone, both files sure of every token of it: no kernel's rounding changes what is said
let private PROMPTS = ["1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12,", "a b c d e f g a b c d e f g a b c d e f g a b c",
    "Monday, Tuesday, Wednesday, Thursday, Friday, Saturday, Sunday, Monday, Tuesday, Wednesday,", "one two three one two three one two three one two",
    "10 20 30 40 50 60 70 80 90 100 110 120", "100, 99, 98, 97, 96, 95, 94, 93,", "List of prime numbers: 2, 3, 5,", "A1 B2 C3 D4 E5 F6 G7 H8"]
// what goes on from this shows a lost opening, which the prompts above do not: they go on from their own last words
let private TALE = "Mira kept seven goats on a hill above the harbour, and each goat wore a bell of a different metal. The smith Oren had cast them in the winter the lake froze, trading them for cheese and for one old map. On the map a road ran out past the last pier and simply stopped, with a small red cross where the sea began. Nobody in the village would say what the cross meant, though the ferryman Tobias turned pale when he saw it. "
let private ENDINGS = ["One evening Mira", "The smith Oren told her that", "Tobias finally said: \""]

def private greedy(var m : LlmModel?; prompts : array<array<int64>>; steps, window : int64) : array<array<int64>> =>
    <- replies(m, prompts, steps, window, [SamplingParams()])

//! what the server has the shared engine do between two models of its own: all it has on the card goes
def private drop_shared_model(home : string) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (home == "vulkan") {
            vk_drop_model_state()
        }
    }
    moe_gpu_drop_model()
}

//! each prompt's reply, stream `i` sampled by `how[i % length(how)]`; ahead of step `drop_at` the shared engine drops its model
def private replies(var m : LlmModel?; prompts : array<array<int64>>; steps, window : int64; how : array<SamplingParams>; drop_at : int64 = -1l) : array<array<int64>> {
    var out : array<array<int64>>
    out |> resize(length(prompts))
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
    var inscope asks <- [for (id in range64(long_length(prompts))); DecodeAsk(id = id)]
    var inscope answers : array<DecodeAnswer>
    for (step in range64(steps)) {
        if (step == drop_at) {
            drop_shared_model(m->info().home)
        }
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

let private EIGHT = LlmSettings(ctx = 4096l, streams = 8l)

//! the homes of this build this box can serve: the CPU, and each that has a card here
def private homes_here : array<string> {
    var all : array<string>
    all |> push("cpu")
    static_if (typeinfo builtin_module_exists(das_metal)) {
        all |> push("metal")
    }
    static_if (typeinfo builtin_module_exists(cuda)) {
        if (cud_init()) {
            all |> push("cuda")
        }
    }
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (vk_moe_init()) {
            all |> push("vulkan")
        }
    }
    return <- all
}

def private with_qwen35(t : T?; asked : LlmSettings; blk : block<(var m : LlmModel?) : void>) {
    with_qwen35(t, asked, homes_here(), blk)
}

def private with_qwen35(t : T?; asked : LlmSettings; homes : array<string>; blk : block<(var m : LlmModel?) : void>) {
    with_qwen35(t, asked, homes, [for (f in FILES); f], blk)
}

def private with_qwen35(t : T?; asked : LlmSettings; homes, files : array<string>; blk : block<(var m : LlmModel?) : void>) {
    var family = find_llm_family("qwen35")
    let paths <- [for (f in files); path_join(MODELS, f); where stat(path_join(MODELS, f)).is_valid]
    if (length(paths) < length(files)) {
        t |> skip("needs {files} in {MODELS}")
        return
    }
    with_job_que() {
        setup_dasllama_jobque()
        for (home in homes) {
            continue if (!keeps_rows(home, asked.kv))
            var how := asked
            how.home = home
            for (path in paths) {
                let what = "{base_name(path)} on {home}"
                if (!family->image_ready(path, how)) {
                    t |> equal(family->bake(path, how), "", "{what} is baked")
                }
                var why = ""
                var m = family->load(path, how, why)
                t |> equal(why, "", "{what} is served")
                if (m != null) {
                    to_log(LOG_INFO, "{what}\n")
                    invoke(blk, m)
                    unsafe {
                        delete m
                    }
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
            for (said, want, i in cut, together, count()) {
                t |> equal(said, want, "windows of {window} rows, stream {i}")
            }
        }
        // a penalty too small to change a word has the host pick from the logits: every stream's, then every other's
        let by_host = SamplingParams(presence_penalty = 1.0e-6)
        var inscope sampled <- replies(m, prompts, 24l, 2048l, [by_host])
        var inscope mixed <- replies(m, prompts, 24l, 2048l, [SamplingParams(), by_host])
        for (every, other, want, i in sampled, mixed, together, count()) {
            t |> equal(every, want, "stream {i}, all picked by the host")
            t |> equal(other, want, "stream {i}, every other one picked by the host")
        }
    }
}

[test(description = "a prompt read to its end beside another that is not says of its last row what it says alone", timeout = 60)]
def test_qwen35_ends_beside_one_that_does_not(t : T?) {
    let path = path_join(MODELS, FILES[0])
    if (!stat(path).is_valid) {
        t |> skip("needs {FILES[0]} in {MODELS}")
        return
    }
    with_job_que() {
        setup_dasllama_jobque()
        let how = LlmSettings(home = "cpu", ctx = 1024l, streams = 2l)
        if (!qwen35_cpu_image_ready(path, how)) {
            t |> equal(bake_qwen35_cpu(path, how), "", "baked")
        }
        var why = ""
        var m = load_qwen35_cpu(path, how, why)
        t |> equal(why, "", "served")
        return if (m == null)
        let words & = unsafe(*(m->text()->words()))
        let short_one <- encode(words, "The capital of France is")
        let long_one <- encode(words, TALE)
        let n = long_length(short_one)
        t |> success(opens(m, 0l, short_one, true).state == BeginState.ok, "the first stream begins")
        var inscope alone <- [PrefillAsk(id = 0l, rows = n)]
        m->prefill(alone)
        var inscope want := m.book.slots[held(m.book, 0l)].s.logits
        m->end(0l, StreamEnd())
        t |> success(opens(m, 1l, long_one, true).state == BeginState.ok && opens(m, 2l, short_one, true).state == BeginState.ok, "two more begin")
        var inscope beside <- [PrefillAsk(id = 1l, rows = 9l), PrefillAsk(id = 2l, rows = n)]
        m->prefill(beside)
        var far, control = 0.0
        for (x, y, i in m.book.slots[held(m.book, 2l)].s.logits, want, count()) {
            far = max(far, abs(x - y))
            control = max(control, abs(x - want[(i + 1) % length(want)]))
        }
        t |> success(control > 1.0, "the control: the logits beside are out by {control}")
        t |> success(far < 0.05, "the logits are out by {far}")
        unsafe {
            delete m
        }
    }
}

[test(description = "streams that sample say the same whether the device picks a row's largest logits out or the host reads them all: alone, among greedy streams and unlimited ones, under penalties, and where the largest do not settle it", timeout = 120)]
def test_qwen35_sampled(t : T?) {
    with_qwen35(t, EIGHT) $(var m) {
        let words & = unsafe(*(m->text()->words()))
        var inscope prompts <- [for (p, i in PROMPTS, count()); encode(words, p); where i < 4]
        let best = SamplingParams()
        let chat = SamplingParams(temp = 1.2, top_k = 20l, top_p = 0.95, min_p = 0.3)
        let nucleus = SamplingParams(temp = 1.0, top_p = 0.8)
        let kept_down = SamplingParams(temp = 0.9, min_p = 0.05, penalty = 1.1, presence_penalty = 0.2)
        let every = SamplingParams(temp = 1.0)
        let flat = SamplingParams(temp = 50.0, top_p = 0.999)        // its nucleus is wider than what is picked out
        let steps = 11l     // of a reply's 12 tokens the first is drawn from the prompt's logits
        let picks = m->info().picks_top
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
            let most = picks ? top_streams * steps : 0l
            t |> success(served <= most && served >= most * 9l / steps, "{what}: {served} tokens of {most} drawn from the largest logits")
            let ahead = m->stats().steps_ahead - ahead_before
            t |> success(m->info().home == "metal" && gpu_steps > 0l ? ahead >= gpu_steps - 2l : ahead == 0l, "{what}: {ahead} steps went ahead")
            for (x, y, i in said, want, count()) {
                t |> equal(x, y, "{what}, stream {i}")
            }
        }
    }
}

[test(description = "twenty streams at once, more than a step's kernels or a window's take, say what each says among eight", timeout = 120)]
def test_qwen35_twenty_streams(t : T?) {
    with_qwen35(t, LlmSettings(ctx = 512l, streams = 20l, checkpoints = 1l)) $(var m) {
        let words & = unsafe(*(m->text()->words()))
        var inscope eight <- [for (p in PROMPTS); encode(words, p)]
        var inscope twenty <- [for (i in range(20)); clone_to_move(eight[(i * 3) % 8])]
        var inscope want <- greedy(m, eight, 24l, 2048l)
        var inscope said <- greedy(m, twenty, 24l, 2048l)
        for (x, i in said, count()) {
            t |> equal(x, want[(i * 3) % 8], "stream {i} of twenty")
        }
    }
}

[test(description = "one stream goes on right past two and three thousand tokens of context, and four past seven hundred, where a step walks the keys other ways", timeout = 120)]
def test_qwen35_long_context(t : T?) {
    with_qwen35(t, EIGHT) $(var m) {
        goes_on_far(t, m)
    }
}

def private goes_on_far(t : T?; var m : LlmModel?) {
    let words & = unsafe(*(m->text()->words()))
    let round = encode(words, " a b c d e f g", false)
    var inscope one : array<array<int64>>
    one |> emplace([for (i in range64(2400l)); round[i % long_length(round)]])
    var inscope said <- greedy(m, one, 21l, 2048l)
    t |> equal(said[0], [for (i in range64(2400l, 2421l)); round[i % long_length(round)]], "'{decode(words, said[0])}'")
    var inscope tale <- encode(words, TALE, false)
    for (n, streams in [3200l, 700l], [1l, 4l]) {
        var inscope far <- [for (s in range64(streams)); told(tale, 0l, n + s * 9l)]
        var inscope on <- greedy(m, far, 40l, 2048l)
        for (x, s in on, count()) {
            t |> equal(x, told(tale, n + int64(s) * 9l, 40l), "{streams} streams past {n} tokens, stream {s}")
        }
    }
}

//! the formats that keep a cache in blocks
let private BLOCK_FORMATS = [KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4]

[test(description = "with its cache as q8_0, tq4 or nvfp4 a model counts up the primes, says the same in windows of one row, of sixteen and of all, and goes on right past three thousand tokens", timeout = 240)]
def test_qwen35_cache_formats(t : T?) {
    for (kv in BLOCK_FORMATS) {
        var how := EIGHT
        how.kv = kv
        with_qwen35(t, how, homes_here(), [FILES[0]]) $(var m) {
            let words & = unsafe(*(m->text()->words()))
            t |> success(starts_with(m->stats().kept, "{kv} rows"), "{m->stats().kept}")
            var inscope prompts <- [for (p in PROMPTS); encode(words, p)]
            var inscope whole <- greedy(m, prompts, 24l, 2048l)
            t |> success(find(decode(words, whole[6]), "7, 11") >= 0, "{kv}: '{decode(words, whole[6])}'")
            for (window in [1l, 16l]) {
                var inscope cut <- greedy(m, prompts, 24l, window)
                for (said, want, i in cut, whole, count()) {
                    t |> equal(said, want, "{kv}: windows of {window} rows, stream {i}")
                }
            }
            goes_on_far(t, m)
        }
    }
}

[test(description = "of what a cache of f16 takes one of q8_0 saves 30 parts in 64, and one of tq4 or of nvfp4 46", timeout = 120)]
def test_qwen35_cache_formats_sized(t : T?) {
    for (home in homes_here()) {
        var inscope bytes : array<int64>
        for (kv in [KVDtype.f16, KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4]) {
            with_qwen35(t, LlmSettings(ctx = 4096l, streams = 4l, kv = kv), [home], [FILES[0]]) $(var m) {
                bytes |> push(m->stats().kv_bytes)
            }
        }
        continue if (length(bytes) < 3)
        let (saved_8, saved_4) = (bytes[0] - bytes[1], bytes[0] - bytes[2])
        t |> success(saved_8 > 0l && abs(saved_8 * 46l - saved_4 * 30l) * 100l < saved_4 * 30l, "{home}: {bytes}")
        t |> equal(bytes[2], length(bytes) > 3 ? bytes[3] : bytes[2], home)
    }
}

[test(description = "a card's plan counts the sixteen spare rows behind the streams' own: with them taken off, a cache of q8_0 and one of nvfp4 leave the same bytes that no stream adds to", timeout = 120)]
def test_qwen35_spare_rows_planned(t : T?) {
    for (home in homes_here()) {
        var inscope rest : array<uint64>
        for (kv in [KVDtype.q8_0, KVDtype.nvfp4]) {
            with_qwen35(t, LlmSettings(ctx = 1024l, streams = 2l, kv = kv), [home], [FILES[0]]) $(var m) {
                static_if (typeinfo builtin_module_exists(cuda)) {
                    if (home == "cuda") {           // one allocation, spare rows behind the last attention's
                        let own = unsafe(reinterpret<Qwen35Cuda?>(m))
                        rest |> push(own.plan.gpu_bytes - own.plan.streams_bytes - 16ul * row_bytes(own.shape, kv))
                    }
                }
                static_if (typeinfo builtin_module_exists(vulkan)) {
                    if (home == "vulkan") {         // one for the keys and one for the values of each attention
                        let own = unsafe(reinterpret<Qwen35Vulkan?>(m))
                        rest |> push(own.plan.gpu_bytes - own.plan.streams_bytes - 2ul * uint64(own.attentions) * 16ul * row_bytes(own.shape, kv))
                    }
                }
            }
        }
        continue if (length(rest) < 2)
        t |> equal(rest[0], rest[1], home)
    }
}

[test(description = "a conversation kept in one format is refused by a model whose cache has another, with both named, two formats of as many bytes among them", timeout = 120)]
def test_qwen35_saved_in_another_format(t : T?) {
    let homes <- [for (h in homes_here()); h; where h != "cpu"]
    if (empty(homes)) {
        t |> skip("a box with no home that saves a conversation")
    }
    var err = ""
    let dir = create_temp_directory("qwen35_formats", err)
    let path = path_join(dir, "saved.ctx")
    for (home in homes) {
        var was = KVDtype.automatic
        for (kv in [KVDtype.f16, KVDtype.nvfp4, KVDtype.tq4]) {
            with_qwen35(t, LlmSettings(ctx = 1024l, streams = 1l, kv = kv), [home]) $(var m) {
                if (was != KVDtype.automatic && was != kv) {
                    var inscope back <- m->context_restore(path)
                    t |> equal(back.why, "the file's keys and values are {was}, this model's cache keeps {kv}")
                }
                var inscope tale <- encode(*(m->text()->words()), TALE)
                opens(m, 1l, tale)
                reply(m, 1l, long_length(tale), 2)
                m->end(1l, StreamEnd(keep = true))
                var inscope saved <- m->context_save(path)
                t |> equal(saved.why, "", "{kv} is kept")
                was = kv
            }
        }
    }
    rmdir_rec(dir, err)
}

//! `n` tokens of the tale told over and over, from its token `from` on
def private told(tale : array<int64>; from, n : int64) : array<int64> =>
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

//! the next turn's prompt off what is kept: the rows it finds in place, then 12 tokens of its reply
def private taken_up(var m : LlmModel?; prompt : array<int64>) : array<int64> {
    let next = opens(m, 9l, prompt)
    var said <- [next.cached]
    said |> push_from(reply(m, 9l, long_length(prompt) - next.cached, 12))
    m->end(9l, StreamEnd())
    return <- said
}

[test(description = "a finished conversation goes to a file and comes back into an emptied model: its next turn says what it says in place, from its last row and from a checkpoint; a file that is cut short, another home's or no context file is refused with everything kept as it was", timeout = 120)]
def test_qwen35_saved_conversation(t : T?) {
    var err = ""
    let dir = create_temp_directory("qwen35_saved", err)
    let path = path_join(dir, "saved.ctx")
    with_qwen35(t, EIGHT) $(var m) {
        let words & = unsafe(*(m->text()->words()))
        var inscope none <- m->context_save(path)
        if (m->info().home == "cpu") {
            t |> success(find(none.why, "keeps no context file") >= 0, "{m->info().home} says so")
            return
        }
        t |> success(find(none.why, "no finished conversation") >= 0, "nothing ended yet: {none.why}")
        var inscope first : array<int64>
        while (long_length(first) < 600l) {
            first |> push_from(encode(words, PROMPTS[long_length(first) % 8l]))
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
            prompt |> push_from(encode(words, PROMPTS[7], false))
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
    rmdir_rec(dir, err)
}

[test(description = "a conversation whose rows and states are more than a card's desk takes at once goes to a file and comes back whole", timeout = 120)]
def test_qwen35_saved_in_pieces(t : T?) {
    var err = ""
    let dir = create_temp_directory("qwen35_pieces", err)
    let path = path_join(dir, "long.ctx")
    let homes <- [for (h in homes_here()); h; where h != "cpu"]
    with_qwen35(t, LlmSettings(ctx = 18432l, streams = 1l, checkpoints = 1l), homes) $(var m) {
        let words & = unsafe(*(m->text()->words()))
        var inscope turn <- told(encode(words, TALE), 0l, 17000l)       // a layer's keys are 17 MB
        opens(m, 1l, turn)
        turn |> push_from(reply(m, 1l, long_length(turn), 4))
        m->end(1l, StreamEnd(keep = true, head = "long"))
        var inscope saved <- m->context_save(path)
        t |> equal(saved.why, "")
        turn |> push_from(encode(words, ENDINGS[0], false))
        var inscope in_place <- taken_up(m, turn)
        m->cache_clear()
        opens(m, 2l, [for (i in range64(17000l)); 1000l + i % 50l])     // the slot gets rows of another
        reply(m, 2l, 17000l, 1)
        m->end(2l, StreamEnd())
        var inscope back <- m->context_restore(path)
        t |> equal(back.why, "")
        t |> equal(taken_up(m, turn), in_place, "the next turn")
    }
    rmdir_rec(dir, err)
}

[test(description = "a conversation saved with three checkpoints comes back into a model with places for one: its next turn says what it says where it was saved", timeout = 120)]
def test_qwen35_saved_into_fewer(t : T?) {
    var err = ""
    let dir = create_temp_directory("qwen35_fewer", err)
    let homes <- [for (h in homes_here()); h; where h != "cpu"]
    var inscope turns, want : array<array<int64>>
    for (places in [4l, 1l]) {
        var nth = 0
        with_qwen35(t, LlmSettings(ctx = 2048l, streams = 2l, checkpoints = places), homes) $(var m) {
            let path = path_join(dir, "{nth}.ctx")
            if (places == 1l) {
                var inscope back <- m->context_restore(path)
                t |> equal(back.why, "")
                t |> equal(taken_up(m, turns[nth]), want[nth], "the next turn")
                nth++
                return
            }
            let words & = unsafe(*(m->text()->words()))
            var inscope turn : array<int64>
            while (long_length(turn) < 600l) {
                turn |> push_from(encode(words, PROMPTS[long_length(turn) % 8l]))
            }
            opens(m, 1l, turn)
            feed(m, 1l, 0l, turn, [150l, 300l, 450l])
            turn |> push_from(go_on(m, 1l, -1l, 8))
            m->end(1l, StreamEnd(keep = true, head = "of three"))
            var inscope saved <- m->context_save(path)
            t |> equal(saved.why, "")
            turn |> push_from(encode(words, PROMPTS[7], false))
            want |> emplace(taken_up(m, turn))
            turns |> emplace(turn)
            nth++
        }
    }
    rmdir_rec(dir, err)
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

[test(description = "free text goes on the same from a running stream's checkpoint, from the one its copy keeps after that stream is gone, and from its own slot's", timeout = 120)]
def test_qwen35_copied_opening(t : T?) {
    with_qwen35(t, EIGHT) $(var m) {
        let words & = unsafe(*(m->text()->words()))
        let common = 140l           // a call of so many rows is padded as one with an ending behind them: both round alike
        var inscope opening <- told(encode(words, TALE), 0l, common)
        var inscope marks <- [common]
        var inscope prompts, want : array<array<int64>>
        for (e in ENDINGS) {
            var inscope p := opening
            p |> push_from(encode(words, e, false))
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
        edited |> push_from(encode(words, ENDINGS[2], false))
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
}

[test(description = "each of a hundred and more checkpoints, more than one buffer holds, is the state of its own row", timeout = 120)]
def test_qwen35_many_checkpoints(t : T?) {
    with_qwen35(t, LlmSettings(ctx = 4096l, streams = 2l, checkpoints = 125l)) $(var m) {
        let words & = unsafe(*(m->text()->words()))
        var inscope prompt <- told(encode(words, TALE), 0l, 2200l)
        var inscope marks <- [for (i in range64(125l)); 20l + i * 16l]
        for (k in m->info().home == "cpu" ? [3l, 124l] : [3l, 111l, 112l, 124l]) {      // memory is not cut into buffers
            var inscope cut <- [for (x, i in prompt, count()); x; where int64(i) < marks[k]]
            cut |> push_from(encode(words, ENDINGS[0], false))
            var inscope ahead <- [for (x in marks); x; where x <= marks[k]]
            var inscope want <- cut_fresh(m, cut, ahead, 24, true)
            opens(m, 1l, prompt)
            feed(m, 1l, 0l, prompt, marks)
            t |> equal(opens(m, 2l, cut).cached, marks[k], "checkpoint {k}")
            t |> equal(reply(m, 2l, long_length(cut) - marks[k], 24), want, "from checkpoint {k}")
            m->drop_all()
        }
    }
}

[test(description = "a conversation with more checkpoints than one buffer of a card holds goes to the extra cache and comes back from one in each buffer", timeout = 120)]
def test_qwen35_many_extra_checkpoints(t : T?) {
    let homes <- [for (h in homes_here()); h; where h != "cpu"]       // memory is not cut into buffers
    with_qwen35(t, LlmSettings(ctx = 2048l, streams = 1l, checkpoints = 100l, extra_tokens = 4096l, extra_checkpoints = 101l), homes) $(var m) {
        let words & = unsafe(*(m->text()->words()))
        var inscope prompt <- told(encode(words, TALE), 0l, 1800l)
        var inscope apart <- encode(words, PROMPTS[3])
        var inscope marks <- [for (i in range64(100l)); 20l + i * 16l]
        for (k in [3l, 97l]) {
            var inscope cut <- [for (x, i in prompt, count()); x; where int64(i) < marks[k]]
            cut |> push_from(encode(words, ENDINGS[0], false))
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

let private ONE_WITH_EXTRA = LlmSettings(ctx = 1024l, streams = 1l, extra_tokens = 2048l, checkpoints = 2l, extra_checkpoints = 4l)

//! a conversation that lost the model's one slot to another goes on from the extra cache, and so does a third on its opening
def private lost_and_back(t : T?; var m : LlmModel?) {
    let kept = m->stats().kept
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

[test(description = "with its cache as q8_0, tq4 or nvfp4 a conversation that lost its slot comes back from the extra cache and says what it says fresh", timeout = 240)]
def test_qwen35_extra_cache_formats(t : T?) {
    for (kv in BLOCK_FORMATS) {
        var how := ONE_WITH_EXTRA
        how.kv = kv
        with_qwen35(t, how, homes_here(), [FILES[0]]) $(var m) {
            lost_and_back(t, m)
        }
    }
}

[test(description = "a conversation that lost the one slot there is comes back from the extra cache and says what it says fresh, as does another on its opening", timeout = 120)]
def test_qwen35_extra_cache(t : T?) {
    with_qwen35(t, ONE_WITH_EXTRA) $(var m) {
        lost_and_back(t, m)
        let words & = unsafe(*(m->text()->words()))
        var inscope apart <- encode(words, PROMPTS[3])
        var inscope marks <- [320l]
        var inscope tale <- told(encode(words, TALE, false), 0l, 320l)      // free text: what a lost row or state changes
        var inscope evening := tale
        evening |> push_from(encode(words, ENDINGS[0], false))
        var inscope smith := tale
        smith |> push_from(encode(words, ENDINGS[1], false))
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
}

[test(description = "an extra cache in main memory is refused with the reason by the homes that serve from it", timeout = 60)]
def test_qwen35_extra_host_refused(t : T?) {
    let path = path_join(MODELS, FILES[0])
    if (!stat(path).is_valid) {
        t |> skip("needs {FILES[0]} in {MODELS}")
        return
    }
    var family = find_llm_family("qwen35")
    with_job_que() {
        setup_dasllama_jobque()
        for (home in homes_here()) {
            continue if (home == "vulkan" || home == "cuda")
            let how = LlmSettings(home = home, ctx = 512l, streams = 1l, extra_tokens = 1024l, extra_host = true)
            var why = family->refuses(path, how)
            t |> equal(why, "")
            if (!family->image_ready(path, how)) {
                t |> equal(family->bake(path, how), "")
            }
            let m = family->load(path, how, why)
            t |> success(m == null && find(why, "one memory for it all") >= 0, "{home}: {why}")
        }
    }
}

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
    let said = to_lower(decode(words, ids))
    let named = join([for (c in ["red", "green"]); c; where find(said, c) >= 0], " and ")
    return empty(named) ? said : named
}

[test(description = "a tower's file with no image keeps the model's from being ready and is what is still to bake; the family bakes it, and refuses the model for a tower that sees for another")]
def test_qwen35_tower_image(t : T?) {
    let model = path_join(MODELS, "Qwen3.5-0.8B-Q8_0.gguf")
    let homes <- homes_here()
    if (!stat(model).is_valid) {
        t |> skip("needs {base_name(model)} in {MODELS}")
        return
    }
    var err = ""
    let dir_ = create_temp_directory("qwen35_tower_image", err)
    t |> equal(err, "")
    var family = find_llm_family("qwen35")
    for (home in homes) {
        let how = LlmSettings(home = home, tower = path_join(dir_, "made_mmproj.gguf"))
        let kind = home == "cpu" ? cpu_image_kind("qwen35", 1ul).home : home      // a CPU's name says which kind it is for
        let image = "made_mmproj.qwen35-tower-{kind}.dlim"
        write_tower(t, how.tower, made_tower_shape(128l, 2l, 200l, 1024l))
        t |> equal(family->refuses(model, how), "")
        t |> success(!family->image_ready(model, how), "{home}: nothing is baked")
        t |> success(find(family->image_name(model, how), image) >= 0, "'{family->image_name(model, how)}'")
        t |> equal(family->bake(model, how), "")
        t |> success(family->image_ready(model, how) && stat(path_join(dir_, image)).is_valid, "{home}: baked")
        write_tower(t, how.tower, made_tower_shape(128l, 2l, 200l, 192l))
        t |> success(!family->image_ready(model, how), "{home}: another file, and the image of the first is not its")
        t |> success(find(family->refuses(model, how), "sees for a model of 192 values a row") >= 0, "'{family->refuses(model, how)}'")
    }
    rmdir_rec(dir_)
}

[test(description = "a model with its tower says what colour a picture is, whatever windows cut it, beside another picture's stream and behind another picture; one it has read needs no picture again, one it has not does; every GPU says that a window may end inside one", timeout = 120)]
def test_qwen35_pictures(t : T?) {
    let tower = path_join(MODELS, "mmproj-Qwen3.5-0.8B-F16.gguf")
    let homes <- homes_here()
    return if (!can_see(t, tower, homes))
    with_qwen35(t, LlmSettings(ctx = 2048l, streams = 4l, tower = tower), homes) $(var m) {
        let words & = unsafe(*(m->text()->words()))
        let none : array<int64>
        let colours = [uint3(230u, 20u, 20u), uint3(20u, 200u, 40u)]
        t |> equal(m->info().cuts_media, m->info().home != "cpu", "a window may end inside a picture")
        t |> equal(m->picture_grid(320l, 256l), int2(10, 8))
        t |> equal(m->picture_grid(4096l, 4096l), int2(32, 32), "half the context, where the tower's cap is past it")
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
                ask.prompt |> push_from(encode(words, opening, false))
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
    with_qwen35(t, EIGHT, homes) $(var m) {
        t |> equal(m->picture_grid(320l, 256l), int2(0), "no tower, no pictures")
        var ask = StreamAsk(id = 1l)
        ask.prompt <- [for (r in range64(20l)); media_position_id(1ul, r)]
        ask.spans |> emplace(MediaSpan(at = 0l, n = 4l, grid = int2(2, 2), non_causal = true))
        t |> success(find(m->begin(ask).why, "no tower") >= 0, "a picture for it")
    }
}

[test(description = "a picture of more rows than a prompt's window has is seen to its last ones, which are of another colour", timeout = 60)]
def test_qwen35_large_picture(t : T?) {
    let tower = path_join(MODELS, "mmproj-Qwen3.5-0.8B-F16.gguf")
    let homes <- homes_here()
    return if (!can_see(t, tower, homes))
    with_qwen35(t, LlmSettings(ctx = 4096l, streams = 1l, tower = tower), homes) $(var m) {
        let words & = unsafe(*(m->text()->words()))
        var ask <- ask_of_picture(m, 1l, words, uint3(20u, 200u, 40u), uint3(230u, 20u, 20u), array<int64>(), true, true)
        let rows = long_length(ask.prompt)
        t |> equal(ask.spans[0].n, 1280l)
        t |> equal(m->begin(ask).state, BeginState.ok)
        t |> equal(says(m, 1l, 0l, rows, 2048l, words, 40), "red and green")
        m->end(1l, StreamEnd())
    }
}

[test(description = "the family refuses, with a reason, a home, a mode, a drafter, a cache's format and a file it does not serve")]
def test_qwen35_refusals(t : T?) {
    var family = find_llm_family("qwen35")
    let homes <- homes_here()
    t |> success(find(family->refuses(path_join(MODELS, FILES[0]), LlmSettings(home = "abacus")), "abacus") >= 0, "a home")
    for (home in homes) {
        t |> success(find(family->refuses(path_join(MODELS, FILES[0]), LlmSettings(home = home, mode = "hybrid")), "hybrid") >= 0, "{home}: a mode")
        t |> success(find(family->refuses(path_join(MODELS, FILES[0]), LlmSettings(home = home, drafter = "d.gguf")), home == "cpu" ? "not on cpu" : "d.gguf") >= 0, "{home}: a drafter")
        t |> success(find(family->refuses("no_such.gguf", LlmSettings(home = home)), "no_such.gguf") >= 0, "{home}: a file")
        t |> success(find(family->refuses(path_join(MODELS, FILES[0]), LlmSettings(home = home, kv = KVDtype.f32)), "not as f32") >= 0, "{home}: a cache of floats")
        t |> success(find(family->refuses(path_join(MODELS, FILES[0]), LlmSettings(home = home, tower = "eye.gguf")), "eye.gguf") >= 0, "{home}: a tower")
    }
}

[test(description = "a chat goes on as it was when the shared engine beside it drops its own model", timeout = 120)]
def test_qwen35_beside_a_drop(t : T?) {
    with_qwen35(t, EIGHT) $(var m) {
        let words & = unsafe(*(m->text()->words()))
        var inscope prompts <- [for (p in PROMPTS); encode(words, p)]
        var inscope want <- greedy(m, prompts, 24l, 2048l)
        var inscope said <- replies(m, prompts, 24l, 2048l, [SamplingParams()], 8l)
        var inscope after <- greedy(m, prompts, 24l, 2048l)
        for (x, y, z, i in said, after, want, count()) {
            t |> equal(x, z, "stream {i}, the drop in its middle")
            t |> equal(y, z, "stream {i} begun after it")
        }
    }
}

//! `blk` with a file baked for a Vulkan card, where the box has both
def private with_vulkan(t : T?; blk : block<(path : string) : void>) {
    let path = path_join(MODELS, FILES[0])
    static_if (typeinfo builtin_module_exists(vulkan)) {
        if (stat(path).is_valid && vk_moe_init()) {
            with_job_que() {
                setup_dasllama_jobque()
                if (!qwen35_vulkan_image_ready(path, EIGHT)) {
                    t |> equal(bake_qwen35_vulkan(path, EIGHT), "", "{path} is baked")
                }
                invoke(blk, path)
            }
            return
        }
    }
    t |> skip("needs a Vulkan card and {path}")
}

[test(description = "beside a model whose cache is q8_0 a Vulkan card refuses one of nvfp4 and takes one of halves and one of q8_0; the first then says what it said, and with both gone nvfp4 is taken", timeout = 120)]
def test_qwen35_vulkan_two_formats(t : T?) {
    with_vulkan(t) $(path) {
        var family = find_llm_family("qwen35")
        var how = LlmSettings(home = "vulkan", ctx = 512l, streams = 1l, kv = KVDtype.q8_0)
        var why = ""
        var first = family->load(path, how, why)
        t |> equal(why, "")
        return if (first == null)
        var inscope prompt <- encode(*(first->text()->words()), PROMPTS[6])
        var inscope alone <- fresh(first, prompt, 24l)
        how.kv = KVDtype.nvfp4
        t |> success(family->load(path, how, why) == null)
        t |> success(find(why, "another format") >= 0, "'{why}'")
        for (kv in [KVDtype.f16, KVDtype.q8_0]) {
            how.kv = kv
            why = ""
            var second = family->load(path, how, why)
            t |> equal(why, "", "{kv} beside q8_0")
            t |> equal(fresh(first, prompt, 24l), alone, "beside {kv}")
            unsafe {
                delete second
            }
        }
        unsafe {
            delete first
        }
        how.kv = KVDtype.nvfp4
        why = ""
        var last = family->load(path, how, why)
        t |> equal(why, "", "nvfp4 on a card no other cache is on")
        unsafe {
            delete last
        }
    }
}

//! `blk` with a model and its tower on an NVIDIA card, where the box has them and the files
def private with_cuda_tower(t : T?; blk : block<(path : string; how : LlmSettings) : void>) {
    let path = path_join(MODELS, FILES[0])
    let how = LlmSettings(home = "cuda", ctx = 512l, streams = 1l, tower = path_join(MODELS, "mmproj-Qwen3.5-0.8B-F16.gguf"), picture_cap = 256l)
    static_if (typeinfo builtin_module_exists(cuda)) {
        if (stat(path).is_valid && stat(how.tower).is_valid && cud_init()) {
            with_job_que() {
                setup_dasllama_jobque()
                if (!qwen35_cuda_image_ready(path, how)) {
                    t |> equal(bake_qwen35_cuda(path, how), "", "{path} is baked")
                }
                invoke(blk, path, how)
            }
            return
        }
    }
    t |> skip("needs an NVIDIA card, {path} and {how.tower}")
}

[test(description = "a file whose weights another allocation leaves no room for on an NVIDIA card is refused by their size, and served once the room is back", timeout = 60)]
def test_qwen35_cuda_full_card(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        with_cuda_tower(t) $(path, how) {
            let LEFT = 1536ul << 20ul       // of it the plan keeps a gigabyte back
            let free = cuda_device_unclaimed_memory()
            if (free <= LEFT) {
                t |> skip("{free >> 20ul} MB of the card are free")
                return
            }
            let held = cuda_mem_alloc(free - LEFT)
            t |> success(cuda_memset_d8(held, 0u8, free - LEFT) && cuda_stream_synchronize(null), "a block is taken: {cuda_last_error()}")
            let full = refuses_qwen35_cuda(path, how)
            cuda_mem_free(held)
            t |> success(find(full, "the weights take") >= 0, "beside the block: '{full}'")
            t |> equal(refuses_qwen35_cuda(path, how), "", "without it")
        }
    } else {
        t |> skip("built without CUDA")
    }
}

[test(description = "an NVIDIA card short of compute capability 12.0 is refused a cache kept as nvfp4, by the question and by the load alike, and not one kept as tq4", timeout = 60)]
def test_qwen35_cuda_older_card(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        with_cuda_tower(t) $(path, how) {
            var fours := how
            fours.kv = KVDtype.nvfp4
            var turned := how
            turned.kv = KVDtype.tq4
            let had = g_cud.sm
            g_cud.sm = 89
            let left_out = !keeps_rows("cuda", KVDtype.nvfp4) && keeps_rows("cuda", KVDtype.tq4) && keeps_rows("vulkan", KVDtype.nvfp4)
            let asked = refuses_qwen35_cuda(path, fours)
            let other = refuses_qwen35_cuda(path, turned)
            var why = ""
            let m = load_qwen35_cuda(path, fours, why)
            g_cud.sm = had
            t |> success(left_out, "the tests of formats leave out that one alone")
            t |> success(find(asked, "compute capability 12.0, this one has 8.9") >= 0, "'{asked}'")
            t |> equal(other, "")
            t |> success(m == null)
            t |> equal(why, asked)
        }
    } else {
        t |> skip("built without CUDA")
    }
}

[test(description = "behind the last stream's rows on an NVIDIA card lie sixteen of zeros, whatever the memory held before", timeout = 60)]
def test_qwen35_cuda_rows_behind(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        with_cuda_tower(t) $(path, how) {
            for (kv in [KVDtype.f16, KVDtype.q8_0]) {
                let held = cuda_mem_alloc(1ul << 30ul)
                t |> success(cuda_memset_d8(held, 0xFFu8, 1ul << 30ul))
                cuda_mem_free(held)
                var asked := how
                asked.kv = kv
                var why = ""
                var m = load_qwen35_cuda(path, asked, why)
                t |> equal(why, "", "{kv}")
                return if (m == null)
                var inscope behind : array<uint8>
                behind |> resize(16l * int64(row_bytes(m.shape, kv)))
                t |> success(cuda_memcpy_dtoh(unsafe(addr<void?>(behind[0])), m->row_at(0l, 2l * m.attentions, 0l), uint64(long_length(behind))), cuda_last_error())
                var inscope dirt <- [for (b in behind); b; where b != 0u8]
                t |> equal(length(dirt), 0, "{kv}: bytes that are not zero")
                unsafe {
                    delete m
                }
            }
        }
    } else {
        t |> skip("built without CUDA")
    }
}

[test(description = "a deleted model, its extra cache and its tower leave nothing on an NVIDIA card, nor does the copy a prompt's keys are unpacked to, however often they are loaded", timeout = 120)]
def test_qwen35_cuda_reloads(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        with_cuda_tower(t) $(path, how) {
            var cached := how
            cached.kv = KVDtype.tq4             // a prompt's keys are unpacked to a copy in halves
            cached.ctx = 65536l
            cached.extra_tokens = 65536l        // over 100 MB of them, and as much of that copy: one load's left behind would show
            var free = 0l
            for (i in range(4)) {
                var why = ""
                var m = load_qwen35_cuda(path, cached, why)
                t |> equal(why, "", "load {i}")
                unsafe {
                    delete m
                }
                free = i == 0 ? int64(cuda_device_free_memory()) : free         // the first one's kernels stay
            }
            t |> success(free - int64(cuda_device_free_memory()) < 64l << 20l, "three more loads keep less than 64 MB of the card")
        }
    } else {
        t |> skip("built without CUDA")
    }
}

//! the prompts of `ids`, of one length, read 33 rows of each at a time, side by side; `seen` behind each window
def private read_cut(var m : Qwen35Cpu?; ids : array<int64>; seen : block<(at, n : int64) : void>) {
    let rows = long_length(m.book.slots[held(m.book, ids[0])].ask.prompt)
    var at = 0l
    while (at < rows) {
        let n = min(33l, rows - at)
        var inscope asks <- [for (id in ids); PrefillAsk(id = id, rows = n)]
        m->prefill(asks)
        invoke(seen, at, n)
        at += n
    }
}

[test(description = "on the CPU a prompt cut inside a picture has the rope's rows of a whole one bit for bit and encodes the picture once, and two such prompts in turn, each of whose windows encodes its picture again, end as each does alone", timeout = 60)]
def test_qwen35_cpu_cut_pictures(t : T?) {
    let path = path_join(MODELS, FILES[0])
    let how = LlmSettings(home = "cpu", ctx = 1024l, streams = 2l, tower = path_join(MODELS, "mmproj-Qwen3.5-0.8B-F16.gguf"), picture_cap = 128l)
    return if (!can_see(t, how.tower, stat(path).is_valid ? ["cpu"] : array<string>()))
    with_job_que() {
        setup_dasllama_jobque()
        t |> equal(bake_qwen35_cpu(path, how), "", "baked")
        var why = ""
        var m = load_qwen35_cpu(path, how, why)
        t |> equal(why, "", "served")
        return if (m == null)
        t |> equal(m->picture_grid(4096l, 4096l), int2(11, 11), "no larger than the settings let it")
        let words & = unsafe(*(m->text()->words()))
        let rope = m.shape.rope
        let half = rope / 2l
        let turns <- [for (i in range64(512l * rope)); i % rope < half ? m.cosines[i / rope * half + i % rope] : m.sines[i / rope * half + i % rope - half]]
        let colours = [uint3(230u, 20u, 20u), uint3(20u, 200u, 40u)]
        let none : array<int64>
        var alone : array<array<float>>
        for (id in [0l, 1l]) {
            var ask <- ask_of_picture(m, id, words, colours[id], colours[1l - id], none)
            let first = ask.spans[0].at
            t |> equal(m->begin(ask).state, BeginState.ok)
            read_cut(m, [id]) $(at, n) {
                var inscope want : array<float>
                want |> resize(n * rope)
                prompt_rope(unsafe(addr(want[0])), turns, rope, m.book.slots[held(m.book, id)].ask.spans, at, n)
                var off = 0
                for (i in range64(n * rope)) {
                    let j = i % rope
                    off += want[i] == (j < half ? m.s.cosines[i / rope * half + j] : m.s.sines[i / rope * half + j - half]) ? 0 : 1
                }
                t |> equal(off, 0, "the rope's rows from {at} on")
                if (at <= first && first < at + n) {
                    m.tower.made[0] = 77.0          // in the prompt already
                }
            }
            t |> equal(m.tower.made[0], 77.0, "encoded once")
            alone |> push_clone(m.book.slots[held(m.book, id)].s.logits)
            m->end(id, StreamEnd())
        }
        for (id in [0l, 1l]) {
            var ask <- ask_of_picture(m, id, words, colours[id], colours[1l - id], none)
            t |> equal(m->begin(ask).state, BeginState.ok)
        }
        read_cut(m, [0l, 1l]) $(_at, _n) {}
        for (id in [0l, 1l]) {
            var miss, size = 0.0
            for (a, b in m.book.slots[held(m.book, id)].s.logits, alone[id]) {
                miss += (a - b) * (a - b)
                size += b * b
            }
            t |> success(miss < 0.0025 * size, "stream {id}, in turn with the other: off by {sqrt(miss / size)}")       // windows of other lengths alone round it by 0.024
        }
        unsafe {
            delete m
        }
    }
}

[test(description = "a prompt cut inside a picture goes on from the picture's next row on an NVIDIA card: each window's rows are the tower's own, bit for bit", timeout = 60)]
def test_qwen35_cuda_cut_picture(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        with_cuda_tower(t) $(path, how) {
            var why = ""
            var m = load_qwen35_cuda(path, how, why)
            t |> equal(why, "")
            return if (m == null)
            let none : array<int64>
            var ask <- ask_of_picture(m, 1l, *(m->text()->words()), uint3(230u, 20u, 20u), uint3(20u, 200u, 40u), none)
            ask.spans[0].picture <- made_picture(320, 256)
            let rows = long_length(ask.prompt)
            let first = ask.spans[0].at
            let dim = m.shape.dim
            t |> equal(m->begin(ask).state, BeginState.ok)
            var laid, made : array<float>
            var checked, at = 0l
            while (at < rows) {
                let n = min(33l, rows - at)
                var inscope asks <- [PrefillAsk(id = 1l, rows = n)]
                m->prefill(asks)
                for (r in m.seen_at) {
                    laid |> resize((r.y - r.x) * dim)
                    made |> resize((r.y - r.x) * dim)
                    unsafe {
                        t |> success(cuda_memcpy_dtoh(addr<void?>(laid[0]), m.seen + uint64(r.x * dim) * 4ul, uint64(long_length(laid)) * 4ul, m.s)
                            && cuda_memcpy_dtoh(addr<void?>(made[0]), m.tower.made + uint64((at + r.x - first) * dim) * 4ul, uint64(long_length(made)) * 4ul, m.s) && cud_sync())
                    }
                    var off = 0
                    for (a, b in laid, made) {
                        off += a == b ? 0 : 1
                    }
                    t |> equal(off, 0, "rows {at + r.x} on")
                    checked += r.y - r.x
                }
                at += n
            }
            t |> equal(checked, 80l, "every row of the picture was looked at")
            unsafe {
                delete m
            }
        }
    } else {
        t |> skip("built without CUDA")
    }
}

[test(description = "a deleted model leaves nothing on the card, however often it is loaded", timeout = 120)]
def test_qwen35_vulkan_reloads(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        with_vulkan(t) $(path) {
            let pools = length(g_gpu.desc_pools)
            let bytes = vk_shared_device_bytes(0l)
            for (i in range(4)) {
                var why = ""
                var m = load_qwen35_vulkan(path, EIGHT, why)
                t |> equal(why, "", "load {i}")
                unsafe {
                    delete m
                }
                t |> equal(length(g_gpu.desc_pools), pools, "pools of descriptor sets after load {i}")
                t |> equal(vk_shared_device_bytes(0l), bytes, "bytes on the card after load {i}")
            }
        }
    } else {
        t |> skip("built without Vulkan")
    }
}

[test(description = "streams begun and ended with no prompt read take no more commands than the streams there are", timeout = 120)]
def test_qwen35_vulkan_cancelled(t : T?) {
    static_if (typeinfo builtin_module_exists(vulkan)) {
        with_vulkan(t) $(path) {
            var why = ""
            var m = load_qwen35_vulkan(path, EIGHT, why)
            t |> equal(why, "")
            return if (m == null)
            var inscope prompt <- encode(*(m->text()->words()), PROMPTS[0])
            let commands = length(m.idle) + length(m.spent)
            for (i in range64(50l)) {
                var ask = StreamAsk(id = i)
                ask.prompt := prompt
                t |> success(m->begin(ask).state == BeginState.ok, "stream {i} begins")
                m->end(i, StreamEnd())
            }
            t |> equal(length(m.idle) + length(m.spent), commands, "commands after fifty cancelled streams")
            unsafe {
                delete m
            }
        }
    } else {
        t |> skip("built without Vulkan")
    }
}

[test(description = "a CUDA step gives its kernel the whole address of a stream's rows, counted in two-byte units, where that takes more than 32 bits; no card is asked")]
def test_qwen35_far_rows(t : T?) {
    static_if (typeinfo builtin_module_exists(cuda)) {
        var m = new Qwen35Cuda()
        m.shape = Qwen35Shape(heads = 32l, kv_heads = 8l, head = HEAD, rope = 64l)
        m.file.layers |> resize(8)
        m.attentions = long_length(m.file.layers)
        m.plan.ctx = 262144l
        m.plan.streams = 10l
        m.book.slots |> resize(10)
        m.image |> resize(10)
        m.cossin |> resize(64)
        var inscope desk : array<uint>
        desk |> resize(STEP_ROWS * (TOK_WORDS + 1l + 64l))
        m.desk_in.host = unsafe(addr<void?>(desk[0]))
        for (slot in [0l, 9l]) {
            m->row_in(0l, slot, 0l, 7l)
            var row : TokMeta
            unsafe {
                memcpy(addr(row), addr(desk[0]), typeinfo sizeof(row))
            }
            t |> equal(((uint64(row.mirhi) << 32ul) | uint64(row.mirbase)) * 2ul, m->row_at(slot, 0l, 0l), "slot {slot}")
        }
        t |> success(m->row_at(9l, 0l, 0l) > (1ul << 33ul), "the control: the last slot starts past 2^32 two-byte units")
        m.desk_in.host = null       // the array's memory, not the card's to free
        unsafe {
            delete m
        }
    } else {
        t |> skip("a build with no CUDA")
    }
}
