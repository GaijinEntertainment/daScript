# Simulate headers - wide vectors in C++ functions

A companion of `ARCHITECTURE.md` in this folder, beside `ARCHITECTURE_WIDE_VECTORS.md`. It
states how a C++ function bound with `addExtern` takes and returns a wide vector by value, and
which builtins over a wide vector are such functions.

## Wide values in a C++ function {#wide-externs}

A bound C++ function takes any of the sixteen wide types (`vfloat8` .. `vuint16`, `byte32` ..
`half32`) by value and returns one by value. A
`const T &` or `T &` argument is a pointer, as for a struct.

In the interpreter the interop templates (`interop.h`) read an argument node, not a slot, so a
wide argument needs no `vec4f` form: `cast_arg<wvec<ET,N>>` evaluates the node into a local
through `evalTo` (`ARCHITECTURE_WIDE_VECTORS.md#eval-to`). A wide result has a carrier of its
own, `wide_result`, which `ext_ret_carrier` picks for a type `das_is_wide` names. The call
node over that carrier answers `evalTo` by constructing the result in `dst`
(`ImplCallStaticFunctionAndCopy`), and every typed `eval` on it is the wrong-slot panic. The
das function is not copy-on-return: its callers treat the result as any wide value
(`ARCHITECTURE_WIDE_VECTORS.md#wide-calls`).

Compiled code calls the function through its wrapper (`jit_abi.h`). `WrapType<wvec<ET,N>>`
makes a by-value wide argument a pointer, which `WideArgByPointer` copies back into a value for
the function, and `NeedVectorWrap::wideResult` picks the wrapper that writes the result through
a pointer in its first argument. How the emitter builds that call is
`modules/dasLLVM/ARCHITECTURE_WIDE_VECTORS.md#wide-jit-builtins` (repo root). AOT code calls
the C++ function by name with the values.

The operators `+ - * /`, unary minus, `==`, `!=` and the two lane constructors of the six
32-bit-lane types are interpreter nodes (`ARCHITECTURE_WIDE_VECTORS.md#wide-operations`). Every other builtin over a wide vector
is one C++ template, bound once per wide type:

- **Lane-by-lane math** (`aot_builtin_math.h`) runs the 4-lane function on each 16-byte
  quarter: `wide_map1` .. `wide_map3` over a `vec4f` function, which is a free function or a
  member of `SimPolicy<float4>`, `SimPolicy<int4>` or `SimPolicy<uint4>`. A wide lane is
  therefore the lane `float4` gives for the same input. `wide_map_scalar_b` and
  `wide_lerp_scalar` are the forms with one scalar argument. The one-argument form names its
  result type apart from its argument type, so `floori` and its three siblings are `wide_map1`
  from a float wide type to an int one.
- **Reductions** fold every quarter into one scalar: `wide_dot_x` is the sum `dot` and the
  length family stand on, and `wide_distance_sq_x` is that sum over the difference. The two
  normalizes divide every lane by the folded length, and `wide_normalize` returns zero for a
  length `v_norm4_safe` would refuse.
- **Constructors and conversions** (`misc/vectypes.h`): `das_svec_zero` is the zero value,
  `wide_join` lays its halves or quarters end to end, `wide_splat` casts one scalar of
  another type to the lane type, `wide_bits` copies bits, and `das_sv_cvt` /
  `das_sv_cvt_sat` widen from and narrow to the small-lane vectors. A conversion between
  lane types is `wide_map1` over `quarter_int_to_float` and its three siblings, which the
  4-lane interpreter nodes call too.
- **Bit operators** `& | ^ << >>` and their compound forms are the `das_sv_*` templates the
  small-lane vectors use. The ten small-lane wide types' `+ - *`, unary minus and compound
  forms are `das_sv_*` templates too, as are the lane compares (`das_vcmp`) and `select`
  (`das_vselect`) of every wide type.

Two forms are das code over those: a per-lane list of scalars of mixed types is a generic in
`daslib/builtin.das` that casts each scalar and calls the lane constructor, as `float4` does,
and the bit casts of `daslib/math_bits.das` are a `reinterpret` to the type of the same size.
