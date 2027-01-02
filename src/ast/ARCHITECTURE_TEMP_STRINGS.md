# src/ast - temporary string sites

Contract: `ARCHITECTURE_COMMON.md` (repo root). This document covers which function
keeps a string it is given (`ast_unused.cpp`) and which call the compiler makes a temporary
string site (`ast_allocate_stack.cpp`). What the runtime does at a site is in
`include/daScript/simulate/ARCHITECTURE_TEMP_STRINGS.md`.

## A function that keeps its string (`ast_unused.cpp`) {#string-capture}

An argument becomes a site only when the function it goes to keeps no string, `captureString` off. The
analysis has no flow: it says yes for every function that could keep one. That is a function that touches
a writable global with strings, returns string data, writes string data to an argument, builds a string,
calls a function that keeps one, or stores string data outside its own local variables
(`markStringWrite`): through a pointer or a reference, or in memory made by `new`, a lambda or a
generator. Such memory leaves through channels, untyped pointers and C++ functions, where no type shows
that a string went with it.

## A buffered temp string site {#buffered-temp-string-site}

A temporary string site is a call whose fresh string result dies in the call that consumes
it. The pass wraps it in a builtin that reclaims the string. `_temp_string_result` is the
general wrapper: the string is a heap string, parked in a one-slot queue and freed when the
next site parks its own.

`_temp_string_buffered` is the wrapper for a site whose string can live in the context's
buffer and skip the heap. `isBufferedStringCall` gives it to a call that is all of these:

- A builtin marked `setTempStringResult()`. A das function with the same mark is not taken:
  its body is made of the same builders and casts, so a flag set at its call would go to
  whichever of them allocates first, and that string may be one the function keeps.
- Not bound with the invoke side effect, and with no block, lambda or function argument. Such
  a builtin runs das code while the flag is set, and a string that code keeps would land in
  the buffer.

Its arguments may be anything: the runtime sets the flag after they are evaluated.

`KeepBusyTempSites` then turns a buffered site into `_temp_string_buffered_keep` when the
arguments of its call hold another site. That callee reads a temporary which may sit in the
buffer, so its own result must not be written there.

A let-local temporary (`WrapLetTempStrings`) gets the buffered wrapper under the same test.
The pass has already shown that no site runs between the `let` and the last use, so nothing
sets the flag while the buffer holds the local.

## A block beside a site {#block-beside-a-site}

A builtin handed a temporary string and a block, `peek_data` among them, lends the string to
the block. No let-local inside such a block becomes a site: it would free or overwrite the
string while the builtin still reads it. `MarkTempStrings` keeps the calls in the block from
becoming sites the same way.
