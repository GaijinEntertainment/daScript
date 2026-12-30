# Inliner conditional lowering

This document follows `ARCHITECTURE_COMMON.md`.

## Conditional call lowering in the inliner {#inline-conditional-lowering}

When a call inside a conditional expression needs statements for inlining,
`InlinePatch::tryLowerCallPosition` splits the condition into arm stores in the
current pass. For a user declaration it first hoists the expression into a generated
temporary, then splits that temporary immediately: the split declaration keeps the
temporary's `Variable`, so every read the hoist bound stays bound, and no later
round has to rediscover the call.
An arm that holds the call and is itself a ternary that splits is split in the same step,
so the nested ternary that return canonicalization builds from a run of guard returns
lowers in one round, however many guards it has.

The lowered condition is a statement of its own in front of the one it came from. The splice is
refused when that statement evaluates something to save before the condition
(`ARCHITECTURE_INLINE.md#inline-statement-order`).

## A call under a node the walk does not list {#inline-unlisted-position}

The inliner finds a call inside its statement with `childrenInEvalOrder`, which lists the
children of each expression kind it knows, in the order they are evaluated. That order is what
lets a splice move the call's temporaries in front of the statement without passing an earlier
side effect. A kind the walk does not list hides everything under it. The method of a method call is
not an operand: it is a name on the type (`type<Gauge>.level`), and nothing evaluates it.

A site whose statement is still in place, but whose call the walk cannot reach, is therefore
not a statement an earlier splice rewrote. `unlistedHolderOf` finds the call with a full visit
and returns the node that holds it out of the walk's reach; the site then fails by name - a
compile error for an `[inline]` callee, a logged decline for a best-effort site. Without it the
call stays a plain call and nothing is reported. A call in a block nested in the statement was moved
there by an earlier splice, as an `elif` that needs statements is; the next round collects it.

## A by-value `var` parameter the body only reads {#inline-read-only-var-parameter}

A `var` parameter passed by value is the callee's own copy, so a splice binds the argument to
a local of its own. That copy is needed only when the body can tell the two apart: it assigns
the parameter, takes its address, or hands it on by reference. `ParamReadScan` already counts
those uses as place reads and reference-argument reads, from the shape of the body it is about
to splice. With none of them, `classifyArguments` handles the parameter like a non-`var` one: a
constant substitutes, a variable does unless the callee or a later argument can write it, a pure
expression does when it is read once, and anything else binds a local. A pure expression that can
panic (`evaluationMayRaise`) substitutes only when the body is sure to read it, with no effect
before the read (`returnAlwaysReads`): a parameter that is never read would lose the panic.

A pointer parameter read to reach its pointee - the base of a field, an index or a dereference -
is a value read, whatever is then done to the pointee. The write flags the side-effect pass
leaves on a variable do not make this split: a write through a pointer marks the pointer
variable written, so that the write reaches the storage the pointer aliases. That is why the
scan reads the shape and not `Variable::access_ref`. Most pointer parameters are read this way:
`var` on a pointer says the pointee is mutable, and the body writes through the pointer and
never assigns the pointer itself.

A substituted variable has the constness of the parameter it replaces: the body's nodes are
typed against the parameter, and no inference pass runs after a splice to retype them. A `var`
variable given to a non-`var` parameter is substituted and each read of it is typed const. A
const variable given to a `var` parameter always binds a local, since a read cannot drop its
constness.

## A parameter the body reads first {#inline-parameter-read-first}

An argument that reads storage the callee can write binds a local: the call read it before the
body ran, and a substituted argument is read where the body reads the parameter. A callee counts
as one that can write when it has an observable effect, and turning an address into an integer
is one (`ARCHITECTURE_EFFECTS.md#observable-effects`), so `intptr` and every helper built like
it is such a callee. An argument with an effect of its own, a call, binds a local for the same
reason: a substituted argument moves.

When the read of the parameter is the first thing the body evaluates, nothing of the callee runs
between the two moments and the argument does not move: it is evaluated once, where the call
was. It then substitutes, a call result included. `firstEvaluatedVariable` finds that read: the
body is one `return` (`soleReturn`), and from the returned expression down every node has
exactly one operand, until a variable. A node with two operands or more ends the search, because
the order a call evaluates its arguments in is not defined. A structure literal ends it too: its
block, when it has one, runs after the fields and can read the parameter again. Such a chain
holds one read and no other, so the body reads no second parameter.

Without a local the call grafts as an expression, which is the only form a site under `?[` or
`??` takes: `tab?[intptr(node.field)] ?? none`, `tab?[intptr(handle_of(x))] ?? none`. An effect
of a later argument still binds a local (`ARCHITECTURE_INLINE.md#inline-argument-after-sibling`).

## A `reinterpret` under a load {#inline-reinterpret-load}

`reinterpret<uint64>(p)` of a parameter is a cast typed as a reference into the parameter's
storage, with a load above it: inference gives a `reinterpret` the reference flag of its
operand. `ParamReadScan` counts the parameter as read as a place, and a value put under a node
typed for a reference needs storage, so the argument would bind a local.

No inference pass runs after a splice, so `InlineBodyRewriter` applies that one rule itself:
after its operand is substituted, a cast takes the operand's reference flag again, and the load
above a cast that is now a value goes away. So this one place read needs no storage: the scan
records the shape (`readAsReinterpretLoad`), and `classifyArguments` lets a value substitute
there. The spliced body is the tree inference builds for `reinterpret<uint64>(node.field)`
written by hand.

## An `unsafe` body grafted as an expression {#inline-unsafe-expression-graft}

A callee body that is one `return <expr>` grafts into the caller as that expression;
`soleReturn` finds the `return` through an `unsafe { }` wrapper and the plain blocks around it,
and past a `static_assert` whose condition folded to true: inference checked it in the callee,
and it builds no node.
When the callee uses `unsafe`, the grafted expression sits under a generated `ExprUnsafe`, the
same wrapper a statement splice puts around its block (`underCalleeUnsafe` builds both).

The grafted expression arrives with no wrapper of its own, for one of three reasons: the graft
lifts it out of the `unsafe { }` that held the `return`; an `unsafe(expr)` is a flag on one node
and no wrapper at all; a callee from a module compiled earlier has its wrappers folded away.
Without the generated wrapper, a caller that is inferred again refuses the operations the
callee's `unsafe` covered. The wrapper carries its body's type and builds no node of its own in
the interpreter, so it costs nothing at run time.

## An argument read after a later argument's effect {#inline-argument-after-sibling}

A substituted argument is evaluated where the body reads the parameter, which is after every
argument that binds a local: those locals are set in call order in front of the statement. So a
substituted argument that reads a variable sees a write made by an argument that follows it in
the call, where the call itself read the variable first: `f(n, bump(n))` with `bump` writing `n`
by reference.

`classifyArguments` therefore records, for each argument, whether a later one has an effect
(`effectsAfter`): it calls something with observable effects, indexes a mutable table, which
inserts the key, or is a shape the walk does not
know. With such an argument behind it, a variable that is written anywhere in the caller, and
an expression that reads one, bind a local of their own, set at the argument's place in call
order. A variable that is a reference, as the loop variable over an array is, binds one whether or
not it is written: a write to the storage it refers to does not mark it.

A read of a global is not an effect. It writes nothing, so it does not change what an argument
before it reads. It is time-sensitive instead: its value changes when something writes the
global between the argument's place in the call and the read in the body. Only the callee and
a later argument can do that, so a global read keeps an argument from substituting only when the
callee has an observable effect or a later argument has an effect.

`isReorderSafe` is the one walk behind these tests: may this expression move, does this argument
have an effect, does a statement evaluate an effect before a call
(`ARCHITECTURE_INLINE.md#inline-statement-order`). `stableGlobals` says whether a global read
counts as stable, `throughLiterals` whether a literal or a string builder is as safe as its parts
or is refused.

## The order of an assignment's two sides {#inline-assignment-order}

`childrenInEvalOrder` lists an assignment's sides in the order the simulated node evaluates
them, so a splice in one side moves past the other side only where the run would. A copy, a
move or a clone evaluates its value first: a workhorse value is computed, a reference is
resolved to its address, and only then is the destination's address taken - the interpreter's
`SimNode_Set`, `SimNode_CopyRefValue` and `SimNode_MoveRefValue`. A value read through a
reference is loaded after the destination, so a value side that reads storage the splice writes
binds a reference, not a copy, and the load still happens last.

A value built in the destination takes the destination first: a structure, tuple, variant or
array literal whose copy takes over the right side's stack (`SimNode_SetLocalRefAndEval`), and
a call or an invoke handed the destination's address as its result (`allowCmresSkip`). Whether
the value is built there is decided after the inliner runs: `deriveAliases` marks a literal
`alwaysAlias`, and a call or an invoke `cmresAlias`, when the value can read what the
destination names, and then the value is built in a temporary and copied, value first. The
inliner asks the same question before the splice, of the statement as written:
`AssignmentBuildOracle` runs the alias pass's own checks on that one assignment
(`mayReadDestination`, `callResultAliases`, `invokeResultAliases`). The call and invoke checks
read per-function facts and symbol-use marks that are stale while the inliner runs, so the
oracle derives them once per inline pass, at the first assignment whose callee returns into its
destination, and restores the marks when the pass ends (`SymbolUseScope`, which `checkAliases`
also uses). A clone keeps the destination first: inference rewrites every clone but a handled
type's into a copy or a call, and a handled type's clone is its own `simulateClone`, whose
order the inliner cannot see. Compound assignments (`+=` and the rest) evaluate the destination
first in every form, and are listed that way.

## What a statement evaluates before the call {#inline-statement-order}

The body of a spliced call runs in front of its statement, unless it grafts as an expression that
needs no local, so everything the statement evaluates before the call has to keep its value and
its effects. `collectSideEffectPrefix` walks from the statement down to the call in the order
`childrenInEvalOrder` gives, where the right side of `cells[at()] = v` comes first. It returns the
expressions that are saved to locals first: one with an effect, a global read, a literal, a string
builder, and one that can panic or change under an effect that comes after it. When nothing the
statement evaluates up to and including the call has an effect (`quietUpTo`), a read of a local or
of a place reached through one stays where it is.

The splice is refused where a local cannot hold the value:

- A literal that copies or moves a place - a variable, a field, an element, a dereference - to the
  left of the call. The element is a reference to that storage, and a local bound to it would see
  the write. When `quietUpTo` holds, the order cannot be observed and the call is spliced; a move
  out of a place and a field initializer with an effect count as effects of the literal
  (`literalHasEffects`).
- A struct literal whose field initializers have an effect or can panic, when the call, or a value
  inside the literal that is saved ahead of it, can see the effect or has an effect or a panic of
  its own. The literal's constructor runs the initializers before the fields the literal names, and
  it is not an operand a local could hold (`passesConstructorEffect`). A pure call over private
  locals still splices. The effect is that of the field values: statements a pass such as coverage
  put in front of them do not count.
- A ternary, `&&` or `||` with something to save on its left, because the lowered condition stands
  in front of the saved values.
- A void or an iterator expression, and a constant value that cannot be copied.
- A value that cannot be copied and may be storage the caller keeps, such as `p ?? none()` over an
  array: the local would move the array out of `*p`. The call borrows such a value, so it only has
  to name the same storage: it stays where it is when its operands are private locals
  (`argReadsOnlyPrivateLocals`), and only one that an effect can redirect is refused.

## A literal argument that becomes the loop source {#inline-loop-source-argument}

`f([1, 2, 3, 4])` into `def f(a : array<int>) { for (x in a) ... }` splices as a loop over the
literal itself: a fixed array on the stack, as `for (x in [1, 2, 3, 4])` is
(`ARCHITECTURE_LOOP_SOURCE.md#stack-loop-literal`). No heap array is built, and the loop is one
the unroll reads.

`stackLiteralForLoopSource` takes the argument when the body reads the parameter exactly once,
as the source of a `for` loop that is not inside another loop. `ParamReadScan` records that read
(`readAsLoopSource`) and counts loop depth from the loop's body, so a source is not under its
own loop. The argument is an array literal `stackLoopLiteral` accepts, or a literal that is on
the stack already.

The literal is then evaluated at the loop header, after every statement the body has in front
of the loop. An element that is not a constant must be safe to move (`isReorderSafe`). When the
callee has observable effects, or an argument after this one has an effect, a read of a global
is not safe to move, and the element may read only locals nothing else can reach
(`argReadsOnlyPrivateLocals`). An element that can panic moves only to a loop that always runs: one
that no `if` or `try` holds and no `return` precedes (`loopMayNotRun`), in a callee without
effects. Anywhere else the panic would be lost, or come after an effect. A splice that needs a
scope of its own binds the array to a local as before.

The loop variable is typed against the parameter, so it is constant when the parameter is. The
literal is not, and no inference runs after a splice: `InlineBodyRewriter` gives the variable
the constness of the literal. AOT writes the variable's type out, and a mismatch there does not
compile.

## A body that forwards a parameter {#inline-forwarding-body}

A function whose body is one `return`, with every node from the returned expression down having
exactly one operand until it reaches a parameter, computes nothing of its own: a field of its
argument, a cast of it, the address under a dereference. `forwardsParameter` finds the shape
with `firstEvaluatedVariable`, the walk `ARCHITECTURE_INLINE.md#inline-parameter-read-first`
uses. A union accessor a macro generates is one:
`def .\`i(var s : Val) : int64& { unsafe { return *addr<int64?>(s._storage) } }`.

Such a function may return a reference, under `[inline]` and in the heuristic tier alike. The
parameter is the first thing the body reads, and the only read of it, so the argument
substitutes: a variable, and also a place reached through one - a field, an element, a
dereference - which any other body binds to a reference local, because it may read the
parameter twice. The place is evaluated once, where the call evaluated it. The call grafts as
the returned expression with the argument in the parameter's place - an expression of the same
reference type the call had.

A site that needs statements has no local a reference result could live in: a later argument
with an effect makes the place bind a local, and so does a second parameter whose argument
binds one. Such a site of an `[inline]` function is a compile error, and in the heuristic tier
the call stays a call. Every other function that returns a reference is refused `[inline]` at
its declaration.

A pass that instruments a function - coverage is one - puts statements of its own ahead of the
`return`, each flagged `generated`. The function still forwards: the check at the declaration
looks past them. A call cannot graft such a body without dropping those statements, and a
reference result has no statement form, so the call stays a call: `keptCalls` holds it, and
`reportUnsplicedCalls` leaves it alone.

The heuristic tier takes such a function from its own module only, like any other. A function
of another module is spliced when its author marks it `[inline]` or `[try_inline]`: a backend may give a library
function's call a meaning of its own - a shader emitter lowers `float_bits_to_uint` to a
bitcast - and would not know the body grafted in its place.

## A body that ends in its `return` {#inline-trailing-return}

A callee body of several statements whose only `return` is its last statement splices flat:
the statements in front of the `return` go in front of the caller's statement, and the returned
expression takes the place of the call. `trailingReturn` finds the shape. Any other body with
statements goes into a scope block and stores its result in a local the caller reads; that
local and block cost nodes, and they hide the returned expression from the folds that follow.

The shape needs two statements or more, no `finally`, a last statement that returns a value
without a move, and no other `return` and no label in front of it. A returned const lvalue of a
ref type keeps the block form: in place of the call it would turn the caller's temporary into a
const view, and an instance picked for a mutable argument no longer accepts it. The site must not store its
result in place and the body must need no scope of its own. The callee is a function: an
invoked block literal keeps the block form. So does a callee that uses `unsafe`: its statements
need the generated wrapper (`ARCHITECTURE_INLINE.md#inline-unsafe-expression-graft`), and a
flat splice has no one node to put under it.
