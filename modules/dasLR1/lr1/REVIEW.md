# dasLR1 Engine Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture doc:
`../ARCHITECTURE.md`.

**A diff that adds code to `json_schema.das` that is not part of its port of llama.cpp's
`json-schema-to-grammar` converter is a defect** - put it in a file with no raised limit
(`../ARCHITECTURE.md#ported-converter`).

**A diff that makes a public `lr_*` function admit a byte, a declared terminal, or the end of input that no
stack of the state it answers for - the live stacks, or a probe's overlays - carries through its reduces to
a shift of that byte's class or that terminal (for the end of input, the accept action) is a defect** -
refuse it: a sampler never undoes an emitted prefix (`../ARCHITECTURE.md#viable-prefix`).

**A diff that makes a public `lr_*` function admit a byte on a grammar over declared terminals
(`Grammar.term_names` is not empty), or a terminal id on a grammar over bytes or outside
`0 .. length(term_names) - 1`, is a defect** - refuse it before any table lookup: a column taken from the
wrong alphabet, or from past the row, holds another terminal's answer (`../ARCHITECTURE.md#declared-terminals`).

**A diff that makes `frontier_step`, or any function reached through its calls, take `LrStack.stacks` or
`LrStack.prefix_hashes` as `var`, or copy either or any stack or hash row in them, is a defect** - read the
live stacks; work on a copy of an entry's own states and append the result as a new `LrOverlays` entry,
and leave the stacks to `commit` (`../ARCHITECTURE.md#overlay`).

**A diff that drops an `LrOverlays` entry as a duplicate of another on equal `overlay_hash` values without
comparing their states with `overlays_equal` is a defect** - two different stacks can share a hash, and
dropping one loses a reading of the input (`../ARCHITECTURE.md#overlay`).
