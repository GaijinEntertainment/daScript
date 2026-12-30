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

## The labels of a generator (`ast_generate.cpp`) {#generator-labels}

A flattened generator holds two kinds of labels in one set of numbers: those the program wrote,
and those the compiler makes for the entry, the `yield`s, the loops and the branches. They are
told apart once, when the generator is made (`GeneratorLabels`), because its body then holds
only the program's.
- The compiler's labels start past the largest number the program uses in a label or a `goto`, so
  a missing label stays an error. The entry label is the first of them, and `__yield` starts as
  its number.
- A computed `goto` becomes a test of its value against each label the program wrote in the blocks
  around it, and a panic. So it never reaches a label of the compiler's, nor one of a block that
  flattening moves next to it. Three stay as written: one in a block literal, which reaches only
  the labels of that literal, and one in a `finally` section or of a value that is not an `int`,
  for the error it gets.

## Leaving a loop that yields (`ast_generate.cpp`, `ast_infer_type.cpp`) {#generator-loop-exit}

A loop that yields is flattened into labels, so a jump that leaves it does by hand what a loop does
when it ends. Every jump goes to the label in front of the loop's `finally` section. `continue`
falls through the section into the next pass. `break` sets a flag; the test after the section goes
to the end label, where the iterators are closed, last to first. `return` saves its value, and the
section is followed by the real return. A `goto` to a label outside the loop is a `break` that
remembers its label: it stores the number, and the code after the end label jumps there. A `for`
without a `finally` section sends an outward `goto` through its end label too, because it has
iterators to close. Inner loops are flattened first, so the jump an inner loop ends with is an
outward `goto` of the loop around it.

A `goto` leaves the loop when its label is in one of the blocks around the loop (`labelsInReach`). One
to no label at all stays as written, so the error comes from the statement itself.

A jump out of the `finally` section would enter the section again. Such a loop is not flattened
(`finallyJumpsOut`), and the error its block reports stands. A jump that stays in the section,
such as those a flattened loop leaves there, is no exit.

## The operators of generated code (`ast_generate.cpp`, `ast_infer_type_op.cpp`) {#builtin-operator}

The code the compiler makes uses `!`, `==`, `!=`, `<`, `+`, `&&` and `&&=`: on its own flags, counters
and labels, on the condition of a flattened `if` or `while`, on the pointer a generated finalizer
tests and on the case of a variant. The program may have its own overload of any of these, and that
overload is for the expressions the program wrote. So a node the compiler makes carries
`builtinOperator`, and inference looks its operator up in the builtin module only, where an operator
the program wrote is looked up as `_::`. A clone of the node keeps the flag. The module cache does
not: the operator's function is resolved by then. For a copy or a move the flag is `no_promotion`
(`ARCHITECTURE_INFER.md#assign-operator-lookup`).
