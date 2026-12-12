# dasAsm Ledger

**Living document.** Planned work on the x86-64 JIT of dasAsm and on what the compiler hands
it: what each entry costs today and what the change would do. An entry leaves when it lands or
is refuted.

## Entries

- **A macro annotation cannot say it leaves a function's shape alone.** The heuristic tier of
  the inliner is off inside every caller that carries a macro annotation, and the annotations
  that do not count are a fixed list of names (`leavesShapeAlone`, `src/ast/ast_effects.cpp`,
  repo root; `src/ast/ARCHITECTURE_EFFECTS.md#macro-owned-shape`). A translator that marks every
  function it emits - c2das puts `[c_function]` on each, an annotation that only acts when the
  function is declared - therefore gets no automatic inlining between its own small functions,
  and each such call reaches the JIT as a call. The change: a call on the annotation that
  answers whether it leaves the shape alone, false unless overridden, in place of the name
  list; the daslang adapter of a function annotation regenerated with it; `[c_function]`
  overriding it in c2das's runtime. It adds a virtual to `FunctionAnnotation`, so a C++ module
  built against the earlier header is rebuilt.

- **The context's register is never a variable's.** r12 holds the context through all
  compiled code, so a function that runs out of the registers a call leaves alone spills
  though it may never read the context between two calls (`CTX`, `asm/jit_x64_frame.das`). The
  change: the plan gives r12 to a variable of such a function, which then keeps the context
  in its frame and loads it back before each call and each check.

- **A variable in a pool register takes the register from the pool for its whole body.**
  `take_pool_homes` marks rsi and rdi for a body when any of its variables lives there, though
  the variable may be in scope for a few statements; expressions elsewhere in the body then
  have three or four registers and spill sooner (`asm/jit_x64_frame.das`). With such variables
  switched off Lua's fib kernel runs 4% faster. The change: the register is the variable's from
  its declaration to its last statement, and the pool's outside that.

- **A function with more parameters than argument registers has only the interpreter's
  entry.** Six parameters fit, one fewer beside a result built in memory; past that, or with
  a parameter wider than 8 bytes, a compiled caller stores every argument to the outgoing
  array and the callee loads each back (`native_arguments`, `asm/jit_x64_frame.das`). The
  change: the parameters past the registers travel on the stack of the native entry, and a
  vector parameter in an xmm register.

- **A read of a pointer that lives in a register is copied before it is followed.** `p.field`
  and `*p` on a variable in a register move it to a pool register first and address through
  the copy (`take_ref`, `asm/jit_x64_frame.das`), and so does every read of a reference, of a
  parameter passed by its address and of the variable of a loop over an array (`home_use`).
  The change: the place behind such a pointer is addressed through the variable's own
  register.

- **The end of a loop over an array is kept in the frame.** The address one past the last
  element is computed once and compared from a slot each round (`array_source`,
  `asm/jit_x64.das`). The change: a register for it when one is free for the length of the
  loop.

- **A call is a call: nothing in a register a C function may change outlives one.** The plan
  treats a call of a compiled daslang function the same as a call of the runtime, so a
  variable with any call in its scope has the four registers every callee keeps and no xmm
  register at all (`asm/jit_x64_plan.das`). The change: two kinds of call. One that stays
  inside compiled daslang code - the callee and everything it calls - changes only the
  registers that code uses, which the JIT knows or can lay down as its own convention, so a
  caller keeps its values in the others, xmm registers among them; one that reaches C++,
  directly or through a callee, keeps the C rules.

- **Under Windows a block body has no xmm register for a variable.** A function saves the
  xmm registers its variables live in and names each save in its unwind record; a block body
  or an arm of a `try`, whose frame is laid out from the top down with no room set aside,
  takes none (`keep_xmm`, `asm/jit_x64_frame.das`). The change: the same saves in a block
  body's frame.

- **A write to one lane of a vector keeps the vector in memory.** `v.x = a` goes through the
  place of the lane, so the variable's address is in use and it is no candidate for a register
  (`src/ast/ARCHITECTURE_EFFECTS.md#variable-address-uses`, repo root). The change: a lane
  write to a variable in a register is an insert into that register.

- **A quote is not compiled.** `quote(...)` hands out a copy of an expression the program
  holds. The runtime's `das_ast_quote` finds that expression by key in the context's table,
  and the compiler fills the table only for a function linked ahead of time
  (`linkAstConstants`, `src/ast/ast_simulate.cpp`, repo root), so a function with a quote
  stays with the interpreter - under the LLVM JIT too. The change: the table is filled for a
  function this JIT compiles, and the quote is one call of the runtime.

- **`new` of three shapes stays with the interpreter.** `new <T[N]>`, which makes N objects
  and hands back a fixed array of their pointers; `new` of an array literal; and `new` of a
  bound type that names no function to make one (`bound_new`, `asm/jit_x64.das`).

- **A `goto` out of a block with a `finally` section, and a set literal of bound keys, are
  not compiled.** Each declines its function by name (`asm/jit_x64.das`).

- **A call of native code by its address passes the arguments through memory.** An `invoke`
  of a function or of a lambda reaches native code at the entry the interpreter uses: the
  caller writes each argument to the outgoing array, and the callee's wrapper loads it back
  into the register its native entry takes it in (`call_native_code`, `lay_wrapper`,
  `asm/jit_x64.das`). The wrappers are 2% of the time the JIT takes to compile a program when
  it is native code itself, the calls C++ makes included. The change: the caller tells a
  function of its own blob by its address, reads the native entry from a word laid ahead of
  the wrapper, and calls it with the arguments in their registers.

- **A function with the interpreter's entry alone never sets the stack limit.** With
  `options jit_max_stack_size`, the wrapper of a function with a native entry says where the
  machine stack ends; a function with more parameters than registers, or with a parameter of
  more than 8 bytes, has no wrapper and only checks (`open`, `asm/jit_x64_frame.das`). C++
  calling such a function first, with no other native entry open, runs it unchecked. The
  change: its prologue sets the limit when none is set and its ways out put it back.

- **The JIT driver compiles inside each program's module walk.** It is the walk's last module
  (`src/ast/ARCHITECTURE_COMPILE_MODULES.md#jit-driver`, repo root), so it compiles no macro
  module of the program, and every program of a process that compiles many walks it again. The
  change: the driver compiles once per process, ahead of the program and outside its module
  graph, and keeps its own context.

- **A function the JIT compiles still gets an interpreter body.** `Program::simulate` builds
  every body and runs the init script, and only then calls the simulate macros
  (`src/ast/ast_simulate.cpp`, repo root), so `[init]` functions run interpreted too. The
  change: a callback on `AstSimulateMacro` ahead of the bodies. The first macro that takes the
  context compiles it, bodies are built for the functions that came back without native code,
  and native code is in place before the init script.

- **Macro modules run interpreted, the JIT among them.** `JitX64::simulate` returns at once for
  a macro context (`asm/jit_x64_link.das`), so the compiler that emits native code is itself
  interpreted for every program. The change, once the driver compiles ahead of the program:
  the driver compiles the context of each macro module compiled after it, and its own.

- **`-jit` picks this JIT only where the build has no LLVM.** A `[tune]` kernel is generated by
  the LLVM JIT alone and keeps its reference body here (`tune_other_jit_gate`,
  `modules/dasLLVM/daslib/llvm_tune.das`, repo root), which dasLLAMA cannot afford. The change
  waits on tuned kernels that are ordinary functions, not `[llvm_code]` generators.

- **On a fast-math host `a /= b` and `a / b` differ in bits.** `tests/jit_tests/arithmetics.das`
  skips its `test_div_equ` fuzz under this JIT where `HOST_FAST_MATH` is set: one spelling
  divides inline and the other reaches host code that a fast-math build compiles to a
  reciprocal multiply. The change: both spellings take one division, the host's.
