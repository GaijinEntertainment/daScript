# Simulate headers - the machine stack limit of JIT code

A companion of `ARCHITECTURE.md` in this folder. It states how native code a JIT made is kept
from running off the end of the machine stack.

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
