# dasLLVM Architecture - the count under keep_alive

Companion of `ARCHITECTURE.md`. Contract: `ARCHITECTURE_COMMON.md` (repo root). This document
carries where dasLLVM counts a program's rounds under the `keep_alive` policy, and what that
leaves LLVM free to do.

## A loop of a known length is counted in stretches {#keep-alive-stretches}

Under the policy native code counts its rounds down to the host's hook
(`include/daScript/simulate/ARCHITECTURE_JIT_STACK.md`, repo root, the countdown to the host's
hook). A `while`, a `goto`, an invoke, a call that can recurse, and a `for` over an iterator, a
string or a table take one off the count where they stand (`build_count_round`).

A `for` whose sources all have a length known up front - ranges, arrays, `count` beside them -
runs as two loops. The outer one takes the next stretch, at most `KEEP_ALIVE_ROUNDS` rounds, off
the count and off the rounds left. The inner one runs those rounds. It adds no count and no call
to the body, and one exit, at the end of the stretch. The rounds of the loop are those of its
shortest source, so no source tests its own end. A count in every round is a store and a cold call
in the body, and with it LLVM neither vectorizes the loop nor keeps vector registers across a
round.

A loop that is left early has paid for the whole stretch, so the count reaches zero sooner than
the rounds do. The hook still runs at most once a stretch, and a stretch begins only when it has a
round to run.

## A small nest of constant loops is not counted {#keep-alive-nests}

A loop of a constant `MAX_UNCOUNTED_ROUNDS` rounds or less is not counted when its nest, the loop
and all loops under it, makes `MAX_UNCOUNTED_NEST` rounds or less. A kernel is such nests inside
one long loop, and a count at their outer levels makes it several times slower. Without the limit
on the nest a few levels of 64 rounds run for minutes with no call of the hook.

`uncounted_rounds` (`daslib/llvm_jit_common.das`) adds up the rounds of the nest from the source,
through the functions it calls, and gives how many rounds the loop may run uncounted: its own
length, or 0 when the nest is too large. The runtime helper `jit_count_stretch` gets that number
and tests the loop's real rounds against it with `llvm.is.constant`, because the count of a
kernel's inner loop is an argument, and it turns constant only once LLVM inlines the function
around it. A loop that fits one stretch passes its count straight to the helper, not through the
rounds left, so a constant is still seen as one.

A length the source does not spell out is taken for `UNKNOWN_LENGTH`, and a loop that turns out
longer is counted. So no loop runs uncounted for more rounds than the sum took it for, and a nest
in the body of a counted loop makes at most `KEEP_ALIVE_ROUNDS` times `MAX_UNCOUNTED_NEST` rounds
between two calls of the hook.
