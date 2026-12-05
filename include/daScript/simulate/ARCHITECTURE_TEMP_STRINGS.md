# Simulate headers - temporary strings

Contract: `ARCHITECTURE_COMMON.md` (repo root). This document covers the runtime side of a
temporary string: the buffer in the context and the flag that guards it. Which call is a
temporary string site is decided by the compiler and stated in
`src/ast/ARCHITECTURE_TEMP_STRINGS.md`.

## The temp string buffer {#temp-string-buffer}

A temporary string is the result of a call that dies inside the call that consumes it:
`string(x)` in `length(string(x))`. `Context` holds one buffer for it, `tempStringBuffer`,
of `DAS_TEMP_STRING_BUFFER_SIZE` bytes (`misc/platform.h`, 64 unless the project defines it).
A temporary that fits is written there and never reaches the string heap, so it costs no
allocation and no free. The size is part of `sizeof(Context)`, so a shared module built with
another size is refused at load.

One buffer is enough because at most one temporary is alive at a time: the compiler allows
one site per consuming call and none while another temporary is alive.

Two flags guard the buffer. `tempStringWanted` says the call that is about to run is a site.
`tempStringBusy` says the buffer holds a temporary the running call may still read.
`allocateMaybeTempString` hands out the buffer when the first is set, the second is clear,
the string is not empty and fits with its terminator, and the string heap does not intern.
In every other case it is `allocateString`.

The allocator call is opt-in. A function takes the buffer only by calling
`allocateMaybeTempString` or `takeTempStringBuffer`, and only for the one string it
returns. The other choice, every
`allocateString` honoring the flag, turns a site someone forgot to exclude into a kept
string that the next temporary overwrites. With opt-in a forgotten site stays on the heap,
which is slower and still correct.

A function that prints its result takes the buffer itself. `takeTempStringBuffer` hands it out
under the same flag test and sets `tempStringBusy`; it returns null when the flags or an
interning heap refuse the buffer. There is no length to test, so the caller owes the bound:
the number-to-string casts (`das_lexical_cast_print_T`, `src/simulate/runtime_string.cpp`)
take the buffer only when the most they can write fits `DAS_TEMP_STRING_BUFFER_SIZE`, a test
on constants. On a null they print into a buffer of their own and call `allocateString`: the
flags that refused the buffer would refuse it to `allocateMaybeTempString` too. Printing in
place leaves out the copy from the function's buffer: a store into the context that the first
read of the string, the `strlen` of `length(string(x))`, has to wait for.

A site ends with `finishTempString`. It clears `tempStringWanted`, and a result that is not
the buffer - too long, or the callee returned something else - goes to the one-slot dispose
queue (`freeTempString`), which frees the temporary parked there before it. `throw_fatal_error`
and `rethrow` clear the flag too, so a panic between the arm and the allocation leaves no
flag for an unrelated allocation to find.

## The flag is set after the callee's arguments {#temp-string-late-arm}

The callee's arguments can allocate strings of their own, and such a string may be kept. So
`tempStringWanted` is set after the arguments are evaluated and right before the callee
runs. Each tier does it its own way.

- The interpreter node of a site (`SimNode_TempStringSite`,
  `src/builtin/module_builtin_misc_types.cpp`) sets the flag and evaluates the call when the
  call's arguments are variables and constants. When one of them is computed,
  `lateArmTempStringSite` moves the argument nodes under the site node at simulation and
  gives the call slot nodes in their place. The site node then evaluates the arguments into
  an array on its own stack frame, points `tempSiteArgs` at it, sets the flag and runs the
  call, which reads its arguments from the slots. The array is on the stack because the
  nodes are shared by every context cloned from the same code. A site whose call takes more
  than eight arguments, or is not a call node, sets no flag: its string is a heap string.
- JIT code stores into the flag right before the call instruction, after the code of the
  arguments. It reaches the flag through `context_offset_value`
  (`modules/dasLLVM/daslib/llvm_jit_common.das`): the host's offset as a constant on a native
  target, and on a wasm target a global the exe init fills from `jit_get_context_offset` of
  the target runtime.
- AOT code calls the callee from an immediately invoked lambda that takes the evaluated
  arguments, sets the flag and forwards them. A C++ wrapper around the call cannot do it:
  nothing it runs comes between the arguments and the call.

A site sets the flag in one of two ways. `armTempString(false)` also clears `tempStringBusy`:
the temporary of the site before is dead. `armTempString(true)` leaves it set, for a callee
that reads a temporary out of the buffer: in `reverse(string(x))` the result of `reverse`
written into the buffer would overwrite the text it is reading, so that callee takes the heap.

## A temp string builder {#temp-string-builder}

A string builder the reclaim pass marked as a site (`ExprStringBuilder::isTempString`) needs no
flag: its node is the site, and it builds its text in a writer of its own before it asks the
context for the result. `allocateBuilderTempString` copies a result shorter than
`DAS_TEMP_STRING_BUFFER_SIZE` into the buffer and sets `tempStringBusy`; a longer one, or any
under an interning heap, is a heap string that goes through the dispose queue. The builder
does not read `tempStringBusy`: every argument is already in the writer, so no text of the
buffer is still needed, and the reclaim pass keeps any other site out of the range where a
temporary is live. A builtin site that reads a builder's temporary keeps the buffer busy and
puts its own result elsewhere (`src/ast/ARCHITECTURE_TEMP_STRINGS.md#buffered-temp-string-site`).
The three tiers share the function: `SimNode_StringBuilder::eval`, `jit_string_builder_temp`,
`das_string_builder_temp`.
