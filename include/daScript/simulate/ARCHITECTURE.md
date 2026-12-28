# Simulate headers - architecture notes

## The hot-path model {#hot-path-model}

The interpreter's throughput is a handful of functions: the `SimNode::eval*` methods
(`simulate_nodes.h`, `runtime_*.h`, the extern-call nodes in `interop.h`), the helpers those methods
call on every evaluation, such as `Context::allocate`, the functions and templates under this folder
that AOT-generated code calls each time it evaluates the expression the call was generated for, and
the dispatchers `Context::callOrFastcall` / `callWithCopyOnReturn` / `invoke` / `invokeEx`
(`simulate.h`).
Work added there runs once per evaluated node, so a single load, branch, or counter taxes
every program on every step. Amortized container work - growth in `src/simulate/runtime_array.cpp`
(repo root) / `runtime_table.h`, reached from eval nodes but running once per capacity change - is outside
the hot set; its cost is judged against the allocate/copy/rehash it rides.

Added hot-path work is any per-evaluation operation the old body did not have: a load, branch,
call, copy, or counter, a direct call made indirect, a static dispatch made virtual, an unboxed
value made a boxed round-trip. A body that gains one is added work even at no measured cost, and
a replacement body that performs the same operations and measures no slower is not. A diff shows
source, not the optimized codegen the shipped build runs, so whether added work costs anything is
shown by the emitted codegen or by a measurement against the code it replaces. The cost baseline
is code that answered correctly: a slot that returned a wrong constant costs more once it
computes the right one, and that cost is the fix, not a regression.

## Table key hashing

A table key hashes on every rail as the interpreter's table node hashes it. A builtin key type -
`heap.h`'s `makeTableKeyNode` list: scalars, vectors, wide vectors, ranges, strings, pointers -
hashes as itself, `hash_function(context, key)`: `hash_uint32`/`hash_uint64` for the scalar and
range specializations, `hash_blockz64` for strings, `hash_block64` over `sizeof(key)` bytes
otherwise (8 for an `int2`, 12 for a `float3`). A handled key - a `ManagedValueAnnotation<OT>`
such as `Time` or a module's id type - hashes as its workhorse, `WrapType<OT>::type`, because
that is the das value type the annotation declares (`makeValueType`) and what the compiler casts
the key to before the node hashes it; `EntityId` hashes as an `int32`, `BigEntityId` as a
`vec4f`. The interpreter's table nodes (`runtime_table_nodes.h`), the JIT helpers
(`src/builtin/module_jit.cpp`, repo root), the JSON scanner (`src/simulate/json_scan.cpp`, repo
root), rtti and the C API call `hash_function` on the key type they hold. `KeyHash`
(`runtime_table.h`) is the same hash for the callers that hold a key of a C++ type - AOT's
`TTable`, the `__builtin_table_*` templates in `aot.h`, and the rehash a grow performs on every
stored non-string key (a string table reuses its stored hashes): it takes the workhorse detour
for a handled type and hashes a builtin type as itself, telling them apart by
`WrapsBuiltinValue` (`cast.h`, beside `WrapType`'s primary; a translation unit that sees the
vec4f detour from `jit_abi.h` sees the marks too, and one that sees neither hashes raw either way). The detour on a
builtin vector or range would hash a `vec4f`'s 16 bytes against the node's 8 or 12, and the raw
bytes of a handled type narrower than its workhorse (an 8-byte `ImVec2` wrapped to `vec4f`)
would miss the node's 16; either way every such key moves to another bucket at the first grow.
Non-string tables are open-addressed from their first slot (only string keys pack linearly up
to 8), so a disagreement shows on a one-key table as much as on a large one.

`KeyCompare` (`runtime_table.h`) answers the other half of a lookup, and it compares the bytes
`KeyHash` hashed: `KeyCompare<vec4f>` is a bit compare, `v_cmp_eqi`. It takes the workhorse
detour for every key type whose `WrapType` names one, builtin vector and handled type alike, and
unlike the hash it has no width to get wrong - both sides widen through the same
`prune<vec4f, PT>`, which zero-fills the padding on every one of its paths. What it must not do
is compare as float, because an integer key's bytes are not a float: every `int2` component in
[-8388607, -1] spells a NaN, NaN is not equal to itself, and such a key therefore inserts (nothing
compares equal, so nothing dedups) and is then unreachable to every lookup, `key_exists` and
erase, on any platform. Bytes small in magnitude spell denormals, which a host built with FTZ/DAZ
reads as zero, so two such keys merge wherever they meet in the probe sequence. A float key pays
for the bit compare with the `0.0 == -0.0` tie, which its two distinct hashes never honoured
anyway. `tests/language/tables.das` covers both patterns.

## Function and global lookup

A `Context` finds a function or a global by mangled-name hash and by plain name through one
object each, `functionLookup` and `variableLookup` (`name_lookup.h`, shared between a context and
its forks and clones the way the functions array is). A simulated program builds them:
`Program::buildMNLookup` / `buildGMNLookup` insert every entry and seal once, and the sealed blob is
owned by the object and freed with it. A standalone exe and a standalone AOT context adopt them:
the emitter (`modules/dasLLVM/daslib/llvm_exe.das` and `daslib/aot_standalone.das`, repo root)
builds the same object at code-generation time through the `name_lookup_*` builtins of the
`rtti_core` module, writes the sealed arrays into the artifact as constant data in the word layout
the header pins, and the generated constructor hands that `StaticTable` to `adopt` - nothing is
built or allocated at startup and the object owns nothing. The standalone C++ constructor also
verifies every global's runtime offset against the emitted table, since the emitter computes those
offsets with `InitGlobalVariable`'s rule rather than reading them back. An insert or an adopt after
the seal stops the program, and a seal that finds two entries on one mangled-name hash, or two
different names on one name hash, fails and names both entries - the same footing the runtime
already gives every 64-bit string hash.

The seal builds two perfect hashes (compress-hash-displace over the distinct keys, five keys per
bucket, five percent empty slots), so a lookup is one probe and one 64-bit compare with no
collision chain: `fnByMangledName` and `globalOffsetByMangledName` - the latter on the hot path of
every global access by hash in all three tiers - read one entry, and a by-name lookup hashes the
string, reads one slot, and walks the same-name chain the seal linked in function-index order.
`findFunction(name, isUnique)` answers from the head's link, `findFunctions` is the walk, and a
missing key of either kind answers `NOT_FOUND` / `-1` without touching a name string. The
entry's `value` is what the hash probe hands back - a function index, a global's byte offset -
and `index` is the position in `functions` / `globalVariables`, which is what the by-name API
returns. Measured against `das_hash_map` on 8 000 keys the hash probe is 2.2 ns against 5.8 and
the by-name probe 25 ns against 41, in one eighth and one half the memory; sealing both hashes
for 8 000 entries takes single-digit milliseconds, paid once per `Program::simulate` and never at
the startup of an artifact that adopts. A fresh object, and one whose seal failed, points at a
static empty table and answers every probe with a miss, so a context that never simulated, a
compile that failed at the seal, and a standalone exe between its creation and its adopt all
answer `NOT_FOUND` rather than reading through a null pointer.

## A panic skips `finally` in AOT too {#aot-finally-unwind}

A panic skips every `finally` it leaves - in the interpreter, which has no handler between the
throw and the recover, and in the JIT and any build with `DAS_ENABLE_EXCEPTIONS` off, where the
panic is a longjmp that runs no destructor. AOT emits a `finally` as `das_finally` (`aot.h`), an
RAII guard whose destructor runs the block, so where the panic is a C++ throw - a build with
`DAS_ENABLE_EXCEPTIONS` on, which `CMakeLists.txt` turns on for Windows with the LLVM backend off -
the unwind would run it. The guard records
`std::uncaught_exceptions()` when it is built and runs nothing when its destructor finds more in
flight. Running the block during an unwind is also fatal on its own: code that expects the body
to have finished - a capture macro's check that a captured `JobStatus` was released - panics
again inside a destructor, which is `noexcept`, and the process dies in `std::terminate`. The
guard costs nothing where exceptions are off.

## The fastcall depth guard {#fastcall-depth-guard}

A fastcall function (`Function::fastCall`, decided in `src/ast/ast_allocate_stack.cpp`, repo
root) pushes no das stack frame: its body is a single expression evaluated straight from the
caller's node, so a call chain of fastcall functions grows only the native C++ stack. A
regular call fails cleanly at `stack.push` with `stack overflow while calling` once the das
stack is spent; unbounded fastcall recursion runs to the native guard page instead, which is a
process crash no `recover` sees. The guard is `CodeOfPolicies::max_fast_call_depth` (also
`options max_fast_call_depth`), mirrored into `Context::maxFastCallDepth` by
`Program::simulate` and `Context::setup`, and copied into every clone. When it is nonzero,
`Function::makeSimNode` (`src/ast/ast_simulate.cpp`, repo root) emits
`SimNode_FastCallChecked<N>` in place of `SimNode_FastCall<N>`: the same node with
`Context::enterCheckedFastCall` before the body - increment `fastCallDepth`, panic past the cap
- and a decrement after. The fused one- and two-argument shapes are a second family registered
under `"FastCallChecked"` (`src/simulate/simulate_fusion_call1.cpp` / `call2.cpp`, repo root),
so a checked call keeps its superinstructions; the unchecked `"FastCall"` family never gains
the counter, and a program with the cap at zero emits only the unchecked `FastCall` nodes -
the guard costs the unprotected call path nothing.

The counter is a plain integer the panic path does not unwind: a panic is a longjmp in a
build without C++ exceptions, so every frame between the throw and the handler skips its
decrement. Each handler that restores `abiArg` after a caught panic - `SimNode_TryCatch`, its
debugger twin, `das_try_recover` for AOT, `jit_try_recover` (`src/builtin/jit_runtime.cpp`,
repo root) and the `evalWithCatch` / `runWithCatch` family
(`src/simulate/simulate_exceptions.cpp`, repo root) - restores `fastCallDepth` to the value it
held at the `try`, and `Context::restart` zeroes it, so a recovered overflow leaves no drift.
Calls that resolve at runtime - function pointers, lambdas, class methods through
`SimNode_InvokeFn` and its kin - push a regular frame and are bounded by the das stack
already; `Context::callOrFastcall`, the entry AOT and JIT code use to call back into an
interpreted function, stays frameless and uncounted, and the native code around it has no
guard of its own either.

A framed call has the same guard under its own cap, because `options stack` bounds the das
stack alone: with a large enough `stack` a recursion of regular calls exhausts the native
stack before the das one, and `stack.push` never fires. `CodeOfPolicies::max_framed_call_depth`
(also `options max_framed_call_depth`) mirrors into `Context::maxFramedCallDepth` the same way; when it is
nonzero `Function::makeSimNode` emits `SimNode_CallChecked<N>` for `SimNode_Call<N>` and
`SimNode_CallAndCopyOrMoveChecked<N>` for the copy-or-move-on-return form - `enterCheckedFramedCall`
before `Context::call`, a decrement of `framedCallDepth` after - and the fused one- and two-argument
shapes are a `"CallChecked"` family beside `"Call"`; the copy-or-move checked node has no fused
twin and takes the general node. Every handler that restores `fastCallDepth` restores
`framedCallDepth` beside it, and `Context::restart` zeroes both. The struct-constructor call
`ast_simulate.cpp` builds directly as `SimNode_CallAndCopyOrMove<0>` and the runtime-resolved
calls stay uncounted, as for fastcall.

## Exception type identity {#exception-type-identity}

`dasException` exports its type information through `DAS_API`; its existing virtual
destructor is defined in the runtime as the key function. Native
`DAS_CPP_EXCEPTIONS` builds enable RTTI because Darwin's `-fno-rtti` emits private
exception type information even for an exported class. The runtime raises the
exception and the compiler library's interpreter catches it; separate hidden type
identities prevent matching across that boundary. No class member, vtable slot or
evaluation work changes. Language try/recover tests and the native-host half of
`web/test/fileinfo_constructor.cjs` (repo root) exercise C++-exception recovery.

## Halves compare by their bits {#half-compare}

`float16_t` compares without a conversion to `float`: the bits below the sign, negated for a
negative number, are integers in the order of the numbers, so -0 equals +0, and a magnitude past
infinity is a NaN, which is unequal to everything. The scalar operators, the lane masks (`das_vcmp`)
and the vector equality (`sim_policy.h`) all use these operators. A conversion followed by a compare
of floats is what a host built with `-ffinite-math-only` or `/fp:fast` may answer wrongly for a NaN.
