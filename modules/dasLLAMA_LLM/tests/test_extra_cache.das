options gen2
options persistent_heap

require dastest/testing_boost public
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require dasllama_llm/dasllama_slots
require _book_llm   // after, FRESH: a state is a hash of the tokens fed
require daslib/random

// The extra cache under the slot book, with a driver whose rows and states are numbers: each stands for all the tokens up to
// it, so a row copied to a wrong place, too early or from a page somebody else has by now does not read as the prompt's own.
// No model and no device.

let private CTX = 4000l

struct private Rig {
    b : SlotBook = SlotBook()
    rows : array<int64>                 //! CTX a slot
    live : array<int64>
    saves : array<int64>                //! `checkpoints` a slot
    checkpoints : int64
    whole : array<bool>                 //! CTX a slot: a drafting head's row, which is made once the token behind it is fed
    extra_rows : array<int64>
    extra_whole : array<bool>
    extra_states : array<int64>
    id : int64
    moved : int64                       //! rows copied into the cache so far
}

def private rig(streams, checkpoints, extra, states : int64) : Rig {
    var r = Rig(checkpoints = checkpoints)
    r.b <- make_slots(MemPlan(ctx = CTX, streams = streams, checkpoints = checkpoints, extra_tokens = extra, extra_checkpoints = states), 4l, checkpoints == 0l, 8l)
    r.rows |> resize(streams * CTX)
    r.whole |> resize(streams * CTX)
    r.live |> resize(streams)
    r.saves |> resize(streams * checkpoints)
    r.extra_rows |> resize(extra)
    r.extra_whole |> resize(extra)
    r.extra_states |> resize(states)
    return <- r
}

def private dense(streams, extra : int64) : Rig => <- rig(streams, 0l, extra, 0l)

//! what stands after the first `n` of the tokens
def private stands_after(toks : array<int64>; n : int64) : int64 {
    var h = FRESH
    for (_, tok in range64(n), toks) {
        h = after(h, tok)
    }
    return h
}

//! `n` tokens no other `salt` has
def private toks(salt, n : int64) : array<int64> => <- [for (i in range64(n)); salt * 10000l + i]

def private joined(a, b : array<int64>) : array<int64> {
    var out := a
    out |> push_from(b)
    return <- out
}

//! the copies a start asks for, then what it says is in place is looked at row by row
def private take_opening(t : T?; var r : Rig; s : Start; prompt : array<int64>) {
    let row0 = s.slot * CTX
    for (m in s.away.rows) {
        for (i in range64(m.rows)) {
            r.extra_rows[m.cache_row + i] = r.rows[row0 + m.slot_row + i]
            r.extra_whole[m.cache_row + i] = r.whole[row0 + m.slot_row + i]
        }
        r.moved += m.rows
    }
    for (m in s.away.states) {
        r.extra_states[m.place] = m.save < 0l ? r.live[s.slot] : r.saves[s.slot * r.checkpoints + m.save]
    }
    for (m in s.back) {
        for (i in range64(m.rows)) {
            r.rows[row0 + m.slot_row + i] = r.extra_rows[m.cache_row + i]
            r.whole[row0 + m.slot_row + i] = r.extra_whole[m.cache_row + i]
        }
    }
    if (s.from.slot >= 0l) {
        for (i in range64(s.from.rows)) {
            r.rows[row0 + i] = r.rows[s.from.slot * CTX + i]
            r.whole[row0 + i] = r.whole[s.from.slot * CTX + i]
        }
    }
    let state = (s.from.rows == 0l ? 7l : r.b.any_row ? stands_after(prompt, s.from.rows) : s.from.slot < 0l ? r.extra_states[s.from.save]
        : s.from.save < 0l ? r.live[s.from.slot] : r.saves[s.from.slot * r.checkpoints + s.from.save])
    r.live[s.slot] = state
    if (s.save >= 0l) {
        r.saves[s.slot * r.checkpoints + s.save] = state
    }
    var h = FRESH
    var wrong, behind = -1l
    for (i in range64(s.from.rows)) {
        h = after(h, prompt[i])
        if (wrong < 0l && r.rows[row0 + i] != h) {
            wrong = i
        }
        if (behind < 0l && i < s.from.rows - 1l && !r.whole[row0 + i]) {
            behind = i
        }
    }
    t |> equal(wrong, -1l, "the first row that is not the prompt's")
    t |> equal(behind, -1l, "the first of a drafting head's rows, but for the last, that was filed before it was made")
    t |> equal(state, h, "the state after {s.from.rows} rows")
}

def private feed(var r : Rig; slot : int64; tok : int64) {
    r.live[slot] = after(r.live[slot], tok)
    let row = long_length(r.b.slots[slot].rows) - 1l
    r.rows[slot * CTX + row] = r.live[slot]
    r.whole[slot * CTX + row] = false
    if (row > 0l) {
        r.whole[slot * CTX + row - 1l] = true
    }
}

//! a whole turn, kept: what it started from
def private turn(t : T?; var r : Rig; prompt, reply : array<int64>; marks : array<KeepAt> = array<KeepAt>()) : Opening {
    var ask = StreamAsk(id = ++r.id)
    ask.prompt := prompt
    var inscope s <- begin_stream(r.b, ask)
    t |> equal(s.answer.state, BeginState.ok)
    take_opening(t, r, s, prompt)
    var st & = unsafe(r.b.slots[s.slot])
    for (i in range64(s.from.rows, long_length(prompt))) {
        let save = feed_prompt(st, 1l, marks)
        feed(r, s.slot, prompt[i])
        if (save >= 0l) {
            r.saves[s.slot * r.checkpoints + save] = r.live[s.slot]
        }
    }
    for (tok in reply) {
        feed_token(st, tok)
        feed(r, s.slot, tok)
    }
    end_stream(r.b, r.id, StreamEnd(keep = true, head = "{r.id}"))
    check_tree(t, r.b.extra)
    return s.from
}

//! every page there is hangs in one place, full where another goes on from it, used no later than the page ahead of it, and leads
//! to a state where one is needed
def private check_tree(t : T?; c : ExtraCache) {
    var inscope seen : table<int64; bool>
    var bad = 0l
    for (up in range64(-1l, long_length(c.pages))) {
        continue if (up >= 0l && c.pages[up].rows == 0l)
        var p = up < 0l ? c.first : c.pages[up].down
        while (p >= 0l) {
            let one & = unsafe(c.pages[p])
            if (key_exists(seen, p) || one.up != up || one.rows == 0l || (up >= 0l && (c.pages[up].rows != EXTRA_PAGE || one.used > c.pages[up].used))) {
                bad++
                break
            }
            seen |> insert(p, true)
            if (!c.any_row && one.down < 0l) {
                var states = 0
                for (s in c.states) {
                    states += s.page == p ? 1 : 0
                }
                bad += states == 0 ? 1l : 0l
            }
            p = one.next
        }
    }
    t |> equal(bad, 0l, "pages out of place")
    t |> equal(long_length(seen), held_pages(c), "pages held")
}

[test(description = "A conversation that lost its slot comes back from the extra cache whole, and is filed when it loses the slot, not before")]
def test_extra_cache_comes_back(t : T?) {
    var inscope said <- toks(9l, 40l)
    for (any_row in [true, false]) {
        var inscope r <- any_row ? dense(1l, 2048l) : rig(1l, 2l, 2048l, 4l)
        var inscope first <- toks(1l, 600l)
        turn(t, r, first, said)
        var inscope all <- joined(first, said)
        var inscope next <- joined(all, toks(2l, 30l))
        t |> equal(turn(t, r, next, said).slot, 0l, "the next turn goes on in place")
        t |> equal(r.moved, 0l, "a conversation in its slot is not copied")
        turn(t, r, toks(3l, 300l), said)
        t |> equal(r.moved, 710l, "one that loses it is")
        t |> equal(held_pages(r.b.extra), 3l)
        var inscope after_next <- joined(joined(next, said), toks(4l, 30l))
        t |> equal(best_opening(r.b, after_next).rows, 710l)
        t |> equal(best_opening(r.b, first).rows, any_row ? 599l : 0l, "the same prompt again: all but its last token, where any row will do")
        let back = turn(t, r, after_next, said)
        t |> equal([back.slot, back.rows], [-1l, 710l], "from the cache")
        t |> equal(long_length(kept_prompts(r.b)), 3l, "a slot and two of the cache")
        t |> equal(best_opening(r.b, after_next).slot, 0l, "the slot has as much of it by now")
        let gone = drop_kept(r.b)
        t |> equal([gone.parked, gone.pages, gone.checkpoints], [1l, 5l, any_row ? 0l : 3l], "the slot has a checkpoint of its own where it started from the cache")
        check_tree(t, r.b.extra)
        t |> equal(best_opening(r.b, after_next).rows, 0l)
        // back for a few tokens, then asked the same again: it is this conversation's own prompt, and goes on in place
        turn(t, r, first, said)
        turn(t, r, toks(3l, 300l), said)
        all |> push(5l)
        let moved = r.moved
        t |> equal(turn(t, r, all, said).slot, -1l)
        let filed = r.moved
        t |> equal(turn(t, r, all, said).slot, 0l)
        t |> equal([filed - moved, r.moved - filed], [340l, 0l])
    }
}

[test(description = "A conversation filed twice, each time longer, comes back with every row a drafting head made since, whether it was first filed up to a page's middle or its end")]
def test_extra_cache_filed_twice(t : T?) {
    var inscope said <- toks(9l, 20l)
    for (rows in [300l, 2l * EXTRA_PAGE]) {
        var inscope r <- rig(1l, 2l, 4096l, 8l)
        var inscope all <- joined(toks(1l, rows - 20l), said)
        turn(t, r, toks(1l, rows - 20l), said)
        for (i in range64(2l)) {
            turn(t, r, toks(5l + i, 40l), said)
            all |> push_from(toks(2l + i, 30l))
            let from = turn(t, r, all, said)
            t |> equal([from.slot, from.rows], [-1l, rows + i * 50l], "turn {i} after {rows} rows")
            all |> push_from(said)
        }
    }
}

[test(description = "Conversations that open alike share the cache's pages, and with no extra cache one that loses its slot is gone")]
def test_extra_cache_shares(t : T?) {
    var inscope said <- toks(9l, 20l)
    var inscope system <- toks(1l, 1024l)
    var inscope marks <- [KeepAt(at = 1024l, opening = true)]
    for (any_row in [true, false]) {
        var inscope r <- any_row ? dense(1l, 4096l) : rig(1l, 2l, 4096l, 8l)
        for (i in range64(5l)) {
            let from = turn(t, r, joined(system, toks(2l + i, 100l)), said, marks)
            t |> equal(from.rows, i == 0l ? 0l : 1024l, "any row {any_row}, conversation {i}")
        }
        t |> equal(held_pages(r.b.extra), 8l, "four pages of the opening, one each of the four that lost the slot")
        t |> equal(r.moved, 1024l + 4l * 120l, "the opening is copied once")
        // the slot is another conversation's: the opening comes off the cache, and no longer than it stands there
        turn(t, r, toks(8l, 50l), said)
        var inscope cut := system
        cut |> resize(700l)
        cut |> push_from(toks(10l, 60l))
        t |> equal(best_opening(r.b, cut).rows, any_row ? 700l : 0l)
        t |> equal(turn(t, r, joined(system, toks(11l, 60l)), said).rows, 1024l)
        if (!any_row) {
            t |> equal([for (c in r.b.slots[0].saves); c.opening; where c.at == 1024l], [true], "a shared opening off the cache is still one")
        }
    }
    var inscope none <- dense(1l, 0l)
    turn(t, none, system, said)
    turn(t, none, toks(3l, 50l), said)
    t |> equal(best_opening(none.b, system).rows, 0l)
}

[test(description = "Short of room, the conversation unused the longest goes first, its end ahead of its start, and one longer than the cache is filed as far as it goes")]
def test_extra_cache_makes_room(t : T?) {
    var inscope none : array<int64>
    var inscope r <- dense(1l, 6l * EXTRA_PAGE + 100l)
    var inscope first <- toks(1l, 700l)
    var inscope second <- toks(2l, 700l)
    turn(t, r, first, none)
    turn(t, r, second, none)
    turn(t, r, toks(3l, 300l), none)
    t |> equal(held_pages(r.b.extra), 6l, "the part of a page at the end is no page")
    // what is left of the first is listed as the first's still
    turn(t, r, toks(4l, 20l), none)
    let left <- [for (p in kept_prompts(r.b)); p; where p.preview == "1"]
    t |> equal([for (p in left); p.tokens], [256l])
    t |> success(!empty(left) && left[0].born_at != 0l, "with the time it was filed")
    first |> push(5l)
    second |> push(5l)
    t |> equal([best_opening(r.b, first).rows, best_opening(r.b, second).rows], [256l, 700l])
    var inscope long <- toks(5l, 3000l)
    turn(t, r, long, none)
    turn(t, r, toks(6l, 20l), none)
    t |> equal(best_opening(r.b, long).rows, 6l * EXTRA_PAGE)
    // the one whose rows are being taken makes no room for the one that leaves the slot
    turn(t, r, toks(7l, 1500l), none)
    let back = turn(t, r, long, none)
    t |> equal([back.slot, back.rows], [-1l, 5l * EXTRA_PAGE], "a page went to the 20 tokens")
    var inscope other <- toks(7l, 1501l)
    t |> equal(best_opening(r.b, other).rows, EXTRA_PAGE, "and that one alone is there to be had")
    // short of places for states, a conversation's end is kept ahead of its own checkpoints, and an opening ahead of those too
    var inscope s <- rig(1l, 3l, 4096l, 2l)
    var inscope marked <- toks(8l, 900l)
    turn(t, s, marked, toks(9l, 10l), [KeepAt(at = 300l, opening = true), KeepAt(at = 600l), KeepAt(at = 800l)])
    turn(t, s, toks(10l, 20l), none)
    marked |> push_from(toks(9l, 10l))
    marked |> push(5l)
    t |> equal(best_opening(s.b, marked).rows, 910l)
    marked |> resize(850l)
    t |> equal(best_opening(s.b, marked).rows, 300l)
}

[test(description = "Whatever conversations come, go on, go back and make room for each other, a stream starts from its own prompt's rows and state")]
def test_extra_cache_any_order(t : T?) {
    var seed = random_seed(1234)
    var inscope systems <- [for (i in range64(3l)); toks(50l + i, 200l + i * 200l)]
    for (any_row in [true, false]) {
        var inscope r <- any_row ? dense(2l, 5000l) : rig(2l, 3l, 5000l, 9l)
        var inscope talks : array<array<int64>>
        var from_cache = 0
        for (step in range64(400l)) {
            let pick = int64(random_int(seed) % 12)
            var inscope prompt : array<int64>
            var opening = 0l
            if (pick < long_length(talks) && long_length(talks[pick]) < CTX - 600l) {
                prompt := talks[pick]
                if (random_int(seed) % 4 == 0) {        // a client that takes its last words back
                    prompt |> resize(long_length(prompt) * 3l / 4l)
                }
            } else {
                prompt := systems[random_int(seed) % 3]
                opening = long_length(prompt)
            }
            prompt |> push_from(toks(100l + step, 1l + int64(random_int(seed) % 300)))
            let n = long_length(prompt)
            var inscope marks <- [KeepAt(at = opening, opening = true), KeepAt(at = n - n / 8l), KeepAt(at = n)]
            var inscope said <- toks(600l + step, int64(random_int(seed) % 200))
            from_cache += turn(t, r, prompt, said, marks).page >= 0l ? 1 : 0
            prompt |> push_from(said)
            if (pick < long_length(talks)) {
                talks[pick] := prompt
            } else {
                talks |> push_clone(prompt)
            }
        }
        t |> success(from_cache > 40, "any row {any_row}: {from_cache} of 400 turns came off the cache")
    }
}
