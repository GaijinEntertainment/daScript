# Declared side effects and the optimizer

This document follows `ARCHITECTURE_COMMON.md`.

## The observable-effects mask {#observable-effects}

`OBSERVABLE_EFFECTS` (`ast.cpp`) is the set of `SideEffects` bits that make a call do something
besides compute its result: `userScenario`, `modifyExternal` (which is also `accessExternal`),
`modifyArgument`, `accessGlobal`, `invoke` and `captureString`. The `unsafe` bit is not in it:
`setSideEffects` moves it to `unsafeOperation`, and an unsafe call writes nothing by being unsafe.
A pass reads it through `Function::hasObservableEffects` (or `observableEffects` when it needs the
bits), never `sideEffectFlags` itself, so a bit added to `SideEffects` that is not an observable
effect does not silently turn every pure check off. `[no_capture_string]` on a function clears
its inferred `captureString` bit (`ast_unused.cpp`), so every consumer below then reads a function
that carries it wrongly as one that keeps no string.

`accessGlobal` also marks a function whose value depends on the process it runs in: one that
takes a function's address (`@@fn`), or `reinterpret`s a pointer, function, lambda, block or
string to a type that is none of those. An address is the compiler's while folding and the
program's at run time, so a folded one would put the wrong value, and a different AOT hash per
generation, into the program.

Every consumer below needs the whole mask; none of them is safe with any one of its bits set:

- **Dropping an evaluation** - `noSideEffects` on `ExprOp1`, `ExprOp2` and `ExprCall`, and `isNop`
  (`ast_const_folding.cpp`). Each bit is an effect the dropped call would have had. `accessGlobal`
  does not split reads from writes, so a call that only reads a global is kept too. The one
  exception is local: a call whose only effect is `modifyArgument` and whose every argument is a
  make-local temporary writes only memory the expression itself builds, so `ExprCall` marks it
  free of side effects at that site.
- **Running a call at compile time** - `isConstExprFunc`, the constant arms of the `ExprOp1`,
  `ExprOp2` and `ExprCall` folds, and the folding of a das function with constant arguments. An
  external write would happen during compilation and never at run time; an external or global read
  sees the compiler's state, not the program's; an `invoke` runs code the fold cannot see; a
  captured string points into the folding context's heap, which dies with the fold; and with
  constant arguments the only memory a `modifyArgument` builtin can write is a temporary or null.
- **Rewriting an operator** - the operator lookup that builds a new node (`findBuiltinOperator`),
  the involution and comparison folds, the splat fold and reassociation. These create, merge or
  reorder evaluations of the operator, so any effect it has would run a different number of times.
- **Escape analysis** - `isArgEscapeNeutral` (`ast_escape_analysis.cpp`). A builtin with any of the
  bits can store the argument's address: through external state, through another argument, through
  a global, through an invoked block, or by capturing the string.
- **Lint and registration** - the "top level no side effect operation" error (`ast_lint.cpp`), the
  `addFunction` checks for a builtin that returns nothing and does nothing and for a
  `modifyArgument` builtin with no writable argument (`ast_module.cpp`), and the `[nosideeffects]`
  marker of the AST printer (`ast_print.cpp`).

The inliner (`isReorderSafe`, `calleeWriteFree`) reads the whole mask too. CSE and the bound check
elision read it minus `CSE_TRANSPARENT_CALL_EFFECTS` (`mayWriteUnseenMemory`): each stamps an
argument write at the call, and a captured string writes no memory they track.

`SideEffects::mayRaise` is outside the mask: a call that can raise is still pure for folding,
rewriting, escape analysis and the lint, and `10 / 2` still folds at compile time while `10 / 0` is
left to raise at run time. A builtin declares the bit in its binding (integer `/` and `%`, `panic`,
the string conversions and character reads). A das function gets it the way it gets every other
inferred bit: `getSideEffects` (`ast_unused.cpp`) sets it from the function's own nodes and ORs it
in from every callee. A callee still being analyzed - a call cycle - counts as raising, since an
unreported raise would be dropped.
The walk reads a callee still being analyzed with only the bits it has so far, so after it
`closeCallCycles` ORs every callee's bits (minus `modifyArgument`) into its callers until nothing
changes: a function in a call cycle carries every bit any member of the cycle has, and a global
read two calls around a cycle still keeps a constant-argument call from folding.

`NoSideEffectVisitor` (`ast_const_folding.cpp`) sets `Expression::mayRaise` beside `noSideEffects`,
for the whole subtree: `a[10] + 1` raises although its root does not, and a call or an operator
raises when its function does. A node built after the walk has `mayRaise` clear, but also
`noSideEffects`, so it is never dropped before the next walk computes it. An `ExprMakeBlock` does not raise: making a block runs
none of its body, and whatever the body raises surfaces where the block is invoked.

Both visitors take the node rule from `nodeRaises` and the call rule from `callRaises`
(`ast_effects.cpp`). `ExprAt` raises unless its bound check is gone (`noBoundCheck`); `ExprPtr2Ref`
and an `ExprField` through a pointer raise unless the dereference is unchecked (`unsafeDeref`, where
a null pointer is undefined behavior, not a raise); an `ExprNullCoalescing` is an `ExprPtr2Ref` too
and does not raise, since null gives the default; `ExprAsVariant`, `ExprAssert` and an `ExprInvoke`
(its target is unknown) always raise. A pass that deletes
an evaluation asks through `droppable`, which wants `noSideEffects` and no `mayRaise` together. The
inliner asks about an evaluation it moves (`evaluationMayRaise`, `ast_inline.cpp`): the flags are
stale while it runs, so it walks the expression with the same two rules. It walks into a block
literal too, which costs at most one more local. CSE does not ask: it reuses the first evaluation,
which still raises.

## An unchecked caller covers what is spliced into it {#unchecked-splices}

`hint(unsafe_range_check)` gives up a function's bounds and null checks, `[unsafe_deref]` its null
checks, and both speak for the function as it is after inlining: the body of an `[inline]` callee
runs in the caller with the caller's checks. The inliner copies a node with the flags its own
function gave it, so `markUncheckedAccess` (`ast_bound_check_elision.cpp`) runs after the inliner
and sets `noBoundCheck` and `unsafeDeref` on the nodes of such a function. The backends differ in
what they read - the interpreter and AOT the node, the LLVM JIT the function or the node, dasAsm
the function - and for a null check the pass makes the two say the same.

The null marks reach into the function's block literals, which run on its frame, as inference
does for the nodes the author wrote there; the bounds marks stop at a block literal.

## Hints on the two sides of a call {#hints-across-a-splice}

A hint speaks for a whole function: `unsafe_range_check` drops its checks, `hot` and the other
flags become attributes of its compiled form. A spliced body takes the hints of the caller, so
the heuristic tier splices a plain call when the caller and the callee carry the same ones, and
leaves the call when a hint is on one side only (`hintMissingFrom`, `ast_effects.cpp`). A hint
counts when it is a flag that is on. `alwaysinline` is left out: it speaks about the call. A hint
that names a parameter (`noalias = p`) is no flag, and a spliced body has no parameters.

A call that passes a block literal compares the callee's hints against the caller's, and of the
caller's own only `unsafe_range_check`. The splice is what removes the invoke, so a hint that asks
for speed (`hot`) does not stop it; but a walker without `unsafe_range_check` relies on its checks,
and the caller speaks for its own indexes only. `hint(noinline)` on the callee keeps the call
whatever the caller carries. An `[inline]` call compares nothing: it is the author's order.

Two hints are compared for every best-effort call, one that passes a block literal included, and
only when the callee does what they speak about (`annotationOnOneSide`, `ast_inline.cpp`).
`unsafe_division_check` must be on both sides or on neither when the callee has a checked division
(`isCheckedDivision`): an integer `/` or `%` whose divisor is no literal, or the literal 0 or -1.
`vec3_ldu` must say the same on both sides when the callee reads a 3-component vector from memory
(`isVec3InMemory`). It is compared as on, off or absent, because `options _jit_vec3_ldu` decides
for a function that does not say.

A `[try_inline]` call compares what removes checks, in both directions: `hint(unsafe_range_check)`
and `[unsafe_deref]` must be on both sides or on neither (`annotationOnOneSide`, `ast_inline.cpp`). A body
that indexes nothing and reads nothing through a pointer has no check to lose, so it splices
whatever the two carry. `[unsafe_deref]` on the callee, an annotation the heuristic tier stops at,
is therefore no obstacle here. `hint(strict_aliasing)` and `hint(no_strict_aliasing)` are compared
whatever the body does: they say what a back end may assume about the memory a function reads. The
flags that ask for speed are not compared: the author asked for the splice.

## A caller that can collect the heap {#collecting-caller}

A compiled function that can reach a heap collection must hold nothing the collector walks:
the collector sees the frames of the interpreter, not the native ones. AOT and the JIT prove it
from the function's named locals (`collect_carrier_violation`, `daslib/ast_boost.das`) and refuse
the function when the proof fails. A spliced call leaves its arguments in locals of the caller, so
`g_names |> push("day {n}")` would make a function that passes the proof fail it. The heuristic
tier therefore leaves the plain calls of such a caller (`needCallerStackFrame`) alone, two kinds
excepted. A call that passes a block literal still splices: the invoke it removes is an edge the
proof cannot see through. So does a call with an argument that can itself reach a collection
(`argumentMayCollect`): in `pick("kept {n}", collect_and_tail())` the first string is an evaluated
argument while the second runs, which no collector sees, and the splice puts it in a local.

## A splice beside a `finally` {#held-frame-slots}

The stack allocator gives the slot of a dead local to a later one, so a caller pays for the largest
of the bodies spliced into it, not for their sum. Under a block with a `finally` it keeps every slot
apart, because that section may run before a later local is initialized. There each splice adds its
locals to the frame for good. A `defer` makes such a block, and so does the collect
`force_inscope_pod` puts at the end of a scope: under that policy a chain of macro functions fills
most of the 16 KB stack a macro runs on before anything is spliced.

So there the automatic tier takes small bodies only. `InlineCollect` marks a call it finds under a
`finally` and adds up the slots of the locals earlier splices left there (`nodeSlotBytes`).
`fitsHeldFrame` adds what this splice would bring - the locals of the body and of its arguments, the
result, the return flag, the values the statement computes before the call with the arrays of the
stack literals among them, and the local that takes a rewritten `a && f()` - and leaves the call in
place when the sum passes `AUTO_INLINE_HELD_BYTES`.
A body grafted as an expression brings none. An `[inline]` call always splices, and so does the
only invoke of a block literal, whose locals are in the caller's frame already. A literal invoked
from several places is copied into each, so there every invoke brings the literal's locals.

A block literal passed to the call lowers what the splice brings, to zero at the least: its own slot
goes away. So a call like `get(tab, "k{i}") $(v) { ... }` brings nothing and splices whatever the
frame holds. It has to: a callee that invokes a block may reach another string builder, so a key
given to the call would be built on the string heap and not in the temporary buffer.

## Loops that may not end {#loops-that-may-not-end}

A loop that never ends runs forever, whether or not its body has a side effect: the interpreter
runs it, and the JIT puts no `mustprogress` on a loop, so LLVM may not assume it ends. A function
under `[hint(mustprogress)]` is the author's own promise that its loops end.

`SideEffects::mayNotEnd` marks a function that holds a loop nobody counted: a `while`, a `goto`,
or a `for` with a source that is not a range, an array, a fixed array or the `keys` or `values`
of a table (`nodeMayNotEnd`, `ast_effects.cpp`). `getSideEffects` sets it from the function's own
nodes and takes it from every callee, as it does `mayRaise`, and clears it at the start of every
walk, so a loop the optimizer removed leaves no mark. The bit is outside the observable-effects
mask, so such a function still folds and still rewrites. `NoSideEffectVisitor` sets
`Expression::mayRaise` on a call to it (`callCompletes`), so `droppable` refuses the call:
deleting it would let the program run past a loop that does not end. The JIT gives a call
`willreturn` only when the callee's `sideEffectFlags` are all clear, so the bit takes that away
too.

## The folding loop budget {#folding-loop-budget}

A fold runs its callee to the end, so a callee that does not end would hang the compiler. The
folding simulate wraps every `goto`, and the condition of every `while`, in a
`SimNode_FoldingTick` (`sv_foldingTick`, `ast_simulate.cpp`), which takes one unit from a
per-thread budget each time it runs. `FoldingVisitor::eval` arms the budget with `FOLDING_LOOP_BUDGET` before each
evaluation. A fold that has spent it raises on every later tick, so a callee that catches the
raise cannot loop on; the fold fails like any raise, and the call is left for run time. The
budget counts passes, not time, so the folded program does not depend on the machine. A `for`
gets no tick: one over a range, an array or a fixed array ends, and one over an iterator is not
folded, since making the iterator is an observable effect. No node outside the folding simulate
changes, so a run pays nothing.

## Which variables have their address used (`TrackVariableFlags`, `ast_unused.cpp`) {#variable-address-uses}

`Variable::access_addr` is set when some use of the variable needs it to be in memory. A use
needs no memory when it is in place: a value read (`r2v` on the `ExprVar`, or an `ExprRef2Value`
over it), either side of an `ExprCopy`, the left side of an `ExprMove`, the initializer of a
variable that is neither a reference nor initialized by move, or the operand a policy-based
`ExprOp1` or the left operand a policy-based `ExprOp2` works on (`++`, `+=` and the like on a
base type), or the pointer a pointer-arithmetic builtin moves (`p += n`, `p++`, which are calls
of `i_das_ptr_set_add`, `i_das_ptr_inc` and their kin), or the vector of an `ExprSwizzle` that
is only read (`v.x`, `v.zyx` as values; `v.x = 1` writes through the swizzle and is not).
Every other use sets the flag - an argument a function takes by reference, the initializer of a
reference variable, `addr`, a field or an element of it, the right side of a move - and so does any use
inside a block, or a `try` or `recover` section, the variable was not declared in: a block
reaches it through the frame, and a panic restores the registers a `try` began with. A use
counts as in place only when it is an operand its own parent named: the visitor pushes those
operands when it enters the parent and pops them on the way out, so the answer does not depend on
the order the parent visits its operands in. A variable whose flag is clear can live in a
register for its whole scope; the flag says nothing about its type.

## Sinking a pure local into the branch that reads it {#sink-pure-let}

`optimizationSink` (`ast_sink.cpp`) moves a `let` of one variable into the `if` right after it, when
that `if` reads the variable in one arm only and nothing after the `if` reads it. The local is then
computed only on the path that uses it. The common case is an inlined check: the inliner binds the
message argument to a local ahead of the body's `if`, so a check that passes still builds its
message; once sunk, it builds it only when it fails.

Moving an evaluation later, and onto one path, is the same question as deleting it on the others, so
the pass asks `droppable` of the initializer: no side effect, and no raise, since a raise that
happens today on every path must not vanish on the paths that no longer evaluate it. The `if`
condition must be `droppable` too: the initializer now runs after it, and a condition that writes
what the initializer reads would change its value. A reference local, an `inscope` or collected
local (its cleanup sits in the block's final list) and a move out of storage (the move zeroes the
source at a different time) stay where they are. No arm can declare the moved local's name: infer
refuses a local that shadows another, and the optimizer's own locals carry unique names. `options
disable_sink` turns the pass off.

The pass is one visitor. A block's pre-visit finds its let-if pairs and registers each `if`'s arms,
which are blocks themselves; the walk counts every use of a candidate's variable, and the uses inside
each of its arms; and the block's post-visit moves a let whose uses all sit in one arm - none in the
condition, the other arm or after the `if`. A local lives in its own block, so by the post-visit
every use of it has been counted. It runs no side-effect walk of its own: it
reads the flags that walk left at the start of dead-store elimination, the pass right before it.
A node built since then is never `droppable`, so a stale flag can only keep a let in place.

## Forwarding a pure local read once {#forward-read-once-let}

The sink visitor also replaces the single read of a local with the local's initializer and drops
the `let`, when the read is in the statement right after it: `let t = a * 3; g += t` becomes
`g += a * 3`. The store into the local and its stack slot are gone. A spliced body leaves many
such locals: an argument bound to a local, a result read once.

`forwardableLet` asks what the sink asks of the `let` - one variable, no reference, no cleanup,
a `droppable` initializer - and also that the initializer is neither a move nor a clone and is a
value of the local's own type. The variable is read once in the whole function, as a value.

The initializer moves from in front of the statement to the place of the read, so nothing with
an effect may run between the two. `evaluatesAfterPureSiblings` checks each step of the path
from the statement down to the read. The step passes under these parents, and under no other:

- a `return`, the condition of an `if`, the sources of a `for`, the initializer of a
  one-variable `let`;
- a read of a reference, a cast, a pointer dereference, a field, a one-operand operator;
- a two-operand operator other than `&&` and `||`, an index, a call's arguments, the elements
  of a string builder - when every other operand of that parent is `droppable`.

Every other operand, not only the ones in front: the order a call evaluates its arguments in is
not defined. `&&`, `||`, `??` and a safe index evaluate an operand on some paths only, and
moving an evaluation onto one path is the sink's rewrite, with the conditions that section
gives.

The pass reads the flags the sink reads and builds none. A function whose shape a macro owns
keeps its locals (`ARCHITECTURE_EFFECTS.md#macro-owned-shape`). `options disable_forward` turns
the forward off and leaves the sink on; `options disable_sink` turns the whole pass off.

## A function whose shape a macro owns {#macro-owned-shape}

`hasMacroOwnedShape` is true of a function that carries an annotation outside two lists, and of
a generated function that is neither a lambda nor a local function. The first list
(`leavesShapeAlone`) is the annotations under which the function's own body is ordinary code: no
macro reads it, and none acts at the calls in it. They are `export`, `unused_argument`,
`tag_function`, `nodiscard`, `deprecated`, `no_lint`, `arch`, `marker`, `inline` and
`never_inline`. The last two say what happens to calls of the function, not to its body.
`try_inline` is on the list for the same reason.
`tag_function` only checks its own arguments, and the macro a tag binds lands on
the function as an annotation of its own; `nodiscard` and `deprecated` are reported by inference
and lint, which run before any rewrite (`ARCHITECTURE.md#lint-before-rewrites`); `no_lint`,
`arch` and `marker` are read by lint, by tools and by the coverage macro, which instruments
during inference. `sideeffects` is not on the list: it says a call must stay, and a spliced
body is ordinary code the optimizer may remove. The second list is `jit` and `hint`. They are
left out because they mark the hot functions for a back
end and no macro reads the body they sit on: a gate that took them would keep the rewrites out
of exactly the code they are for. The heuristic splice tier of the inliner (`macroAnnotation`),
for the callee and for the caller, leaves out `hint` alone, which it compares across the call
(`#hints-across-a-splice`); a `jit` function keeps its calls. For a `[try_inline]` callee it leaves
out `unsafe_deref` too, compared in the same place.
A macro may read any other annotated body after the optimizer ran: a shader backend lowers an entry point,
`[flatten]` matches the `let`s of the twin it generated. Forwarding a local and unrolling a loop
(`ARCHITECTURE_INLINE_PASS.md#loop-unroll`) keep the values and change the statements, which is what
such a macro reads, so both leave these functions as written.

The test is per function. A function a macro reaches only through a call - a helper a kernel
calls, a method beside the annotated one - carries no mark. A file of such functions opts out
by option: the GPU kernel sources of dasLLAMA set `options loop_unroll_cost = 0` and
`options disable_forward`, and the shader emitter fixtures under `tests` set the first. They
keep the sink on: it shaped those kernels before either rewrite existed.
