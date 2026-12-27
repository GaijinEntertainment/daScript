# dasLLVM architecture - the fast-math stamp

Companion to `ARCHITECTURE.md`: what `options fast_math` does to the emitted IR, which
instructions it leaves alone, and the one annotation that takes a function out of it.

## The stamp is per instruction, and `[never_fast_math]` withholds it {#never-fast-math}

Under `options fast_math` - the default for a program compiled by a host built with
`-ffast-math` or `/fp:fast` (`HOST_FAST_MATH`) - `apply_fast_math_to_module`
(`daslib/llvm_jit_run.das`) stamps `reassoc|nsz|contract` on every floating-point instruction that
carries no fast-math flags of its own, conversions aside (`#stamp-scope` below), before the
optimizer runs. The stamp is value-safe: it never carries `nnan` or `ninf` (assume no NaN, no
infinity), `arcp` (divide by multiplying with a reciprocal) or `afn` (approximate math
functions). Kernels compiled under the stamp produce real infinities, and the reciprocal division
that `arcp` with `ninf` allows computes `inf * 0`, which is NaN. The flags license each
instruction on its own, so two copies of one value may round differently, and the optimizer does
make copies: the SLP vectorizer can carry one loop-carried variable in two vector phis at once. A
recurrence whose feedback gain is above one amplifies the difference between those copies every
step. The strudel formant biquad, where `|b1|` is about 1.98, doubles it per sample and reaches
NaN inside 130 samples wherever the backend rounds the two copies apart, as it does for an
AVX-512 target. An AVX2 target lowers both copies the same way and stays exact, so the target
decides which machines break, not the source.

`[never_fast_math]` on a das function, or `options never_fast_math` (or the host's
`policies.never_fast_math`) on every function of its module and the generic instances made
there (`Function::neverFastMath`, set after infer), withholds the stamp.
The emitter tags the function's impl, and the impl of every block literal written in its body,
with the string attribute `das-never-fast-math` (`JIT_NEVER_FAST_MATH_ATTR`,
`daslib/llvm_jit_plan.das`), and the stamp pass skips a tagged function whole. The flags live on
instructions, so the exemption survives inlining: the function's arithmetic keeps no flags
inside whatever loop LLVM inlines it into. In the IR the stamp is all it withholds: `mad` and the
vector math polynomials stay `llvm.fmuladd`, which the backend may fuse, so under this JIT a strict
function can differ between CPUs; under dasAsm it gives the same bits, within the limits of
`modules/dasAsm/ARCHITECTURE.md#strict-math`. The AST inliner is the one splice that runs before
the tag exists, so it never splices a strict body into a default caller
(`src/ast/ARCHITECTURE_INLINE_PASS.md#strict-callee`). A lambda, a generator or a local function
made in the body is a function of its own and takes the flag of the function it is made in. A
`[tune]` function's grid and fat clones are functions of their own too, made before the declared
annotations attach; `[tune]`'s patch copies this annotation and `hint(...)` onto them
(`tune_carry_annotations`, `daslib/tune.das`), so every clone, generator output or reference
body, keeps the stamp off as its source does. The IR the annotation changes is invisible to the
AOT hash, so `fold_function_hints` folds it into both cache keys
(`ARCHITECTURE_CODEGEN_IDENTITY.md`, the section "Codegen identity - the DLL cache").

dasAsm and the AOT emitter read the same flag: dasAsm emits no FMA for the function, and the
AOT emitter does not wrap it in `DAS_FAST_MATH_PUSH`. The interpreter never reassociates, and a
C++ AOT build under `DAS_FAST_MATH` compiles every translation unit with the host compiler's
fast-math flag, which no das annotation reaches.

The constant folder runs before every tier and reads the flag too. In a strict function it makes
none of the float rewrites that need `options fast_math`: a chain of constants regrouped, `x / C`
as `x * (1 / C)`, `x * 0` and `x - x` as 0, a negated compare flipped, `x + 0` of a double as `x`.
Those of integers stay. The initializer of a global is in no function and takes them all.

## The stamp covers arithmetic, never a conversion {#stamp-scope}

The stamp goes on every instruction that can carry fast-math flags - the arithmetic, `fneg`,
`fcmp`, and a floating-point `phi`, `select` or call - except the two conversions, `fptrunc`
and `fpext`. A chain of conversions therefore keeps every rounding the source wrote: every LLVM
tier stamps through `apply_fast_math_to_module` (`daslib/llvm_jit_run.das`).

In the pinned LLVM a conversion can carry fast-math flags, and the instruction selector folds
two `fptrunc`s in a row into one when both carry `contract`. Rounding twice is not rounding
once. `f32_to_f16(float(d))` rounds a double to float, then to half (`f32_to_f16` is the
`fptrunc float to half` intrinsic in `daslib/llvm_jit_intrin.das` on a target with half
converts, AArch64 or x86-64 with F16C). For `d = 1 + 2^-11 + 2^-40`
the float is exactly `1 + 2^-11`, the tie between the halves `0x3C00` and `0x3C01`, and the
second rounding picks the even `0x3C00`; one double-to-half rounding sees the `2^-40` and picks
`0x3C01`. On x86-64 the folded double-to-half round has no instruction - F16C converts from
float only - so it becomes a call to compiler-rt's `__truncdfhf2`, which no JIT link carries: the
DLL link fails on the undefined symbol, and the in-memory engine (`-jit-no-cache`) resolves it to
a null address and the program crashes there. On AArch64 it is one instruction, and the program
produces `0x3C01` where the source's two roundings give `0x3C00`.

`fpext` is exact, so a flag on it licenses nothing. The arithmetic around a conversion keeps
its stamp, and that is what the selector reads: it fuses a multiply widened by `fpext` into a
following add on the `contract` of the multiply and the add, never on the `fpext`'s.
