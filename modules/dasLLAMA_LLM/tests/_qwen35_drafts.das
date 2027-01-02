options gen2
options _dasllama_internal = true

module _qwen35_drafts shared public

require _qwen35_rig public
require _made_dflash public
require _made_tower
require dasllama/dasllama_gpu_knee   // the draft cut's setting
require dasllama/dasllama_gguf
require dasllama/dasllama_math   // with_dasllama_jobque_
require dasllama/dasllama_prefix   // context_weights_mark
require dasllama/dasllama_weight_file
require qwen35/qwen35_card
require qwen35/qwen35_dflash public
require qwen35/qwen35_file public
require daslib/jobque_boost
require daslib/linq   // sequence_equal
require daslib/math_bits

// What a card says to Qwen3.5 0.8B where tokens are drafted, by a drafting head of the model's own or by a block drafter in its place. A
// stream asked for one token a call takes plain steps, and asked for more it takes rounds: what it says is the same, on CUDA and Vulkan all
// but a few near ties. Each function here is one model loaded, or a few where the settings are what is asked about.

let DRAFTING = path_join(MODELS, "Qwen3.5-0.8B-MTP-Q8_0.gguf")
let STORY = "Mira kept seven goats on a hill above the harbour, and each goat wore a bell of a different metal. The smith Oren had cast them in the winter the lake froze, trading them for cheese and for one old map. "
let CODE = "def quicksort(a):\n    \"\"\"sorts a list\"\"\"\n"
let DAYS = "Monday, Tuesday, Wednesday, Thursday, Friday, Saturday, Sunday, Monday, Tuesday, Wednesday,"
let OVER_AND_OVER = "ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha ha"
// each goes on in one way alone: no kernel's rounding changes what is drawn
let private SURE = ["1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12,", "a b c d e f g a b c d e f g a b c d e f g a b c", "100, 99, 98, 97, 96, 95, 94, 93,"]

struct Said {
    toks : array<int64>
    why : string
    most : int64                //! the tokens of the longest answer
    drafted : int64
    accepted : int64
    highest : int64             //! the highest id of a draft that stood
    rng : int4                  //! where its random numbers stand after the last
    under : float               //! the farthest a token of `forced` lay under the step's own pick, where the host has the logits
}

//! what stream `id`, or its checkpoint after `at` tokens, left on the card to go on from
def private left_by(m : LlmModel?; id : int64; at : int64 = -1l) : array<array<float>> {
    let slot = g_home->slot_of(m, id)
    var save = -1l
    for (c, i in slot.saves, range64(long_length(slot.saves))) {
        save = c.at == at ? i : save
    }
    verify(at < 0l || save >= 0l, "no checkpoint there")
    return <- g_home->goes_on_from(m, id, save)
}

//! how many rows the block drafter has for a stream
def private rows_seen(m : LlmModel?; id : int64) : int64 {
    let span = g_home->drafter_rows(m, id)
    return span.y - span.x
}

//! what stream `id` says next, `n` tokens of it or up to a refusal, `feed` its last token (-1 = its prompt was all) and `a_call` the
//! most asked for at once; stream `twin` (-1 = none) goes along with it. Steps go on from the tokens of `forced` where it has any, in
//! place of the stream's own
def private says(var m : LlmModel?; id, feed, n, a_call : int64; twin : int64 = -1l; forced : array<int64> = array<int64>()) : Said {
    var said = Said()
    var inscope asks <- [DecodeAsk(id = id, feed = feed)]
    if (twin >= 0l) {
        asks |> push(DecodeAsk(id = twin, feed = feed))
    }
    var inscope answers : array<DecodeAnswer>
    while (empty(said.why) && long_length(said.toks) < n) {
        asks[0].max_tokens = min(a_call, n - long_length(said.toks))
        m->decode(asks, answers)
        let got & = unsafe(answers[0])
        break if (empty(got.toks) && empty(got.why))        // the constraint admits none
        said.toks |> push_from(got.toks)
        said.why = got.why
        said.most = max(said.most, long_length(got.toks))
        said.drafted += got.drafted
        said.accepted += got.accepted
        for (r in range64(got.accepted)) {
            said.highest = max(said.highest, got.toks[r])
        }
        if (!empty(forced) && got.toks[0] != forced[long_length(said.toks) - 1l]) {
            let row & = unsafe(g_home->slot_of(m, id).s.logits)
            said.under = max(said.under, row[got.toks[0]] - row[forced[long_length(said.toks) - 1l]])
        }
        if (!empty(said.toks)) {
            for (ask in asks) {
                ask.feed = empty(forced) ? said.toks |> back() : forced[long_length(said.toks) - 1l]
            }
        }
    }
    let slot = g_home->slot_of(m, id)
    said.rng = slot != null ? slot.s.rng : int4()
    return <- said
}

//! opens stream `id` on `prompt` and reads what the cache has none of, `mark` a checkpoint's row where that is above 0; how many rows it had
def private opens(var m : LlmModel?; id : int64; prompt : array<int64>; how : SamplingParams = SamplingParams(); mark : int64 = 0l) : int64 {
    var ask = StreamAsk(id = id, sampler = how, seed = 7)
    ask.prompt := prompt
    let had = m->begin(ask).cached
    var at = had
    if (mark > had) {
        var inscope kept <- [PrefillAsk(id = id, rows = mark - had, keep_at <- [KeepAt(at = mark, opening = true)])]
        m->prefill(kept)
        at = mark
    }
    var inscope rows <- [PrefillAsk(id = id, rows = long_length(prompt) - at)]
    m->prefill(rows)
    return had
}

//! What a stream says in steps (`a_call` 1) or in rounds. On CUDA one row takes kernels that round otherwise than those of several:
//! there the steps are of two streams that say the same
def alone(var m : LlmModel?; prompt : array<int64>; n, a_call : int64; how : SamplingParams = SamplingParams(); mark : int64 = 0l; forced : array<int64> = array<int64>()) : Said {
    let twin = a_call == 1l && m->info().home == "cuda" && m->info().max_streams > 1l ? 1l : -1l
    m->cache_clear()
    opens(m, 0l, prompt, how, mark)
    if (twin >= 0l) {
        opens(m, twin, prompt, how, mark)
    }
    var said <- says(m, 0l, -1l, n, a_call, twin, forced)
    m->end(0l, StreamEnd())
    if (twin >= 0l) {
        m->end(twin, StreamEnd())
    }
    return <- said
}

let private NEAR_TIE_4 = 1.0            //! `near_tie` with a cache of 4 bits, where a last bit that rounds the other way is another of sixteen codes
let private EDGE_ONE_IN = 12l           //! ... and of a reply that is drawn one token in so many may be another, at the edge between two tokens

def private in_4_bits(m : LlmModel?) : bool {
    let kept = m->stats().kept
    return starts_with(kept, "{KVDtype.tq4} ") || starts_with(kept, "{KVDtype.nvfp4} ")
}

//! `said`, a reply to `prompt` drafted in rounds, is what steps say, `plain`. A card's rounds scan a deltanet's rows together, which rounds
//! otherwise than a step does: there, and with a cache of 4 bits, it is token by token what a step says after the tokens ahead of it, near ties aside
def private as_steps_say(t : T?; var m : LlmModel?; prompt, said, plain : array<int64>; what : string; how : SamplingParams = SamplingParams()) {
    let coarse = in_4_bits(m)
    let near = coarse ? NEAR_TIE_4 : g_home->near_tie()
    if ((m->info().home == "metal" && !coarse) || sequence_equal(said, plain)) {
        t |> equal(said, plain, what)
        return
    }
    t |> equal(long_length(said), long_length(plain), what)
    let best = sampler_is_argmax(how)
    let by_host = SamplingParams(presence_penalty = 1.0e-6)     // too small to change a word: the host has the logits then
    var inscope steps <- alone(m, prompt, long_length(said), 1l, best ? by_host : how, 0l, said)
    var differ = long_length(said) - long_length(steps.toks)
    t |> equal(best ? differ : 0l, 0l, what)
    for (tok, step in said, steps.toks) {
        differ += tok == step ? 0l : 1l
    }
    if (best) {
        t |> success(steps.under < near, "{what}: {differ} of {long_length(said)} tokens are others than a step says, one {steps.under} under its pick")
    } else {
        t |> success(differ * EDGE_ONE_IN <= long_length(said), "{what}: {differ} of {long_length(said)} tokens are others than a step draws")
    }
}

//! `prompt` answered in steps and in rounds, `n` tokens as `as_steps_say` holds them to; `fewest` drafts are to stand (-1 = more than one token in six), the longest
//! answer is to have `most` tokens or more, and none more than `cap`; the tokens of the longest
def private both_say(t : T?; var m : LlmModel?; words : ModelText; prompt : array<int64>; n : int64; how : SamplingParams; what : string; most : int64 = 4l; cap : int64 = 4l; fewest : int64 = -1l) : int64 {
    var inscope plain <- alone(m, prompt, n, 1l, how)
    var inscope rounds <- alone(m, prompt, n, 16l, how)
    as_steps_say(t, m, prompt, rounds.toks, plain.toks, "{what}: '{decode_(words, rounds.toks)}'", how)
    t |> equal(rounds.rng, plain.rng, "{what}: a random number a token drawn")
    t |> equal([plain.drafted, plain.most], [0l, 1l], "{what}: one token a call drafts nothing")
    let enough = fewest < 0l ? rounds.accepted > n / 6l : rounds.accepted >= fewest
    t |> success(enough && rounds.drafted > 0l && rounds.accepted <= rounds.drafted && rounds.most >= most && rounds.most <= cap, "{what}: {rounds.accepted} of {rounds.drafted} accepted, {rounds.most} at most in an answer")
    return rounds.most
}

//! opens a stream on each of `prompts`, their ids in order, drawn from as `hows` says where it does, and reads them all in one window
def private opens_all(var m : LlmModel?; prompts : array<array<int64>>; hows : array<SamplingParams> = array<SamplingParams>()) {
    m->cache_clear()
    var inscope asks : array<PrefillAsk>
    for (prompt, i in prompts, count()) {
        var ask = StreamAsk(id = int64(i), sampler = i < length(hows) ? hows[i] : SamplingParams(), seed = 7)
        ask.prompt := prompt
        m->begin(ask)
        asks |> emplace(PrefillAsk(id = int64(i), rows = long_length(prompt)))
    }
    m->prefill(asks)
}

def private ends_all(var m : LlmModel?; prompts : array<array<int64>>) {
    for (i in range64(long_length(prompts))) {
        m->end(i, StreamEnd())
    }
}

//! What streams 0, 1, .. say in calls that ask for all of them at once: `lens` tokens each, `a_call` at most in a call. One that has
//! all of its own is asked for no more
def private say_together(var m : LlmModel?; lens, a_call : array<int64>) : array<Said> {
    var said : array<Said>
    said |> resize(length(lens))
    var inscope answers : array<DecodeAnswer>
    while (true) {
        var inscope asks <- [for (own, n, cap, i in said, lens, a_call, count());
            DecodeAsk(id = int64(i), feed = empty(own.toks) ? -1l : own.toks |> back(), max_tokens = min(cap, n - long_length(own.toks)));
            where empty(own.why) && long_length(own.toks) < n]
        break if (empty(asks))
        m->decode(asks, answers)
        for (ans in answers) {
            var own & = unsafe(said[ans.id])
            own.toks |> push_from(ans.toks)
            own.why = ans.why
            own.most = max(own.most, long_length(ans.toks))
            own.drafted += ans.drafted
            own.accepted += ans.accepted
        }
    }
    return <- said
}

//! `prompts` read in one window and answered together in steps, then in rounds of several streams, `a_call` tokens at most of each in
//! a call: they are to say the same, and to go on the same alone
def together_as_steps(t : T?; var m : LlmModel?; prompts : array<array<int64>>; lens, a_call : array<int64>; what : string; hows : array<SamplingParams> = array<SamplingParams>()) : array<Said> {
    opens_all(m, prompts, hows)
    var inscope ones <- [for (_ in lens); 1l]
    var inscope more <- [for (n in lens); n + 12l]
    var inscope want <- say_together(m, more, ones)
    ends_all(m, prompts)
    opens_all(m, prompts, hows)
    var said <- say_together(m, lens, a_call)
    var inscope whole : array<array<int64>>
    for (own, i in said, count()) {
        var inscope on <- says(m, int64(i), own.toks |> back(), 12l, 16l)
        var inscope all := own.toks
        all |> push_from(on.toks)
        whole |> emplace(all)
    }
    ends_all(m, prompts)
    for (all, plain, prompt, i in whole, want, prompts, count()) {
        let how = i < length(hows) ? hows[i] : SamplingParams()
        as_steps_say(t, m, prompt, all, plain.toks, "{what}: stream {i} of {length(prompts)}", how)
    }
    return <- said
}

def private bytes_of(path : string) : array<uint8> {
    var bytes <- [for (_ in range64(int64(stat(path).size))); 0u8]
    fopen(path, "rb") $(f) {
        long_fread(f, bytes)
    }
    return <- bytes
}

// ===== the drafting head =====

def private what_steps_say(t : T?; var m : LlmModel?; words : ModelText) {
    t |> success(m->info().speculates)
    for (text in [STORY, CODE, DAYS]) {
        var inscope prompt <- encode_(words, text)
        both_say(t, m, words, prompt, 120l, SamplingParams(), "greedy")
    }
    for (how, what in [SamplingParams(temp = 1.2, top_k = 20l, top_p = 0.95, min_p = 0.3), SamplingParams(temp = 0.5), SamplingParams(temp = 0.7, min_p = 0.05, presence_penalty = 0.01)],
            ["the largest logits", "a whole row", "a penalty"]) {
        for (text in SURE) {
            var inscope prompt <- encode_(words, text)
            both_say(t, m, words, prompt, 40l, how, what)
        }
    }
    for (how in [SamplingParams(penalty = 1.3), SamplingParams(presence_penalty = 1.5, frequency_penalty = 0.5)]) {
        var longest = 0l            // of the three replies: one alone may never have two drafts stand
        for (text in [STORY, CODE, DAYS]) {
            var inscope prompt <- encode_(words, text)
            longest = max(longest, both_say(t, m, words, prompt, 60l, how, "what was said counts against a token", 2l))
        }
        t |> success(longest >= 3l, "what was said counts against a token: {longest} at most in an answer")
    }
}

def private beside_a_neighbour(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope first <- encode_(words, STORY)
    var inscope second <- encode_(words, CODE)
    var inscope want <- alone(m, first, 150l, 1l)
    var inscope want_second <- alone(m, second, 60l, 1l)
    opens(m, 1l, first)
    var inscope said <- says(m, 1l, -1l, 30l, 16l)
    var inscope joined_replies : array<array<int64>>
    joined_replies |> reserve(2)
    for (_ in range(2)) {
        opens(m, 2l, second)            // the first stream's last round is not folded yet
        var inscope joined <- says(m, 2l, -1l, 1l, 1l)
        var inscope asks <- [DecodeAsk(id = 1l, feed = said.toks |> back()), DecodeAsk(id = 2l, feed = joined.toks |> back())]
        var inscope answers : array<DecodeAnswer>
        for (_step in range(9)) {
            m->decode(asks, answers)
            t |> equal([for (a in answers); long_length(a.toks) + a.drafted], [1l, 1l], "two streams take a step")
            said.toks |> push_from(answers[0].toks)
            joined.toks |> push_from(answers[1].toks)
            asks[0].feed = said.toks |> back()
            asks[1].feed = joined.toks |> back()
        }
        // each has a round while the other waits
        var inscope more <- says(m, 2l, joined.toks |> back(), 20l, 16l)
        joined.toks |> push_from(more.toks)
        t |> success(more.accepted > 0l)
        var inscope on <- says(m, 1l, said.toks |> back(), 20l, 16l)
        said.toks |> push_from(on.toks)
        t |> success(on.accepted > 0l)
        joined_replies |> push_clone(joined.toks)
        m->end(2l, StreamEnd())
    }
    m->end(1l, StreamEnd())
    for (joined in joined_replies) {
        as_steps_say(t, m, second, joined, subarray(want_second.toks, range64(long_length(joined))), "the one that joined")
    }
    as_steps_say(t, m, first, said.toks, subarray(want.toks, range64(long_length(said.toks))), "the one that was there")
}

//! what stream 0 says to `prompt` up to `stop`, in rounds; it stays open
def private says_to(var m : LlmModel?; prompt : array<int64>; stop : int64) : array<int64> {
    m->cache_clear()
    var ask = StreamAsk(id = 0l, stop_ids <- [stop])
    ask.prompt := prompt
    m->begin(ask)
    var inscope rows <- [PrefillAsk(id = 0l, rows = long_length(prompt))]
    m->prefill(rows)
    var said : array<int64>
    var inscope asks <- [DecodeAsk(id = 0l, max_tokens = 16l)]
    var inscope answers : array<DecodeAnswer>
    while (!has_value(said, stop) && long_length(said) < 40l) {
        m->decode(asks, answers)
        said |> push_from(answers[0].toks)
        asks[0].feed = said |> back()
    }
    return <- said
}

def private stops_among_drafts(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompt <- encode_(words, CODE)
    var inscope plain <- alone(m, prompt, 40l, 1l)
    var stopped = false
    for (stop, stop_at in plain.toks, range64(long_length(plain.toks))) {
        continue if (stopped || stop_at < 6l || find_index(plain.toks, stop) < int(stop_at))
        var inscope said <- says_to(m, prompt, stop)
        t |> success(long_length(said) <= stop_at + 2l, "{long_length(said)} tokens, {stop_at} ahead of the stop")
        t |> equal(said, [for (x, _i in plain.toks, range64(long_length(said))); x])
        stopped = long_length(said) == stop_at + 2l     // the stop was a draft that stood
        m->end(0l, StreamEnd(keep = true, head = "stopped"))
        continue if (!stopped)
        var inscope turn := prompt
        turn |> push_from([for (x, _i in said, range64(stop_at + 1l)); x])
        let fed = long_length(turn)
        turn |> push_from(encode_(words, "\n\nassert quicksort([3, 1, 2]) ==", false))
        t |> equal(opens(m, 1l, turn), fed, "the next turn has the stop and nothing past it")
        var inscope on <- says(m, 1l, -1l, 30l, 16l)
        m->end(1l, StreamEnd())
        var inscope want <- alone(m, turn, 30l, 1l)
        t |> equal(on.toks, want.toks, "the next turn")
    }
    t |> success(stopped, "a stop among a round's drafts")
}

//! streams 0, 1, .. on `prompts`, read in calls that end at each of a stream's `marks`, or whole in one call, with a checkpoint at each: what
//! each checkpoint is gone on from
def private leaves_at(var m : LlmModel?; prompts, marks : array<array<int64>>; at_each : bool) : array<array<array<float>>> {
    var left : array<array<array<float>>>
    m->cache_clear()
    for (prompt, id in prompts, range64(long_length(prompts))) {
        var ask = StreamAsk(id = id, no_cache = true)
        ask.prompt := prompt
        m->begin(ask)
    }
    if (at_each) {
        for (own, id in marks, range64(long_length(marks))) {
            var from = 0l
            for (at in own) {
                var inscope part <- [PrefillAsk(id = id, rows = at - from, keep_at <- [KeepAt(at = at)])]
                m->prefill(part)
                from = at
            }
        }
    } else {
        var inscope whole <- [for (prompt, own, id in prompts, marks, range64(long_length(marks))); PrefillAsk(id = id, rows = long_length(prompt), keep_at <- [for (at in own); KeepAt(at = at)])]
        m->prefill(whole)
    }
    for (own, id in marks, range64(long_length(marks))) {
        left |> reserve(length(left) + length(own))
        for (at in own) {
            left |> emplace(left_by(m, id, at))
        }
    }
    ends_all(m, prompts)
    return <- left
}

def private checkpoints_in_one_window(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompts <- [encode_(words, STORY), encode_(words, "{CODE}{DAYS}")]
    let marks <- [[11l, 13l, 40l], [20l]]
    var inscope want <- leaves_at(m, prompts, marks, true)
    var inscope others <- [clone_to_move(prompts[1]), clone_to_move(prompts[0])]
    leaves_at(m, others, [[5l, 9l, 12l, 15l], [6l, 10l, 14l, 18l]], true)        // over every place the first ones took
    var inscope left <- leaves_at(m, prompts, marks, false)
    for (had, stands, mark in left, want, count()) {
        for (x, y, other, what in had, stands, want[(mark + 1) % length(want)], GOES_ON) {
            let off = apart(x, y)
            t |> success(off < 0.1 && off < apart(x, other) * 0.5, "checkpoint {mark}, {what}: {off} apart, {apart(x, other)} from the next one's")
        }
    }
}

//! `prompt` answered in rounds of `streams`: the first one's tokens, how many there were after each round, and what each left of it on the card
def private rounds_leave(var m : LlmModel?; prompt : array<int64>; streams : int64; var said, ends : array<int64>; var left : array<array<array<float>>>; var none, some : int64&) {
    var inscope answers : array<DecodeAnswer>
    var inscope asks <- [for (id in range64(streams)); DecodeAsk(id = id, feed = -1l, max_tokens = 16l)]
    m->cache_clear()
    for (ask in asks) {
        var inscope own <- [for (i in range64(long_length(prompt) - ask.id)); prompt[i]]      // the second a token shorter: it says something else
        opens(m, ask.id, own, SamplingParams(temp = 1.2))       // greedy, some draft of every round stands
    }
    while (long_length(said) < 60l) {
        m->decode(asks, answers)
        none += answers[0].drafted > 0l && answers[0].accepted == 0l ? 1l : 0l
        some += answers[0].accepted > 0l ? 1l : 0l
        said |> push_from(answers[0].toks)
        ends |> push(long_length(said))
        left |> emplace(left_by(m, 0l))
        for (ask, answer in asks, answers) {
            ask.feed = answer.toks |> back()
        }
    }
    for (ask in asks) {
        m->end(ask.id, StreamEnd())
    }
}

//! ... and the same tokens fed to two streams in steps, a step of one row rounding otherwise: each round is to have left the same
def private steps_leave(t : T?; var m : LlmModel?; prompt, said, ends : array<int64>; left : array<array<array<float>>>) {
    var inscope answers : array<DecodeAnswer>
    var inscope asks <- [for (id in range64(2l)); DecodeAsk(id = id, feed = -1l)]
    m->cache_clear()
    for (ask in asks) {
        opens(m, ask.id, prompt)
    }
    var nth = 0
    for (tok, i in said, count(1)) {
        m->decode(asks, answers)
        if (int64(i) == ends[nth]) {
            var inscope want <- left_by(m, 0l)
            for (had, stands, what in left[nth], want, GOES_ON) {
                let off = apart(had, stands)
                t |> success(off < 0.1, "round {nth}, {what}: {off} apart")
            }
            nth++
        }
        for (ask in asks) {
            ask.feed = tok
        }
    }
    t |> equal(nth, length(ends))
    for (ask in asks) {
        m->end(ask.id, StreamEnd())
    }
}

//! a round, of one stream and of two, leaves on a card that scans its rows together what steps leave after the same tokens, to a tenth
def leave_what_steps_do(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompt <- encode_(words, STORY)
    for (streams in range64(1l, 3l)) {
        var inscope said, ends : array<int64>           // the first stream's tokens, and how many of them there were after each round
        var inscope left : array<array<array<float>>>
        var none, some = 0l                             // the rounds no draft of its stood in, and the others
        rounds_leave(m, prompt, streams, said, ends, left, none, some)
        t |> success(none > 0l && some > 0l, "{streams}: {none} rounds without a draft that stood, {some} with")
        steps_leave(t, m, prompt, said, ends, left)
    }
}

//! `more` = what this home alone is asked
def two_draft(t : T?; more : array<Asked> = array<Asked>()) {
    var inscope all <- [
        ("a stream says with drafts what it says with none, near ties on CUDA and Vulkan aside, greedy and sampled, its next tokens drawn from the largest logits, from whole rows and under penalties", @@what_steps_say),
        ("a stream another one joins and leaves goes from rounds to steps and back and says what it says alone, near ties on CUDA and Vulkan aside, as does the one that joined", @@beside_a_neighbour),
        ("a round past a stop token gives no more than the one behind it, and the next turn goes on from there", @@stops_among_drafts),
        ("the checkpoints two streams leave on the way through one window, some closer together than a convolution reaches back, have what calls that end at each leave, to a tenth: the states, the rows ahead of the next convolutions and the model's last row", @@checkpoints_in_one_window)]
    all |> push_from(more)
    ask_model(t, DRAFTING, LlmSettings(ctx = 4096l, streams = 2l, checkpoints = 4l), all)
}

def private after_one_window(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompts <- [for (text in [STORY, CODE, DAYS, "The"]); encode_(words, text)]
    prompts[3] |> resize(1)
    var inscope lone <- [for (prompt in prompts); alone(m, prompt, 40l, 16l)]
    opens_all(m, prompts)
    var inscope steps : array<array<int64>>
    steps |> resize(length(prompts))
    var inscope asks <- [for (i in range64(4l)); DecodeAsk(id = i, feed = -1l)]
    var inscope answers : array<DecodeAnswer>
    for (_ in range(40)) {
        m->decode(asks, answers)
        for (ask, ans, said in asks, answers, steps) {
            said |> push_from(ans.toks)
            ask.feed = ans.toks |> back()
        }
    }
    ends_all(m, prompts)
    opens_all(m, prompts)
    var stood, stood_alone = 0l
    var inscope in_rounds : array<array<int64>>
    for (want, had, i in steps, lone, count()) {
        var inscope said <- says(m, int64(i), -1l, 40l, 16l)
        in_rounds |> push_clone(said.toks)
        t |> equal(want[0], had.toks[0], "stream {i} begins")
        stood += said.accepted
        stood_alone += had.accepted
    }
    ends_all(m, prompts)
    for (prompt, said, want, i in prompts, in_rounds, steps, count()) {
        as_steps_say(t, m, prompt, said, want, "stream {i}")
    }
    t |> success(stood_alone > 0l && stood * 4l >= stood_alone * 3l, "{stood} drafts stood, {stood_alone} where each was alone")
}

//! how many drafts stood of how many, of streams in rounds together and of the same replies alone
struct private Stood {
    stood : int64
    drafted : int64
    alone : int64
    drafted_alone : int64
}

//! each stream that may draft does; what stood of its drafts is added to `sums`, beside what stood in `lone`, the same replies alone
def private count_stood(t : T?; var sums : Stood; said, lone : array<Said>; a_call : array<int64>; what : string) {
    for (own, one, cap, i in said, lone, a_call, count()) {
        t |> equal(own.drafted > 0l, cap > 1l, "{what}: stream {i} drafts, {own.drafted}")
        continue if (cap <= 1l)
        sums.stood += own.accepted
        sums.drafted += own.drafted
        sums.alone += one.accepted
        sums.drafted_alone += one.drafted
    }
}

//! one reply is too short to tell by: a near tie in a draft moves every round behind it
def private stood_as_alone(t : T?; sums : Stood; home : string) {
    t |> success(sums.stood * sums.drafted_alone * 10l >= sums.alone * sums.drafted * 8l, "{home}: {sums.stood} of {sums.drafted} stood, {sums.alone} of {sums.drafted_alone} alone")
}

def private drafting_together(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompts <- [for (text in [STORY, CODE, DAYS, "The"]); encode_(words, text)]
    prompts[3] |> resize(1)
    let long = [28l, 17l, 28l, 23l]
    var inscope lone <- [for (prompt, len in prompts, long); alone(m, prompt, len, 16l)]        // as long as beside others: a text can be drafted better further on
    var sums : Stood
    for (streams in range(2, 5)) {
        let stood = sums.stood
        var inscope some <- [for (i in range(streams)); clone_to_move(prompts[i])]
        for (single in range(-1, streams)) {
            var inscope a_call <- [for (i in range(streams)); i == single ? 1l : 16l]
            var inscope lens <- [for (i in range(streams)); long[i]]
            var inscope said <- together_as_steps(t, m, some, lens, a_call, "stream {single} takes steps")
            count_stood(t, sums, said, lone, a_call, "{streams} streams, {single} in steps")
        }
        t |> success(sums.stood > stood, "some drafts stand in rounds of {streams}")
    }
    stood_as_alone(t, sums, m->info().home)
    var inscope sure <- [for (i in range(4)); encode_(words, SURE[i % 3])]
    let hows = [SamplingParams(), SamplingParams(temp = 0.5), SamplingParams(temp = 1.2, top_k = 20l, top_p = 0.95, min_p = 0.3), SamplingParams(temp = 0.7, min_p = 0.05, presence_penalty = 0.01)]
    for (first in range(4)) {       // each way to draw at each place of the round
        var inscope turned <- [for (i in range(4)); hows[(first + i) % 4]]
        var inscope said <- together_as_steps(t, m, sure, [28l, 28l, 28l, 28l], [16l, 16l, 16l, 16l], "way {first} first", turned)
        t |> success(!any(said) $(own) => own.accepted == 0l, "all draft: {[for (own in said); own.accepted]} accepted")
    }
}

//! rounds of so many `streams` draft for all of them up to `most` and for none past it, and each says what it says in steps; the tokens the best round
//! of each count kept
def who_drafts(t : T?; var m : LlmModel?; words : ModelText; streams : array<int>; most : int) : array<int64> {
    var kept : array<int64>
    kept |> reserve(length(streams))
    for (n in streams) {
        var inscope prompts <- [for (i in range(n)); encode_(words, [STORY, CODE, DAYS][i % 3])]
        var inscope lens <- [for (_ in range(n)); 24l]        // steps end them all in one call, so none is left to draft alone
        var inscope a_call <- [for (_ in lens); 16l]
        var inscope said <- together_as_steps(t, m, prompts, lens, a_call, "{n} together")
        t |> equal([for (own in said); own.drafted > 0l], [for (_ in said); n <= most], "who of {n} drafts")
        kept |> push(0l)
        for (own in said) {
            kept |> back() = max(kept |> back(), own.most)
        }
    }
    return <- kept
}

def private low_ids_alone(t : T?; var m : LlmModel?; words : ModelText; ids : int64) {
    for (text in [STORY, SURE[0]]) {
        var inscope prompt <- encode_(words, text)
        var inscope plain <- alone(m, prompt, 40l, 1l)
        var inscope rounds <- alone(m, prompt, 40l, 16l)
        t |> equal(rounds.toks, plain.toks)
        t |> success(rounds.accepted > 0l && (text != STORY || (rounds.highest < 256l) == (ids > 0l)), "of {ids}: {rounds.accepted} of {rounds.drafted} accepted, {rounds.highest} the highest")
    }
    var inscope four <- [for (text in [STORY, SURE[0], DAYS, CODE]); encode_(words, text)]
    var inscope said <- together_as_steps(t, m, four, [40l, 31l, 40l, 25l], [16l, 16l, 16l, 16l], "of {ids}, four streams")
    t |> success(!any(said) $(own) => own.drafted == 0l, "of {ids}, all draft: {[for (own in said); own.drafted]}")
}

def four_draft(t : T?) {
    let how = LlmSettings(ctx = 512l, streams = 4l)
    ask_model(t, DRAFTING, how, [
        ("streams whose prompts were read in one window, one of a single token among them, begin as each does alone, go on in rounds one after another and say what they do in steps, near ties on CUDA and Vulkan aside, and as many of their drafts stand", @@after_one_window),
        ("two to four streams asked together for more than a token each all draft, one that is asked for a token beside them does not, and they say what they say in steps, near ties on CUDA and Vulkan aside, drawn from alike or each in its own way; their drafts stand as they do alone", @@drafting_together)])
    for (ids in [256l, 0l]) {           // drafts are picked from the lowest ids alone, or from every one: the load settles which
        with_draft_rows_said(ids > 0l ? "{ids}" : "all") {
            with_model(t, DRAFTING, how) $(var m; words) {
                low_ids_alone(t, m, words, ids)
            }
        }
    }
}

def private all_draft_or_four(t : T?; var m : LlmModel?; words : ModelText) {
    let wide = m->info().home == "cuda"
    let kept <- who_drafts(t, m, words, [4, 5, 8], wide ? 8 : 4)
    t |> success(!wide || (kept[0] > 2l && kept[1] > 2l && kept[2] > 2l), "the most kept by a round: {kept}")
}

//! as many chats as a home's rounds take, of 20, 600 and 2740 tokens: all draft, and each says what it says in steps
def private short_beside_long(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope tale <- encode_(words, STORY)
    let streams = m->info().home == "cuda" ? 8 : 4
    var inscope many <- [for (s in range(streams)); [for (i in range64([20l, 600l, 2740l][s % 3])); tale[i % long_length(tale)]]]
    let lens <- [for (_ in many); 24l]
    let a_call <- [for (_ in many); 16l]
    var inscope said <- together_as_steps(t, m, many, lens, a_call, "short ones beside long ones")
    t |> success(!any(said) $(own) => own.drafted == 0l, "all draft: {[for (own in said); own.drafted]}")
}

//! `more` = what this home alone is asked
def eight_draft(t : T?; more : array<Asked> = array<Asked>()) {
    var inscope all <- [
        ("of four, five and eight streams asked together all draft on CUDA and the four alone on the other homes, and each says what it says in steps, near ties on CUDA and Vulkan aside; on CUDA some round of each count keeps more than a draft", @@all_draft_or_four),
        ("short chats beside chats of thousands of tokens all draft, eight on CUDA and four elsewhere, and each says what it says in steps, near ties on CUDA and Vulkan aside", @@short_beside_long)]
    all |> push_from(more)
    ask_model(t, DRAFTING, LlmSettings(ctx = 4096l, streams = 8l), all)
}

def private nine_of_them(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompts <- [for (i in range(9)); encode_(words, [STORY, CODE, DAYS][i % 3])]
    var inscope lens <- [for (i in range64(9l)); 40l - 3l * i]
    var inscope a_call <- [for (_ in lens); 16l]
    var inscope said <- together_as_steps(t, m, prompts, lens, a_call, "nine that draft")
    t |> success(said[3].drafted > 0l, "the fourth ends while three go on: {[for (own in said); own.drafted]}")
    t |> equal(said[8].drafted, 0l, "the ninth, the first to end")
}

def private three_past_a_step(t : T?; var m : LlmModel?; words : ModelText; step : int) {
    var inscope prompts <- [for (i in range(step + 3)); encode_(words, [STORY, CODE, DAYS][i % 3])]
    var inscope lens <- [for (_ in prompts); 20l]
    var inscope a_call <- [for (_ in lens); 16l]
    var inscope said <- together_as_steps(t, m, prompts, lens, a_call, "{step + 3} that draft")
    t |> equal([for (own in said); own.drafted > 0l], [for (i in range(step + 3)); i >= step], "who drafts")
}

def private all_nineteen(t : T?; var m : LlmModel?; words : ModelText) {
    three_past_a_step(t, m, words, 16)
}

def private all_thirty_five(t : T?; var m : LlmModel?; words : ModelText) {
    three_past_a_step(t, m, words, 32)
}

//! more streams than draft at once, on a home whose step takes thirty-two
def thirty_five_draft(t : T?) {
    ask_model(t, DRAFTING, LlmSettings(ctx = 256l, streams = 35l), [
        ("of nine that all may draft the ones that are left as the others end draft together; each says what it says in steps", @@nine_of_them),
        ("of thirty-five that all may draft the three past a step draft together while those take one, and each says what it says in steps", @@all_thirty_five)])
}

//! ... sixteen
def nineteen_draft(t : T?) {
    ask_model(t, DRAFTING, LlmSettings(ctx = 256l, streams = 19l), [
        ("of nine that all may draft the ones that are left as the others end draft together; each says what it says in steps, near ties aside", @@nine_of_them),
        ("of nineteen that all may draft the three past a card's sixteen draft together while those take a step, and each says what it says in steps", @@all_nineteen)])
}

def private taken_up_after_rounds(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope opening <- encode_(words, STORY)
    let common = long_length(opening)
    var inscope first := opening
    first |> push_from(encode_(words, "One evening Mira", false))
    var inscope other := opening
    other |> push_from(encode_(words, "The smith Oren told her that", false))
    // read in the same two pieces: a prompt read in one rounds otherwise
    var inscope want <- alone(m, first, 60l, 1l, SamplingParams(), common)
    var inscope want_other <- alone(m, other, 40l, 1l, SamplingParams(), common)
    var inscope turn := first
    turn |> push_from(want.toks, encode_(words, " Nobody knew why the road stopped", false))
    var inscope want_turn <- alone(m, turn, 40l, 1l)
    m->cache_clear()
    opens(m, 1l, first, SamplingParams(), common)
    var inscope said <- says(m, 1l, -1l, 30l, 16l)
    t |> equal(opens(m, 2l, other), common, "the shared rows")
    var inscope said_other <- says(m, 2l, -1l, 40l, 16l)
    var inscope rest <- says(m, 1l, said.toks |> back(), 30l, 16l)
    said.toks |> push_from(rest.toks)
    t |> equal(said.toks, want.toks, "the stream it was copied off")
    t |> success(said.accepted > 0l && said_other.accepted > 0l && rest.accepted > 0l)
    m->end(1l, StreamEnd(keep = true, head = "first"))
    m->end(2l, StreamEnd())
    let held = long_length(first) + 59l
    t |> equal(m->cached_len(turn), held, "the prompt and all of the reply that was fed")
    t |> equal(opens(m, 3l, turn), held)
    var inscope said_turn <- says(m, 3l, -1l, 40l, 16l)
    t |> equal(said_turn.toks, want_turn.toks, "the next turn")
    m->end(3l, StreamEnd(keep = true, head = "turn"))
    // two long prompts take both slots, and the conversation goes out to the extra cache
    for (id in [4l, 5l]) {
        var inscope filler <- [for (i in range64(900l)); 1000l + id * 100l + i % 50l]
        opens(m, id, filler)
    }
    for (id in [4l, 5l]) {
        m->end(id, StreamEnd())
    }
    turn |> push_from(want_turn.toks)
    let far = m->cached_len(turn)
    t |> equal(far, long_length(turn) - 1l, "out there with all that was fed")
    turn |> push_from(encode_(words, " And so", false))
    t |> equal(opens(m, 6l, turn), far)
    var inscope back_again <- says(m, 6l, -1l, 30l, 16l)
    m->end(6l, StreamEnd())
    var inscope want_back <- alone(m, turn, 30l, 1l)
    t |> equal(back_again.toks, want_back.toks, "back from the extra cache")
    if (m->info().home == "metal") {
        t |> equal(said_other.toks, want_other.toks, "over a copied opening")
    } else {
        as_steps_say(t, m, other, said_other.toks, want_other.toks, "over a copied opening")
    }
    t |> success(back_again.accepted > 0l)
}

def private saved_right_after_a_round(t : T?; var m : LlmModel?; words : ModelText) {
    in_a_folder(t) $(folder) {
        let path = path_join(folder, "a.ctx")
        let later = path_join(folder, "b.ctx")
        var inscope turn <- encode_(words, STORY)
        m->cache_clear()
        opens(m, 1l, turn)
        var inscope said <- says(m, 1l, -1l, 30l, 16l)
        t |> success(said.accepted > 0l)
        m->end(1l, StreamEnd(keep = true, head = "tale"))
        var inscope saved <- m->context_save(path)
        t |> equal(saved.why, "")
        opens(m, 3l, [for (i in range64(300l)); 1000l + i % 50l])       // a pass of another's folds in what a round leaves owed
        var inscope again <- m->context_save(later)
        t |> equal(again.why, "")
        t |> success(sequence_equal(bytes_of(path), bytes_of(later)), "the file is the same as once another stream was read")
        m->end(3l, StreamEnd())
        m->cache_clear()
        var inscope back <- m->context_restore(path)
        t |> equal(back.why, "")
        turn |> push_from(said.toks)
        let fed = long_length(turn) - 1l
        turn |> push_from(encode_(words, " Nobody knew why the road stopped", false))
        t |> equal(opens(m, 2l, turn), fed, "all that was fed")
        var inscope on <- says(m, 2l, -1l, 40l, 16l)
        m->end(2l, StreamEnd())
        var inscope want <- alone(m, turn, 40l, 1l)
        t |> equal(on.toks, want.toks)
    }
}

def private saved_beside_another(t : T?; var m : LlmModel?; words : ModelText) {
    in_a_folder(t) $(folder) {
        let path = path_join(folder, "a.ctx")
        var inscope prompts <- [encode_(words, OVER_AND_OVER), encode_(words, STORY)]
        opens_all(m, prompts)
        var inscope asks <- [for (id in range64(2l)); DecodeAsk(id = id, feed = -1l, max_tokens = 16l)]
        var inscope answers : array<DecodeAnswer>
        var drafted = 0l
        for (_ in range(4)) {
            m->decode(asks, answers)
            for (ask, answer in asks, answers) {
                ask.feed = answer.toks |> back()
                drafted += answer.drafted
            }
        }
        t |> success(drafted > 0l, "{drafted} drafts")
        m->end(0l, StreamEnd(keep = true, head = "first"))
        var inscope saved <- m->context_save(path)
        t |> equal(saved.why, "")
        m->end(1l, StreamEnd())
        let cut = g_home->cut_of(m)
        fopen(path, "rb") $(f) {
            var inscope kept : KeptContext
            t |> equal(read_context_header(f, path, cut, 1024l, 1l << 40l, kept), "")
            let rows = long_length(kept.rows)
            var inscope planes <- [for (_ in range64(cut.planes * rows * cut.row_bytes)); 0u8]
            long_fread(f, planes)
            for (nth in [cut.planes / 2l - 1l, cut.planes - 1l]) {      // the head's keys lie last of the keys, its values last of the values
                let last = ((nth + 1l) * rows - 1l) * cut.row_bytes
                var here, ahead = 0l
                for (i in range64(cut.row_bytes)) {
                    here += planes[last + i] != 0u8 ? 1l : 0l
                    ahead += planes[last - cut.row_bytes + i] != 0u8 ? 1l : 0l
                }
                t |> equal(here, 0l, "plane {nth}: bytes that are not zero")
                t |> success(ahead > 0l, "plane {nth}: the row ahead is the conversation's")
            }
        }
        m->cache_clear()
    }
}

def drafts_and_the_cache(t : T?) {
    ask_model(t, DRAFTING, LlmSettings(ctx = 1024l, streams = 2l, extra_tokens = 2048l), [
        ("a conversation that went on in rounds is taken up by its next turn, by a stream that shares its opening while it runs, and from the extra cache, and says what it says fresh, near ties on CUDA and Vulkan aside where it was copied while it ran", @@taken_up_after_rounds),
        ("a conversation saved right after a round comes back with every token that round kept, and goes on as if read afresh", @@saved_right_after_a_round),
        ("a conversation whose rounds another stream shared is saved with zeros where the drafting head's rows of its last token would lie, and with rows of its own ahead of them", @@saved_beside_another)])
}

def private loses_the_one_slot(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope turn <- encode_(words, STORY)
    m->cache_clear()
    opens(m, 1l, turn)
    var inscope said <- says(m, 1l, -1l, 30l, 16l)
    t |> success(said.accepted > 0l)
    m->end(1l, StreamEnd(keep = true, head = "tale"))
    opens(m, 2l, [for (i in range64(900l)); 1000l + i % 50l])
    m->end(2l, StreamEnd())
    turn |> push_from(said.toks)
    let fed = long_length(turn) - 1l
    turn |> push_from(encode_(words, " Nobody knew why the road stopped", false))
    t |> equal(opens(m, 3l, turn), fed, "all that was fed")
    var inscope on <- says(m, 3l, -1l, 40l, 16l)
    m->end(3l, StreamEnd())
    var inscope want <- alone(m, turn, 40l, 1l)
    t |> equal(on.toks, want.toks)
}

//! takes `left` tokens, whichever, and none after them
class private Few : TokenConstraint {
    left : int64
    def override admits(_tok : int64) : bool => left > 0l
    def override commit(_tok : int64) : void {
        left--
    }
}

def private under_a_constraint(t : T?; var m : LlmModel?; words : ModelText) {
    for (left in [9l, 10l, 11l]) {
        var inscope turn <- encode_(words, DAYS)
        m->cache_clear()
        var inscope few = TokenConstraintBox(constraint = new Few(left = left))
        var ask = StreamAsk(id = 0l, constraint = few.constraint)
        ask.prompt := turn
        m->begin(ask)
        var inscope rows <- [PrefillAsk(id = 0l, rows = long_length(turn))]
        m->prefill(rows)
        var inscope said <- says(m, 0l, -1l, 40l, 16l)
        m->end(0l, StreamEnd(keep = true, head = "few"))
        t |> equal([long_length(said.toks), said.drafted], [left, 0l], "tokens said and drafted")
        turn |> push_from(said.toks)
        let fed = long_length(turn)
        turn |> push_from(encode_(words, " and so on", false))
        t |> equal(opens(m, 1l, turn), fed, "all that was said, once")
        m->end(1l, StreamEnd())
    }
}

//! the file of a conversation is the same whatever another one left in its slot
def private saved_alone(t : T?; var m : LlmModel?; words : ModelText) {
    in_a_folder(t) $(folder) {
        for (name in ["fresh", "behind"]) {
            if (name == "behind") {
                m->cache_clear()
                opens(m, 2l, [for (i in range64(600l)); 1000l + i % 50l])
                says(m, 2l, -1l, 20l, 16l)
                m->end(2l, StreamEnd())
                m->cache_clear()
            }
            opens(m, 1l, encode_(words, OVER_AND_OVER))        // no reply: its rounds are as long as the drafts of the one before stood, and their sums round otherwise
            m->end(1l, StreamEnd(keep = true, head = "short"))
            var inscope saved <- m->context_save(path_join(folder, name))
            t |> equal(saved.why, "")
            m->cache_clear()
        }
        var inscope fresh <- bytes_of(path_join(folder, "fresh"))
        var inscope behind <- bytes_of(path_join(folder, "behind"))
        t |> equal(long_length(fresh), long_length(behind))
        var other = 0l
        for (a, b in fresh, behind) {
            other += a != b ? 1l : 0l
        }
        t |> equal(other, 0l, "bytes that differ, of {long_length(fresh)}")
    }
}

def one_slot_drafts(t : T?) {
    ask_model(t, DRAFTING, LlmSettings(ctx = 1024l, streams = 1l, extra_tokens = 2048l), [
        ("a conversation whose one slot another takes right after a round comes back from the extra cache and goes on as if read afresh", @@loses_the_one_slot),
        ("a stream under a constraint takes steps however many tokens a call may bring, and where the constraint takes no more each token it said was fed once: the next turn goes on from the last", @@under_a_constraint),
        ("the file of a conversation is the same whatever another one left in its slot: nothing of that one is in it", @@saved_alone)])
}

def private far_in_rounds(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope tale <- encode_(words, STORY)
    let ctx = m->info().ctx
    for (n in [600l, 2740l, ctx - 60l]) {
        var inscope prompt <- [for (i in range64(n)); tale[i % long_length(tale)]]
        var inscope plain <- alone(m, prompt, 100l, 1l)
        var inscope rounds <- alone(m, prompt, 100l, 16l)
        t |> equal(rounds.toks, plain.toks, "past {n} tokens")
        t |> equal(rounds.why, plain.why)
        t |> equal(long_length(rounds.toks), min(100l, ctx - n + 1l))
        t |> success(rounds.accepted > 20l, "past {n} tokens: {rounds.accepted} of {rounds.drafted} accepted")
    }
    var inscope both <- [for (n in [600l, 2740l]); [for (i in range64(n)); tale[i % long_length(tale)]]]
    var inscope said <- together_as_steps(t, m, both, [40l, 40l], [16l, 16l], "a short one beside a long one")
    t |> success(said[0].drafted > 0l && said[1].drafted > 0l, "both draft: {said[0].drafted}, {said[1].drafted}")
}

def private drafts_in_blocks(t : T?; var m : LlmModel?; words : ModelText) {
    for (text in [STORY, DAYS]) {
        both_say(t, m, words, encode_(words, text), 60l, SamplingParams(), m->stats().kept)
    }
}

def private far_in_blocks(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope tale <- encode_(words, STORY)
    var inscope prompt <- [for (i in range64(m->info().ctx - 60l)); tale[i % long_length(tale)]]
    both_say(t, m, words, prompt, 60l, SamplingParams(), "{m->stats().kept}, far")
}

let private BLOCK_FORMATS = [KVDtype.q8_0, KVDtype.tq4, KVDtype.nvfp4]

//! past eight thousand tokens, where another attention reads them, in each format of the cache
def far_rounds(t : T?) {
    var how = LlmSettings(ctx = 8600l, streams = 2l)
    ask_model(t, DRAFTING, how, [("a stream that goes on in rounds says what it says in steps, and the last token its context has room for is its last; so do a short and a long one together", @@far_in_rounds)])
    for (kv in BLOCK_FORMATS) {
        how.kv = kv
        ask_model(t, DRAFTING, how, [("{kv}: drafts stand, and the replies are what steps say, near ties aside", @@drafts_in_blocks), ("{kv}: ... and far into a context", @@far_in_blocks)])
    }
}

def private behind_a_picture(t : T?; var m : LlmModel?; words : ModelText) {
    var large <- ask_of_picture(m, 0l, words, uint3(230u, 20u, 20u), uint3(20u, 200u, 40u), array<int64>(), true, true)
    var inscope whole <- [PrefillAsk(id = 0l, rows = long_length(large.prompt))]
    t |> equal(m->begin(large).state, BeginState.ok)        // one of more windows than the next: its sets are made at the load too
    m->prefill(whole)
    m->end(0l, StreamEnd())
    var inscope heard : array<Said>
    heard |> reserve(3)
    for (a_call, read in [1l, 16l, 1l], [0, 0, 30]) {
        var ask <- ask_of_picture(m, 0l, words, uint3(230u, 20u, 20u), uint3(20u, 200u, 40u), array<int64>())
        ask.prompt |> push_from(encode_(words, SURE[0]), [for (i in range(read)); heard[0].toks[i]])
        let rows = long_length(ask.prompt)
        m->cache_clear()
        t |> equal(m->begin(ask).state, BeginState.ok)
        var inscope asks <- [PrefillAsk(id = 0l, rows = rows)]
        m->prefill(asks)
        heard |> emplace(says(m, 0l, -1l, 60l - int64(read), a_call))
        m->end(0l, StreamEnd())
    }
    t |> equal(heard[1].toks, heard[0].toks, "'{decode_(words, heard[1].toks)}'")
    t |> success(heard[1].accepted * 2l > heard[1].drafted, "{heard[1].accepted} of {heard[1].drafted} stood")
    t |> equal(heard[2].toks, [for (i in range(30, 60)); heard[0].toks[i]], "thirty of them read: '{decode_(words, heard[2].toks)}'")
}

def drafts_behind_a_picture(t : T?) {
    ask_model(t, DRAFTING, LlmSettings(ctx = 2048l, streams = 2l, tower = TOWER), [("the head's rounds say what plain steps say, and as many of their drafts stand as behind words; what steps said, read as a prompt, goes on the same; no picture, a large one before it among them, makes a descriptor set", @@behind_a_picture)])
}

//! a round drafts as many as the settings say and seven at most, and drafts asked of a file that has no head are refused
def drafts_asked_for(t : T?) {
    for (drafts, most in [1l, 9l], [2l, 8l]) {
        with_model(t, DRAFTING, LlmSettings(ctx = 512l, streams = 2l, drafts = drafts)) $(var m; words) {
            var inscope prompt <- encode_(words, DAYS)
            var inscope plain <- alone(m, prompt, 80l, 1l)
            var inscope rounds <- alone(m, prompt, 80l, 16l)
            t |> equal(rounds.toks, plain.toks, "up to {drafts} drafts")
            t |> equal(rounds.most, most, "the longest answer of up to {drafts} drafts")
        }
    }
    return if (!empty(g_home->away()) || !stat(MODEL).is_valid)
    let on = g_home->name()
    t |> equal(g_home->refuses(MODEL, LlmSettings(home = on, drafts = 2l)), "", "two at the most is no more than there is")
    t |> success(find(g_home->refuses(MODEL, LlmSettings(home = on, must_draft = true)), "no drafting head") >= 0, "drafts asked for")
    t |> success(find(g_home->refuses(MODEL, LlmSettings(home = on, drafter = MODEL)), "{base_name(MODEL)} has no drafting head") >= 0, "a file with no head named as one")
}

//! the drafting head of the file at `from` as a file of its own at `to`, but for its tensors named as `without`
def private cut_head(t : T?; from, to, without : string) {
    var inscope b : array<uint8>
    var inscope f : WeightFile
    let why = read_gguf(f, from) $(var r, _head) {
        var inscope own <- [for (x in r.meta.tensors); clone_to_move(x); where x.name |> starts_with("blk.24.") && (empty(without) || find(x.name, without) < 0)]
        gguf_header(b, uint64(long_length(own)), 2ul)
        gguf_kv_str(b, "general.architecture", "qwen35")
        gguf_kv_u32(b, "qwen35.nextn_predict_layers", 1ul)
        var end = 0l
        for (x in own) {
            var inscope dims <- [for (d in x.dims); uint64(d)]
            gguf_tensor_info(b, x.name, dims, x.ggml_type, uint64(end))
            end += (ggml_type_bytes(x.ggml_type, x.n_elem) + 31l) / 32l * 32l
        }
        gguf_pad_data(b)
        var at = long_length(b)
        b |> resize(at + end)
        for (x in own) {
            let bytes = ggml_type_bytes(x.ggml_type, x.n_elem)
            unsafe {
                memcpy(addr(b[at]), reinterpret<uint8 const?>(f.shards[0].base) + r.meta.shard_data_off[0] + x.offset, bytes)
            }
            at += (bytes + 31l) / 32l * 32l
        }
    }
    t |> equal(why, "")
    fopen(to, "wb") $(file) {
        t |> equal(long_fwrite(file, b), long_length(b), "wrote the head")
    }
}

//! a drafting head in a file beside the model's drafts as one in the file does, off the prompt's own rows; one that lacks a part is refused where
//! drafts are wanted and left alone where they are not, and with none wanted its weights stay off the card
def head_beside(t : T?) {
    return if (lacks(t, [DRAFTING, MODEL, MODEL_K]))
    in_a_folder(t) $(folder) {
        let on = g_home->name()
        let good = path_join(folder, "mtp-good.gguf")
        let part = path_join(folder, "mtp-part.gguf")
        cut_head(t, DRAFTING, good, "")
        cut_head(t, DRAFTING, part, "shared_head_norm")
        for (path, drafter in [DRAFTING, MODEL, MODEL_K], ["", good, good]) {
            let what = "{base_name(path)}, '{drafter}'"
            var kept, none = 0ul
            with_model(t, path, LlmSettings(ctx = 512l, streams = 2l, drafter = drafter)) $(var m; words) {
                kept = g_home->weight_bytes(m)
                var inscope prompt <- encode_(words, STORY)
                var inscope plain <- alone(m, prompt, 60l, 1l)
                var inscope rounds <- alone(m, prompt, 60l, 16l)
                as_steps_say(t, m, prompt, rounds.toks, plain.toks, what)
                t |> success(rounds.accepted * 3l > rounds.drafted * 2l, "{what}: {rounds.accepted} of {rounds.drafted} accepted")
                var inscope f <- open_qwen35(path, false, true, drafter)
                t |> equal(g_home->cut_of(m).drafter, context_weights_mark(f32_at(f.weights, f.drafter.row_norm), f.shape.dim), "{what}: a saved conversation names the head")
                unmap(f.weights)
            }
            continue if (path == MODEL_K)
            with_model(t, path, LlmSettings(ctx = 512l, streams = 1l, drafter = drafter, drafts = 0l)) $(var m; words) {
                none = g_home->weight_bytes(m)
                var inscope said <- alone(m, encode_(words, STORY), 20l, 16l)
                t |> success(!m->info().speculates && said.drafted == 0l && said.most == 1l, "{what}: no drafts, and steps alone")
                t |> equal(g_home->cut_of(m).drafter, 0l, "a conversation saved with no drafts names no head")
            }
            t |> success(none > 0ul && none + stat(good).size * 9ul / 10ul < kept, "{what}: {none} bytes of weights with no drafts, {kept} with")
        }
        for (path in [MODEL, MODEL_K]) {
            let image = g_home->image_name(path, LlmSettings(home = on, drafter = good))
            if (!empty(image)) {
                remove(image)
            }
        }
        t |> success(find(g_home->refuses(MODEL, LlmSettings(home = on, drafter = part)), "shared_head_norm") >= 0, "a head short of a norm")
        t |> equal(g_home->refuses(MODEL, LlmSettings(home = on, drafter = part, drafts = 0l)), "", "... and nothing to draft")
        fopen(part, "wb") $(file) {
            var inscope b : array<uint8>
            gguf_header(b, 14ul, 2ul)
            fwrite(file, b)
        }
        t |> success(find(g_home->refuses(MODEL, LlmSettings(home = on, drafter = part)), "cannot be read") >= 0, "a head cut short in its keys")
        t |> equal(g_home->refuses(MODEL, LlmSettings(home = on, drafter = part, drafts = 0l)), "", "... and nothing to draft")
    }
}

//! Steps, rounds and steps of two streams say by each of `sides` what steps of a stream alone say by the first of them, near ties aside; `take` puts the
//! one of that number in force. Of `prompts`, two unlike ones, the first is the one answered in rounds
def by_each_side(t : T?; var m : LlmModel?; prompts : array<array<int64>>; sides : array<string>; take : block<(nth : int) : void>) {
    invoke(take, 0)
    var inscope plain <- alone(m, prompts[0], 80l, 1l)
    let ones <- [for (prompt in prompts); alone(m, prompt, 40l, 1l)]
    for (side, nth in sides, count()) {
        invoke(take, nth)
        var inscope steps <- alone(m, prompts[0], 80l, 1l)
        as_steps_say(t, m, prompts[0], steps.toks, plain.toks, "steps, {side}")
        var inscope rounds <- alone(m, prompts[0], 80l, 16l)
        as_steps_say(t, m, prompts[0], rounds.toks, plain.toks, "rounds, {side}")
        t |> success(rounds.accepted > 0l, "{side}: {rounds.accepted} of {rounds.drafted} drafts stood")
        var inscope said <- together_as_steps(t, m, prompts, [40l, 40l], [1l, 1l], "two streams, {side}")
        invoke(take, 0)
        for (prompt, own, one, i in prompts, said, ones, count()) {
            as_steps_say(t, m, prompt, own.toks, one.toks, "stream {i} of two beside itself alone, {side}")
        }
    }
}

// ===== a block drafter in place of the head =====

//! `blk` with the file at `trunk` served with a made block drafter beside it: of shape `s`, `s.dim` and `s.vocab` the model's own, going by the model's
//! layer `back` ahead of its last; the other layer it reads is to be ignored: layer 6, or the last where `back` > 0
def with_made_drafter(t : T?; trunk : string; s : DflashShape; wrong : MadeWrong; back : int64; hashed : bool; asked : LlmSettings; blk : block<(var m : LlmModel?; words : ModelText; drafter : string) : void>) {
    return if (lacks(t, [trunk]))
    in_a_folder(t) $(folder) {
        var inscope f <- open_qwen35(trunk, false)
        t |> equal(f.why, "")
        let path = path_join(folder, "made.gguf")
        var shape = s
        shape.dim = f.shape.dim
        shape.vocab = f.shape.vocab
        var inscope norm <- f32_values(f.weights, f.out_norm)
        if (hashed) {
            norm |> clear()
        }
        let last = f.shape.layers - 1l
        let by_last = back == 0l
        write_dflash(t, path, shape, by_last ? [6l, last] : [last - back, last], norm, wrong, by_last ? 1l : 0l)
        unmap(f.weights)
        var how := asked
        how.extra_host &&= g_home->name() != "metal"
        how.drafter = path
        with_model(t, trunk, how) $(var m; words) {
            invoke(blk, m, words, path)
        }
    }
}

//! `asked` of a model with a drafter of tokens said over and over: one with no drafting head, or one whose own head the drafter takes the place of
def ask_blocks(t : T?; asked : LlmSettings; checks : array<Asked>; trunk : string = MODEL) {
    var how := asked
    how.must_draft = asked.drafts != 0l
    with_made_drafter(t, trunk, made_shape(1024l, 0l), MadeWrong(), trunk == MODEL ? 0l : 1l, false, how) $(var m; _words; _drafter) {
        ask_all(t, m, checks)
    }
}

def private blocks_say_what_steps_say(t : T?; var m : LlmModel?; words : ModelText) {
    t |> success(m->info().speculates)
    for (text, stand in [OVER_AND_OVER, STORY, DAYS], [100l, 0l, 0l]) {
        both_say(t, m, words, encode_(words, text), 150l, SamplingParams(), "greedy", 1l, 8l, stand)      // CODE has two tokens near a tie
    }
    for (how in [SamplingParams(temp = 0.5), SamplingParams(temp = 0.7, min_p = 0.05, presence_penalty = 0.01)]) {
        for (text in SURE) {
            both_say(t, m, words, encode_(words, text), 40l, how, "drawn", 1l, 8l, 0l)
        }
    }
    var inscope tale <- encode_(words, STORY)
    var inscope over <- encode_(words, OVER_AND_OVER)
    for (n in [1l, 500l]) {
        var inscope prompt <- [for (i in range64(n)); tale[i % long_length(tale)]]
        prompt |> push_from(over)
        var inscope plain <- alone(m, prompt, 250l, 1l)
        var inscope rounds <- alone(m, prompt, 250l, 16l)
        t |> equal(rounds.toks, plain.toks, "past {n} tokens")
        t |> equal(rounds.why, plain.why)
        t |> equal(long_length(rounds.toks), min(250l, m->info().ctx - long_length(prompt) + 1l))
        t |> success(rounds.accepted > 40l, "past {n} tokens: {rounds.accepted} of {rounds.drafted} accepted")
    }
}

def private blocks_and_the_cache(t : T?; var m : LlmModel?; words : ModelText) {
    t |> success(m->info().home == "metal" || g_home->extra_off_card(m), "the extra cache is off the card")
    var inscope opening <- encode_(words, OVER_AND_OVER)
    let common = long_length(opening)
    var inscope want <- alone(m, opening, 80l, 1l)
    m->cache_clear()
    opens(m, 1l, opening, SamplingParams(), common - 2l)
    var inscope said <- says(m, 1l, -1l, 40l, 16l)
    t |> equal(opens(m, 2l, opening), common - 2l, "the shared rows")
    t |> equal(g_home->ring_rows(m, 1l, common - 2l), g_home->ring_rows(m, 2l, common - 2l), "the drafter's rows of them")
    var inscope other <- says(m, 2l, -1l, 40l, 16l)
    t |> success(other.accepted >= 30l, "over a copied opening: {other.accepted} of {other.drafted} accepted")
    var inscope rest <- says(m, 1l, said.toks |> back(), 40l, 16l)
    said.toks |> push_from(rest.toks)
    t |> equal(said.toks, want.toks, "the stream it was copied off")
    m->end(1l, StreamEnd(keep = true, head = "first"))
    m->end(2l, StreamEnd())
    var inscope turn := opening
    turn |> push_from(want.toks)
    let fed = long_length(turn) - 1l
    t |> equal(opens(m, 3l, turn), fed)
    var inscope on <- says(m, 3l, -1l, 40l, 16l)
    t |> success(on.accepted >= 30l, "the next turn: {on.accepted} of {on.drafted} accepted")
    turn |> push_from(on.toks)
    var inscope ring <- g_home->ring_rows(m, 3l, long_length(turn) - 1l)
    m->end(3l, StreamEnd(keep = true, head = "turn"))
    for (id in [4l, 5l]) {      // longer than the conversation: a row left over from one of these would lie at a position the conversation has too
        opens(m, id, [for (i in range64(long_length(turn) + 60l)); 1000l + id * 100l + i % 50l])
    }
    for (id in [4l, 5l]) {
        m->end(id, StreamEnd())
    }
    let far = m->cached_len(turn)
    t |> equal(far, long_length(turn) - 1l, "out there with all that was fed")
    t |> equal(opens(m, 6l, turn), far)
    t |> equal(rows_seen(m, 6l), far + 1l, "the drafter has every row there was, and the one read since")
    t |> equal(g_home->ring_rows(m, 6l, far), ring, "... as they were")
    var inscope back_again <- says(m, 6l, -1l, 40l, 16l)
    m->end(6l, StreamEnd())
    var inscope want_back <- alone(m, turn, 40l, 1l)
    t |> equal(back_again.toks, want_back.toks, "back from the extra cache")
    t |> success(back_again.accepted >= 20l, "{back_again.accepted} of {back_again.drafted} accepted")
}

//! a turn on `prompt`, drafted for in blocks and saved to `path`: the next one in place, and off the file
def private comes_back(t : T?; var m : LlmModel?; prompt : array<int64>; path : string) {
    var inscope turn := prompt
    opens(m, 1l, turn)
    var inscope said <- says(m, 1l, -1l, 40l, 16l)
    m->end(1l, StreamEnd(keep = true, head = "first"))
    turn |> push_from(said.toks)
    var inscope saved <- m->context_save(path)
    t |> equal(saved.why, "")
    var inscope replies : array<array<int64>>
    replies |> reserve(2)
    for (from_file in [false, true]) {
        if (from_file) {
            m->cache_clear()
            for (id in [4l, 5l]) {      // the slots' rings get rows of others
                opens(m, id, [for (i in range64(300l)); 1000l + id * 100l + i % 50l])
            }
            for (id in [4l, 5l]) {
                m->end(id, StreamEnd())
            }
            var inscope back <- m->context_restore(path)
            t |> equal(back.why, "")
        }
        let fed = opens(m, 2l, turn)
        t |> equal(fed, long_length(turn) - 1l)
        t |> equal(rows_seen(m, 2l), min(fed, 256l) + 1l, "the drafter has every row its window reaches, and the one read since")
        var inscope on <- says(m, 2l, -1l, 40l, 16l)
        t |> success(on.accepted >= 30l, "{on.accepted} of {on.drafted} accepted")
        replies |> emplace(on.toks)
        m->end(2l, StreamEnd())
    }
    t |> equal(replies[1], replies[0], "in place, and from the file")
}

def private blocks_come_back(t : T?; var m : LlmModel?; words : ModelText) {
    in_a_folder(t) $(folder) {
        let path = path_join(folder, "a.ctx")
                let over <- encode_(words, OVER_AND_OVER)
        for (rows in [long_length(over), 400l]) {
            m->cache_clear()
            comes_back(t, m, [for (i in range64(rows)); over[i % long_length(over)]], path)
        }
    }
}

//! two streams whose context is longer than the drafter's window
def two_with_blocks(t : T?) {
    let how = LlmSettings(ctx = 700l, streams = 2l, extra_tokens = 1400l, extra_host = true)
    ask_blocks(t, how, [
        ("a stream a block drafter drafts for says what it says with none, greedy, drawn and under a penalty, over a window of keys that goes round, up to the end of its context", @@blocks_say_what_steps_say),
        ("a conversation it drafted for is taken up by its next turn and by a stream that shares its opening with the drafts standing as before, and from the extra cache, in main memory where the home keeps one there, which keeps the drafter's rows too, with the same words", @@blocks_and_the_cache),
        ("a conversation it drafted for, shorter than the drafter's window and longer, comes back from a file with the drafter's rows: its next turn drafts and says what it does in place", @@blocks_come_back)])
    ask_blocks(t, how, [("... and so it says in place of a head of the model's own", @@blocks_say_what_steps_say)], DRAFTING)
}

def private blocks_and_neighbours(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompts <- [for (text in [STORY, OVER_AND_OVER, DAYS, "SELECT"]); encode_(words, text)]      // the last goes on with no two tokens near a tie
    prompts[3] |> resize(1)
    var inscope want <- [for (prompt in prompts); alone(m, prompt, 60l, 1l)]
    opens_all(m, prompts)
    var inscope said : array<array<int64>>
    said |> resize(length(prompts))
    var stood = 0l
    for (turn in range(3)) {
        for (own, i in said, count()) {
            var inscope on <- says(m, int64(i), turn == 0 ? -1l : own |> back(), 12l, 16l)
            own |> push_from(on.toks)
            stood += i == 1 ? on.accepted : 0l
        }
        var inscope asks <- [for (own, i in said, count()); DecodeAsk(id = int64(i), feed = own |> back())]
        var inscope answers : array<DecodeAnswer>
        for (_ in range(5)) {
            m->decode(asks, answers)
            for (ask, ans, own in asks, answers, said) {
                own |> push_from(ans.toks)
                ask.feed = ans.toks |> back()
            }
        }
    }
    ends_all(m, prompts)
    for (own, alone_, i in said, want, count()) {
        t |> equal(own, [for (x, _i in alone_.toks, range64(long_length(own))); x], "stream {i}")
    }
    t |> success(stood >= 24l, "{stood} drafts of the second stood")
}

def private blocks_together(t : T?; var m : LlmModel?; words : ModelText) {
    var inscope prompts <- [for (text in [OVER_AND_OVER, STORY, DAYS, "SELECT"]); encode_(words, text)]
    prompts[3] |> resize(1)
    let long = [40l, 31l, 40l, 25l]
    var inscope lone <- [for (prompt, len in prompts, long); alone(m, prompt, len, 16l)]
    var sums : Stood
    for (streams in range(2, 5)) {
        let stood = sums.stood
        var inscope some <- [for (i in range(streams)); clone_to_move(prompts[i])]
        for (single in [-1, 1]) {
            var inscope a_call <- [for (i in range(streams)); i == single ? 1l : 16l]
            var inscope lens <- [for (i in range(streams)); long[i]]
            var inscope said <- together_as_steps(t, m, some, lens, a_call, "stream {single} takes steps")
            count_stood(t, sums, said, lone, a_call, "{streams} streams, {single} in steps")
        }
        t |> success(sums.stood > stood, "some drafts stand in rounds of {streams}")
    }
    stood_as_alone(t, sums, m->info().home)
}

//! `more` = what this home alone is asked
def four_with_blocks(t : T?; more : array<Asked> = array<Asked>()) {
    var inscope all <- [
        ("streams read in one window go on through a block drafter one after another and in steps together, each as it does alone", @@blocks_and_neighbours),
        ("two to four streams asked together for more than a token each all get blocks drafted, one that is asked for a token beside them does not, and they say what they say in steps, near ties on CUDA and Vulkan aside; the drafts stand as they do alone", @@blocks_together)]
    all |> push_from(more)
    ask_blocks(t, LlmSettings(ctx = 512l, streams = 4l), all)
}

def private blocks_for_eight_or_four(t : T?; var m : LlmModel?; words : ModelText) {
    who_drafts(t, m, words, [4, 5, 8], m->info().home == "cuda" ? 8 : 4)
}

def eight_with_blocks(t : T?) {
    ask_blocks(t, LlmSettings(ctx = 4096l, streams = 8l), [
        ("a block drafter drafts for four, five and eight streams asked together on CUDA and for the four alone on the other homes, and each says what it says in steps, near ties on CUDA and Vulkan aside", @@blocks_for_eight_or_four),
        ("it drafts for short chats beside chats of thousands of tokens, eight on CUDA and four elsewhere, and each says what it says in steps, near ties on CUDA and Vulkan aside", @@short_beside_long)])
}

def private saved_past_a_refusal(t : T?; var m : LlmModel?; words : ModelText) {
    in_a_folder(t) $(folder) {
        let path = path_join(folder, "a.ctx")
                let prompt <- encode_(words, STORY)
        var past = 0
        var refused = 0l
        for (n in range64(2l, 10l)) {
            m->cache_clear()
            opens(m, 1l, prompt)
            var inscope said <- says(m, 1l, -1l, n, 16l)
            let fed = long_length(prompt) + long_length(said.toks) - 1l
            past += rows_seen(m, 1l) > fed ? 1 : 0
            refused += said.drafted - said.accepted
            m->end(1l, StreamEnd(keep = true, head = "tale"))
            var inscope saved <- m->context_save(path)
            t |> equal(saved.why, "")
            m->cache_clear()
            var inscope back <- m->context_restore(path)
            t |> equal(back.why, "", "after {n} tokens")
            t |> equal(back.tokens, fed)
            var inscope turn := prompt
            turn |> push_from(said.toks)
            t |> equal(opens(m, 2l, turn), fed)
            t |> equal(rows_seen(m, 2l), fed + 1l, "the drafter's rows after {n} tokens: those saved, and the one read since")
            m->end(2l, StreamEnd())
        }
        t |> success(refused > 0l, "drafts that were turned down: {refused}")
        t |> equal(past > 0, m->info().home == "metal", "{past} of them ended with rows of refused drafts: the others' drafter is given the rows that stand alone")
    }
}

def private cut_short(t : T?; var m : LlmModel?; _words : ModelText) {
    opens(m, 1l, [for (i in range64(400l)); 1000l + i % 50l])
    t |> equal(rows_seen(m, 1l), 256l, "the conversation before")
    m->end(1l, StreamEnd())
    var ask = StreamAsk(id = 2l, seed = 7)
    ask.prompt <- [for (i in range64(650l)); 2000l + i % 50l]
    t |> equal(m->begin(ask).cached, 0l)
    for (rows, seen in [300l, 350l], [0l, 256l]) {
        var inscope asks <- [PrefillAsk(id = 2l, rows = rows)]
        m->prefill(asks)
        t |> equal(rows_seen(m, 2l), seen, "{rows} more rows of a prompt of 650")
    }
    m->end(2l, StreamEnd())
}

def one_with_blocks(t : T?) {
    ask_blocks(t, LlmSettings(ctx = 700l, streams = 1l), [
        ("a conversation that ends on a round some of whose block was turned down is saved, and comes back with as many of the drafter's rows as it has tokens", @@saved_past_a_refusal),
        ("the file of a conversation is the same whatever another one left in its slot", @@saved_alone),
        ("a prompt read part of the way, none of it within the drafter's reach yet, leaves the drafter none of the rows the slot had from another conversation; read to its end it leaves a window of its own", @@cut_short)])
}

def private blocks_in_formats(t : T?; var m : LlmModel?; words : ModelText) {
    both_say(t, m, words, encode_(words, OVER_AND_OVER), 100l, SamplingParams(), m->stats().kept, 1l, 8l, 60l)
}

//! a drafter beside a cache in blocks, and one with a plane in Q4_0; `more` = what this home alone is asked of the latter
def blocks_and_formats(t : T?; more : array<Asked> = array<Asked>()) {
    for (kv in BLOCK_FORMATS) {
        ask_blocks(t, LlmSettings(ctx = 700l, streams = 2l, kv = kv), [("{kv}: drafts stand, and the replies are what steps say, near ties aside", @@blocks_in_formats)])
    }
    let narrow = MadeWrong(in_q4 = "blk.0.attn_k.weight")
    with_made_drafter(t, MODEL, made_shape(1024l, 0l), narrow, 0l, false, LlmSettings(ctx = 512l, streams = 4l, must_draft = true)) $(var m; words; _drafter) {
        ask_all(t, m, more)
        var inscope prompts <- [for (text in [OVER_AND_OVER, STORY, DAYS, OVER_AND_OVER]); encode_(words, text)]
        let a_call <- [16l, 16l, 16l, 16l]
        var inscope said <- together_as_steps(t, m, prompts, [40l, 31l, 40l, 25l], a_call, "all draft")
        t |> success(said[0].accepted > 0l, "{said[0].accepted} of {said[0].drafted} accepted")
    }
}

//! A block drafter drafts as many as the settings say and is not loaded where they say none; a block of sixteen drafts too where the home serves one,
//! `most_of_16` tokens a round at the most (0 = the home serves none); one of another model's size is refused, and those the home has no kernels for
def blocks_asked_for(t : T?; most_of_16, unserved_head, unserved_window, unserved_rows : int64) {
    var plain, ringed = 0l
    for (drafts, most in [0l, 2l, 20l, -1l], [1l, 3l, 8l, 8l]) {      // a block of eight has seven to give
        let how = LlmSettings(ctx = 512l, streams = 1l, drafts = drafts, must_draft = drafts != 0l)
        with_made_drafter(t, MODEL, made_shape(1024l, 0l), MadeWrong(), 0l, false, how) $(var m; words; _drafter) {
            plain = drafts == 0l ? m->stats().kv_bytes : plain
            ringed = drafts < 0l ? m->stats().kv_bytes : ringed
            var inscope rounds <- alone(m, encode_(words, OVER_AND_OVER), 40l, 16l)
            t |> equal(rounds.most, most, "up to {drafts} drafts")
            t |> equal(m->info().speculates, drafts != 0l)
        }
    }
    return if (ringed == 0l)            // no such home or file here
    let ring = int64(dflash_ring_bytes(made_shape(1024l, 0l)))
    t |> success(ringed - plain >= ring && ringed - plain < 2l * ring, "a stream's plan is {plain} bytes, {ringed} with a ring of {ring}")
    in_a_folder(t) $(folder) {
        let on = g_home->name()
        let path = path_join(folder, "made.gguf")
        write_dflash(t, path, made_shape(256l, 64l), [0l], [for (_ in range(256)); 1.0])
        let small = g_home->refuses(MODEL, LlmSettings(home = on, drafter = path))
        t |> success(find(small, "drafts for a model of 256") >= 0, "'{small}'")
        t |> equal(g_home->refuses(MODEL, LlmSettings(home = on, drafter = path, drafts = 0l)), "", "nothing to draft")
        var inscope f <- open_qwen35(MODEL, false)
        let good = made_shape(f.shape.dim, f.shape.vocab)
        if (most_of_16 > 0l) {
            var longer = good
            longer.rows = 16l
            write_dflash(t, path, longer, [6l, f.shape.layers - 1l], f32_values(f.weights, f.out_norm), MadeWrong(), 1l)
            with_model(t, MODEL, LlmSettings(ctx = 512l, streams = 1l, drafter = path, must_draft = true)) $(var m; words) {
                var inscope prompt <- encode_(words, OVER_AND_OVER)
                var inscope steps <- alone(m, prompt, 40l, 1l)
                var inscope rounds <- alone(m, prompt, 40l, 16l)
                as_steps_say(t, m, prompt, rounds.toks, steps.toks, "a block of sixteen")
                t |> success(rounds.accepted > 0l && rounds.most <= most_of_16 && (most_of_16 > 8l || rounds.most == most_of_16), "{rounds.accepted} accepted, {rounds.most} tokens at most")
            }
        }
        var other = good
        other.head = unserved_head
        other.heads = good.heads * good.head / unserved_head
        other.kv_heads = other.heads
        for (shape, wrong, what in [other, good, good, good],
                [MadeWrong(), MadeWrong(key = "attention.sliding_window", said = unserved_window), MadeWrong(key = "block_size", said = unserved_rows), MadeWrong(key = "selector_top_k", said = 64l)],
                ["a head of {unserved_head}", "a window of {unserved_window}", "a block of {unserved_rows}", "a selector of 64"]) {
            write_dflash(t, path, shape, [0l], [for (_ in range64(f.shape.dim)); 1.0], wrong)
            let why = g_home->refuses(MODEL, LlmSettings(home = on, drafter = path))
            t |> success(find(why, what) >= 0, "{what}: '{why}'")
        }
        unmap(f.weights)
    }
}

//! what a start bakes is named for the log: the model's image and its block drafter's, the one of the two that is missing, and with none missing the
//! model's; `mapped` = this home reads a file of Q8_0 where it is mapped
def blocks_images(t : T?; mapped : bool) {
    return if (lacks(t, [MODEL_K]))
    in_a_folder(t) $(folder) {
        var err = ""
        let on = g_home->name()
        let trunk = path_join(folder, "trunk.gguf")
        let drafter = path_join(folder, "made.gguf")
        let copied = copy_file(MODEL_K, trunk, true, err)
        t |> success(copied, err)
        var inscope f <- open_qwen35(trunk, false)
        write_dflash(t, drafter, made_shape(f.shape.dim, f.shape.vocab), [0l], array<float>())
        unmap(f.weights)
        let how = LlmSettings(home = on, drafter = drafter)
        let own = path_join(folder, "trunk.qwen35-{on}.dlim")
        let its = path_join(folder, "made.qwen35-dflash-{on}.dlim")
        t |> equal(g_home->image_name(trunk, how), "{own}, {its}")
        with_dasllama_jobque_() {
            t |> equal(g_home->bake(trunk, how), "")
        }
        t |> success(stat(own).is_valid && stat(its).is_valid && g_home->image_ready(trunk, how), "a bake writes what was named")
        t |> equal(g_home->image_name(trunk, how), own)
        rename(own, "{own}.away")
        var why = ""
        let unserved = g_home->load(trunk, how, why)
        t |> success(unserved == null && !empty(why), "a load without the model's image fails: {why}")
        rename("{own}.away", own)
        t |> success(fwrite(its, "no image"), "... and lets go of the drafter's, which Windows does not rewrite while it is mapped")
        remove(its)
        t |> equal(g_home->image_name(trunk, how), its)
        why = ""
        let undrafted = g_home->load(trunk, how, why)
        t |> success(undrafted == null && !empty(why), "a load without the drafter's image fails: {why}")
        if (mapped && stat(MODEL).is_valid) {
            t |> equal(g_home->image_name(MODEL, how), its, "a model read where it is mapped")
        }
    }
}

// ===== a drafter of hashed weights against the same math in plain floats =====

let FLOATS_OUT = 0.01       //! the most kernels that multiply floats are off the same math in plain ones: a logit by this much, a row by this part of its length
let BYTES_OUT = 0.1         //! ... and those that multiply rows of 8-bit values

//! `picks` are those of a walk over the card's own shortlist, `ids` with their logits, and its own narrowed rows; and these are the book's,
//! `want`, where it has any, but for `most`. The picks are not held to it: they swing on the last digits
def by_its_own(t : T?; f : DflashFile; picks : array<int64>; want : DflashSays; most : float; ids : uint const?; vals, by : float const?; feed : int64) {
    let n = long_length(picks)
    let s & = unsafe(f.shape)
    unsafe {
        let logits = [for (i in range64(n * s.top)); vals[i]]
        let narrowed = [for (i in range64(n * s.rank)); by[i]]
        t |> equal(picks, walked(f, [for (i in range64(n * s.top)); int64(ids[i])], logits, narrowed, feed), "a walk over the card's own shortlist")
        for (x, y, id, i in want.vals, logits, want.ids, range64(long_length(want.ids))) {
            t |> success(abs(x - y) < most, "logit {i} of the shortlists: {y}, the book has {x}")
            let row = range64(i / s.top * s.top, (i / s.top + 1l) * s.top)
            if (x > want.vals[row.y - 1l] + 2.0 * most) {       // too far above the least of its shortlist to be crowded out
                t |> success(any([for (c in row); int64(ids[c])]) $(own) => own == id, "token {id} is on shortlist {i / s.top}")
            }
        }
        for (r in range64(long_length(want.narrowed) / s.rank)) {
            let row = range64(r * s.rank, (r + 1l) * s.rank)
            let off = apart([for (i in row); narrowed[i]], [for (i in row); want.narrowed[i]])
            t |> success(off < most, "row {r} in the selector's width is out by {off} of its length")
        }
    }
}

let PAST = 5l         //! how far behind the first slot's rows the second's start

//! Two to four blocks of two slots, the second one's rows those of the first back to front, draft in one round what each does alone. `keeps`
//! takes the second slot's rows of the drafter's ring, `drafts` has a card draft and reads back each block's `lens` tokens
def blocks_alike(t : T?; wide : array<float>; row, start, feed, n : int64;
                 keeps : block<(back : array<float>; at, rows : int64) : void>; drafts : block<(var team : array<Drafting>; lens : array<int64>) : array<array<uint>>>) {
    let rows = long_length(wide) / row
    var inscope back <- [for (i in range64(rows * row)); wide[(rows - 1l - i / row) * row + i % row]]
    invoke(keeps, back, start + PAST, rows)
    let asks = [for (i in range64(4l)); Drafting(slot = i % 2l, feed = feed + i, at = start + rows + i % 2l * PAST, n = n - i)]
    var inscope lone : array<array<uint>>
    for (blocks in [1, 1, 1, 1, 2, 3, 4]) {
        let nth = length(lone)
        var inscope team <- [for (i in range(blocks)); asks[blocks == 1 ? nth : i]]
        var inscope lens <- [for (g in team); g.n]
        var inscope said <- invoke(drafts, team, lens)
        if (blocks == 1) {
            lone |> emplace(said[0])
        } else {
            for (block_said, alone_said, i in said, lone, count()) {
                t |> equal(block_said, alone_said, "block {i} of {blocks} in a round, against itself alone")
            }
        }
    }
}

//! the odds of `n` drafts, which stand in `toks` past its `rows` tokens; each is checked to be over 0 and at most 1
def odds_of(t : T?; toks : array<uint>; rows, n : int64) : float[int(STEP_ROWS)] {
    var sure : float[int(STEP_ROWS)]
    for (r in range64(n)) {
        sure[r] = uint_bits_to_float(toks[rows + r])
        t |> success(sure[r] > 0.0 && sure[r] <= 1.0, "draft {r}: odds of {sure[r]}")
    }
    return sure
}

//! the tokens a home's driver drafts behind `feed` where it read `wide`, the last `fed` rows of it in a step and those before in a window, the first at
//! position `start`; `want` is what the book has of them, or nothing
typedef DraftsBehind = function<(t : T?; f : DflashFile; var m : LlmModel?; wide : array<float>; start, fed, feed, n : int64; want : DflashSays) : array<int64>>

//! a drafter with weights of every kind of its own drafts by the numbers the same math in plain floats has: two layers with fewer K/V heads than heads, keys
//! in several pieces and in one, a ring that goes round, a window past one share, and planes out of an image; blocks of several streams in one round are what
//! each is alone
def blocks_by_the_book(t : T?; drafts_behind : DraftsBehind) {
    var shape = made_shape(1024l, 0l, 1024l)
    shape.layers = 2l
    shape.kv_heads = 4l
    with_draft_rows_said("auto") {      // a number is rounded up on Metal, and the book goes by it as it stands
        with_made_drafter(t, MODEL, shape, MadeWrong(), 0l, true, LlmSettings(ctx = 2048l, streams = 2l)) $(var m; _words; drafter) {
            var inscope model <- open_qwen35(MODEL, false)
            var inscope f <- open_dflash(drafter, model.shape)
            t |> equal(f.why, "")
            for (start, rows, fed in [0l, 1000l], [1100l, 60l], [3l, 1l]) {
                var inscope wide <- [for (i in range64((rows + fed) * 2048l)); float(int(uint(i + start) * 2654435761u >> 25u) - 64) / 64.0]
                var inscope want <- dflash_says(f, model, wide, start, draft_ids(model.shape), 1000l, 7l)
                t |> equal(long_length(invoke(drafts_behind, t, f, m, wide, start, fed, 1000l, 7l, want)), 7l, "{rows} rows from {start} on, then {fed}")
            }
        }
    }
    // tables in superblocks, whose scores swing so far that a rounding at the end of a shortlist shows: only the walk is held to the book
    shape.rank = 256l
    for (block_rows in [8l, 7l]) {      // four blocks of seven end inside a tile of eight rows
        shape.rows = block_rows
        with_made_drafter(t, MODEL, shape, MadeWrong(), 0l, true, LlmSettings(ctx = 2048l, streams = 4l)) $(var m; _words; drafter) {
            var inscope model <- open_qwen35(MODEL, false)
            var inscope f <- open_dflash(drafter, model.shape)
            t |> equal(f.why, "")
            for (rows in [1l, 60l, 1000l]) {
                var inscope wide <- [for (i in range64((rows + 1l) * 2048l)); float(int(uint(i) * 2654435761u >> 25u) - 64) / 64.0]
                t |> equal(long_length(invoke(drafts_behind, t, f, m, wide, 0l, 1l, 1000l, block_rows - 1l, DflashSays())), block_rows - 1l)
            }
        }
    }
}
