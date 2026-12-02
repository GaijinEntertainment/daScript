options gen2
options indenting = 4
options strict_smart_pointers = true

module trie shared public

require lr1/lr1 public
require daslib/cmp
require strings
require math

//! Byte strings by id, as a trie in preorder: node `i`'s subtree is
//! the `size[i]` nodes from `i`, node 0 the root. The strings that
//! end at a node are `ids[first_id[i] .. first_id[i] + id_count[i])`;
//! several ids may spell the same bytes.
struct LrTrie {
    byte : array<uint8>
    size : array<int>
    first_id : array<int>
    id_count : array<int>
    ids : array<int>
    limit : int             //!< one past the largest id the strings were numbered with
}

def lr_trie(strings : array<string>) : LrTrie {
    //! The trie of `strings`, each numbered by its index; an empty string
    //! has no entry.
    var trie : LrTrie
    trie.limit = length(strings)
    var order <- [for (i in range(length(strings))); i; where !empty(strings[i])]
    sort(order) <| cmp_by(strings[_])
    var max_nodes = 1
    for (id in order) {
        max_nodes += length(strings[id])
    }
    trie.byte |> reserve(max_nodes)
    trie.size |> reserve(max_nodes)
    trie.first_id |> reserve(max_nodes)
    trie.id_count |> reserve(max_nodes)
    trie.ids |> reserve(length(order))
    trie.byte |> push(0u8)
    trie.size |> push(0)
    trie.first_id |> push(0)
    trie.id_count |> push(0)
    var prev_path : array<int>
    prev_path |> push(0)
    for (id in order) {
        peek_data(strings[id]) $(text : array<uint8> const#) {
            var kept = 0
            let shared_most = min(length(text), length(prev_path) - 1)
            while (kept < shared_most && trie.byte[prev_path[kept + 1]] == text[kept]) {
                kept++
            }
            while (length(prev_path) > kept + 1) {
                let closed = prev_path[length(prev_path) - 1]
                trie.size[closed] = length(trie.byte) - closed
                prev_path |> pop()
            }
            for (i in range(kept, length(text))) {
                prev_path |> push(length(trie.byte))
                trie.byte |> push(text[i])
                trie.size |> push(0)
                trie.first_id |> push(length(trie.ids))
                trie.id_count |> push(0)
            }
        }
        trie.id_count[prev_path[length(prev_path) - 1]]++
        trie.ids |> push(id)
    }
    for (open in prev_path) {
        trie.size[open] = length(trie.byte) - open
    }
    return <- trie
}

def lr_admitted(g : Grammar; st : LrStack; trie : LrTrie; var fr : LrFrontier;
                var ok : array<bool>) {
    //! `ok[id]` for every id `ok` has room for: whether its bytes may
    //! come next at `st`, the state untouched. One walk of the trie: a
    //! byte the acceptor refuses closes the whole subtree under it, so
    //! the cost follows the strings the grammar admits, not the count of
    //! strings.
    for (flag in ok) {
        flag = false
    }
    let room = length(ok)
    let root = lr_probe_start(st, fr)
    var ends : array<int>
    var ranges : array<range>
    var node = 1
    let nodes = length(trie.byte)
    while (node < nodes) {
        while (!empty(ends) && node >= ends[length(ends) - 1]) {
            ends |> pop()
            ranges |> pop()
        }
        let parent = empty(ranges) ? root : ranges[length(ranges) - 1]
        lr_probe_rewind(fr, parent)
        let here = lr_probe_step(g, st, fr, parent, trie.byte[node])
        if (here.x == here.y) {
            node += trie.size[node]
            continue
        }
        for (i in range(trie.first_id[node], trie.first_id[node] + trie.id_count[node])) {
            let id = trie.ids[i]
            if (id < room) {
                ok[id] = true
            }
        }
        ends |> push(node + trie.size[node])
        ranges |> push(here)
        node++
    }
}
