options gen2
options _dasllama_internal = true

module dasllama_extra_cache shared public

require dasllama/dasllama_lint public
require dasllama_llm/dasllama_llm
require dasllama_llm/dasllama_mem_plan
require math

//! The conversations that lost their slot. Rows set aside at load, in pages of `EXTRA_PAGE`, and places for states: a page goes on
//! from the page ahead of it, so prompts that open alike share their first pages. The least lately used go when room is short, a
//! conversation's end first. Tokens and counts alone, as in the slot book that asks it: the copies are the driver's.

struct CachePage {
    up : int64 = -1l                    //! the page its rows go on from; -1 = they open a prompt
    down : int64 = -1l                  //! the first of the pages that go on from it
    next : int64 = -1l                  //! the next page that goes on from `up`
    rows : int64                        //! 0 = the page is free
    used : int64                        //! the clock of the last begin that filed or took it; no page is used later than its `up`
    head : string                       //! whose rows they are: the conversation's that was filed over them last
    born : int64
    hits : int64
    last_hit : int64
}

struct CacheState {
    page : int64 = -1l                  //! the page of the row it stands after; -1 = the place is free
    at : int64                          //! ... and that row's place in the prompt
    opening : bool                      //! other requests open with those rows
    used : int64
}

struct ExtraCache {
    pages : array<CachePage>
    toks : array<int64>                 //! the token of each row, page by page
    states : array<CacheState>
    any_row : bool                      //! a stream may start after any row; false = after a state alone, and a page that leads to none goes
    first : int64 = -1l                 //! the first of the pages that open a prompt
    last : int64 = -1l                  //! the page taken last: the next is looked for behind it, so a conversation's rows lie together
    idle : int64                        //! free pages
}

//! `rows` rows that lie together on both sides
struct RowRun {
    slot_row : int64
    cache_row : int64
    rows : int64
}

//! a state a slot has: its checkpoint `save`, or the one after its last row (-1)
struct SlotState {
    save : int64 = -1l
    at : int64
    opening : bool
}

struct StateMove {
    save : int64                        //! as in `SlotState`
    at : int64
    place : int64                       //! of the cache
}

//! what of a slot the cache takes
struct PutAway {
    rows : array<RowRun>
    states : array<StateMove>
}

struct CacheHit {
    page : int64 = -1l
    rows : int64                        //! 0 = none
    state : int64 = -1l                 //! the one that stands after them
}

def make_extra_cache(plan : MemPlan; any_row : bool) : ExtraCache {
    var c = ExtraCache(any_row = any_row, idle = plan.extra_tokens / EXTRA_PAGE)
    c.pages |> resize(c.idle)
    for (p in c.pages) {
        p = CachePage()
    }
    c.toks |> resize(c.idle * EXTRA_PAGE)
    c.states |> resize(plan.extra_checkpoints)
    for (s in c.states) {
        s = CacheState()
    }
    return <- c
}

def held_pages(c : ExtraCache) : int64 => long_length(c.pages) - c.idle

def private first_after(c : ExtraCache; up : int64) : int64 => up < 0l ? c.first : c.pages[up].down

//! the rows of `page` that say what `toks` says from `at` on, ahead of `to`
def private same_rows(c : ExtraCache; page : int64; toks : array<int64>; at, to : int64) : int64 {
    let n = min(c.pages[page].rows, to - at)
    let row0 = page * EXTRA_PAGE
    var i = 0l
    while (i < n && c.toks[row0 + i] == toks[at + i]) {
        i++
    }
    return i
}

//! the most of the first `to` tokens a stream may start after
def find_cached(c : ExtraCache; toks : array<int64>; to : int64) : CacheHit {
    var hit = CacheHit()
    var up = -1l
    for (at in range64(0l, to / EXTRA_PAGE + 1l)) {
        let row = at * EXTRA_PAGE
        var whole = -1l
        var p = first_after(c, up)
        while (p >= 0l) {
            let same = same_rows(c, p, toks, row, to)
            if (c.any_row) {
                if (row + same > hit.rows) {
                    hit = CacheHit(page = p, rows = row + same)
                }
            } else {
                for (s, i in c.states, count()) {
                    if (s.page == p && s.at <= row + same && s.at > hit.rows) {
                        hit = CacheHit(page = p, rows = s.at, state = int64(i))
                    }
                }
            }
            if (same == EXTRA_PAGE) {
                whole = p
            }
            p = c.pages[p].next
        }
        break if (whole < 0l)
        up = whole
    }
    return hit
}

//! the rows of a hit, to copy into a slot; they and their state stay while the clock stands at `now`
def take_cached(var c : ExtraCache; hit : CacheHit; now : int64) : array<RowRun> {
    if (hit.state >= 0l) {
        c.states[hit.state].used = now
    }
    var inscope path : array<int64>
    var p = hit.page
    while (p >= 0l) {
        c.pages[p].used = now
        c.pages[p].hits++
        c.pages[p].last_hit = ref_time_ticks()
        path |> push(p)
        p = c.pages[p].up
    }
    var runs : array<RowRun>
    let n = long_length(path)
    for (i in range64(n)) {
        let row = i * EXTRA_PAGE
        add_run(runs, RowRun(slot_row = row, cache_row = path[n - 1l - i] * EXTRA_PAGE, rows = min(EXTRA_PAGE, hit.rows - row)))
    }
    return <- runs
}

def private add_run(var runs : array<RowRun>; r : RowRun) {
    if (!empty(runs)) {
        var last & = unsafe(runs[length(runs) - 1])
        if (last.slot_row + last.rows == r.slot_row && last.cache_row + last.rows == r.cache_row) {
            last.rows += r.rows
            return
        }
    }
    runs |> push(r)
}

//! Files a slot's rows, and those of its states there is a place for: `states` come the most wanted first. What the clock says
//! was used `now` makes no room, so a conversation longer than what is left is filed up to there. The row ahead of the first new one
//! goes along again: a drafting head makes its row for a token when the next is fed, so the last row filed before was not made yet
def put_away(var c : ExtraCache; toks : array<int64>; states : array<SlotState>; head : string; now : int64) : PutAway {
    var away = PutAway()
    return <- away if (empty(c.pages))
    let to = long_length(toks)
    var inscope path : array<int64>
    for (i in range64((to + EXTRA_PAGE - 1l) / EXTRA_PAGE)) {
        let row = i * EXTRA_PAGE
        let want = min(EXTRA_PAGE, to - row)
        let up = i == 0l ? -1l : path[i - 1l]
        var p = page_that_goes_on(c, up, toks, row, row + want)
        let have = p < 0l ? 0l : min(c.pages[p].rows, want)
        if (p < 0l) {
            p = take_page(c, up, now)
            break if (p < 0l)
        }
        if (have < want) {
            for (k in range64(have, want)) {
                c.toks[p * EXTRA_PAGE + k] = toks[row + k]
            }
            c.pages[p].rows = want
            if (have > 0l) {
                add_run(away.rows, RowRun(slot_row = row + have - 1l, cache_row = p * EXTRA_PAGE + have - 1l, rows = 1l))
            } elif (up >= 0l && empty(away.rows) && c.pages[p].next < 0l) {        // where another page goes on from there the row was made by then
                add_run(away.rows, RowRun(slot_row = row - 1l, cache_row = (up + 1l) * EXTRA_PAGE - 1l, rows = 1l))
            }
            add_run(away.rows, RowRun(slot_row = row + have, cache_row = p * EXTRA_PAGE + have, rows = want - have))
        }
        c.pages[p].used = now
        c.pages[p].head = head
        c.pages[p].born = ref_time_ticks()
        path |> push(p)
    }
    return <- away if (empty(path))
    let end = path[length(path) - 1]
    for (s in states) {
        let i = (s.at - 1l) / EXTRA_PAGE
        continue if (i >= long_length(path))
        let place = take_place(c, CacheState(page = path[i], at = s.at, opening = s.opening, used = now))
        if (place >= 0l) {
            away.states |> push(StateMove(save = s.save, at = s.at, place = place))
        }
    }
    if (leads_nowhere(c, end, now + 1l)) {
        let_go(c, end, now + 1l)
    }
    return <- away
}

//! the page after `up` that says the same as toks[at, to), as far as the shorter of the two goes; -1 = none
def private page_that_goes_on(c : ExtraCache; up : int64; toks : array<int64>; at, to : int64) : int64 {
    var p = first_after(c, up)
    while (p >= 0l && same_rows(c, p, toks, at, to) != min(c.pages[p].rows, to - at)) {
        p = c.pages[p].next
    }
    return p
}

//! a page that goes on from `up`: a free one, or the least lately used of those nothing goes on from; -1 = all were used `now`
def private take_page(var c : ExtraCache; up, now : int64) : int64 {
    if (c.idle == 0l) {
        var old = -1l
        for (p, i in c.pages, count()) {
            if (p.down < 0l && p.used < now && (old < 0l || p.used < c.pages[old].used)) {
                old = int64(i)
            }
        }
        return -1l if (old < 0l)
        let_go(c, old, now)
    }
    let n = long_length(c.pages)
    var at = (c.last + 1l) % n
    while (c.pages[at].rows != 0l) {
        at = (at + 1l) % n
    }
    c.pages[at] = CachePage(up = up, next = first_after(c, up))
    if (up < 0l) {
        c.first = at
    } else {
        c.pages[up].down = at
    }
    c.last = at
    c.idle--
    return at
}

//! where a state is needed, a page no state stands in and nothing goes on from is no use to anyone
def private leads_nowhere(c : ExtraCache; page, now : int64) : bool {
    return false if (c.any_row || c.pages[page].down >= 0l || c.pages[page].used >= now)
    for (s in c.states) {
        return false if (s.page == page)
    }
    return true
}

//! frees a page nothing goes on from, and those ahead of it that lead nowhere without it
def private let_go(var c : ExtraCache; page, now : int64) {
    var at = page
    while (true) {
        let up = c.pages[at].up
        if (first_after(c, up) != at) {
            var p = first_after(c, up)
            while (c.pages[p].next != at) {
                p = c.pages[p].next
            }
            c.pages[p].next = c.pages[at].next
        } elif (up < 0l) {
            c.first = c.pages[at].next
        } else {
            c.pages[up].down = c.pages[at].next
        }
        for (s in c.states) {
            if (s.page == at) {
                s = CacheState()
            }
        }
        c.pages[at] = CachePage()
        c.idle++
        break if (up < 0l || !leads_nowhere(c, up, now))
        at = up
    }
}

//! the place `state` is to be copied to; -1 = it is there already, or everything in place was used `now`
def private take_place(var c : ExtraCache; state : CacheState) : int64 {
    var best = -1l
    for (s, i in c.states, count()) {
        if (s.page == state.page && s.at == state.at) {
            s.used = state.used
            s.opening ||= state.opening
            return -1l
        }
        if ((s.page < 0l || s.used < state.used) && (best < 0l || goes_sooner(s, c.states[best]))) {
            best = int64(i)
        }
    }
    return -1l if (best < 0l)
    let was = c.states[best].page
    c.states[best] = state
    if (was >= 0l && leads_nowhere(c, was, state.used)) {
        let_go(c, was, state.used)
    }
    return best
}

//! a free place, then the least lately used; of one conversation's, its own ahead of a shared opening's, the shorter first
def private goes_sooner(a, b : CacheState) : bool {
    if (a.page < 0l || b.page < 0l) return a.page < 0l && b.page >= 0l
    if (a.used != b.used) return a.used < b.used
    return a.opening != b.opening ? b.opening : a.at < b.at
}

//! a line a conversation; what two share counts in both
def cached_prompts(c : ExtraCache) : array<CachedPrompt> {
    var out : array<CachedPrompt>
    for (p in c.pages) {
        continue if (p.rows == 0l || p.down >= 0l)
        var pages = 1l
        var up = p.up
        while (up >= 0l) {
            pages++
            up = c.pages[up].up
        }
        out |> push(CachedPrompt(tokens = (pages - 1l) * EXTRA_PAGE + p.rows, pages = pages, hits = p.hits, born_at = p.born, last_hit_at = p.last_hit, preview = p.head))
    }
    return <- out
}

//! empties the cache
def drop_cached(var c : ExtraCache) : CacheDropped {
    var gone = CacheDropped(pages = held_pages(c))
    for (s in c.states) {
        gone.checkpoints += s.page >= 0l ? 1l : 0l
        s = CacheState()
    }
    for (p in c.pages) {
        p = CachePage()
    }
    c.first = -1l
    c.last = -1l
    c.idle = long_length(c.pages)
    return gone
}
