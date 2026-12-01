# Architecture document fixture

Support file for `optimization_auto_inline_functions.das`. Its section exists so that the
`[arch]` citation on a callee in that test resolves under LINT026 (`utils/lint/main.das`) the
way a real citation does - the `_` prefix keeps it out of every tree walk that collects sources.

## A cited callee {#cited-callee}

The section the cited callee answers for.
