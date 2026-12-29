# Simulate headers architecture - the multiply-adds the runtime rounds once

Companion of `ARCHITECTURE.md`. What the interpreter's float math fuses, how a build that cannot
assume FMA picks it by the CPU, and what keeps the interpreter, the two JITs and AOT at the same
bits on one box.

## The CPU says whether the runtime fuses {#fused-by-cpu}

A fused multiply-add rounds `a * b + c` once; a multiply and an add round it twice. The two differ
in the last bit, and by far more where the sum cancels: the range reduction of `sin(1e6)` is 0.03
off without the fused step. Both JITs build for the CPU they run on, so they fuse on every x86-64
box with FMA. The runtime's own compile often cannot: a gcc or clang build targets plain x86-64,
which has no FMA. `fused_math.h` closes that gap. The functions of `math` that the JITs write in
place and whose vecmath body has a `v_madd` or a `v_nmsub` step - `mad`, `sin`, `cos`, `tan` and the
vector `tanh` - go through a `math_*` wrapper, and so does `sincos`, which answers what `sin` and
`cos` do. The other functions with such a step have no wrapper: `asin`, `acos`, `atan`, `atan2`,
their `_est` forms, and the matrix and quaternion functions fuse as the runtime was compiled. Every
tier calls the runtime for them, so one box gives one answer and two builds may give two.
`smoothstep` of a vector needs no wrapper: the product in its step is by two, which never rounds.

| Build | What a wrapper does |
|---|---|
| vecmath compiled with FMA (`VECMATH_FUSED_MADD`: aarch64, MSVC with `/arch:AVX2`, `-mfma`) | calls vecmath; `das_math_is_fused()` is true |
| x86-64 compiled without FMA (`DAS_FUSED_BY_CPU` is 1) | tests `g_fusedMath`, set at startup from `das_cpu_supports("fma")`, and calls the second vecmath or the build's own |
| everything else: wasm, 32-bit x86, scalar vecmath, `VECMATH_NO_FMA` | calls vecmath unfused; `das_math_is_fused()` is false |

A wasm build with `DAS_WASM_RELAXED_SIMD` (off by default) stands outside the table: its `v_madd`
fuses where the engine likes to, and `das_math_is_fused()` answers false.

`mad` is one instruction, so its fused form is written in place: an intrinsic under MSVC, an inline
`vfmadd213` under gcc and clang, which refuse the intrinsic in a function not compiled for FMA. The
`sin` family is a call through `g_fusedMath`. Its cost over the inlined vecmath body is the call;
the fused body is the shorter one.

`das_math_is_fused()` is the one answer everything else reads. It is `math_is_fused()` of the `jit`
module: dasAsm and dasLLVM fuse what the runtime fuses and nothing more, and the key of dasLLVM's
DLL cache folds it. AOT code calls the same wrappers. So one box gives one answer in every tier. Two
boxes may give two: a box without FMA, or a build with `VECMATH_NO_FMA`, answers unfused.

A program dasLLVM compiles for a named CPU class (`DAS_JIT_BASELINE`, `-exe`) fuses as its class
does. A class without FMA answers unfused on a box whose interpreter fuses. dasAsm code for such a
class calls the runtime instead, so it keeps the interpreter's bits.

`exp`, `exp2`, `log`, `log2`, `pow` and `lerp` of a vector fuse nowhere, so their bits are the same
on every x86-64 box. The reciprocal estimates are not: AMD and Intel tables give them apart.

## Strict math rounds twice on every box {#strict-unfused}

In a module with `options strict_math` (`src/ast/ARCHITECTURE_STRICT_MATH.md#strict-covers`, repo
root) the interpreter calls a `strict_*` twin of the wrapper for `mad`, `sin`, `cos`, `tan` and the
vector `tanh`. `strict_mad` is a product and a sum; in a 32-bit x86 build the float one multiplies
and adds in SSE, because the x87 unit keeps the product wider than a float. The other four call
vecmath with every `v_madd` and `v_nmsub` step rounded twice, the same body on every box but a wasm build with
`DAS_WASM_RELAXED_SIMD`, whose `v_madd` fuses where the engine likes to (`#fused-by-cpu`):

| Build | What `strict_sin`, `strict_cos`, `strict_tan`, `strict_tanh` call |
|---|---|
| vecmath compiled with FMA (`VECMATH_FUSED_MADD`) | the second vecmath, which does not fuse there, through `g_secondVecmath` (`#second-vecmath`) |
| every other build | vecmath itself, which rounds twice there |

Both JITs write the same steps in place, as a product and a sum. `sincos` has no strict twin: both
JITs call the runtime for it, and so they do for `sin`, `cos`, `tan` and `tanh` of a wide vector,
whose interpreter nodes therefore stay the plain ones.

## A second vecmath inside one build {#second-vecmath}

`src/simulate/fused_math_kernels.cpp` includes vecmath again, inside the namespace
`das_second_vecmath`, rounding the other way than the build's own vecmath does, and
`g_secondVecmath` (`fused_math.cpp`) holds its kernels. The functions come from the same source, so
a change to `v_sin` changes both. The system headers come first and outside the namespace.

| Build | The second vecmath | Who calls it |
|---|---|---|
| x86-64 compiled without FMA (`DAS_FUSED_BY_CPU` is 1) | fuses: the compiler's target is raised to `avx,fma` for that one file (`#pragma clang attribute`, `#pragma GCC target`; MSVC needs no switch) | the `math_*` wrappers, on a CPU with FMA |
| vecmath compiled with FMA (`VECMATH_FUSED_MADD`) | does not fuse: `VECMATH_NO_FMA` is set, so `v_madd` and `v_nmsub` are a product and a sum | the `strict_*` functions |
| `VECMATH_NO_FMA`, wasm, a scalar build | none, the file is empty | |

Where it fuses, the macros `__AVX__` and `__FMA__` are set by hand where the pragma leaves them
unset (clang), because vecmath picks its paths by them. The kernels take and return `vec4f` and
carry no inline function out of the file: an inline function compiled for AVX that the linker
merged with its plain twin would crash a box without AVX.

## No build contracts a product and a sum on its own {#no-contraction}

gcc by default fuses any product with the sum that uses it, across statements; clang does it inside
one expression. On a target with FMA either one changes the bits of an expression whose source
rounds twice: the interpreter's answers in a gcc build for aarch64, and `a * b + c` of AOT code
under clang. `SETUP_COMPILER` (`CMakeCommon.txt`) turns that off (`-ffp-contract=off`) in every
build but a fast-math one, and the kernels file turns it off for itself, since a host may compile
it with its own flags; it does so above its includes, because `vmlaq_f32` of `arm_neon.h` is a
product and a sum in the header. MSVC does not contract under `/fp:precise`. A
host that builds AOT code with its own CMake sets the flag itself.

## The sine and the cosine of a double are two calls {#sine-cosine-apart}

On macOS and iOS clang turns `sin(x)` and `cos(x)` of one double into one call of the C library,
`__sincos_stret`, and its sine differs in the last bit from what `sin` answers for about one
argument in 500. The interpreter calls the two apart, so AOT code that uses both would differ from
it. `-fno-builtin-sin` does not stop this: the C++ library of the SDK calls the compiler's own
`sin`. So `aot_builtin_math.h` declares the two C functions there under names of its own with their
linker symbols, and clang does not know them.

## The CPU query {#cpu-query}

`das_cpu_supports(name)` (`src/simulate/cpu_supports.cpp`) answers `cpu_supports` of das, the fused
kernels, the kernel variants of `[tune]`, and the features both JITs emit for. Names are LLVM's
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
