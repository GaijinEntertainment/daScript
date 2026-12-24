options gen2
options indenting = 4
options strict_smart_pointers = true

module lr1 shared public

require daslib/strings_boost
require math

// An LALR(1) parser generator over BYTE terminals or declared ones,
// built at run time from a grammar a program assembles
// (`GrammarBuilder`) or reads from text (`lr1/gbnf`), and an
// incremental acceptor over its tables: feed one byte or one
// terminal, ask which bytes may come next, probe a whole byte string
// with the state unmoved. The acceptor has the viable-prefix
// property - a byte or a terminal is refused the moment no sentence
// of the grammar extends the prefix - so a sampler masking tokens
// through it never emits a prefix it must later undo.

//! A set of bytes: one flag per byte value.
typedef ByteSet = bool[256]

//! A symbol on a production's right-hand side before the grammar is
//! finalized: a byte set, a declared terminal, or a rule.
struct GrammarSym {
    is_rule : bool
    is_term : bool
    rule : int          //!< the rule id when is_rule
    term : int          //!< the terminal id when is_term
    bytes : ByteSet     //!< the terminal's byte set otherwise
}

//! One production over finalized symbols: terminals are ids
//! `0 .. nclasses-1`, of byte classes or of declared terminals, rules
//! are encoded `-(1 + rule)`.
struct Production {
    lhs : int
    rhs : array<int>
}

//! A finalized grammar with its LALR(1) tables.
//! `action[state * (nclasses + 1) + cls]`: 0 = error, `1 + s` = shift
//! to state s, `-(1 + p)` = reduce by production p; the EOF column is
//! `cls == nclasses`, where `ACCEPT` marks acceptance.
//! `goto_nt[state * nrules + rule]` = the state after a reduce, or
//! -1. A cell with more than one action keeps the others in `alt`
//! (keyed by the cell index): the grammar is not LALR(1) there and
//! the acceptor forks its stack, so an ambiguous grammar still
//! accepts exactly its language; `conflicts` counts such cells and
//! `first_conflict` names the first. State `s` has the kernel items
//! `kernel_items[kernel_at[s] .. kernel_at[s + 1]]`, each
//! (production, dot); `lr_state_items` reads them.
struct Grammar {
    rule_names : array<string>
    prods : array<Production>
    term_names : array<string>  //!< the declared terminals by id; empty when the terminals are byte
                                //!< classes
    byte_class : array<int>     //!< 256 entries: byte -> terminal class; empty over declared
                                //!< terminals
    nclasses : int              //!< the terminal count: byte classes, or declared terminals
    nstates : int
    action : array<int>
    alt : table<int; array<int>>
    goto_nt : array<int>
    kernel_at : array<int>      //!< nstates + 1 offsets into `kernel_items`; empty when the build
                                //!< was refused
    kernel_items : array<int2>
    root : int                  //!< the rule the augmented start produces
    conflicts : int
    first_conflict : string
    err : string                //!< "" when the build succeeded, else why not (a reachable rule
                                //!< that derives no terminal string, an undeclared symbol, tables
                                //!< past the size limit)
    err_rule : string           //!< the rule that derives no terminal string when `err` is about
                                //!< one, else ""
}

let ACCEPT = 2147483647   //!< the EOF-column action that marks acceptance

//! Stacks under decision, each an overlay on a live stack of an
//! `LrStack`: the first `keep` states of stack `base`, then
//! `own_count` states of its own from `own_states`. While `hashed`,
//! `by_hash` finds an overlay by the hash of its states.
struct LrOverlays {
    base : array<int>
    keep : array<int>
    own_from : array<int>
    own_count : array<int>
    own_states : array<int>
    by_hash : table<uint64; int>
    hashed : bool
}

//! A probe of an `LrStack`. `live` holds the overlays of every range
//! handed out, in order: a step appends and rewrites none, so going
//! back is a truncation. The other fields are one step's scratch.
struct LrFrontier {
    live : LrOverlays
    walked : LrOverlays
    work : array<int>
    pending : int
    cur : array<int>
    reduced : array<int>
    acts : array<int>
}

//! The acceptor's state: the set of live LR stacks - one for a
//! deterministic grammar, several while an ambiguous grammar's
//! alternatives are all still open. `prefix_hashes[i][d]` covers the
//! first `d + 1` states of stack `i`; `scratch` is where `lr_step`
//! and `lr_step_bytes` decide bytes before they write.
struct LrStack {
    stacks : array<array<int>>
    prefix_hashes : array<array<uint64>>
    scratch : LrFrontier
}

//! The most stacks the acceptor keeps alive; past it the acceptor refuses, so a pathological grammar
//! cannot grow without bound.
let LR_MAX_STACKS = 256

// ===== building =====

//! Assembles a grammar: rules by name, productions as sequences of
//! rule references and either byte sets or declared terminals, never
//! both.
struct GrammarBuilder {
    rule_names : array<string>
    rule_index : table<string; int>
    term_names : array<string>
    term_index : table<string; int>
    prods : array<tuple<lhs : int; rhs : array<GrammarSym>>>
}

def private name_id(var names : array<string>; var index : table<string; int>;
                    name : string) : int {
    if (index |> key_exists(name)) {
        return index[name]
    }
    let id = length(names)
    names |> push(name)
    index[name] = id
    return id
}

//! The id of rule `name`, declared on first mention.
def rule_id(var gb : GrammarBuilder; name : string) : int =>
    name_id(gb.rule_names, gb.rule_index, name)

//! The id of terminal `name`, declared on first mention: the token
//! `lr_step_term` takes. Rules have names of their own.
def term_id(var gb : GrammarBuilder; name : string) : int =>
    name_id(gb.term_names, gb.term_index, name)

def sym_rule(rule : int) : GrammarSym => GrammarSym(is_rule = true, rule = rule)

def sym_term(term : int) : GrammarSym => GrammarSym(is_term = true, term = term)

def sym_byte(b : int) : GrammarSym {
    var s : GrammarSym
    s.bytes[b] = true
    return s
}

def sym_bytes(bytes : ByteSet) : GrammarSym {
    var s : GrammarSym
    s.bytes = bytes
    return s
}

//! Add `lhs -> rhs`; an empty `rhs` is the epsilon production.
def add_production(var gb : GrammarBuilder; lhs : int; var rhs : array<GrammarSym>) {
    gb.prods |> emplace((lhs = lhs, rhs <- rhs))
}

def byteset_empty(bs : ByteSet) : bool {
    for (i in range(256)) {
        if (bs[i]) {
            return false
        }
    }
    return true
}

// the finest partition of the byte alphabet that every terminal set of the grammar is a union of:
// refine a single class by each set in turn
def private byte_classes(gb : GrammarBuilder; var cls : array<int>) : int {
    cls |> resize(256)
    for (i in range(256)) {
        cls[i] = 0
    }
    var n = 1
    for (p in gb.prods) {
        for (s in p.rhs) {
            continue if (s.is_rule)
            // every class split by this set: members inside keep a fresh id per old class
            var inscope remap : table<int; int>
            for (b in range(256)) {
                continue if (!s.bytes[b])
                let old = cls[b]
                if (!(remap |> key_exists(old))) {
                    // does the old class have members outside the set? if not, no split
                    var outside = false
                    for (c in range(256)) {
                        if (cls[c] == old && !s.bytes[c]) {
                            outside = true
                            break
                        }
                    }
                    remap[old] = outside ? n : old
                    if (outside) {
                        n++
                    }
                }
                cls[b] = remap[old]
            }
        }
    }
    // the classes are numbered by first appearance; compact them to 0..n-1 in byte order
    var seen : table<int; int>
    var next = 0
    for (b in range(256)) {
        if (!(seen |> key_exists(cls[b]))) {
            seen[cls[b]] = next
            next++
        }
        cls[b] = seen[cls[b]]
    }
    return next
}

// ----- LR(0) items and the canonical collection -----

struct private Item {
    prod : int
    dot : int
}

struct private LrState {
    kernel : array<Item>
    la : array<table<int>>          //!< per kernel item: lookahead terminal classes (EOF = nclasses)
    trans : table<int; int>         //!< symbol -> state
}

struct private Builder {
    prods : array<Production>
    nrules : int
    nclasses : int
    item_base : array<int>          //!< per production: the dense id of its dot-0 item
    nullable : array<bool>
    first : array<table<int>>       //!< per rule: terminal classes that can start it
    by_lhs : array<array<int>>      //!< per rule: its productions
    states : array<LrState>
    state_index : table<string; int>
}

//! the dense id of an item, one per (production, dot) pair
def private item_id(b : Builder; it : Item) : int => b.item_base[it.prod] + it.dot

def private item_la_key(b : Builder; it : Item; la : int) : int64 =>
    int64(item_id(b, it)) * int64(b.nclasses + 1 - HASH_LA) + int64(la - HASH_LA)

def private sym_is_rule(s : int) : bool => s < 0
def private sym_rule_of(s : int) : int => -1 - s

def private compute_first(var b : Builder) {
    b.nullable |> resize(b.nrules)
    b.first |> resize(b.nrules)
    var changed = true
    while (changed) {
        changed = false
        for (p in b.prods) {
            var all_null = true
            for (s in p.rhs) {
                if (sym_is_rule(s)) {
                    let r = sym_rule_of(s)
                    for (c in keys(b.first[r])) {
                        if (!(b.first[p.lhs] |> key_exists(c))) {
                            b.first[p.lhs] |> insert(c)
                            changed = true
                        }
                    }
                    if (!b.nullable[r]) {
                        all_null = false
                        break
                    }
                } else {
                    if (!(b.first[p.lhs] |> key_exists(s))) {
                        b.first[p.lhs] |> insert(s)
                        changed = true
                    }
                    all_null = false
                    break
                }
            }
            if (all_null && !b.nullable[p.lhs]) {
                b.nullable[p.lhs] = true
                changed = true
            }
        }
    }
}

// FIRST of the symbol string `syms[from..]` followed by lookahead `la`, added into `out`
def private first_of_tail(b : Builder; syms : array<int>; from : int; la : int; var out : table<int>) {
    for (i in range(from, length(syms))) {
        let s = syms[i]
        if (!sym_is_rule(s)) {
            out |> insert(s)
            return
        }
        let r = sym_rule_of(s)
        for (c in keys(b.first[r])) {
            out |> insert(c)
        }
        if (!b.nullable[r]) {
            return
        }
    }
    out |> insert(la)
}

// LR(0) closure of a kernel: the kernel items plus every `B -> .gamma` for a rule B after a dot
def private closure0(b : Builder; kernel : array<Item>) : array<Item> {
    var items := kernel
    var seen : table<int>
    for (it in items) {
        seen |> insert(item_id(b, it))
    }
    var i = 0
    while (i < length(items)) {
        let it = items[i]
        let p & = unsafe(b.prods[it.prod])
        if (it.dot < length(p.rhs) && sym_is_rule(p.rhs[it.dot])) {
            for (q in b.by_lhs[sym_rule_of(p.rhs[it.dot])]) {
                let ni = Item(prod = q, dot = 0)
                if (!(seen |> key_exists(item_id(b, ni)))) {
                    seen |> insert(item_id(b, ni))
                    items |> push(ni)
                }
            }
        }
        i++
    }
    return <- items
}

def private kernel_key(b : Builder; kernel : array<Item>) : string {
    var keys : array<int>
    keys |> reserve(length(kernel))
    for (it in kernel) {
        keys |> push(item_id(b, it))
    }
    sort(keys)
    return join(keys, ",")
}

// the state reached from `kernel`'s closure on `sym`: its kernel items, or none
def private goto_kernel(b : Builder; closure : array<Item>; sym : int) : array<Item> {
    var out : array<Item>
    for (it in closure) {
        let p & = unsafe(b.prods[it.prod])
        if (it.dot < length(p.rhs) && p.rhs[it.dot] == sym) {
            out |> push(Item(prod = it.prod, dot = it.dot + 1))
        }
    }
    return <- out
}

def private state_of(var b : Builder; var kernel : array<Item>) : int {
    let key = kernel_key(b, kernel)
    if (b.state_index |> key_exists(key)) {
        return b.state_index[key]
    }
    let id = length(b.states)
    var st : LrState
    st.kernel <- kernel
    st.la |> resize(length(st.kernel))
    b.states |> emplace(st)
    b.state_index[key] = id
    return id
}

def private build_lr0(var b : Builder) {
    var start : array<Item>
    start |> push(Item(prod = 0, dot = 0))
    state_of(b, start)
    var i = 0
    while (i < length(b.states)) {
        var inscope closure <- closure0(b, b.states[i].kernel)
        // every symbol after a dot, each once, in closure order
        var inscope syms : array<int>
        var inscope seen : table<int>
        for (it in closure) {
            let p & = unsafe(b.prods[it.prod])
            if (it.dot < length(p.rhs)) {
                let s = p.rhs[it.dot]
                if (!(seen |> key_exists(s))) {
                    seen |> insert(s)
                    syms |> push(s)
                }
            }
        }
        for (s in syms) {
            var k <- goto_kernel(b, closure, s)
            let to = state_of(b, k)
            b.states[i].trans[s] = to
        }
        i++
    }
}

// ----- LALR(1) lookaheads: spontaneous generation and propagation (the dragon book's 4.7.5) -----

struct private Prop {
    from_state : int
    from_item : int
    to_state : int
    to_item : int
}

def private kernel_item_index(st : LrState; it : Item) : int {
    for (i, k in count(), st.kernel) {
        if (k.prod == it.prod && k.dot == it.dot) {
            return i
        }
    }
    return -1
}

// LR(1) closure of one item with lookahead `la`: (item, lookahead)
// pairs. `seen` is empty on entry and on return
def private closure1(b : Builder; it0 : Item; la0 : int;
                     var seen : table<int64>) : array<tuple<it : Item; la : int>> {
    var items : array<tuple<it : Item; la : int>>
    items |> push((it = it0, la = la0))
    let p0 & = unsafe(b.prods[it0.prod])
    return <- items if (it0.dot >= length(p0.rhs) || !sym_is_rule(p0.rhs[it0.dot]))
    seen |> insert(item_la_key(b, it0, la0))
    var i = 0
    while (i < length(items)) {
        let cur = items[i]
        let p & = unsafe(b.prods[cur.it.prod])
        if (cur.it.dot < length(p.rhs) && sym_is_rule(p.rhs[cur.it.dot])) {
            var inscope las : table<int>
            first_of_tail(b, p.rhs, cur.it.dot + 1, cur.la, las)
            for (q in b.by_lhs[sym_rule_of(p.rhs[cur.it.dot])]) {
                for (la in keys(las)) {
                    let key = item_la_key(b, Item(prod = q, dot = 0), la)
                    if (!(seen |> key_exists(key))) {
                        seen |> insert(key)
                        items |> push((it = Item(prod = q, dot = 0), la = la))
                    }
                }
            }
        }
        i++
    }
    // not clear: it zeroes every slot of the table, which stays the size
    // of the largest closure
    for (c in items) {
        seen |> erase(item_la_key(b, c.it, c.la))
    }
    return <- items
}

let private HASH_LA = -2   //!< the propagation marker lookahead (the dragon book's #)

def private compute_lookaheads(var b : Builder) {
    var props : array<Prop>
    var inscope seen : table<int64>
    let eof = b.nclasses
    b.states[0].la[0] |> insert(eof)
    for (si in range(length(b.states))) {
        for (ki in range(length(b.states[si].kernel))) {
            var inscope cl <- closure1(b, b.states[si].kernel[ki], HASH_LA, seen)
            for (c in cl) {
                let p & = unsafe(b.prods[c.it.prod])
                continue if (c.it.dot >= length(p.rhs))
                let sym = p.rhs[c.it.dot]
                let to = b.states[si].trans[sym]
                let ti = kernel_item_index(b.states[to], Item(prod = c.it.prod, dot = c.it.dot + 1))
                if (c.la == HASH_LA) {
                    props |> push(Prop(from_state = si, from_item = ki, to_state = to, to_item = ti))
                } else {
                    b.states[to].la[ti] |> insert(c.la)
                }
            }
        }
    }
    var changed = true
    while (changed) {
        changed = false
        for (pr in props) {
            for (la in keys(b.states[pr.from_state].la[pr.from_item])) {
                if (!(b.states[pr.to_state].la[pr.to_item] |> key_exists(la))) {
                    b.states[pr.to_state].la[pr.to_item] |> insert(la)
                    changed = true
                }
            }
        }
    }
}

// ----- the tables -----

def private describe_terminal(g : Grammar; term : int) : string =>
    empty(g.term_names) ? "class {term}" : "terminal {g.term_names[term]}"

let private NO_DOT = -1

//! `prods` is an argument because `g.prods` is still empty while the
//! tables are built
def private describe_prod(g : Grammar; prods : array<Production>; p, dot : int) : string {
    let pr & = unsafe(prods[p])
    return build_string() $(var w) {
        w |> write(g.rule_names[pr.lhs])
        w |> write(" ::=")
        for (s, i in pr.rhs, count()) {
            w |> write(i == dot ? " . " : " ")
            if (sym_is_rule(s)) {
                w |> write(g.rule_names[sym_rule_of(s)])
            } else {
                w |> write("[{describe_terminal(g, s)}]")
            }
        }
        if (dot == length(pr.rhs)) {
            w |> write(" .")
        }
    }
}

def private add_reduce_action(b : Builder; var g : Grammar; si, prod, la : int) {
    let cell = si * (b.nclasses + 1) + la
    let want = prod == 0 ? ACCEPT : -(1 + prod)
    let have = g.action[cell]
    if (have != 0 && have != want) {
        var dup = false
        if (g.alt |> key_exists(cell)) {
            for (a in g.alt[cell]) {
                dup ||= a == want
            }
        }
        return if (dup)
        if (g.conflicts == 0) {
            let kind = have > 0 && have != ACCEPT ? "shift/reduce" : "reduce/reduce"
            let on = la == b.nclasses ? "end of input" : describe_terminal(g, la)
            g.first_conflict = (
                "{kind} conflict in state {si} on {on}: {describe_prod(g, b.prods, prod, NO_DOT)}")
        }
        g.conflicts++
        g.alt[cell] |> push(want)
        return
    }
    g.action[cell] = want
}

// a kernel item with more than MARKER_AFTER lookaheads takes one
// marker closure in place of a closure per lookahead
let private MARKER_AFTER = 1

def private has_marker_item(b : Builder; si : int) : bool {
    for (la in b.states[si].la) {
        return true if (length(la) > MARKER_AFTER)
    }
    return false
}

// writes the reduce actions of state `si` into cells that hold no
// action yet: a kernel item with at most MARKER_AFTER lookaheads
// takes the closure of each, a larger one the marker closure. On a
// cell that would hold two actions it clears what it wrote and
// answers false
def private reduce_once(b : Builder; var g : Grammar; si : int; var written : array<int>;
                        var seen : table<int64>) : bool {
    written |> clear()
    let width = b.nclasses + 1
    for (ki in range(length(b.states[si].kernel))) {
        let n = length(b.states[si].la[ki])
        if (n <= MARKER_AFTER) {
            for (la0 in keys(b.states[si].la[ki])) {
                var inscope one <- closure1(b, b.states[si].kernel[ki], la0, seen)
                for (c in one) {
                    let p & = unsafe(b.prods[c.it.prod])
                    continue if (c.it.dot < length(p.rhs))
                    let want = c.it.prod == 0 ? ACCEPT : -(1 + c.it.prod)
                    return false if (!write_once(g, written, si * width + c.la, want))
                }
            }
            continue
        }
        var inscope cl <- closure1(b, b.states[si].kernel[ki], HASH_LA, seen)
        for (c in cl) {
            let p & = unsafe(b.prods[c.it.prod])
            continue if (c.it.dot < length(p.rhs))
            let want = c.it.prod == 0 ? ACCEPT : -(1 + c.it.prod)
            if (c.la != HASH_LA) {
                return false if (!write_once(g, written, si * width + c.la, want))
                continue
            }
            for (la in keys(b.states[si].la[ki])) {
                return false if (!write_once(g, written, si * width + la, want))
            }
        }
    }
    return true
}

def private write_once(var g : Grammar; var written : array<int>; cell, want : int) : bool {
    let have = g.action[cell]
    if (have == 0) {
        g.action[cell] = want
        written |> push(cell)
        return true
    }
    return true if (have == want)
    for (w in written) {
        g.action[w] = 0
    }
    return false
}

// a state with a cell of two actions takes one closure per (kernel
// item, lookahead): that order decides which action stays in
// `action`, the order of `alt` and `first_conflict`
def private reduce_by_lookahead(b : Builder; var g : Grammar; si : int; var seen : table<int64>) {
    for (ki in range(length(b.states[si].kernel))) {
        for (la0 in keys(b.states[si].la[ki])) {
            var inscope cl <- closure1(b, b.states[si].kernel[ki], la0, seen)
            for (c in cl) {
                let p & = unsafe(b.prods[c.it.prod])
                continue if (c.it.dot < length(p.rhs))
                add_reduce_action(b, g, si, c.it.prod, c.la)
            }
        }
    }
}

//! the most cells a table may have: `length` and an index of an array
//! are `int`
let private MAX_TABLE_CELLS = 2147483647l

def table_size_fault(nstates, terminal_columns, nrules : int) : string {
    //! Why the tables of `nstates` states cannot be built, or "": the
    //! action table has `terminal_columns` columns, the end of input
    //! included, the goto table `nrules`, and neither may have more than
    //! 2147483647 cells. This is the size check `build_grammar` uses.
    for (table_name, columns in fixed_array("action", "goto"),
                                fixed_array(terminal_columns, nrules)) {
        if (int64(nstates) * int64(columns) > MAX_TABLE_CELLS) {
            return ("the {table_name} table is too large: {nstates} states by {columns} columns, "
                    + "at most {MAX_TABLE_CELLS} cells")
        }
    }
    return ""
}

[arch(at="../ARCHITECTURE.md#state-kernels")]
def private keep_kernels(b : Builder; var g : Grammar) {
    var total = 0
    for (st in b.states) {
        total += length(st.kernel)
    }
    g.kernel_at |> reserve(length(b.states) + 1)
    g.kernel_items |> reserve(total)
    g.kernel_at |> push(0)
    for (st in b.states) {
        for (it in st.kernel) {
            g.kernel_items |> push(int2(it.prod, it.dot))
        }
        g.kernel_at |> push(length(g.kernel_items))
    }
}

def private build_tables(var b : Builder; var g : Grammar) {
    let width = b.nclasses + 1
    var inscope written : array<int>
    var inscope seen : table<int64>
    g.nstates = length(b.states)
    keep_kernels(b, g)
    // a resize with no reserve before it panics past max_unreserved_size
    g.action |> reserve(g.nstates * width)
    g.action |> resize(g.nstates * width)
    g.goto_nt |> reserve(g.nstates * b.nrules)
    g.goto_nt |> resize(g.nstates * b.nrules)
    for (i in range(length(g.goto_nt))) {
        g.goto_nt[i] = -1
    }
    for (si in range(length(b.states))) {
        for (s, to in keys(b.states[si].trans), values(b.states[si].trans)) {
            if (sym_is_rule(s)) {
                g.goto_nt[si * b.nrules + sym_rule_of(s)] = to
            } else {
                g.action[si * width + s] = 1 + to
            }
        }
        // reductions: every completed item of the LR(1) closure of the kernel with its lookaheads
        if (!has_marker_item(b, si) || !reduce_once(b, g, si, written, seen)) {
            reduce_by_lookahead(b, g, si, seen)
        }
    }
}

// every rule the start reaches derives some terminal string - the condition under which the
// viable-prefix property means "every accepted prefix completes"
def private check_well_formed(b : Builder; var g : Grammar) {
    var productive : array<bool>
    productive |> resize(b.nrules)
    var changed = true
    while (changed) {
        changed = false
        for (p in b.prods) {
            continue if (productive[p.lhs])
            var ok = true
            for (s in p.rhs) {
                if (sym_is_rule(s) && !productive[sym_rule_of(s)]) {
                    ok = false
                    break
                }
            }
            if (ok) {
                productive[p.lhs] = true
                changed = true
            }
        }
    }
    var reach : array<bool>
    reach |> resize(b.nrules)
    var todo : array<int>
    todo |> push(b.prods[0].lhs)
    reach[b.prods[0].lhs] = true
    while (!empty(todo)) {
        let r = todo[length(todo) - 1]
        todo |> pop()
        for (q in b.by_lhs[r]) {
            for (s in b.prods[q].rhs) {
                if (sym_is_rule(s) && !reach[sym_rule_of(s)]) {
                    reach[sym_rule_of(s)] = true
                    todo |> push(sym_rule_of(s))
                }
            }
        }
    }
    for (r in range(b.nrules)) {
        if (reach[r] && !productive[r] && empty(g.err)) {
            g.err = "rule '{g.rule_names[r]}' derives no terminal string"
            g.err_rule = g.rule_names[r]
        }
    }
    // a rule the root never reaches is dead text, not a defect: a grammar file keeps its helpers
}

def private is_over_terms(gb : GrammarBuilder) : bool {
    return true if (!empty(gb.term_names))
    for (p in gb.prods) {
        for (s in p.rhs) {
            return true if (s.is_term)
        }
    }
    return false
}

def private symbol_fault(gb : GrammarBuilder; s : GrammarSym) : string {
    if (s.is_rule) {
        return (s.rule >= 0 && s.rule < length(gb.rule_names)
                   ? "" : "rule {s.rule}, which is not declared")
    }
    if (s.is_term) {
        return (s.term >= 0 && s.term < length(gb.term_names)
                   ? "" : "terminal {s.term}, which is not declared")
    }
    return "a byte set in a grammar over declared terminals"
}

//! why a grammar over declared terminals cannot be built, or ""
def private check_symbols(gb : GrammarBuilder; root : int) : string {
    let nrules = length(gb.rule_names)
    return "root rule {root} is not a declared rule" if (root < 0 || root >= nrules)
    for (i, p in count(), gb.prods) {
        if (p.lhs < 0 || p.lhs >= nrules) {
            return "production {i} has left-hand side {p.lhs}, not a declared rule"
        }
        for (s in p.rhs) {
            let what = symbol_fault(gb, s)
            return "production {i} of '{gb.rule_names[p.lhs]}' uses {what}" if (!empty(what))
        }
    }
    return ""
}

[arch(at="../ARCHITECTURE.md#declared-terminals")]
def private number_terminals(gb : GrammarBuilder; var g : Grammar) {
    if (is_over_terms(gb)) {
        g.term_names := gb.term_names
        g.nclasses = length(g.term_names)
        g.err = check_symbols(gb, g.root)
    } else {
        g.nclasses = byte_classes(gb, g.byte_class)
    }
}

//! Finalize `gb` with `root` as the start rule: terminals,
//! productions, LALR(1) tables. The result's `err` is non-empty for a
//! grammar with a reachable rule that derives no terminal string, and
//! for one over declared terminals that uses an undeclared symbol or
//! a byte set, and for one whose tables would pass
//! `table_size_fault`'s limit; such a grammar accepts nothing. A
//! table conflict is not an error: the acceptor forks its stack
//! there.
def build_grammar(var gb : GrammarBuilder; root : int) : Grammar {
    var g : Grammar
    g.rule_names := gb.rule_names
    g.root = root
    number_terminals(gb, g)
    return <- g if (!empty(g.err))
    // the augmented start `S' -> root` is production 0; its rule takes the last id
    let start_rule = length(g.rule_names)
    g.rule_names |> push("<start>")
    var b = Builder(nclasses = g.nclasses, nrules = length(g.rule_names))
    var set_rules : table<string; int>   // one rule per distinct class set
    var p0 : Production
    p0.lhs = start_rule
    p0.rhs |> push(-(1 + root))
    b.prods |> reserve(length(gb.prods) + 1)
    b.prods |> emplace(p0)
    for (gp in gb.prods) {
        var p : Production
        p.lhs = gp.lhs
        for (s in gp.rhs) {
            if (s.is_rule || s.is_term) {
                p.rhs |> push(s.is_rule ? -(1 + s.rule) : s.term)
            } else {
                // the set is a union of whole classes: one class is a terminal in place, several a fresh
                // rule with one production per class
                var inscope classes : array<int>
                var inscope seen : table<int>
                for (bt in range(256)) {
                    if (s.bytes[bt] && !(seen |> key_exists(g.byte_class[bt]))) {
                        seen |> insert(g.byte_class[bt])
                        classes |> push(g.byte_class[bt])
                    }
                }
                if (length(classes) == 1) {
                    p.rhs |> push(classes[0])
                } else {
                    sort(classes)
                    let key = join(classes, ",")
                    if (!(set_rules |> key_exists(key))) {
                        let alt = length(g.rule_names)
                        g.rule_names |> push("<set{alt}>")
                        b.prods |> reserve(length(b.prods) + length(classes))
                        for (c in classes) {
                            var q : Production
                            q.lhs = alt
                            q.rhs |> push(c)
                            b.prods |> emplace(q)
                        }
                        set_rules[key] = alt
                    }
                    p.rhs |> push(-(1 + set_rules[key]))
                }
            }
        }
        b.prods |> emplace(p)
    }
    b.nrules = length(g.rule_names)
    b.by_lhs |> resize(b.nrules)
    b.item_base |> reserve(length(b.prods))
    var next_item = 0
    for (i, p in count(), b.prods) {
        b.by_lhs[p.lhs] |> push(i)
        b.item_base |> push(next_item)
        next_item += length(p.rhs) + 1
    }
    check_well_formed(b, g)
    if (!empty(g.err)) {
        g.prods <- b.prods
        return <- g
    }
    compute_first(b)
    build_lr0(b)
    g.err = table_size_fault(length(b.states), b.nclasses + 1, b.nrules)
    if (empty(g.err)) {
        compute_lookaheads(b)
        build_tables(b, g)
    }
    g.prods <- b.prods
    return <- g
}

[arch(at="../ARCHITECTURE.md#state-kernels")]
def lr_state_items(g : Grammar; s : int) : array<int2> {
    //! The kernel items of state `s`, each (production, dot): what the
    //! grammar is reading there. Empty for a number that is no state, so
    //! for every number on a grammar whose build was refused.
    var items : array<int2>
    return <- items if (s < 0 || s >= g.nstates)
    return <- [for (i in range(g.kernel_at[s], g.kernel_at[s + 1])); g.kernel_items[i]]
}

def describe_item(g : Grammar; it : int2) : string {
    //! The text of an item, of a kernel or not:
    //! `sum ::= sum . [terminal PLUS] [terminal ID]`, a byte class as
    //! `[class 3]`. Empty when the grammar has no such production or the
    //! production no such dot.
    return "" if (it.x < 0 || it.x >= length(g.prods) || it.y < 0
                  || it.y > length(g.prods[it.x].rhs))
    return describe_prod(g, g.prods, it.x, it.y)
}

// ===== the acceptor =====

//! A fresh stack set at the start state.
[unused_argument(g)]
def lr_start(g : Grammar) : LrStack {
    var st : LrStack
    var one : array<int>
    one |> push(0)
    var hashes : array<uint64>
    hashes |> push(hash_combine64(FNV1A_SEED, 0ul))
    st.stacks |> emplace(one)
    st.prefix_hashes |> emplace(hashes)
    return <- st
}

//! Whether two arrays hold the same values in the same order.
def ints_equal(a, b : array<int>) : bool {
    return false if (length(a) != length(b))
    for (x, y in a, b) {
        return false if (x != y)
    }
    return true
}

def private overlays_clear(var set : LrOverlays) {
    set.base |> clear()
    set.keep |> clear()
    set.own_from |> clear()
    set.own_count |> clear()
    set.own_states |> clear()
    forget_hashes(set)
}

def private forget_hashes(var set : LrOverlays) {
    if (set.hashed) {
        set.by_hash |> clear()
        set.hashed = false
    }
}

def private frontier_reset(var fr : LrFrontier; stacks : array<array<int>>) : range {
    overlays_clear(fr.live)
    let n = length(stacks)
    fr.live.base |> reserve(n)
    fr.live.keep |> reserve(n)
    fr.live.own_from |> reserve(n)
    fr.live.own_count |> reserve(n)
    for (i in range(n)) {
        fr.live.base |> push(i)
        fr.live.keep |> push(length(stacks[i]))
        fr.live.own_from |> push(0)
        fr.live.own_count |> push(0)
    }
    return range(0, n)
}

def private frontier_truncate(var fr : LrFrontier; n : int) {
    fr.live.own_states |> resize(n > 0 ? fr.live.own_from[n - 1] + fr.live.own_count[n - 1] : 0)
    fr.live.base |> resize(n)
    fr.live.keep |> resize(n)
    fr.live.own_from |> resize(n)
    fr.live.own_count |> resize(n)
}

def private overlay_hash(prefix_hashes : array<array<uint64>>; b, k : int; states : array<int>;
                         from, count : int) : uint64 {
    var h = prefix_hashes[b][k - 1]
    for (i in range(from, from + count)) {
        h = hash_combine64(h, uint64(states[i]))
    }
    return h
}

//! walked from the top down: overlays on one base share every state
//! below both keeps
def private overlays_equal(stacks : array<array<int>>; b1, k1 : int; s1 : array<int>; f1, c1 : int;
                           b2, k2 : int; s2 : array<int>; f2, c2 : int) : bool {
    return false if (k1 + c1 != k2 + c2)
    var i = k1 + c1
    while (i > 0) {
        i--
        return true if (b1 == b2 && i < k1 && i < k2)
        let x = i < k1 ? stacks[b1][i] : s1[f1 + i - k1]
        let y = i < k2 ? stacks[b2][i] : s2[f2 + i - k2]
        return false if (x != y)
    }
    return true
}

//! the overlay `(b, k, states)` joins `set`; with `unique`, false and
//! nothing added when the set already holds it since its hashes were
//! last forgotten
[arch(at="../ARCHITECTURE.md#overlay")]
def private overlay_add(stacks : array<array<int>>; prefix_hashes : array<array<uint64>>;
                        var set : LrOverlays;
                        b, k : int; states : array<int>; unique : bool) : bool {
    if (unique) {
        let h = overlay_hash(prefix_hashes, b, k, states, 0, length(states))
        let at = set.by_hash?[h] ?? -1
        if (at >= 0 && overlays_equal(stacks, b, k, states, 0, length(states),
                set.base[at], set.keep[at], set.own_states, set.own_from[at], set.own_count[at])) {
            return false
        }
        set.by_hash[h] = length(set.base)
        set.hashed = true
    }
    set.base |> push(b)
    set.keep |> push(k)
    set.own_from |> push(length(set.own_states))
    set.own_count |> push(length(states))
    set.own_states |> push_from(states)
    return true
}

def private work_push(var fr : LrFrontier; b, k, floor : int; states : array<int>) {
    fr.work |> push_from(states)
    fr.work |> push(length(states))   // nolint:STYLE012 - a record appended to the records under it
    fr.work |> push(floor)
    fr.work |> push(k)
    fr.work |> push(b)
    fr.pending++
}

//! the item on top of the work stack: its own states go to `fr.cur`.
//! `floor` is the fewest of them it held since the step began
def private work_pop(var fr : LrFrontier) : tuple<b : int; k : int; floor : int> {
    let n = length(fr.work)
    let b = fr.work[n - 1]
    let k = fr.work[n - 2]
    let floor = fr.work[n - 3]
    let c = fr.work[n - 4]
    fr.cur |> clear()
    fr.cur |> reserve(c)
    for (i in range(n - 4 - c, n - 4)) {
        fr.cur |> push(fr.work[i])
    }
    fr.work |> resize(n - 4 - c)
    fr.pending--
    return (b = b, k = k, floor = floor)
}

//! reduce by `prod` on the stack `stacks[b][0..k)` plus `states`: the
//! base states it keeps, -1 when the goto is undefined
def private reduce_onto(g : Grammar; stacks : array<array<int>>; b, k : int;
                        var states : array<int>; prod : int) : int {
    let p & = unsafe(g.prods[prod])
    let n = length(p.rhs)
    let have = length(states)
    var keep = k
    if (n <= have) {
        states |> resize(have - n)
    } else {
        states |> clear()
        keep -= n - have
    }
    let top = empty(states) ? stacks[b][keep - 1] : states[length(states) - 1]
    let to = g.goto_nt[top * length(g.rule_names) + p.lhs]
    return -1 if (to < 0)
    states |> push(to)
    return keep
}

//! every action of a conflicting cell on the item `(b, k, fr.cur)`;
//! false when the step is over the limit
[arch(at="../ARCHITECTURE.md#stack-set")]
def private fork_item(g : Grammar; stacks : array<array<int>>;
                      prefix_hashes : array<array<uint64>>; var fr : LrFrontier;
                      b, k, floor, cell : int; var accepted : bool&) : bool {
    fr.acts |> clear()
    fr.acts |> push(g.action[cell])
    g.alt |> get(cell) $(extra) {
        fr.acts |> push_from(extra)
    }
    for (a in fr.acts) {
        if (a == ACCEPT) {
            accepted = true
        } elif (a > 0) {
            fr.cur |> push(a - 1)
            overlay_add(stacks, prefix_hashes, fr.live, b, k, fr.cur, true)
            fr.cur |> pop()
        } else {
            fr.reduced |> clear()
            fr.reduced |> push_from(fr.cur)
            let keep = reduce_onto(g, stacks, b, k, fr.reduced, -1 - a)
            continue if (keep < 0)
            let next_floor = min(floor, length(fr.reduced) - 1)
            return false if (length(fr.reduced) - next_floor > g.nstates)
            if (overlay_add(stacks, prefix_hashes, fr.walked, b, keep, fr.reduced, true)) {
                work_push(fr, b, keep, next_floor, fr.reduced)
            }
        }
    }
    return true
}

//! Walks every reduce chain of the overlays `at` on lookahead `cls`,
//! appending one overlay per chain that ends in a shift: their count,
//! or on the end-of-input column 1 when some chain accepts. -1 past
//! the acceptor's limit: LR_MAX_STACKS live forks, or a chain
//! `nstates` states above its lowest point.
[arch(at="../ARCHITECTURE.md#overlay")]
def private frontier_step(g : Grammar; stacks : array<array<int>>;
                          prefix_hashes : array<array<uint64>>; var fr : LrFrontier;
                          at : range; cls : int) : int {
    let first = length(fr.live.base)
    fr.work |> clear()
    fr.pending = 0
    overlays_clear(fr.walked)
    forget_hashes(fr.live)
    for (o in at) {
        fr.cur |> clear()
        fr.cur |> reserve(fr.live.own_count[o])
        for (i in range(fr.live.own_from[o], fr.live.own_from[o] + fr.live.own_count[o])) {
            fr.cur |> push(fr.live.own_states[i])
        }
        work_push(fr, fr.live.base[o], fr.live.keep[o], length(fr.cur), fr.cur)
    }
    let ambiguous = g.conflicts > 0
    var unique = at.y - at.x > 1
    var accepted = false
    while (fr.pending > 0) {
        let item = work_pop(fr)
        var k = item.k
        var floor = item.floor
        while (true) {
            let top = empty(fr.cur) ? stacks[item.b][k - 1] : fr.cur[length(fr.cur) - 1]
            let cell = top * (g.nclasses + 1) + cls
            let a = g.action[cell]
            break if (a == 0)
            if (ambiguous && g.alt |> key_exists(cell)) {
                unique = true
                return -1 if (!fork_item(g, stacks, prefix_hashes, fr, item.b, k, floor, cell,
                    accepted))
                break
            }
            if (a == ACCEPT) {
                accepted = true
                break
            }
            if (a > 0) {
                fr.cur |> push(a - 1)
                overlay_add(stacks, prefix_hashes, fr.live, item.b, k, fr.cur, unique)
                break
            }
            k = reduce_onto(g, stacks, item.b, k, fr.cur, -1 - a)
            break if (k < 0)
            floor = min(floor, length(fr.cur) - 1)
            return -1 if (length(fr.cur) - floor > g.nstates)
        }
        return -1 if (length(fr.live.base) - first + fr.pending > LR_MAX_STACKS)
    }
    return (accepted ? 1 : 0) if (cls == g.nclasses)
    return length(fr.live.base) - first
}

[arch(at="../ARCHITECTURE.md#overlay")]
def private apply_overlay(var stack : array<int>; var hashes : array<uint64>; set : LrOverlays;
                          o : int) {
    let k = set.keep[o]
    stack |> resize(k)
    hashes |> resize(k)
    var h = hashes[k - 1]
    for (i in range(set.own_from[o], set.own_from[o] + set.own_count[o])) {
        let state = set.own_states[i]
        h = hash_combine64(h, uint64(state))
        // an exact-size reserve here would move the whole stack a byte
        stack |> push(state)    // nolint:PERF006
        hashes |> push(h)       // nolint:PERF006
    }
}

//! the stack set becomes the overlays `at`: an overlay that is the
//! last on its stack takes that stack and rewrites its top in place,
//! any other is a copy
[arch(at="../ARCHITECTURE.md#overlay")]
def private commit(var stacks : array<array<int>>; var prefix_hashes : array<array<uint64>>;
                   set : LrOverlays; at : range) {
    if (at.y - at.x == 1 && length(stacks) == 1) {
        apply_overlay(stacks[0], prefix_hashes[0], set, at.x)
        return
    }
    var uses : array<int>
    uses |> resize(length(stacks))
    for (o in at) {
        uses[set.base[o]]++
    }
    var next_stacks : array<array<int>>
    var next_hashes : array<array<uint64>>
    next_stacks |> reserve(at.y - at.x)
    next_hashes |> reserve(at.y - at.x)
    for (o in at) {
        let b = set.base[o]
        uses[b]--
        if (uses[b] == 0) {
            var stack <- stacks[b]
            var hashes <- prefix_hashes[b]
            apply_overlay(stack, hashes, set, o)
            next_stacks |> emplace(stack)
            next_hashes |> emplace(hashes)
        } else {
            var stack <- [for (i in range(set.keep[o])); stacks[b][i]]
            var hashes <- [for (i in range(set.keep[o])); prefix_hashes[b][i]]
            apply_overlay(stack, hashes, set, o)
            next_stacks |> emplace(stack)
            next_hashes |> emplace(hashes)
        }
    }
    delete stacks
    delete prefix_hashes
    stacks <- next_stacks
    prefix_hashes <- next_hashes
}

//! the action column of byte `b`, or -1: a grammar over declared
//! terminals has none
def private byte_column(g : Grammar; b : uint8) : int =>
    empty(g.byte_class) ? -1 : g.byte_class[int(b)]

//! the action column of a declared terminal, or a negative number for
//! any other id
def private term_column(g : Grammar; term : int) : int => term < length(g.term_names) ? term : -1

def private step_column(g : Grammar; var st : LrStack; cls : int) : bool {
    return false if (cls < 0 || !empty(g.err) || empty(st.stacks))
    let at = frontier_reset(st.scratch, st.stacks)
    let n = frontier_step(g, st.stacks, st.prefix_hashes, st.scratch, at, cls)
    return false if (n <= 0)
    commit(st.stacks, st.prefix_hashes, st.scratch.live, range(at.y, at.y + n))
    return true
}

def lr_step(g : Grammar; var st : LrStack; b : uint8) : bool {
    //! Feed one byte: true and the state advanced, or false and the state
    //! unchanged (the byte is refused).
    return step_column(g, st, byte_column(g, b))
}

def lr_step_term(g : Grammar; var st : LrStack; term : int) : bool {
    //! Feed one declared terminal: true and the state advanced, or false
    //! and the state unchanged (the terminal is refused, or `term` names
    //! none).
    return step_column(g, st, term_column(g, term))
}

[arch(at="../ARCHITECTURE.md#state-kernels")]
def lr_top_states(st : LrStack) : array<int> {
    //! The top state of each live stack, in stack order, a state once per
    //! stack it tops. After a byte or a terminal is refused these are the
    //! states it was refused in; `lr_state_items` says what each was
    //! reading.
    return <- [for (stack in st.stacks); stack[length(stack) - 1]]
}

def lr_probe_start(st : LrStack; var fr : LrFrontier) : range {
    //! Starts a probe of `st` in `fr`: the range it returns stands for
    //! the state as it is. A probe reads `st` and never writes it; it
    //! stays valid until `st` moves.
    return frontier_reset(fr, st.stacks)
}

def private probe_column(g : Grammar; st : LrStack; var fr : LrFrontier; at : range;
                         cls : int) : range {
    let first = length(fr.live.base)
    return range(first, first) if (cls < 0 || !empty(g.err) || at.x == at.y)
    let n = frontier_step(g, st.stacks, st.prefix_hashes, fr, at, cls)
    if (n <= 0) {
        frontier_truncate(fr, first)
        return range(first, first)
    }
    return range(first, first + n)
}

def lr_probe_step(g : Grammar; st : LrStack; var fr : LrFrontier; at : range; b : uint8) : range {
    //! The probe `at` one byte further: the range that stands for the
    //! state after `b`, empty when `b` is refused. Ranges are handed out
    //! in order, so the ones that came before `at` stay valid.
    return probe_column(g, st, fr, at, byte_column(g, b))
}

def lr_probe_step_term(g : Grammar; st : LrStack; var fr : LrFrontier; at : range;
                       term : int) : range {
    //! `lr_probe_step` for one declared terminal.
    return probe_column(g, st, fr, at, term_column(g, term))
}

//! Whether the input may end at the probe `at`.
def lr_probe_at_end(g : Grammar; st : LrStack; var fr : LrFrontier; at : range) : bool {
    return false if (!empty(g.err) || at.x == at.y)
    let first = length(fr.live.base)
    let n = frontier_step(g, st.stacks, st.prefix_hashes, fr, at, g.nclasses)
    frontier_truncate(fr, first)
    return n > 0
}

def lr_probe_rewind(var fr : LrFrontier; at : range) {
    //! Forgets every range handed out after `at`: the walk goes back to
    //! `at` and may step it again.
    frontier_truncate(fr, at.y)
}

def lr_at_end(g : Grammar; st : LrStack) : bool {
    //! Whether the prefix fed so far is a complete sentence (the end of
    //! input is acceptable here).
    var inscope fr : LrFrontier
    return lr_probe_at_end(g, st, fr, lr_probe_start(st, fr))
}

//! Whether `b` may come next, the state untouched.
def lr_accepts(g : Grammar; st : LrStack; b : uint8) : bool {
    var inscope fr : LrFrontier
    let after = lr_probe_step(g, st, fr, lr_probe_start(st, fr), b)
    return after.x != after.y
}

//! the range after every byte of `s` from the range `start`, empty
//! when a byte is refused
def private frontier_walk(g : Grammar; stacks : array<array<int>>;
                          prefix_hashes : array<array<uint64>>; var fr : LrFrontier;
                          start : range; s : string) : range {
    var at = start
    peek_data(s) $(d : array<uint8> const#) {
        for (b in d) {
            let first = length(fr.live.base)
            let cls = byte_column(g, b)
            let n = cls < 0 ? 0 : frontier_step(g, stacks, prefix_hashes, fr, at, cls)
            at = range(first, first + max(n, 0))
            break if (n <= 0)
        }
    }
    return at
}

def lr_accepts_bytes(g : Grammar; st : LrStack; var fr : LrFrontier; s : string) : bool {
    //! Whether every byte of `s` may come next in turn, the state
    //! untouched: the whole-token probe a sampler asks per candidate.
    //! `fr` is the caller's, so a thousand probes allocate nothing.
    return false if (!empty(g.err))
    let after = frontier_walk(g, st.stacks, st.prefix_hashes, fr, lr_probe_start(st, fr), s)
    return after.x != after.y
}

//! The set of bytes that may come next; no byte on a grammar over
//! declared terminals.
def lr_next_bytes(g : Grammar; st : LrStack) : ByteSet {
    var out : ByteSet
    return out if (!empty(g.err) || empty(g.byte_class))
    var inscope fr : LrFrontier
    let at = lr_probe_start(st, fr)
    var by_class : array<int>
    by_class |> resize(g.nclasses)
    for (b in range(256)) {
        let cls = g.byte_class[b]
        if (by_class[cls] == 0) {
            let first = length(fr.live.base)
            let n = frontier_step(g, st.stacks, st.prefix_hashes, fr, at, cls)
            frontier_truncate(fr, first)
            by_class[cls] = n > 0 ? 1 : -1
        }
        out[b] = by_class[cls] > 0
    }
    return out
}

//! the most bytes `lr_step_bytes` decides as one probe
let private LR_PROBE_BYTES = 64

//! feeds `s` byte by byte; false at the first refused byte, the bytes
//! before it stay fed
def private feed_each(g : Grammar; var st : LrStack; s : string) : bool {
    var ok = true
    peek_data(s) $(d : array<uint8> const#) {
        for (b in d) {
            if (!lr_step(g, st, b)) {
                ok = false
                break
            }
        }
    }
    return ok
}

//! feeds a long `s` on the state itself, under a copy to go back to
//! when a byte is refused
def private step_bytes_in_place(g : Grammar; var st : LrStack; s : string) : bool {
    var saved_stacks := st.stacks
    var saved_hashes := st.prefix_hashes
    if (feed_each(g, st, s)) {
        delete saved_stacks
        delete saved_hashes
        return true
    }
    delete st.stacks
    delete st.prefix_hashes
    st.stacks <- saved_stacks
    st.prefix_hashes <- saved_hashes
    return false
}

def lr_step_bytes(g : Grammar; var st : LrStack; s : string) : bool {
    //! Feed every byte of `s`: true when all were accepted (the state
    //! advanced past them), false and the state unchanged otherwise.
    return false if (!empty(g.err) || empty(st.stacks))
    return true if (empty(s))
    return step_bytes_in_place(g, st, s) if (length(s) > LR_PROBE_BYTES)
    let start = frontier_reset(st.scratch, st.stacks)
    let after = frontier_walk(g, st.stacks, st.prefix_hashes, st.scratch, start, s)
    return false if (after.x == after.y)
    commit(st.stacks, st.prefix_hashes, st.scratch.live, after)
    return true
}

//! Whether the whole string `s` is a sentence of the grammar.
def lr_matches(g : Grammar; s : string) : bool {
    var inscope st <- lr_start(g)
    return feed_each(g, st, s) && lr_at_end(g, st)
}
