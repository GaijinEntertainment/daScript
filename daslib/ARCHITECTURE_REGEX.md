# daslib architecture notes - the regex engine

This document follows `ARCHITECTURE_COMMON.md` (repo root). Companion of `ARCHITECTURE.md` (this
folder), which carries the module list and the numbering; this file holds sec. 23, `regex.das`.

The engine is a backtracking matcher. A pattern compiles to a tree of `ReNode`, and every node
holds a `next` link to what follows it. A node matches its own part and then calls `next`, so a
call answers for the rest of the pattern too: it returns where the whole match ends, or null.

## The chain stops inside a lookahead {#regex-lookahead-chain}

A lookahead leaves `subexpr.next` null on purpose. Its inside is matched on its own, and the
lookahead node then calls its own `next` from where it started. Chaining the inside to the rest
would consume the continuation.

## Literal matchers compare byte by byte {#regex-literal-compare}

The literal matchers compare byte by byte and return on the first mismatch. A fixed-`textLen`
block compare (memcmp) reads past the terminator whenever the terminator falls before the
literal's last byte, which is a tail at least two bytes shorter than the literal.

## A dash in a set {#regex-set-dash}

Inside `[...]` a `-` is a range only between two single characters and a literal anywhere else;
`tests/regex/test_regex_charclass.das` holds the cases. A range out of order (`[z-a]`) and a
range with a class escape at either end (`[\d-x]`) do not compile: a silent empty range or a
silent union hides a typing mistake.

A set written `[^...]` keeps that fact in `ReNode.negative`. Case folding adds the other case of
each letter, and on a negated set it has to fold the positive form: `[^a]` is neither `a` nor `A`.

## Captures {#regex-captures}

Every attempt of the pattern at a position starts with no captures (`re_match_at`). The value of
a group that took no part is `range(-1, -1)` and not `range(0, 0)`, because the second is also an
empty capture at the start of the string.

A group writes its range only after the rest of the pattern matched. A quantifier and a lookahead
are the two nodes that write earlier: a quantifier runs its passes before it knows whether the
rest matches, and a lookahead matches its inside first. So each of them saves the groups inside
it on entry (`re_save_captures`) and puts them back when it fails (`re_restore_captures`); a
negative lookahead puts them back always. `ReNode.captures` is that run of group indices, and
`ReNode.run_captures` is the stack the snapshots sit on, since a node can be entered again while
an outer pass is in progress.

## The order a greedy quantifier gives back in {#regex-greedy-pass-order}

A greedy quantifier first takes as many passes as it can, each one the first end its inside
reaches, and tries the rest of the pattern from there. When the inside has no choice
(`single_path`: no alternation and no quantifier in it) each pass has one end, and giving back
means dropping whole passes, last first.

When the inside has choices, the last pass may end elsewhere, and those other ends come before a
shorter run: `(a+)?a` on `aab` is `aa` with the group holding `a`, not `a` with no group. The
fast path does not know the other ends, so on the first failure it hands over to
`re_quantifier_search`, a depth-first search over passes that tries every end of a pass, best
first, before the rest of the pattern. The search runs passes of frames it later gives up, and
those wrote captures; on success it puts the groups back to the entry snapshot and runs the
passes on its stack again to write theirs (`re_search_captures`).
