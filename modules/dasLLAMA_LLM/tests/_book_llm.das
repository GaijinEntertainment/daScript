options gen2
options _dasllama_internal = true
module _book_llm shared public

require dasllama_llm/dasllama_llm public
require dasllama_llm/dasllama_mem_plan public
require dasllama_llm/dasllama_slots public

// A model with the slot book and the extra cache a served family has, and that family's `info`. Its rows and states are numbers: a state
// is a hash of the tokens fed, a row is the state after it, and what a stream says next is read off its state. A row or a state copied
// from the wrong place, or not copied, changes the reply.

def after(state, tok : int64) : int64 => (state * 1000003l + tok + 1l) % 1000000007l
let FRESH = 7l
def private says(state : int64) : int64 => 100l + state % 900l

//! what a stream alone says after `prompt`
def said_alone(prompt : array<int64>; n : int64) : array<int64> {
    var state = FRESH
    for (tok in prompt) {
        state = after(state, tok)
    }
    var out : array<int64>
    out |> reserve(n)
    for (_ in range64(n)) {
        out |> push(says(state))
        state = after(state, out[long_length(out) - 1l])
    }
    return <- out
}

class BookText : LlmText {
    def override const piece(tok : int64) : string => " t{tok}"
}

class BookModel : LlmModel {
    words : BookText? = new BookText()
    plan : MemPlan
    any_row : bool              //! a stream starts after any row, else only where a state was left
    window : int64
    book : SlotBook = SlotBook()
    rows : array<int64>         //! a slot's context after another's, then the extra cache's
    states : array<int64>       //! a slot's own, one a slot, then their checkpoints, then the extra cache's
    from_extra : int64          //! streams that started from the extra cache
    broken : string             //! the first promise of the scheduler's that did not hold
    def BookModel(p : MemPlan; any : bool; most : int64) {
        plan = p
        any_row = any
        window = most
        book <- make_slots(p, 4l, any, 8l)
        rows |> resize(p.streams * p.ctx + p.extra_tokens)
        states |> resize(p.streams * (1l + p.checkpoints) + p.extra_checkpoints)
    }
    def override const info : LlmInfo =>
        LlmInfo(family = "book", home = "cpu", ctx = plan.ctx, max_streams = plan.streams, prefill_cap = window, prefill_joint = true, keeps_unclosed = true,
            shares_filed = !any_row, dim = 8l, chunk = window, chunk_idle = window)
    def override const text : LlmText const? => words
    def override const stats : LlmStats => LlmStats()
    def override const cached_len(prompt : array<int64>) : int64 => best_opening(book, prompt).rows
    def override cache_clear : CacheDropped => drop_kept(book)

    //! where a state is; slot -1 is the extra cache
    def const state_at(slot, save : int64) : int64 {
        return plan.streams * (1l + plan.checkpoints) + save if (slot < 0l)
        return save < 0l ? slot : plan.streams + slot * plan.checkpoints + save
    }
    def const row_at(slot, row : int64) : int64 => (slot < 0l ? plan.streams : slot) * plan.ctx + row

    def copy_rows(from, to, n : int64) {
        for (i in range64(n)) {
            rows[to + i] = rows[from + i]
        }
    }

    def override begin(var ask : StreamAsk) : BeginAnswer {
        var inscope s <- begin_stream(book, ask)
        return s.answer if (s.answer.state != BeginState.ok)
        for (r in s.away.rows) {
            copy_rows(row_at(s.slot, r.slot_row), row_at(-1l, r.cache_row), r.rows)
        }
        for (m in s.away.states) {
            states[state_at(-1l, m.place)] = states[state_at(s.slot, m.save)]
        }
        for (r in s.back) {
            copy_rows(row_at(-1l, r.cache_row), row_at(s.slot, r.slot_row), r.rows)
        }
        if (s.from.slot >= 0l && s.from.slot != s.slot) {
            copy_rows(row_at(s.from.slot, 0l), row_at(s.slot, 0l), s.from.rows)
        }
        from_extra += s.from.slot < 0l && s.from.rows > 0l ? 1l : 0l
        let state = (s.from.rows == 0l ? FRESH : any_row ? rows[row_at(s.slot, s.from.rows - 1l)] : states[state_at(s.from.slot, s.from.save)])
        states[s.slot] = state
        if (s.save >= 0l) {
            states[state_at(s.slot, s.save)] = state
        }
        return s.answer
    }

    def step(slot, tok : int64) {
        states[slot] = after(states[slot], tok)
        rows[row_at(slot, long_length(book.slots[slot].rows) - 1l)] = states[slot]
    }

    def override prefill(asks : array<PrefillAsk>) : void {
        var all = 0l
        for (a in asks) {
            all += a.rows
            let slot = held(book, a.id)
            var st & = unsafe(book.slots[slot])
            let goes_to = long_length(st.rows) + a.rows
            for (k in a.keep_at) {
                broken = k.at != goes_to && empty(broken) ? "a checkpoint asked at {k.at} in a call that ends at {goes_to}" : broken
            }
            for (_ in range64(a.rows)) {
                let save = feed_prompt(st, 1l, a.keep_at)
                step(slot, st.rows[long_length(st.rows) - 1l])
                if (save >= 0l) {
                    states[state_at(slot, save)] = states[slot]
                }
            }
        }
        broken = all > window && empty(broken) ? "{all} rows in a window of {window}" : broken
    }

    def override decode(asks : array<DecodeAsk>; var out : array<DecodeAnswer>) : void {
        out |> clear()
        out |> reserve(length(asks))
        for (a in asks) {
            let slot = held(book, a.id)
            var st & = unsafe(book.slots[slot])
            if (a.feed >= 0l) {
                feed_token(st, a.feed)
                step(slot, a.feed)
            }
            out |> emplace(DecodeAnswer(id = a.id, toks <- [says(states[slot])]))
        }
    }

    def override end(id : int64; how : StreamEnd) : void {
        end_stream(book, id, how)
    }
    def override drop_all : void {
        end_all(book)
    }
}
