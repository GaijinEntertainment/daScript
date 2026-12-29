# src/ast architecture notes - strict math

Companion to `ARCHITECTURE.md` in this folder: which code `options strict_math` reaches, how each
tier computes under it, and which functions it covers.

## The float mode of a module {#float-mode}

A module has one of three float modes (`FloatMode`, `Module::getFloatMode`): strict, fast, or
neither. `inferModule` (`ast_parse.cpp`) sets the module flags `strictMath` and `fastMath`, which
das reads as `moduleFlags.strictMath` and `moduleFlags.fastMath`:

| The module is | When |
|---|---|
| strict | it has `options strict_math`, or the program is compiled with the policy `strict_math` |
| fast | it is not strict, and it has `options fast_math` or, with no such option, the policy `fast_math` is set |

`options strict_math` beside `options fast_math` in one module is a compile error, and so is
`options fast_math` in a program compiled with the policy `strict_math`: the policy asks for the
whole program, and a module cannot leave it. `options strict_math` under the policy `fast_math` is
strict.

The mode belongs to the module a function is compiled into. A lambda, a generator and a local
function have the mode of the module they are written in. The instance of a generic is compiled
into the module that asked for it, so it has that module's mode, whichever module wrote the
generic. A C++ module has no mode.

A compile under the policy `strict_math` sets `ignore_shared_modules`
(`ARCHITECTURE_SHARED.md#shared-promotion`): a shared module another compile left in the process
was compiled in that compile's mode. The module cache keeps the two apart: the flags are stored
with a module, and `strict_math` is one of the policies in the cache's fingerprint.

A compile under the policy does not compile a module again that it finds compiled: one an earlier
compile left in the caller's `ModuleGroup`, or a promoted shared module a program built with
`make_program` requires through `get_module`. Such a module keeps the mode of the compile that
made it, so a module compiled under the policy that requires a das module which is not strict is
a compile error naming that module (`refusePlainModulesUnderStrictPolicy`).

## A splice does not cross a float mode {#float-mode-boundary}

A body spliced into a caller is compiled as the caller's code, so a splice moves it to the
caller's mode. The inliner keeps the call where that would change what the callee's author asked
for (`floatModeKeepsCall`, `ast_inline.cpp`):

| Callee's module | Strict caller | Fast caller | Caller with neither |
|---|---|---|---|
| strict | splices | stays a call | stays a call |
| fast | stays a call | splices | splices |
| neither | splices, and computes strict | splices | splices |

A call that stays for this reason is no error, for `[inline]` too, as with a callee in an
`options never_inline` module. Under `log_optimization` the pass writes
`INLINE  declined <name> - module <module> has options strict_math and the caller does not`, or
`... has options fast_math and the caller has options strict_math`, for an `[inline]` and a
`[try_inline]` callee. `[flatten]` splices by its own request and is not gated: the twin it builds
takes the mode of the module it is built in, and keeps the value-changing folds of `[flatten]`
unless that module sets `options _flatten_no_fast_math`.
