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

- **A float parameter travels in a general register.** A native entry takes a float or a double
  as its bits in the next general register, and the callee moves them to an xmm register
  (`lay_native`, `take_parameters`, `asm/jit_x64_frame.das`). The change: floats in the vector
  registers, measured over a layout band, since it moves every function's code.

- **A parameter of three small lanes keeps its function off the native entry.** A `byte3` or a
  `short3` held by value has no register form, so a function that takes one has the
  interpreter's entry alone and every argument of a call of it goes through the outgoing array
  (`lay_native`, `asm/jit_x64_frame.das`). The change: its 16 bytes in an xmm register.

- **A read of a reference that lives in a register is copied before it is followed.** A
  reference, a parameter passed by its address and the variable of a loop over an array move
  to a pool register first and are addressed through the copy (`home_use`,
  `asm/jit_x64_frame.das`). The change: the place is addressed through the variable's own
  register, as the place behind a pointer is (`behind_pointer`, `asm/jit_x64.das`).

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

- **`new` of a bound type that names no function to make one stays with the interpreter**
  (`bound_new`, `asm/jit_x64.das`).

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

- **The JIT compiles itself, and the macro modules of a program, only when asked.** Under
  `jit_self` it compiles its own macro context, and under `jit_macro_modules` each macro context
  made after that one (`src/ast/ARCHITECTURE_SIMULATE.md#simulate-owner`, repo root); both
  policies are off. Compiling itself is the same work in every process, and it is repaid only by
  a program large enough that a compiler some six times faster saves more than that work costs.
  The change: a rule that turns `jit_self` on by the size of the program, or the JIT's own
  native code kept between processes.

- **`-jit` picks this JIT only where the build has no LLVM.** A `[tune]` template stamps here
  for the features this JIT encodes, AVX2 at most (`tune_asm_jit`, `daslib/tune.das`, repo root),
  and a stamped kernel runs several times slower than the LLVM JIT's at the same features. The
  change: the encodings above AVX2, and shorter code for what the emitter gets.

- **An `[unroll_full]` loop in a stamped kernel keeps its counter** (`ARCHITECTURE.md#llvm-hints`),
  also one that came with a spliced helper. The unroller leaves a function whose shape a macro owns
  as written, because the GPU backends read `[unroll]` there. The change: a way for this JIT to say
  that nothing reads the body of a stamped kernel but itself. The unrolling alone is not a gain
  everywhere: of 110 rows of the kernel bench 38 get faster, by up to 80%, and 32 slower, by up
  to 58%.

- **A 64-byte wide vector lives in memory.** A vector of 32 bytes is a value in a ymm register
  (`ARCHITECTURE.md#wide-values`); one of 64 bytes is a place, worked 32 bytes a step. The
  change: EVEX encodings in the assembler, and the 64-byte vectors in zmm registers on a host
  that has them.

- **An operator's answer moves once more to its variable.** `let a = b + c` makes the sum in a
  register of the pool and moves it to the register `a` lives in (`lanes_over`,
  `asm/jit_x64_frame.das`; `binary`, `asm/jit_x64.das`). The compare, select, shuffle and shift
  bodies still copy an operand to a scratch register, and an operand in memory is loaded
  before the instruction, though the VEX form takes it unaligned. The change: the register a
  consumer names is the one the answer is made in, and those bodies take three operands.
