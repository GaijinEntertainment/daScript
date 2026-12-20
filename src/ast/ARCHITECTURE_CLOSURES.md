# Closure blocks and the literals made from them

This document follows `ARCHITECTURE_COMMON.md` (repo root).

## An empty closure block in a statement list (`ast_block_folding.cpp`) {#empty-closure-statement}

Block folding merges a plain nested block into its parent. It keeps a closure block as a
statement of its own, because a closure block has its own arguments and its own `return`.

A macro can paste closure blocks into a statement list: `apply` pastes one copy of its block
per field, and a `static_if` in the block can leave a copy with no statement. Folding drops a
closure block that has no statement, no `finally` section and no annotation data: the same
test by which simulation makes a node that does nothing. A kept one is such a node, one per
field in every function that walks the fields. An annotation that carries no data, such as
`[unused_argument]`, does not keep the block.
