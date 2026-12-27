# dasLLVM Architecture - the inline-polynomial vector math rail

Companion of `ARCHITECTURE.md` (its inline-polynomial rail section routes here). Contract:
`ARCHITECTURE_COMMON.md` (repo root).

## The inline-polynomial rail {#vector-poly-rail}

`math::exp`, `sin`, `cos`, `tan`, `exp2`, `log2`, `log`, `pow` and the three hyperbolics on a
float VECTOR type are emitted as inline IR by the `build_vector_*` emitters in
`llvm_jit_intrin.das`. The default lowering is `@llvm.<op>.vNf32`, which scalarizes to N libm
calls on any target without a vector libm - all of ours. Each emitter replaces that call with
the SAME polynomial the interpreter and AOT already run (vecmath, `include/vecmath/`), written
as generic vector IR (`fmuladd`, `trunc`, `floor`, `fptosi.sat`, integer masks and selects)
that the backend lowers to one vector instruction apiece - so the three rails agree instead of
merely being close (`#vector-hyperbolic-divergence` is the one family that cannot). sin and cos mirror `v_sincos`
(quadrant = round(x*2/pi), the two-constant Cody-Waite reduction where the target fuses and three
unfused constants where it does not, a degree-3-in-x^2 pair); tan
mirrors `v_tan` (4/pi octants, three reduction constants, its own minimax); exp2, log2, log and
pow mirror `v_exp2`, `v_log2_est_p5`, `v_log` and `v_pow`. The gates: log2 and log take the
rail on every target (`vmath_vector_float`) - masks and Horner steps with no guard branch; on
x64 `log2(float4)` runs in 2.4 ns per vector against 15-20 ns for four scalarized `log2f` calls
(`log` 2.8 against 17-19) - and pow always did, riding that log2 plus exp2's clamp; the rest
takes it by measurement, target by target (`vmath_poly_gate`, `vmath_exp_gate`,
`vmath_hyper_gate`): aarch64 all of it, a wasm target all but `cosh`, x64 all but `sinh` and
`cosh`. `exp` has two shapes (`vmath_exp_gate`). Where the range guard is cheap - aarch64, and
x64 with AVX-512 - it is the range-guarded polynomial (`build_vector_expf`), 3.9e-6 relative off the
interpreter: 2.1 ns per vector on an M1 against 2.2 for the other shape, 1.8 against 2.3 on a
Zen 4. Every other target takes the interpreter's own: `v_exp` is `exp2(x * log2(e))`, so the
exp2 emitter serves it and the JIT's bits are the interpreter's - 2.4 ns against the guarded
shape's 4.4 under the AVX2 class, 3.9 against 8.3 on a Zen 2, 3.3 against 8.0 in wasm.
In nanoseconds a float4 vector, four scalar calls against the rail - a
Zen 4 box (glibc) under its own AVX-512 and under the AVX2 class, a Zen 2 box (the MSVC runtime),
and wasm64 under V8:

| entry | Zen 4 calls | AVX-512 | AVX2 class | Zen 2 calls | Zen 2 rail | wasm calls | wasm rail |
|---|---|---|---|---|---|---|---|
| `sin` | 8.9 | 3.1 | 3.4 | 21.8 | 5.3 | 20 | 3.8 |
| `cos` | 9.7 | 3.2 | 3.5 | 20.5 | 5.6 | 20 | 3.7 |
| `tan` | 15 | 4.4 | 5.4 | 31.4 | 8.2 | 28 | 5.9 |
| `exp2` | 8.9 | 2.2 | 2.2 | 10.3 | 3.5 | 10.9 | 3.1 |
| `tanh` | 33 | 3.7 | 8.4 | 39.4 | 11.4 | 34 | 17 |
| `exp` | 8.9 | 1.8 | 2.4 | 9.0 | 3.9 | 9.1 | 3.3 |
| `sinh` | 35.5 | 4.6 | 12.9 | 23.8 | 26.8 | 34 | 23 |
| `cosh` | 17.6 | 3.8 | 11.9 | 22.4 | 24.7 | 17 | 21 |

`sinh` and `cosh` pay the exp polynomial's range guard twice. Those two keep the scalar calls
on x64: Zen 4 gains on them, Zen 2 is behind, and a class cannot tell the two boxes apart. On a
wasm target `cosh` loses outright.
Scalar float and double keep the libm intrinsic on every target: libm is correctly
rounded and one scalar call carries no scalarization penalty.

### Fusion is part of the polynomial {#vector-poly-fusion}

A Horner step vecmath writes as `v_add(v_mul(..))` is emitted unfused - `vmath_poly_step`, an
fmul then an fadd - and only the chains vecmath writes as `v_madd` / `v_nmsub` go through
`vmath_fma`. The exp2 and log2 chains alternate sign heavily enough that one contracted step
moves the result by several ulp, so emitting `@llvm.fmuladd` for them costs bit-exact agreement
with the interpreter and AOT: measured over 200k lanes, unfused is identical and fused is up to
1.9e-6 apart. Where vecmath does fuse, fusion is load-bearing rather than optional - the sincos
Cody-Waite reduction rounds `x - qf*KC1` into noise at |x| ~ 1e5 without it, so each side that
does not fuse reduces with three unfused constants instead, the first two short enough that
their products with qf are exact for |x| < 1.2e4. Each side takes its own fusion: `v_sincos`
its build's (`VECMATH_IEEE_FUSED_MADD`), the emitter its target's (aarch64, or x64 with FMA).

A target with no fused multiply-add - wasm, an x64 class without FMA - emits `@llvm.fmuladd` as a
multiply and an add. There `sin` and `cos` stay within 1.2e-7 of libm for |x| up to 1e4 and
within 9.6e-7 up to 1e5, 9.7e-7 from the fused result, and
`tan`, `exp2` and the hyperbolics hold their aarch64 bounds. An x64 target with FMA fuses, and its
`sin` and `cos` are within one ulp of libm over |x| up to 1e5.

The interpreter's fusion is its build's: vecmath's `v_madd` is an FMA on aarch64 and in an MSVC x64
build with AVX2, a multiply and an add in a clang or gcc x64 build. The emitted `sin`, `cos` and
`tan` are the interpreter's bit for bit where the two fuse alike; where they do not, they differ
by the unfused side's error. `exp2`, which fuses nowhere, is bit for bit on every pairing.

The interpreter side of that bit-exactness is a precondition the emitters cannot enforce: it holds
while the host compiler does not contract vecmath's POLY macros itself. clang's default `-ffp-contract=on`
contracts only inside one source expression, so the inlined `v_add(v_mul(..))` pair stays two instructions;
GCC's default `fast` contracts across statements and would fuse them. CMake pins neither flag, so on a
GCC-built interpreter it is the vecmath rail that moves, not the emitted one.

NaN carries lane for lane on this rail, and that has to be built in: a clamp or a float-to-int
conversion written with ordered compares replaces a NaN lane with a number, and no accuracy bound
can see the substitution because a bound only reads lanes that produced a number. So `tanh` selects
its operand back over its `[-9,9]` clamp through `fcmp uno`, and the sincos quadrant and the tan
octant convert through `llvm.fptosi.sat` rather than `fptosi`, whose result for NaN and for
out-of-range input is poison. The guarded `exp` is the one member of the rail that still
diverges on NaN: it answers NaN for `exp(NaN)` where the interpreter, and the exp2-shaped `exp`
of every other target, answers inf.

### log2 is an estimate, and its specials are not IEEE {#vector-log2-estimate}

`build_vector_log2` mirrors vecmath's `v_log2_est_p5`: the exponent field gives the integer part,
the mantissa is forced into [1,2) and fed to a degree-5 minimax, and the `p*(m-1)` shape is what
makes log2(1) exactly 0. It is an ESTIMATE (3.7e-5 relative at worst, just below x == 1 where that
combine cancels) the interpreter and AOT have always used, so the JIT matching it is the point: the
tiers agreeing is the property that wins, and a better log2 goes into vecmath for every tier, never
into one rail. `math::log` is it scaled by ln2 and `math::pow` is `exp2(log2_est(x) * y)`, so both
inherit the error, pow amplified by |y|. The estimate reads the exponent through a mask and never
produces -inf or NaN: log2(0) is -127 and log2(-x) == log2(|x|); `pow_est(-2, 3)` is +8 for the
same reason, and `pow` puts the sign back for an odd integer exponent (`v_pow_signed`, the
emitter's XOR) to answer libm's -8 - all on every tier and target, since the three take the rail
everywhere; a caller that needs IEEE's -inf and NaN has the scalar `log2`.
`tests/llvm_vector_math.das` pins the bounds and the special values.

### The hyperbolics have no interpreter twin {#vector-hyperbolic-divergence}

vecmath carries no vector sinh/cosh/tanh, so `SimPolicy` binds `vsinh`/`vcosh`/`vtanh`
(`aot_builtin_math.h`), which call libm once per lane. `build_vector_hyper` builds all three on
`build_vector_expf` instead, so on this one family the JIT diverges from interp and AOT by the
exp polynomial's error rather than agreeing with them - the opposite trade from every other
emitter on the rail, taken because the consumer (GELU over float4 rows) otherwise pays four
libm calls per vector. `tests/llvm_vector_math.das` asserts the size of that divergence.

## A float2 is emitted lane by lane {#float2-lanes}

The arithmetic operators of a `float2` (`+ - * /` and their assigning forms), unary minus,
`dot`, `length`, `length_sq`, `inv_length`, `distance`, `distance_sq`, `inv_distance`,
`inv_distance_sq`, `normalize` and `fast_normalize` are emitted as scalar operations on the two
lanes: an extract of each lane, the operation, and an insert of each result (`LLVMBuildFloat2Op`,
`LLVMBuildFloat2Neg`, `LLVMBuildFloat2Dot` in `llvm_boost.das`). The value itself stays a `<2 x float>`: arguments, results, loads, stores and
phis keep that type, so no calling convention and no layout depends on this.

LLVM does not take a packed two-lane value apart because code works on its lanes. One packed
user of a `float2` a loop carries from step to step keeps the value packed, and every step then
pays a lane move out of the vector and one back in, on the chain the next step waits for.
Emitted lane by lane the value has no packed user: it lives in two scalar registers, and the
optimizer packs it where packing pays. A loop over an array of `float2` comes out as the same
packed two-lane operations as before. Both halves are needed: with a packed `length` beside
lane-wise operators, or the reverse, the carried value stays packed.
`benchmarks/core/math/float2_arrays.das` holds both kinds of loop.

Whether the carried value ends up in scalar registers is the optimizer's choice for the target.
An x86-avx2 compile leaves it scalar; an arm64 compile packs the lane operations again and
carries the value packed, which is slower there than the same chain written on two floats.
`tests/uncategorized.das` asserts the scalar shape on an x86-avx2 compile, on every host.

`float3` and `float4`, the integer pairs, comparisons, `min` / `max` / `abs` and the functions
of the polynomial rail (`#vector-poly-rail`) are emitted packed. A packed user among them keeps
a carried `float2` packed, which is the code this section replaces, never a slower one.

## A float3 read four lanes wide {#vec3-wide-read}

A `float3` is 12 bytes. Under `[hint(vec3_ldu)]` or `options _jit_vec3_ldu` its read is one
four-lane load with the last lane dropped (`LLVMBuildLoadVector3Wide`, `llvm_boost.das`), which
reads 4 bytes past the vector; without them it is three scalar loads. `LLVMBuildLoadData2Aligned`
(`llvm_jit_common.das`) takes the wide form for memory behind a pointer - an array element, a
field - and never for a slot of the function's own frame or a field or element of one
(`is_frame_slot`). A local read four lanes wide and written three lanes wide makes LLVM carry
four lanes and blend the fourth back after every write; in a loop that blend sits on the chain
the next pass waits for, and the hinted loop runs slower than the plain one. The wide read of a
local would also read past a 12-byte stack slot.

What the optimizer does with the wide load is its choice for the target: an x86-avx2 compile
keeps it, an arm64 compile narrows a read whose fourth lane nothing uses. `tests/llvm_jit_hints.das`
asserts the emitted loads on the host and the kept load on an x86-avx2 compile.

## A float lane sum adds in the runtime's order {#lane-sum-order}

A sum of floats rounds at each step, so its order decides the last bit, and the whole sum where
the lanes cancel: 2^24, 1, -2^24, 1 add to 1, 2 or 0. `build_fadd` (`llvm_jit_intrin.das`) emits
the sum of `hadd` and of the products inside `dot`, `length`, `length_sq` and the functions built
on them. `lane_order` gives it the order of vecmath's `v_hadd3_x`, `v_hadd4_x`, `v_dot3_x` and
`v_dot4_x`, so the JIT, the interpreter and AOT answer the same bits:

| Sum | x86-64, runtime built for SSE4 | x86-64, below SSE4 | aarch64 | wasm |
|---|---|---|---|---|
| `hadd` of four | (x + y) + (z + w) | (x + z) + (y + w) | (x + y) + (z + w) | (x + z) + (y + w) |
| four products | (x + y) + (z + w) | (x + y) + (z + w) | (x + y) + (z + w) | (x + z) + (y + w) |
| `hadd` of three | (x + y) + z | (x + y) + z | (x + y) + z | (x + y) + z |
| three products | (x + z) + y | (x + y) + z | (x + y) + z | (x + y) + z |

The runtime's level is `DAS_VECMATH_SSE` of the `jit` module, a constant of the binary that
compiles; `jit_env_salt` folds it, so two builds in one checkout share no DLL. A cross compile for
x86-64 takes the level of the compiling binary too. Under fast math the sum carries the stamp and
the optimizer picks the order (`ARCHITECTURE_FAST_MATH.md#never-fast-math`).

`normalize` and `fast_normalize` take the runtime's length, then multiply by its reciprocal where
vecmath divides by it, so a lane of theirs can differ in the last bit.

The x86-64 JIT of dasAsm does not follow the level: it adds in the SSE4 order on every build
(`modules/dasAsm/ARCHITECTURE.md#strict-math`).
