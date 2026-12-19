# src/ast architecture notes - simulate

Companion to `ARCHITECTURE.md` in this folder.

## The owner of a simulate (`Program::simulate`, `ast_simulate.cpp`) {#simulate-owner}

Before `Program::simulate` builds the body of any function, it asks the simulate macros of the
program's library `simulateFunctions`, in library order. The first that answers true owns the
context, and no macro after it is asked. The context holds its function table, its lookups by
mangled name and its globals by then, so the owner gives a function its code there
(`instrument_jit`). The body loop then builds a body only for a function that still has no code:
a function the owner compiled never has an interpreted body, a function it left is interpreted,
and the init script runs with the owner's code in place.

An owned context is not fused and its code is not relocated. `Context::relocateCode` copies the
function table and every node into a new allocator, and the owner's native code holds addresses
of that table. The copy is the only reader of the size header (`NodePrefix`) a node can carry, so
under fusion only a context whose code is relocated gives its nodes one: an owned context, a
folding context and a macro context are built without.

An owned context has no semantic hashes. The hash of a function is the hash of the nodes
simulate built for it, a function the owner compiled has none, and what stands in their place
holds the address of its native code. `Program::hashFunctions` records 0 for every function of
such a context, and `function_hash` and `get_function_aot_hash` answer 0.

The macros are not asked while folding. A program compiled under `policies.aot` links to AOT
code when no macro owns it: its nodes are relocated once it linked, and a macro that compiles
the rest of it does so in `simulate`, after the relocation.

A macro is never asked about the macro context of its own module. The init script of that
context makes the macro, and the init script runs after the context's bodies. Its `simulate`
callback, at the end of the same simulate, is where it sees that context.

The x86-64 JIT of dasAsm compiles a program in `simulateFunctions`. Under `jit_self` it compiles
its own macro context in `simulate`, and under `jit_macro_modules` the macro contexts made after
its own in `simulateFunctions`. Its `simulate` compiles that one context and the functions
an AOT program has no AOT code for; a context another macro owns stays as it is. It leaves a
program the LLVM driver compiles to that JIT, even one that requires its module too.

A macro module read from the module cache is simulated against the modules its record reaches,
and an extra module of the compile is not one of them. `finalizeModule`
(`module_builtin_ast_serialize.cpp`) puts the extra modules that hold a simulate macro at the
head of that library, where a compile has them, and gives the program the compile's policies,
so a served macro module is offered to the same macros, in the same order and under the same
policies, as a compiled one.

`remove_jit` (`das_remove_jit`, `jit_runtime.cpp`) puts a function back on what it ran before it
was instrumented: its interpreted body, or, for a function that never had one, the code its owner
gave it, which a later `instrument_jit` replaced, with the source location that code had. For a
function that runs its owner's code it answers false and the function stays native.

The LLVM JIT owns nothing and compiles in `simulate`, after every body. The key of its DLL cache,
and of an executable, a library and an object file it writes, is `get_function_aot_hash`, which
hashes the nodes simulate built (`Program::hashFunctions`).
