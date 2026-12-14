# Simulate headers - wide vectors in AOT C++

A companion of `ARCHITECTURE.md` in this folder, beside `ARCHITECTURE_WIDE_VECTORS.md`. It
states how AOT C++ holds, passes and calls a wide vector.

## Wide values and AOT {#wide-aot}

AOT C++ holds a wide value in `wvec<ET, N>` (`vfloat8` .. `half32`, the names
`type_cpp_names` in `daslib/aot_cpp.das` gives the emitter). The six take the two das
constructors, one value for every lane or one per lane, so the emitter writes `vfloat8(...)` for
either, and their operators are `SimPolicy<wvec<ET, N>>`, over the lane loops the interpreter's
nodes run (`ARCHITECTURE_WIDE_VECTORS.md#wide-operations`). The ten small-lane types'
constructors and operators are bound C++ functions, called by name. A lane read or write is
`das_index`, and a swizzle goes through the element-pointer helpers the small-element vectors
use.

A function takes a wide argument as `const T &` and returns a wide result by value. The
64-bit calling conventions (Windows, System V, AArch64) pass a struct that size through memory,
so by value would be the same pointer plus a copy. An argument declared `var` is copied into a
local at the top of the body, because the callee may write it.

The slot layout of `ARCHITECTURE_WIDE_VECTORS.md#wide-calls` appears only where AOT code meets
the interpreter, and `das_arg_slots<T>` is the one description of it: the slot count, `put` into
a slot array, `get` from one. `das_packed_args` lays out the arguments of a call into
interpreted code, `das_arg_slot_offset` finds an argument of a block the interpreter invokes
(`das_make_block`), and the registration wrapper of a function reads each argument at its slot. In those template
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
carries `SimFunction::wide` in its function table (`FunctionInfo::wide`) and no `FuncInfo`, so
a call by name that involves a wide vector panics there.

A wide value in an `any` slot (`ARCHITECTURE_WIDE_VECTORS.md#wide-any`) is the address of the
C++ value: the emitter writes `cast<T &>` for it, and a temporary lives until the consumer returns.
