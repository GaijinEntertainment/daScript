options gen2
options stack = 1048576
options persistent_heap   // a model's memory goes before the next one loads
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_common   // pin_metal_tensor_crowns
require dasllama/dasllama_chat_template   // ModelText, encode_, decode_
require dasllama/dasllama_env   // models_dir_resolved
require dasllama/dasllama_gpu_knee   // with_draft_rows_said
require dasllama/dasllama_math   // with_dasllama_jobque_
require dasllama/dasllama_kqformat
require dasllama/dasllama_metal_mul   // step_tile_crown
require dasllama/dasllama_metal_pick   // METAL_STEP_ROWS
require dasllama/dasllama_metal_prefill   // AttnSplitBackEnd, attn_flash_crown
require dasllama/dasllama_sampler   // sel_served
require dasllama_llm/dasllama_llm
require llama/llama_metal
require daslib/fio
require daslib/jobque_boost
require math
require strings
require ../_made_llama.das

// Llama 3.2 1B on Metal, driven the way the scheduler drives it. A model is loaded once for all that is asked of it under one set of
// settings, each check a test of its own; a box without the file skips it.

let private MODEL = path_join(models_dir_resolved(), "Llama-3.2-1B-Instruct-Q8_0.gguf")
let private MODEL_K = path_join(models_dir_resolved(), "Llama-3.2-1B-Instruct-Q4_K_M.gguf")
let private PROMPTS = ["The capital of France is", "Once upon a time, in a small village by the sea, there lived", "def fibonacci(n):\n",
    "The three laws of robotics are:", "Water boils at", "In 1969, the first man", "List of prime numbers: 2, 3, 5,",
    "My favourite recipe for bread starts with"]

def private greedy(var m : LlmModel?; prompts : array<array<int64>>; steps, window : int64) : array<array<int64>> =>
    <- replies(m, prompts, steps, window, [SamplingParams()])

//! each prompt's reply, stream `i` sampled by `how[i % length(how)]`
def private replies(var m : LlmModel?; prompts : array<array<int64>>; steps, window : int64; how : array<SamplingParams>) : array<array<int64>> {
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

let private TALE = " Mira kept seven goats on a hill above the harbour, and each goat wore a bell of a different metal. The smith Oren had cast them in the winter the lake froze, trading them for cheese and for one old map."

//! `n` tokens of the tale told over and over, from its token `from` on
def private told(tale : array<int64>; n, from : int64) : array<int64> => <- [for (i in range64(from, from + n)); tale[i % long_length(tale)]]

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

//! what is asked of a served model
typedef Check = function<(t : T?; var m : LlmModel?; words : ModelText) : void>

//! `asked` of the file at `path`, loaded once: each a test of its own on a model with no stream and nothing kept
def private ask_model(t : T?; path : string; how : LlmSettings; asked : array<tuple<string; Check>>) {
    if (!stat(path).is_valid) {
        t |> skip("needs {path}")
        return
    }
    var family = find_llm_family("llama")
    with_dasllama_jobque_() {
        if (!family->image_ready(path, how)) {
            t |> equal(family->bake(path, how), "", "{base_name(path)} is baked")
        }
        var why = ""
        var m = family->load(path, how, why)
        t |> equal(why, "", "the family serves {base_name(path)}")
        if (m != null) {
            for (one in asked) {
                let (what, check) = one
                m->drop_all()
                m->cache_clear()
                t |> run(what) @ capture(= m, = check) (own : T ?) {
                    invoke(check, own, m, *(m->text()->words()))
                }
            }
            unsafe {
                delete m
            }
        }
    }
}

let private EIGHT = LlmSettings(home = "metal", ctx = 4096l, streams = 8l)

def private in_any_windows(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompts <- [for (p in PROMPTS); encode_(words, p)]
    var inscope together <- greedy(m, prompts, 24l, 2048l)
    t |> success(find(decode_(words, together[0]), "Paris") >= 0, "'{decode_(words, together[0])}'")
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
    // every other stream has a penalty too small to change a word: the host picks its tokens from the logits, the GPU picks the rest
    var inscope mixed <- replies(m, prompts, 24l, 2048l, [SamplingParams(), SamplingParams(presence_penalty = 1.0e-6)])
    for (said, want, i in mixed, together, count()) {
        t |> equal(said, want, "stream {i}, every other one picked by the host")
    }
}

def private sampled(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompts <- [for (p, i in PROMPTS, count()); encode_(words, p); where i < 4]
    let best = SamplingParams()
    let chat = SamplingParams(temp = 0.7, top_k = 20l, top_p = 0.95, min_p = 0.3)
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
        t |> success(served <= top_streams * steps && served >= top_streams * 9l, "{what}: {served} tokens of {top_streams * steps} drawn from the largest logits")
        let ahead = m->stats().steps_ahead - ahead_before
        t |> success(gpu_steps > 0l ? ahead >= gpu_steps - 2l : ahead == 0l, "{what}: {ahead} steps went ahead")
        for (x, y, i in said, want, count()) {
            t |> equal(x, y, "{what}, stream {i}")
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
    t |> equal(said, want[0], "the stream that was there all along")
    for (i in range(length(joined))) {
        t |> equal(joined[i], want[1][i], "the one that joined, token {i}")
    }
}

def private started_from_rows(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope opening : array<int64>
    while (long_length(opening) < 300l) {
        opening |> push_from(encode_(words, PROMPTS[long_length(opening) % 8l]))
    }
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
    m->cache_clear()
    // a request that shares an opening another is prefilling waits, then copies it off the running stream
    t |> equal(opens(m, 1l, first).cached, 0l)
    t |> equal(opens(m, 2l, other).state, BeginState.wait, "the opening is on its way")
    t |> equal(opens(m, 3l, other, true).state, BeginState.ok, "a request with no cache does not wait")
    m->end(3l, StreamEnd())
    var inscope said <- reply(m, 1l, n, 6)
    let joined = opens(m, 2l, other)
    t |> success(joined.cached >= long_length(opening) && joined.cached < long_length(other), "{joined.cached} of {long_length(opening)} shared")
    var inscope other_said <- reply(m, 2l, long_length(other) - joined.cached, 12)
    t |> equal(other_said, other_says, "over a copied opening")
    said |> push_from(go_on(m, 1l, said[5], 6))
    t |> equal(said, first_says, "the stream it was copied off")
    // the next turn of a finished stream goes on in its slot
    m->end(1l, StreamEnd(keep = true, head = "first"))
    m->end(2l, StreamEnd())
    t |> equal([for (c in m->cache_list()); c.preview], ["first"])
    t |> equal(m->cached_len(turn), n + 11l, "the prompt and all of the reply that was fed")
    let next = opens(m, 4l, turn)
    t |> equal(next.cached, n + 11l)
    t |> equal(length(m->cache_list()), 0, "in place")
    var inscope turn_said <- reply(m, 4l, long_length(turn) - next.cached, 12)
    t |> equal(turn_said, turn_says, "the next turn")
    // nothing of a stream that asked for it, or of a cleared cache
    m->end(4l, StreamEnd(keep = true))
    t |> equal(opens(m, 5l, turn, true).cached, 0l)
    m->end(5l, StreamEnd())
    t |> equal(m->cache_clear().parked, 1l)
    t |> equal(m->cached_len(turn), 0l)
    // more finished streams than slots: the oldest makes room
    for (i in range64(9l)) {
        var inscope mine <- [for (k in range64(40l)); 1000l + i * 100l + k]
        opens(m, 10l + i, mine)
        var inscope asks <- [PrefillAsk(id = 10l + i, rows = 40l)]
        m->prefill(asks)
        m->end(10l + i, StreamEnd(keep = true, head = "{i}"))
    }
    var inscope left <- [for (c in m->cache_list()); c.preview]
    sort(left)
    t |> equal(left, ["1", "2", "3", "4", "5", "6", "7", "8"])
    m->drop_all()
    t |> equal(length(m->cache_list()), 0)
}

[test(description = "eight streams of 4096 tokens say what each says alone, in any windows, whoever picks their tokens, after a step nobody takes and from the rows others have or left", timeout = 240)]
def test_eight_streams(t : T?) {
    ask_model(t, MODEL, EIGHT, [
        ("together they say what each says alone, whatever the prefill window and whoever picks the tokens, the GPU or the host, and the first names Paris", @@in_any_windows),
        ("streams that sample say the same whether the device picks a row's largest logits out or the host reads them all: alone, among greedy streams and unlimited ones, under penalties, and where the largest do not settle it", @@sampled),
        ("a step sent ahead that nobody takes leaves no trace: a stream fed another token than its pick, one that loses its neighbour and one that joins say what they say alone", @@a_step_nobody_takes),
        ("a prompt starts from the rows another stream has or left, and says what it says without them", @@started_from_rows)])
}

[test(description = "a file in Q4_K_M says what each of eight streams says alone, whatever the windows", timeout = 120)]
def test_another_format(t : T?) {
    ask_model(t, MODEL_K, EIGHT, [("together they say what each says alone, whatever the prefill window and whoever picks the tokens, the GPU or the host, and the first names Paris", @@in_any_windows)])
}

def private by_simdgroups(t : T?; var m : LlmModel?; words : ModelText) {
    t |> equal(unsafe(reinterpret<LlamaMetal?>(m)).back, AttnSplitBackEnd.simdgroup, "the attention whose race the matrix unit lost")
    t |> equal(metal_tensor_raced(step_tile_crown(KqFmt.q8, 32l)), tune_policy_keeps_crowns(tune_policy_env()), "a load runs the races of a step's rows the tune file lacks")
    in_any_windows(t, m, words)
}

[test(description = "where the matrix unit's attention lost its race the family attends by simdgroups, a load runs the races of a step's rows the tune file lacks, and eight streams say what each says alone, whatever the windows", timeout = 120)]
def test_lost_attention(t : T?) {
    let crowns = get_metal_tensor_crowns()
    pin_metal_tensor_crowns("mulmm_q8,-{attn_flash_crown(KVDtype.f16, 64l)}")
    ask_model(t, MODEL, EIGHT, [("they say it by the simdgroups' attention", @@by_simdgroups)])
    unpin_metal_tensor_crowns()
    set_metal_tensor_crowns(crowns)
}

//! four streams' step goes in one tile of a window's, which writes thirty-two rows
def private four_in_a_tile(t : T?; var m : LlmModel?; words : ModelText) {
    let own = unsafe(reinterpret<LlamaMetal?>(m))
    t |> equal(own.plan.streams, 4l)
    t |> equal(own.step_rows, METAL_STEP_ROWS, "the rows a step has room for")
    var inscope prompts <- [for (i in range(4)); encode_(words, PROMPTS[i])]
    var inscope said <- greedy(m, prompts, 12l, 2048l)
    for (p, x, i in prompts, said, count()) {
        var inscope alone <- greedy(m, [clone_to_move(p)], 12l, 2048l)
        t |> equal(x, alone[0], "stream {i} of four")
    }
}

[test(description = "where a window's tile won the races of a step's few rows, a load that is not told how many streams there are has the room that tile writes, and four streams say what each says alone", timeout = 120)]
def test_few_in_a_tile(t : T?) {
    apply_box_profile_runtime()
    let crowns = get_metal_tensor_crowns()
    pin_metal_tensor_crowns(crowns)
    for (rows in range64(3l, ROWS_A_PASS + 1l)) {
        hold_metal_tensor_race(step_tile_crown(KqFmt.q8, StepRace(rows = rows, window = true)), true)
    }
    ask_model(t, MODEL, LlmSettings(home = "metal", ctx = 512l), [("four streams in one tile", @@four_in_a_tile)])
    unpin_metal_tensor_crowns()
    set_metal_tensor_crowns(crowns)
}

//! twelve tokens of each: for the thirteenth behind `PROMPTS[1]` two are as likely to the last digits, whoever reads the prompt with it
def private many_as_eight(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope eight <- [for (p in PROMPTS); encode_(words, p)]
    var inscope want <- greedy(m, eight, 12l, 2048l)
    for (many in [20, 35]) {
        var inscope all <- [for (i in range(many)); clone_to_move(eight[(i * 3) % 8])]
        var inscope said <- greedy(m, all, 12l, 2048l)
        for (x, i in said, count()) {
            t |> equal(x, want[(i * 3) % 8], "stream {i} of {many}")
        }
    }
}

//! twenty streams drawn from the largest logits the GPU picks out say what they say drawn from whole rows, and their steps go ahead of the asking
def private twenty_drawn(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompts <- [for (i in range(20)); encode_(words, PROMPTS[(i * 3) % 8])]
    let chat = SamplingParams(temp = 0.7, top_k = 20l, top_p = 0.95, min_p = 0.3)
    set_select_landing(false)
    var inscope want <- replies(m, prompts, 12l, 2048l, [chat])
    set_select_landing(true)
    let served = sel_served()
    let ahead = m->stats().steps_ahead
    var inscope said <- replies(m, prompts, 12l, 2048l, [chat])
    t |> success(sel_served() - served >= 20l * 9l, "{sel_served() - served} tokens drawn from the largest logits")
    t |> success(m->stats().steps_ahead - ahead >= 9l, "{m->stats().steps_ahead - ahead} steps went ahead")
    for (x, y, i in said, want, count()) {
        t |> equal(x, y, "stream {i} of twenty")
    }
}

//! `prompts` end in one pass, and each says what `want` has
def private read_in_one_pass(t : T?; var m : LlmModel?; prompts, want : array<array<int64>>; what : string) {
    var inscope said <- greedy(m, prompts, 12l, 128l)
    t |> equal(length(unsafe(reinterpret<LlamaMetal?>(m)).segs), length(prompts), "every prompt ends in one pass")
    for (x, y, i in said, want, count()) {
        t |> equal(x, y, "prompt {i}, {what}")
    }
}

//! a pass that ends thirty-one prompts, whose attention goes all at once or, with room for no more partial sums, five streams at a time: each says what it
//! says among eight
def private thirty_one_prompts(t : T?; var m : LlmModel?; words : ModelText) {
    var own = unsafe(reinterpret<LlamaMetal?>(m))
    var inscope tale <- encode_(words, TALE, false)
    var inscope prompts <- [for (i in range64(31l)); told(tale, 280l, i)]
    var inscope want : array<array<int64>>
    want |> reserve(31)
    for (first in [0, 8, 16, 24]) {
        var inscope eight <- [for (i in range(first, min(first + 8, 31))); clone_to_move(prompts[i])]
        var inscope said <- greedy(m, eight, 12l, 128l)
        want |> push_clone_from(said)
    }
    read_in_one_pass(t, m, prompts, want, "all at once")
    let room = own.w.part_bytes
    let part = own.partial_bytes(own.segs[0])
    t |> success(part > 0ul && 31ul * part <= room, "each has partial sums, {part} bytes, and there is room for all")
    own.w.part_bytes = 5ul * part
    read_in_one_pass(t, m, prompts, want, "five at a time")
    own.w.part_bytes = room
}

[test(description = "twenty streams in one step and thirty-five, more than a step takes, say what each says among eight, and so do thirty-one whose prompts end in one pass, and twenty drawn by a sampler what they say drawn from whole rows, their steps sent ahead of the asking", timeout = 120)]
def test_many_streams(t : T?) {
    ask_model(t, MODEL, LlmSettings(home = "metal", ctx = 512l, streams = 35l), [("each says what it says among eight", @@many_as_eight), ("twenty drawn by a sampler", @@twenty_drawn),
        ("thirty-one prompts read in one pass, their attention at once and in turns", @@thirty_one_prompts)])
}

def private far_into_a_context(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope tale <- encode_(words, TALE, false)
    for (n, streams in [9000l, 1000l], [1l, 4l]) {
        var inscope far <- [for (s in range64(streams)); told(tale, n, s * 9l)]       // each 9 tokens further on: streams with one opening would wait for the first
        var inscope on <- greedy(m, far, 40l, 4096l)
        for (x, s in on, count()) {
            t |> equal(x, told(tale, 40l, n + int64(s) * 9l), "{streams} streams past {n} tokens, stream {s}")
        }
    }
}

[test(description = "a tale told over and over goes on right past nine thousand tokens of context, and so do four of a thousand prefilled in one call", timeout = 120)]
def test_long_context(t : T?) {
    ask_model(t, MODEL, LlmSettings(home = "metal", ctx = 10240l, streams = 4l), [("past nine thousand tokens, and four past a thousand", @@far_into_a_context)])
}

def private lost_and_back(t : T?; var m : LlmModel?; words : ModelText) {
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
    opens(m, 1l, first)
    t |> equal(reply(m, 1l, long_length(first), 12), first_says)
    m->end(1l, StreamEnd(keep = true, head = "first"))
    t |> equal(m->stats().cache_pages, 0l, "nothing is filed while the slot has it")
    t |> equal(opens(m, 2l, apart).cached, 0l)
    t |> equal(reply(m, 2l, long_length(apart), 12), apart_says, "in the slot of the one that is filed")
    m->end(2l, StreamEnd())
    t |> equal(m->stats().cache_pages, 2l)
    t |> success(m->cached_len(other) >= common, "the shared opening")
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

[test(description = "a conversation that lost the one slot there is comes back from the extra cache and says what it says fresh, as does another on its opening", timeout = 120)]
def test_extra_cache(t : T?) {
    ask_model(t, MODEL, LlmSettings(home = "metal", ctx = 1024l, streams = 1l, extra_tokens = 2048l), [("lost and back", @@lost_and_back)])
}

[test(description = "the family refuses, with a reason, a home, a mode, a drafter, a cache's format, a file and a GPU it does not serve, and a DASLLAMA_DRAFT_ROWS that names no token ids")]
def test_refusals(t : T?) {
    var family = find_llm_family("llama")
    t |> success(find(family->refuses(MODEL, LlmSettings(home = "cpu")), "cpu") >= 0, "a home")
    t |> success(find(family->refuses(MODEL, LlmSettings(home = "metal", mode = "hybrid")), "hybrid") >= 0, "a mode")
    for (how in [LlmSettings(home = "metal", drafter = "d.gguf"), LlmSettings(home = "metal", must_draft = true)]) {
        t |> success(find(family->refuses(MODEL, how), "drafts nothing") >= 0, "a drafter '{how.drafter}', must draft {how.must_draft}")
    }
    t |> success(find(family->refuses(MODEL, LlmSettings(home = "metal", tower = "eye.gguf")), "no pictures") >= 0, "a tower")
    t |> equal(find(family->refuses(MODEL, LlmSettings(home = "metal", drafts = 2l)), "drafts nothing"), -1, "two at the most is no more than there is")
    for (kv in [KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4]) {
        t |> success(find(family->refuses(MODEL, LlmSettings(home = "metal", kv = kv)), "not as {kv}") >= 0, "a cache of {kv}")
    }
    t |> success(find(family->refuses("no_such.gguf", LlmSettings(home = "metal")), "no_such.gguf") >= 0, "a file")
    with_draft_rows_said("0") {
        t |> success(family->refuses(MODEL, LlmSettings(home = "metal")) |> starts_with("DASLLAMA_DRAFT_ROWS=0 "), "ids a draft cannot be picked from")
    }
    let crowns = get_metal_tensor_crowns()
    pin_metal_tensor_crowns("mulmm_bf16")
    t |> success(find(family->refuses(MODEL, LlmSettings(home = "metal")), "no matrix unit") >= 0, "a GPU whose race of the Q8_0 tiles its simdgroup ones won")
    unpin_metal_tensor_crowns()
    set_metal_tensor_crowns(crowns)
}

[test(description = "a file whose heads are of a size the kernels do not have is refused, with the sizes they have")]
def test_made_file_refused(t : T?) {
    let made = path_join(test_temp_dir(), "made_heads.gguf")
    var inscope tensors <- made_tensors()
    tensors |> pop()
    write_file(t, made, tensors, MadeKeys())
    var inscope f <- open_llama(made, false)
    t |> equal(refuse_llama_metal(f), "a head of 16 values: 64 and 128 are served")
    unmap(f.weights)
}
