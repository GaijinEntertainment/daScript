# dasLLVM Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture
docs: `ARCHITECTURE.md`, `ARCHITECTURE_CODEGEN_IDENTITY.md`,
`ARCHITECTURE_DEBUG_INFO.md`, `ARCHITECTURE_EXE.md`, `ARCHITECTURE_FAST_MATH.md`,
`ARCHITECTURE_JIT_ENTRY.md`, `ARCHITECTURE_LIB.md`, `ARCHITECTURE_SOLID_CONTEXT.md`,
`ARCHITECTURE_STAMPED_KERNELS.md`, `ARCHITECTURE_TARGET_FEATURES.md`, `ARCHITECTURE_VECTOR_MATH.md`,
`ARCHITECTURE_WIDE_VECTORS.md`. Planned work: `LEDGER.md`.
The `tests/` subfolder has its own checklist, `tests/REVIEW.md`: a `[test]` file, or a file that
exists only for tests to build, run or require (a program root, a client, a fixture module),
answers to it wherever the diff puts it under this module, and to this checklist as well.

- **A diff that changes the body the JIT emits for a function carrying `[llvm_code]` is reviewed
  with `skills/tune.md`.**

- **A change to any file under this module but a `.md` runs the module-owned suite (command
  and build gate: `tests/README.md` here).** CI runs some test files of that suite only nightly,
  so before merge this run is the only one that covers every one of them.

- **A change to a file under `daslib/` here that `EMITTER_FILES`
  (`tests-cpp/small/test_jit_emitter_pin.cpp`, repo root) names also runs
  `dastest/dastest.das -jit -- --test tests` (repo root).**

- **A diff that adds or changes, in a file outside `tests/`, a branch keyed on a fact of the machine
  or of the running binary - what `get_platform_name()`, `get_architecture_name()`,
  `cpu_supports()`, `cpu_features_native()`, `math_is_fused()` or `LLVMGetHostCPUFeatures()`
  returns, `HOST_FAST_MATH`, a constant of the `jit` module, or a value built from one of these,
  even one a host target's `JitTarget` holds - runs the module-owned suite with a binary and on a
  machine that take that branch, when a build whose target is its own host can take that branch, and
  names in the PR body the cell of that run that executed the changed arm.** A child run under a
  forced CPU feature (`DAS_JIT_ARM64_FORCE_FEATURES`, `DAS_JIT_X64_FORCE_FEATURES`) that reaches the
  branch's code counts as such a run.

- **A diff that adds or changes, in a file under `tests/`, a branch keyed on a fact of the machine
  or of the running binary runs that file with a binary and on a machine that take each arm, when
  the branch does more than skip a test.** A child run under a forced CPU feature that reaches the
  arm counts as such a run.

- **A diff that changes which arm a non-host triple selects in a branch keyed on the target
  triple (a key added, changed or removed), or changes code only a cross target's arm reaches,
  records in its PR body the `--jit-target=<triple>` command that reached the changed arm: an
  `-exe` build, or a `--jit-compile-only` run when the arm sits in the code-generation
  permutations a `[tune]` function races, which an `-exe` build replaces with reference
  bodies.** The suite runs on the host, so another target's arm is checked only by a command
  built for it.

- **A PR body that records a `--jit-compile-only` cross-target run also records, beside it, a
  run of that code on a box of the target, or the statement that no such box ran it.** A
  compile-only run shows the code emits, never that it runs.

- **A diff that adds work to, or moves work within, what `run_jit` (`daslib/llvm_jit_run.das`)
  or `run_jit_linked` (`daslib/llvm_jit_link.das`) runs between its first timer and the
  `LLVM JIT time:` report - in its own body or in any function it calls - prints a number that
  covers that work on every path that runs it: a line of its own, or the line of a phase that
  contains it, while that line still prints.** When one compile does the same work twice (a link
  that falls back to the emitter computes the plan a second time), each run prints its own number
  (`ARCHITECTURE.md#jit-timing-contract`).

- **A change that alters the machine code the JIT emits for a function the JIT cache serves -
  from the DLL cache or the split-obj cache - without moving every key that can serve it, the
  DLL key `jit_dll_basename` (`daslib/llvm_jit_plan.das`) builds and each split partition's key
  `run_split_codegen` (`daslib/llvm_jit_run.das`) builds, bumps `LLVM_JIT_CODEGEN_VERSION`
  (`daslib/llvm_jit_plan.das`)** (`ARCHITECTURE.md#codegen-tier`). A key that does not change
  serves the old machine code back, and an edit of an emitter source moves the DLL key alone.

- **A diff that adds or changes an extern slot name - one `DllExternResolver`
  (`daslib/llvm_jit_plan.das`) binds a slot through, from a `UidNodes` getter
  (`daslib/llvm_dll_utils.das`) or an `FN_JIT_*` name function (`daslib/llvm_jit_plan.das`) -
  builds it only from fixed text and what the slot binds: the mangled name or mangled-name hash of
  the callee or type, or the key `Type` of the table a table helper serves**
  (`ARCHITECTURE_CODEGEN_IDENTITY.md#extern-slot-names-key`). An AST node's printed text, its
  address or a number a walk gave it can change while the code stays the same, and the cache then
  recompiles that code or serves an object without the name the load looks up.

- **A diff that adds or changes an extern slot name - one `DllExternResolver`
  (`daslib/llvm_jit_plan.das`) binds a slot through - gives two slots that can hold different
  addresses two names** (`ARCHITECTURE_CODEGEN_IDENTITY.md#extern-slot-names-key`). Every use of
  one name shares one slot, so an `at` slot named without its index type calls one index type's
  function for the other.

- **A diff that adds a kind of extern slot - a `UidNodes` getter (`daslib/llvm_dll_utils.das`) or
  `FN_JIT_*` name function (`daslib/llvm_jit_plan.das`) that `DllExternResolver` binds a slot
  through - adds to `other_slots` in `tests/_slot_names_fixture.das` a statement that makes the
  resolver bind a slot of that kind, in the same change.** `tests/llvm_jit_cache.das` folds
  `other_slots` in a second process and requires the same value, so a name that changes from run
  to run fails there.

- **A diff that adds an input that can differ between two functions of one compile, that the JIT
  emitter reads, and that the function's AOT hash does not cover - an input the interpreter
  never reads - folds it into `fold_jit_only_inputs` (`daslib/llvm_jit_plan.das`) in the same
  change, and the fold's result changes when the input moves from one function to another**
  (`ARCHITECTURE_JIT_ENTRY.md#hint-folds`). A `LLVM_JIT_CODEGEN_VERSION` bump re-keys once, so
  adding or removing the input on a function afterwards still serves the old machine code back.

- **A diff that puts a function on the jit finalizer's path - `free_jit_context`
  (`daslib/llvm_jit_link.das`) and every function it calls - marks that function `[no_jit]`.**
  The finalizer is program code, so a function without `[no_jit]` on its path joins every
  jitted program's DLL (`ARCHITECTURE_JIT_ENTRY.md#jit-set-exclusions`).

- **A function on the jit finalizer's path - `free_jit_context` (`daslib/llvm_jit_link.das`)
  and every function it calls - never calls a function written in das in another module; it
  calls the C++ externs that function wraps.** A das helper from another module cannot be
  marked `[no_jit]` from this module.

- **A diff that adds to a JIT cache key an input that is the same for every function of one
  compile - a fact of the build, the host, the configuration or the program's options, wherever
  those options are written - folds it inside `jit_env_salt` (`daslib/llvm_jit_plan.das`), never
  directly into either JIT key - the DLL key or the split-obj key
  (`ARCHITECTURE_CODEGEN_IDENTITY.md#split-obj-cache`).** The salt feeds both keys, and an input
  folded into one but not the other links stale objects. One module's source, and a file that
  module's macros pin, are not such an input: the sources key of that module's partition, and of
  every partition that requires it, already folds them.

- **A diff that changes the sources term of the DLL key (`program_sources_key`, which the plan
  in `daslib/llvm_jit_plan.das` passes to `jit_dll_basename` as `sources_key`) or of a split
  partition's key (`module_sources_key` in `run_split_codegen`, `daslib/llvm_jit_run.das`) keeps
  the DLL key folding, for every das module of the program's library, its source, the files its
  macros pin and every policy that changes the code compiled from it, and folds each of those also
  into the key of every partition whose module is that module or requires it**
  (`ARCHITECTURE_CODEGEN_IDENTITY.md#sources-key`). A key that misses one of them serves stale
  machine code after that input's edit.

- **A macro under this module's `daslib/` that reads a file at compile time registers it with
  `add_module_cache_dependency` before any early return, in the same change.** An unpinned
  compile-time file read serves stale macro output from the module cache until an unrelated
  source file changes - silently.

- **A diff that adds a `-lib` entry point, or work to one, keeps three behaviors (`<P>` is
  the library's export prefix): a raise reaches the caller as a return value, never as an unwind;
  `<P>_create` returns null instead of aborting; and `<P>_destroy` calls the program's
  `[finalize]` and `[shutdown]` functions itself** (`ARCHITECTURE_LIB.md#lib-runtime-scope`). A
  library is called by code that cannot catch anything, and the runtime's own shutdown finds no
  jitted `[shutdown]` function.

- **A `-lib` build path a diff adds or changes that writes no artifact and exits 0 is a defect -
  exit non-zero instead.** A build rule reads the exit code, and a silent success lets
  it link the previous run's library against this run's header.

- **A diff that adds an override knob, or gives one a new effect, adds the knob or the effect to the
  inventory in `ARCHITECTURE.md#override-knobs` and logs a line naming the knob where it takes
  effect (where a caller acts on it, when the diff only adds a way to read it) in the same change.**
  An override knob is an environment variable, a command-line flag, an `options _jit_*` name a
  script can pin, or an exported runtime setter that changes what a build compiles, tunes, or emits
  beyond the defaults of its output kind (`-jit`, `-exe`, `-lib`). Choosing the output kind is not
  one; choosing the target machine, or writing nothing, is. An argument of `[tune]`, a `[tune_*]`
  annotation, `[llvm_code]` or `[hint]` is not one.

- **An instruction a diff makes the JIT build (`daslib/llvm_jit.das`; not one that a pass over
  finished IR puts in place of an instruction it removes) in the entry block of a function whose
  body das statements emit - the impl half of a generated function pair (the body the wrapper half
  calls), or a block body - carries no debug location, and one it builds in a loop's latch (the
  block that jumps back to the loop head) carries the loop's own line.** Both places are filled out
  of das statement order, and an instruction that keeps whatever location was current when it was
  emitted moves a `break file:line` stop onto a statement that has not run
  (`ARCHITECTURE_DEBUG_INFO.md#di-variable-locations`).

- **A diff that adds a teardown step to `reset_jit_globals_after_failure`
  (`daslib/llvm_jit_run.das`) puts it after the `di_finalize()` call.** A DIBuilder writes into
  the LLVM module it was created for, so finalizing one whose module an earlier step already
  disposed of reads freed memory.

- **Never call `LLVMSetIsInBounds` - build the GEP in-bounds with `LLVMBuildInBoundsGEP2` (the
  `llvm_boost` wrapper's `inbounds` default) instead.** A constant-folded GEP is a
  `ConstantExpr`, and the setter's cast writes through the wrong type into it
  (`ARCHITECTURE.md#gep-constant-fold`).

- **A feature name a diff under this module, `tests/` included, adds to a `requires=` list has
  its cpuid line in `das_cpu_supports` (`src/simulate/cpu_supports.cpp`, repo root) in
  the same diff**
  (`ARCHITECTURE_TARGET_FEATURES.md#x64-tier-gates`, which ledgers the one test sentinel). A
  name the cpuid table does not know answers false on every box, so every perm that requires it
  silently declines to its fallback and no error names the cause.

- **An emitter under `daslib/` that uses a call's name as a KEY - an intrinsic-name fragment, a
  lookup-table key, a branch on one spelling - reads `expr.func.name`, never `expr.name`;
  `expr.name` stays only in a diagnostic or an LLVM value name, where it is what the user
  wrote.** The dispatch tables key off the declaration, so a call site can still spell itself
  module-qualified.

- **A diff that adds or changes an emitter of a `math` function in `daslib/llvm_jit_vecmath.das` or
  `daslib/llvm_jit_intrin.das` fuses a product that can round with the sum that takes it, through
  `v_madd` of the first file, where the runtime's body writes the two as one `plain_mad`, `v_madd` or
  `v_nmsub`, as one `madd` or `nmsub` of `vecmath_ieee` (also spelled `op::`), or, on x86-64 alone,
  as one `v_msub`, and nowhere else** (`ARCHITECTURE_VECTOR_MATH.md#vector-poly-fusion`). A step
  fused on one side only moves the last bits of the result, and the interpreter's and AOT's answers
  do not move with it; aarch64 writes `v_msub` as a product and a difference.

- **A diff that adds or changes a `v_madd` call of `daslib/llvm_jit_vecmath.das` or
  `daslib/llvm_jit_intrin.das` passes `true` for `in_strict_too` where the emitted overload is
  registered without `withStrictNode` (`include/daScript/ast/ast_interop.h`, repo root), and never
  where it is registered with it.** `withStrictNode` gives an overload a second runtime function
  for modules with `options strict_math`; without it such a module runs the plain function, which
  fuses the step as it does in any other module (`ARCHITECTURE_VECTOR_MATH.md#vector-poly-fusion`).

- **A diff that makes `daslib/llvm_jit_vecmath.das` or `daslib/llvm_jit_intrin.das` emit a function,
  or a type or vector width of one, that it did not emit before, and whose runtime body has a
  `plain_mad`, `v_madd`, `v_nmsub` or `v_msub`, or a `madd` or `nmsub` of `vecmath_ieee` (also
  spelled `op::`), with a product that can round, and that emits this step without `true` for
  `in_strict_too`, leaves that overload registered through `withStrictNode`
  (`include/daScript/ast/ast_interop.h`) with a function that is or reaches a `strict_*` function,
  or an `_unfused` or `_strict` body, of `include/daScript/simulate/`, and rounds each such product
  and its sum apart.** The JIT rounds them apart under `options strict_math`. A product by a power
  of two can round only if it overflows, or if the power is a fraction and the product underflows.

- **A diff that changes the machine code a twinned emitter produces - its body, the arm a call
  selects, or the feature set its output is lowered under - leaves that code run, over the operand
  range it serves (every vector width for a vector emitter, every value for one over 8-bit
  operands, each operand class its arms branch on otherwise), by a row of
  `tests/math_bits/_program.das` (repo root), run with and without `options strict_math`, never
  with fast math, or by a `[test]` comparing its result with the interpreted one, or both with one
  expected bit pattern, adding what is missing.** A twinned emitter - a `daslib/llvm_jit_intrin.das`
  table row, a `daslib/llvm_jit_vecmath.das` function, an `[llvm_code]` generator, a `def template`
  clone - emits a call the interpreter also answers.

- **A diff that lets a class copy - a callee `generate_class_copies` (`daslib/llvm_jit.das`)
  compiles again for a fat clone's class - be emitted in a compile the JIT cache serves (the DLL
  cache or the split-obj cache) is a defect; class copies stay in the `-exe` and `-lib` builds a
  fat clone is made for** (`ARCHITECTURE_STAMPED_KERNELS.md#fat-class-copies`). A copy reads its
  callee's marks into its caller's code, and the cache keys fold only each function's own, so a
  cached copy would outlive a change to its callee.

- **Weakening `REVIEW.das` (beside this file) is a defect** - dropping a check, shrinking a
  scanned set or the tracked-fixture directory list, widening an exemption list without the
  reason for the exempted input beside it, or a finding text that no longer names what failed.

- **A walk over the program's modules in this module's `daslib/` that leaves a module out by
  `moduleFlags.builtIn` alone is a defect - a promoted das module (`module X shared`) is
  builtIn too; a walk that means the C++ modules tests `builtIn && !promoted`**
  (`ARCHITECTURE_EXE.md#exe-global-init-walk`). A promoted module's global initializers are program
  code, and a walk that skips them leaves the address globals they need null in the exe.

- **A diff that adds or changes a feature string holding the names of `DAS_JIT_X64_FORCE_FEATURES`
  or `DAS_JIT_ARM64_FORCE_FEATURES` - one built from `forced_plus_features` or
  `target_plus_features` (`daslib/llvm_jit_common.das`) - puts those names last.** LLVM's
  `SubtargetFeatures` takes the last occurrence of a name, so a `-x` of host detection after a
  forced `+x` silently turns it off.
