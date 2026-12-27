# Simulate headers - the limits on running code

A companion of `ARCHITECTURE.md` in this folder. It states how native code a JIT made is kept
from running off the end of the machine stack, and how a host stops a program that does not end.

## The floor native code checks {#jit-stack-guard}

`CodeOfPolicies::jit_max_stack_size` (also `options jit_max_stack_size`) is how many bytes of
machine stack native code may use. 0, the default, checks nothing and emits nothing. A JIT reads
it when it compiles a program; the interpreter, whose frames live on the das stack, ignores it.

`Context::jitStackFloor` is the address the stack pointer must stay above, null while no entry
is open. The entry of a native function that C++ calls - its wrapper - reads the floor. When it
is null the wrapper stores its own stack address less the limit; on its way out it stores back
what it read. An entry made from inside native code therefore leaves the floor of the outermost
entry in force, and the outermost one clears it.

Each native function compares the stack pointer with the floor as it begins, and below it
raises `stack overflow, jit_max_stack_size <limit> exceeded in <function>`. A null floor is
below no stack, so a function entered with no floor set passes the check.

A panic leaves through the wrappers without their way out. Every handler that restores
`fastCallDepth` restores the floor it saw when its `try` began, and `Context::restart` nulls it.

The limit is a size, not a depth: it stops a recursion whether its calls are by name or by
address, where the depth caps of `ARCHITECTURE.md#fastcall-depth-guard` count calls by name
alone. The panic and the runtime functions native code calls run below the floor, so the limit
is set under the size of the thread's stack with room for them.

## The countdown to the host's hook {#jit-keep-alive}

Under `CodeOfPolicies::keep_alive` a running program calls its host now and then. The hooks,
`os_keepalive_loop` and `os_keepalive_call` (`src/hal/debug_break.cpp`, repo root), do nothing in
the runtime. A host links its own, and one that panics ends the run. The host defines
`os_debug_break` too, since the runtime keeps all three in one file.

The places that count are a round of a loop, a `goto`, an invoke, and a call of a function that
can reach itself (`Function::recursive`). Each takes one from `Context::keepAliveLeft`, and at
zero it calls the hook and starts the next `Context::KEEP_ALIVE_ROUNDS`. The context has one count
for all places, so many short loops reach zero as one long loop does. They count only under the
policy.

The interpreter counts in `Context::keepAliveDue`. A loop calls `os_keepalive_loop`, any other
place `os_keepalive_call`.

Native code of both JITs counts in the same places and takes from the same count, so a program
that runs partly interpreted and partly native reaches zero too. At zero or below it calls
`jit_keep_alive`, which calls `os_keepalive_loop` for every place. That function adds
`KEEP_ALIVE_ROUNDS` to the count and does not set it: one step can take the count below zero, and
those rounds stay counted. dasAsm counts every round. dasLLVM takes a loop of a known length off
the count a stretch at a time, and a small nest of constant loops not at all
(`modules/dasLLVM/ARCHITECTURE_KEEP_ALIVE.md`, repo root).

AOT code has no count and calls no hook.

Rejected alternative: native code that reads a flag the host sets. It costs less a round, but the
flag needs a second thread in the host, where the count needs nothing but the hook the
interpreter already calls.
