options gen2
options persistent_heap   // several Sessions live at once (see test_forward.das)
options stack = 524288   // every dasLLAMA program root takes this budget (options stack does not unify up from libs)
options _dasllama_internal = true

require dastest/testing_boost public
require dasllama/dasllama_transformer   // umbrella fires each arch [init] registration
require _model_tier
require dasllama/dasllama_prefix
require _kv_prefix_cells   // mk_config, mk_recurrent
require dasllama/dasllama_math   // reserve_resize
require daslib/fio
require daslib/linq

// Prefix cache (S5) — accounting, the attach cap, LRU budget, token verification, and a recurrent
// session's checkpoints (sharing, the copied page, the budget, where a prefill stops) on a tiny
// synthetic Config (no model files, never skips); then warm == cold BIT-EXACT reuse on stories15M
// (classic prefill is chunk-invariant, so attached pages + a tail eval reproduce the cold logits
// byte for byte).


[test(description = "Prefix-cache refcounts on a synthetic Config: inserted pages outlive the donor, an attach shares whole pages and copies the partial one up to one token short, a divergent prompt takes nothing, and release returns every page")]
def test_prefix_accounting(t : T?) {
    t |> run("insert holds pages past session release; attach shares them; release returns all") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var cache <- create_prefix_cache_()
        var s <- make_run_state_paged(c, pool)
        kv_ensure(s, 8l)          // 2 pages at P=4
        s.n_past = 8l             // structural test: pretend both pages are evaled
        var toks <- [for (i in range64(8l)); 100l + i]
        prefix_insert_(cache, pool, s, toks)
        t |> equal(2l, prefix_held_groups_(cache))
        let g0 = s.block_table[0]
        let g1 = s.block_table[1]
        t |> equal(2, pool.refcnt[g0])   // session + cache
        release_kv_pages_(s)
        t |> equal(1, pool.refcnt[g0])   // the cache keeps donated pages alive
        t |> equal(1, pool.refcnt[g1])
        // np == 8 -> pages_max = (8-1)/4 = 1 whole page shared, then three rows of the second as a COPY: the cap leaves one token to eval for logits
        var w <- make_run_state_paged(c, pool)
        t |> equal(7l, prefix_match_len_(cache, pool, toks), "the probe reads what the attach will attach")
        t |> equal(7l, prefix_attach_(cache, pool, w, toks))
        t |> equal(7l, w.n_past)
        t |> equal(2, length(w.block_table))
        t |> equal(g0, w.block_table[0])
        t |> success(w.block_table[1] != g1, "the partly shared page is a copy")
        t |> equal(2, pool.refcnt[g0])
        t |> equal(1, pool.refcnt[g1])
        t |> equal(1l, cache.n_hit_partial)
        // a longer prompt with the same 8-token prefix attaches BOTH pages
        var toks12 <- [for (i in range64(12l)); i < 8l ? 100l + i : 900l + i]
        var w2 <- make_run_state_paged(c, pool)
        t |> equal(8l, prefix_match_len_(cache, pool, toks12), "the probe reads what the attach will attach")
        t |> equal(8l, prefix_attach_(cache, pool, w2, toks12))
        t |> equal(3, pool.refcnt[g0])
        // divergence in page 0 -> no match, nothing attached
        var other <- [for (i in range64(8l)); 500l + i]
        var w3 <- make_run_state_paged(c, pool)
        t |> equal(0l, prefix_match_len_(cache, pool, other), "the probe reads what the attach will attach")
        t |> equal(0l, prefix_attach_(cache, pool, w3, other))
        t |> equal(0, length(w3.block_table))
        t |> equal(0l, w3.n_past)
        release_kv_pages_(w)
        release_kv_pages_(w2)
        prefix_release_(cache, pool)
        t |> equal(long_length(pool.free_groups), pool.capacity_groups)   // accounting to baseline
        t |> equal(0, live_refs(pool))
        delete other
        delete toks12
        delete toks
        delete w
        delete w2
        delete w3
        delete s
        delete cache
        delete pool
    }
}

[test(description = "A prefix cache capped at two pages LRU-drops the oldest of three donated pages while the session still holding it keeps it alive, and a chain whose first page dropped attaches nothing")]
def test_prefix_lru_budget(t : T?) {
    t |> run("max_groups LRU-drops the oldest page; a dropped page a session still uses stays alive") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var cache <- create_prefix_cache_(2l)   // hold at most 2 pages
        var s <- make_run_state_paged(c, pool)
        kv_ensure(s, 12l)   // 3 pages
        s.n_past = 12l
        var toks <- [for (i in range64(12l)); 100l + i]
        prefix_insert_(cache, pool, s, toks)   // 3 donated -> the oldest (page 0) LRU-drops
        t |> equal(2l, prefix_held_groups_(cache))
        t |> equal(1l, cache.n_evicted_pages)
        t |> equal(1, pool.refcnt[s.block_table[0]])   // dropped: only the session holds it
        t |> equal(2, pool.refcnt[s.block_table[1]])
        // page 0 is gone and the chain starts there -> attach misses at once
        var w <- make_run_state_paged(c, pool)
        t |> equal(0l, prefix_match_len_(cache, pool, toks), "the probe reads what the attach will attach")
        t |> equal(0l, prefix_attach_(cache, pool, w, toks))
        release_kv_pages_(s)
        prefix_release_(cache, pool)
        t |> equal(long_length(pool.free_groups), pool.capacity_groups)
        delete toks
        delete w
        delete s
        delete cache
        delete pool
    }
}

[test(description = "Past the whole hits, a page sharing no row is not copied, each donation's next page is a candidate the prompt picks by shared rows, a partial take is an LRU touch, and a link to a dropped page attaches nothing")]
def test_prefix_tail_edges(t : T?) {
    t |> run("the page past the whole hits: a prompt sharing none of its rows copies nothing, each donation's page past the hit is a candidate, a partial take is an LRU touch") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var cache <- create_prefix_cache_()
        var sa <- make_run_state_paged(c, pool)
        kv_ensure(sa, 12l)
        sa.n_past = 12l
        var ta <- [for (i in range64(12l)); 100l + i]
        prefix_insert_(cache, pool, sa, ta)   // pages A0 A1 A2
        let ga1 = sa.block_table[1]
        let ga2 = sa.block_table[2]
        release_kv_pages_(sa)
        var sb <- make_run_state_paged(c, pool)
        kv_ensure(sb, 12l)
        sb.n_past = 12l
        var tb <- [for (i in range64(12l)); i < 4l ? 100l + i : 700l + i]
        prefix_insert_(cache, pool, sb, tb)   // A0 again, then B1 B2: A0 links A1 and B1
        let gb1 = sb.block_table[1]
        release_kv_pages_(sb)
        t |> equal(5l, prefix_held_groups_(cache))
        // one whole hit, then a first row the page past it does not share: no copy, nothing taken
        var none <- [100l, 101l, 102l, 103l, 999l]
        var w0 <- make_run_state_paged(c, pool)
        t |> equal(4l, prefix_attach_(cache, pool, w0, none))
        t |> equal(1, length(w0.block_table), "a page sharing no row is not copied")
        t |> equal(0l, cache.n_hit_partial)
        // one whole hit, then two rows of A1 - of the two pages past A0, the one the prompt shares rows with
        var two <- [100l, 101l, 102l, 103l, 104l, 105l, 999l, 998l]
        var w1 <- make_run_state_paged(c, pool)
        t |> equal(6l, prefix_match_len_(cache, pool, two), "the probe reads what the attach will attach")
        t |> equal(6l, prefix_attach_(cache, pool, w1, two), "A1 follows A0 and the prompt shares its two rows")
        t |> equal(1l, cache.n_hit_partial)
        t |> success(w1.block_table[1] != ga1 && w1.block_table[1] != gb1, "the partly shared page is a copy")
        // the same hit, then three rows of B1: the second donation's page past A0 serves a prompt that follows it
        var like_b <- [100l, 101l, 102l, 103l, 704l, 705l, 706l, 999l, 998l]
        var w2 <- make_run_state_paged(c, pool)
        t |> equal(7l, prefix_match_len_(cache, pool, like_b), "the probe reads what the attach will attach")
        t |> equal(7l, prefix_attach_(cache, pool, w2, like_b), "B1 follows A0 too, and the prompt shares three of its rows")
        t |> success(w2.block_table[1] != ga1 && w2.block_table[1] != gb1, "and its page is a copy as well")
        release_kv_pages_(w2)
        delete w2
        delete like_b
        // the partial take touched A1: with room for five of the six pages a sixth donation evicts A2, the one left untouched
        cache.max_groups = 5l
        var sc <- make_run_state_paged(c, pool)
        kv_ensure(sc, 4l)
        sc.n_past = 4l
        var tc <- [for (i in range64(4l)); 300l + i]
        prefix_insert_(cache, pool, sc, tc)
        release_kv_pages_(sc)
        t |> equal(1l, cache.n_evicted_pages)
        t |> equal(1, pool.refcnt[ga1], "A1, touched by the partial take, stays held by the cache")
        t |> equal(0, pool.refcnt[ga2], "A2, untouched since its donation, is the page evicted")
        // A1 still links A2, whose page the cache dropped: a prompt running on into it stops at the two whole pages
        var into_gone <- [for (i in range64(11l)); 100l + i]
        var w3 <- make_run_state_paged(c, pool)
        t |> equal(8l, prefix_attach_(cache, pool, w3, into_gone), "a link to a dropped page attaches nothing past the whole hits")
        t |> equal(2, length(w3.block_table))
        release_kv_pages_(w3)
        delete w3
        delete into_gone
        release_kv_pages_(w0)
        release_kv_pages_(w1)
        prefix_release_(cache, pool)
        t |> equal(long_length(pool.free_groups), pool.capacity_groups)
        delete ta
        delete tb
        delete tc
        delete none
        delete two
        delete w0
        delete w1
        delete sa
        delete sb
        delete sc
        delete cache
        delete pool
    }
}

[test(description = "With no whole-page hit, the first page sharing the most leading rows is copied and its chain credited, the same prompt again stops a token short, a prompt sharing no first row takes nothing, and an evicted first page leaves the candidates")]
def test_prefix_first_page_edges(t : T?) {
    t |> run("no whole hit: the first page sharing the most leading rows is copied, a prompt sharing none takes nothing, an evicted first page is no candidate") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var cache <- create_prefix_cache_()
        var sa <- make_run_state_paged(c, pool)
        kv_ensure(sa, 3l)
        sa.n_past = 3l
        var ta <- [100l, 101l, 102l]
        prefix_insert_(cache, pool, sa, ta)   // a first page of three rows
        let ga = sa.block_table[0]
        release_kv_pages_(sa)
        var sb <- make_run_state_paged(c, pool)
        kv_ensure(sb, 8l)
        sb.n_past = 8l
        var tb <- [for (i in range64(8l)); i < 2l ? 100l + i : 500l + i]
        prefix_insert_(cache, pool, sb, tb)   // a whole first page opening on the same two tokens, and a second page
        let gb = sb.block_table[0]
        release_kv_pages_(sb)
        t |> equal(2, length(cache.roots), "each donation's first page is a candidate")
        var like_a <- [100l, 101l, 102l, 900l, 901l]
        var w0 <- make_run_state_paged(c, pool)
        t |> equal(3l, prefix_match_len_(cache, pool, like_a), "the probe reads what the attach will attach")
        t |> equal(3l, prefix_attach_(cache, pool, w0, like_a), "three rows of A's page beat two of B's")
        var chains <- prefix_chain_list_(cache)
        t |> equal(1l, [for (ch in chains); ch.hits] |> sum(), "the chain whose first page was copied is credited the hit")
        delete chains
        t |> success(length(w0.block_table) == 1 && w0.block_table[0] != ga && w0.block_table[0] != gb, "the page is a copy")
        var like_b <- [100l, 101l, 502l, 900l, 901l]
        var w1 <- make_run_state_paged(c, pool)
        t |> equal(3l, prefix_match_len_(cache, pool, like_b), "the probe reads what the attach will attach")
        t |> equal(3l, prefix_attach_(cache, pool, w1, like_b), "three leading rows of B's whole page")
        var same_a <- [100l, 101l, 102l]
        var w2 <- make_run_state_paged(c, pool)
        t |> equal(2l, prefix_match_len_(cache, pool, same_a), "the probe reads what the attach will attach")
        t |> equal(2l, prefix_attach_(cache, pool, w2, same_a), "the same prompt again stops a token short, so the tail eval lands logits")
        var none <- [777l, 100l, 101l]
        var w3 <- make_run_state_paged(c, pool)
        t |> equal(0l, prefix_match_len_(cache, pool, none), "the probe reads what the attach will attach")
        t |> equal(0l, prefix_attach_(cache, pool, w3, none))
        t |> success(empty(w3.block_table), "a prompt sharing no first row takes no page")
        t |> equal(3l, cache.n_hit_partial)
        // B's two pages were touched after A's: a budget of two pages evicts A's first page, and its candidate with it
        cache.tick ++
        cache.entries[cache.roots[1]].last_use = cache.tick
        cache.max_groups = 2l
        var sc <- make_run_state_paged(c, pool)
        kv_ensure(sc, 1l)
        sc.n_past = 1l
        var tc <- [300l]
        prefix_insert_(cache, pool, sc, tc)
        release_kv_pages_(sc)
        t |> success(find_index(cache.roots, 0ul) < 0 && length(cache.roots) == length([for (k in cache.roots); k; where key_exists(cache.entries, k)]), "every candidate is a held page: {cache.roots}")
        release_kv_pages_(w0)
        release_kv_pages_(w1)
        release_kv_pages_(w2)
        release_kv_pages_(w3)
        prefix_release_(cache, pool)
        t |> equal(long_length(pool.free_groups), pool.capacity_groups, "every page is back in the pool")
        delete ta
        delete tb
        delete tc
        delete like_a
        delete like_b
        delete same_a
        delete none
        delete w0
        delete w1
        delete w2
        delete w3
        delete sa
        delete sb
        delete sc
        delete cache
        delete pool
    }
}

//! a finished session of `toks` donated into `cache` with the ring floor `floor` (a GPU mirror rang its sliding layers from there on)
def private donate_ringed(var cache : PrefixCache; var pool : KVPool; c : Config; toks : array<int64>; floor : int64) {
    var s <- make_run_state_paged(c, pool)
    kv_ensure(s, long_length(toks))
    s.n_past = long_length(toks)
    s.kv_ring_floor = floor
    prefix_insert_(cache, pool, s, toks)
    release_kv_pages_(s)
    delete s
}

//! what a fresh session attaches of `prompt`, the probe's count beside it, and the ring floor the attach left the session at
struct private RingedAttach {
    rows : int64
    probe : int64
    floor : int64
}

def private attach_ringed(var cache : PrefixCache; var pool : KVPool; c : Config; prompt : array<int64>) : RingedAttach {
    var w <- make_run_state_paged(c, pool)
    var out = RingedAttach(probe = prefix_match_len_(cache, pool, prompt))
    out.rows = prefix_attach_(cache, pool, w, prompt)
    out.floor = w.kv_ring_floor
    release_kv_pages_(w)
    delete w
    return out
}

[test(description = "Each cached page carries its donor's ring floor: an attach and its probe cut to the longest run ending at or past every taken page's floor, and the session, or a sharing carrier, is left at the deepest floor taken")]
def test_prefix_ring_floor(t : T?) {
    t |> run("a page carries its donor's ring floor: an attach ends at or past every taken page's floor and leaves the session at the deepest") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var cache <- create_prefix_cache_()
        var ta <- [for (i in range64(12l)); 100l + i]
        donate_ringed(cache, pool, c, ta, 0l)   // A0 A1 A2, floor 0
        var tb <- [for (i in range64(12l)); i < 8l ? 100l + i : 700l + i]
        donate_ringed(cache, pool, c, tb, 10l)   // A0 A1 again, then B2 at floor 10
        var tc <- [for (i in range64(12l)); 300l + i]
        donate_ringed(cache, pool, c, tc, 6l)   // C0 C1 C2, floor 6
        // the page past the whole hits carries its own floor: two rows of B2 reach 10, one row does not
        var reach <- [100l, 101l, 102l, 103l, 104l, 105l, 106l, 107l, 708l, 709l, 999l]
        let r1 = attach_ringed(cache, pool, c, reach)
        t |> equal(r1.rows, 10l, "two rows of B2 past A0 A1 end at B2's floor: attached")
        t |> equal(r1.probe, 10l, "the probe reads what the attach attaches")
        t |> equal(r1.floor, 10l, "the copied page's floor is the session's, the whole pages' floor 0 under it")
        var short <- [100l, 101l, 102l, 103l, 104l, 105l, 106l, 107l, 708l, 999l]
        let r2 = attach_ringed(cache, pool, c, short)
        t |> equal(r2.rows, 8l, "one row of B2 ends under its floor 10: the copy is dropped, the whole pages stand")
        t |> equal(r2.probe, 8l, "the probe cuts the same")
        t |> equal(r2.floor, 0l, "and the session carries the whole pages' floor alone")
        // whole pages carry their floor too: a prompt ending under C's floor attaches none of C
        var under <- [for (i in range64(7l)); 300l + i]
        let r3 = attach_ringed(cache, pool, c, under)
        t |> equal(r3.rows, 0l, "C0 ends at 4 under the floor 6, and the two rows of C1 past it are cut with it")
        t |> equal(r3.probe, 0l, "the probe cuts the same")
        var whole <- [for (i in range64(9l)); 300l + i]
        let r4 = attach_ringed(cache, pool, c, whole)
        t |> equal(r4.rows, 8l, "C0 C1 end at 8, past the floor 6: both attached")
        t |> equal(r4.floor, 6l, "and the session carries the whole pages' floor")
        var past <- [for (i in range64(10l)); 300l + i]
        let r5 = attach_ringed(cache, pool, c, past)
        t |> equal(r5.rows, 9l, "a row of C2 past them ends at 9, past its floor: attached too")
        var carrier <- make_run_state_paged(c, pool)
        t |> equal(prefix_share_pages_(cache, pool, carrier, tc, 8l), 8l, "a carrier shares C0 C1")
        t |> equal(carrier.kv_ring_floor, 6l, "and carries their floor")
        release_kv_pages_(carrier)
        var plain <- make_run_state_paged(c, pool)
        t |> equal(prefix_share_pages_(cache, pool, plain, ta, 8l), 8l, "the control: a carrier shares A0 A1")
        t |> equal(plain.kv_ring_floor, 0l, "and carries floor 0")
        release_kv_pages_(plain)
        prefix_release_(cache, pool)
        t |> equal(long_length(pool.free_groups), pool.capacity_groups, "every page is back in the pool")
        delete plain
        delete carrier
        delete past
        delete whole
        delete under
        delete short
        delete reach
        delete tc
        delete tb
        delete ta
        delete cache
        delete pool
    }
}

[test(description = "Hashes only route: a cache entry whose stored tokens no longer match the prompt, as in a hash collision, refuses to attach, and the probe reads 0 too")]
def test_prefix_verify_tokens(t : T?) {
    t |> run("hashes route, tokens verify: a corrupted entry refuses to attach") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var cache <- create_prefix_cache_()
        var s <- make_run_state_paged(c, pool)
        kv_ensure(s, 8l)
        s.n_past = 8l
        var toks <- [for (i in range64(8l)); 100l + i]
        prefix_insert_(cache, pool, s, toks)
        for (e in values(cache.entries)) {   // simulate a hash collision: key routes, tokens differ
            e.tokens[0] = 424242l
        }
        var w <- make_run_state_paged(c, pool)
        t |> equal(0l, prefix_match_len_(cache, pool, toks), "the probe reads what the attach will attach")
        t |> equal(0l, prefix_attach_(cache, pool, w, toks))
        t |> equal(0, length(w.block_table))
        release_kv_pages_(s)
        prefix_release_(cache, pool)
        delete toks
        delete w
        delete s
        delete cache
        delete pool
    }
}

//! a paged session that reads as recurrent to the cache, standing at `n` evaled rows with its state at the same position

def private live_refs(pool : KVPool) : int {
    var live = 0
    for (g in range64(pool.capacity_groups)) {
        live += pool.refcnt[g]
    }
    return live
}

[test(description = "A recurrent session's donation is one checkpoint: whole pages shared, the last row's page copied even on a boundary, the donor's state restored on attach, a prompt it covers whole or leaves early attaching nothing")]
def test_prefix_checkpoint_accounting(t : T?) {
    t |> run("a recurrent session's donation is one checkpoint: whole pages shared, the page of the last row copied, every page back at release") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var cache <- create_prefix_cache_()
        var s <- mk_recurrent(c, pool, 6l)   // a page and a half at P=4
        var toks <- [for (i in range64(9l)); 100l + i]
        prefix_insert_(cache, pool, s, toks)
        t |> equal(1, length(cache.states), "one checkpoint")
        t |> equal(6l, long_length(cache.states[0].tokens), "it holds the evaled tokens, not the whole list")
        t |> equal(0, length(cache.entries), "a recurrent model donates no page chain")
        t |> equal(2l, prefix_held_groups_(cache), "the cache counts the checkpoint's two pages as held")
        let g0 = s.block_table[0]
        let g1 = s.block_table[1]
        t |> equal(2, pool.refcnt[g0], "the checkpoint holds the whole page")
        t |> equal(2, pool.refcnt[g1], "and the partial one")
        prefix_insert_(cache, pool, s, toks)
        t |> equal(1, length(cache.states), "the same tokens leave no second checkpoint")
        var w <- mk_recurrent(c, pool, 0l)
        t |> equal(0l, prefix_match_len_(cache, pool, toks), "a recurrent cache attaches at checkpoints: the probe answers nothing held")
        t |> equal(6l, prefix_attach_(cache, pool, w, toks), "a prompt past the checkpoint attaches all of it")
        t |> equal(6l, w.n_past)
        t |> equal(6l, w.dn_pos, "the recurrent state stands at the checkpoint")
        t |> success(sequence_equal(w.dn_state, s.dn_state) && sequence_equal(w.dn_conv_state, s.dn_conv_state), "and is the donor's, where the fresh session held its own")
        t |> equal(60.0, w.dn_state[0])
        t |> equal(2, length(w.block_table))
        t |> equal(g0, w.block_table[0], "the whole page is shared")
        t |> success(w.block_table[1] != g1, "the partial page is the session's own copy")
        t |> equal(3, pool.refcnt[g0])
        t |> equal(1, pool.refcnt[w.block_table[1]])
        var same <- [for (i in range64(6l)); 100l + i]
        var w2 <- mk_recurrent(c, pool, 0l)
        t |> equal(0l, prefix_match_len_(cache, pool, same), "the probe reads what the attach will attach")
        t |> equal(0l, prefix_attach_(cache, pool, w2, same), "a prompt the checkpoint covers whole attaches nothing: its last token must be evaled")
        var other <- [for (i in range64(9l)); i < 5l ? 100l + i : 700l + i]
        t |> equal(0l, prefix_match_len_(cache, pool, other), "the probe reads what the attach will attach")
        t |> equal(0l, prefix_attach_(cache, pool, w2, other), "a prompt leaving the checkpoint's tokens early attaches nothing: the state is at one position only")
        release_kv_pages_(s)
        release_kv_pages_(w)
        prefix_release_(cache, pool)
        t |> equal(long_length(pool.free_groups), pool.capacity_groups, "every page is back")
        t |> equal(0, live_refs(pool))
        delete other
        delete same
        delete toks
        delete w
        delete w2
        delete s
        delete cache
        delete pool
    }
    t |> run("a checkpoint on a page boundary still copies the page of its last row; a state off the session's position is not kept") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var cache <- create_prefix_cache_()
        var toks <- [for (i in range64(12l)); 100l + i]
        var off <- mk_recurrent(c, pool, 8l)
        off.dn_pos = 7l
        prefix_insert_(cache, pool, off, toks)
        t |> equal(0, length(cache.states), "a state one position behind its rows leaves no checkpoint")
        off.dn_pos = 8l
        prefix_insert_(cache, pool, off, toks)
        t |> equal(1, length(cache.states))
        var w <- mk_recurrent(c, pool, 0l)
        t |> equal(0l, prefix_match_len_(cache, pool, toks), "a recurrent cache attaches at checkpoints: the probe answers nothing held")
        t |> equal(8l, prefix_attach_(cache, pool, w, toks))
        t |> equal(off.block_table[0], w.block_table[0], "the first page is shared")
        t |> success(w.block_table[1] != off.block_table[1], "the page of row 7 is copied though it is whole: the draft head rewrites that row")
        release_kv_pages_(off)
        release_kv_pages_(w)
        prefix_release_(cache, pool)
        t |> equal(long_length(pool.free_groups), pool.capacity_groups, "every page is back")
        delete toks
        delete w
        delete off
        delete cache
        delete pool
    }
}

[test(description = "With `max_states` 2, a third checkpoint drops the one used longest ago, not the oldest inserted, returning its pages, and a budget of zero keeps no checkpoint")]
def test_prefix_checkpoint_budget(t : T?) {
    t |> run("max_states drops the checkpoint used longest ago, and a budget of none keeps nothing") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var cache <- create_prefix_cache_(0l, 2l)
        var lists : array<array<int64>>
        lists |> reserve(3)
        for (k in range64(3l)) {
            var s <- mk_recurrent(c, pool, 5l)
            var inscope toks <- [for (i in range64(8l)); 100l * (k + 1l) + i]
            if (k == 2l) {   // the first checkpoint is used again before the third lands, so the second is the oldest
                var w <- mk_recurrent(c, pool, 0l)
                t |> equal(5l, prefix_attach_(cache, pool, w, lists[0]))
                release_kv_pages_(w)
                delete w
            }
            prefix_insert_(cache, pool, s, toks)
            release_kv_pages_(s)
            lists |> emplace(toks)
            delete s
        }
        t |> equal(2, length(cache.states), "two checkpoints stand")
        var hits : array<int64>
        hits |> reserve(3)
        for (toks in lists) {
            var w <- mk_recurrent(c, pool, 0l)
            hits |> push(prefix_attach_(cache, pool, w, toks))
            release_kv_pages_(w)
            delete w
        }
        t |> equal(5l, hits[0], "the checkpoint used since stands")
        t |> equal(0l, hits[1], "the one used longest ago is gone")
        t |> equal(5l, hits[2], "the newest stands")
        prefix_release_(cache, pool)
        t |> equal(long_length(pool.free_groups), pool.capacity_groups, "the dropped checkpoint's pages went back with the rest")
        var none <- create_prefix_cache_(0l, 0l)
        var s <- mk_recurrent(c, pool, 5l)
        prefix_insert_(none, pool, s, lists[0])
        t |> equal(0, length(none.states), "a budget of none keeps no checkpoint")
        release_kv_pages_(s)
        delete s
        delete none
        delete hits
        delete lists
        delete cache
        delete pool
    }
}

[test(description = "The checkpoint byte budget sums each checkpoint's bytes and evicts tails before openings, a tail a prefill stops at is promoted to an opening, and the checkpoint just inserted is never the victim")]
def test_prefix_checkpoint_kinds_and_bytes(t : T?) {
    t |> run("the byte budget drops checkpoints, tails before openings; a tail a prefill stops at becomes an opening") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        // one checkpoint's bytes, read off a cache of one
        var probe <- create_prefix_cache_(0l, 8l)
        var s0 <- mk_recurrent(c, pool, 5l)
        let toks0 <- [for (i in range64(8l)); 100l + i]
        prefix_insert_(probe, pool, s0, toks0)
        t |> equal(1, length(probe.states))
        let one = probe.states[0].nbytes
        t |> success(one > 0l, "a checkpoint costs bytes: {one}")
        t |> equal(one, probe.state_bytes, "the cache sums them")
        release_kv_pages_(s0)
        prefix_release_(probe, pool)
        t |> equal(0l, probe.state_bytes, "released: none standing")
        // room for two: the third insert drops one - the TAIL used longest ago, not the older opening
        var cache <- create_prefix_cache_(0l, 8l, 2l * one + one / 2l)
        var opening <- mk_recurrent(c, pool, 5l)
        let toks_open <- [for (i in range64(8l)); 200l + i]
        prefix_insert_(cache, pool, opening, toks_open, "", true)
        release_kv_pages_(opening)
        var tail1 <- mk_recurrent(c, pool, 5l)
        let toks_t1 <- [for (i in range64(8l)); 300l + i]
        prefix_insert_(cache, pool, tail1, toks_t1)
        release_kv_pages_(tail1)
        t |> equal(2, length(cache.states), "two stand within the budget")
        var tail2 <- mk_recurrent(c, pool, 5l)
        let toks_t2 <- [for (i in range64(8l)); 400l + i]
        prefix_insert_(cache, pool, tail2, toks_t2)
        release_kv_pages_(tail2)
        t |> equal(2, length(cache.states), "the third insert evicts one")
        t |> equal(1l, cache.n_state_evicted)
        var w <- mk_recurrent(c, pool, 0l)
        t |> equal(5l, prefix_attach_(cache, pool, w, toks_open), "the opening stands, though it is the oldest")
        release_kv_pages_(w)
        var w1 <- mk_recurrent(c, pool, 0l)
        t |> equal(0l, prefix_attach_(cache, pool, w1, toks_t1), "the older tail went")
        release_kv_pages_(w1)
        var w2 <- mk_recurrent(c, pool, 0l)
        t |> equal(5l, prefix_attach_(cache, pool, w2, toks_t2), "the newer tail stands")
        release_kv_pages_(w2)
        // a prefill that stops at the newer tail's tokens makes it an opening: the next tail goes before it
        var again <- mk_recurrent(c, pool, 5l)
        prefix_insert_(cache, pool, again, toks_t2, "", true)
        release_kv_pages_(again)
        t |> equal(2, length(cache.states), "the same tokens are one checkpoint")
        var tail3 <- mk_recurrent(c, pool, 5l)
        let toks_t3 <- [for (i in range64(8l)); 500l + i]
        prefix_insert_(cache, pool, tail3, toks_t3)
        release_kv_pages_(tail3)
        var w3 <- mk_recurrent(c, pool, 0l)
        t |> equal(5l, prefix_attach_(cache, pool, w3, toks_t2), "the promoted opening stands: it was used after the first")
        release_kv_pages_(w3)
        var w4 <- mk_recurrent(c, pool, 0l)
        t |> equal(0l, prefix_attach_(cache, pool, w4, toks_open), "the first opening went: with no other tail standing, the opening used longest ago is the victim")
        release_kv_pages_(w4)
        var w5 <- mk_recurrent(c, pool, 0l)
        t |> equal(5l, prefix_attach_(cache, pool, w5, toks_t3), "the new tail stands: the checkpoint just inserted is never the victim")
        release_kv_pages_(w5)
        prefix_release_(cache, pool)
        t |> equal(long_length(pool.free_groups), pool.capacity_groups, "every page back")
        delete w5
        delete w4
        delete w3
        delete tail3
        delete again
        delete w2
        delete w1
        delete w
        delete tail2
        delete tail1
        delete opening
        delete s0
        delete probe
        delete cache
        delete pool
    }
}

[test(description = "The checkpoint just inserted is never evicted: with only openings to drop, the opening used longest ago goes, and under a byte budget smaller than one checkpoint the newest stands alone")]
def test_prefix_checkpoint_newest_stands(t : T?) {
    t |> run("the checkpoint just inserted is never the victim: among openings alone the opening used longest ago goes, and a budget under one checkpoint keeps the newest alone") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var cache <- create_prefix_cache_(0l, 2l)
        var lists : array<array<int64>>
        lists |> reserve(3)
        for (k in range64(3l)) {
            var s <- mk_recurrent(c, pool, 5l)
            var inscope toks <- [for (i in range64(8l)); 100l * (k + 1l) + i]
            prefix_insert_(cache, pool, s, toks, "", k < 2l)   // two openings fill the cap; the third is a tail
            release_kv_pages_(s)
            lists |> emplace(toks)
            delete s
        }
        t |> equal(2, length(cache.states))
        var w0 <- mk_recurrent(c, pool, 0l)
        t |> equal(0l, prefix_attach_(cache, pool, w0, lists[0]), "the opening used longest ago went")
        release_kv_pages_(w0)
        var w2 <- mk_recurrent(c, pool, 0l)
        t |> equal(5l, prefix_attach_(cache, pool, w2, lists[2]), "the tail just inserted stands, though tails go first")
        release_kv_pages_(w2)
        prefix_release_(cache, pool)
        var tiny <- create_prefix_cache_(0l, 8l, 1l)   // a byte budget no checkpoint fits
        var s0 <- mk_recurrent(c, pool, 5l)
        prefix_insert_(tiny, pool, s0, lists[0])
        release_kv_pages_(s0)
        var s1 <- mk_recurrent(c, pool, 5l)
        prefix_insert_(tiny, pool, s1, lists[1])
        release_kv_pages_(s1)
        t |> equal(1, length(tiny.states), "past a budget under one checkpoint the newest stands alone")
        var w1 <- mk_recurrent(c, pool, 0l)
        t |> equal(5l, prefix_attach_(cache, pool, w1, lists[1]) + prefix_attach_(tiny, pool, w1, lists[1]), "... and it is the newest")
        release_kv_pages_(w1)
        prefix_release_(tiny, pool)
        t |> equal(long_length(pool.free_groups), pool.capacity_groups, "every page back")
        delete w1
        delete s1
        delete s0
        delete tiny
        delete w2
        delete w0
        delete lists
        delete cache
        delete pool
    }
}

[test(description = "Two checkpoints of one conversation sharing a page are charged to the byte budget as the sum of their own figures minus that page's bytes, and release returns the budget to zero")]
def test_prefix_checkpoint_shared_pages(t : T?) {
    t |> run("the byte budget counts a page two checkpoints of one conversation share once, where their own figures count it twice") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var page_bytes = 0l
        for (k, v in pool.krow_bytes, pool.vrow_bytes) {
            page_bytes += (k + v) * pool.page_rows
        }
        var cache <- create_prefix_cache_(0l, 8l)
        var toks <- [for (i in range64(9l)); 100l + i]
        var s <- mk_recurrent(c, pool, 6l)   // two pages at P=4: a whole one and the page of row 5
        prefix_insert_(cache, pool, s, toks)
        let alone = cache.states[0].nbytes
        t |> equal(alone, cache.state_bytes, "one checkpoint: its own figure")
        // the conversation goes on from the checkpoint: the whole page shared, the partial one copied, a third page of its own
        var w <- mk_recurrent(c, pool, 0l)
        t |> equal(6l, prefix_attach_(cache, pool, w, toks))
        kv_ensure(w, 9l)
        w.n_past = 9l
        w.dn_pos = 9l
        prefix_insert_(cache, pool, w, toks)
        t |> equal(2, length(cache.states))
        let own = cache.states[1].nbytes
        t |> success(own > alone, "the deeper checkpoint's own figure counts its three pages: {own} over {alone}")
        t |> equal(alone + own - page_bytes, cache.state_bytes, "the budget counts the shared first page once: {alone} + {own} - {page_bytes} = {cache.state_bytes}")
        release_kv_pages_(s)
        release_kv_pages_(w)
        prefix_release_(cache, pool)
        t |> equal(0l, cache.state_bytes, "released: none standing")
        t |> equal(long_length(pool.free_groups), pool.capacity_groups, "every page back")
        delete toks
        delete w
        delete s
        delete cache
        delete pool
    }
}

[test(description = "`prefix_checkpoint_at_` stops a recurrent prefill at the caller's opening, else one an earlier checkpoint shares, a token short of a prompt held whole, and nowhere under a page past the hit or without recurrent state")]
def test_prefix_checkpoint_at(t : T?) {
    t |> run("the prefill stops at the caller's stable opening, else at an opening an earlier checkpoint shares, and nowhere on a model with no recurrent state") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 64l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var cache <- create_prefix_cache_()
        var prompt <- [for (i in range64(20l)); 100l + i]
        var s <- mk_recurrent(c, pool, 0l)
        t |> equal(0l, prefix_checkpoint_at_(cache, pool, s, prompt, 0l, 0l), "no hint and no checkpoint: nowhere")
        t |> equal(12l, prefix_checkpoint_at_(cache, pool, s, prompt, 0l, 12l), "the stable opening")
        t |> equal(0l, prefix_checkpoint_at_(cache, pool, s, prompt, 9l, 12l), "under a page past the hit it is not worth a window")
        t |> equal(0l, prefix_checkpoint_at_(cache, pool, s, prompt, 0l, 20l), "an opening that is the whole prompt leaves nothing to eval")
        var plain <- make_run_state_paged(c, pool)
        t |> equal(0l, prefix_checkpoint_at_(cache, pool, plain, prompt, 0l, 12l), "a model with no recurrent state checkpoints nowhere: its pages are the cache")
        var donor <- mk_recurrent(c, pool, 14l)
        var earlier <- [for (i in range64(14l)); i < 10l ? 100l + i : 900l + i]   // shares the prompt's first 10 tokens
        prefix_insert_(cache, pool, donor, earlier)
        t |> equal(10l, prefix_checkpoint_at_(cache, pool, s, prompt, 0l, 0l), "with no hint, the opening the earlier prompt shares")
        t |> equal(12l, prefix_checkpoint_at_(cache, pool, s, prompt, 0l, 12l), "the hint wins over it")
        t |> equal(0l, prefix_checkpoint_at_(cache, pool, s, prompt, 8l, 0l), "the shared opening under a page past the hit is nowhere too")
        var none <- create_prefix_cache_(0l, 0l)
        t |> equal(0l, prefix_checkpoint_at_(none, pool, s, prompt, 0l, 12l), "a cache that keeps no checkpoint asks for none")
        var longer <- mk_recurrent(c, pool, 24l)
        var past <- [for (i in range64(24l)); 100l + i]   // the prompt whole, and four tokens more
        prefix_insert_(cache, pool, longer, past)
        t |> equal(19l, prefix_checkpoint_at_(cache, pool, s, prompt, 0l, 0l), "an earlier prompt that holds this one whole stops it a token short: the last is evaled")
        release_kv_pages_(longer)
        release_kv_pages_(donor)
        prefix_release_(cache, pool)
        delete past
        delete longer
        delete none
        delete earlier
        delete donor
        delete plain
        delete s
        delete prompt
        delete cache
        delete pool
    }
}

[test(description = "A device carrier session shares the whole pages the cache holds and writes the rest, a snapshot taken elsewhere files as opening or tail, and the split attach shares every page of the deepest opening and restores state")]
def test_prefix_pool_carrier(t : T?) {   // nolint:STYLE038 — one pool and cache walked through the carrier's whole cycle: down, touch, the split attach
    t |> run("a device's opening enters through a carrier: the pages the cache holds shared, the rest written, the state taken elsewhere, the same accounting") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var cache <- create_prefix_cache_(0l, 8l)
        var toks <- [for (i in range64(14l)); 100l + i]
        var carrier <- mk_recurrent(c, pool, 0l)
        t |> equal(0l, prefix_share_pages_(cache, pool, carrier, toks, 6l), "an empty cache shares nothing: every row is the carrier's to write")
        kv_ensure(carrier, 6l)
        carrier.n_past = 6l
        var dev <- mk_recurrent(c, pool, 6l)   //! the state a device's slots hold at 6, taken off a session that holds no rows of it
        var snap <- dn_snapshot_take(dev)
        prefix_insert_snapshot_(cache, pool, carrier, toks, snap, true)
        t |> equal(1, length(cache.states), "the opening stands")
        t |> equal(PrefixStateKind.opening, cache.states[0].kind)
        t |> equal(6l, long_length(cache.states[0].tokens))
        t |> equal(60.0, cache.states[0].snap.state[0], "its state is the one taken off the device's session")
        let g0 = carrier.block_table[0]
        release_kv_pages_(carrier)
        carrier.n_past = 0l
        t |> equal(1, pool.refcnt[g0], "the carrier gone, the checkpoint holds its pages alone")
        // the same conversation's later stop at 10: the whole page under the opening is shared, the rows past it written
        t |> equal(4l, prefix_share_pages_(cache, pool, carrier, toks, 10l), "the page whole under the shared opening is held - the opening's partial page is not")
        t |> equal(g0, carrier.block_table[0], "and is the checkpoint's own")
        t |> equal(2, pool.refcnt[g0])
        kv_ensure(carrier, 10l)
        carrier.n_past = 10l
        var dev10 <- mk_recurrent(c, pool, 10l)
        var snap10 <- dn_snapshot_take(dev10)
        t |> success(!prefix_state_touch_(cache, toks, 10l, false), "no checkpoint at 10 yet")
        prefix_insert_snapshot_(cache, pool, carrier, toks, snap10, false)
        t |> equal(2, length(cache.states))
        t |> equal(PrefixStateKind.tail, cache.states[1].kind, "a conversation's own stop is a tail")
        var page_bytes = 0l
        for (k, v in pool.krow_bytes, pool.vrow_bytes) {
            page_bytes += (k + v) * pool.page_rows
        }
        t |> equal(cache.states[0].nbytes + cache.states[1].nbytes - page_bytes, cache.state_bytes, "the shared page counts once in the budget")
        t |> success(prefix_state_touch_(cache, toks, 10l, true), "the stop is kept: a second export reads nothing down")
        t |> equal(PrefixStateKind.opening, cache.states[1].kind, "and a shared stop at it makes it an opening")
        var stale <- mk_recurrent(c, pool, 9l)
        var off <- dn_snapshot_take(stale)
        prefix_insert_snapshot_(cache, pool, carrier, toks, off, false)
        t |> equal(2, length(cache.states), "a state off the carrier's position is not kept")
        release_kv_pages_(carrier)
        carrier.n_past = 0l
        // the deepest opening of a longer prompt comes back apart: every page shared, none copied, the state into another session
        var prompt <- [for (i in range64(12l)); 100l + i]
        t |> equal(10l, prefix_state_match_len_(cache, prompt), "the probe reads the deepest checkpoint opening the prompt")
        var taker <- mk_recurrent(c, pool, 0l)
        let hits0 = cache.n_state_hits
        let attached = prefix_attach_state_split_(cache, pool, carrier, prompt) $(var kept : DnSnapshot; at : int64) : bool {
            t |> equal(10l, at, "the taker is told the checkpoint's count")
            dn_snapshot_restore(taker, kept)
            return true
        }
        t |> equal(10l, attached)
        t |> equal(cache.states[1].groups[2], carrier.block_table[2], "the page of the last row is shared, not copied: the carrier only reads it")
        t |> equal(3, length(carrier.block_table))
        t |> equal(10l, carrier.n_past)
        t |> equal(10l, taker.dn_pos, "the state stands where the checkpoint's did")
        t |> equal(100.0, taker.dn_state[0])
        t |> equal(0, length(taker.block_table), "and the state's session holds no pages")
        t |> equal(hits0 + 1l, cache.n_state_hits, "an attach apart counts as a hit")
        var other <- [for (i in range64(12l)); 500l + i]
        t |> equal(0l, prefix_state_match_len_(cache, other), "a prompt no checkpoint opens: nothing")
        let refs_miss = live_refs(pool)
        let hits_miss = cache.n_state_hits
        var asked = false
        let missed = prefix_attach_state_split_(cache, pool, carrier, other) $ [unused_argument(kept, at)] (var kept : DnSnapshot; at : int64) : bool {
            asked = true
            return true
        }
        t |> equal(0l, missed, "an attach apart no checkpoint opens attaches nothing")
        t |> success(!asked, "and lends no state")
        t |> equal(3, length(carrier.block_table), "the miss shares no page")
        t |> equal(10l, carrier.n_past)
        t |> equal(refs_miss, live_refs(pool), "and takes no page reference")
        t |> equal(10l, taker.dn_pos, "nor restores a state")
        t |> equal(hits_miss, cache.n_state_hits, "and counts no hit")
        release_kv_pages_(carrier)
        carrier.n_past = 0l
        let refused = prefix_attach_state_split_(cache, pool, carrier, prompt) $ [unused_argument(kept, at)] (var kept : DnSnapshot; at : int64) : bool {
            return false
        }
        t |> equal(0l, refused, "a taker that refuses the state attaches no position")
        release_kv_pages_(carrier)
        release_kv_pages_(dev)
        release_kv_pages_(dev10)
        release_kv_pages_(stale)
        prefix_release_(cache, pool)
        t |> equal(long_length(pool.free_groups), pool.capacity_groups, "every page back")
        t |> equal(0, live_refs(pool))
        delete other
        delete taker
        delete prompt
        delete off
        delete stale
        delete snap10
        delete dev10
        delete snap
        delete dev
        delete carrier
        delete toks
        delete cache
        delete pool
    }
    t |> run("a model with no recurrent state shares the page chain's whole pages, under the asked count") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var cache <- create_prefix_cache_()
        var toks <- [for (i in range64(11l)); 100l + i]
        var donor <- make_run_state_paged(c, pool)
        kv_ensure(donor, 11l)
        donor.n_past = 11l
        prefix_insert_(cache, pool, donor, toks)
        var carrier <- make_run_state_paged(c, pool)
        t |> equal(8l, prefix_share_pages_(cache, pool, carrier, toks, 11l), "two whole pages; the partial third is the carrier's to write")
        t |> equal(donor.block_table[1], carrier.block_table[1])
        release_kv_pages_(carrier)
        t |> equal(4l, prefix_share_pages_(cache, pool, carrier, toks, 7l), "under the asked count: the one page whole under 7")
        release_kv_pages_(carrier)
        var forked <- [for (i in range64(11l)); i < 6l ? 100l + i : 900l + i]
        t |> equal(4l, prefix_share_pages_(cache, pool, carrier, forked, 11l), "a prompt leaving the chain inside page two shares page one")
        release_kv_pages_(carrier)
        release_kv_pages_(donor)
        prefix_release_(cache, pool)
        t |> equal(long_length(pool.free_groups), pool.capacity_groups, "every page back")
        delete forked
        delete carrier
        delete donor
        delete toks
        delete cache
        delete pool
    }
}

[test(description = "Snapshots of dropped checkpoints wait for reuse with their arrays, at most two outside the byte budget, an empty cache hands out an empty snapshot, and release drops the spares")]
def test_prefix_spare_snapshots(t : T?) {
    t |> run("a dropped checkpoint's snapshot waits for reuse, two at most, outside the byte budget; an empty cache hands an empty one") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var cache <- create_prefix_cache_(0l, 1l)
        var none <- prefix_take_spare_(cache)
        t |> equal(0, length(none.state), "nothing dropped: an empty snapshot")
        for (k in range64(4l)) {
            var s <- mk_recurrent(c, pool, 5l)
            var inscope toks <- [for (i in range64(8l)); 100l * (k + 1l) + i]
            prefix_insert_(cache, pool, s, toks)
            release_kv_pages_(s)
            delete s
        }
        t |> equal(1, length(cache.states), "a cap of one keeps the newest")
        t |> equal(3l, cache.n_state_evicted)
        t |> equal(2, length(cache.spare), "two of the three dropped wait")
        var a <- prefix_take_spare_(cache)
        t |> equal(8, length(a.state), "a spare keeps its arrays")
        t |> equal(1, length(cache.spare))
        prefix_release_(cache, pool)
        t |> equal(0, length(cache.spare), "release drops the spares with the checkpoints")
        t |> equal(long_length(pool.free_groups), pool.capacity_groups, "every page back")
        delete a
        delete none
        delete cache
        delete pool
    }
}

[test(description = "`prefix_insert_` answers an empty string for a kept, touched or dense donation, and a refusal naming its cause: a token list short of the session's position, no evaled row, or a cache keeping no checkpoints")]
def test_prefix_insert_reasons(t : T?) {
    t |> run("a donation answers \"\" where its state was kept and names the cause where it was refused") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var cache <- create_prefix_cache_()
        var toks <- [for (i in range64(9l)); 100l + i]
        var s <- mk_recurrent(c, pool, 6l)
        t |> equal(prefix_insert_(cache, pool, s, toks), "", "a checkpoint at the session's position is kept")
        t |> equal(1, length(cache.states))
        t |> equal(prefix_insert_(cache, pool, s, toks), "", "the same stop again stands as kept: it is touched")
        t |> equal(1, length(cache.states))
        var short <- [for (i in range64(5l)); 100l + i]   // the token list one row short of the session's six
        let why_short = prefix_insert_(cache, pool, s, short)
        t |> success(find(why_short, "recurrent state stands at 6") >= 0 && find(why_short, "tokens end at 5") >= 0,
            "a token list short of the session's position names both positions: {why_short}")
        t |> equal(1, length(cache.states), "and keeps nothing")
        var fresh <- mk_recurrent(c, pool, 0l)
        let why_none = prefix_insert_(cache, pool, fresh, toks)
        t |> success(find(why_none, "no evaled tokens stand") >= 0 && find(why_none, "n_past 0") >= 0, "a session with no evaled row says so: {why_none}")
        var none <- create_prefix_cache_(0l, 0l)
        let why_cap = prefix_insert_(none, pool, s, toks)
        t |> success(find(why_cap, "keeps no checkpoints") >= 0, "a cache that keeps no checkpoint says so: {why_cap}")
        t |> equal(0, length(none.states))
        var plain <- make_run_state_paged(c, pool)
        kv_ensure(plain, 6l)
        plain.n_past = 6l
        t |> equal(prefix_insert_(cache, pool, plain, toks), "", "a model with no recurrent state donates its pages and answers \"\"")
        release_kv_pages_(plain)
        release_kv_pages_(fresh)
        release_kv_pages_(s)
        prefix_release_(cache, pool)
        t |> equal(long_length(pool.free_groups), pool.capacity_groups, "every page back")
        delete plain
        delete none
        delete fresh
        delete short
        delete s
        delete toks
        delete cache
        delete pool
    }
}

[test(description = "A snapshot filed at a stop the cache already keeps adds no checkpoint, insert count, byte charge or page reference, but marks the kept one used now and promotes it to an opening")]
def test_prefix_snapshot_stop_touched(t : T?) {
    t |> run("a snapshot filed at a stop the cache keeps touches that checkpoint: no second one, used now, an opening where asked") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var cache <- create_prefix_cache_(0l, 8l)
        var toks <- [for (i in range64(9l)); 100l + i]
        var s <- mk_recurrent(c, pool, 6l)
        var snap <- dn_snapshot_take(s)
        prefix_insert_snapshot_(cache, pool, s, toks, snap, false)
        t |> equal(1, length(cache.states))
        t |> equal(PrefixStateKind.tail, cache.states[0].kind, "filed as a tail")
        let inserts = cache.n_state_inserts
        let bytes = cache.state_bytes
        let used = cache.states[0].last_use
        let g0 = s.block_table[0]
        let refs = pool.refcnt[g0]
        var again <- dn_snapshot_take(s)
        prefix_insert_snapshot_(cache, pool, s, toks, again, true)
        t |> equal(1, length(cache.states), "the same stop filed again leaves no second checkpoint")
        t |> equal(inserts, cache.n_state_inserts, "and counts no insert")
        t |> equal(bytes, cache.state_bytes, "nor charges its bytes again")
        t |> equal(refs, pool.refcnt[g0], "nor takes its pages again")
        t |> success(cache.states[0].last_use > used, "the kept checkpoint is used now ({cache.states[0].last_use} over {used})")
        t |> equal(PrefixStateKind.opening, cache.states[0].kind, "and an opening filed at it makes it one")
        release_kv_pages_(s)
        prefix_release_(cache, pool)
        t |> equal(long_length(pool.free_groups), pool.capacity_groups, "every page back")
        delete again
        delete snap
        delete s
        delete toks
        delete cache
        delete pool
    }
}

def private restore_panics(var s : Session; snap : DnSnapshot) : bool {
    var tripped = false
    try {
        dn_snapshot_restore(s, snap)
    } recover {
        tripped = true
    }
    return tripped
}

[test(description = "A checkpoint keeps the n-gram side input's last tokens and conv history as taken, restoring them on attach, and a snapshot of another state size is refused and leaves the session unchanged")]
def test_prefix_checkpoint_side_state(t : T?) {
    t |> run("a checkpoint carries the n-gram side input's history with the recurrent state, and a state of another geometry is refused") @(t : T?) {
        let c = mk_config(2l, 4l, 2l, 16l, 32l)
        var pool <- create_kv_pool_(c, 4l, KVDtype.f32, KVDtype.f32)
        var cache <- create_prefix_cache_()
        var s <- mk_recurrent(c, pool, 6l)
        s.ple_prev <- [7l, 8l]
        s.ple_conv_hist <- [for (i in range64(6l)); float(6000l + i)]
        var toks <- [for (i in range64(9l)); 100l + i]
        prefix_insert_(cache, pool, s, toks)
        s.ple_prev[0] = 99l   // the donor moves on; the checkpoint keeps what it took
        s.ple_conv_hist[0] = -1.0
        var w <- mk_recurrent(c, pool, 0l)
        w.ple_prev <- [-1l, -1l]
        w.ple_conv_hist |> reserve_resize(6l)
        t |> equal(0l, prefix_match_len_(cache, pool, toks), "a recurrent cache attaches at checkpoints: the probe answers nothing held")
        t |> equal(6l, prefix_attach_(cache, pool, w, toks))
        t |> success(w.ple_prev[0] == 7l && w.ple_prev[1] == 8l, "the attached session holds the checkpoint's last tokens ({w.ple_prev[0]}, {w.ple_prev[1]})")
        t |> success(w.ple_conv_hist[0] == 6000.0 && w.ple_conv_hist[5] == 6005.0, "and its conv history ({w.ple_conv_hist[0]} .. {w.ple_conv_hist[5]})")
        var snap <- dn_snapshot_take(s)
        var wide <- mk_recurrent(c, pool, 0l)
        wide.dn_state |> reserve_resize(16l)
        t |> success(restore_panics(wide, snap), "a session of another model's state size refuses the snapshot")
        t |> equal(1.0, wide.dn_state[1], "and is left as it stood")
        t |> success(!restore_panics(w, snap), "a session of the snapshot's own geometry takes it")
        release_kv_pages_(s)
        release_kv_pages_(w)
        prefix_release_(cache, pool)
        t |> equal(long_length(pool.free_groups), pool.capacity_groups, "every page is back")
        delete snap
        delete wide
        delete toks
        delete w
        delete s
        delete cache
        delete pool
    }
}

// ===== warm == cold bit-exactness on a real model (env-gated, JIT-only) =====

let MODEL_PATH = path_join(llama2c_dir(), "stories15M.bin")

def private logits_match(s : Session; all : array<float>; snap, vocab : int64) : bool {
    for (i in range64(vocab)) {
        if (s.logits[i] != all[snap * vocab + i]) {
            return false
        }
    }
    return true
}

[test(description = "On stories15M under classic prefill, shared prefix pages plus a tail eval reproduce the cold prefill's logits and eight greedy decode steps bit for bit, and a divergent suffix matches its own cold run")]
def test_prefix_warm_equals_cold(t : T?) {   // nolint:STYLE038 — cold/warm/divergent phases share one pool + cache and one flat teardown
    with_cpu_home_() {   //! the llama2.c oracle's cells read the CPU rails: the checkpoint loads on the CPU home, asked by name
        t |> run("attached pages + tail eval == cold prefill, bit-exact (needs stories15M.bin)") @(t : T?) {
            return if (!jit_only(t))
            if (!stat(MODEL_PATH).is_valid) {
                t |> skip("stories15M.bin not present")
                return
            }
            var tr <- load_checkpoint(MODEL_PATH, QuantMode.q8)
            let c = tr.config
            let saved_mode = get_prefill_attn_mode()
            with_threaded_jobque() {
                // classic prefill is bit-exact under ANY chunking (test_prefill's contract), so the
                // warm tail eval must reproduce the cold single-shot prefill byte for byte
                set_prefill_attn_mode(AttnPrefillMode.classic)
                var prompt <- [for (i in range64(21l)); 2l + i % 40l]
                let np = long_length(prompt)
                let nsteps = 8l
                var pool <- create_kv_pool_(c, 8l, KVDtype.f32, KVDtype.f32)
                var cache <- create_prefix_cache_()
                // COLD: single-shot prefill + greedy decode, snapshotting every logits vector
                var cold <- make_run_state_paged(c, pool)
                eval_(tr, cold, prompt)
                var cold_all := cold.logits
                var cold_toks, one : array<int64>
                one |> resize(1)
                var tok = argmax(cold, c.vocab_size)
                for (_i in range64(nsteps)) {
                    cold_toks |> push(tok)
                    one[0] = tok
                    eval_(tr, cold, one)
                    cold_all |> push_from(cold.logits)
                    tok = argmax(cold, c.vocab_size)
                }
                // donate: full evaled history = prompt + sampled tokens, floor(29/8) = 3 pages and a 5-row tail
                var full <- concat(prompt, cold_toks)
                prefix_insert_(cache, pool, cold, full)
                t |> equal(4l, prefix_held_groups_(cache))
                let g0 = cold.block_table[0]
                let g1 = cold.block_table[1]
                release_kv_pages_(cold)
                // WARM: attach 2 pages ((21-1)/8) shared and four rows of the third copied, classic-eval only the last token
                var warm <- make_run_state_paged(c, pool)
                t |> equal(20l, prefix_match_len_(cache, pool, prompt), "the probe reads what the attach will attach")
                t |> equal(20l, prefix_attach_(cache, pool, warm, prompt))
                t |> equal(g0, warm.block_table[0])   // the whole pages are SHARED, not copied
                t |> equal(g1, warm.block_table[1])
                t |> equal(2, pool.refcnt[g0])        // cache + warm
                var tail <- [for (j in range64(20l, np)); prompt[j]]
                eval_(tr, warm, tail)
                t |> success(logits_match(warm, cold_all, 0l, c.vocab_size), "post-prefill logits bit-exact")
                var wtok = argmax(warm, c.vocab_size)
                var bad = 0
                for (i in range64(nsteps)) {
                    if (wtok != cold_toks[i]) {
                        bad ++
                    }
                    one[0] = wtok
                    eval_(tr, warm, one)
                    if (!logits_match(warm, cold_all, 1l + i, c.vocab_size)) {
                        bad ++
                    }
                    wtok = argmax(warm, c.vocab_size)
                }
                t |> equal(0, bad)
                // DIVERGENT suffix: same 16-token prefix, different tail — warm attach == its own cold
                var prompt2 <- [for (i in range64(24l)); i < 16l ? prompt[i] : 3l + i % 30l]
                var cold2 <- make_run_state_paged(c, pool)
                eval_(tr, cold2, prompt2)
                var warm2 <- make_run_state_paged(c, pool)
                t |> equal(16l, prefix_match_len_(cache, pool, prompt2), "the probe reads what the attach will attach")
                t |> equal(16l, prefix_attach_(cache, pool, warm2, prompt2))
                var tail2 <- [for (j in range64(16l, 24l)); prompt2[j]]
                eval_(tr, warm2, tail2)
                var bad2 = 0
                for (i in range64(c.vocab_size)) {
                    if (warm2.logits[i] != cold2.logits[i]) {
                        bad2 ++
                    }
                }
                t |> equal(0, bad2)
                // teardown: everything returns to the pool
                release_kv_pages_(warm)
                release_kv_pages_(warm2)
                release_kv_pages_(cold2)
                prefix_release_(cache, pool)
                t |> equal(long_length(pool.free_groups), pool.capacity_groups)
                delete tail2
                delete warm2
                delete cold2
                delete prompt2
                delete tail
                delete warm
                delete full
                delete one
                delete cold_toks
                delete cold_all
                delete cold
                delete cache
                delete pool
                delete prompt
            }
            set_prefill_attn_mode(saved_mode)
            delete tr
        }
    }
}

//! a fresh paged session attaches `rows` of `prompt` - the last page a COPY, never `donor_page` -
//! prefills the rest and reads the cold prefill's logits bit for bit
def private attach_as_cold(t : T?; tr : Model; var cache : PrefixCache; var pool : KVPool; prompt : array<int64>; rows : int64; donor_page : int; what : string) {
    let c = tr.config
    var cold <- make_run_state_paged(c, pool)
    eval_(tr, cold, prompt)
    var warm <- make_run_state_paged(c, pool)
    t |> equal(rows, prefix_attach_(cache, pool, warm, prompt), "{what}: the rows attach")
    t |> success(warm.block_table[length(warm.block_table) - 1] != donor_page, "{what}: the partly shared page is a copy, not the donor's")
    var rest <- [for (j in range64(rows, long_length(prompt))); prompt[j]]
    eval_(tr, warm, rest)
    to_log(LOG_INFO, "{what}: argmax {argmax_of(warm.logits)} after the attach, {argmax_of(cold.logits)} cold, {mismatch_exact(warm.logits, cold.logits)} of {length(cold.logits)} logits differ\n")
    t |> equal(0, mismatch_exact(warm.logits, cold.logits), "{what}: the logits are the cold prefill's")
    release_kv_pages_(warm)
    release_kv_pages_(cold)
    delete rest
    delete warm
    delete cold
}

//! The page after the last whole hit serves the rows a prompt shares with it: the taker gets a COPY
//! of the page (the donor's stays the cache's), prefills the rest from there and lands the cold
//! prefill's logits bit for bit - the donation's partial tail whole, a whole page's leading rows, a tail's leading rows.
[test(description = "On stories15M, a prompt sharing rows of the page past the whole hits takes a copy, the donor's page staying the cache's alone, and lands the cold prefill's logits bit for bit for four row splits")]
def test_prefix_tail_copy(t : T?) {
    with_cpu_home_() {   //! the llama2.c oracle's cells read the CPU rails: the checkpoint loads on the CPU home, asked by name
        t |> run("the page past the whole hits is copied for the rows the prompt shares with it, bit-exact against the cold prefill (needs stories15M.bin)") @(t : T?) {
            return if (!jit_only(t))
            if (!stat(MODEL_PATH).is_valid) {
                t |> skip("stories15M.bin not present")
                return
            }
            var tr <- load_checkpoint(MODEL_PATH, QuantMode.q8)
            let c = tr.config
            let saved_mode = get_prefill_attn_mode()
            with_threaded_jobque() {
                set_prefill_attn_mode(AttnPrefillMode.classic)
                var history <- [for (i in range64(29l)); 2l + i % 40l]
                var pool <- create_kv_pool_(c, 8l, KVDtype.f32, KVDtype.f32)
                var cache <- create_prefix_cache_()
                var donor <- make_run_state_paged(c, pool)
                eval_(tr, donor, history)
                prefix_insert_(cache, pool, donor, history)
                let tail_group = donor.block_table[3]
                let page2_group = donor.block_table[2]
                let page0_group = donor.block_table[0]
                t |> equal(4l, cache.n_insert_pages, "the donation's partial page is an entry beside its three whole ones")
                release_kv_pages_(donor)
                t |> equal(1, pool.refcnt[tail_group], "the cache alone holds the tail page")
                var prompt <- [for (i in range64(33l)); i < 29l ? history[i] : 7l + i]
                attach_as_cold(t, tr, cache, pool, prompt, 29l, tail_group, "the whole history and four new tokens")
                t |> equal(1l, cache.n_hit_partial, "the tail was taken as the page past the whole hits")
                t |> equal(1, pool.refcnt[tail_group], "the donor's page stays the cache's alone")
                var shorter <- [for (i in range64(31l)); i < 27l ? history[i] : 5l + i]
                attach_as_cold(t, tr, cache, pool, shorter, 27l, tail_group, "three of the tail's five rows")
                var inner <- [for (i in range64(24l)); i < 20l ? history[i] : 9l + i]
                attach_as_cold(t, tr, cache, pool, inner, 20l, page2_group, "two whole pages and four rows of the third")
                t |> equal(3l, cache.n_hit_partial, "three partial takes")
                var opening <- [for (i in range64(12l)); i < 5l ? history[i] : 11l + i]
                attach_as_cold(t, tr, cache, pool, opening, 5l, page0_group, "five rows of the first page, no whole page shared")
                t |> equal(4l, cache.n_hit_partial, "the first page was copied for its leading rows")
                delete opening
                prefix_release_(cache, pool)
                t |> equal(long_length(pool.free_groups), pool.capacity_groups, "every page is back in the pool")
                delete inner
                delete shorter
                delete prompt
                delete donor
                delete cache
                delete pool
                delete history
            }
            set_prefill_attn_mode(saved_mode)
            delete tr
        }
    }
}
