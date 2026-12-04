# dasLLVM architecture - wide vectors

Companion to `ARCHITECTURE.md`: how the emitter compiles the six wide vector types - `vfloat8`,
`vfloat16`, `vint8`, `vint16`, `vuint8`, `vuint16`. What the types are, and how the interpreter
runs them, is `include/daScript/simulate/ARCHITECTURE_WIDE_VECTORS.md` (repo root).

## A wide value is an SSA vector {#wide-jit-values}

A wide vector by value is an LLVM vector of 8 or 16 lanes: `<8 x float>`, `<16 x i32>`
(`base_type_to_llvm_type`, `daslib/llvm_jit_common.das`). It is not a workhorse type and not a
reference type, so `type_to_llvm_type` and `type_to_llvm_abi_type` name it beside the workhorse
arm, and `is_wide_value` (`daslib/llvm_boost.das`) is the test the emitter uses: a wide type
that is not a reference.

The operators, the lane index, the swizzles and the constructors are the emitters every other
vector uses: each reads the lane count from the type, so 8 and 16 lanes need no emitter of
their own - one row a type in `base_type_to_llvm_type`, in the intrinsic table
(`daslib/llvm_jit_intrin.das`) and in `di_lane_shape` (`daslib/llvm_jit_di.das`). A half of a
16-lane vector is a shuffle of eight lanes, or an offset from the address of an lvalue.

A function takes a wide argument and returns a wide result by value, in the default calling
rule of the target. On a machine without 256-bit or 512-bit registers LLVM splits the value
into the registers it has, and where the calling rule has no register for it the value goes
through memory. Nothing in the emitter depends on which of the two happens.

Where a wide value needs an address - an `any` slot, a result pointer handed to the
interpreter - `wide_temp` gives it a stack slot in the function's entry block.

## Wide loads and stores are aligned to 16 {#wide-jit-alignment}

LLVM gives a load or a store of `<8 x float>` the alignment of the type, 32 bytes, and of
`<16 x float>` 64. The das heap, the globals block, a stack frame and an argument slot all align
to 16, so that alignment is wrong for every wide value in memory, and an aligned move on a
16-aligned address faults.

`clamp_wide_alignment` (`daslib/llvm_jit.das`) runs over each function the emitter builds from
das code - the body, the wrapper, a block's body - when it is complete, and lowers to 16 the
alignment of every load and store of a vector wider than 128 bits. One pass over the finished
function is safer than setting an alignment at each load and store site: the emitter has
hundreds of them, and a site that forgets is a fault only on the machines that use the aligned
move. A body an `[llvm_code]` generator writes is not walked: a generator states its own
alignments.

An in-order swizzle of a variable is one load from the address of its first lane. That
address has the variable's alignment only when the lane's offset is a multiple of it, so the
load takes the lane's own alignment otherwise (`visitExprSwizzle`).

## Calls across the interpreter boundary {#wide-jit-calls}

The interpreter calls emitted code through the wrapper, `(context, vec4f * args, cmres)`. An
argument array is laid out by slot: a wide argument by value takes two or four slots
(`TypeDecl::argumentSlots`), so the wrapper reads argument `i` at the sum of the slots before
it, and loads a wide one straight from its first slot. A wide result does not come back in the
`vec4f` the wrapper returns. The wrapper stores it through `cmres`, the result pointer the
interpreter passes for a wide result. A function with a wide result is not a `cmres` function
in any other sense: its implementation returns the vector by value.

Emitted code that calls interpreted code builds the same array (`build_array_of_arguments`):
a wide value is stored across its slots. A wide result needs a pointer to write to, so the
caller gives it a stack slot and loads the vector back after the call. Three call paths pass
that pointer. A function the emitter did not compile is called through `jit_call_wide`, which
runs a fast-call function's one expression into the pointer and calls any other function with
the pointer as its result. A function pointer, a lambda or a method reaches a compiled callee's
wrapper directly, with the pointer in the `cmres` position, and `jit_call_wide` otherwise. A
block that has no compiled body is invoked with the pointer as its result.

An `any` slot holds one `vec4f` whatever the type, so a wide value by value in one - a string
builder element, an interop argument, the argument of `debug` - is a pointer to a stack copy
(`any_slots` of `build_array_of_arguments`, the wide arm of `cast_to_vec4f`). The walker on the
other side reads `TypeInfo::flag_wideValue`.

## A standalone exe marks its wide functions {#wide-jit-exe}

A caller that finds its callee by name - `invoke_in_context` and its family - reads
`SimFunction::wide` and, for such a callee, checks the callee's argument and result type info
before the call (`include/daScript/simulate/ARCHITECTURE_WIDE_SERVICES.md`, repo root). A
standalone exe builds its function records itself (`register_function`, `daslib/llvm_exe.das`)
and gives them no such type info, so for each function with a wide signature it calls
`jit_set_standalone_function_wide`, and the runtime refuses the call there with a panic.

## A builtin with a wide value by value is a call through pointers {#wide-jit-builtins}

A bound C++ function takes and returns a wide vector by value
(`include/daScript/simulate/ARCHITECTURE_WIDE_EXTERNS.md`, repo root), and its
wrapper takes each such argument as a pointer and writes a wide result through a pointer in its
first argument. `extern_fn_type` declares the wrapper that way, `build_call_params` spills each
by-value wide argument to an aligned temp (`wide_spill`), and the call loads its result from a
`wide_temp`. A builtin that takes a wide vector by reference is an ordinary call: the argument
is a pointer. A table helper (`jit_table_at`, `jit_table_find`, `jit_table_erase`) takes a wide
key by value, so its wrapper takes a pointer too: `table_key_llvm_type` declares the key
parameter as one and `table_key_param` spills the key to an aligned temp. The three 8-lane key
types share one helper and the three 16-lane types another; the helper reads bytes only.

The intrinsic table is keyed by the function's name alone, and its rows are written for 4
lanes. So `has_intrinsic` answers no for every call with a wide signature except a constructor
whose arguments are all scalars of the lane type - none, one, or one per lane
(`is_wide_lane_constructor`), which the emitter builds itself. Every other builtin function
over a wide vector is therefore one C++ function: compiled code calls what the interpreter
runs. A builtin operator is not a call: the emitter lowers `& | ^ << >>` on an integer wide
vector as it lowers `+`.

A builtin that is a node in the interpreter and has no C++ address cannot be called. The gate
(`DisableJitVisitor`) does not decline a function that calls one: it reports an error that
names the builtin, and the compile fails. A silent decline would leave the function in the
interpreter, and nothing would tell the user. `wide_bump_no_intrinsic` of the `UnitTest` module
(`modules/dasUnitTest`, repo root) is such a builtin, kept so a test can see the error.

## A small-lane value crosses a C++ function in a vec4f {#small-lane-externs}

A small-lane vector - `half2` .. `half8`, `short2` .. `ushort8`, `byte2` .. `ubyte16` - is 16
bytes or fewer, and its C++ type converts to and from a `vec4f` by copying its bytes into the
low end. A scalar `float16` converts as the interop slot carries it: its bits, widened, in lane
0 (`HalfInSlot`). `ResolvedWrapType` (`jit_abi.h`) names `vec4f` as the wrapper
form of each, so the wrapper of a bound C++ function takes and returns one in a `vec4f`.
`extern_fn_type` declares it that way, and the call converts with the pair the interop slot
uses, `cast_to_vec4f` and `cast_from_vec4f`. The conversions between a wide vector and a
small-lane one are such calls. `WrapType` itself stays unspecialized for these types, because
the table key hash reads it. The gate declines no function because a small-lane value crosses
a bound C++ function in it.
