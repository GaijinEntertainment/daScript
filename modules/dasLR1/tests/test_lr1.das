options gen2
options indenting = 4
options no_unused_block_arguments = false
options no_unused_function_arguments = false

require dastest/testing_boost public
require lr1/lr1
require lr1/gbnf
require lr1/trie
require strings
require daslib/strings_boost
require math

// The LALR(1) engine on grammars assembled by hand: acceptance, the
// viable-prefix refusal, the next-byte set, probing whole strings,
// epsilon and left-recursive rules, the verdicts on a conflicting and
// an ill-formed grammar, grammars over declared terminals, and the
// items of the states.

def private digits() : ByteSet {
    var bs : ByteSet
    for (c in range('0', '9' + 1)) {
        bs[c] = true
    }
    return bs
}

def private seq(var out : array<GrammarSym>; items : array<GrammarSym>) {
    out |> push_from(items)
}

// expr ::= expr "+" term | term ; term ::= digit+ (left recursive, with an epsilon-free plus)
def private arith() : Grammar {
    var gb : GrammarBuilder
    let expr = rule_id(gb, "expr")
    let term = rule_id(gb, "term")
    var p1 : array<GrammarSym>
    seq(p1, [sym_rule(expr), sym_byte('+'), sym_rule(term)])
    add_production(gb, expr, p1)
    var p2 : array<GrammarSym>
    seq(p2, [sym_rule(term)])
    add_production(gb, expr, p2)
    var p3 : array<GrammarSym>
    seq(p3, [sym_bytes(digits())])
    add_production(gb, term, p3)
    var p4 : array<GrammarSym>
    seq(p4, [sym_rule(term), sym_bytes(digits())])
    add_production(gb, term, p4)
    return <- build_grammar(gb, expr)
}

[test(description = "A left-recursive sum grammar accepts its sentences and refuses the rest, refuses a second operator at once by the viable prefix, reports the next-byte set, and leaves the state unmoved after a refused probe.")]
def test_lr1_arith(t : T?) {
    t |> run("a left-recursive sum of numbers: sentences, refusals, the viable prefix") @(t : T?) {
        var g <- arith()
        t |> equal(g.err, "", "the grammar builds")
        t |> success(lr_matches(g, "42"), "one number")
        t |> success(lr_matches(g, "1+2+3+4+5"), "a sum")
        t |> success(lr_matches(g, "123+456"), "wider numbers")
        t |> success(!lr_matches(g, ""), "nothing is not a sentence")
        t |> success(!lr_matches(g, "+"), "a bare operator")
        t |> success(!lr_matches(g, "1+"), "a trailing operator is not complete")
        t |> success(!lr_matches(g, "12a45"), "a letter inside")
        var st <- lr_start(g)
        t |> success(lr_step_bytes(g, st, "12+"), "a valid prefix advances")
        t |> success(!lr_at_end(g, st), "... and is not complete after the operator")
        t |> success(!lr_step(g, st, uint8('+')), "the second operator is refused at once (viable prefix)")
        t |> success(lr_step(g, st, uint8('7')), "a digit continues")
        t |> success(lr_at_end(g, st), "... and completes the sentence")
        let nb = lr_next_bytes(g, st)
        t |> success(nb['+'] && nb['0'] && nb['9'] && !nb['a'] && !nb[' '], "after a number: an operator or another digit")
        t |> success(!lr_step_bytes(g, st, "+x"), "a refused probe leaves the stack where it was")
        t |> success(lr_at_end(g, st), "... still complete")
    }
}

[test(description = "A nested-list grammar with an epsilon production accepts the empty list and deep nesting, refuses a trailing comma or an unclosed list, and offers only a comma or the close after an item.")]
def test_lr1_epsilon_and_nesting(t : T?) {
    t |> run("optional pieces and nesting: list ::= '[' items? ']' ; items ::= item | items ',' item ; item ::= 'a' | list") @(t : T?) {
        var gb : GrammarBuilder
        let list = rule_id(gb, "list")
        let opt = rule_id(gb, "opt")
        let items = rule_id(gb, "items")
        let item = rule_id(gb, "item")
        var p : array<GrammarSym>
        seq(p, [sym_byte('['), sym_rule(opt), sym_byte(']')])
        add_production(gb, list, p)
        var e : array<GrammarSym>
        add_production(gb, opt, e)
        var o : array<GrammarSym>
        seq(o, [sym_rule(items)])
        add_production(gb, opt, o)
        var i1 : array<GrammarSym>
        seq(i1, [sym_rule(item)])
        add_production(gb, items, i1)
        var i2 : array<GrammarSym>
        seq(i2, [sym_rule(items), sym_byte(','), sym_rule(item)])
        add_production(gb, items, i2)
        var a : array<GrammarSym>
        seq(a, [sym_byte('a')])
        add_production(gb, item, a)
        var nested : array<GrammarSym>
        seq(nested, [sym_rule(list)])
        add_production(gb, item, nested)
        var g <- build_grammar(gb, list)
        t |> equal(g.err, "", "the grammar builds")
        t |> success(lr_matches(g, "[]"), "the empty list (an epsilon production)")
        t |> success(lr_matches(g, "[a]"), "one item")
        t |> success(lr_matches(g, "[a,a,[a,[]],a]"), "nesting")
        t |> success(!lr_matches(g, "[a,]"), "a trailing comma")
        t |> success(!lr_matches(g, "[[a]"), "an unclosed list")
        var st <- lr_start(g)
        t |> success(lr_step_bytes(g, st, "[a,[a"), "deep inside")
        let nb = lr_next_bytes(g, st)
        t |> success(nb[','] && nb[']'] && !nb['['] && !nb['a'], "after an item: a comma or the close")
    }
}

[test(description = "A reduce/reduce-ambiguous grammar builds with its conflict counted and named and still accepts exactly its language, a reachable unproductive rule fails the build by name, an unreachable one is ignored, and lr_accepts answers without moving the state.")]
def test_lr1_verdicts(t : T?) {
    t |> run("an ambiguous grammar reports its conflict and still accepts its language; an ill-formed one accepts nothing") @(t : T?) {
        // s ::= a | b ; a ::= 'x' ; b ::= 'x'  - a reduce/reduce conflict
        var gb : GrammarBuilder
        let s = rule_id(gb, "s")
        let a = rule_id(gb, "a")
        let b = rule_id(gb, "b")
        var p1 : array<GrammarSym>
        seq(p1, [sym_rule(a)])
        add_production(gb, s, p1)
        var p2 : array<GrammarSym>
        seq(p2, [sym_rule(b)])
        add_production(gb, s, p2)
        var x1 : array<GrammarSym>
        seq(x1, [sym_byte('x')])
        add_production(gb, a, x1)
        var x2 : array<GrammarSym>
        seq(x2, [sym_byte('x')])
        add_production(gb, b, x2)
        var g <- build_grammar(gb, s)
        t |> equal(g.err, "", "an ambiguous grammar still builds")
        t |> success(g.conflicts > 0 && find(g.first_conflict, "reduce/reduce") >= 0, "the conflict is counted and named: {g.first_conflict}")
        t |> success(lr_matches(g, "x") && !lr_matches(g, "xx"), "... and the acceptor forks through it: exactly the language")

        // loop ::= loop 'x' - derives no terminal string
        var gb2 : GrammarBuilder
        let loop = rule_id(gb2, "loop")
        var l : array<GrammarSym>
        seq(l, [sym_rule(loop), sym_byte('x')])
        add_production(gb2, loop, l)
        let g2 <- build_grammar(gb2, loop)
        t |> success(find(g2.err, "derives no terminal string") >= 0, "the unproductive rule is named: {g2.err}")

        // root ::= 'x' ; orphan ::= orphan 'y' - an unproductive rule the root never reaches is dead text, no defect
        var gb3 : GrammarBuilder
        let root = rule_id(gb3, "root")
        let orphan = rule_id(gb3, "orphan")
        var rx : array<GrammarSym>
        seq(rx, [sym_byte('x')])
        add_production(gb3, root, rx)
        var oy : array<GrammarSym>
        seq(oy, [sym_rule(orphan), sym_byte('y')])
        add_production(gb3, orphan, oy)
        let g3 <- build_grammar(gb3, root)
        t |> equal(g3.err, "", "an unreachable rule, productive or not, is ignored")
        t |> success(lr_matches(g3, "x") && !lr_matches(g3, "y"), "... and the language is the root's")
        // lr_accepts answers without moving the state
        var st <- lr_start(g3)
        t |> success(lr_accepts(g3, st, uint8('x')) && !lr_accepts(g3, st, uint8('y')), "lr_accepts: the next byte's verdict")
        t |> success(!lr_at_end(g3, st), "... with the state where it was")
        t |> success(lr_step(g3, st, uint8('x')) && lr_at_end(g3, st) && !lr_accepts(g3, st, uint8('x')), "after the sentence: at end, nothing more admitted")
    }
}

[test(description = "When the next byte would push the stack set past LR_MAX_STACKS the acceptor refuses it and keeps the set where it was, never dropping a live stack, while a sentence inside the cap completes.")]
def test_lr1_stack_cap(t : T?) {
    t |> run("a grammar whose alternatives multiply past LR_MAX_STACKS has its byte refused, never a stack dropped") @(t : T?) {
        // s ::= a s | b s | '!' ; a ::= 'x' ; b ::= 'x'  - right recursion keeps every reading of every x on the
        // stack, so k x's are 2^k live stacks: the set passes the cap on the ninth
        var gb : GrammarBuilder
        let s = rule_id(gb, "s")
        let a = rule_id(gb, "a")
        let b = rule_id(gb, "b")
        var via_a : array<GrammarSym>
        seq(via_a, [sym_rule(a), sym_rule(s)])
        add_production(gb, s, via_a)
        var via_b : array<GrammarSym>
        seq(via_b, [sym_rule(b), sym_rule(s)])
        add_production(gb, s, via_b)
        var bang : array<GrammarSym>
        seq(bang, [sym_byte('!')])
        add_production(gb, s, bang)
        var xa : array<GrammarSym>
        seq(xa, [sym_byte('x')])
        add_production(gb, a, xa)
        var xb : array<GrammarSym>
        seq(xb, [sym_byte('x')])
        add_production(gb, b, xb)
        let g <- build_grammar(gb, s)
        t |> equal(g.err, "", "the grammar builds")
        t |> success(g.conflicts > 0, "... with conflicts")
        var st <- lr_start(g)
        var fed = 0
        while (fed < 64 && lr_step(g, st, uint8('x'))) {
            fed++
        }
        t |> success(fed > 0 && fed < 64, "the acceptor fed {fed} bytes before the set would pass the cap")
        t |> success(length(st.stacks) <= LR_MAX_STACKS, "the set never holds more than the cap ({length(st.stacks)})")
        t |> equal(length(st.stacks), LR_MAX_STACKS, "a set exactly at the cap is kept")
        t |> success(!lr_step(g, st, uint8('x')), "the refused byte stays refused")
        t |> success(!lr_at_end(g, st), "... and the set stands where it was, mid-sentence")
        var short <- lr_start(g)
        t |> success(lr_step_bytes(g, short, "xxxxx!") && lr_at_end(g, short), "a sentence inside the cap completes")
    }
}

[test(description = "Overlapping byte sets partition into three byte classes, and a set spanning two classes still matches through either of them.")]
def test_lr1_byte_classes(t : T?) {
    t |> run("overlapping byte sets partition into classes; a set spanning classes becomes alternatives") @(t : T?) {
        // root ::= hexdigit digit  - [0-9a-f] then [0-9]: the digits are one class, a-f another
        var gb : GrammarBuilder
        let root = rule_id(gb, "root")
        var hex : ByteSet = digits()
        for (c in range('a', 'f' + 1)) {
            hex[c] = true
        }
        var p : array<GrammarSym>
        seq(p, [sym_bytes(hex), sym_bytes(digits())])
        add_production(gb, root, p)
        var g <- build_grammar(gb, root)
        t |> equal(g.err, "", "the grammar builds")
        t |> equal(g.nclasses, 3, "digits, a-f, everything else")
        t |> success(lr_matches(g, "a7") && lr_matches(g, "37"), "both halves of the hex set lead to a digit")
        t |> success(!lr_matches(g, "7a") && !lr_matches(g, "g7"), "a letter second, or outside the set, is refused")
    }
}

[test(description = "a 4096-byte literal followed by a rule builds a shift into that rule: the item past the 4096th byte keys apart from the next production's first item")]
def test_lr1_long_production(t : T?) {
    var gb : GrammarBuilder
    let s = rule_id(gb, "s")
    let b = rule_id(gb, "b")
    var rhs <- [for (_ in range(4096)); sym_byte('a')]
    rhs |> push(sym_rule(b))
    add_production(gb, s, rhs)
    add_production(gb, b, [sym_byte('b')])
    let g <- build_grammar(gb, s)
    t |> equal(g.err, "")
    t |> equal(g.conflicts, 0)
    let width = g.nclasses + 1
    let col = g.byte_class['b']
    let shifts_b <- [for (si in range(g.nstates)); si;
                     where g.action[si * width + col] > 0 && g.action[si * width + col] != ACCEPT]
    t |> equal(length(shifts_b), 1, "the state after 4096 a's shifts b")
    let nrules = length(g.rule_names)
    let gotos_b <- [for (si in range(g.nstates)); si; where g.goto_nt[si * nrules + b] >= 0]
    t |> equal(gotos_b, shifts_b, "... and goes to b's state from the same state")
}

// e ::= e OP t | t, or e ::= e OP e | t when ambiguous, over `n`
// operator bytes from 'A' ; t ::= 'x' | '(' e ')'
def private operators(n : int; ambiguous : bool) : GrammarBuilder {
    var gb : GrammarBuilder
    let e = rule_id(gb, "e")
    let term = rule_id(gb, "t")
    for (i in range(n)) {
        add_production(gb, e, [sym_rule(e), sym_byte('A' + i), sym_rule(ambiguous ? e : term)])
    }
    add_production(gb, e, [sym_rule(term)])
    add_production(gb, term, [sym_byte('x')])
    add_production(gb, term, [sym_byte('('), sym_rule(e), sym_byte(')')])
    return <- gb
}

[test(description = "A grammar whose items carry dozens of lookaheads builds in a small heap: 32 left-associative operators allocate under 16384 bytes per table cell, or under 1024 when the JIT compiles build_grammar; a closure per item and lookahead takes over twice that")]
def test_lr1_build_heap_per_cell(t : T?) {
    var gb <- operators(32, false)
    let h0 = heap_allocation_stats().x
    var g <- build_grammar(gb, 0)
    let allocated = int64(heap_allocation_stats().x - h0)
    t |> equal(g.err, "")
    t |> equal(g.conflicts, 0)
    t |> success(lr_matches(g, "x") && lr_matches(g, "(xAx)Fx") && !lr_matches(g, "xA"),
                 "the grammar reads sums")
    let cells = int64(length(g.action) + length(g.goto_nt))
    let per_cell = is_jit_function(@@build_grammar) ? 1024l : 16384l
    t |> success(
        allocated < cells * per_cell,
        "the build allocated {allocated} bytes for {cells} table cells, {per_cell} allowed per cell"
    )
}

[test(description = "A build frees what its closures allocate: 32 ambiguous operators, whose conflicting states take a closure per lookahead, leave under 1024 bytes of heap per table cell once the build returns")]
def test_lr1_build_frees_its_closures(t : T?) {
    var gb <- operators(32, true)
    let h0 = heap_allocation_stats()
    var g <- build_grammar(gb, 0)
    let h1 = heap_allocation_stats()
    let left = int64(h1.x - h0.x) - int64(h1.y - h0.y)
    t |> equal(g.err, "")
    t |> success(g.conflicts > 0, "the operators conflict")
    t |> success(lr_matches(g, "xAxBx") && !lr_matches(g, "xAB"),
                 "... and the grammar still reads sums")
    let cells = int64(length(g.action) + length(g.goto_nt))
    t |> success(left < cells * 1024l,
                 "the build left {left} bytes on the heap for {cells} table cells")
}

def private cell_actions(g : Grammar; cell : int) : array<int> {
    var acts <- [g.action[cell]]
    g.alt |> get(cell) $(extra) {
        acts |> push_from(extra)
    }
    return <- acts
}

[test(description = "In a state whose cells each take two reduce actions, the build keeps the action order of one closure per lookahead: which reduce stays in `action`, which goes to `alt`, and which conflict is named first")]
def test_lr1_conflict_order(t : T?) {
    // s ::= a 'l' | a 'm' ; a ::= 'x' b ; b ::= e | d 'l' | f 'm' ;
    // e, d, f ::= empty - after 'x' the item b ::= . e carries both
    // lookaheads, d and f one each
    var gb : GrammarBuilder
    let s = rule_id(gb, "s")
    let a = rule_id(gb, "a")
    let b = rule_id(gb, "b")
    let e = rule_id(gb, "e")
    let d = rule_id(gb, "d")
    let f = rule_id(gb, "f")
    add_production(gb, s, [sym_rule(a), sym_byte('l')])
    add_production(gb, s, [sym_rule(a), sym_byte('m')])
    add_production(gb, a, [sym_byte('x'), sym_rule(b)])
    add_production(gb, b, [sym_rule(e)])
    add_production(gb, b, [sym_rule(d), sym_byte('l')])
    add_production(gb, b, [sym_rule(f), sym_byte('m')])
    for (r in [e, d, f]) {
        var empty : array<GrammarSym>
        add_production(gb, r, empty)
    }
    let g <- build_grammar(gb, s)
    t |> equal(g.err, "")
    t |> equal(g.conflicts, 2)
    // production 0 is the start, so e, d and f are productions 7, 8 and
    // 9, reduced as -8, -9 and -10
    let width = g.nclasses + 1
    let after_x = g.action[g.byte_class['x']] - 1
    t |> equal(cell_actions(g, after_x * width + g.byte_class['l']), [-9, -8],
               "on l: reduce d, then e")
    t |> equal(cell_actions(g, after_x * width + g.byte_class['m']), [-8, -10],
               "on m: reduce e, then f")
    t |> equal(g.first_conflict, "reduce/reduce conflict in state 3 on class 2: f ::=")
}

// s ::= a b 'b'*tail ; a ::= i j for each i of `firsts` bytes and j
// of `seconds` ; b ::= i ; bytes from 'a'
def private long_tail(firsts, seconds, tail : int) : GrammarBuilder {
    var gb : GrammarBuilder
    let s = rule_id(gb, "s")
    let a = rule_id(gb, "a")
    let b = rule_id(gb, "b")
    var rhs <- [sym_rule(a), sym_rule(b)]
    rhs |> push_from([for (_ in range(tail)); sym_byte('b')])
    add_production(gb, s, rhs)
    for (i in range(firsts)) {
        for (j in range(seconds)) {
            add_production(gb, a, [sym_byte('a' + i), sym_byte('a' + j)])
        }
        add_production(gb, b, [sym_byte('a' + i)])
    }
    return <- gb
}

[test(description = "An item with its dot at the end or before a terminal is its own closure: after a large start closure, each state of a long terminal tail holds its one shift, and each completed item reduces on its own lookaheads and no other")]
def test_lr1_closure_of_one_item(t : T?) {
    var gb <- long_tail(4, 3, 5)
    let g <- build_grammar(gb, 0)
    t |> equal(g.err, "")
    t |> equal(g.conflicts, 0)
    t |> equal(g.nstates, 29)
    let width = g.nclasses + 1
    let eof = g.nclasses
    var shifts = 0
    var accepts : array<int>
    var reduces : array<array<int>>   // per rule: the classes its productions reduce on
    reduces |> resize(length(g.rule_names))
    for (act, cell in g.action, count()) {
        if (act == ACCEPT) {
            accepts |> push(cell % width)
        } elif (act > 0) {
            shifts++
        } elif (act < 0) {
            reduces[g.prods[-1 - act].lhs] |> push(cell % width)
        }
    }
    let on_b = g.byte_class['b']
    t |> equal(shifts, 4 + 4 * 3 + 4 + 5, "the start, a's second byte, b's byte and the tail")
    t |> equal(accepts, [eof], "the whole input is accepted at its end")
    t |> equal(reduces[0], [eof], "s reduces at the end of input")
    t |> equal(length(reduces[1]), 4 * 3 * 4,
               "each production of a reduces on the four bytes that start b")
    t |> success(!(reduces[1] |> has_value(eof)), "... and not at the end of input")
    t |> equal(reduces[2], [on_b, on_b, on_b, on_b],
               "each production of b reduces on the tail's first byte")
}

[test(description = "A closure that expands gets every item of its own after a much larger one and after one like itself: in each state of a tail that repeats an optional rule, the rule's byte shifts and its empty production reduces on the byte that follows, and nowhere else")]
def test_lr1_closures_after_a_large_one(t : T?) {
    // root ::= s (c 'z')*6 ; c ::= 'y' | ; the start closure is over 50
    // pairs, a tail closure three
    var gb <- long_tail(4, 3, 0)
    let root = rule_id(gb, "root")
    let c = rule_id(gb, "c")
    var rhs <- [sym_rule(0)]
    for (_ in range(6)) {
        rhs |> push_from([sym_rule(c), sym_byte('z')])
    }
    add_production(gb, root, rhs)
    add_production(gb, c, [sym_byte('y')])
    var empty_rhs : array<GrammarSym>
    add_production(gb, c, empty_rhs)
    let g <- build_grammar(gb, root)
    t |> equal(g.err, "")
    t |> equal(g.conflicts, 0)
    // production 0 is the start, so the empty one, added last, is
    // production length(gb.prods)
    let reduce_empty = -length(gb.prods) - 1
    let width = g.nclasses + 1
    let nrules = length(g.rule_names)
    let on_y = g.byte_class['y']
    let on_z = g.byte_class['z']
    var tail_states = 0
    for (si in range(g.nstates)) {
        let before_c = g.goto_nt[si * nrules + c] >= 0
        t |> equal(g.action[si * width + on_z] == reduce_empty, before_c,
                   "state {si}: c may be empty before z")
        if (before_c) {
            tail_states++
            var inscope acts <- [for (cell in range(si * width, (si + 1) * width));
                                 cell - si * width; where g.action[cell] != 0]
            t |> equal(length(acts), 2, "state {si}: y and z and nothing else")
            t |> success(g.action[si * width + on_y] > 0, "state {si}: y shifts")
        }
    }
    t |> equal(tail_states, 6)
    t |> success(lr_matches(g, "acbzyzzyzzz") && !lr_matches(g, "acbzyzzyzz")
                 && !lr_matches(g, "acbzyyzzzz"))
}

// list ::= list item | item ; item ::= u | v ; u ::= 'x' ; v ::= 'x'
// ; root ::= list '!' every x is read two ways and both readings
// reduce to the same item, so two stacks open and merge per byte
def private merging() : Grammar {
    var gb : GrammarBuilder
    let root = rule_id(gb, "root")
    let list = rule_id(gb, "list")
    let item = rule_id(gb, "item")
    let u = rule_id(gb, "u")
    let v = rule_id(gb, "v")
    add_production(gb, root, [sym_rule(list), sym_byte('!')])
    add_production(gb, list, [sym_rule(list), sym_rule(item)])
    add_production(gb, list, [sym_rule(item)])
    add_production(gb, item, [sym_rule(u)])
    add_production(gb, item, [sym_rule(v)])
    add_production(gb, u, [sym_byte('x')])
    add_production(gb, v, [sym_byte('x')])
    return <- build_grammar(gb, root)
}

// r ::= 'a' r | 'a'  - the stack grows one frame per byte and unwinds
// at the end of input
def private right_recursive() : Grammar {
    var gb : GrammarBuilder
    let r = rule_id(gb, "r")
    add_production(gb, r, [sym_byte('a'), sym_rule(r)])
    add_production(gb, r, [sym_byte('a')])
    return <- build_grammar(gb, r)
}

def private canon(st : LrStack) : string {
    var rows <- [for (s in st.stacks); join(s, ",")]
    sort(rows)
    return join(rows, " | ")
}

//! the state after `text` fed in one call; "refused" when the call
//! refuses
def private fed_whole(g : Grammar; text : string) : string {
    var st <- lr_start(g)
    return lr_step_bytes(g, st, text) ? "{canon(st)} end={lr_at_end(g, st)}" : "refused"
}

//! the state after `text`, fed `chunk` bytes at a time; "refused"
//! when a call refuses
def private fed_in_chunks(g : Grammar; text : string; chunk : int) : string {
    var st <- lr_start(g)
    var at = 0
    while (at < length(text)) {
        let n = min(chunk, length(text) - at)
        let part = slice(text, at, at + n)   // nolint:PERF031 - a test's short string
        return "refused" if (!lr_step_bytes(g, st, part))
        at += n
    }
    return "{canon(st)} end={lr_at_end(g, st)}"
}

[test(description = "A probe walks bytes ahead of the state without moving it: a step answers for one more byte, a refused byte leaves the earlier ranges usable, a rewind takes the walk back to a range, the end-of-input question is answered at any range, and lr_accepts_bytes answers for a whole string")]
def test_lr1_probe(t : T?) {
    var g <- arith()
    var st <- lr_start(g)
    t |> success(lr_step_bytes(g, st, "12+"))
    let before = canon(st)
    var fr : LrFrontier
    let here = lr_probe_start(st, fr)
    t |> success(!lr_probe_at_end(g, st, fr, here), "the operator is not an end")
    let digit = lr_probe_step(g, st, fr, here, uint8('7'))
    t |> success(digit.x != digit.y, "a digit may come next")
    t |> success(lr_probe_at_end(g, st, fr, digit), "... and completes the sentence")
    let twice = lr_probe_step(g, st, fr, here, uint8('+'))
    t |> success(twice.x == twice.y, "a second operator is refused")
    let plus = lr_probe_step(g, st, fr, digit, uint8('+'))
    t |> success(plus.x != plus.y, "the range before the refusal still steps")
    t |> success(!lr_probe_at_end(g, st, fr, plus))
    lr_probe_rewind(fr, here)
    let nine = lr_probe_step(g, st, fr, here, uint8('9'))
    t |> success(nine.x != nine.y && lr_probe_at_end(g, st, fr, nine),
        "after a rewind the walk takes another byte")
    t |> success(lr_accepts_bytes(g, st, fr, "7+8"), "a whole string that may follow")
    t |> success(!lr_accepts_bytes(g, st, fr, "7++"), "one that may not")
    t |> success(!lr_accepts_bytes(g, st, fr, "+"))
    t |> success(lr_accepts_bytes(g, st, fr, ""), "nothing may always follow")
    t |> equal(canon(st), before, "no probe moved the state")
    t |> success(lr_step(g, st, uint8('7')) && lr_at_end(g, st))
}

[test(description = "A string fed in one call, byte by byte, or in chunks leaves the same stack set and the same end-of-input answer, on a deterministic grammar, on one whose readings merge and on one whose readings multiply, for strings shorter and longer than one probe; a refused string of either length leaves the state where it was")]
def test_lr1_feeding_paths_agree(t : T?) {
    var sum <- arith()
    var merge <- merging()
    t |> success(merge.conflicts > 0, "the merging grammar has a conflict")
    let long_sum = repeat("12+", 40) + "7"
    let long_list = repeat("x", 150)
    for (text in ["1", "12+34", "12+", "1+2+3+4+5+6+7+8", long_sum, long_sum + "+", "1++2",
        long_sum + "+x"]) {
        let whole = fed_whole(sum, text)
        for (chunk in [1, 5, 64, 65]) {
            t |> equal(fed_in_chunks(sum, text, chunk), whole,
                "sum, {length(text)} bytes by {chunk}")
        }
    }
    for (text in ["x", "xx!", "xxxxx", long_list, long_list + "!", long_list + "!x", "!"]) {
        let whole = fed_whole(merge, text)
        for (chunk in [1, 5, 64, 65]) {
            t |> equal(fed_in_chunks(merge, text, chunk), whole,
                "merging, {length(text)} bytes by {chunk}")
        }
    }
    t |> equal(fed_whole(merge, long_list + "!"), fed_whole(merge, "x!"),
        "every reading of the list merged")
    t |> success(lr_matches(merge, long_list + "!") && !lr_matches(merge, long_list))
    for (text in ["12+34+", long_sum + "+"]) {
        var st <- lr_start(sum)
        t |> success(lr_step_bytes(sum, st, text))
        let before = canon(st)
        t |> success(!lr_step_bytes(sum, st, "5+6+x"), "a short string with a refused byte")
        t |> equal(canon(st), before)
        t |> success(!lr_step_bytes(sum, st, long_sum + "+x"), "a long one")
        t |> equal(canon(st), before)
        t |> success(!lr_step_bytes(sum, st, long_sum + "x"), "a long one refused after a digit")
        t |> equal(canon(st), before, "the state is the one before the string")
        t |> success(!lr_accepts(sum, st, uint8('+')), "... which would admit an operator")
        t |> success(lr_step_bytes(sum, st, "5") && lr_at_end(sum, st),
            "... and the state still accepts")
    }
}

[test(description = "A grammar whose stack grows one frame per byte is fed in memory linear in the input: twice the bytes allocate about twice the heap, and no string; on a stack 4096 frames deep neither a question nor a short string allocates what a copy of the stack would")]
def test_lr1_deep_stack_is_linear(t : T?) {
    var g <- right_recursive()
    t |> equal(g.err, "")
    t |> equal(g.conflicts, 0)
    var heap : array<int64>
    heap |> reserve(2)
    for (n in [2048, 4096]) {
        let text = repeat("a", n)
        let h0 = heap_allocation_stats().x
        let s0 = string_heap_allocation_stats().x
        let ok = lr_matches(g, text)
        let strings = int64(string_heap_allocation_stats().x - s0)
        heap |> push(int64(heap_allocation_stats().x - h0))
        t |> success(ok, "{n} bytes are a sentence")
        t |> equal(strings, 0l, "no string is built for {n} bytes")
    }
    t |> success(heap[1] < heap[0] * 3l, "4096 bytes allocate {heap[1]}, 2048 bytes {heap[0]}")
    var st <- lr_start(g)
    t |> success(lr_step_bytes(g, st, repeat("a", 4096)), "a stack 4096 frames deep")
    var fr : LrFrontier
    let warm = lr_accepts_bytes(g, st, fr, "aaa")
    let q0 = heap_allocation_stats().x
    let asked = (lr_accepts(g, st, uint8('a')) && lr_at_end(g, st) && lr_accepts_bytes(g, st, fr,
        "aaaaaaaa")
        && lr_next_bytes(g, st)['a'] && warm)
    let questions = int64(heap_allocation_stats().x - q0)
    let s0 = heap_allocation_stats().x
    let stepped = lr_step_bytes(g, st, "aaaaaaaa") && lr_step(g, st, uint8('a'))
    let steps = int64(heap_allocation_stats().x - s0)
    t |> success(asked && stepped)
    t |> success(questions < 16384l,
        "the questions on a deep stack allocate {questions} bytes, less than a copy of it")
    t |> success(steps < 16384l, "a short string and a byte on a deep stack allocate {steps} bytes")
    var grown <- lr_start(g)
    var room = capacity(grown.stacks[0])
    var resized = 0
    for (_ in range(4096)) {
        lr_step(g, grown, uint8('a'))
        if (capacity(grown.stacks[0]) != room) {
            room = capacity(grown.stacks[0])
            resized++
        }
    }
    t |> success(resized < 64,
        "4096 bytes sized the stack's buffer anew {resized} times: a byte must not move the stack")
}

[test(description = "A rule that derives the empty string through itself on the right is refused at once and not walked forever, the same rule recursive on the left is accepted, and a cycle of unit rules is accepted and ends", timeout = 60)]
def test_lr1_cyclic_rules(t : T?) {
    t |> run("an empty-string cycle on the right: the byte is refused") @(t : T?) {
        // root ::= a 'x' ; a ::= b a | "" ; b ::= ""
        var gb : GrammarBuilder
        let root = rule_id(gb, "root")
        let a = rule_id(gb, "a")
        let b = rule_id(gb, "b")
        add_production(gb, root, [sym_rule(a), sym_byte('x')])
        add_production(gb, a, [sym_rule(b), sym_rule(a)])
        var none_a : array<GrammarSym>
        add_production(gb, a, none_a)
        var none_b : array<GrammarSym>
        add_production(gb, b, none_b)
        var g <- build_grammar(gb, root)
        t |> equal(g.err, "")
        var st <- lr_start(g)
        let before = canon(st)
        t |> success(!lr_accepts(g, st, uint8('x')), "the question refuses")
        var fr : LrFrontier
        let h0 = heap_allocation_stats().x
        let probed = lr_accepts_bytes(g, st, fr, "x")
        let walked = int64(heap_allocation_stats().x - h0)
        t |> success(!probed && walked < 16384l,
            "the cycle is cut after the grammar's few states, not at the stack cap: {walked} bytes")
        t |> success(!lr_step(g, st, uint8('x')), "the step refuses")
        t |> equal(canon(st), before, "the state stands where it was")
        t |> success(!lr_matches(g, "x"))
    }
    t |> run("the same rule recursive on the left") @(t : T?) {
        // root ::= a 'x' ; a ::= a b | "" ; b ::= ""
        var gb : GrammarBuilder
        let root = rule_id(gb, "root")
        let a = rule_id(gb, "a")
        let b = rule_id(gb, "b")
        add_production(gb, root, [sym_rule(a), sym_byte('x')])
        add_production(gb, a, [sym_rule(a), sym_rule(b)])
        var none_a : array<GrammarSym>
        add_production(gb, a, none_a)
        var none_b : array<GrammarSym>
        add_production(gb, b, none_b)
        var g <- build_grammar(gb, root)
        t |> equal(g.err, "")
        t |> success(lr_matches(g, "x") && !lr_matches(g, "xx") && !lr_matches(g, ""))
    }
    t |> run("a cycle of unit rules") @(t : T?) {
        // root ::= a 'x' ; a ::= b | 'y' ; b ::= a
        var gb : GrammarBuilder
        let root = rule_id(gb, "root")
        let a = rule_id(gb, "a")
        let b = rule_id(gb, "b")
        add_production(gb, root, [sym_rule(a), sym_byte('x')])
        add_production(gb, a, [sym_rule(b)])
        add_production(gb, a, [sym_byte('y')])
        add_production(gb, b, [sym_rule(a)])
        var g <- build_grammar(gb, root)
        t |> equal(g.err, "")
        t |> success(lr_matches(g, "yx") && !lr_matches(g, "x") && !lr_matches(g, "yy"))
    }
}

//! `lr_admitted` over `strings` at `st` against the answer of one
//! probe a string
def private check_admitted(t : T?; g : Grammar; st : LrStack; strings : array<string>;
                           what : string) : array<bool> {
    let trie <- lr_trie(strings)
    var fr : LrFrontier
    var ok : array<bool>
    ok |> resize(length(strings))
    let before = canon(st)
    lr_admitted(g, st, trie, fr, ok)
    for (text, flag, id in strings, ok, count()) {
        let one = !empty(text) && lr_accepts_bytes(g, st, fr, text)
        t |> equal(flag, one, "{what}: string {id} '{text}'")
    }
    t |> equal(canon(st), before, "{what}: the walk left the state where it was")
    return <- ok
}

[test(description = "A trie of byte strings is walked against the acceptor once and answers, for every string, whether its bytes may come next: the admitted and the refused, strings that share a prefix, two ids with the same bytes, the empty string, on a deterministic grammar and on one whose readings fork")]
def test_lr1_trie(t : T?) {
    let strings <- ["", "1", "12", "1+", "+", "7+8", "12+3", "x", "1", "+1", "12+", "1+2+3", "1++"]
    let trie <- lr_trie(strings)
    t |> equal(trie.limit, length(strings))
    t |> equal(length(trie.ids), length(strings) - 1, "every string but the empty one has an entry")
    t |> equal(trie.size[0], length(trie.byte), "the root's subtree is the whole trie")
    var g <- arith()
    var st <- lr_start(g)
    let at_start <- check_admitted(t, g, st, strings, "at the start")
    t |> success(at_start[1] && at_start[8], "both ids of the same bytes are admitted")
    t |> success(!at_start[0], "the empty string has no answer")
    t |> success(!at_start[4] && !at_start[7] && !at_start[9] && !at_start[12],
        "an operator first, a letter, a doubled operator")
    t |> success(at_start[2] && at_start[5] && at_start[10] && at_start[11])
    t |> success(lr_step_bytes(g, st, "12+"))
    let after_op <- check_admitted(t, g, st, strings, "after an operator")
    t |> success(after_op[1] && after_op[3] && !after_op[4] && !after_op[9],
        "a number may follow, an operator may not")
    var merge <- merging()
    var forked <- lr_start(merge)
    t |> success(lr_step_bytes(merge, forked, "xx"))
    let lists <- ["x", "xx", "x!", "!", "!x", "xx!", "y", "xxxxxxxx!"]
    let in_list <- check_admitted(t, merge, forked, lists, "inside a list read two ways")
    t |> success(in_list[0] && in_list[2] && in_list[3] && !in_list[4] && !in_list[6] && in_list[7])
    var few : array<bool>
    few |> resize(3)
    let list_trie <- lr_trie(lists)
    var fr : LrFrontier
    lr_admitted(merge, forked, list_trie, fr, few)
    t |> success(few[0] && few[1] && few[2] && length(few) == 3,
        "an answer array shorter than the ids is filled and left its size")
}

[test(description = "A reading that reaches the accept action at a conflicting cell is accepted, and two readings that end on the same states are one stack: after the byte that brings them together, in one call over that byte, and where a cycle of unit rules meets its own stack again")]
def test_lr1_forks_accept_and_merge(t : T?) {
    t |> run("the accept action among a conflicting cell's actions") @(t : T?) {
        // root ::= 'x' | a ; a ::= root
        var gb : GrammarBuilder
        let root = rule_id(gb, "root")
        let a = rule_id(gb, "a")
        add_production(gb, root, [sym_byte('x')])
        add_production(gb, root, [sym_rule(a)])
        add_production(gb, a, [sym_rule(root)])
        var g <- build_grammar(gb, root)
        t |> equal(g.err, "")
        t |> success(g.conflicts > 0)
        t |> success(lr_matches(g, "x") && !lr_matches(g, "xx") && !lr_matches(g, ""))
    }
    t |> run("two stacks that differ below their top become one") @(t : T?) {
        // root ::= s 'z' 'z' ; s ::= u 'y' | v 'y' ; u ::= 'x' ; v ::= 'x'
        var gb : GrammarBuilder
        let root = rule_id(gb, "root")
        let s = rule_id(gb, "s")
        let u = rule_id(gb, "u")
        let v = rule_id(gb, "v")
        add_production(gb, root, [sym_rule(s), sym_byte('z'), sym_byte('z')])
        add_production(gb, s, [sym_rule(u), sym_byte('y')])
        add_production(gb, s, [sym_rule(v), sym_byte('y')])
        add_production(gb, u, [sym_byte('x')])
        add_production(gb, v, [sym_byte('x')])
        var g <- build_grammar(gb, root)
        var st <- lr_start(g)
        t |> success(lr_step_bytes(g, st, "xy"))
        t |> equal(length(st.stacks), 2, "both readings of x are open after y")
        t |> success(lr_step(g, st, uint8('z')))
        t |> equal(length(st.stacks), 1, "... and are one stack after z")
        var whole <- lr_start(g)
        t |> success(lr_step_bytes(g, whole, "xyz"))
        t |> equal(length(whole.stacks), 1, "the same in one call")
    }
    t |> run("a cycle of unit rules leaves one stack") @(t : T?) {
        // root ::= a 'x' 'x' ; a ::= b | 'y' ; b ::= a
        var gb : GrammarBuilder
        let root = rule_id(gb, "root")
        let a = rule_id(gb, "a")
        let b = rule_id(gb, "b")
        add_production(gb, root, [sym_rule(a), sym_byte('x'), sym_byte('x')])
        add_production(gb, a, [sym_rule(b)])
        add_production(gb, a, [sym_byte('y')])
        add_production(gb, b, [sym_rule(a)])
        var g <- build_grammar(gb, root)
        var st <- lr_start(g)
        t |> success(lr_step_bytes(g, st, "y") && lr_step(g, st, uint8('x')))
        t |> equal(length(st.stacks), 1)
    }
}

[test(description = "A probe of many bytes stands many states above the stack it started on and is not taken for a rule that derives the empty string through itself: forty bytes of a right-recursive list of reduced items are admitted as one probe, fed as one string, and complete the sentence")]
def test_lr1_long_probe_is_not_a_cycle(t : T?) {
    // list ::= item list | item ; item ::= 'x'
    var gb : GrammarBuilder
    let list = rule_id(gb, "list")
    let item = rule_id(gb, "item")
    add_production(gb, list, [sym_rule(item), sym_rule(list)])
    add_production(gb, list, [sym_rule(item)])
    add_production(gb, item, [sym_byte('x')])
    var g <- build_grammar(gb, list)
    t |> equal(g.err, "")
    t |> success(g.nstates < 40, "fewer states ({g.nstates}) than the probe has bytes")
    var st <- lr_start(g)
    var fr : LrFrontier
    let text = repeat("x", 40)
    t |> success(lr_accepts_bytes(g, st, fr, text), "the probe")
    t |> success(lr_step_bytes(g, st, text), "the same bytes fed")
    t |> success(lr_at_end(g, st))
}

[test(description = "On a grammar that did not build every entry point of the acceptor answers no: a step, a string, each question, a probe and the next-byte set")]
def test_lr1_ill_formed_grammar_answers_no(t : T?) {
    var gb : GrammarBuilder
    let loop = rule_id(gb, "loop")
    add_production(gb, loop, [sym_rule(loop), sym_byte('x')])
    var g <- build_grammar(gb, loop)
    t |> success(!empty(g.err), "the grammar did not build")
    var st <- lr_start(g)
    var fr : LrFrontier
    let at = lr_probe_start(st, fr)
    t |> success(!lr_step(g, st, uint8('x')), "lr_step")
    t |> success(!lr_step_bytes(g, st, "x"), "lr_step_bytes")
    t |> success(!lr_matches(g, "x"), "lr_matches")
    t |> success(!lr_accepts(g, st, uint8('x')), "lr_accepts")
    t |> success(!lr_accepts_bytes(g, st, fr, "x"), "lr_accepts_bytes")
    t |> success(!lr_at_end(g, st), "lr_at_end")
    t |> success(!lr_probe_at_end(g, st, fr, at), "lr_probe_at_end")
    let after = lr_probe_step(g, st, fr, at, uint8('x'))
    t |> success(after.x == after.y, "lr_probe_step")
    t |> success(!lr_next_bytes(g, st)['x'], "lr_next_bytes")
}

[test(description = "The trie walk goes back up several levels at once when a string that ends deep is followed by one that starts at the root, and an answer array used before is written whole, the refused entries too")]
def test_lr1_trie_walk_returns_and_overwrites(t : T?) {
    t |> run("a deep string then a sibling of the root") @(t : T?) {
        // root ::= 'a' 'a' 'b' | 'b'
        var gb : GrammarBuilder
        let root = rule_id(gb, "root")
        add_production(gb, root, [sym_byte('a'), sym_byte('a'), sym_byte('b')])
        add_production(gb, root, [sym_byte('b')])
        var g <- build_grammar(gb, root)
        let st <- lr_start(g)
        let trie <- lr_trie(["aa", "b"])
        var fr : LrFrontier
        var ok : array<bool>
        ok |> resize(2)
        lr_admitted(g, st, trie, fr, ok)
        t |> success(ok[0] && ok[1], "both are admitted: {ok[0]}, {ok[1]}")
    }
    t |> run("an answer array filled by an earlier walk") @(t : T?) {
        var g <- arith()
        let start <- lr_start(g)
        var after_number <- lr_start(g)
        t |> success(lr_step_bytes(g, after_number, "12"))
        let trie <- lr_trie(["1", "+"])
        var fr : LrFrontier
        var ok : array<bool>
        ok |> resize(2)
        lr_admitted(g, after_number, trie, fr, ok)
        t |> success(ok[0] && ok[1], "after a number a digit and an operator may follow")
        lr_admitted(g, start, trie, fr, ok)
        t |> success(ok[0] && !ok[1], "at the start the operator is written false: {ok[1]}")
    }
}

// sum ::= sum PLUS ID | ID over declared terminals, their ids after
// `spare` unused ones
def private token_sums(spare : int) : Grammar {
    var gb : GrammarBuilder
    for (i in range(spare)) {
        term_id(gb, "spare{i}")
    }
    let id = term_id(gb, "ID")
    let plus = term_id(gb, "PLUS")
    let sum = rule_id(gb, "sum")
    add_production(gb, sum, [sym_rule(sum), sym_term(plus), sym_term(id)])
    add_production(gb, sum, [sym_term(id)])
    return <- build_grammar(gb, sum)
}

[test(description = "A grammar over declared terminals steps and probes tokens by the viable prefix, ids past 255 included; the end-of-input column, an id outside the declared ones and every token on a byte grammar are refused with the state unmoved")]
def test_lr1_declared_terminals(t : T?) {
    t |> run("a name is one id, apart from the rule of that name") @(t : T?) {
        var gb : GrammarBuilder
        let x = term_id(gb, "x")
        let y = term_id(gb, "y")
        t |> equal(term_id(gb, "x"), x, "declared once")
        t |> equal(y, 1)
        let r = rule_id(gb, "x")
        add_production(gb, r, [sym_term(x), sym_term(y)])
        let g <- build_grammar(gb, r)
        t |> equal(g.err, "")
        t |> equal(g.err_rule, "", "a grammar that built names no rule")
        t |> equal(g.term_names, ["x", "y"])
        t |> equal(g.nclasses, 2)
    }
    t |> run("tokens stepped and probed") @(t : T?) {
        let g <- token_sums(300)
        let id = 300
        let plus = 301
        var st <- lr_start(g)
        var fr : LrFrontier
        t |> success(!lr_step_term(g, st, plus) && !lr_at_end(g, st), "a sum starts with ID")
        t |> success(lr_step_term(g, st, id) && lr_at_end(g, st), "ID is a sum")
        let before = canon(st)
        for (bad in [id, id - 256, 0, -1, -2, 302, 303, 1000000]) {
            t |> success(!lr_step_term(g, st, bad), "token {bad} is refused")
            let at = lr_probe_start(st, fr)
            let after = lr_probe_step_term(g, st, fr, at, bad)
            t |> success(after.x == after.y, "... and by a probe")
        }
        t |> equal(canon(st), before, "a refused token leaves the state")
        let at_plus = lr_probe_step_term(g, st, fr, lr_probe_start(st, fr), plus)
        t |> success(at_plus.x != at_plus.y && !lr_probe_at_end(g, st, fr, at_plus),
                     "PLUS may follow, not end")
        let at_id = lr_probe_step_term(g, st, fr, at_plus, id)
        t |> success(lr_probe_at_end(g, st, fr, at_id), "... and ID completes it")
        t |> equal(canon(st), before, "a probe leaves the state")
        t |> success(lr_step_term(g, st, plus) && !lr_at_end(g, st) && lr_step_term(g, st, id)
                     && lr_at_end(g, st))
    }
    t |> run("a byte grammar has no tokens") @(t : T?) {
        let g <- arith()
        var st <- lr_start(g)
        var fr : LrFrontier
        for (cls in range(-1, g.nclasses + 1)) {
            t |> success(!lr_step_term(g, st, cls), "token {cls} on a byte grammar")
            let after = lr_probe_step_term(g, st, fr, lr_probe_start(st, fr), cls)
            t |> success(after.x == after.y, "... and by a probe")
        }
    }
}

[test(description = "A grammar over declared terminals reads no byte: every byte entry point refuses every byte with the state unmoved, and the empty string is answered as on a byte grammar")]
def test_lr1_declared_terminals_read_no_byte(t : T?) {
    let g <- token_sums(0)
    var st <- lr_start(g)
    var fr : LrFrontier
    let before = canon(st)
    let next <- lr_next_bytes(g, st)
    for (b in range(256)) {
        t |> success(!lr_step(g, st, uint8(b)) && !lr_accepts(g, st, uint8(b)) && !next[b],
                     "byte {b}")
        let after = lr_probe_step(g, st, fr, lr_probe_start(st, fr), uint8(b))
        t |> success(after.x == after.y, "a probe of byte {b}")
    }
    let long_text = repeat("a", 100)
    for (text in ["a", long_text]) {
        t |> success(!lr_accepts_bytes(g, st, fr, text), "lr_accepts_bytes")
        t |> success(!lr_step_bytes(g, st, text), "lr_step_bytes")
        t |> success(!lr_matches(g, text), "lr_matches")
    }
    t |> success(lr_accepts_bytes(g, st, fr, "") && lr_step_bytes(g, st, "") && !lr_matches(g, ""),
                 "the empty string")
    let trie <- lr_trie(["a", long_text])
    var ok <- [true, true]
    lr_admitted(g, st, trie, fr, ok)
    t |> success(!ok[0] && !ok[1], "lr_admitted")
    t |> equal(canon(st), before, "the state is unmoved")
    t |> success(lr_step_term(g, st, 0) && lr_at_end(g, st), "... and still reads tokens")
}

[test(description = "A conflict of a grammar over declared terminals is named by the terminal it is on and the terminals of its production, and both readings stay alive")]
def test_lr1_declared_terminals_conflict(t : T?) {
    var gb : GrammarBuilder
    let e = rule_id(gb, "e")
    let id = term_id(gb, "ID")
    let plus = term_id(gb, "PLUS")
    add_production(gb, e, [sym_rule(e), sym_term(plus), sym_rule(e)])
    add_production(gb, e, [sym_term(id)])
    let g <- build_grammar(gb, e)
    t |> equal(g.conflicts, 1)
    t |> success(starts_with(g.first_conflict, "shift/reduce conflict in state "), g.first_conflict)
    t |> success(ends_with(g.first_conflict, " on terminal PLUS: e ::= e [terminal PLUS] e"),
                 g.first_conflict)
    var st <- lr_start(g)
    for (token in [id, plus, id, plus, id]) {
        t |> success(lr_step_term(g, st, token))
    }
    t |> success(lr_at_end(g, st))
}

//! `err` of the grammar with the rule `s`, the terminals `terms`, and
//! the productions `s ::=` and `lhs ::= rhs`
def private refusal(terms : array<string>; root, lhs : int; var rhs : array<GrammarSym>) : string {
    var gb : GrammarBuilder
    for (name in terms) {
        term_id(gb, name)
    }
    let s = rule_id(gb, "s")
    var empty_rhs : array<GrammarSym>
    add_production(gb, s, empty_rhs)
    add_production(gb, lhs, rhs)
    let g <- build_grammar(gb, root)
    return g.err
}

[test(description = "A grammar over declared terminals is refused by name for a root, a left-hand side, a rule or a terminal that is not declared and for a byte set beside its terminals, the first fault in reading order named")]
def test_lr1_declared_terminals_refusals(t : T?) {
    let xy <- ["x", "y"]
    let none : array<string>
    t |> equal(refusal(xy, 0, 0, [sym_term(0), sym_term(1), sym_rule(0)]), "",
               "every symbol declared")
    for (root in [-2, -1, 1, 100]) {
        t |> equal(refusal(xy, root, 0, [sym_term(9)]), "root rule {root} is not a declared rule")
    }
    for (lhs in [-1, 1, 100]) {
        t |> equal(refusal(xy, 0, lhs, [sym_term(9)]),
                   "production 1 has left-hand side {lhs}, not a declared rule")
    }
    for (r in [-1, 1, 5]) {
        t |> equal(refusal(xy, 0, 0, [sym_term(0), sym_rule(r)]),
                   "production 1 of 's' uses rule {r}, which is not declared")
    }
    for (x in [-1, 2, 3, 256]) {
        t |> equal(refusal(xy, 0, 0, [sym_term(0), sym_term(x)]),
                   "production 1 of 's' uses terminal {x}, which is not declared")
    }
    t |> equal(refusal(none, 0, 0, [sym_term(0)]),
               "production 1 of 's' uses terminal 0, which is not declared", "none declared")
    let mixed = "production 1 of 's' uses a byte set in a grammar over declared terminals"
    t |> equal(refusal(xy, 0, 0, [sym_bytes(digits()), sym_term(0)]), mixed, "in one production")
    t |> equal(refusal(xy, 0, 0, [sym_byte('x')]), mixed,
               "terminals declared, every symbol a byte set")
    var gb : GrammarBuilder
    let s = rule_id(gb, "s")
    let a = rule_id(gb, "a")
    add_production(gb, s, [sym_rule(a), sym_term(term_id(gb, "x"))])
    add_production(gb, a, [sym_byte('x')])
    var g <- build_grammar(gb, s)
    t |> equal(g.err, "production 1 of 'a' uses a byte set in a grammar over declared terminals",
               "in different rules")
    t |> equal(g.err_rule, "", "a refused symbol is about no rule")
    var st <- lr_start(g)
    t |> success(!lr_step_term(g, st, 0) && !lr_step(g, st, uint8('x')) && !lr_at_end(g, st),
                 "a refused grammar reads nothing")
}

[test(description = "The size of both tables is counted in 64 bits: up to 2147483647 cells there is no fault, and past it the text names the table, its states and its columns, also where a 32-bit product wraps to zero, to a negative or to a small positive number")]
def test_lr1_table_size_limit(t : T?) {
    let limit = 2147483647
    for (size in [int2(1, limit), int2(limit, 1), int2(46340, 46341), int2(65536, 32767)]) {
        t |> equal(table_size_fault(size.x, size.y, 1), "", "action {size}")
        t |> equal(table_size_fault(size.x, 1, size.y), "", "goto {size}")
    }
    for (size in [int2(65536, 32768), int2(46341, 46341), int2(65536, 65536), int2(65537, 65537),
                  int2(limit, limit)]) {
        let rest = "table is too large: {size.x} states by {size.y} columns, at most {limit} cells"
        t |> equal(table_size_fault(size.x, size.y, 1), "the action {rest}")
        t |> equal(table_size_fault(size.x, 1, size.y), "the goto {rest}")
    }
}

[test(description = "A grammar whose table would pass the size limit is refused by name before the table is allocated and reads nothing: 46341 states by as many declared terminals, and over bytes by as many rules")]
def test_lr1_too_large_grammar_is_refused(t : T?) {
    let n = 46341
    for (over_terms in [true, false]) {
        var gb : GrammarBuilder
        let s = rule_id(gb, "s")
        for (i in range(n - 1)) {
            if (over_terms) {
                term_id(gb, "t{i}")
            } else {
                rule_id(gb, "r{i}")
            }
        }
        var rhs <- [for (_i in range(n - 2)); over_terms ? sym_term(0) : sym_byte('x')]
        add_production(gb, s, rhs)
        let g <- build_grammar(gb, s)
        let columns = over_terms ? n : n + 1
        t |> equal(g.err, table_size_fault(n, over_terms ? columns : 1, over_terms ? 1 : columns))
        t |> success(!empty(g.err) && empty(g.action) && empty(g.goto_nt), "refused, no table made")
        var st <- lr_start(g)
        t |> success(!lr_step_term(g, st, 0) && !lr_step(g, st, uint8('x')) && !lr_at_end(g, st),
                     "a refused grammar reads nothing")
    }
}

[test(description = "A table larger than the default max_unreserved_size builds and reads its sentence: 4201 states by as many action columns, and over bytes by as many rules")]
def test_lr1_tables_past_the_unreserved_size(t : T?) {
    let n = 4201
    for (over_terms in [true, false]) {
        var gb : GrammarBuilder
        let s = rule_id(gb, "s")
        for (i in range(n - 1)) {
            if (over_terms) {
                term_id(gb, "t{i}")
            } else {
                rule_id(gb, "r{i}")
            }
        }
        var rhs <- [for (_i in range(n - 2)); over_terms ? sym_term(0) : sym_byte('x')]
        add_production(gb, s, rhs)
        var inscope g <- build_grammar(gb, s)
        t |> equal(g.err, "")
        t |> equal(g.nstates, n)
        let cells = over_terms ? long_length(g.action) : long_length(g.goto_nt)
        t |> success(cells * 4l > 67108864l, "{cells} cells take more than 64 MB")
        var st <- lr_start(g)
        var fed = 0
        while (over_terms ? lr_step_term(g, st, 0) : lr_step(g, st, uint8('x'))) {
            fed++
        }
        t |> equal(fed, n - 2)
        t |> success(lr_at_end(g, st), "the sentence is complete")
    }
}

[test(description = "`err_rule` names the reachable rule that derives no terminal string, over declared terminals and over bytes, and is empty when a grammar text is refused for another reason")]
def test_lr1_err_rule(t : T?) {
    for (over_terms in [true, false]) {
        var gb : GrammarBuilder
        let s = rule_id(gb, "s")
        let loop = rule_id(gb, "loop")
        let x = over_terms ? sym_term(term_id(gb, "x")) : sym_byte('x')
        add_production(gb, s, [x, sym_rule(loop)])
        add_production(gb, s, [x])
        add_production(gb, loop, [x, sym_rule(loop)])
        let g <- build_grammar(gb, s)
        t |> equal(g.err, "rule 'loop' derives no terminal string")
        t |> equal(g.err_rule, "loop")
    }
    var err = ""
    let g <- gbnf_grammar("root ::= <think>", err)
    t |> success(!empty(g.err), "a token reference is refused")
    t |> equal(g.err_rule, "")
}

// a ::= X Y ; s ::= a | X opt Z ; opt ::= "" - productions 1 to 4,
// `a` before the start rule's own
def private x_two_ways() : Grammar {
    var gb : GrammarBuilder
    let s = rule_id(gb, "s")
    let a = rule_id(gb, "a")
    let opt = rule_id(gb, "opt")
    let x = term_id(gb, "X")
    let y = term_id(gb, "Y")
    let z = term_id(gb, "Z")
    add_production(gb, a, [sym_term(x), sym_term(y)])
    add_production(gb, s, [sym_rule(a)])
    add_production(gb, s, [sym_term(x), sym_rule(opt), sym_term(z)])
    var none : array<GrammarSym>
    add_production(gb, opt, none)
    return <- build_grammar(gb, s)
}

def private item_texts(g : Grammar; s : int) : array<string> =>
    <- [for (it in lr_state_items(g, s)); describe_item(g, it)]

[test(description = "Every state hands out its kernel items in the builder's order, the start item and the completed ones among them; the empty production a state reduces by is not in its kernel; a number that is no state, and any number on a refused grammar, has no items")]
def test_lr1_state_items(t : T?) {
    let g <- x_two_ways()
    t |> equal(g.err, "")
    t |> equal(g.nstates, 7)
    t |> equal(lr_state_items(g, 0), [int2(0, 0)], "the start item")
    t |> equal(lr_state_items(g, 2), [int2(2, 1)], "a completed item")
    t |> equal(lr_state_items(g, 3), [int2(3, 1), int2(1, 1)],
               "after X: closure order, not production order")
    t |> equal(lr_state_items(g, 6), [int2(3, 3)], "the last state")
    t |> equal(g.action[3 * (g.nclasses + 1) + 2], -(1 + 4),
               "state 3 reduces by the empty production on Z")
    t |> equal(g.kernel_at, [0, 1, 2, 3, 5, 6, 7, 8])
    for (s in [-1, g.nstates, g.nstates + 1]) {
        t |> success(empty(lr_state_items(g, s)), "{s} is no state")
    }
    var gb : GrammarBuilder
    let loop = rule_id(gb, "loop")
    add_production(gb, loop, [sym_rule(loop), sym_byte('x')])
    let unproductive <- build_grammar(gb, loop)
    var err = ""
    let unread <- gbnf_grammar("root ::= <think>", err)
    t |> success(!empty(unproductive.err) && !empty(unread.err), "both are refused")
    for (s in [-1, 0, 1]) {
        t |> success(empty(lr_state_items(unproductive, s)) && empty(lr_state_items(unread, s)),
                     "state {s} of a refused grammar")
    }
}

[test(description = "An item is written with the dot before its next symbol or at the end, terminals by name or by byte class, for items in no kernel too; a production or a dot the grammar does not have is the empty text")]
def test_lr1_describe_item(t : T?) {
    let g <- x_two_ways()
    t |> equal(describe_item(g, int2(0, 0)), "<start> ::= . s")
    t |> equal(item_texts(g, 3),
               ["s ::= [terminal X] . opt [terminal Z]", "a ::= [terminal X] . [terminal Y]"])
    t |> equal(describe_item(g, int2(3, 3)), "s ::= [terminal X] opt [terminal Z] .")
    t |> equal(describe_item(g, int2(3, 0)), "s ::= . [terminal X] opt [terminal Z]",
               "in no kernel")
    t |> equal(describe_item(g, int2(4, 0)), "opt ::= .", "an empty production")
    for (bad in [int2(-1, 0), int2(5, 0), int2(3, -1), int2(3, 4), int2(4, 1)]) {
        t |> equal(describe_item(g, bad), "", "no item {bad}")
    }
    // root ::= [ab] 'a'
    var gb : GrammarBuilder
    let root = rule_id(gb, "root")
    var ab : ByteSet
    ab['a'] = true
    ab['b'] = true
    add_production(gb, root, [sym_bytes(ab), sym_byte('a')])
    let bytes <- build_grammar(gb, root)
    t |> equal(item_texts(bytes, 2), ["root ::= <set2> . [class 1]"])
    t |> equal(item_texts(bytes, 4), ["<set2> ::= [class 2] ."])
}

[test(description = "The top states of the live stacks, one a stack: moved by an admitted token, the same after a refused one, two on a fork, the same state twice where two readings share it, and after a refused string the states before the whole string")]
def test_lr1_top_states(t : T?) {
    t |> run("one stack, a token admitted and a token refused") @(t : T?) {
        let g <- token_sums(0)
        let id = 0
        let plus = 1
        var st <- lr_start(g)
        t |> success(!lr_step_term(g, st, plus))
        t |> equal(lr_top_states(st), [0])
        t |> success(lr_step_term(g, st, id))
        t |> equal(lr_top_states(st), [2])
        t |> success(lr_step_term(g, st, plus))
        t |> equal(lr_top_states(st), [3], "the last state pushed, not the first")
        t |> success(!lr_step_term(g, st, plus))
        t |> equal(lr_top_states(st), [3], "a refused token leaves it")
        t |> equal(item_texts(g, 3), ["sum ::= sum [terminal PLUS] . [terminal ID]"],
                   "what was being read")
    }
    t |> run("a fork on two states") @(t : T?) {
        // root ::= u 'y' 'p' | v 'y' 'q' ; u ::= 'x' ; v ::= 'x'
        var gb : GrammarBuilder
        let root = rule_id(gb, "root")
        let u = rule_id(gb, "u")
        let v = rule_id(gb, "v")
        add_production(gb, root, [sym_rule(u), sym_byte('y'), sym_byte('p')])
        add_production(gb, root, [sym_rule(v), sym_byte('y'), sym_byte('q')])
        add_production(gb, u, [sym_byte('x')])
        add_production(gb, v, [sym_byte('x')])
        let g <- build_grammar(gb, root)
        var st <- lr_start(g)
        t |> success(lr_step(g, st, uint8('x')))
        t |> equal(lr_top_states(st), [4])
        t |> success(lr_step(g, st, uint8('y')))
        t |> equal(lr_top_states(st), [6, 5],
            "pins the acceptor's walk order, not the reader: the reading forked last stands first")
        t |> success(!lr_step(g, st, uint8('x')))
        t |> equal(lr_top_states(st), [6, 5], "both refused the byte")
        t |> success(lr_step(g, st, uint8('p')))
        t |> equal(lr_top_states(st), [7], "one reading is left")
    }
    t |> run("two stacks on one state") @(t : T?) {
        // e ::= e PLUS e | ID
        var gb : GrammarBuilder
        let e = rule_id(gb, "e")
        let id = term_id(gb, "ID")
        let plus = term_id(gb, "PLUS")
        add_production(gb, e, [sym_rule(e), sym_term(plus), sym_rule(e)])
        add_production(gb, e, [sym_term(id)])
        let g <- build_grammar(gb, e)
        var st <- lr_start(g)
        for (token in [id, plus, id, plus]) {
            t |> success(lr_step_term(g, st, token))
        }
        t |> equal(lr_top_states(st), [3, 3])
    }
    t |> run("a refused string, short and long, against its bytes one by one") @(t : T?) {
        let g <- arith()
        var st <- lr_start(g)
        t |> success(lr_step_bytes(g, st, "1+"))
        t |> equal(lr_top_states(st), [4])
        for (text in ["2x", repeat("2", 100) + "x"]) {
            t |> success(!lr_step_bytes(g, st, text))
            t |> equal(lr_top_states(st), [4], "the state before the string")
        }
        t |> success(lr_step(g, st, uint8('2')) && !lr_step(g, st, uint8('x')))
        t |> equal(lr_top_states(st), [3], "the state x was refused in")
    }
}
