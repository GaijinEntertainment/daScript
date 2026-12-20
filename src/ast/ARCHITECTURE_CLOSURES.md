# Closure blocks and the literals made from them

This document follows `ARCHITECTURE_COMMON.md` (repo root).

## A lambda or function literal waits for its variables (`ast_generate.cpp`) {#literal-waits-for-variables}

Inference turns a lambda literal or a `@@` function literal into a function of its own, and
that function then infers apart from the code around the literal. It does so on the first
pass where the literal's block is ready: `isFullyInferredBlock` finds no type in it that is
`auto` or an alias, and no variable without a type.

The second test is for code a macro pastes into the literal. A call macro inside the literal
expands during the pass, and inference reads the pasted code only on the next one. A literal
cut out between the two takes that code along, and a name the code reads from the scope
around the literal - a name an outer `apply` binds, say - is out of reach in the new
function. A variable with no type is code inference has not read yet, so the literal stays
in place for one more pass. `apply` (`daslib/apply.das`, repo root) pastes closure blocks,
whose own type is unknown for a pass, so the first test already holds the literal;
`apply_inline` pastes plain blocks and needs the second.

## An empty closure block in a statement list (`ast_block_folding.cpp`) {#empty-closure-statement}

Block folding merges a plain nested block into its parent. It keeps a closure block as a
statement of its own, because a closure block has its own arguments and its own `return`.

A macro can paste closure blocks into a statement list: `apply` pastes one copy of its block
per field, and a `static_if` in the block can leave a copy with no statement. Folding drops a
closure block that has no statement, no `finally` section and no annotation data: the same
test by which simulation makes a node that does nothing. A kept one is such a node, one per
field in every function that walks the fields. An annotation that carries no data, such as
`[unused_argument]`, does not keep the block.
