# tests/flatten

Tests for `daslib/flatten` - the `[flatten]` macro that rewrites a function into a
branchless, call-free **twin** (`<name>_flat`) for GPU-shader-emulator backends that
have no call primitive and no dynamic branch.

## Files

- `test_flatten_differential.das` - **differential equivalence**. Each `[flatten]` function is
  run against its generated `<name>_flat` twin over an input grid; the flattened twin
  must compute identical results. Covers: tail return, early-return guards, nested
  if/else, local mutation, transitive inlining (`a->b->c`), nested-expression call-lifting,
  and whitelisted builtins, plus unrolled loops, break/continue and the cross-module API.
- `uncategorized_no_aot.das` - **supported-subset boundaries**. Compiles each `_err_*.das`
  fixture and asserts the specific loud `flatten:` error fires (recursion, loops,
  non-whitelisted builtin, try / goto / finally / invoke) rather than silently emitting wrong output.
- `_err_*.das` - compile-failure fixtures (the `_` prefix keeps the runner from executing
  them as standalone tests).

## Caveat: the interpreter cannot see the GPU hazard

daslang's ternary `cond ? a : b` **short-circuits** (it lowers to a real runtime branch,
`SimNode_IfThenElse`). So the differential tests prove *logical equivalence* only - they
do **not** exercise the branchless "both arms always execute" behavior of a real PS2.0-class
backend, where a predicated `arr[i]` / division on the dead path still executes.
In daslang the twin never computes a skipped index or integer division, and
`test_flatten_skipped_panics` checks that.

The hazard on such a backend is held off by the **builtin whitelist** (only pure, branch-safe builtins may
survive into flattened output); a guard such as `live ? x / y : 0` is still a select there. The
differential tests do not cover hardware safety, by construction.
