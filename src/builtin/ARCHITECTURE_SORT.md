# src/builtin - sorting

Companion to `ARCHITECTURE.md`; each section is cited by its anchor.

### `sort` with a block literal under the JIT {#sort-inline-under-jit}

`sort(a, cmp)` is a call rewrite: `BuiltinSortFunctionAnnotation::transformCall`
(`module_builtin_runtime_sort.cpp`) names the builtin that sorts the element type. The
runtime's sort (`das_sort`, `include/daScript/simulate/das_qsort_r.h`) calls `cmp` through the
block once a comparison. The loop is in the runtime and the compare is in das code, so the JIT
cannot compile one into the other.

In a function the JIT compiles, the rewrite names `_builtin_sort_inline`
(`daslib/builtin.das`). It is the same sort written in das: an introsort with a block
partition from 128 elements, a Hoare partition below that, an insertion sort below 24 and a
heapsort when the depth limit runs out. It and its helpers are `[inline]`, so the sort and the
body of the block are spliced into the caller, and LLVM compiles the compare into the loops.

`sortsInline` takes the das sort when all of these hold:

- The compare is a block literal. A block held in a variable is an indirect call wherever the
  sort is, so a copy of the sort gains nothing.
- The element is a string, or is pod and copyable, and is not a fixed array. The das sort
  holds elements by value: the pivot, and the element an insertion moves.
- The literal sits in a function (`ExprBlock::inFunction`), and that function is not
  `[no_jit]`.
- `policies.jit_enabled` is set and `policies.jit_emit_object` is clear: the code is
  compiled to run in this process. An AOT build has the first clear and keeps the runtime's
  sort, where the compare is a C++ lambda the compiler inlines. An object the LLVM backend
  emits (`jit_emit_object`) is linked by semantic hash to a program that is compiled with no
  JIT, so its functions keep the AST that program has. A program compiled under
  `policies.aot` in a binary with AOT code (`has_aot_stubs`) links by the same hash and keeps
  the runtime's sort too, in the functions the JIT compiles as well: the rewrite runs before
  the link, so it cannot know which functions will have no AOT code.
- The program is not a macro module (`Program::needMacroModule`). Macro code runs in the
  interpreter, and there the das sort is slower than the runtime's.

Every call site holds its own copy of the sort. `sort_noinline` is `sort` whose rewrite never
takes the das sort (`builtin_array_sort_noinline`): for a call the interpreter runs under the
JIT - a helper module only macro modules use, a function the JIT declines - and for a call
where the copy is not wanted.

The insertion pass of the das sort holds one element and shifts the others, where the
runtime's sort swaps neighbours. LLVM compiles a swap of two 4-byte neighbours into one 8-byte
load and store of the pair, and the load of the next step overlaps that store, so each step
waits for the store to retire.
