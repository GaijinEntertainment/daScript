# In-place builds and aliasing

This document follows `ARCHITECTURE_COMMON.md`.

## What the alias pass counts as a read of the target (`ast_derive_alias.cpp`) {#in-place-build-aliases}

A struct, tuple, variant or array literal assigned to an existing target is built in the
target's own storage, one field after another. A call or an invoke that returns by value writes
its result straight into the target. Each saves one copy, and each is wrong when the right side
reads the target after the first write. So `AliasMarker` compares what the two sides read -
`mayReadDestination` for a literal and for an invoke of a block, `callResultAliases` and
`invokeResultAliases` for the rest. When they share a variable, or when either side
dereferences a pointer with `*`, the value is built in a temporary and copied: `alwaysAlias` on
the literal, `cmresAlias` on the call or invoke. Under `options no_aliasing` the same
assignment is a compile error.

A call is compared only when the called function carries neither annotation: `[alias_cmres]`
always builds in a temporary, `[never_alias_cmres]` always builds in place. Of its arguments,
only a reference or a pointer that shares a component type with the result is compared - the
type itself, an array or table element, a struct field, a tuple or variant member, or a
pointee, at any depth, scalars included. A reference or pointer global that shares a component
type with the result is compared too, when the called function, or any function it calls, uses
it. When the shared type is reached through a pointer on either side, the value is always built
in a temporary.

An invoke of a function or a lambda compares every reference or pointer argument, and the
globals used by every function or lambda whose signature matches. In a module, such an invoke
assigned to a global always builds in a temporary. An invoke of a block is compared the way a
literal is: into a plain local the block's body is read for the local, and into any other
target the invoke counts as a read of it.

`SourceCollector` lists the variables an expression reads. It answers two questions:

- **Which storage an expression names** - asked of the target, of a call's argument, and of
  what a second name resolves to. An index, the condition of `?:` and the arguments of a call
  that returns a value are evaluated before the write, so they are left out; so are an invoke
  of a block and the body of a block. A call that returns an iterator passes its argument on,
  because the iterator points into it.
- **Every read** - asked of the right side of a literal, where each field is evaluated after
  the fields before it are written. An index, a condition, the arguments of a value call and
  the body of a block all count. When the target is a global, the globals a called function
  uses, directly or through the functions it calls, count too.

Neither question walks a `typeinfo` operand, a quote, or the initializer block of a struct
literal.

A second name is another variable that reaches the target's storage, and it is resolved to
what it names. A loop variable that is a reference resolves to its loop source. A reference
local resolves to its initializer. The loop source comes from the `for` the pass is walking,
not from `Variable::loop_source`: a direct write to `ExprFor::sources` leaves that weak pointer
on the detached node. A second name is resolved once in an expression, so a
chain of reference locals costs one walk a link.

The pass traces the aliases safe code can make. A route that needs `unsafe` is outside it. A
field or an index of a pointer names only the pointer variable, so a read through it, or a
pointer handed to a call, is not followed to a target whose address was taken. A reference or
an iterator that a function hands out into a global is not traced back to that global. Once
`unsafe` is written, what a pointer or a handed-out reference reaches is the author's to know,
and following it flags every pointer read in code that cannot alias.

Inside that scope one thing stays unseen. A reference argument of the enclosing function
resolves to nothing: the caller can bind it to storage the right side reaches by another
route - another reference argument, a global, or a block argument.

## Which storage an address points into (`ast_allocate_stack.cpp`) {#held-storage}

`HeldStorage` walks a function and reports, for each place that takes an address and for each call
argument, the variables whose storage that expression denotes. The function can belong to a frozen
module that another thread reads, so the walk is a `ConstVisitor`
(`ARCHITECTURE_COMPILE_MODULES.md#compile-workers`). Not every variable an expression names is one:

- A loop variable is an element of the loop's source, so its address is an address in the source.
  `for (x in buf) { p = addr(x) }` holds `buf`. The walk notes the loops it passes instead of
  reading `Variable::loop_source`, which a function from the module cache does not have.
- An expression that is a number, a string or a loaded value denotes no storage. In
  `addr(buf[at[0]])` the index only says which element: `buf` is held and `at` is not.
- A block literal captures by reference, so a block that is held holds every variable its body
  names, one it only reads included.

## A local whose address a call may keep (`ast_allocate_stack.cpp`) {#kept-argument-address}

The stack allocator gives a local's slot to a later local after the last statement that names it
(`localDeaths`). A local of size 0 owns no slot, and another local can have its offset, so its end
frees nothing. A pointer to the local outlives that statement, so a local whose address is taken
keeps its slot to the end of its block. `addr(x)` and a reference to `x` say so in the function
itself. A call does not: `attach(info, x)` passes `x` by reference, and `attach` may store
`addr(x)` in `info`.

So the allocator asks the called function (`KeptArguments`). It reads the body once and notes the
parameters whose address the body takes, directly or through a reference local, and the calls that
pass a parameter on by reference; it follows those calls. A local passed to such a parameter keeps
its slot, whether or not the function stores the address: telling the two apart needs a second
analysis. A wrong yes costs frame: the local's bytes stay taken to the end of its block.

A C++ function, an operator, and a function called through a pointer or a block are not asked. A
pointer one of them keeps to a by-reference argument is good until the statement ends. The same
goes for a block that takes the address of its own parameter, where the function that invokes the
block passes it an element of a local.
