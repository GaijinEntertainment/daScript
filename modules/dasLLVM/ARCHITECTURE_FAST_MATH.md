# dasLLVM architecture - the fast-math stamp

Companion to `ARCHITECTURE.md`: what `options fast_math` does to the emitted IR, which
instructions it leaves alone, and what takes a function out of it or puts one in.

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

`[never_fast_math]` on a das function withholds the stamp. The emitter tags the function's impl,
and the impl of every block literal written in its body, with the string attribute
`das-never-fast-math` (`JIT_NEVER_FAST_MATH_ATTR`, `daslib/llvm_jit_plan.das`), and the stamp
pass skips a tagged function whole. The flags live on instructions, so the exemption survives
inlining: the function's arithmetic keeps no flags inside whatever loop LLVM inlines it into. The
AST inliner is the one splice that runs before the tag exists - it would move the arithmetic into
an unmarked caller - so the annotation implies `[never_inline]` and refuses `[inline]`. A
lambda or a generator in the body is a function of its own and takes its own annotation. A
`[tune]` function's grid and fat clones are functions of their own too, made before the
declared annotations attach; `[tune]`'s patch copies this annotation and `hint(...)` onto them
(`tune_carry_annotations`, `daslib/tune.das`), so every clone, generator output or
reference body, keeps the stamp off as its source does. The IR
the annotation changes is invisible to the AOT hash, so `fold_function_hints` folds it into both
cache keys (`ARCHITECTURE_CODEGEN_IDENTITY.md`, the section "Codegen identity - the DLL cache").

The annotation acts on the LLVM tiers only. The interpreter never reassociates, and a C++ AOT
build under `DAS_FAST_MATH` compiles every translation unit with the host compiler's fast-math
flag, which no das annotation reaches.

The module a function was written in can decide too (`float_mode_attribute`,
`daslib/llvm_jit_plan.das`). A function of an `options strict_math` module gets the same
`das-never-fast-math`, and one of an `options fast_math` module gets `das-fast-math`
(`JIT_FAST_MATH_ATTR`), which asks for the stamp in a program that does not have the option. So the
stamp pass runs for every program: with the option it stamps what is not marked `never`, without it
only what is marked `fast`. The cache keys fold both marks. A function is
strict or fast by the options of the module its text stands in, and `get_float_mode` answers it.

An exe runs the initializers of all globals, of every module, in one function. It is marked `never`
whatever the modules say (`generate_globals_initialization_fn`, `daslib/llvm_jit.das`), block
literals in an initializer included: a strict module keeps its bits, and code that runs once has
nothing to gain from the stamp.

## A strict function drops the hints that reorder a sum {#strict-loop-hints}

LLVM reorders the float sum of a loop that carries `llvm.loop.vectorize.enable` or a
`llvm.loop.vectorize.width` above one, with no fast-math flag on the addition: it takes the hint for
the permission. So `attach_loop_metadata` (`daslib/llvm_jit.das`) leaves the hints `vectorize` and
`vectorize_width` out of a strict function. LLVM still vectorizes such a loop where that keeps the
order. The other hints change no result.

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
