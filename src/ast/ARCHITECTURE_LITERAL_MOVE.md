# A literal or comprehension element that moves its source

This document follows `ARCHITECTURE_COMMON.md`.

## An element that moves a named value (`ast_infer_type_helper.cpp`, `ast_infer_type_make.cpp`) {#literal-element-move}

An array, fixed-array or tuple literal builds each element in place, and so does the `push` or
`emplace` a comprehension lowers to. An element whose type cannot be copied is moved in, which
empties its source. A table literal is an array literal of key-value tuples, so its values follow
the tuple rule.

An array comprehension whose element is a temporary string, structure or container that can be cloned
builds an array of the regular element type, and the element goes in with `push_clone`
(`generateComprehension`). Every other element goes in as before: a number has no `#` to lose, a
temporary pointer stays a temporary element because its clone copies the address, and a lambda cannot
be cloned. An element written `<- x` is not cloned either: the move is what was asked, and out of a
temporary it is refused. An element that is a tuple literal - the `k => v` of a table comprehension
included - is not temporary itself, and a tuple with a temporary member has no clone into a regular
one. So the lowering marks each member the tuple holds as a temporary as if it were written
`name := x`, nested tuple literals included, and the tuple clones it (`cloneTemporaryTupleMembers`).
A member a typed tuple already made regular, a pointer and a member written `<- x` are left alone.
The element of a set comprehension is cloned as an array element is. The lowering names
`builtin::push`, `builtin::emplace` and `builtin::push_clone`, so an overload of those names in the
program does not take the call.

`needsExplicitMove` reports such an element unless it is a temporary; an element a comprehension
clones is not asked (`comprehensionClonesElement`). A variable, a field, an
index, a dereference and a call that returns a reference are all reported; so is a field or an
index of a temporary. The element is an error at
`visitMakeArrayIndex`, `visitMakeTupleIndex` and the `visit` of an array or table comprehension,
each naming `<-`.
A temporary element is not reported (`isTemporaryElement`, `ast_effects.cpp`): what
`isMovableTemporary` accepts - a literal, a lambda or block, a `new`, a call or invoke that
returns by value - and a `? :` whose two arms are both temporary. The inliner asks the same
question, looking through casts, before it binds an argument that cannot be copied to a temporary
by move: any other argument may be storage the caller keeps, and the move would empty it.
`<- x` is not reported either: the move is written. In an element list, a
`k => <- v` pair and the element of an array or table comprehension the parser lowers it to a
call of
`builtin::consume_argument`, which `isConsumeArgumentCall` names. A `generated` element is
reported like any other: `force_generated` marks a macro's whole emission, the user's own
expressions spliced into it included.

The iterator form, `[iterator for (...); x]`, moves nothing and is not checked. Its generator
takes the element's type as written (`generateComprehensionIterator`, `ast_generate.cpp`): an
element that is a reference yields references, and only a value that cannot be copied - a
temporary - is yielded by move. The grammar takes no `<-` there.

A named tuple field keeps its value as written: `name <- v` and `name := v` set `userSaidMove`
and `userSaidClone` on the value (`ast_namedTupleValue`), and nothing wraps it. A macro that
takes a named tuple as its arguments reads the same values with either operator. A visitor can
replace the value - inference replaces a destructured variable with a field read - so
`ExprMakeTuple::visit` (`ast.cpp`) carries the two flags over to whatever stands in the element.
Both AST printers (`ast_print.cpp`, `daslib/ast_print.das`) print a `userSaidMove` element as
`<- v`, so printed source still says the move. A tuple that
reaches inference is not reported for a `userSaidMove` value, and a `userSaidClone` value becomes
a call of `clone_to_move` there, whatever its type - as a struct field written `:=` does - so a
type with its own `clone` runs it.

`relaxed_literal_move` (policy and option, off by default) turns the report off, and an element
that names a non-copyable value moves with no `<-`. `<-` moves and `:=` clones under either
setting. A struct or variant field has its own check at its own site: `=` on a type that cannot
be copied is an error there unless `canRelaxAssign` accepts the value.

## `<-` on a value that can be copied (`ast_infer_type_helper.cpp`) {#copyable-move}

`<-` empties its source whatever the type. A literal element and a `return` are written by code
that picks copy or move from the type, and the tiers disagree on a `return`: the interpreter
copies a structure and empties a string, the JIT moves a structure and keeps a string, AOT
empties both. So inference turns the written move into a call every tier already runs: the
source becomes the argument of `builtin::move_to_local`, which moves it into a local and returns
that local by value. No tier reads the `<-`.

`moveCopyableElement` does it for an element: a call of `consume_argument` whose argument can be
copied has that argument rewrapped, and a named tuple value with `userSaidMove` is wrapped as it
stands. The array, fixed-array and tuple element visits and the visit of an array or table
comprehension call it before anything else reads the element. A named tuple value that is a
constant is an error; the positional forms report the same source through `consume_argument`,
which takes a writable reference. A temporary has nothing that outlives it, so it is not wrapped,
and one written under `<-` stands in the element by itself. `isNamedSource` tells the two apart:
it accepts an expression that `isTemporaryElement` does not, and whose type is a reference or a
reference type - a structure, a tuple, a variant, a fixed array. Neither flag decides alone: a
variable of a reference type carries no reference flag when it is an argument, and a literal of
one carries the flag. An `ExprCall` that has a type from an earlier pass and no function yet
(`isUnresolvedCall`) is neither: both rewrites wait for the pass that resolves it. A `? :` is
not such a call - it never has a function - and one over two named sources is a named source.

`moveCopyableReturn` does it for `return <- x` when the result is a value and `x` is a named
source that can be copied and is not a constant. The statement then returns the call's result
and its `<-` is dropped, because a call result of a workhorse type is a constant. Two sources are
left as written:

- the returning scope's own local, or a field of it, which dies with the call - the copy out of
  it is the move. Own means a variable that is not a reference variable and sits in
  `local` at or after the scope's first slot: slot 0 for a function, the `blockFirstLocal` entry for
  a block, which records `local.size()` when the block entered `blocks`. A block returning a
  local of the enclosing function wraps it, since that local outlives the block. A field read
  through a pointer is not a field of the local;
- from a function, a type every tier already empties: a pointer, a lambda, and any other type
  that is neither a reference type nor a workhorse type. A block return reads its value before
  any tier sees the `<-`, so a block wraps those too.

A call argument is not a move: `f(<- x)` passes `x` through `consume_argument` as a reference,
and `x` is emptied only if `f` consumes it.

## A call that takes a heap literal (`ast_inline.cpp`) {#heap-literal-argument}

`[a, b]` that becomes an `array<T>` is the call `to_array_move`, and a table literal is the call
`to_table_move`, over an `ExprMakeArray` with `makeArrayOnHeap`. Such a literal gets a stack slot
for the array's header, and its elements go into the heap buffer the header points to. That holds
for a literal in an argument. As the initializer of a local, which is what a splice would make
of the argument, a literal writes its elements into the local itself, over the header. So the
inliner leaves a call that takes one alone (`passesHeapLiteral`). Other passes know the literal by
the name of its call: `stackLoopLiteral` (`ARCHITECTURE_LOOP_SOURCE.md#stack-loop-literal`) looks
for an instance of `to_array_move`.

## What a literal does besides building a value {#literal-effects}

A literal writes storage outside itself in three ways: an element moves out of a place, which
empties the place; the constructor of a struct literal runs field initializers with an effect; and
the block after a struct literal runs. `literalHasEffects` answers for all three. Constant folding
asks it (`NoSideEffectVisitor`), so an unused literal, or an unused call that takes one, stays
when it has an effect.

A place is an expression whose type is a reference, or a chain of casts over a variable
(`isPlace`). The second half is needed for a parameter of a reference type: its type does not
carry the reference flag, and a cast copies the flag it finds.

The inliner asks it as well (`ARCHITECTURE_INLINE.md#inline-statement-order`), about what the
literal does before the element that holds a call: the walk ends at `before`.
