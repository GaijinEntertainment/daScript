# A value made in a loop header, a call argument or a move

This document follows `ARCHITECTURE_COMMON.md`.

## A temporary under a loop source (`ast_allocate_stack.cpp`) {#for-source-temporary}

`keys(tab)`, `values(tab)` and every other function marked `[unsafe_outside_of_for]` return an
iterator that points into their argument. When the argument is a value made in place - a
call that returns by value, a literal, an `invoke` - its stack slot belongs to the source
call's own scope, and a scope that ends gives its slots to whatever is allocated next: here the
loop body's locals, while the iterator still reads the slot. Only the interpreter's stack layout
does this: the AOT emitter declares such a value at function scope.

So the stack allocator releases no slot allocated under a loop-source call of such a function
(`holdsLoopSourceTemporaries`); the slots stay taken until the scope around the loop ends. The
source stays in the loop header as written, a const value and a value under a nested call
included.

A generator loop that yields is outside this: `replaceGeneratorFor` rewrites it into plain
statements, and a stack slot does not survive a `yield` in any tier. The next section covers it.

## A temporary under the source of a generator loop that yields (`ast_generate.cpp`) {#generator-for-source-temporary}

A generator's locals are fields of the generator, and its stack frame lasts only from one `yield`
to the next. `replaceGeneratorFor` rewrites a loop whose body yields into plain statements: the
source is evaluated once into a generator variable, and the iterator it holds is read again after
every `yield`. A value made in the loop header - a call that returns by value, a literal, a `?:`
or a `??` that gives a value - lives in the frame, so the iterator would read a frame that is gone.

`GeneratorSourceTemporaries` holds each such value in a generator variable of its own, by move, in
front of the source. It reaches the value through what can pass a pointer on: a field, a variant
`as`, an index, a dereference, the left side of a `??` that gives a reference, a cast, and a call
that returns a reference, a pointer or an iterator. It stops at the first value it holds, and it
enters neither an arm of a `?:`, nor the default of a `??`, nor the body of a block: those are not
evaluated every time, or not in the header's own frame. An iterator is never held itself: the walk
goes through the call that made it.

The held values are evaluated first, in their own order, ahead of whatever else the header
evaluates. So in a call with several arguments, a held argument runs before an earlier argument
that stays in place.

A call that returns a reference is not a value made in place, so it is never moved: the loop reads
the owner's storage, and the owner keeps its contents.

A const value cannot be moved. A loop over one is a compile error here (30941), where a loop that
does not yield accepts it.

The rewritten source is no longer a loop source, and the loop-source flag does not survive the
clones the generator lowering makes. So a source that calls an `[unsafe_outside_of_for]` function,
such as `keys(tab)`, is marked `alwaysSafe` (`isSafeOnlyAsLoopSource`), like the generated `each`
call beside it: it needs no `unsafe`, as in the loop header it came from. The mark covers that one
call and not its arguments.

## An array literal as a loop source (`ast_infer_type.cpp`) {#stack-loop-literal}

`for (x in [a, b, c])` iterates a fixed array on the stack. A gen2 array literal is
`to_array_move` over a make-array node built on the heap; where one is a loop source that
`stackLoopLiteral` accepts, inference (`visitForSource`) drops the call and leaves the node,
which then builds `T[N]` as `fixed_array(a, b, c)` does. No policy asks for it: the literal is
a temporary nothing else names, so it cannot outlive the loop. It stays a heap array when its elements own heap, which a stack
array has no collect to free, and past 1024 bytes, which would otherwise come out of the
function's stack. A generator takes the same rewrite, and the lowering of a loop that yields
keeps the fixed array in the generator's frame. The test lives in `ast_inscope_pod.cpp`; the
inliner asks it of a literal argument too (`ARCHITECTURE_INLINE.md#inline-loop-source-argument`).

## A move that frees what its target held (`ast_infer_type_op.cpp`) {#move-collect}

Under `force_inscope_pod` a move onto a value that owns heap becomes a block: a reference is bound
to the target, the right side goes into a local, the target is collected and zeroed, and the local
is moved onto the target. The collect comes after the right side because the right side can read
the target or a part of it - by name, through a reference, a block or a global. The target is
resolved before the right side, as in a plain move of a call's result: an index out of range panics
with the source still whole and no value without an owner. A locked target panics later, in the
collect, and the value in the local is lost; a plain move onto a locked target loses it too. The
local is empty after the move, so it takes no collect of its own; it costs the size of the type on
the stack.

In a generator the local becomes a field of the capture, and `replaceGeneratorLet`
(`ast_generate.cpp`) stores into that field with a move that carries `podDelete`, so the store is
not rewritten again.

## A stack array literal under a call argument (`ast_inscope_pod.cpp`, `ast_allocate_stack.cpp`) {#stack-array-argument}

Under `force_inscope_pod` an array literal that binds to a constant `array<T>` parameter is built
as a fixed array on the stack and not on the heap (`PodVisitor`). The parameter needs an
`array<T>`, so the literal goes through `to_array_temp` (`daslib/builtin.das`, repo root), which
returns an array header that points into the fixed array and allocates nothing.

`PodVisitor` takes a literal only when each of these holds:

- its elements own no heap - a collect would have freed them, and a stack array has no collect;
- the parameter is declared an `array<T>` and is constant, so the callee cannot resize or move
  the array;
- the callee's result cannot hold the array: it is no reference, pointer, iterator, lambda or
  block, and it holds none of them - a result that owns heap other than an array or a table of
  plain values is refused whole;
- the function is not a generator, whose frame does not last across a `yield`, and not a
  generated function other than a lambda or a local function;
- its module, and the module of the generic it was instanced from, allow in-scope POD.

The rewrite adds no collect, so a function with `unsafe` or `try`/`recover` takes it. The check
reads the callee's signature only: a callee that stores the array through `unsafe`, or a C++
builtin that keeps its argument, is outside what it sees.

The header points into the fixed array, which sits in an argument slot of the `to_array_temp`
call, and the outer call reads it after that call has returned. The next section says how that slot
stays taken.

The inliner turns a header into a local in two places: an argument of the call it splices, which
has no outer call left, and an argument that must run before a spliced sibling. The literal then
gets a local of its own in front of the header's (`moveLiteralToTemp`, `ast_inline.cpp`), and the header
points into a variable that lives as long as it does.

## A call whose result refers to its argument (`ast_allocate_stack.cpp`) {#argument-result-reference}

A value made in place as an argument - a call that returns by value, a literal, an `invoke` - gets a
stack slot in the scope of the call it is passed to, and a scope that ends gives its slots to
whatever is allocated next. A call that returns a reference can hand its argument back, and the slot
is then read after that scope has ended. In `f(<- g(x), h(y))` the `<-` is a call of
`consume_argument` (`daslib/builtin.das`, repo root), which returns a reference to its argument: the
result of `g` sits in a slot of that call, and the next allocation is the result of `h`. A function,
an operator or a block of the user's own that returns a reference does the same, and where a local
is bound to that reference the next allocation is the local declared after it. Only the
interpreter's stack layout does this: the AOT emitter and the JIT give every such value storage of
its own.

So a scope keeps its slots when it ends if it belongs to a call, an operator or an `invoke` whose
result is a reference, or to `to_array_temp`, whose result is an array header that points into its
argument (`holdsArgumentStorage`). The slots stay taken until the scope around the call ends. A
scope inside it still gives up its own slots: in `f(<- g(k(x)), h(y))` the result of `k` is dead once
`g` has returned by value, so `h` takes its slot.

The check reads the declared result only. A result that carries an address the callee took with
`addr` - a pointer, or a structure that holds one - is outside what it sees.
