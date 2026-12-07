# Generator lowering

This document follows `ARCHITECTURE_COMMON.md` (repo root).

## An `unsafe` block in a generator (`ast_infer_type.cpp`) {#generator-unsafe-block}

A generator body is lowered in place during inference: a local moves into the generator's
struct only once it is a statement of the body's own block, and a `yield` leaves a resume
label that the entry `goto` reaches only at that level. Nested blocks get there because
inference collapses them into their parent, pass by pass.

`unsafe { }` is a wrapper around a block, not a block, and collapse does not see through it.
Left in place, a local declared inside stays a stack local across a `yield`, and a `yield`
inside leaves its label where the entry `goto` cannot reach. So inference replaces a
statement-position `unsafe { }` in a generator with its block and sets
`Function::unsafeGenerator`; every later pass visits that function with unsafe allowed. The
price is the scope: once a generator has one `unsafe` block, its whole body is unsafe-permitted.
An expression-position `unsafe(...)` stays as written.

## A `yield` the generator can't resume (`ast_infer_type.cpp`) {#generator-unresumable-yield}

The entry `goto` reaches a resume label only in the generator's top block. Loops, `if` arms
without a `finally` section, statement-position `unsafe { }` and `with (x) { }` without a
`finally` section, and plain nested blocks get their labels there (by unwrapping, flattening
or collapse), also with optimizations off. `with` reports the eval flags of its body, so a
loop or an `if` around it sees the `yield`. A loop body's `finally` goes into the flat label
list too. Other shapes keep their own block, where the entry `goto` cannot reach the label,
so inference reports them:
- an `if`/`else` arm with its own `finally` section: `invalid_finally_in_generator_if`;
- a `try` or `recover` arm: `cant_yield_in_try_recover` at each such `yield` (an `await` of
  `async_boost` is one);
- any other non-closure block with a `finally` section - a nested block, or the body of
  `unsafe` or `with`: `cant_yield_in_block_finally` at the block. The generated
  `with (__this)` that holds the generator body is not checked: the `finally` section of a
  generator body is its finalizer, not a block that keeps a label;
- `with (module foo) { }` with optimizations off: `cant_yield_in_module_with`. Its body
  resolves names through the module scope on every pass, so inference cannot flatten it;
  only block folding removes it, after inference.
