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
  (`ExternalFn::strictNodeMaker`, set by `withStrictNode` where the builtin is registered).
  `SimulateVisitor::visit(ExprCall)` asks for it through `Function::makeStrictSimNode` when
  `SimulateVisitor::strictMath` is set, and the default answers the plain node. The three places
  that start a simulate set the flag: `Function::simulate` from the function's module,
  `simulateLetInit` from the module of the global, and the free `simulateExpression` from the
  program's module. The last one serves the constant folder, so a call folded at compile time has
  the bits the same call gives at run time.
- **dasAsm and dasLLVM.** Each reads `moduleFlags.strictMath` of the module of the function it
  compiles (`JitFrame.fuses`, `JitTarget.strict_math`), and its one set of handlers writes a
  product and a sum where it would write a fused multiply-add. dasLLVM also keeps the fast-math
  stamp off the function, as for `[never_fast_math]`, leaves the hints `vectorize` and
  `vectorize_width` off its loops, under which LLVM reorders a sum, and in an `-exe` build emits
  the initializer of a global in the mode of the global's module.
- **The optimizer.** The folds `options fast_math` turns on stay off in a strict module. The
  other float folds give the same bits on every box and stay.

The code two modes make for one function can differ where its simulate nodes do not, so
`Program::hashFunctions` salts the hash of every function of a strict module. The keys of the JIT
caches come from that hash, which keeps strict code apart from plain code.

AOT is outside: a C++ compiler decides how the generated code rounds, and no das option reaches
it. A runtime built for fast math (`HOST_FAST_MATH`) is outside for the same reason.

## What strict math covers {#strict-covers}

Under strict math these compute with every product and sum rounded apart, in the interpreter and
both JITs, on every box but a wasm build with `DAS_WASM_RELAXED_SIMD`
(`include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#strict-unfused`, repo root):

- `mad` of a `float`, a `double`, `float2`, `float3`, `float4` and the wide float vectors;
- `sin`, `cos` and `tan` of a `float`, `float2`, `float3` and `float4`;
- `tanh` of `float2`, `float3` and `float4`.

Every other call compiles as it does without the option. Many of those give the same bits on
every box anyway: the arithmetic, `sqrt`, the roundings, `min`, `max`, `abs`, `lerp`, and the
vector `exp`, `exp2`, `log` and `log2`, whose bodies have no fused step.
`tests/math_bits/_strict_bits.txt` names the rows that do (`tests/ARCHITECTURE.md#math-bits-strict`,
repo root). These do not:

- `sincos`, and `sin`, `cos`, `tan` and `tanh` of a wide vector: both JITs call the runtime, which
  fuses as the box does;
- `asin`, `acos`, `atan` and `atan2` of a vector, their `_est` forms, and the matrix and
  quaternion functions: they fuse as the runtime was compiled;
- the sums over lanes - `dot`, `length`, `distance`, `normalize`, `reflect`, `refract` and their
  kin: x86-64 and aarch64 add the lanes in different orders;
- the functions the C library computes: `exp`, `exp2`, `log2`, `pow`, `tanh`, `asin`, `acos`,
  `atan`, `atan2` of a `float`, the hyperbolic and the other elementary functions, and every one
  of them of a `double`;
- `rcp_est` and `rsqrt_est`, which start from the CPU's own table;
- a float converted to an integer it does not fit;
- `sin` and `cos` of an angle of 2^31 and above; there the interpreter and a JIT can differ on one
  x86-64 box too;
- `cross` on aarch64 where a lane multiplies a zero by an infinity.
