# dasLLVM Architecture - the vector math rail

Companion of `ARCHITECTURE.md` (its inline-polynomial rail section routes here). Contract:
`ARCHITECTURE_COMMON.md` (repo root).

## The runtime's functions, written as IR {#vector-poly-rail}

`llvm_jit_vecmath.das` holds the functions of vecmath (`include/vecmath/`, repo root) that `math` is
made of, each written as the IR of its steps: `v_sin_or_cos`, `v_tan`, `v_tanh`, `v_exp2`, `v_exp`,
`v_log2_est_p5`, `v_log`, `v_pow`, `v_pow_signed`, the estimates, `v_clamp`, `v_saturate`,
`v_smoothstep`, `v_sign`, `v_cross3`. A function there has the name and the steps of the vecmath
one, so a call gives the interpreter's bits, and a reader checks one against the other line by line.
`vecmath_call` finds one by the name of the `math` function, and `intrinsic_math_vecmath`
(`llvm_jit_intrin.das`) is the one emitter that calls it.

Every function takes a float or two to four lanes, on every target. A vector is served in place for
every name but `sinh` and `cosh`; a scalar float is where the runtime itself takes one lane of the
vector function - `sin`, `cos`, `tan` and `log` - and `#c-library-functions` has the rest.
`@llvm.sin` and its siblings on a vector are N calls of a C library on every target of ours, and
give that library's bits.

The code of one call on a float4, in nanoseconds a vector, against four scalar calls - a Zen 4 box
(glibc) under its own AVX-512 and under the AVX2 class, a Zen 2 box (the MSVC runtime), and wasm64
under V8:

| entry | Zen 4 calls | AVX-512 | AVX2 class | Zen 2 calls | Zen 2 rail | wasm calls | wasm rail |
|---|---|---|---|---|---|---|---|
| `sin` | 8.9 | 1.5 | 1.7 | 21.8 | 3.2 | 20 | 3.8 |
| `cos` | 9.7 | 1.6 | 1.9 | 20.5 | 3.5 | 20 | 3.7 |
| `tan` | 15 | 2.4 | 2.7 | 31.4 | 5.3 | 28 | 5.9 |
| `exp2`, `exp` | 8.9 | 1.6 | 1.9 | 10.3 | 3.0 | 10.9 | 3.3 |
| `tanh` | 33 | 2.7 | 3.0 | 36 | 5.1 | | |
| `log2` | 15-20 | 1.3 | 1.5 | | 2.4 | | |

NaN carries lane for lane, and that has to be built in: a clamp or a float-to-int conversion written
with ordered compares replaces a NaN lane with a number, and no accuracy bound can see it, because a
bound only reads lanes that produced a number. So `v_tanh` keeps its operand where it does not equal
itself, over its `[-9,9]` clamp. The quadrant of `v_sin_or_cos` and the octant of `v_tan` convert
through `v_cvt_vec4i`, never through `fptosi`, whose result for NaN and for input out of range is
poison: on x64 that is `cvttps2dq`, which answers INT_MIN there as the runtime's does, and on other
targets `llvm.fptosi.sat`, which saturates as theirs do. A scalar on x64 takes `fptosi` where its
magnitude is below 2^31 and INT_MIN elsewhere: the same answers, in instructions the loop vectorizer
widens. `exp` and `exp2` answer inf for a NaN lane,
as vecmath does. On aarch64 `v_cross3` multiplies with `fmulx`, as vecmath does there: a zero times
an infinity is 2 with the sign of the product, so a lane that is NaN on x64 can be a number.

### Fusion is part of the polynomial {#vector-poly-fusion}

A step vecmath writes as `v_add(v_mul(..))` is an fmul and an fadd, and one it writes as `v_madd` or
`v_nmsub` goes through `v_madd`, which emits `@llvm.fma` where `target_fuses_math` says so and an
fmul and an fadd elsewhere. `@llvm.fmuladd` is never emitted for one: it leaves the choice to the
optimizer. The exp2 and log2 chains alternate sign heavily enough that one contracted step moves the
result by several ulp. Where vecmath does fuse, fusion carries the result - the sincos reduction
rounds `x - q * KC1` into noise at |x| near 1e5 without it, so code that does not fuse reduces with
three constants, the first two short enough that their products with q are exact for |x| < 1.2e4.

`target_fuses_math(target)` is true on aarch64 and on an x64 target with FMA when the runtime of
this process fuses (`math_is_fused()`), or when this box cannot say: it has no FMA, or is not an
aarch64 one. A runtime compiled with `VECMATH_NO_FMA` fuses on neither, and it is false for every
function of a module with `options strict_math` (`JitTarget.strict_math`, set for the code being
emitted, a function or a global's initializer). `target_fuses_with_runtime(target)` is the same
answer with strict modules left in: `v_madd` takes it for a step strict math does not cover, which
is the Newton step of `rsqrt_est` (`#reciprocal-estimates`). The runtime fuses as it was built, an
x86-64 one unless `DAS_AVX2_FMA` is off, so a program and the interpreter beside it agree on every
box but in two cases. One is a class built without FMA (`DAS_JIT_BASELINE=x86-base`, `-exe` for such
a class). The other is `sin` and `cos` of |x| above 3.37e9 beside a runtime compiled for AVX that
does not fuse: vecmath cuts the quadrant as a float there, both JITs cut it as an int, and past the
range of int neither answer is a sine. wasm fuses nowhere. Unfused, `sin` and `cos` stay within
1.2e-7 of libm for |x| up to 1e4 and within 9.6e-7 up to 1e5; fused, within one ulp up to 1e5.

The interpreter's side of the agreement holds because no build of the runtime contracts a product
and a sum its source rounds apart (`-ffp-contract=off` in `CMakeCommon.txt`, repo root). Under
`options fast_math` the optimizer picks the shapes (`ARCHITECTURE_FAST_MATH.md#never-fast-math`).

### `mad` in a running sum {#mad-in-a-sum}

A loop that sums through `mad` runs several lanes wide only if its step is `@llvm.fmuladd`: LLVM's
loop vectorizer knows no reduction by `@llvm.fma`. But `@llvm.fmuladd` lets it round the product
and the sum apart, and on aarch64 it does so with no leave to reorder - it multiplies in lanes and
adds the products one by one, which answers other bits than the interpreter. So
`intrinsic_math_mad_op3` tells `v_madd` that it `may_reorder` only where the program gave that leave
already: in a function that takes the fast-math stamp, and in the body of a loop that carries
`vectorize` or a `vectorize_width` above 1 (`hints_let_reorder`), loops inside it included. Those
are the hints under which LLVM reorders a sum written with `+` and `*` as well. They do not reach
the sources of that `for` or the condition of that `while`, which decide how many rounds it runs
(`let_body_reorder`). The sum of every other `mad` stays scalar. So does every sum in a function of
a strict module: `attach_loop_metadata` leaves those two hints off its loops, since under them LLVM
reorders a sum of separate products as well.

### Functions the loop vectorizer widens {#lane-functions}

The vectorizer takes no loop whose body holds a vector instruction, and `rcpps` and `rsqrtps` exist
only as such. So `rcp_est` and `rsqrt_est` of a scalar are a call of a function of the module, named
after the instruction (`das.rcp`, on aarch64 `das.recp`, and `das.rsqrt`), and the call carries the
attribute `vector-function-abi-variant`: it names the twins that take 4 lanes and, for a target with
AVX2, 8, which the vectorizer calls in its place. `in_one_lane` builds the three from one body, so
they differ in nothing but the count of lanes. That body keeps no fast-math flag, since a
`[never_fast_math]` caller inlines the same one. They stay external and `noinline` while the
optimizer runs, since it drops an internal function nobody calls yet. `inline_lane_functions`
(`llvm_jit_lower.das`) then inlines every call, scalar or wide, and removes them, so no call is left
in the code. It runs after the optimizer on every path that emits: one module, and each part of a
split one.

### Steps fast math must not reorder {#kept-as-written}

`v_tanh` rounds to a whole number by adding 12582912 and taking it off again, and the reductions of
`v_tanh`, `v_sin_or_cos` and `v_tan` take a constant off in two or three parts. Fast math reads the
first as no change and the second as one product: `tanh(0.25)` is 0.333 then. So `as_written` gives
those steps the `afn` flag alone, and the stamp of `options fast_math` passes by an instruction that
has flags. vecmath takes the same steps from `vecmath_ieee` (`dag_vecMath_ieee.h`). Code that fuses
hides the fault, so the tests of it build for `x86-base` and with `VECMATH_NO_FMA`.

### log2 is an estimate, and its specials are not IEEE {#vector-log2-estimate}

`v_log2_est_p5` takes the integer part from the exponent field, forces the mantissa into [1,2) and
feeds it to a degree-5 minimax; the `p*(m-1)` shape is what makes log2(1) exactly 0. It is an
ESTIMATE (3.7e-5 relative at worst, just below x == 1 where that combine cancels). The tiers
agreeing is the property that wins, and a better log2 goes into vecmath for every tier, never into
one. `log` is it scaled by ln2, scalar `log` too, and `pow` is `exp2(log2_est(x) * y)`, so both
inherit the error, pow amplified by |y|. The estimate reads the exponent through a mask and never
produces -inf or NaN: log2(0) is -127 and log2(-x) == log2(|x|); `pow_est(-2, 3)` is +8 for the same
reason, and `pow` puts the sign back for an odd integer exponent (`v_pow_signed`) to answer libm's
-8. A caller that needs IEEE's -inf and NaN has `log2` of a float in a module without
`options strict_math`, or `log2` of a double. `tests/llvm_vector_math.das` pins
the bounds and the special values. An exponent past the range of int is even, so `pow` takes no
sign from it on any target.

### A function of the C library is the runtime's, called {#c-library-functions}

In the interpreter `exp`, `exp2`, `log2`, `pow` and `tanh` of a float, `sinh` and `cosh` of a float
and of a vector, and all of these with `sin`, `cos`, `tan` and `log` of a double are calls of the C
library the runtime is linked with (`calls_c_library`). Their last bits belong to that library.
LLVM's intrinsics for them become calls of the library the DLL is linked with, and on Windows the
two differ by an ulp or two. So the JIT has no intrinsic for them (`has_intrinsic`), and the call
goes to the runtime's own function, as any other builtin's does. The runtime hands a JIT the
address of the library's function there, in place of its wrapper's. In a module with
`options strict_math` the call of `exp`, `exp2`, `log2`, `pow` and `tanh` of a float goes to the
strict body instead, as every call with one does.

Under `options fast_math` the `@llvm.*` intrinsics stay: the program asks for speed over bits, and
the optimizer knows them - `pow(x, 2.0)` becomes a product. A module with `options strict_math`
takes none there either: its calls still go to the strict body.

### The reciprocal estimates {#reciprocal-estimates}

`rcp_est` and `rsqrt_est` start from an instruction whose table is the CPU's, so their bits are
those of one box and no constant folds them. On x64 both tiers take `rcpps` / `rsqrtps` and one
Newton step, on aarch64 `frecpe` / `frsqrte` and the step instructions `frecps` / `frsqrts` twice,
and on wasm, which has no such instruction, a division. The step of `rsqrt_est` on x64 ends in a
multiply-add, `(x * r) * r - 3`, which is fused where the runtime fuses
(`target_fuses_with_runtime`), in a module with `options strict_math` too: strict math leaves the
estimates alone.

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

| Sum | x86-64 | aarch64 | wasm |
|---|---|---|---|
| `hadd` of four | (x + y) + (z + w) | (x + y) + (z + w) | (x + z) + (y + w) |
| four products | (x + y) + (z + w) | (x + y) + (z + w) | (x + y) + (z + w) |
| `hadd` of three | (x + y) + z | (x + y) + z | (x + y) + z |
| three products | (x + z) + y | (x + y) + z | (x + y) + z |

An x86-64 runtime has one order at every SSE level. A runtime built on vecmath's scalar backend adds
in the order of the wasm column, whatever the target: `DAS_VECMATH_SCALAR` of the `jit` module says
so, a constant of the binary that compiles, and `jit_env_salt` folds it, so two builds in one
checkout share no DLL. Two and three lanes carry the stamp under fast math, and the optimizer picks
the order (`ARCHITECTURE_FAST_MATH.md#never-fast-math`). The two adds of four lanes are `as_written`
there: reordered, they join the running sum of a loop that adds up dots, and each pass then waits
for three additions in a row in place of one.

In a module with `options strict_math` the order is aarch64's for every target, so that these sums
give one answer on every box: (x + y) + z for three lanes, (x + y) + (z + w) for four, and
`normalize` takes the sum of `dot`.

`normalize` and `fast_normalize` divide each lane by the length, as vecmath does, and both take
the sum of `dot`. `normalize` answers zero for a length whose square is below 4e-19.
