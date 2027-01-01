# Simulate headers - sanctioned hot-path additions

Contract: `ARCHITECTURE_COMMON.md` (repo root). The hot path is defined in
`ARCHITECTURE.md#hot-path-model`; this document is the ledger of the work added to it.

## Sanctioned hot-path additions {#sanctioned-hot-path-additions}

The ledger the checklist's hot-path rules route to. Each entry: what was added, where, why
correctness required it, and the alternative that was rejected.

- **The temp string flag**: its test, arm and finish are in `ARCHITECTURE_TEMP_STRINGS.md`.
- **The computed goto's label check** (`SimNode_Goto::eval` in `simulate_nodes.h`) - one load
  of the node's label-table pointer with a null test (a visitor simulating a lone expression
  hands the node no table), one compare against the count of labels the function declares, and
  one byte load from that table with its branch, on a computed `goto expr` only; a `goto label N`
  carries no check. Correctness required it because a labelled block takes a jump only to a
  label it holds and hands any other outward, so a target no block holds would otherwise leave
  the function silently, with `Context::call` clearing the flag and the caller reading an unset
  result.
  Rejected alternative: the throw the innermost labelled block used to raise for an index past
  its table, which is the check that also made it swallow every jump to an outer label.

- **Explicit string release** (`Context::freeString` in `simulate.h` and the nano
  shadow header) checks whether an owned allocation is queued for temporary disposal
  and clears that queue entry before freeing it. Otherwise, address reuse lets a later
  temporary release free a different live allocation. Cancelling only in the
  `delete_string` binding leaves direct C++ context calls with the same ownership bug;
  cancellation belongs to the shared allocation owner. A private inline
  `freeStringStorage<cancelPending>` helper owns validation, instrumentation and
  deallocation. Public `freeString` enables cancellation; `freeTempString` disables
  it because that caller replaces the queue entry itself. The compile-time parameter
  keeps ordinary temporary disposal on its existing operations.

- **`SetMod` on `SimPolicy_IntBin`** (`sim_policy.h`) - one compare-and-branch on the
  `a == INTMIN && b == -1` pair, matching the guard `Div`, `SetDiv` and `Mod` on the same
  template already carry. Correctness required it because x86 `idiv` faults on that pair
  rather than wrapping: without the override `SimPolicy_Int64` inherited
  `SimPolicy_Bin::SetMod`, whose only guard is `b == 0`, so `LONG_MIN %= -1` killed the
  process with SIGFPE in every build, and `INT_MIN %= -1` did the same wherever
  `DAS_FAST_INTEGER_MOD` is 0 - which `platform.h` sets for any host built `-ffast-math`.
  Rejected alternative: giving `SimPolicy_Int64` the double-division form `SimPolicy_Int`
  uses under `DAS_FAST_INTEGER_MOD`, which cannot hold an int64 exactly and is the reason
  that path is already disabled under relaxed math.

- **CRT scalar transcendentals** (`sim_policy.h`) - the scalar float arms of `Exp`, `Exp2`,
  `Log2` and `Pow` call the CRT; the `vec4f` arms stay on the vecmath polynomials, where
  four lanes amortize the setup. The lane trick's `v_set_x`/`v_extract_x` round-trip is a
  partial-register dependency chain scalar codegen does not break, so for these arms the
  CRT call is cheaper than the inlined polynomial - that is the rejected alternative. `Log2`
  is the one arm the swap does not speed up: it trades the `v_log2_est_p5` estimate for the
  exact answer the JIT already computes, so interp, AOT and JIT agree. `log`, `sin`, `cos`
  and `tan` stay on the lane, which is cheaper for them.

- **`v_pow_signed`** (`sim_policy.h`) - vector `Pow` xors back the sign `v_log2_est_p5` drops:
  the odd bit of `trunc(y)` shifted to bit 31, anded with x. A y past the range of int is an even
  integer and gives no bit. The SSE conversion answers INT_MIN for it, which is even already.
  The others answer INT_MAX, which is odd, so a build for aarch64, for WebAssembly or with the
  scalar backend zeroes such a y ahead of the conversion: an `abs`, a compare and an `and`.
  Rejected alternative: those three in every build, which an SSE build pays for nothing.
  `pow_est` is the same without the xor, which is `GLSLstd450.Pow` - undefined for a negative
  base, as GLSL leaves it.

- **Strict floats** (`fused_math.h`, `StrictExp` to `StrictPow` in `sim_policy.h`) - in a module
  with `options strict_math` `exp`, `exp2`, `log2`, `pow`, `tanh`, the inverse trigonometric
  functions and `hypot` of a float run the vector body on one lane, or `strict_fhypot`, where
  the plain node calls the C library. Correctness requires it because two C libraries differ in
  the last bit (`src/ast/ARCHITECTURE_STRICT_MATH.md#strict-floats`, repo root). Rejected
  alternative: the C library call of the entry above, cheaper for `exp`, `exp2` and `pow` and
  not the same on every box. The plain nodes are unchanged.

- **`lerp` rounds its product** (`Lerp` in `sim_policy.h`, `lerp_vec_float` in `aot_builtin_math.h`) -
  a product and a sum where a build whose vecmath fuses (aarch64, a default x86-64 build) had one
  fused step. Correctness requires it because the scalar arm and both JITs round the product.
  Rejected alternative: `v_madd`, which gives the vector arm other bits than the scalar arm and both
  JITs in a build that fuses.

- **Floats past the int range on SSE2** (`sse2_whole_internal` in
  `include/vecmath/dag_vecMath_pc_sse.h`, reached from `Floor`, `Ceil`, `Fract`, `Round`, `Floori`
  and `Ceili` of `sim_policy.h` and `vtrunc` of `aot_builtin_math.h`) - below SSE4.1, an and, an
  integer compare, a shift and a select per evaluation.
  Correctness requires it because the rounding goes through an int: 1e10 came back as -2147483648.0,
  -0.0 as 0.0, and `floori(-3e9)` wrapped to the largest int, where SSE4.1 and both JITs answer the
  smallest. Rejected alternative: the C library's `floorf` a lane, four calls for a vector.

- **`tanh` finds a NaN by its bits** (`v_tanh` in `include/vecmath/dag_vecMath_trig.h`, reached from
  `vtanh` of `aot_builtin_math.h`, and `v_tanh_unfused` in `vecmath_unfused.h`, reached from
  `strict_tanh` of `fused_math.h`) - an and and an integer compare where a float compare of the value
  with itself is enough in a precise build: one to three more instructions of about sixty.
  Correctness requires it in a build with fast math, which folds the float compare away and
  answers 1.0 for a NaN. Rejected alternative: the float compare outside fast-math builds, one more
  difference from upstream vecmath.

- **The reinterpret-slot wrapper** (`SimNode_ReinterpretSlot` in `simulate_nodes.h`) - one
  virtual call and a `vec4f` round-trip on a value `reinterpret` whose target reads a different
  eval slot, when its operand is a C++-bound call (an extern, an intrinsic, an operator lowered
  to one), a function address (`@@f`), or may hand the typed eval on to one of them: a cast, an
  arm of `?:`, the default of `??`, a fastcall, whose body is one expression and gets the eval
  its call was asked for. The expression a fastcall returns is judged by the same rule, and a
  fastcall inside it counts as such a call. There always is one: inference refuses a `void`
  operand. Any other operand simulates to the operand node alone.
  Correctness required it because such a node answers only some typed evals - `DAS_NODE`
  defines `eval` and one `eval<Kind>` - so `reinterpret<int?>(f())` of a `uint64` extern asked
  `evalPtr` of a node that throws on it. Rejected alternative: every typed eval on every bound
  call node, which multiplies the extern template instantiations by the eight slots.

- **The call-depth counters' and the JIT stack floor's save and restore at every panic
  handler** - one load each of `Context::fastCallDepth`, `framedCallDepth` and `jitStackFloor`
  at the entry of `SimNode_TryCatch::eval`, its debugger twin, `das_try_recover`
  (`src/simulate/simulate_exceptions.cpp`, repo root), `jit_try_recover`
  (`src/builtin/jit_runtime.cpp`, repo root) and the `evalWithCatch` / `runWithCatch` family,
  held across the `setjmp` or `try`, and one store each on the catch path, cap or limit set or
  not. Correctness requires it because a panic is a longjmp that runs no frame's epilogue: a
  checked node's decrement and a native entry's floor restore are skipped, and the handler is
  the only place to put them back (`ARCHITECTURE.md#fastcall-depth-guard`,
  `ARCHITECTURE_JIT_STACK.md#jit-stack-guard`). Rejected alternatives: a save guarded on the
  cap or the limit is a branch for the same load; an RAII guard runs no destructor under longjmp.

- **`das_setjmp` / `das_longjmp`** (`misc/platform.h`) - every panic handler arms and fires
  through them. On Darwin they are `_setjmp` / `_longjmp`: the plain `setjmp` saves the signal
  mask through a syscall (~200 ns against ~2 ns), and every jobque team chunk runs under
  `runWithCatch`, so a sub-microsecond decode chunk paid it per chunk. No signal handler
  longjmps into a panic handler, so the mask never needs restoring. Elsewhere they are the
  plain calls - glibc's `setjmp` saves no mask, and the MS CRT has no `_longjmp`.

- **`das_ordered2`** (`aot.h`) - a function the AOT emitter wraps around any binary op whose
  operands are not both side-effect-free. It takes the op and one thunk per operand, and runs
  the thunks in two declarations, which C++ sequences left-to-right; a plain call argument
  list or binary operator is unsequenced, and the interpreter and JIT both evaluate
  left-then-right. Not a braced aggregate init: that is sequenced too, but MSVC x86 (19.40 to
  19.44, /O1 or /O2) fails with C1001 on it when an impure operand sits in a loop.
  Optimized builds flatten the wrapper to nothing; an unoptimized AOT build pays a copy of
  both operand values plus three lambda frames per wrapped op. Ops whose policy operands need a
  ref cast decline the wrapper and keep the plain unordered emission. Rejected alternative:
  hoisting operands to named temporaries in the emitter, which needs statement-position
  rewriting the textual visitor cannot do inside an expression.

- **Member `fn` on the extern-call nodes** (`interop.h`: `SimNode_ExtFuncCall`,
  `SimNode_ExtFuncCallAndCopyOrMove`, `SimNode_ExtFuncCallRef`) - the function pointer is
  a runtime member so all binds of one signature share a single node instantiation, which
  is what shrinks module binaries (bind-heavy shared modules measure -5..-24%) and halves
  per-bind compile time. Cost per evaluated extern call: one member load plus an indirect
  call in place of a direct, potentially inlined one - measured at 3-4.5% on loops that
  are nothing but extern calls, noise on real programs (dasProfile lane medians >=1.00).
  Binds that need the old profile opt into the NTTP flavor (`addExternInline` ->
  `SimNode_ExtFuncCallInline`; the modules `src/builtin/REVIEW.md` names bind that
  way by policy). The cmres and ref flavors have no NTTP twin yet, so those
  binds pay the indirect call unconditionally. Cross-slot and lattice typed reads route
  through the base as `cast<Carrier>::to(this->eval(ctx))` - a second virtual dispatch
  plus a vec4f round-trip on paths that are rare by construction (the compiler emits the
  matching slot; only uint-index reads and value reinterpret land here). Rejected
  alternative: keeping the per-function NTTP matrix everywhere - master's shape, ~24KB of
  object code and ~11ms of compile per bind, mostly duplicated typed-eval stubs.

- **Typed evals on the function-address const nodes** (`simulate_nodes.h`:
  `SimNode_FuncConstValue`, `SimNode_FuncConstValueMnh`) - `evalPtr`, `evalInt64` and
  `evalUInt64` route through the base as `cast<CTYPE>::to(eval(context))`, a second virtual
  dispatch plus a vec4f round-trip. Correctness requires them because without them those
  three slots assert and return 0, which in a build with `DAS_NO_ASSERTIONS` is a silent null:
  `reinterpret<uint64>(@@fn)` written on the address-of expression is typed uint64, so every
  store of it - a local, a field, an array element, an arithmetic operand, a return - reads the
  uint64 slot, while JIT and AOT already answer the address. The slots widen by value:
  `cast<SimFunction *>::from` fills a whole vec4f, so a 32-bit host reads the pointer
  zero-extended. The same cast on a `function` parameter or local is a different path:
  `reinterpret` relabels memory at the target's width, and on a 32-bit host that reads four
  bytes past a 4-byte slot. The inliner turns a parameter into exactly such a local. The
  portable handle spelling is `intptr`, which switches on `sizeof`. Rejected alternative:
  rejecting the cast during inference, which would break the reverse spelling and the two
  tiers that already answer correctly.

- **The pending label around a `finally`** (`Context::withPendingJumpHeld` in `simulate.h`, which
  `SimNode_Final::evalFinal` and `evalFinalSingleStep` call) - one load and one store of
  `gotoLabel` per evaluation of a block or a loop pass with a `finally`, beside the ones that put
  `stopFlags` aside; the two fields are neighbours, and arm64 moves them as one pair. Correctness
  requires it because a `finally` that runs a `goto` of its own, or a generator, overwrites the
  label of the `goto` that is leaving, and the function then returns without running the rest.
  Rejected alternative: saving the label only when `stopFlags` holds `jumpToLabel`, which puts a
  branch in place of the load and the store.

- **The `finally` of a loop over more sources than `MAX_FOR_UNROLL`**
  (`SimNode_ForWithIteratorBase::evalSlow` in `src/simulate/simulate.cpp`) - one `evalFinal` and one
  test of `stopFlags` per pass, where one `evalFinal` ran after the loop. Correctness requires it
  because a `finally` runs on every pass, as it does in the unrolled loops. Rejected alternative: a
  second copy of the loop for a body with no `finally`, for one test a pass in a loop this wide.

- **The unwind check on `das_final_call`** (`aot.h`) - under `DAS_ENABLE_EXCEPTIONS` only, the
  guard stores `std::uncaught_exceptions()` when it is built and compares it again in its
  destructor: two calls, a compare and a branch per evaluation of a block with a `finally`.
  Correctness requires it because the unwind of a panic otherwise runs the block, which no other
  tier does and which ends in `std::terminate` when the block panics again (`#aot-finally-unwind`).
  Without the flag the guard is the old one. Rejected alternatives: a `noexcept(false)` destructor,
  which still runs the block during the unwind; and an emitter that writes `finally` as explicit
  calls at every exit instead of a guard, a rewrite of every `return`, `break` and `continue` path
  in `daslib/aot_cpp.das` for the same behavior.

- **A NaN constant written by its bits** - AOT writes a `float` or `double` NaN constant as
  `wide_bits<T>(<bits>)` (`to_cpp_float` / `to_cpp_double` in `src/simulate/runtime_string.cpp`),
  a `memcpy` from an integer literal, where it wrote the `NAN` macro. MSVC and clang-cl at `/O2`
  compile it to the same one constant load the macro gave, and MSVC's float `NAN` was a double
  expression with a conversion each way, which the bits form drops. Correctness required it
  because no C++ literal spells a NaN's sign and payload, so `NAN` turned every NaN the constant
  folder produced into one fixed value and AOT disagreed with the interpreter and the JIT.
  Rejected alternative: `das_reinterpret<T>::pass` of the literal, a pointer pun that returns a
  reference to a temporary.

- **The type hash and the variant index in `binary_save` / `binary_load`** (`BinDataSerialize` in
  `src/simulate/bin_serializer.cpp`) - one 8-byte write, or read and compare, per call, and per
  variant value one 4-byte write, or read with a range check and a `memset` when the active member
  changes. The hash per structure, array, fixed array, handled value and enumeration value is gone.
  Correctness required both: the per-level hashes refused valid data and accepted changed
  structures, and without the index data loaded into whichever member the destination had active.
  Rejected alternative: keeping the per-level hashes beside the one at the start, which checks the
  same facts again for every element.

- **The null test of a small block** (`MemoryModel::allocate` in `src/misc/memory_model.cpp`,
  reached from `Context::allocate` on a persistent heap) - one branch on every allocation of up to
  256 bytes, before the used total is raised. Correctness requires it because a deck the system
  refuses has no block to hand out, and the used total would keep the bytes. Rejected alternative:
  raising the total first and taking it back on a null, the same test with a second write.

- **The jump to the collection that answers** (`Context::collectHeap` in
  `src/simulate/simulate_gc.cpp`, reached from the das `heap_collect`) - one jump to
  `Context::tryCollectHeap`, ahead of a mark of the whole heap. Correctness requires a collection
  that answers because `heap_collect_if_needed` tells the program whether one ran. Rejected
  alternative: a `bool` return on `collectHeap` itself, which breaks a module built against the
  `void` one - a missing symbol on Windows, an undefined answer elsewhere.

- **The call to the mark and sweep, and the test of its report** (`Context::tryCollectHeap` in
  `src/simulate/simulate_gc.cpp`) - one call, an empty string and one branch, ahead of and after a
  mark of the whole heap. Correctness requires them because the error for a dangling pointer is a
  `longjmp` where C++ exceptions are off, so it is raised only once the walker and the debug-agent
  guard are destroyed. Rejected alternatives: raising it inside, which left the walker in the list
  of live objects, and carrying the text on the string heap, which a debug agent can collect.

- **The null test of a served block** (`countServed` in `heap.h`, reached from `Context::allocate`
  and `Context::reallocate`) - one branch on every heap allocation, before the statistics that were
  written ahead of the call; a reallocation returns here for it instead of jumping into the model.
  Correctness requires it because a program can catch a refused request, whose bytes then stayed in
  the statistics. Rejected alternatives: counting first and taking it back on a null, and a common
  path without a call in front of an out-of-line slow one; neither measured faster.

- **The size test of a memory request** (`allocateHeapMemory` in
  `include/daScript/misc/memory_model.h`, reached from the das `malloc`, and from
  `MemoryModel::allocate` for a block over 256 bytes) - one compare and one branch on a 32-bit
  build; a 64-bit build folds them away. Correctness requires it because a bare cast to `size_t` cuts
  a 64-bit size, and the program gets a shorter block than it asked for. Rejected alternative: a
  test in `malloc` alone, a second copy of the one the heap needs.

- **The check of a `format` string** (`printf_format_of` in
  `src/builtin/module_builtin_string.cpp`, reached from the `format` and `format_and_write`
  templates of `aot_builtin_string.h`) - one walk over the format string and one `string` copy of
  it per call, ahead of the `snprintf`. Correctness requires it because `snprintf` reads its
  arguments as the format string says: a second conversion, or one of the other kind, reads a value
  nobody passed, and a 64-bit value needs a length prefix that differs between platforms. Rejected
  alternative: a check at compile time, which sees only a constant format string.

- **The zero test of `das_clz` and `das_ctz`** (`misc/platform.h`, reached from `clz` and `ctz` in
  `aot.h`) - one compare per call. Clang drops it on arm64 and on x86-64 with LZCNT and BMI, and
  turns it into one move of a constant on a baseline x86-64. Correctness requires it because the
  builtins and `_BitScanReverse` leave the answer for zero undefined, where the JIT answers the
  width of the type. Rejected alternative: the test in the four `aot.h` wrappers alone, which leaves
  the other callers with the undefined answer.

- **The `FuncInfo` of a compiled block** (`jit_make_block` in `src/builtin/jit_runtime.cpp`, repo
  root) - one null test each time compiled code makes a block. Correctness requires it because the
  stack walkers read the frame size from the block's `FuncInfo`, and without one `heap_collect`
  loses its place on the stack and frees live arrays. Rejected alternative: a null test in every
  stack walker, which still has no frame size to step over.

- **The barrier of `SimPolicy_MathVecU::OpaqueBits`** (`sim_policy.h`) - an empty asm on the `vec4i`
  cast of the first operand of `Min` and of the operand of `Sign`, and so of `Clamp`, in clang SSE
  and NEON builds only. It emits no instruction: `Min`, `Max` and `Clamp` have the same instructions
  as without it, and `Sign` the same in a default build and fewer under fast math. `Sat` calls
  `Sign` in every build, a compare, an and and a xor in place of one `v_minu`; no daslang function
  reaches it. Correctness requires it because under fast math (`DAS_FAST_MATH`) clang marks each
  `vec4f` `nofpclass(nan inf)` and folds the zero test of a lane (`x != 0`, or `umin(x, 1)` with a
  known 1) to `llvm.is.fpclass`, which answers 0 for a lane whose bits form a NaN or an infinity.
  Rejected alternatives: `#pragma clang fp` and `float_control(precise)`: in clang 23 a function in
  either region still gets a `nofpclass` parameter, and its zero test still folds, as the pragmas
  change only the flags of the operations in the region; a barrier on both `Min` operands, which
  made the wide forms spill registers.
