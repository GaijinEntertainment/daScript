# src/ast architecture notes - strict math

Companion to `ARCHITECTURE.md` in this folder: which code `options strict_math` reaches, how each
tier computes under it, and which functions it covers.

## The float mode of a module {#float-mode}

A module has one of three float modes (`FloatMode`, `Module::getFloatMode`): strict, fast, or
neither. `inferModule` (`ast_parse.cpp`) sets the module flags `strictMath` and `fastMath`, which
das reads as `moduleFlags.strictMath` and `moduleFlags.fastMath`:

| The module is | When |
|---|---|
| strict | it has `options strict_math`, or the program is compiled with the policy `strict_math` |
| fast | it is not strict, and it has `options fast_math` or, with no such option, the policy `fast_math` is set |

`options strict_math` beside `options fast_math` in one module is a compile error, and so is
`options fast_math` in a program compiled with the policy `strict_math`: the policy asks for the
whole program, and a module cannot leave it. `options strict_math` under the policy `fast_math` is
strict.

The mode belongs to the module a function is compiled into. A lambda, a generator and a local
function have the mode of the module they are written in. The instance of a generic is compiled
into the module that asked for it, so it has that module's mode, whichever module wrote the
generic. A C++ module has no mode.

A compile under the policy `strict_math` sets `ignore_shared_modules`
(`ARCHITECTURE_SHARED.md#shared-promotion`): a shared module another compile left in the process
was compiled in that compile's mode. The module cache keeps the two apart: the flags are stored
with a module, and `strict_math` is one of the policies in the cache's fingerprint.

A compile under the policy does not compile a module again that it finds compiled: one an earlier
compile left in the caller's `ModuleGroup`, or a promoted shared module a program built with
`make_program` requires through `get_module`. Such a module keeps the mode of the compile that
made it, so a module compiled under the policy that requires a das module which is not strict is
a compile error naming that module (`refusePlainModulesUnderStrictPolicy`).

## A splice does not cross a float mode {#float-mode-boundary}

A body spliced into a caller is compiled as the caller's code, so a splice moves it to the
caller's mode. The inliner keeps the call where that would change what the callee's author asked
for (`floatModeKeepsCall`, `ast_inline.cpp`):

| Callee's module | Strict caller | Fast caller | Caller with neither |
|---|---|---|---|
| strict | splices | stays a call | stays a call |
| fast | stays a call | splices | splices |
| neither | splices, and computes strict | splices | splices |

A call that stays for this reason is no error, for `[inline]` too, as with a callee in an
`options never_inline` module. Under `log_optimization` the pass writes
`INLINE  declined <name> - module <module> has options strict_math and the caller does not`, or
`... has options fast_math and the caller has options strict_math`, for an `[inline]` and a
`[try_inline]` callee. `[flatten]` splices by its own request and is not gated: the twin it builds
takes the mode of the module it is built in, and keeps the value-changing folds of `[flatten]`
unless that module sets `options _flatten_no_fast_math`.

## One flag, read where code is made {#strict-node}

Strict math has no functions of its own: a call of `sin` in a strict module is a call of `sin`,
with the same name and the same mangled name. What differs is the code each tier makes for it,
and every tier decides by the one flag of the module.

- **The interpreter.** A builtin that strict math changes carries a second simulate node
  (`ExternalFn::strictNodeMaker`, set where the builtin is registered by `withStrictNode`, which
  takes the node class as an argument for a builtin that returns a matrix by value).
  `SimulateVisitor::makeCallNode`, which makes the node of a call and of an operator that is a
  call, asks for it through `Function::makeStrictSimNode` when `SimulateVisitor::strictMath` is
  set, and the default answers the plain node. The three places
  that start a simulate set the flag: `Function::simulate` from the function's module,
  `simulateLetInit` from the module of the global, and the free `simulateExpression` from the
  program's module. The last one serves the constant folder, so a call folded at compile time has
  the bits the same call gives at run time.
- **dasAsm and dasLLVM.** Each reads `moduleFlags.strictMath` of the module of the function it
  compiles (`JitFrame.fuses`, `JitFrame.strict_math`, `JitTarget.strict_math`), and its one set
  of handlers writes a product and a sum where it would write a fused multiply-add, for the
  functions `#strict-covers` lists, and adds the lanes of a sum in the order of strict math
  (`#strict-lane-sums`). dasLLVM also keeps the fast-math
  stamp off the function, as for `[never_fast_math]`, leaves the hints `vectorize` and
  `vectorize_width` off its loops, under which LLVM reorders a sum, and in an `-exe` build emits
  the initializer of a global in the mode of the global's module.
- **A builtin both JITs call.** `withStrictNode` also records the address of the strict body
  (`BuiltInFunction::strictJit`), and `get_strict_builtin_function_address` answers it, and null
  for a builtin with no strict body. A call compiled in a strict module goes
  there. A strict module and a plain one of one program each hold a slot for the builtin: dasAsm
  keeps the choice in the slot's identity (`ExternId.strict`), dasLLVM in the slot's name
  (`UidNodes.calls_strict_body`), and an `-exe` build fills a strict slot at startup through
  `jit_init_strict_extern_function`.
- **The optimizer.** The folds `options fast_math` turns on stay off in a strict module. The
  other float folds give the same bits on every box and stay.

The code two modes make for one function can differ where its simulate nodes do not, so
`Program::hashFunctions` salts the hash of every function of a strict module. The keys of the JIT
caches come from that hash, which keeps strict code apart from plain code.

AOT is outside: a C++ compiler decides how the generated code rounds, and no das option reaches
it. A runtime built for fast math (`HOST_FAST_MATH`) is outside for the same reason.

## What strict math covers {#strict-covers}

Under strict math these compute with every product and sum rounded apart, in the interpreter and
both JITs, on every box
(`include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#strict-unfused`, repo root):

- `mad` of a `float`, a `double`, `float2`, `float3`, `float4` and the wide float vectors;
- `sin`, `cos` and `tan` of a `float`, `float2`, `float3`, `float4` and the wide float vectors;
- `sincos` of a `float`;
- `tanh`, `asin`, `acos`, `safe_asin`, `safe_acos`, `atan`, `atan2`, `atan_est` and `atan2_est` of
  a `float`, `float2`, `float3`, `float4` and the wide float vectors;
- `*` of `float4x4`, `float3x4` and `float3x3` by a matrix and by a vector, `rotate`,
  `inverse` and `determinant` of `float4x4`, and `orthonormal_inverse` of `float3x4`;
- `quat_mul`, `quat_mul_vec`, `quat_from_unit_vec_ang`, `quat_from_euler`, `euler_from_quat`,
  `quat_slerp` and `compose`, and the scale of `decompose`.

These add the lanes of a vector in one order on every box (`#strict-lane-sums`):

- `dot`, `length`, `length_sq`, `inv_length`, `inv_length_sq`, `distance`, `distance_sq`,
  `inv_distance`, `inv_distance_sq`, `fast_normalize`, `normalize`, `reflect` and `refract` of
  `float3`;
- `hadd` and `normalize` of `float4`, and `hadd` of the wide float vectors;
- `determinant` of `float3x3` and `float3x4`, `inverse` of `float3x4`, whose last column also
  rounds every product and sum apart, and `look_at`;
- `quat_from_unit_arc`, which takes the cosine of its arc from a `dot` of three lanes;
- `quat` of `float3x3`, `float3x4` and `float4x4`, and `decompose`, which mirror a matrix by the
  sign of that determinant and end in a unit vector of four lanes;
- `quat_slerp`, which takes the cosine of its arc from a `dot` of four lanes.

`quat_conjugate` changes signs and nothing else, so it has no strict node.

These have one body on every box where the plain ones call the C library (`#strict-floats`):

- `exp`, `exp2`, `log2` and `pow` of a `float`;
- `hypot` of a `float`, `float2`, `float3`, `float4` and the wide float vectors.

Every other call compiles as it does without the option. Many of those give the same bits on
every box anyway: the arithmetic, `sqrt`, the roundings, `min`, `max`, `abs`, `lerp`, and the
vector `exp`, `exp2`, `log`, `log2` and `pow`, whose bodies have no fused step.
`tests/math_bits/_strict_bits.txt` names the rows that do on x86-64 and aarch64
(`tests/ARCHITECTURE.md#math-bits-strict`, repo root). These do not:

- the functions the C library computes: `sinh`, `cosh`, `asinh`, `acosh`, `atanh`, `expm1`,
  `log10`, `log1p` and `cbrt` of a float and of a float vector, `exp_std` of a float, and every
  elementary function of a `double`;
- `rcp_est` and `rsqrt_est`, which start from the CPU's own table; the step of `rsqrt_est` on
  x86-64 is fused as the runtime was built, in a strict module too;
- a float converted to an integer it does not fit;
- `sin`, `cos` and `sincos` of an angle of 2^31 and above: x86 cuts the quadrant as an int,
  aarch64 as a float. So do the functions built on them: `quat_from_unit_vec_ang` and
  `quat_from_euler`, which take them of half the angle, and `quat_slerp`, of the arc times the
  weight;
- `cross` on aarch64 where a lane multiplies a zero by an infinity, and what is built on it:
  `determinant` of `float3x3` and `float3x4`, `inverse` of `float3x4`, `look_at`,
  `quat_mul_vec`, `quat_from_unit_arc`, `quat` of a matrix and `decompose`.

## The floats the C library computes {#strict-floats}

Without the option `exp`, `exp2`, `log2`, `pow`, `tanh`, `asin`, `acos`, `safe_asin`, `safe_acos`,
`atan`, `atan2` and `hypot` of a `float` are calls of the C library the runtime is linked with, and
two libraries differ in the last bit. A 32-bit x86 build by MSVC takes `exp`, `exp2`, `log2` and
`pow` from vecmath without the option too. The strict nodes of all but `hypot` (`strict_ftanh` to
`strict_fatan2` in `include/daScript/simulate/fused_math.h`, `StrictExp`, `StrictExp2`,
`StrictLog2` and `StrictPow` in `include/daScript/simulate/sim_policy.h`, repo root) call the body
of the vector form on one lane, so a float gives the bits of the x lane of a `float4`. In a strict
module neither JIT writes one of these for a float in place: both call the runtime, and the call
goes to the strict body (`#strict-node`). dasLLVM has intrinsics for `exp`, `exp2`, `log2`, `pow`
and `tanh` in a fast-math program, and takes none of them in a strict module of one.

- `exp`, `exp2`, `log2` and `pow` of a float are then the estimates the vectors have. `log2` is
  `v_log2_est_p5` (`modules/dasLLVM/ARCHITECTURE_VECTOR_MATH.md#vector-log2-estimate`, repo
  root), within 1e-5 of the exact `log2`, and `pow` is `exp2` of it times the exponent. So `pow`
  is off by up to 7e-6 of its value times the exponent: 0.07% at an exponent of 100, 40% at 1e5,
  and no digit is right at 1e6. Less exact than the C library, and the same on every box.
- These bodies give none of IEEE's special values. `log2` of 0 is -127, of a negative number the
  log of its size, of an infinity 128. `pow` of 0 is 2 to the power of -127 times the exponent:
  7.7e-20 for 0.5, 0.41 for 0.01, 1.7e38 for -1, and 0 from an exponent of about 1.2 up. `pow` of
  a negative base and a fractional exponent is a number, and `exp` and `exp2` of a NaN are an
  infinity. `atan2` is for normal numbers and zeros, as its vector is: of two numbers both below
  1.2e-38 in size it is not their angle, and of two infinities it is a NaN. A strict module that
  needs IEEE's answers, or a `pow` with a big exponent, takes the function of a `double`.
- vecmath has no `hypot`. `strict_fhypot` is the square root of the sum of the squares in
  `double`, rounded to a `float`: a square of a float is exact in a double, so every step is one
  IEEE operation. A 32-bit x86 build that computes doubles on the x87 unit rounds at another
  width and is outside this. It answers an infinity where either argument is one, beside a NaN too, as the C
  library does. `hypot` of a vector calls it for each lane.

## One order for the lanes of a sum {#strict-lane-sums}

A sum of floats rounds at each step, so the order of the steps decides its last bit, and the whole
sum where the lanes cancel. vecmath adds the lanes of a vector in the order that is cheapest for
its target, and the targets differ (`modules/dasLLVM/ARCHITECTURE_VECTOR_MATH.md#lane-sum-order`,
repo root): an x86-64 build adds three products as (x + z) + y, and a wasm one adds the four lanes
of `hadd` as (x + z) + (y + w).

Strict math takes the order of aarch64 in every build: (x + y) + z for three lanes, (x + y) +
(z + w) for four. `v_dot3_x_strict` and `v_hadd4_x_strict`
(`include/daScript/simulate/vecmath_unfused.h`, repo root) are those two sums. Each is a function
of vecmath where one has the order - `v_dot3_x` on aarch64 and `v_hadd3_x` of the products
elsewhere, `v_hadd4_x` on aarch64 and on x86-64 - and is written out where none has. The
`strict_*` functions of `fused_math.h` and `aot_builtin_math.h` are the strict nodes of the vector
builtins `#strict-covers` lists, and both JITs emit the same order (`lane_order` of dasLLVM,
`sum_lanes` of dasAsm). `inv_length_sq`, `reflect` and `refract` of `float3`, `hadd` of a wide
vector, the matrix functions and the quaternion functions are calls in both JITs, and in a strict module the call reaches
the body the strict node runs (`#strict-node`). A sum of two lanes, `v_dot4_x` and `hadd` of three lanes have that order in
every build, so `dot`, `length` and their kin of `float4` have no strict node. `normalize` of
`float4` has one, on `v_dot4_x`; the plain one sums through `v_dot4`, which adds in the same order.
`v_dot3_x_strict` multiplies with `v_mul`, and a build keeps the product and the sum apart
(`include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#no-contraction`, repo root).
On x86-64 the strict sum of three products is the instructions of the plain one in another order,
and the strict `hadd` of four is the plain one.

`v_norm3_strict` divides a vector by the root of that sum of three. `v_mat33_det_strict`,
`v_mat44_det43_strict`, `v_mat33_inverse_strict`, `v_mat44_inverse43_strict` and
`v_mat44_make_look_at_strict` are the vecmath bodies of those names over `v_dot3_x_strict` and
`v_norm3_strict`, and they are the strict nodes of `determinant` of `float3x3` and `float3x4`,
`inverse` of `float3x4` and `look_at`. Their cross products need no copy: `v_cross3` rounds both
products of a lane in every build.

The quaternion bodies sum the same way. `v_quat_from_unit_arc_strict` takes the cosine of the arc
from `v_dot3_x_strict`. `v_quat_from_mat33_strict`, `v_quat_from_mat43_strict` and
`v_mat4_decompose_strict` read the sign of `v_mat33_det_strict` and `v_mat44_det43_strict`, which
says whether the matrix is mirrored. `v_dot4_strict` and `v_norm4_strict` are the dot product and
the unit vector of four lanes over `v_hadd4_x_strict`. `v_quat_slerp_strict` takes the cosine of
its arc from the first and, next to the same rotation or its opposite, ends in the second.
`v_quat_from_mat33_strict`, `v_mat4_decompose_strict` and `v_quat_180_from_unit_strict`, which is
the half turn `v_quat_from_unit_arc_strict` answers for opposite vectors, end in the second too.
