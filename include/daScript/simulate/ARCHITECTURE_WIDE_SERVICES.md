# Simulate headers - wide vectors in the runtime services

A companion of `ARCHITECTURE.md` in this folder, beside `ARCHITECTURE_WIDE_VECTORS.md`. It
states how the services that are written per value type or that find their callee at run time
take a wide vector: the table, the invoke by name, the invoke in another context, a function
bound through the C API, constant folding.

## A wide vector of 32-bit lanes is a table key {#wide-table-key}

`TypeDecl::isTableKeyType()` is true for the six wide types of 32-bit lanes. It is false for
the ten of 8- or 16-bit lanes, as for every small-lane vector: no table service has a row for a
small-lane key, so the type check makes such a key a compile error. A wide key hashes and
compares by its bytes, 32 or 64 of them: `hash_function` is `hash_block64` over `sizeof(key)`, and
`KeyCompare<wvec<ET,N>>` is `memcmp`. A float compare would lose a key with a NaN lane, as
`ARCHITECTURE.md`, "Table key hashing" states for the 2 to 4 lane vectors. `jit_abi.h` wraps a
`wvec` as a pointer; `WrapsBuiltinValue` marks every `wvec`, so `KeyHash` hashes the key's own
bytes there too.

The hash and the compare read no lane type, so the interpreter's table nodes, the JIT helpers
(`JIT_TABLE_FUNCTION_EX`), `table_reserve_impl`, the key iterator, the JSON scanner and the C
API hold one instantiation per byte width: `vuint8` for the three 8-lane types and `vuint16`
for the three 16-lane ones. `makeTableKeyNode` (`heap.h`) is the node factory that adds those
two rows; `makeTableKeyValueNode` cannot hold them, because it is also the default of
`makeValueNode` and every by-value node family there needs a `cast<T>`. A table node reads a
wide key with `EvalTT<wvec<ET,N>>`, which is `evalTo` into a local, and simulation leaves out
the `SimNode_CastToWorkhorse` wrap it puts on every other key that is not a workhorse. AOT's
`TTable<K, V>` and the `__builtin_table_*` templates are instantiated on the key's own C++
type; the bytes, the hash and the layout are the same, and `memcmp` is what keeps the compare
of a float-lane key bitwise there.

A table block is the values, then the keys, then the hashes. The keys start at
`capacity * valueTypeSize`, which at the smallest capacity, 8, is a multiple of 16 only for an
even value size. A wide key is read and written as an aligned 16-byte value, so
`tableKeysOffset` rounds that offset up to `alignof(KeyType)` when the alignment is above 8 -
true of `wvec` alone - and the rehash sizes the block from it. `Table::keys` holds the result;
no other code derives the key block's address.

`rtti`'s `getTablePtr` takes its key as a `vec4f` and refuses a wide key type at run time.

## An invoke by name checks the callee's layout {#wide-invoke-by-name}

An `invoke` by name finds its callee at run time. The caller fills the argument slots from the
types of its own arguments and the callee reads them by its own layout
(`ARCHITECTURE_WIDE_VECTORS.md#wide-calls`), so the two are compared before the call.
`callCheckingSlots` (`src/simulate/builtin_runtime_ops.cpp`, repo root) reads the callee's
`FuncInfo` and panics unless the argument count and the slot count of every argument
(`TypeInfo::getArgumentSlots`) are what the call passes. The check runs when the callee has a
wide signature (`SimFunction::wide`) or the call passes a wide argument. Every other invoke by
name is unchecked. A context that keeps no type info for a function's arguments and result - a
standalone exe, a standalone AOT context - has nothing to compare (`knowsArgumentSlots`), so
there the checked call panics.

An invoke with a wide argument is `SimNode_InvokeFnByNameWide`; it fills the slots the way a
wide call does and finds the callee in `invokeByNameWide`. An invoke without one is
`SimNode_InvokeFnByName`, which makes the checked call when the callee it found is wide. An
invoke by name has no result, so a callee that returns a wide vector writes it to a scratch
buffer (`callDroppingWideResult`). AOT's `das_invoke_function_by_name<void>` packs its arguments
into slots (`das_packed_args`) and makes the same checked call; it never calls a wide callee
through its AOT function pointer, whose C++ signature the caller cannot check.

## An invoke in another context copies wide arguments into the callee's slots {#wide-pinvoke}

`invoke_in_context` and `try_invoke_in_context` are interop builtins that forward their
arguments to a function of another context, found by name, by function pointer or as a lambda
(`src/builtin/module_builtin_debugger.cpp`, repo root). They are registered `takesWideAny`, so
a wide argument by value reaches them as a pointer to its bytes in one slot
(`ARCHITECTURE_WIDE_VECTORS.md#wide-any`). `PinvokeLayout::fill` lays the arguments out again
the way the callee reads them: it takes each argument's slot count from the callee's
`FuncInfo`, panics when that differs from the width passed, and copies a wide argument's bytes
into its slots. It does that only when the callee has a wide signature or a wide argument is
passed; every other call forwards the caller's array untouched. The call has no result, so a
callee that returns a wide vector writes it to a scratch buffer. A context without that type
info (`knowsArgumentSlots`) refuses such a call with a panic.

`invoke_debug_agent_method` and `invoke_debug_agent_function` are not registered that way;
inference rejects a wide argument by value to them.

## A C API function takes a wide argument as a pointer {#wide-c-api}

A C function bound with `das_module_bind_interop_function` or its unaligned twin
(`src/misc/daScriptC.cpp`, repo root) receives one `vec4f` slot per argument. A wide vector
argument arrives in its slot as a pointer to its lanes, the convention of
`ARCHITECTURE_WIDE_VECTORS.md#wide-any`, and the C side reads it with `das_argument_ptr` or
`das_argument_ptr_unaligned`. The JIT and AOT pass every wide argument of an interop function
that way. In the interpreter `CFunction::makeSimNode` and `CFunction_Unaligned::makeSimNode`
pick `SimNode_CFuncCallWide` and `SimNode_CFuncCallWide_Unaligned` when a call passes a wide
argument: the node evaluates each wide argument into a buffer on the C++ stack and passes the
buffer's address. A call without one gets `SimNode_CFuncCall` or its unaligned twin. A C
function returns its result in a `vec4f`, so binding one with a wide result is refused.

## Folding over wide values {#wide-folding}

A wide vector has no constant node: `ExprConst` holds a 16-byte `vec4f`, and
`TypeDecl::isFoldable()` is false for the sixteen types. So a wide value is never folded into a
node, and an expression over one folds only when its own result is foldable: a compare, a
swizzle to four lanes or fewer, a reduction. `FoldingVisitor::foldOverWide`
(`src/ast/ast_const_folding.cpp`, repo root) builds a copy of the whole tree with no variable
read left in it (`selfContainedCopy`): a foldable leaf comes through `getConstExpr`, a constant
variable of a wide type is replaced by a copy of its initializer, and a pure builtin operator,
call or swizzle is cloned over operands built the same way. That copy is evaluated in the
folding context and the result becomes an ordinary constant node. A tree with any other node
in it is left alone, and so is one that needs more than 256 nodes or reads a variable whose
initializer is being copied: a chain of constants that each read the one before twice doubles
at every link. The folding pass makes the attempt on a binary operator with a wide operand, a
swizzle of a wide value and a builtin call with a wide argument. Inference makes it in its own
fold of a binary operator (`ast_infer_type_op.cpp`). `getConstExpr` makes it for any node with
a wide operand, which is the path `static_if` takes, the one inference's fold of a builtin
call reads its arguments through, and the only one a profile without infer-time folding has. The
copy never asks `getConstExpr` about a node with a wide operand, so the two do not call each
other on one node.

A clone of a swizzle carries the mask text, not the lane list inference computed from it, so
the copy takes the list from the node it was cloned from. An in-order swizzle of a variable is
a reference; its copy reads a value that is no variable, so the copy is a value, and
`getConstExpr` is what folds it, under the dereference that reads it.

Indexing a constant vector (`v[3]`) does not fold for any vector type, wide or not.
