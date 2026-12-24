options gen2
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require dasllama_llm/dasllama_slots
require dasllama/dasllama_sampler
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
    end_stream(b, 2l, StreamEnd())
    t |> equal(begin_stream(b, ask).answer.state, BeginState.ok, "the slot of the one that ended")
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
def test_slots_picks_alone(t : T?) {
    var inscope b <- dense(1l)
    var inscope one = TokenConstraintBox(constraint = new Admits(only = 1l))
    let samplers = [SamplingParams(), SamplingParams(), SamplingParams(temp = 0.5), SamplingParams(penalty = 1.1)]
    for (sampler, i in samplers, count()) {
        var ask = StreamAsk(id = 1l, sampler = sampler, constraint = i == 1 ? one.constraint : null)
        ask.prompt <- toks(1l, 20l)
        begin_stream(b, ask)
        t |> equal(picks_alone(b.slots[0]), i == 0, "temperature {sampler.temp}, penalty {sampler.penalty}, a grammar {i == 1}")
        end_stream(b, 1l, StreamEnd())
    }
}
