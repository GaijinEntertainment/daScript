# dasLR1 architecture

This document follows the repository's `ARCHITECTURE_COMMON.md` contract. dasLR1 is a pure daslang
module: an LALR(1) parser generator built at run time, over byte terminals or over terminals the grammar
declares by name, an incremental acceptor over its tables, a reader for GBNF grammar text, and a JSON-schema compiler that emits GBNF. Its one
consumer in this tree is the token constraint of `utils/dasllama-server`, and it depends on nothing
under `modules/`.

## File charters

- `lr1/lr1.das` - the grammar data (`GrammarBuilder`, `Grammar`), the LALR(1) table builder, the readers of
  a state's items (`lr_state_items`, `describe_item`) and the
  acceptor: the state (`LrStack`, `lr_start`) and the top of each of its stacks (`lr_top_states`), the calls
  that move it (`lr_step`, `lr_step_term`, `lr_step_bytes`, `lr_matches`), the questions that do not
  (`lr_accepts`, `lr_accepts_bytes`, `lr_at_end`, `lr_next_bytes`) and the probe the calls and the questions
  are made of (`LrFrontier`, `LrOverlays`, `lr_probe_start`,
  `lr_probe_step`, `lr_probe_step_term`, `lr_probe_at_end`, `lr_probe_rewind`). Knows nothing of grammar text or schemas.
- `lr1/trie.das` - byte strings by id as a trie (`LrTrie`, `lr_trie`) and the one walk that asks the
  acceptor which of them may come next (`lr_admitted`). Knows nothing of tokens: a caller with a
  vocabulary hands in each token's bytes.
- `lr1/gbnf.das` - GBNF text to a `Grammar` (`gbnf_grammar`), the repetition cap `GBNF_REPEAT_CAP`
  and the hex-digit reader `hex_digit_value`. Owns the dialect: literals, classes, repetition
  suffixes, groups, comments, rule continuation. Never a parser of anything but grammar text.
- `lr1/json_schema.das` - a JSON schema to GBNF text (`json_schema_to_gbnf`, `gbnf_literal`) and to a
  `Grammar` (`json_schema_grammar`), over its own order-keeping schema tree (`parse_schema`, `SNode`).
- `tests/` - the module's tests, the lifted corpora they run (`_gbnf_corpus.json`,
  `_schema_corpus.json`, `_gbnf/*.gbnf`) and the program that lifts them (`_lift_corpora.das`).

## Byte classes as terminals

In a grammar over bytes a terminal is a byte class, not a byte. The builder partitions the 256 byte values into the finest
classes the grammar's byte sets agree on, so two bytes no production tells apart share one class and one
action column. A JSON grammar needs about forty classes where it would need 256 byte columns, and the
action table (`action[state * (nclasses + 1) + cls]`, the end-of-input column last) stays small enough to
build per request. `byte_class` maps a byte to its class at step time. An item has a dense id, its
production's base plus the dot, so no production length bounds the dot; an LR(1) key is that id times
the lookahead range (the classes, the end of input and the propagation marker) plus the lookahead, 64-bit
because a large grammar's product passes 32 bits.

## Declared terminals {#declared-terminals}

A grammar whose input is a token stream declares its terminals by name (`term_id`, `sym_term`). A
terminal's id is its order of declaration and its action column, so there is no partition, no set rule
and no 256 limit: `nclasses` is the count of declared terminals, `byte_class` is empty, and everything
past the numbering - lookaheads, conflicts, the stack set, the overlays - is the byte grammar's own code.
`lr_step_term` and `lr_probe_step_term` answer for one terminal as `lr_step` and `lr_probe_step` do for a
byte. A grammar has one alphabet. A byte entry point refuses every byte on a grammar over declared
terminals, a token entry point refuses every token on a byte grammar and every id that is not declared,
because a column taken from the wrong alphabet, or from past the row, is some other terminal's answer.

Ids come from the caller, so a grammar that declares or uses a terminal has its root, left-hand sides and
symbols checked before anything is numbered, and `Grammar.err` names the first that is not declared, or
the byte set beside the terminals. A grammar over bytes skips that check. `Grammar.err_rule` is the rule
`err` is about when that rule derives no terminal string, and is empty otherwise.

A cell of either table is found by an `int` index, and a small grammar text can ask for more cells than that:
one production of 65534 symbols makes 65536 states, and 65535 declared terminals make as many action
columns, 65536 rules as many goto columns. `table_size_fault` counts the cells of both tables in 64 bits as
soon as the states are known, and `build_grammar` refuses the grammar with its text in `Grammar.err` before
it allocates either.

## Conflicts kept as a set of stacks {#stack-set}

The tables are LALR(1): LR(0) kernels with lookaheads propagated the dragon-book way. A cell that ends
up with more than one action is not an error. The first action stays in `action`, the others in `alt`
keyed by the cell index, `conflicts` counts such cells and `first_conflict` names the first. The acceptor
is then a set of LR stacks (`LrStack.stacks`): at a conflicting cell it forks, a stack that cannot act
dies, and two stacks with the same states are one. The language accepted is exactly the grammar's, so a
grammar author - a schema compiler, or a hand-written GBNF with adjacent optionals or repeated sets -
never has to make the grammar LALR(1). A deterministic grammar runs one stack and pays nothing for the
fork machinery. The set is capped at `LR_MAX_STACKS`: a byte whose reduce chains hold more readings than
the cap at once, finished and still open together, is refused and the set stays as it was, never trimmed, because a trimmed set could drop the one
stack that completes the sentence and later refuse a byte of the grammar's own language. The refusal
is the acceptor's limit, not the grammar's: a grammar whose readings multiply along the input - a
right-recursive rule with two spellings of the same byte - hits it after a few bytes. A grammar the
schema compiler emits is deterministic and never comes near it.

A reduce chain has two bounds of its own, because a chain reads no byte and so nothing else ends it. A
rule that derives the empty string through itself on the right (`a ::= b a | ""`, `b ::= ""`) pushes a
state per turn for ever: a chain that stands more states above its lowest point than the grammar has
states has passed some state twice with nothing read between, and the byte is refused as it is at the
cap. A cycle of unit rules (`a ::= b`, `b ::= a`) comes back to a stack it already held, and that
chain ends there - the stack it would reach again is already walked. Such a cycle always passes a
conflicting cell, where going round once more and leaving the cycle are both actions, so the stacks a
fork has walked are the only memory a step needs. Counting reduces would not do for either: a right-recursive rule unwinds one reduce per byte it read when the input ends, thousands
of them in one legitimate chain.

## Every state's kernel items {#state-kernels}

A state is a set of items, productions with a dot at the place reached, so its items say what the grammar is
reading there. `Grammar` keeps the kernel of every state as the builder made it, flat: `kernel_at` holds
`nstates + 1` offsets into `kernel_items`, and an item is (production, dot). `lr_state_items` hands out
one state's, `describe_item` writes one in the words of `first_conflict`, with ` . ` at the dot. The two
arrays take `4 * (nstates + 1) + 8 * items` bytes for as long as the grammar lives, and no step reads them.

Only the kernel is kept: the items whose dot has moved, and the start item. The rest of a state, the
dot-0 items of the rules that may come next, follows from the kernel and the productions, and a
reader that wants it closes the kernel itself. An empty production is such an item, so the kernel does not
name it even where the state reduces by it: a conflict between two reductions, one of them empty, shows
one of the two.

A kernel's items stand in the order of the closure of the lowest-numbered state that moves to it. That is
the builder's order and not the order of production numbers; a reader that takes the first item that
fits depends on it.

`lr_top_states` joins this to a refusal. After a refused `lr_step` or `lr_step_term` the live stacks are
as they were, so their tops are the states the byte or the terminal was refused in, one entry a stack,
two stacks on one state giving it twice. The answer has limits:

- After a refused `lr_step_bytes`, or after a question (`lr_accepts_bytes`, `lr_admitted`), the tops are the
  states before the whole string. A caller that wants the place inside it feeds byte by byte.
- A top is the state before any reduce, so its item may be the one just finished (`term ::= [class 2] .`) and
  not the construct around it.
- A byte or a terminal refused at `LR_MAX_STACKS`, or on a rule that derives the empty string through itself, is refused by
  the acceptor's limit, and no kernel explains it.
- In a byte grammar an item names classes and `<setN>` rules, not bytes: `byte_class` says which bytes a class
  holds, and the productions of a `<setN>` rule list its classes.

## The viable-prefix property {#viable-prefix}

A byte is accepted when some stack can, after its chain of reduces, shift the byte's class, and refused
the moment no stack can; a declared terminal is held to the same. For that acceptance to mean "some sentence of the grammar extends this prefix"
every rule the root reaches must derive some terminal string, so `build_grammar` refuses a grammar
whose reachable rule is unproductive (`Grammar.err` names it) and ignores rules the root cannot reach.
The property is what makes the acceptor usable as a token mask: a sampler that admits a token only while
every byte of it is accepted never has to undo an emitted prefix. `lr_at_end` reads acceptance at the
end-of-input column the same way, through the reduce chains, so a stop token is admitted exactly where
the sentence is complete; `lr_accepts` and `lr_next_bytes` answer for a byte, or for all 256, over the
same chains without moving the set.

## A byte is decided on an overlay {#overlay}

No step writes a live stack while it decides its byte. A stack under decision is an overlay: the first
`keep` states of a live stack, then a few states of its own. A reduce pops the overlay's own states
first and lowers `keep` after that, a goto or a shift pushes onto its own states, and the live stack
under it is only read. The cost of deciding a byte is then the length of its reduce chain plus the
overlay's own states, whatever the depth of the stack - copying the stack per byte would make a grammar
whose stack grows with the input quadratic in it. The one cost that does follow the depth is a merge of
two overlays that stand on different live stacks: they are compared down both stacks, so a grammar that
forks and merges on every byte of a deep structure pays the depth a merge.

A set of overlays is a frontier (`LrFrontier`). A step appends the overlays after the byte and
rewrites none, so every earlier set stays valid and going back is a truncation. `lr_step` is one step
and a commit: where a live stack ends up under one overlay it is rewritten at its top in place, and
only a stack that really forked is copied. The questions (`lr_accepts`, `lr_accepts_bytes`,
`lr_at_end`, `lr_next_bytes`) are the same step with no commit, so they agree with `lr_step` byte for
byte, the cap included. `lr_step_bytes` decides a string of up to `LR_PROBE_BYTES` bytes as one probe
and commits once; a longer one is stepped on the state itself under a copy to go back to, since an
overlay's own states grow with the string and every byte walks them.

Two overlays are one stack when their states are equal, on whichever live stacks they stand. Each live
stack keeps the hash of each of its prefixes (`LrStack.prefix_hashes`), so an overlay's hash is its base
prefix's hash folded with its own few states; equal hashes are then compared state by state, because a
wrong merge would drop a live stack. A deterministic grammar never forks and looks up no hash.

The trie walk (`lr_admitted`) is this probe over many strings at once: one range of overlays a trie
depth, a step a byte, a truncation on the way back up, and a refused byte closes the whole subtree
under it. Its cost follows the strings the grammar admits at this state, so a strict state answers for
a whole vocabulary in a few steps.

## GBNF, the dialect read

The dialect is the one llama.cpp's grammar files are written in, so its `grammars/*.gbnf` and its grammar
test corpus run unchanged: `name ::= alternatives`, `"literals"`, `[character classes]` with ranges and
negation, rule names, `( groups )`, `.` (any character, a newline included), the suffixes `* + ? {m} {m,}
{m,n}`, `#` comments, and `|` continuing a rule on the next line. Terminals are code points: a literal
or a class that reaches past ASCII compiles into the UTF-8 byte sequences of its ranges, so the grammar
it builds stays a byte grammar and a multi-byte character is accepted one continuation byte at a time.
Token references (`<[id]>`, `<name>`, `!<...>`) are refused: a GBNF grammar is a grammar over bytes, and
a caller that wants to speak in tokens there maps them to bytes itself. Two set rules with the same byte set are one rule.
A repetition `{m,n}` becomes `m` copies and a chain of `n - m` optional rules, one rule a copy, so a
bound past `GBNF_REPEAT_CAP` (1024) is refused: grammar text reaches the reader from a network request,
and a bound is the one knob that buys an unbounded build.

## The schema compiler is a port of the reference converter {#ported-converter}

`json_schema_to_gbnf` follows llama.cpp's `json-schema-to-grammar` rule for rule and emits the same
text, so the reference's conversion corpus is the compiler's oracle and a behavioral difference shows up as
a text difference. Properties come out in declaration order with the required ones first and the optional
ones as a chain of optional tails; `enum` and `const` as literals; integer `minimum`/`maximum` as digit-range
alternatives; `minLength`/`maxLength` and `minItems`/`maxItems` as repetitions; a local `$ref` by
definition; `anyOf`/`oneOf` as alternatives, `allOf` merged; a string `pattern` as a regular expression
over the string's characters; `additionalProperties` through a trie that excludes the declared keys; the
`date`, `time` and `uuid` formats as fixed rules; a `type` that is neither a name nor a list of names is
refused as the reference refuses it. A repetition the schema names (`minItems`, `maxItems`,
`minLength`, `maxLength`, a pattern's `{m,n}`) is held to the reader's `GBNF_REPEAT_CAP` before the text
is emitted, for the same reason the reader holds it. Keys keep their declaration order, which daslib's
JSON tables drop, so the schema is parsed into the module's own `SNode` tree. The file raises the
per-module `_cyclomatic_complexity` and `_function_length` options because the port keeps the reference's
visitor and pattern-lexer shape; that raise covers the ported code alone, and is the one such raise under
`lr1/`.

## Corpora

The two JSON corpora are written by `tests/_lift_corpora.das` over a llama.cpp checkout
(`daslang modules/dasLR1/tests/_lift_corpora.das -- <llama.cpp root>`; the committed files come from
commit 98c4764b6):

- `tests/_gbnf_corpus.json` - every `test_grammar` and `test_schema` call of
  `tests/test-grammar-integration.cpp`: the grammar or schema text, the strings it accepts, the strings
  it refuses. The two grammar cases naming token references are left out, since a GBNF grammar is a grammar over bytes.
- `tests/_schema_corpus.json` - every `test({...})` case of `tests/test-json-schema-to-grammar.cpp`: its
  verdict, the schema, the grammar text the reference emits, compared line by line with the indentation
  stripped.
- `tests/_gbnf/*.gbnf` - llama.cpp's sample grammars, copied whole, each of which must build.

The corpora, the sample grammars and the ported converter are MIT-licensed by the ggml authors; the notice is
`LICENSE.LLAMA_CPP` at the module root (the installed SDK carries the same notice through dasLLAMA).
