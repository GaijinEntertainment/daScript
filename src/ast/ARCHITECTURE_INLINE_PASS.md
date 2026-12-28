# The inliner's patch pass

This document follows `ARCHITECTURE_COMMON.md` (repo root). It says how `Program::patchInline` goes over a
program and what it does beside a splice; `ARCHITECTURE_INLINE.md` says how one splice keeps the
meaning of its call.

## An `[inline]` call the pass leaves behind {#inline-unspliced-call}

The patch pass runs in rounds until a round changes nothing. A splice, a lowering and a reported
failure each end a site; a site none of them ended is collected again by the next round. So when
a round changes nothing and reports nothing, every `[inline]` call still in a body is one the
pass skipped without a reason. `reportUnsplicedCalls` turns each into a compile error, which is
the contract of the annotation: a call splices, or the compile says why not.

Five things are left alone, because their calls stay calls by rule: a caller or a callee in an
`options never_inline` module, a callee of another float mode (`#float-mode-boundary`), a build with `options disable_inline`, an initializer of a
global variable or a structure field, which the lint pass reports on its own, and a call of a
forwarding function a pass instrumented (`ARCHITECTURE_INLINE.md#inline-forwarding-body`).

## A function over the heuristic budget {#over-budget-log}

The heuristic tier takes a plain call or an operator site when the callee is a candidate
(`autoCandidateFn`: same module, not generated, not `[never_inline]`; the instance of a generic
belongs to the module that called it) and its body
fits the budget (`overBudgetReason` is empty): no loop, at most `auto_inline_cost`
nodes, at most 512 bytes of locals. Two calls skip the budget: one to a private function
referenced once, whose body moves, and one that passes a block literal, which the block tier
plans.
The first of them skips it only at the first visit to its caller in a round (`#function-at-a-time`).
A `[try_inline]` function has no budget and may be in another module (`#try-inline`).
Any other candidate over the budget never becomes a site, so the
decline lines of `log_optimization`, which are written per site, say nothing about it.
`InlineCollect::logOverBudget` writes the missing line where the collector passes such a call:
`AUTO-INLINE OVER BUDGET name at file:line:column: reason`, with the first of the three limits the body
breaks, and the count for the two limits that have one. The reason is the one `budgetCache` keeps beside the verdict, not a new
count: a splice or an unroll earlier in the round changes the body, and a fresh count could
call a body that was refused small. The line is per function, not per call: the budget is a
fact of the body, and a small helper has many callers. `AutoInlineCfg::overBudgetLogged` holds the functions
already written for one round of the pass; a later round writes them again, as it does the
decline lines. The `INLINE:` summary does not count these functions: its `declined` number is
sites that were planned and then failed a safety check. One check is for a `static_assert` or a
`concept_assert` that has not passed yet: a copy of the body would report its failure twice.

## Unrolling a loop of known passes {#loop-unroll}

The patch pass replaces a `for` loop with one copy of its body for each pass, when the passes are
known at compile time and few. In the interpreter a short loop pays its setup and one loop node
a pass; the copies pay neither, and a constant in place of the loop variable folds.

`InlineCollect` plans every loop on the walk that plans the call sites, so the pass has no
visitor of its own. `InlinePatch::unrollLoop` runs after the function's call sites are spliced,
an inner loop ahead of the loop that holds it. A loop a splice brings in is planned on a
later walk of the function.

The loop has one source and one variable. `loopPassValues` gives the value of each pass:

- a constant range, of any of the four range types - a typed constant a pass;
- a stack array literal whose elements are all constants - the elements;
- a fixed-array variable - `a[i]` with a constant index, a reference to the element.

`loop_unroll_cost` (`CodeOfPolicies`, `options loop_unroll_cost`, 8 by default) is the largest
product of passes and body statements, counted over every block of the body. So a body of one
statement unrolls up to 8 passes and a body of two up to 4. A loop of one pass always unrolls,
and a loop of no passes goes away. `for [unroll]` lifts the limit to 256 passes and
`for [unroll_disable]` keeps the loop. The option at 0 turns the rewrite off, and it runs only
where the best-effort inline tier runs: an optimized build with no debugger.

`for [unroll_full]` is a request to the backend, so by itself it lifts nothing here. Under
`options loop_unroll_full` it counts as `[unroll]`. An option asks, and not a second hint written
on the loop, because an emitter reads the hints: the SPIR-V emitter refuses a loop that has both.

The loop stays when its body has a `finally` or an annotation, or holds a `break` or `continue`
of this loop, a `goto`, a label, `try`, `yield`, `assume`, a generator, or a lambda, a local
function or a block literal that captures. A `break` of a loop inside the body does not keep
it. With constants for values the loop also stays when the body writes the loop variable, takes
its address or passes it by reference: a constant has no storage. A function whose shape a macro
owns (`ARCHITECTURE_EFFECTS.md#macro-owned-shape`) and an instance of another module's generic keep
their loops.

Each pass is a clone of the body with its locals renamed under a prefix of its own and the loop
variable substituted, built as a splice builds a callee body. The passes go into the block in
place of the loop with no scope block around them; the renaming is what lets them share one.

## One function is finished before its callers {#function-at-a-time}

`Program::patchInline` takes the functions of a module callees first (`orderInlineFunctions`) and
goes over one function again for as long as it changed (`InlinePatch::processFunction`). A call that
had to be lowered out of a condition, a call the spliced body brought in and a loop inside it are
handled by a later visit to the same function.

A caller that took the body earlier would take the calls left in it too. Every caller would splice
them again, and one in another module could not: the body lands there under
`with (module <home>)`, and a call inside that scope splices only what the home module may name.
An `[inline]` call would then be an error at a caller that wrote nothing wrong.

Between two visits, what the inliner knows about the function is computed again: the saved budget
verdicts, shapes and counts are dropped (`forgetBody`), and the inference flags and access flags are
set again (`InferFlagRefresh`, `refreshAccessFlags`), because the next visit asks which locals are
written. The count of places that refer to a private function (`budgetExempt`) is taken once a
round, at its start. A copied body copies the calls in it, so only the first visit to a function
trusts that count; the next round counts again.

## Folding after a splice {#fold-after-splice}

A splice puts the caller's constants where the callee had parameters: `range(n)` becomes
`range(4)`, and the condition of `let rows = wide ? 4 : 2` becomes a constant. `foldAfterSplice`
(`ast_const_folding.cpp`) folds the function between two visits, so the next visit knows
how often the loop runs and can unroll it (`#loop-unroll`), and an `if` on a constant is a single
arm before the budget counts it.

It is the optimizer's constant folding (`ConstFolding`) on one function. That folding puts the value
in place of a read of a constant global or local (`foldConstRead`); in `optimize` the removal of
unused locals gets to such a local first. The folding runs where the best-effort inline tier runs.

## A guard return in a block of its own {#guard-return-in-a-block}

`canonicalizeReturns` gives a guard (`if (c) { return a }` with more statements behind it) an
else that holds the rest of the body, so each return is the last thing its path does and a splice
stores its value in place. A `static_if` leaves the arm it chose as a block, and a guard in that
block has nothing behind it there: its return would have to set a generated flag that says the
function has returned, and the rest of the body would run under a test of that flag.

`joinBareBlocks` puts the statements of such a block into the block that holds it, and the guard
is then one like any other. A block keeps its braces (`needsBraces`) when it declares a local,
whose name would reach the outer block, or has a `finally`.

## An instance nothing refers to {#unreferenced-instances}

An instance of a generic belongs to the module that called the generic. When the pass splices
every call of one, its body is dead, but a module that others require keeps all its functions, and
each program that requires it pays for the body: it loads the body, walks it for used symbols and
writes it to the module cache again. `Program::removeUnreferencedInstances` runs after the last
round of a module in which something was spliced, and drops these instances.

A candidate is an instance that only a call can reach (`canOnlyBeCalled`): it is private and not
exported, it is no `[init]`, `[shutdown]` or macro function, and its address is not taken. The
references are the calls, the operator sites, the `@@` and the constructors of structure literals,
in function bodies and in the initializers of globals, structure fields and parameters
(`FunctionReferenceVisitor`, `ast_export.cpp`). The body of a candidate counts only when something
refers to the candidate, so a chain of unreferenced instances goes at once.
`options remove_unused_symbols = false` keeps them all.

An unreferenced instance with an open contract stays, and so does what it calls. An open contract
(`hasOpenContract`, `ast_inline.cpp`) is a `static_assert` or `concept_assert` whose condition is
not a constant `true`, or a call to a `[run]` function. `Program::verifyAndFoldContracts` reports
the broken ones after the optimizer, so an instance dropped before it would take its error along.

The removal of unused symbols (`Program::removeUnusedSymbols`) walks the same references to set the
ones to a removed function to null. The default value of a parameter does not make a function used,
because inference has already copied the value into the calls. So the function goes and the
expression stays, and writing the module to the module cache would read the freed function.

## A splice never changes how a body rounds {#float-mode-boundary}

`strict_math` and `fast_math` belong to the text of a function
(`ARCHITECTURE_STRICT_MATH.md#float-mode`), and a spliced body is compiled with its caller. So a
call splices when the callee has no mode of its own, or the same mode as the caller:

| callee | caller | |
|---|---|---|
| unspecified | any | splices, and rounds as the caller does |
| strict | strict | splices |
| fast | fast | splices |
| strict | unspecified or fast | stays a call |
| fast | unspecified or strict | stays a call |

The rule covers `[inline]` and `[try_inline]` too, and an `[inline]` call it keeps is no error: a
library that asks for strict math must still work for a caller that does not. `log_optimization`
writes a line for each. LLVM may inline across the modes afterwards, because its flags stand on the
instructions and travel with them.

## Asking for a splice {#try-inline}

`[try_inline]` (`Function::tryInline`) asks for the splice that `[inline]` demands. The best-effort
tier plans its calls, and a check that fails leaves the call and, under `log_optimization`, a
decline line.

The annotation replaces what the heuristic tier decides by itself: the function has no budget,
may be in another module, and splices with `auto_inline_functions` off. As under `[inline]`, any
argument the call accepts will do: the heuristic tier's stricter comparison with the parameter's
type is skipped.

The checks that make a best-effort splice safe stay: an `[unsafe_operation]`, a recursive
function, an argument or a result with the temporary flavor, a caller that can collect the heap,
a frame a `finally` holds, `hint(noinline)`, a module with `options never_inline`. Of the hints
only those that remove checks, widen a read or speak about aliasing are compared
(`ARCHITECTURE_EFFECTS.md#hints-across-a-splice`). Everything that turns the best-effort tier off
turns `[try_inline]` off.

A macro can set the flag for an author who asked in another way, as dasAsm does for
`hint(alwaysinline)`.
