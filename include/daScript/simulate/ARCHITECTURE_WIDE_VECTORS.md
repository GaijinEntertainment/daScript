# Simulate headers - wide vector types

A companion of `ARCHITECTURE.md` in this folder. It states what the wide vector types are and
where they differ from every other value type.

## Wide vector types {#wide-vector-types}

Six base types hold 8 or 16 lanes of 32 bits: `vfloat8`, `vfloat16`, `vint8`, `vint16`,
`vuint8`, `vuint16` (`Type::tVFloat8` .. `Type::tVUInt16`, C++ storage `wvec<TT,N>` in
`misc/vectypes.h`). An 8-lane value is 32 bytes and a 16-lane value is 64.

A wide vector is a value type that is not a workhorse type. A workhorse value fits the 16-byte
`vec4f` a node's `eval` returns; a wide value does not. So `isRefType()` and
`isWorkhorseType()` are both false for the six, and `TypeDecl::isWideVectorType()` is the
test for them. They have no `cast<T>`, no row in `makeValueNode`, and are not table keys. A
C++ function bound through the interop templates takes and returns one through `evalTo`
(`ARCHITECTURE_WIDE_EXTERNS.md#wide-externs`).

They are vectors for the dimension helpers: `isVectorType()` is true, `getVectorDim()`
answers 8 or 16, `getVectorBaseType()` answers the lane type, and a lane sits at
`index * 4`. `hasVectorType` answers yes for 8 and 16 lanes of `float`, `int` and `uint`, so a
swizzle that yields that many lanes is a wide vector (`#wide-operations`). They are
constructor types (`isCtorType`), so an alias of one is a constructor for it.

Their alignment is 16, not 32 or 64. The heap, the globals block, a stack frame and the
`vec4f` argument slots all align to 16, so a wide value needs nothing more from any of
them. A stack local's address is the stack pointer plus a fixed offset, and the stack pointer
moves by each function's frame size; one 64-aligned local would need every frame of the
program to be a multiple of 64.

Mangled names are `g`, the lane's scalar code, then the lane count: `gf8`, `gf16`, `gi8`,
`gi16`, `gu8`, `gu16`. No other base code or prefix starts with `g`, and `i8` / `u16` alone
are the small integer scalars.

Each of the six names is a keyword of both grammars and of the tree-sitter grammar.

## Eval into a pointer {#eval-to}

A node hands a wide value to its parent through `SimNode::evalTo(context, dst)`: it writes the
value's 32 or 64 bytes at `dst`. The base `evalTo` panics, and so does the `eval` of a node
that produces a wide value (`SimNode_WideValue`). A parent that asks the wrong one of the two
is a compiler defect, and it stops the script at the first evaluation instead of running on 16
bytes of a wider value.

The nodes that produce a wide value:

- `SimNode_Ref2ValueWide` copies the value from the address its child answers. Every read of
  a wide variable, field, element or argument by value is this node over the child's pointer
  form. `RefFolding` leaves the `ExprRef2Value` of a wide value in place, so the `r2v` forms of
  the variable, field and index nodes never meet a wide type.
- `SimNode_IfThenElseWide` and `SimNode_NullCoalescingWide` forward `dst` to the branch they
  take. The wide value `if` is a node of its own and not an `evalTo` on `SimNode_IfThenElse`:
  node fusion replaces that node with forms that join the comparison and the branch, and none
  of them has an `evalTo`. A node that passes a wide value through is always its own class.

The node that consumes one is `SimNode_SetWide`, behind every store of a by-value right side
(`SetValue` in `ast/ast_simulate.h`). It evaluates the right side into a buffer on the C++
stack, then asks the left side for its address, then copies. The buffer keeps the
right-then-left order of every other store, and it lets the right side read the storage it is
about to replace.

A wide lvalue copied to another place never passes through `evalTo`: its type is a reference,
so the store is the size-based `SimNode_CopyRefValue`. A lane read or write `v[i]` on a wide
lvalue is `SimNode_At` over the value's address with a stride of 4.

A wide value whose result nobody takes - a call written as a statement - sits under
`SimNode_DiscardWide`, which evaluates it into a buffer and drops it. A block runs a statement
through `eval`, and the wrapper keeps that `eval` away from the wide node.

Common subexpression elimination skips a wide value: the local it would add is read through
the `r2v` form of a variable.

## Wide calls {#wide-calls}

The argument array of a call stays an array of `vec4f` slots. An argument takes one slot,
except a wide vector passed by value: 8 lanes take two slots and 16 lanes take four
(`TypeDecl::getArgumentSlots`). The slots of one argument are contiguous, so the callee reads
a wide argument through the address of its first slot (`SimNode_GetArgumentRef`), and the
by-value read above that is `SimNode_Ref2ValueWide`. `Function::getArgumentSlot(index)` is the
first slot of an argument; simulation uses it in place of the argument's index, and inference
holds the slot total, not the argument count, to `DAS_MAX_FUNCTION_ARGUMENTS`.

A function with a wide argument or a wide result (`Function::hasWideSignature`) is called
through its own node, `SimNode_CallWide` or `SimNode_FastCallWide`. Each is one class for any
argument count. It carries a slot count per argument and fills the array in one pass: `eval`
into the slot for a one-slot argument, `evalTo` at the slot for a wide one. A callee that
copies or moves its result out takes the caller's result address the same way
`SimNode_CallAndCopyOrMove` passes it. Under a call depth cap each counts one level the way
the checked call nodes do (`ARCHITECTURE.md#fastcall-depth-guard`). Every other call keeps its
own nodes, and call fusion matches none of the wide ones.

A wide result does not come back in `Context::result`. The caller's `evalTo(dst)` hands `dst`
to the callee as the copy-or-move result pointer (`Context::callWithCopyOnReturn`,
`abiCMRES`), and `SimNode_ReturnWide` evaluates the returned expression straight into it. A
fast call has no return node: the caller runs `evalTo(dst)` on the callee's one expression.
Nothing is copied on the way back and a `finally` block has nothing to save. Inference and the
stack allocator see a by-value result: the function has no copy-on-return or move-on-return
flag, and its callers get no result slot on the das stack. The source of `return <-` has an
address, so that return is the move node every other type uses (`SimNode_ReturnAndMove`),
which writes to the same pointer; inference dereferences every other returned expression.

`dst` is always storage no other code can reach while the producer runs: a buffer on the C++
stack of the node that asked, the argument slots of an outer call, or a `dst` that node was
itself handed. So a producer can write `dst` before it has read everything it needs.

A caller that does not pass the pointer cannot call a function with a wide result: the return
would write through the pointer of an outer frame. `Context::call` and `callOrFastcall` are
such callers, and they also fill one slot per argument. A C++ host uses `callWithCopyOnReturn`
with a result buffer, over an argument array laid out by slot. A caller that has a callee it
found at run time and a place for a wide result uses `Context::callOrFastcallTo`: a fast-call
callee runs its one expression into the result pointer, and any other callee is called with
the pointer as its copy-or-move result. A function with a wide argument
or result carries `SimFunction::wide`, and every caller that finds its callee at run time
reads it and panics: `invoke` by name, the `pinvoke` family behind `invoke_in_context`, and
the C API's lambda call. The C API refuses to bind a function with a wide argument or result.

The function instrumentation wrappers (`SimNodeDebug_InstrumentFunction` and its siblings)
forward `evalTo`: a profiler wraps a function's code node, and a fast call with a wide result
evaluates that node through `evalTo`.

## Wide invoke {#wide-invoke}

An `invoke` with a wide argument or result has its own nodes, picked in
`SimulateVisitor::sv_makeWideInvoke` from the types of the invoke's arguments.
`SimNode_InvokeWide` invokes a block. `SimNode_InvokeFunctionWide` invokes a function pointer,
a lambda or a class method; the three differ only in where the function and the first argument
come from, and a `kind` field picks that. Both fill the argument slots the way a wide call
does. Inference holds an invoke's slot total to `DAS_MAX_FUNCTION_ARGUMENTS`, because a block
has no function declaration to check. `new` with an initializer that takes a wide
argument is `SimNode_NewWithInitializerWide`.

A block reads its arguments by slot too: the slot of a block argument is the sum of the slots
before it in the block's own argument list. An argument of an outer block read from an inner
one goes through the same index.

A block returns a wide value through the result pointer of its `BlockArguments` record:
`Context::invoke` stores the caller's `dst` there, and `SimNode_ReturnWideFromBlock`
evaluates into it. A block with a wide result owns that record even when it has no arguments.

`SimNode_KeepAlive` forwards `evalTo`: it wraps an invoke and nothing fuses it.

An `invoke` by name with a wide argument is a compile error: the callee is found at run time,
so its slot layout is not known. The test is the argument's type, whether or not it is a
reference. A callee found by name that itself takes or returns a wide vector is the run-time
panic of `SimFunction::wide`.

A builtin that invokes a block, a function or a lambda it was handed - a sort with a
comparator - fills one slot per argument and passes no result pointer. Inference rejects a
block, function or lambda whose type has a wide argument or result
(`TypeDecl::hasWideInvokeSignature`) as an argument of a builtin, unless the builtin says at
registration that it never invokes what it is handed
(`BuiltInFunction::takesWideInvokeSignature`): `is_jit_function` is one: it only reads the
function's code node.

## Wide operations {#wide-operations}

The vector by vector operators and the lane constructors over a wide vector are nodes of
their own, because the policy nodes behind every other builtin go through `cast<T>` and
`eval`. They live with the functions they serve: the operators in
`src/builtin/module_builtin_vector.cpp`, the constructors in `module_builtin_vector_ctor.cpp`.
Every other builtin over a wide vector is a bound C++ function
(`ARCHITECTURE_WIDE_EXTERNS.md#wide-externs`).

- `+ - * /` are `SimNode_WideAdd` and its three siblings. Each evaluates its left side
  straight into `dst`, its right side into a buffer, and then works lane by lane in `dst`.
- Unary minus is `SimNode_WideUnm`: its operand goes into `dst` and is negated there.
- `==` and `!=` are `SimNode_WideEqu`, a bool node: both sides go into buffers, and the two
  are equal when every lane is equal.
- `vfloat8(x)` copies one scalar to every lane (`SimNode_WVecSplat`); `vfloat8(x0, .., x7)`
  takes one scalar per lane (`SimNode_WVecCtor`). The scalars are of the lane type.

A lane read `v[i]` on a wide value that is not an lvalue - a call result, an arithmetic result -
is `SimNode_AtWide`: the value goes into a buffer, the index is checked against the lane
count, and the lane comes back through the typed `eval`.

`type<vfloat8>` and `default<vfloat8>` used as a value are `SimNode_ZeroWide`, which fills
`dst` with zero.

`reinterpret` of a wide variable reads through its address, as for any type. On a wide value
it is allowed only to a type of the same size, where `SimNode_ReinterpretSlot` forwards
`evalTo`; a value of another size is a compile error, because the two sides travel on
different rails. `RefFolding` keeps the `ExprRef2Value` of a wide operand outside the cast.

A swizzle that yields eight or sixteen lanes of 32 bits is the wide vector of that lane type,
whatever its source: `.lo` of a 16-lane vector, a reversed 8-lane one, a `float4` repeated
twice (`TypeDecl::hasVectorType`). A swizzle of a wide vector to four lanes or fewer is the
4-lane type.

A sequential swizzle of an lvalue (`.x`, `.s7`, `.lo`, `.hi`) is an offset from the value's
address, as on any vector, and can be stored into; a wide result is such a place only when it
starts at a multiple of four lanes, where it is aligned to 16. Every other swizzle - lanes out of
order, or a source that is not an lvalue - puts the source into a buffer: `SimNode_SwizzleWide`
hands the picked lanes back in a `vec4f`, and `SimNode_SwizzleWideToWide` writes a wide result
to `dst`; `SimNode_SwizzleVecToWide` does that from a source that fits a `vec4f`.

The vector-scalar operators, unary plus and the compound assignments are bound C++ functions
over the same lane arithmetic (`wide_op_scalar`, `wide_set_op` and their two siblings in
`sim_policy.h`). An operator that is a bound function has only its operands in the AST, so the
interpreter (`sv_setOperatorArguments`) and the AOT emitter (`writeOperatorFakeArguments`) add the
context and line arguments such a function declares after them.

The lane arithmetic is `WideLanes<ET>` (`sim_policy.h`). Signed lanes add, subtract, multiply and negate
through `uint32_t`, so they wrap. An integer division checks every lane before it divides any:
a zero divisor is the "division by zero" panic and `INT32_MIN / -1` is "division overflow",
the scalar `int` messages. A float division checks nothing.

The operator nodes name themselves `AddWide`, `EquWide` and so on to the node visitor, so no
fusion pattern written for `Add` or `Equ` matches one. No function with a wide argument or
result is constant-folded: `TypeDecl::isFoldable` is false for the six types.

`vfloat4`, `vint4` and `vuint4` are aliases of `float4`, `int4` and `uint4` in the builtin
module, declared the way `half` is. They are not keywords.

## Wide values in an any slot {#wide-any}

Some consumers take a value of any type as a `vec4f` and a `TypeInfo`: an element of a string
builder, an `any` argument of an interop builtin (`sprint`, `hash`), the argument of `debug`,
an argument a stack walk reports. In such a slot a wide vector passed
by value is a pointer to its bytes, the convention a struct already follows.
`TypeInfo::flag_wideValue` marks such a type, and `DataWalker::walk(vec4f, TypeInfo *)` is the
one place that reads the convention: it tests that flag in the mask it already tested for a
reference type, so a walk of any other type runs the code it ran before.
`TypeInfo::getArgumentSlots` gives the slot count for a stack walk. Every walker behind it - print, hash, json, the GC walk, a
das walker - reads the value through its leaf row for the type.

The pointer has to point at something, and a wide value that is not an lvalue has no address.
The consumer owns the storage: `SimNode_StringBuilderWide` and `SimNode_InteropFuncCallWide`
evaluate each wide argument into a buffer on the C++ stack (`evalArgsAny`) and pass its
address. `SimNode_InteropFuncCallWide` is one class for every interop function; it calls
through a function pointer, where the plain interop node is a template over the function.
`debug` hands its argument on, so `SimNode_DebugWide` is a wide node: it evaluates into `dst`
and prints from there. Simulation picks each of the three only when an argument is wide.

An interop builtin takes a wide value in an `any` argument only when it says so at
registration (`BuiltInFunction::takesWideAny`): `sprint`, `sprint_json`, `hash` and `write`
do, because each hands the slot to a walker. Any other builtin with an `any` argument reads
it as a plain slot - the `pinvoke` family forwards its arguments to a callee in another
context - so inference rejects a wide by-value argument to it.

A stack walk steps the argument array by slot width (`walkArgument`): the frame dump, the GC
root walk and the debugger's `onArgument` all read an argument at the sum of the slots before
it, and report a wide one as the address of its first slot.

`DataWalker` has a leaf per wide type (`VFloat8` .. `VUInt16`). The das class
`DapiDataWalker` has the same six, and `src/builtin/debugapi_gen.inc` is generated from it.

## Wide values and the JIT {#wide-jit}

The JIT compiles a function that uses a wide value; how its emitter does that is
`modules/dasLLVM/ARCHITECTURE_WIDE_VECTORS.md`. Two pieces of it live in the runtime.

A function the JIT compiled has `SimNode_Jit` as its code node. A fast call with a wide result
evaluates that node through `evalTo` (`#wide-calls`), so `SimNode_Jit::evalTo` calls the
compiled wrapper with `dst` as its result pointer. `eval` passes `Context::abiCMRES`, which a
framed call has set to the same `dst`.

Compiled code that calls an interpreted function with a wide result goes through
`jit_call_wide` (`src/builtin/jit_runtime.cpp`), which is one call of
`Context::callOrFastcallTo` (`#wide-calls`), the call `evalTo` of `SimNode_InvokeFunctionWide`
makes.

## Wide values and AOT {#wide-aot}

AOT C++ holds a wide value in `wvec<ET, N>` (`vfloat8` .. `vuint16`, the names
`type_cpp_names` in `daslib/aot_cpp.das` gives the emitter). Its constructors are the
two das constructors, one value for every lane or one value per lane, so the emitter writes
`vfloat8(...)` for either. The operators are `SimPolicy<wvec<ET, N>>`, over the lane loops the
interpreter's nodes run (`#wide-operations`). A lane read or write is `das_index`, and a
swizzle goes through the element-pointer helpers the small-element vectors use.

A function takes a wide argument as `const T &` and returns a wide result by value. The
64-bit calling conventions (Windows, System V, AArch64) pass a struct that size through memory,
so by value would be the same pointer plus a copy. An argument declared `var` is copied into a
local at the top of the body, because the callee may write it.

The slot layout of `#wide-calls` appears only where AOT code meets the interpreter, and
`das_arg_slots<T>` is the one description of it: the slot count, `put` into a slot array, `get`
from one. `das_packed_args` lays out the arguments of a call into interpreted code,
`das_arg_slot_offset` finds an argument of a block the interpreter invokes (`das_make_block`),
and the registration wrapper of a function reads each argument at its slot. In those template
argument lists a wide type by value is spelled `T` and a reference to one `T &`: both are
references in C++ (`das_arg_param<T>`), and they take different slots.

An `invoke` whose signature has a wide argument or result is `das_invoke_wide`,
`das_invoke_function_wide`, `das_invoke_lambda_wide` or `das_invoke_method_wide`. They are
separate from `das_invoke` and its siblings because their argument types cannot be deduced,
and hand-written C++ calls those with deduced ones. Each calls AOT code directly when the
callee has it. Otherwise it packs the slots. A block goes through `Context::invoke`, with a
result pointer when its result is wide; a function, a lambda or a method with a wide result
goes through `Context::callOrFastcallTo`, which also runs a callee the JIT compiled.

A function with a wide result registers as copy-on-return (`returnsByAddress` in
`daslib/aot_cpp.das`), so its wrapper stores the result through `Context::abiCMRES`.
`SimNode_AotCMRES::evalTo` serves a fast call: it points `abiCMRES` at `dst` for the call. A
block with a wide result is `das_make_block_cmres` for the same reason. A standalone context
carries `SimFunction::wide` in its function table (`FunctionInfo::wide`), so it refuses a call
by name as a compiled program does.

A wide value in an `any` slot (`#wide-any`) is the address of the C++ value: the emitter
writes `cast<T &>` for it, and a temporary lives until the consumer returns.
