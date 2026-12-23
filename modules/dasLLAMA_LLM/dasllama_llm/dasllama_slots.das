options gen2
options _dasllama_internal = true

module dasllama_slots shared public

require dasllama/dasllama_lint public
require dasllama/dasllama_sampler
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require daslib/random
require math

//! Which stream sits where, and what of the last one is still there. A driver sets a slot aside for every stream at load; a slot's
//! rows outlive its stream, for the prompts that open with the same tokens. The book holds tokens and counts alone and copies
//! nothing: the rows and states are the driver's.
//!
//!     var b <- make_slots(plan, vocab, any_row, opener)
//!     let s = begin_stream(b, ask)            // s.answer is the server's; ok = the driver puts rows and state where `s` says
//!     let save = feed_prompt(st, n, keep_at)  // the prompt's next rows; the checkpoint to leave after them, -1 = none
//!     feed_token(st, tok)                     // a decode step's row
//!     end_stream(b, id, how)

//! a state left on the way, in the slot's place of the same number
struct Checkpoint {
    at : int64                          //! the rows it stands after; 0 = the place is free
    opening : bool                      //! other requests open with those rows
}

struct Slot {
    id : int64 = -1l                    //! the stream's; -1 = the slot is free
    ask : StreamAsk = StreamAsk()
    rows : array<int64>                 //! the token of each row in place, the free slot's too
    asked : int64                       //! the length of the last prompt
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
}

//! rows of slot `slot` a prompt opens with
struct Opening {
    slot : int64 = -1l
    rows : int64                        //! 0 = none
    save : int64 = -1l                  //! the checkpoint that stands after them; -1 = the slot's own last row does
}

//! where a stream begins
struct Start {
    answer : BeginAnswer = BeginAnswer()    //! the server's; anything but ok took no slot
    slot : int64 = -1l
    from : Opening = Opening()          //! what it starts from; `from.slot == slot`: the rows are in place
    save : int64 = -1l                  //! the checkpoint of `slot` the copied opening's state is filed as, -1 = none
}

let private LEAST_OPENING = 16l         //! the fewest rows worth taking over from another stream
let private WORTH_WAITING = 256l        //! ... and worth waiting for while that stream is still on its prompt

def make_slots(plan : MemPlan; vocab : int64; any_row : bool; opener : int64) : SlotBook {
    var b = SlotBook(ctx = plan.ctx, any_row = any_row, opener = opener)
    b.slots |> resize(plan.streams)
    for (st in b.slots) {
        st.id = -1l
        st.rows |> reserve(plan.ctx)
        st.saves |> resize(plan.checkpoints)
        st.s.logits |> resize(vocab)
        st.s.sample_scratch |> resize(vocab)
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
    if (n >= b.ctx) return refused("a {n}-token prompt does not fit a context of {b.ctx}")
    if (n == 0l) return refused("an empty prompt")
    let from = ask.no_cache ? Opening() : best_opening(b, ask.prompt)
    if (!ask.no_cache && b.any_row && opening_on_its_way(b, ask.prompt, from.rows)) return Start(answer = BeginAnswer(state = BeginState.wait))
    let at = slot_for(b, from)
    if (at < 0l) return Start(answer = BeginAnswer(state = BeginState.wait))
    if (from.rows > 0l) {
        b.slots[from.slot].hits++
        b.slots[from.slot].last_hit = ref_time_ticks()
    }
    var st & = unsafe(b.slots[at])
    drop_saves(st, at == from.slot ? from.rows : 0l)
    var save = -1l
    if (from.rows > 0l && at != from.slot && !empty(st.saves)) {
        save = 0l
        st.saves[0] = Checkpoint(at = from.rows, opening = true)
    }
    st.rows |> resize(from.rows)
    for (row, tok in st.rows, ask.prompt) {
        row = tok
    }
    st.id = ask.id
    st.asked = n
    st.used = ++b.clock
    st.s.rng = random_seed(ask.seed != 0 ? ask.seed : 1234)
    st.s.recent |> clear()
    st.s.constrain = ask.constraint
    st.s.constrain_dead = false
    st.ask <- ask
    return Start(answer = BeginAnswer(state = BeginState.ok, cached = from.rows, keeps = st.ask.no_cache ? 0l : long_length(st.saves)),
        slot = at, from = from, save = save)
}

def private refused(why : string) : Start => Start(answer = BeginAnswer(state = BeginState.refused, why = why))

def private same_opening(a, b : array<int64>) : int64 {
    var n = 0l
    for (x, y in a, b) {
        break if (x != y)
        n++
    }
    return n
}

//! The most rows of this prompt a stream may start after in any slot; the last token is always left to feed. Of equal ones, the
//! slot the prompt goes on in: any other would be copied, and the copy costs some conversation its rows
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
    return best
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

//! The free slot a stream takes, -1 = none. The next turn of a slot's own conversation - it opens with that slot's whole
//! prompt - goes on in place; any other prompt takes the slot unused the longest, and copies its opening there
def private slot_for(b : SlotBook; from : Opening) : int64 {
    return from.slot if (from.rows > 0l && own_next_turn(b.slots[from.slot], from, b.opener))
    var at = -1l
    for (st, i in b.slots, count()) {
        if (st.id < 0l && (at < 0l || st.used < b.slots[at].used)) {
            at = int64(i)
        }
    }
    return at
}

//! an opening other requests share is no turn of this conversation's, however short the message that followed it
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

//! the next `n` rows of the prompt; the checkpoint to leave after the last of them, -1 = none
def feed_prompt(var st : Slot; n : int64; keep_at : array<KeepAt>) : int64 {
    let was = long_length(st.rows)
    st.rows |> resize(was + n)
    for (i in range64(was, was + n)) {
        st.rows[i] = st.ask.prompt[i]
    }
    var save = -1l
    for (keep in keep_at) {
        if (keep.at == was + n && !empty(st.saves)) {
            save = place_save(st, keep)
        }
    }
    return save
}

def feed_token(var st : Slot; tok : int64) {
    st.rows |> push(tok)
}

//! a bare argmax is the stream's token: a device may pick it by itself
def picks_alone(st : Slot) : bool => st.s.constrain == null && sampler_is_argmax(st.ask.sampler)

//! the token the slot's logits give, none where the constraint admits none
def answer(var st : Slot; var ans : DecodeAnswer) {
    let tok = sample_next(st.s, st.ask.sampler)
    if (tok >= 0l) {
        ans.toks |> push(tok)
    }
}

//! kept, the rows wait in the free slot for a prompt that opens with them
def end_stream(var b : SlotBook; id : int64; how : StreamEnd) {
    var st & = unsafe(b.slots[held(b, id)])
    if (how.keep) {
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

//! what the free slots still have
def kept_prompts(b : SlotBook) : array<CachedPrompt> =>
    <- [for (st in b.slots); CachedPrompt(tokens = long_length(st.rows), hits = st.hits, born_at = st.born, last_hit_at = st.last_hit, preview = st.head);
        where keeps_rows(st)]

def drop_kept(var b : SlotBook) : CacheDropped {
    var gone = CacheDropped()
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
