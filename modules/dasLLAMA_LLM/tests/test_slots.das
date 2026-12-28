options gen2
options _dasllama_internal = true

require daslib/cmp
require dastest/testing_boost public
require dasllama_llm/dasllama_context_file
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require dasllama_llm/dasllama_slots
require dasllama/dasllama_chat_text   // media_position_id
require dasllama/dasllama_gpu_tier
require dasllama/dasllama_sampler
require daslib/fio
require daslib/math_bits
require daslib/random
require math
require strings

// The slot book over made-up tokens: who sits where, what a prompt starts from, what makes room. No model and no device.

let private CTX = 1000l
let private OPENER = 8l

def private dense(streams : int64) : SlotBook => <- make_slots(MemPlan(ctx = CTX, streams = streams), 4l, true, OPENER)
def private stateful(streams, checkpoints : int64) : SlotBook => <- make_slots(MemPlan(ctx = CTX, streams = streams, checkpoints = checkpoints), 4l, false, OPENER)

//! `n` tokens no other `salt` has
def private toks(salt, n : int64) : array<int64> => <- [for (i in range64(n)); salt * 10000l + i]

def private joined(a, b : array<int64>) : array<int64> {
    var out := a
    out |> push_from(b)
    return <- out
}

def private opens(var b : SlotBook; id : int64; prompt : array<int64>; no_cache : bool = false) : Start {
    var ask = StreamAsk(id = id, no_cache = no_cache)
    ask.prompt := prompt
    return <- begin_stream(b, ask)
}

//! the rest of stream `id`'s prompt in one call, a checkpoint at each of `marks`, then `reply` fed
def private runs(var b : SlotBook; id : int64; reply : array<int64>; marks : array<KeepAt> = array<KeepAt>()) {
    var st & = unsafe(b.slots[held(b, id)])
    for (m in marks) {
        if (m.at > long_length(st.rows)) {
            feed_prompt(st, m.at - long_length(st.rows), marks)
        }
    }
    feed_prompt(st, long_length(st.ask.prompt) - long_length(st.rows), marks)
    for (x in reply) {
        feed_token(st, x)
    }
}

//! a whole turn, kept
def private turn(var b : SlotBook; id : int64; prompt, reply : array<int64>; marks : array<KeepAt> = array<KeepAt>()) : Start {
    var s <- opens(b, id, prompt)
    runs(b, id, reply, marks)
    end_stream(b, id, StreamEnd(keep = true, head = "{id}"))
    return <- s
}

def private starts(t : T?; o : Opening; slot, rows, save : int64) {
    t |> equal([o.slot, o.rows, o.save], [slot, rows, save], "slot, rows and checkpoint")
}

[test(description = "A prompt that cannot be served is refused with the reason, one there is no room for waits, and neither leaves a trace")]
def test_slots_begin(t : T?) {
    var inscope b <- dense(2l)
    let long = opens(b, 1l, toks(1l, CTX))
    t |> equal(long.answer.state, BeginState.refused)
    t |> success(find(long.answer.why, "{CTX}") >= 0, long.answer.why)
    t |> equal(opens(b, 1l, array<int64>()).answer.state, BeginState.refused, "an empty prompt")
    t |> equal(opens(b, 1l, toks(1l, CTX - 1l)).answer.state, BeginState.ok, "the longest prompt there is")
    t |> equal(opens(b, 2l, toks(2l, 20l)).answer.state, BeginState.ok)
    t |> success(b.slots[0].id != b.slots[1].id)
    var ask = StreamAsk(id = 3l, prompt <- toks(3l, 20l))
    t |> equal(begin_stream(b, ask).answer.state, BeginState.wait, "both slots are taken")
    t |> equal(long_length(ask.prompt), 20l, "the ask stays the caller's")
    b.slots[held(b, 2l)].encode_us = 9l
    end_stream(b, 2l, StreamEnd())
    t |> equal(begin_stream(b, ask).answer.state, BeginState.ok, "the slot of the one that ended")
    t |> equal(b.slots[held(b, 3l)].encode_us, 0l, "... with none of the time its pictures took")
    end_all(b)
    t |> equal([for (s in b.slots); s.id], [-1l, -1l])
    t |> equal(length(kept_prompts(b)), 0)
}

[test(description = "Where any row will do, a prompt starts from the longest opening there is: the next turn in place, another conversation in a slot of its own; a request with no cache lends nothing")]
def test_slots_any_row(t : T?) {
    var inscope b <- dense(3l)
    var inscope system <- toks(1l, 300l)
    var inscope first <- joined(system, toks(2l, 50l))
    var inscope said <- toks(3l, 40l)
    // a request that shares an opening another stream is reading waits for it, and starts from that stream's rows
    t |> equal(opens(b, 1l, first).from.rows, 0l)
    var inscope other <- joined(system, toks(4l, 50l))
    t |> equal(opens(b, 2l, other).answer.state, BeginState.wait, "the opening is on its way")
    t |> equal(opens(b, 3l, other, true).answer.state, BeginState.ok, "a request with no cache does not wait")
    end_stream(b, 3l, StreamEnd())
    let busy = held(b, 1l)
    runs(b, 1l, said)
    let copied = opens(b, 2l, other)
    t |> equal(copied.answer.cached, 300l)
    t |> success(copied.from.slot == busy && copied.slot != busy, "copied off the running stream")
    t |> equal(b.slots[copied.slot].rows, system)
    end_stream(b, 2l, StreamEnd())
    end_stream(b, 1l, StreamEnd(keep = true, head = "first"))
    // the next turn writes the reply's opener otherwise
    var inscope next := first
    next |> resize(350l - OPENER)
    next |> push_from(toks(5l, 100l))
    let on = opens(b, 4l, next)
    t |> equal(on.answer.cached, 350l - OPENER)
    t |> success(on.slot == busy && on.from.slot == busy, "in place")
    end_stream(b, 4l, StreamEnd(keep = true, head = "next"))
    // a prompt that is all there still has its last token to feed
    t |> equal(best_opening(b, system).rows, 299l)
    t |> equal(best_opening(b, toks(1l, 16l)).rows, 0l, "15 rows are not worth it")
    // rows of a request that takes no part in the cache are not lent, while it runs either
    let apart = opens(b, 8l, toks(9l, 60l), true)
    t |> equal(apart.answer.state, BeginState.ok)
    runs(b, 8l, said)
    t |> equal(best_opening(b, toks(9l, 60l)).rows, 0l, "a request with no cache lends nothing")
    end_stream(b, 8l, StreamEnd())
    // the least lately used makes room
    turn(b, 5l, toks(6l, 20l), said)
    turn(b, 6l, toks(7l, 20l), said)
    turn(b, 7l, toks(8l, 20l), said)
    var inscope left <- [for (c in kept_prompts(b)); c.preview]
    sort(left)
    t |> equal(left, ["5", "6", "7"])
    t |> equal(drop_kept(b).parked, 3l)
    t |> equal(best_opening(b, toks(8l, 20l)).rows, 0l)
}

[test(description = "Where a state is needed, a prompt starts from a slot's last row or a checkpoint, and a copied opening is filed as one")]
def test_slots_states(t : T?) {
    var inscope b <- stateful(3l, 2l)
    var inscope system <- toks(1l, 300l)
    var inscope first <- joined(system, toks(2l, 50l))
    var inscope said <- toks(3l, 40l)
    var inscope marks <- [KeepAt(at = 300l, opening = true), KeepAt(at = 345l)]
    let s = turn(b, 1l, first, said, marks)
    t |> equal(s.answer.keeps, 2l)
    var inscope all <- joined(first, said)
    starts(t, best_opening(b, joined(all, toks(4l, 5l))), s.slot, 390l, -1l)
    var inscope cut := all
    cut |> resize(389l)
    t |> equal(best_opening(b, cut).rows, 345l, "between them, the checkpoint before")
    // another conversation on the same system prompt
    let other = opens(b, 2l, joined(system, toks(5l, 60l)))
    starts(t, other.from, s.slot, 300l, 0l)
    t |> success(other.slot != s.slot)
    let filed = b.slots[other.slot].saves[other.save]
    t |> success(filed.at == 300l && filed.opening, "the copy's own checkpoint")
    end_stream(b, 2l, StreamEnd())
    // this conversation from the checkpoint ahead of the reply: what stood past it is gone
    cut |> resize(347l)
    cut |> push_from(toks(6l, 50l))
    let on = opens(b, 3l, cut)
    starts(t, on.from, s.slot, 345l, 1l)
    t |> equal(on.slot, s.slot, "in place")
    t |> equal(on.save, -1l, "it stands there already")
    end_stream(b, 3l, StreamEnd(keep = true))
    t |> equal(best_opening(b, all).rows, 345l)
    let gone = drop_kept(b)
    t |> equal([gone.parked, gone.checkpoints], [1l, 2l])
}

[test(description = "A short message on a shared system prompt is no next turn: the conversation it shares the prompt with stays whole")]
def test_slots_short_message(t : T?) {
    var inscope b <- stateful(2l, 2l)
    var inscope system <- toks(1l, 300l)
    var inscope said <- toks(3l, 40l)
    var inscope marks <- [KeepAt(at = 300l, opening = true)]
    var inscope hello <- joined(system, toks(2l, 4l))
    let s = turn(b, 1l, hello, said, marks)
    let other = turn(b, 2l, joined(system, toks(4l, 4l)), said, marks)
    t |> equal(other.answer.cached, 300l)
    t |> success(other.slot != s.slot, "in a slot of its own")
    t |> equal(best_opening(b, joined(joined(hello, said), toks(5l, 9l))).rows, 344l, "the first goes on after its reply")
}

[test(description = "Of two conversations that share as much with a prompt, it goes on in the one it continues, whichever slot that is, and the other stays whole")]
def test_slots_equal_openings(t : T?) {
    var inscope system <- toks(1l, 300l)
    var inscope said <- toks(3l, 40l)
    var inscope long <- joined(system, toks(2l, 50l))
    var inscope short <- joined(system, toks(4l, 4l))
    var inscope next <- joined(system, toks(5l, 60l))
    for (any_row in [true, false]) {
        for (long_first in [true, false]) {
            var inscope b <- any_row ? dense(2l) : stateful(2l, 2l)
            // both run at once, so neither is copied off the other; the long one ends first and is the one to make room
            let first = opens(b, long_first ? 1l : 2l, long_first ? long : short, true)
            let second = opens(b, long_first ? 2l : 1l, long_first ? short : long, true)
            runs(b, 1l, said, [KeepAt(at = 300l, opening = true)])
            runs(b, 2l, said, [KeepAt(at = 300l)])
            end_stream(b, 1l, StreamEnd(keep = true))
            end_stream(b, 2l, StreamEnd(keep = true))
            let s = turn(b, 3l, next, said)
            let say = "any row {any_row}, long first {long_first}"
            t |> equal(s.answer.cached, 300l, say)
            t |> equal(s.slot, long_first ? second.slot : first.slot, say)
            t |> equal(best_opening(b, joined(joined(long, said), toks(6l, 9l))).rows, 390l, say)
        }
    }
}

[test(description = "Out of room, a conversation's own checkpoint goes ahead of a shared opening's, the shorter first")]
def test_slots_make_room(t : T?) {
    var inscope b <- stateful(1l, 3l)
    opens(b, 1l, toks(1l, 200l))
    runs(b, 1l, array<int64>(), [for (i in range64(1l, 6l)); KeepAt(at = i * 20l, opening = i == 1l)])
    var inscope left <- [for (c in b.slots[0].saves); c.at]
    sort(left)
    t |> equal(left, [20l, 80l, 100l])
}

[test(description = "A driver that keeps checkpoints inside a call's rows is told each one's row and place, after another stream's; one whose place a later one takes is dropped")]
def test_slots_marks_inside(t : T?) {
    for (places, want in [3l, 1l], [[int2(7, 0), int2(10, 0), int2(25, 1)], [int2(7, 0)]]) {
        var b <- stateful(1l, places)
        opens(b, 0l, toks(1l, 60l))
        var inscope marks <- [Mark(row = 7l, save = 0l)]
        var inscope keeps <- [KeepAt(at = 10l), KeepAt(at = 25l), KeepAt(at = 40l), KeepAt(at = 55l)]
        let save = feed_prompt(b.slots[0], 40l, keeps, marks)
        t |> equal([for (m in marks); int2(m.row, m.save)], want, "{places} places")
        t |> equal(save, places - 1l, "the one after the last row")
        t |> equal(b.slots[0].saves[save].at, 40l)
    }
}

[test(description = "A long prompt cancelled half way and asked again goes on in place, and the other conversation stays whole")]
def test_slots_cancelled_prompt(t : T?) {
    for (any_row in [true, false]) {
        var inscope b <- any_row ? dense(2l) : stateful(2l, 2l)
        var inscope mine <- toks(1l, 300l)
        turn(b, 1l, mine, toks(3l, 10l))
        var inscope long <- toks(2l, 800l)
        let first = opens(b, 2l, long)
        feed_prompt(b.slots[first.slot], 500l, array<KeepAt>())
        end_stream(b, 2l, StreamEnd(keep = true, head = "cancelled"))
        let again = opens(b, 3l, long)
        t |> equal([again.answer.cached, again.slot], [500l, first.slot], "any row {any_row}")
        mine |> push_from(toks(3l, 10l))
        mine |> push(5l)
        t |> equal(best_opening(b, mine).rows, 310l, "any row {any_row}: the other one")
    }
}

class private Admits : TokenConstraint {
    only : int64            //! -1 = nothing
    def override admits(tok : int64) : bool => tok == only
    def override commit(tok : int64) : void {
        pass
    }
}

//! the tokens a stream of its own gets off the same four logits, one after another
def private picks(var b : SlotBook; id, n : int64; sampler : SamplingParams; seed : int = 0; var constraint : TokenConstraint? = null) : array<int64> {
    var ask = StreamAsk(id = id, sampler = sampler, seed = seed, constraint = constraint)
    ask.prompt <- toks(id, 20l)
    begin_stream(b, ask)
    var st & = unsafe(b.slots[held(b, id)])
    feed_prompt(st, 20l, array<KeepAt>())
    var ans = DecodeAnswer(id = id)
    for (_ in range64(n)) {
        st.s.logits := [0.0, 1.0, 1.5, 0.9]
        let had = long_length(ans.toks)
        answer(st, ans)
        if (long_length(ans.toks) > had) {       // the scheduler feeds it back, and the family writes it down
            st.s.recent |> push(ans.toks[had])
        }
    }
    end_stream(b, id, StreamEnd(keep = true))
    return <- ans.toks
}

[test(description = "A slot's sampler starts anew with every stream: no token of the conversation before is penalised, no grammar stays, and a seed gives one reply")]
def test_slots_sampler(t : T?) {
    var inscope b <- dense(1l)
    let greedy = SamplingParams()
    let once = SamplingParams(penalty = 2.0)
    t |> equal(picks(b, 1l, 2l, once), [2l, 1l], "a token said is penalised")
    t |> equal(picks(b, 2l, 1l, once), [2l], "... in its own stream alone")
    var inscope one = TokenConstraintBox(constraint = new Admits(only = 1l))
    var inscope none = TokenConstraintBox(constraint = new Admits(only = -1l))
    t |> equal(picks(b, 3l, 1l, greedy, 0, one.constraint), [1l], "the one token the grammar takes")
    t |> equal(long_length(picks(b, 4l, 1l, greedy, 0, none.constraint)), 0l, "a grammar that takes none")
    t |> equal(picks(b, 5l, 1l, greedy), [2l], "a stream with no grammar")
    let warm = SamplingParams(temp = 1.0)
    var inscope said <- picks(b, 6l, 24l, warm, 7)
    t |> equal(picks(b, 7l, 24l, warm, 7), said, "the same seed again")
    var inscope other <- picks(b, 8l, 24l, warm, 8)
    t |> success(!empty([for (x, y in said, other); x; where x != y]), "another seed")
    t |> success(said |> find_index(1l) >= 0, "drawn, not the largest each time")
}

[test(description = "A device may pick a stream's token by itself only where it is a bare argmax")]
def test_slots_is_argmax(t : T?) {
    var inscope b <- dense(1l)
    var inscope one = TokenConstraintBox(constraint = new Admits(only = 1l))
    let samplers = [SamplingParams(), SamplingParams(), SamplingParams(temp = 0.5), SamplingParams(penalty = 1.1)]
    for (sampler, i in samplers, count()) {
        var ask = StreamAsk(id = 1l, sampler = sampler, constraint = i == 1 ? one.constraint : null)
        ask.prompt <- toks(1l, 20l)
        begin_stream(b, ask)
        t |> equal(is_argmax(b.slots[0]), i == 0, "temperature {sampler.temp}, penalty {sampler.penalty}, a grammar {i == 1}")
        end_stream(b, 1l, StreamEnd())
    }
}

let private VOCAB = 64l

//! what a device leaves of `row` for the ask at `asks`: its `most` largest logits, its largest, its sum at the temperature, the asked ids'.
//! No two logits tie here, and the slots never run out
def private picked_out(row : array<float>; asks : array<uint>; most : int64) : array<uint> {
    var out : array<uint>
    out |> resize(cls_sel_plane_off(SEL_PLANES, 1l) / 4l)
    let ids = cls_sel_plane_off(SEL_PLANE_IDS, 1l) / 4l
    let vals = cls_sel_plane_off(SEL_PLANE_VALS, 1l) / 4l
    let rec = cls_sel_plane_off(SEL_PLANE_REC, 1l) / 4l
    var inscope order <- [for (i in range64(VOCAB)); i]
    sort(order) <| cmp_by(-row[_])
    var sum = 0.0
    for (v in row) {
        sum += exp((v - row[order[0]]) / uint_bits_to_float(asks[SEL_ASK_TEMP]))
    }
    out[SEL_HDR_COUNT] = uint(most)
    out[SEL_HDR_MAX] = float_bits_to_uint(row[order[0]])
    out[SEL_HDR_DEN] = float_bits_to_uint(sum)
    for (j in range64(most)) {
        out[ids + j] = uint(order[j])
        out[vals + j] = float_bits_to_uint(row[order[j]])
    }
    for (j in range64(int64(asks[SEL_ASK_COUNT]))) {
        out[rec + j] = float_bits_to_uint(row[asks[SEL_ASK_IDS + j]])
    }
    return <- out
}

[test(description = "A stream's token is drawn from as little as its sampler allows, and one drawn from a row's largest logits is the one the whole row gives, or none where those do not settle it")]
def test_slots_draws(t : T?) {
    let cut = SamplingParams(temp = 0.8, top_k = 5l, top_p = 0.9)
    let nucleus = SamplingParams(temp = 0.7, top_p = 0.6)
    let floor = SamplingParams(temp = 0.7, min_p = 0.2, penalty = 1.2, presence_penalty = 0.3, frequency_penalty = 0.1)
    let both = SamplingParams(temp = 0.7, top_p = 0.9, min_p = 0.2)
    let uncut = SamplingParams(temp = 0.7)
    var b <- make_slots(MemPlan(ctx = CTX, streams = 1l), VOCAB, true, OPENER)
    opens(b, 1l, toks(1l, 20l))
    var st & = unsafe(b.slots[0])
    for (how, from, what in [SamplingParams(), cut, nucleus, floor, uncut, SamplingParams(temp = 0.7, top_k = 2000l), SamplingParams(presence_penalty = 0.1),
            SamplingParams(temp = 0.7, top_k = 5l, penalty = 0.9), SamplingParams(temp = 0.7, top_k = 5l, presence_penalty = 0.1, penalty_last_n = 200l)],
            [Draws.best, Draws.top, Draws.top, Draws.top, Draws.row, Draws.row, Draws.row, Draws.row, Draws.row],
            ["the best", "a top-k", "a nucleus", "a min-p under penalties", "no cut", "a top-k past what lands", "the best under a penalty", "a penalty that raises", "a window past the ask's"]) {
        st.ask.sampler = how
        t |> equal(draws_from(st, true), from, what)
        t |> equal(draws_from(st, false), from.best ? from : Draws.row, "{what}, no kernel for it")
    }
    var inscope one = TokenConstraintBox(constraint = new Admits(only = 1l))
    st.ask.sampler = cut
    st.s.constrain = one.constraint
    t |> equal(draws_from(st, true), Draws.row, "a top-k under a grammar")
    st.s.constrain = null
    t |> success(sel_confined(SamplingParams(temp = 0.7, top_k = SEL_K), 128000l) && !sel_confined(SamplingParams(temp = 0.7, top_k = SEL_K + 1l), 128000l), "a top-k as wide as what lands, and one wider")
    var asks : array<uint>
    asks |> resize(SEL_WORDS)
    st.ask.sampler = SamplingParams(temp = 0.7, top_k = 5l, penalty = 1.2, penalty_last_n = 4l)
    st.s.recent <- toks(1l, 10l)
    ask_top(st, unsafe(addr<void?>(asks[0])), 0l)
    t |> equal(asks[SEL_ASK_COUNT], 4u, "of ten recent tokens the ask lists the penalty's window")
    var rng = random_seed(11)
    var settled = 0
    for (trial in range(300)) {
        let how = [cut, nucleus, floor, both][trial % 4]
        let most = trial % 8 < 4 ? VOCAB : 12l
        var inscope row <- [for (_ in range64(VOCAB)); 9.0 * random_float(rng)]
        st.ask.sampler = how
        st.s.recent <- [for (_ in range(10)); int64(random_float(rng) * 60.0)]
        st.s.rng = random_seed(trial)
        ask_top(st, unsafe(addr<void?>(asks[0])), 0l)
        var inscope planes <- picked_out(row, asks, most)
        let top = sel_landing_at(unsafe(addr<void?>(planes[0])), 1l, 1l)
        var few, whole : DecodeAnswer
        let told = answer_top(st, top, 0l, few)
        t |> equal(length(few.toks), told ? 1 : 0)
        st.s.rng = random_seed(trial)
        st.s.logits := row
        answer(st, whole)
        if (told) {
            settled++
            t |> equal(few.toks[0], whole.toks[0], "trial {trial}, {most} of {VOCAB} logits")
        } else {
            t |> success(most < VOCAB, "trial {trial}: every logit landed and nothing was drawn")
        }
    }
    t |> success(settled > 200 && settled < 300, "{settled} of 300 drawn from the largest logits, the control: the rest were not settled")
}

[test(description = "a penalty that takes nearly all of a row's softmax sum has the host read the whole row: what is left of the device's sum is rounding, zero or not", timeout = 30)]
def test_slots_penalty_takes_the_sum(t : T?) {
    var b <- make_slots(MemPlan(ctx = CTX, streams = 1l), VOCAB, true, OPENER)
    opens(b, 1l, toks(1l, 20l))
    var st & = unsafe(b.slots[0])
    st.s.recent <- [0l]
    var asks : array<uint>
    asks |> resize(SEL_WORDS)
    // token 0 falls by 30 of the softmax's units; the rest stand `under` below it, a step apart
    for (under, serves, what in [20.0, 15.0, 2.0], [false, false, true], ["nothing left", "rounding left", "enough left"]) {
        var inscope row <- [for (i in range64(VOCAB)); i == 0l ? 2.0 : 2.0 - 0.1 * (under + 0.05 * float(i))]
        for (how in [SamplingParams(temp = 0.1, min_p = 0.2, presence_penalty = 2.0, frequency_penalty = 1.0),
                SamplingParams(temp = 0.1, top_p = 0.5, presence_penalty = 2.0, frequency_penalty = 1.0)]) {
            for (nth in range(20)) {
                let seed = nth * 70001      // small ones all draw from the first candidate
                st.ask.sampler = how
                st.s.rng = random_seed(seed)
                ask_top(st, unsafe(addr<void?>(asks[0])), 0l)
                var inscope planes <- picked_out(row, asks, VOCAB)
                let top = sel_landing_at(unsafe(addr<void?>(planes[0])), 1l, 1l)
                var few, whole : DecodeAnswer
                let told = answer_top(st, top, 0l, few)
                t |> equal(told, serves, what)
                st.s.rng = random_seed(seed)
                st.s.logits := row
                answer(st, whole)
                if (told) {
                    t |> equal(few.toks[0], whole.toks[0], "{what}, seed {seed}")
                }
            }
        }
    }
}

//! a context file of `kept`, its planes' bytes made up
def private write_context(t : T?; path : string; cut : ContextCut; kept : KeptContext) {
    let bytes = context_bytes(cut, kept)
    var written = 0l
    fopen(path, "wb") $(f) {
        written = write_context_header(f, cut, kept)
        var inscope planes <- [for (_ in range64(bytes - written)); 9u8]
        written += long_fwrite(f, planes)
    }
    t |> equal(written, bytes, "what a file of it takes")
}

[test(description = "A finished conversation out of the book and into another one with fewer places: the one that ended last, taken up as in its own slot; the slot it takes gives its rows to the extra cache, and a head that does not fit the driver, the drafter, the model or a stream is refused")]
def test_slots_saved_conversation(t : T?) {
    let VOCAB_ALL = 100000l
    var err = ""
    let dir = create_temp_directory("slots_saved", err)
    let path = path_join(dir, "a.ctx")
    var b <- stateful(2l, 2l)
    t |> equal(kept_last(b), -1l, "nothing ended")
    var inscope older <- toks(1l, 40l)
    var inscope prompt <- toks(2l, 50l)
    for (r in range64(4l)) {        // a picture's rows, which are no tokens of any vocabulary
        prompt[6l + r] = media_position_id(77ul, r)
    }
    var inscope reply <- toks(3l, 5l)
    var inscope s0 <- turn(b, 1l, older, reply)
    var inscope s1 <- turn(b, 2l, prompt, reply, [KeepAt(at = 20l, opening = true), KeepAt(at = 45l)])
    t |> equal(kept_last(b), s1.slot, "the one that ended last")
    var inscope kept <- kept_context(b, s1.slot)
    t |> equal([for (s in kept.states); "{s.save} {s.at} {s.opening}"], ["-1 {long_length(kept.rows)} false", "0 20 true", "1 45 false"], "its last row, the shared opening, its own")
    let cut = ContextCut(mark = 7l, planes = 2l, row_bytes = 4l, state_bytes = 16l)
    let pictured = kept.rows[7]
    kept.rows[7] = -1l
    write_context(t, path, cut, kept)
    t |> success(find(head_why(path, cut, CTX, VOCAB_ALL), "names token -1") >= 0, "no token and no row of a picture")
    kept.rows[7] = pictured
    write_context(t, path, cut, kept)
    for (other, why in [cut, ContextCut(mark = 8l, planes = 2l, row_bytes = 4l, state_bytes = 16l), ContextCut(mark = 7l, planes = 2l, row_bytes = 4l, state_bytes = 16l, ring_row_bytes = 4l),
            ContextCut(mark = 7l, drafter = 5l, planes = 2l, row_bytes = 4l, state_bytes = 16l)],
        ["", "another model", "another drafter", "another drafter"]) {
        let said = head_why(path, other, CTX, VOCAB_ALL)
        t |> success(empty(why) ? empty(said) : find(said, why) >= 0, "'{why}': {said}")
    }
    t |> success(find(head_why(path, cut, 40l, VOCAB_ALL), "a stream here 40") >= 0, "longer than a stream")
    t |> success(find(head_why(path, cut, CTX, 20005l), "names token 20005") >= 0, "a token this model has not")
    let ringed = ContextCut(mark = 7l, drafter = 5l, planes = 2l, row_bytes = 4l, state_bytes = 16l, ring_row_bytes = 4l, ring_rows = 8l)
    for (rows, why in [8l, 9l], ["", "is damaged"]) {
        kept.ring_lo = 2l
        kept.ring_to = 2l + rows
        write_context(t, path, ringed, kept)
        let said = head_why(path, ringed, CTX, VOCAB_ALL)
        t |> success(empty(why) ? empty(said) : find(said, why) >= 0, "{rows} rows of a drafter that keeps 8: {said}")
    }
    kept.ring_lo = 0l
    kept.ring_to = 0l
    // into another book
    var c <- make_slots(MemPlan(ctx = CTX, streams = 1l, checkpoints = 1l, extra_tokens = 1024l, extra_checkpoints = 4l), 4l, false, OPENER)
    var inscope s2 <- turn(c, 1l, older, reply)
    var inscope room <- make_room(c)
    t |> success(room.answer.state == BeginState.ok && !empty(room.away.rows), "what the slot had goes to the extra cache")
    t |> equal(kept_last(c), -1l, "and out of the slot")
    kept.states |> resize(2)            // one checkpoint is all this book has places for
    put_back(c, room.slot, kept)
    var inscope next := prompt
    next |> push_from(reply, toks(4l, 8l))
    starts(t, best_opening(c, next), room.slot, long_length(kept.rows), -1l)
    var inscope edited <- [for (i in range64(30l)); prompt[i]]
    edited |> push_from(toks(5l, 8l))
    starts(t, best_opening(c, edited), room.slot, 20l, 0l)
    let last = long_length(kept.rows)
    t |> equal(drop_kept(c).context, last, "a clear tells what a save can write no more")
    var inscope s3 <- opens(c, 5l, older)
    var inscope full <- make_room(c)
    t |> success(full.answer.state != BeginState.ok, "a stream has the only slot")
    rmdir_rec(dir)
    delete b
    delete c
}

//! why the driver of `cut` does not take the file
def private head_why(path : string; cut : ContextCut; ctx, vocab : int64) : string {
    var why = ""
    fopen(path, "rb") $(f) {
        var inscope kept : KeptContext
        why = read_context_header(f, path, cut, ctx, vocab, kept)
    }
    return why
}

[test(description = "A round drafts less far as drafts fail, down to one, and further again as they stand, up to the most allowed; the less often a draft has to stand, the further")]
def test_slots_draft_depth(t : T?) {
    for (worth, after_one in [0.15, 0.25], [4l, 3l]) {
        var d = DraftDepth(worth = worth, next = 7l)
        learn(d, 1l, 1l, 7l)
        t |> equal(d.next, after_one, "{worth}: one draft stood")
        for (stands, end in [false, true, false], [1l, 7l, 1l]) {
            for (_ in range(30)) {
                let was = d.next
                learn(d, was, stands ? was : 0l, 7l)
                t |> success(stands ? d.next >= was : d.next <= was, "{worth}: {was}, then {d.next}")
            }
            t |> equal(d.next, end, "{worth}: every draft {stands ? "stood" : "failed"}")
        }
        for (_ in range(30)) {
            learn(d, d.next, d.next, 3l)
        }
        t |> equal(d.next, 3l, "{worth}: no more than allowed")
    }
}
