# Simulate headers architecture - the multiply-adds the runtime rounds once

Companion of `ARCHITECTURE.md`. Which builds of the runtime fuse their float math, how strict math
rounds twice inside a build that fuses, and what keeps the interpreter, the two JITs and AOT at the
same bits on one box.

## The build says whether the runtime fuses {#build-fuses}

A fused multiply-add rounds `a * b + c` once; a multiply and an add round it twice. The two differ
in the last bit, and by far more where the sum cancels: the range reduction of `sin(1e6)` is 0.03
off without the fused step. vecmath fuses its `v_madd`, `v_msub` and `v_nmsub` steps where the
compiler's target has the instruction (`VECMATH_FUSED_MADD`), and the runtime fuses there and
nowhere else: a node inlines the vecmath body, with no test of the CPU, no pointer and no call
between them.

| Build | Fuses |
|---|---|
| aarch64 | yes, always |
| x86-64 with `DAS_AVX2_FMA` on, the default | yes: gcc and clang compile with `-mavx2 -mfma -mf16c`, MSVC and clang-cl with `/arch:AVX2` |
| x86-64 with `DAS_AVX2_FMA` off | no: the target is plain x86-64, which is SSE2 |
| 32-bit x86, wasm, scalar vecmath, `VECMATH_NO_FMA` | no |

`DAS_AVX2_FMA` (`CMakeLists.txt`, repo root) is one option for the whole tree; `SETUP_COMPILER`
(`CMakeCommon.txt`, repo root) sets its flags for every target, so the runtime, the modules and the
AOT code of one build agree. The three compilers target the same level, so a program gives the same
bits whichever of them built the runtime. A default x86-64 binary runs only on a CPU with AVX2 and
FMA. `-mf16c` is there because vecmath takes a target with AVX2 to have the half-float conversions,
as `/arch:AVX2` does; every CPU with AVX2 has them. A `DAS_VECMATH_SCALAR` build gets no such flags,
and the scalar backend fuses on no target, aarch64 too (`#no-contraction`). A
wasm build with `DAS_WASM_RELAXED_SIMD` (off by default) stands outside the table: its `v_madd`
fuses where the engine likes to, and `das_math_is_fused()` answers false.

`mad` of a vector is `v_madd`. `plain_mad` (`fused_math.h`) is `mad` of a `float` and of a
`double`: `fmaf` and `fma`, which gcc and clang compile to the one instruction; the instruction's
intrinsic under MSVC, which calls the C library for the two; and a product and a sum in a build
that does not fuse.

`das_math_is_fused()` (`src/simulate/fused_math.cpp`, repo root) is the answer of the build the
runtime came from. It is `math_is_fused()` of the `jit` module: dasAsm and dasLLVM fuse what the
runtime fuses and nothing more, and the key of dasLLVM's DLL cache folds it. Both JITs write `mad`,
`sin`, `cos`, `tan`, the vector `tanh` and `rsqrt_est` in place, with the same steps fused; for the
other functions with such a step - `sincos`, `asin`, `acos`, `atan`, `atan2`, their `_est` forms,
the matrix and quaternion functions - every tier calls the runtime. So one box gives one answer in
the interpreter and in both JITs, and two boxes that run one build give the same one. The product
by two in `smoothstep` of a vector cannot round, as its other factor is between 0 and 1, so it is
the same fused or not.

AOT code follows the flags it is compiled with. AOT code that CMake builds in this tree takes the
tree's flags and gives the interpreter's bits; a host that builds AOT code with its own CMake sets
the flags of its runtime itself.

A program dasLLVM compiles for a named CPU class (`DAS_JIT_BASELINE`, `-exe`) fuses as its class
does. A class without FMA answers unfused on a box whose interpreter fuses. dasAsm code for such a
class calls the runtime instead, so it keeps the interpreter's bits.

`exp`, `exp2`, `log`, `log2`, `pow` and `lerp` of a vector fuse nowhere, so their bits are the same
on every x86-64 box. The reciprocal estimates are not: AMD and Intel tables give them apart.

## Strict math rounds twice in every build {#strict-unfused}

In a module with `options strict_math` (`src/ast/ARCHITECTURE_STRICT_MATH.md#strict-covers`, repo
root) the interpreter's node for `mad`, `sin`, `cos`, `tan`, `sincos`, `tanh`, `asin`,
`acos`, `safe_asin`, `safe_acos`, `atan` and `atan2`, and `atan_est` and `atan2_est` calls
a `strict_*` function of `fused_math.h`. `strict_mad` is a product and a sum, of a vector through
`v_madd_unfused`; in a 32-bit x86 build the float one multiplies and adds in SSE, because the x87
unit keeps the product wider than a float. The others are the unfused bodies
(`#unfused-bodies`). All of them are inlined into the node as the plain ones are: which node runs
was settled at simulation, and a strict call carries no test, no pointer and no call that a plain
one does not. The node of a matrix function calls the wrapper its plain node calls, over the
unfused body: `float4x4_mul_with<v_mat44_mul_unfused>` beside `float4x4_mul`, which is
`float4x4_mul_with<v_mat44_mul>` (`aot_builtin_matrix.h`, `src/builtin/module_builtin_math.cpp`,
repo root). `determinant` of `float3x3` and `float3x4`, `inverse` of `float3x4` and `look_at` take
a body over the strict lane sum the same way
(`src/ast/ARCHITECTURE_STRICT_MATH.md#strict-lane-sums`, repo root). The quaternion functions
with a strict node, `compose` and `decompose` have wrappers of the same kind in
`module_builtin_math.cpp`:
`quat_mul_with<v_quat_mul_quat_unfused>` beside `quat_mul`. The wrapper is inlined into
both, so the plain node runs the code it ran without it.

Both JITs write the same steps in place, as a product and a sum. `sincos` of a float, `sin`,
`cos`, `tan` and `tanh` of a wide vector, the inverse trigonometric functions of a vector of any
width, `atan_est` and `atan2_est` of a float, the functions of a float with a strict node whose
plain node calls the C library, `hypot`, the matrix functions and the quaternion functions
are calls of the runtime in both JITs, and in a strict module the call goes to the function the strict node inlines
(`src/ast/ARCHITECTURE_STRICT_MATH.md#strict-node`, repo root). The Newton step of `rsqrt_est` on
x86-64 is outside: it has no strict node, and both JITs fuse it in a strict module as the runtime
does.

## The unfused bodies {#unfused-bodies}

vecmath picks the fused or the unfused form of a function by a define when its header is included,
so one build holds one of the two. `vecmath_unfused.h` holds the other one for the functions strict
math needs: `v_sincos_unfused`, `v_sin_unfused`, `v_cos_unfused`, `v_tan_unfused` and
`v_tanh_unfused` are `v_sincos`, `v_tan` and `v_tanh` of `include/vecmath/dag_vecMath_trig.h` (repo
root) as a build without FMA compiles them, written out by hand with every `v_madd` and `v_nmsub`
step as `v_madd_unfused` and `v_nmsub_unfused`. `v_asin_unfused` and `v_acos_unfused`, over
`v_asin_terms_unfused`, are `v_asin` and `v_acos` of `include/vecmath/dag_vecMath_acos.h` (repo
root) made the same way, the `madd` and `nmsub` of `vecmath_ieee` included, and `v_atan_unfused`,
`v_atan_est_unfused`, `v_atan2_unfused` and `v_atan2_est_unfused` are their namesakes of
`dag_vecMath_trig.h`; the range reduction and the octant step of the arc tangents have no fused
step, so the copies call vecmath's own `v_atan_reduce_internal` and `v_atan2_octant_internal`.
`v_safe_asin_unfused` and `v_safe_acos_unfused` clamp and call. The matrix bodies are copies of
`include/vecmath/dag_vecMath_common.h` (repo root) made the same way, a `v_msub` step as
`v_msub_unfused`: `v_mat44_mul_vec4_unfused`, `v_mat44_mul_vec3v_unfused`,
`v_mat44_mul_vec3p_unfused`, `v_mat44_mul_unfused`, `v_mat44_mul43_unfused`,
`v_mat44_orthonormal_inverse43_unfused`, `v_mat44_inverse_unfused` and `v_mat44_det_unfused`.
`v_mat33_mul_vec3_unfused` is `v_mat44_mul_vec3v_unfused` over the three columns. The quaternion
bodies are copies of the same file: `v_quat_mul_quat_unfused`, `v_quat_mul_vec3_unfused`,
`v_mat44_compose_unfused` and `v_mat44_scale43_sq_unfused`, and over the unfused sine, cosine and
arc tangent `v_quat_from_unit_vec_ang_unfused`, `v_quat_from_euler_unfused` and
`v_euler_from_quat_unfused`, which adds its two products where vecmath has `v_dot2`. The header is
this tree's own and edits no file of vecmath. It also holds the lane sums of strict math and the
matrix and quaternion bodies over them (`src/ast/ARCHITECTURE_STRICT_MATH.md#strict-lane-sums`,
repo root).

- The sine and the cosine take `q * pi/2` off the angle in three steps (`_SINCOS_DP1`,
  `_SINCOS_DP2`, `_SINCOS_KC2`), where the fused `v_sincos` takes two.
- They cut the quadrant as the JITs of the target do: as an int on x86, as a float elsewhere.
  `v_sincos` cuts it as an int only in an SSE build without AVX. The two agree below 2^31.
- `v_madd_unfused` and `v_nmsub_unfused` are the `add`, `sub` and `mul` of `vecmath_ieee`, which
  fast math does not reorder. Every product of the trigonometric bodies and their inverses whose
  sum follows goes through them, also where vecmath writes `v_add(v_mul(a, b), c)`. gcc holds a product and its sum apart
  with an empty asm statement, MSVC with `float_control(precise)`. clang joins them where
  contraction is `fast`, as a bare `-ffast-math` sets it: that mode disregards the pragma
  `vecmath_ieee` relies on, so a clang host keeps `-ffp-contract=off` (`#no-contraction`).
- `v_dot3_x_strict` multiplies with `v_mul`, not with the `mul` of `vecmath_ieee`:
  `#no-contraction` alone keeps its products and sums apart. The matrix bodies keep the `v_mul`
  and `v_add` vecmath has in them for the same reason. `v_mat44_inverse_unfused` and
  `v_mat44_det_unfused` end in `v_dot4_strict`, which is `v_hadd4_x_strict` of the products, where
  vecmath has `v_dot4`: the
  sum has the order of `v_dot4` in every backend.

`test_vecmath_unfused` (`tests-cpp/big/vecmath_backend`, repo root) compiles vecmath with
`VECMATH_NO_FMA` beside the header, both with contraction off, since gcc in a fast-math build would
fuse the reference, and compares the two bit for bit on the native backend: a change to `v_sincos`,
`v_tan`, `v_tanh`, `v_asin`, `v_acos`, an arc tangent or one of the unfused matrix and quaternion
bodies that the header does not follow fails there. So does one to `v_quat_slerp`,
`v_quat_from_mat33` or `v_mat4_decompose`: their strict bodies sum the lanes as the native
backends do wherever the sign of the determinant is the same. The scalar backend is no reference
for it: a `DAS_VECMATH_SCALAR` build does not build the test. `test_vecmath_fast_math` runs the four trigonometric bodies and `v_asin_unfused`, `v_acos_unfused`,
`v_atan_unfused` and `v_atan2_unfused` under fast math.
`tests/math_bits/_strict_bits.txt` (repo root) holds the bits every box must give.

## No build contracts a product and a sum on its own {#no-contraction}

gcc by default fuses any product with the sum that uses it, across statements; clang does it inside
one expression. On a target with FMA, which every default build has, either one changes the bits
of an expression whose source rounds twice: `strict_mad`, the interpreter's own `a * b + c`, and
`a * b + c` of AOT code under clang. `SETUP_COMPILER` (`CMakeCommon.txt`) turns that off
(`-ffp-contract=off`) in every build but a fast-math one. MSVC does not contract under
`/fp:precise`. A host that builds AOT code with its own CMake sets the flag itself.

The scalar backend of vecmath sets `float_control(precise, on)` over its header, which under clang
turns contraction back on whatever the flag says. On a target with FMA clang would fuse every body
there that is one expression: `v_madd`, `v_msub`, `v_nmsub`, the dot and the cross products. The
header sets `#pragma clang fp contract(off)` right after, so the backend rounds every product and
sum apart, as `das_math_is_fused()` says of it.

## The sine and the cosine of a double are two calls {#sine-cosine-apart}

On macOS and iOS clang turns `sin(x)` and `cos(x)` of one double into one call of the C library,
`__sincos_stret`, and its sine differs in the last bit from what `sin` answers for about one
argument in 500. The interpreter calls the two apart, so AOT code that uses both would differ from
it. `-fno-builtin-sin` does not stop this: the C++ library of the SDK calls the compiler's own
`sin`. So `aot_builtin_math.h` declares the two C functions there under names of its own with their
linker symbols, and clang does not know them.

## The CPU query {#cpu-query}

`das_cpu_supports(name)` (`src/simulate/cpu_supports.cpp`) answers `cpu_supports` of das, the kernel
variants of `[tune]`, and the features both JITs emit for. Names are LLVM's
target-feature spellings, which the force-features knobs of dasLLVM pass on as they are. It fails
closed: an unknown name, and a name of another architecture, answer false, so code gated on it never
runs where its instructions trap.

- **x86**: cpuid, and the register state the system saves (OSXSAVE and XCR0). A 256-bit feature
  needs xmm and ymm saved, an AVX-512 one the opmask and zmm state too, an AMX one the tile state.
  The tile bits of XCR0 say what the kernel booted with; the grant one Linux process asks for with
  `arch_prctl` is a separate step the AMX user takes.
- **aarch64** has no cpuid for user code: macOS answers through `sysctl`, Linux through the
  `AT_HWCAP` words, Windows through `IsProcessorFeaturePresent`. `neon` and `fp-armv8` are always
  there. The `HWCAP` bits a kernel header lacks are defined in the file; their positions are ABI.
- **wasm** answers `simd128`, by what the runtime was compiled for.
