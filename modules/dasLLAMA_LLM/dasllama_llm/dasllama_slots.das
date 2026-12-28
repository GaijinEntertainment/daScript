options gen2
options _dasllama_internal = true

module dasllama_slots shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_gpu_tier   // SelLanding
require dasllama/dasllama_sampler
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_extra_cache public
require dasllama_llm/dasllama_mem_plan
require daslib/random
require math

//! Which stream sits where, and what of the last one is still there. A driver sets a slot aside for every stream at load; a slot's
//! rows outlive its stream, for the prompts that open with the same tokens, and go to the extra cache, where there is one, once
//! another prompt takes the slot. The book holds tokens, counts and samplers and copies nothing: the rows and states are the driver's.
//!
//!     var b <- make_slots(plan, vocab, any_row, opener)
//!     var s <- begin_stream(b, ask)           // s.answer is the server's; ok = the driver puts rows and state where `s` says
//!     let save = feed_prompt(st, n, keep_at)  // the prompt's next rows; the checkpoint to leave after them, -1 = none
//!     feed_token(st, tok)                     // a decode step's row
//!     end_stream(b, id, how)

//! what a model's settings ask of the memory plan
def mem_ask(how : LlmSettings) : MemAsk =>
    MemAsk(ctx = how.ctx > 0l ? how.ctx : AUTO, streams = how.streams > 0l ? how.streams : AUTO, checkpoints = how.checkpoints,
        extra_tokens = how.extra_tokens, extra_checkpoints = how.extra_checkpoints,
        extra_place = how.extra_host ? ExtraPlace.host : ExtraPlace.gpu)

//! a state left on the way, in the slot's place of the same number
struct Checkpoint {
    at : int64                          //! the rows it stands after; 0 = the place is free
    opening : bool                      //! other requests open with those rows
}

struct Slot {
    id : int64 = -1l                    //! the stream's; -1 = the slot is free
    ask : StreamAsk = StreamAsk()
    rows : array<int64>                 //! the token of each row in place, the free slot's too
    asked : int64                       //! the length of the last prompt; of one cut short, the rows that were read
    encode_us : int64                   //! the model's own time for the encode of the last prompt's pictures
    head : string                       //! its first words
    saves : array<Checkpoint>
    used : int64                        //! when its last stream began or ended, counted in both; 0 = nothing is kept
    born : int64                        //! ref_time_ticks of the end that kept the rows
    hits : int64
    last_hit : int64
    s : SamplerState = SamplerState()
}

struct SlotBook {
    slots : array<Slot>
    ctx : int64                         //! the rows of a slot
    any_row : bool                      //! a stream may start after any row; false = where a state stands alone: the last row, or a checkpoint
    opener : int64                      //! the last tokens of a prompt its next turn may write otherwise: the reply's opener
    clock : int64                       //! begins and ends so far
    extra : ExtraCache = ExtraCache()   //! no pages = there is none
}

//! rows of slot `slot`, or of the extra cache, a prompt opens with
struct Opening {
    slot : int64 = -1l
    page : int64 = -1l                  //! the cache's page of the last of them; -1 = they are a slot's
    rows : int64                        //! 0 = none
    save : int64 = -1l                  //! the slot's checkpoint, or the cache's state, that stands after them; -1 = the slot's own last row does
}

//! Where a stream begins, and the copies to make for it, in this order: `away` out of the slot, then the opening into it
struct Start {
    answer : BeginAnswer = BeginAnswer()    //! the server's; anything but ok took no slot
    slot : int64 = -1l
    from : Opening = Opening()          //! what it starts from; `from.slot == slot`: the rows are in place
    save : int64 = -1l                  //! the checkpoint of `slot` the copied opening's state is filed as, -1 = none
    away : PutAway = PutAway()          //! what the slot had, for the extra cache
    back : array<RowRun>                //! the rows of an opening the extra cache has
}

let private LEAST_OPENING = 16l         //! the fewest rows worth taking over from another stream
let private WORTH_WAITING = 256l        //! ... and worth waiting for while that stream is still on its prompt

def make_slots(plan : MemPlan; vocab : int64; any_row : bool; opener : int64) : SlotBook {
    var b = SlotBook(ctx = plan.ctx, any_row = any_row, opener = opener)
    b.extra <- make_extra_cache(plan, any_row)
    b.slots |> resize(plan.streams)
    for (st in b.slots) {
        st.id = -1l
        st.rows |> reserve(plan.ctx)
        st.saves |> resize(plan.checkpoints)
        st.s.logits |> resize(vocab)
        st.s.sample_scratch |> resize(vocab)
        st.s.recent |> reserve(plan.ctx)
        st.s.sel_ask_ids |> reserve(SEL_RECENT)
        st.s.cand |> reserve(NUCLEUS_SELECT_CAP)
    }
    return <- b
}

//! the slot of a stream there is
def held(b : SlotBook; id : int64) : int64 {
    for (st, i in b.slots, count()) {
        return int64(i) if (st.id == id)
    }
    panic("stream {id} was never begun")
}

//! the slot a stream takes and where it starts from; the ask is the slot's from an ok on, and stays the caller's before it
def begin_stream(var b : SlotBook; var ask : StreamAsk) : Start {
    let n = long_length(ask.prompt)
    if (n >= b.ctx) return <- refused("a {n}-token prompt does not fit a context of {b.ctx}")
    if (n == 0l) return <- refused("an empty prompt")
    let from = ask.no_cache ? Opening() : best_opening(b, ask.prompt)
    if (!ask.no_cache && b.any_row && opening_on_its_way(b, ask.prompt, from.rows)) return <- Start(answer = BeginAnswer(state = BeginState.wait))
    let goes_on = from.slot >= 0l && own_next_turn(b.slots[from.slot], from, b.opener)
    let at = goes_on ? from.slot : unused_longest(b)
    if (at < 0l) return <- Start(answer = BeginAnswer(state = BeginState.wait))
    var start = Start(slot = at, from = from)
    let now = ++b.clock
    if (from.slot >= 0l) {
        b.slots[from.slot].hits++
        b.slots[from.slot].last_hit = ref_time_ticks()
    } elif (from.rows > 0l) {
        start.back <- take_cached(b.extra, CacheHit(page = from.page, rows = from.rows, state = from.save), now)
    }
    if (!goes_on) {
        start.away <- vacate(b, at, now)
    }
    var st & = unsafe(b.slots[at])
    drop_saves(st, at == from.slot ? from.rows : 0l)
    if (from.rows > 0l && at != from.slot && !empty(st.saves)) {
        start.save = 0l
        st.saves[0] = Checkpoint(at = from.rows, opening = from.slot >= 0l || b.extra.states[from.save].opening)
    }
    st.rows |> resize(from.rows)
    for (row, tok in st.rows, ask.prompt) {
        row = tok
    }
    st.id = ask.id
    st.asked = n
    st.encode_us = 0l
    st.used = now
    st.s.rng = random_seed(ask.seed != 0 ? ask.seed : 1234)
    st.s.recent |> clear()
    st.s.constrain = ask.constraint
    st.s.constrain_dead = false
    st.ask <- ask
    start.answer = BeginAnswer(state = BeginState.ok, cached = from.rows, keeps = st.ask.no_cache ? 0l : long_length(st.saves))
    return <- start
}

//! what the extra cache takes of slot `at` before another prompt has it
def private vacate(var b : SlotBook; at, now : int64) : PutAway {
    let st & = unsafe(b.slots[at])
    if (long_length(st.rows) < LEAST_OPENING) return <- PutAway()
    var inscope states <- states_of(st)
    return <- put_away(b.extra, st.rows, states, st.head, now)
}

def private refused(why : string) : Start => <- Start(answer = BeginAnswer(state = BeginState.refused, why = why))

//! the states a slot has, the most wanted first: the last row's, shared openings', the conversation's own from its end back
def private states_of(st : Slot) : array<SlotState> {
    var states <- [for (c, i in st.saves, count()); SlotState(save = int64(i), at = c.at, opening = c.opening); where c.at > 0l]
    sort(states) $(a, b) => a.opening != b.opening ? a.opening : a.at > b.at
    states |> push(SlotState(at = long_length(st.rows)), 0)
    return <- states
}

def private same_opening(a, b : array<int64>) : int64 {
    var n = 0l
    for (x, y in a, b) {
        break if (x != y)
        n++
    }
    return n
}

//! The most rows of this prompt a stream may start after in any slot, or in the extra cache where it has more; the last token is
//! always left to feed. Of equal ones, the slot the prompt goes on in: any other would be copied, and the copy costs some
//! conversation its rows
def best_opening(b : SlotBook; prompt : array<int64>) : Opening {
    var best = Opening()
    for (st, i in b.slots, count()) {
        continue if (st.id >= 0l && st.ask.no_cache)
        let same = min(same_opening(st.rows, prompt), long_length(prompt) - 1l)
        for (j in range64(-1l, long_length(st.saves))) {
            let stands = j < 0l ? long_length(st.rows) : st.saves[j].at
            let n = b.any_row ? min(stands, same) : stands
            continue if (n > same || n < max(LEAST_OPENING, best.rows))
            let o = Opening(slot = int64(i), rows = n, save = j)
            if (n > best.rows || worth(b, o) > worth(b, best)) {
                best = o
            }
        }
    }
    let hit = find_cached(b.extra, prompt, long_length(prompt) - 1l)
    return hit.rows < LEAST_OPENING || hit.rows <= best.rows ? best : Opening(page = hit.page, rows = hit.rows, save = hit.state)
}

//! of two openings of one length, the better to start from: the prompt's own conversation, a free slot, a running stream
def private worth(b : SlotBook; o : Opening) : int64 {
    let st & = unsafe(b.slots[o.slot])
    return own_next_turn(st, o, b.opener) ? 2l : st.id < 0l ? 1l : 0l
}

//! a stream still on its prompt is about to have rows this one opens with too, many more than the `have` there are now
def private opening_on_its_way(b : SlotBook; prompt : array<int64>; have : int64) : bool {
    for (st in b.slots) {
        continue if (st.id < 0l || st.ask.no_cache || long_length(st.rows) >= long_length(st.ask.prompt))
        let n = min(same_opening(st.ask.prompt, prompt), long_length(prompt) - 1l)
        return true if (long_length(st.rows) < n && n >= have + WORTH_WAITING)
    }
    return false
}

//! the free slot unused the longest, -1 = none is free
def private unused_longest(b : SlotBook) : int64 {
    var at = -1l
    for (st, i in b.slots, count()) {
        if (st.id < 0l && (at < 0l || st.used < b.slots[at].used)) {
            at = int64(i)
        }
    }
    return at
}

//! The next turn of a free slot's conversation opens with that slot's whole prompt, and goes on in place. An opening other
//! requests share is no turn of this conversation's, however short the message that followed it
def private own_next_turn(st : Slot; from : Opening; opener : int64) : bool =>
    st.id < 0l && from.rows + opener >= st.asked && (from.save < 0l || !st.saves[from.save].opening)

//! no checkpoint past `rows` rows stands any more
def private drop_saves(var st : Slot; rows : int64) {
    for (c in st.saves) {
        if (c.at > rows) {
            c.at = 0l
        }
    }
}

//! The place a checkpoint takes: a free one, or the one that is least missed - a conversation's own ahead of an opening other
//! requests share, the shorter first
def private place_save(var st : Slot; keep : KeepAt) : int64 {
    var at = 0l
    for (c, i in st.saves, count()) {
        let old & = unsafe(st.saves[at])
        if (c.at == 0l ? old.at != 0l : (old.at != 0l && (c.opening != old.opening ? old.opening : c.at < old.at))) {
            at = int64(i)
        }
    }
    st.saves[at] = Checkpoint(at = keep.at, opening = keep.opening)
    return at
}

//! a checkpoint to leave on the way through the rows just fed
struct Mark {
    row : int64                         //! after so many of them
    save : int64                        //! in the slot's place of this number
}

//! the next `n` rows of the prompt; the checkpoint to leave after the last of them, -1 = none
def feed_prompt(var st : Slot; n : int64; keep_at : array<KeepAt>) : int64 {
    var inscope none : array<Mark>
    let save = feed_prompt(st, n, keep_at, none)
    verify(empty(none), "a checkpoint inside the rows of a driver that keeps none there")
    return save
}

//! ... for a driver that keeps some inside a call's rows too, `LlmInfo.keep_inside` of them: those are added to `marks`
def feed_prompt(var st : Slot; n : int64; keep_at : array<KeepAt>; var marks : array<Mark>) : int64 {
    let others = length(marks)
    let was = long_length(st.rows)
    st.rows |> resize(was + n)
    for (i in range64(was, was + n)) {
        st.rows[i] = st.ask.prompt[i]
    }
    var save = -1l
    for (keep in keep_at) {
        continue if (keep.at <= was || keep.at > was + n || empty(st.saves))
        let place = place_save(st, keep)
        for (i in range(others, length(marks))) {
            if (marks[i].save == place) {       // the later one has its place
                marks |> erase(i)
                break
            }
        }
        if (keep.at == was + n) {
            save = place
        } else {
            marks |> push(Mark(row = keep.at - was, save = place))
            save = save == place ? -1l : save
        }
    }
    return save
}

def feed_token(var st : Slot; tok : int64) {
    st.rows |> push(tok)
}

def is_argmax(st : Slot) : bool => st.s.constrain == null && sampler_is_argmax(st.ask.sampler)

//! what a row's token is drawn from; a step carries every one its rows need
bitfield Draws {
    best            //! its best token: a device finds it by itself
    top             //! its largest logits: a device picks them out
    row             //! every logit
}

//! what the stream's next token is drawn from; `top_ok` = the device has the kernel that picks a row's largest logits out
def draws_from(st : Slot; top_ok : bool) : Draws {
    return Draws.best if (is_argmax(st))
    let how & = unsafe(st.ask.sampler)
    return top_ok && sel_confined(how, long_length(st.s.logits)) && sel_serves(st.s, how, 0l) ? Draws.top : Draws.row
}

//! the device can find by itself the stream's next token, drawn `from`: its best one, or the host's own draw from its largest logits
def found_alone(st : Slot; from : Draws) : bool => from.best || (from.top && sel_draw_serves(st.ask.sampler, long_length(st.s.logits)))

//! the random state of the stream's draw `past` tokens after its next
def rng_after(st : Slot; past : int64) : int4 {
    var rng = st.s.rng
    for (_ in range64(past)) {
        random_int(rng)
    }
    return rng
}

let private NO_IDS : array<int64>

//! what the stream asks of the kernel that picks the largest logits of its row, row `r` of the asks at `asks`
def ask_top(var st : Slot; var asks : void?; r : int64) {
    sel_ask_row(st.s, st.ask.sampler, NO_IDS, 0l, asks, r)
}

//! the token the largest logits of row `r` give, the same the whole row does; false where they do not settle it: the row has to land
def answer_top(var st : Slot; top : SelLanding; r : int64; var ans : DecodeAnswer) : bool {
    return false if (!landed_row(st.s, st.ask.sampler, top, r, long_length(st.s.logits)))
    ans.toks |> push(draw_candidates(st.s))
    return true
}

//! the token the slot's logits give, none where the constraint admits none
def answer(var st : Slot; var ans : DecodeAnswer) {
    let tok = sample_next(st.s, st.ask.sampler)
    if (tok >= 0l) {
        ans.toks |> push(tok)
    }
}

//! How far a stream's next round drafts: on for as long as its last draft stands often enough, by how the drafts did of late
struct DraftDepth {
    worth : float               //! a draft that stands less often than this costs a round more than it gives
    next : int64                //! the tokens the next round drafts
    hits : float = 0.6          //! how often a draft stands where all before it did
}

let private LATEST = 0.125      //! what one draft weighs in that

//! `stood` of a round's `n` drafts did, and the next may draft `most`
def learn(var d : DraftDepth; n, stood, most : int64) {
    for (_ in range64(stood)) {
        d.hits += (1.0 - d.hits) * LATEST
    }
    if (stood < n) {
        d.hits -= d.hits * LATEST
    }
    d.next = 1l
    var odds = d.hits * d.hits
    while (d.next < most && odds > d.worth) {
        d.next++
        odds *= d.hits
    }
}

//! kept, the rows wait in the free slot for a prompt that opens with them
def end_stream(var b : SlotBook; id : int64; how : StreamEnd) {
    var st & = unsafe(b.slots[held(b, id)])
    if (how.keep) {
        st.asked = min(st.asked, long_length(st.rows))      // a prompt cut short counts as the part that was read: sent again, it goes on in place
        st.used = ++b.clock
        st.born = ref_time_ticks()
        st.hits = 0l
        st.last_hit = 0l
        st.head = clone_string(how.head)
    } else {
        forget(st)
    }
    free_slot(st)
}

//! ... and nothing is kept
def end_all(var b : SlotBook) {
    for (st in b.slots) {
        forget(st)
        free_slot(st)
    }
}

def private free_slot(var st : Slot) {
    st.id = -1l
    st.s.constrain = null
    delete st.ask
}

def private forget(var st : Slot) {
    st.rows |> clear()
    drop_saves(st, 0l)
    st.used = 0l
    st.asked = 0l
}

def private keeps_rows(st : Slot) : bool => st.id < 0l && !empty(st.rows)

//! what the free slots still have, then what the extra cache has
def kept_prompts(b : SlotBook) : array<CachedPrompt> {
    var kept <- [for (st in b.slots); CachedPrompt(tokens = long_length(st.rows), hits = st.hits, born_at = st.born, last_hit_at = st.last_hit, preview = st.head);
        where keeps_rows(st)]
    kept |> push_from(cached_prompts(b.extra))
    return <- kept
}

//! A finished conversation out of its slot, or into one
struct KeptContext {
    rows : array<int64>
    asked : int64                       //! `Slot`'s
    head : string
    states : array<SlotState>           //! the one after its last row (save = -1), then its checkpoints, the most wanted first
    ring_lo : int64                     //! the rows a block drafter's ring has of it: none where the two are the same
    ring_to : int64
}

//! the free slot of the conversation that ended last, -1 = none is kept
def kept_last(b : SlotBook) : int64 {
    var at = -1l
    for (st, i in b.slots, count()) {
        if (keeps_rows(st) && (at < 0l || st.used > b.slots[at].used)) {
            at = int64(i)
        }
    }
    return at
}

def kept_context(b : SlotBook; slot : int64) : KeptContext {
    let st & = unsafe(b.slots[slot])
    return <- KeptContext(rows := st.rows, asked = st.asked, head = st.head, states <- states_of(st))
}

//! A free slot for a conversation from elsewhere, and nothing in it any more: what it had goes `away`. No free one = the answer is not ok
def make_room(var b : SlotBook) : Start {
    let at = unused_longest(b)
    if (at < 0l) return <- refused("every slot has a stream")
    let now = ++b.clock
    var start = Start(slot = at)
    start.away <- vacate(b, at, now)
    forget(b.slots[at])
    start.answer.state = BeginState.ok
    return <- start
}

//! ... and the conversation is in it, as if it had just ended there. Its state i + 1 stands in checkpoint i: those there is no place for were
//! dropped by the caller
def put_back(var b : SlotBook; slot : int64; var kept : KeptContext) {
    var st & = unsafe(b.slots[slot])
    for (s in kept.states) {
        if (s.save >= 0l) {
            st.saves[s.save] = Checkpoint(at = s.at, opening = s.opening)
        }
    }
    st.asked = kept.asked
    st.head = clone_string(kept.head)
    st.rows |> clear()                  // it has room for a whole context, reserved at load
    st.rows |> push_from(kept.rows)
    st.used = ++b.clock
    st.born = ref_time_ticks()
    st.hits = 0l
    st.last_hit = 0l
}

def drop_kept(var b : SlotBook) : CacheDropped {
    var gone = drop_cached(b.extra)
    let last = kept_last(b)
    if (last >= 0l) {
        gone.context = long_length(b.slots[last].rows)
    }
    for (st in b.slots) {
        if (keeps_rows(st)) {
            gone.parked++
            for (c in st.saves) {
                gone.checkpoints += c.at > 0l ? 1l : 0l
            }
            forget(st)
        }
    }
    return gone
}
