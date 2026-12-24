# dasLLVM architecture - target feature truth

Companion of `ARCHITECTURE.md` (contract: `../../ARCHITECTURE_COMMON.md`): its aarch64 feature
truth, x64 tier gates and idot lowerings sections moved here. Each section is cited by the code
that embodies it. The CPU classes, the fat mode and tune under a class: `../../daslib/ARCHITECTURE_CPU_CLASSES.md`.

## Host CPU feature truth on aarch64 {#aarch64-feature-truth}

An aarch64 host target reads its CPU features from two sources, because neither answers alone.
`LLVMGetHostCPUFeatures` returns an EMPTY string on macOS - there the CPU name is meant to imply
the features - and a part this LLVM cannot name maps to the generic CPU, where SDOT and SMMLA
have no instruction to select and codegen aborts. `cpu_supports` reads the operating system
instead (sysctl / `AT_HWCAP` / `IsProcessorFeaturePresent`), so it answers for silicon LLVM has
never heard of. The tier gates (`make_jit_target` - `JitTarget.features.dotprod`, `.i8mm`,
`.fullfp16`) and the target machine's feature string (`create_default_target_machine`) therefore
take the union of the two: an LLVM host-string hit OR a `cpu_supports` hit (fullfp16 additionally
reads darwin-arm64 as always-on - every Apple Silicon part has it). One asymmetry: the host rail's
machine string carries `+dotprod` unconditionally (every part the JIT has run on has it), while the
DotProd GATE probes like its siblings - on an ARMv8.0 host the gate declines and the `sdot4` family
compiles its fallback, whatever the string says. A cross-compile triple takes neither - only the force env - and so
does a generic-CPU standalone exe (one carrying no `[llvm_code]` kernel): its machine is the
ARMv8.0 baseline, which cannot select SDOT or SMMLA, so the DotProd and i8mm gates
(`arm64_dotprod`, `arm64_i8mm`) stay off there and every `aarch64_neon` call
that needs either compiles its daslang fallback body. The gates and the machine string are one
truth on both rails: a force-env feature raises the gate AND is appended to the generic machine.
The string reaches the code on three routes, one per engine: the DLL and exe rails build their
target machine from it (`create_default_target_machine`); the in-memory MCJIT - the engine every
run without a DLL cache ends on, a static daslang build always - is created through the C API
with no cpu and no feature string, so its subtarget is the generic one, and `stamp_default_target_attrs`
puts the default machine's cpu and string (the host's, or a baseline class's) on every defined function as `target-cpu` / `target-features`
attributes, which the per-function subtarget lookup honors (the route the fat-mode clones of
`daslib/ARCHITECTURE_CPU_CLASSES.md` (repo root) already ride). A module the gates emitted SDOT into and the generic subtarget selects
aborts codegen with `Cannot select`; the attributes are what let the two agree.

The two ways a feature reaches the target machine's string license different things. A
detection-derived append - `+dotprod` always, `+i8mm` when `cpu_supports` confirms it - is
EXECUTION-safe: the silicon running this process really has the instruction. A
`DAS_JIT_ARM64_FORCE_FEATURES` append is EMISSION-only: it may name silicon this box does not
have, so the artifact is for another machine and executing it here traps.

## The x64 kernel-matrix tier gates {#x64-tier-gates}

An x64 host target's `JitTarget.features` (a `CpuFeatures` set) carries the instruction tiers the
kernel matrix and the tune grids select on - a single bit where the tier is one feature, a
bit of `x64_tiers(f) : X64Tiers` where it combines several: `avx2`, `f16c`, `vnni256` (256-bit VPDPBUSD by either
VEX AVX-VNNI or EVEX AVX512-VNNI+VL), `avx512bw` (zmm byte ops - BW, not merely F), `avx512vnni`
(zmm VPDPBUSD; implies bw, the sign trick around it is BW), `avx512vbmi` (VPERMI2B / VPERMB /
VPMULTISHIFTQB - the grid formats' symbol lattice), `vnniint8` (VEX VPDPBSSD, native s8 x s8),
`amx` (both amx-tile and amx-int8; the per-process XTILEDATA grant is a separate runtime step,
`x64_amx::tile_permission`, `#isa-verb-rows`) and `amx_bf16` (amx-tile, amx-bf16 and avx512bf16 on
top of `avx512bw` - the gate of the `x64_amx` tile rows, the bf16 tile family's; `amx-fp16` is probed for the Granite Rapids fp16 tiles but gates nothing yet). `make_jit_target` decides `avx2` and `f16c` from cpuid
alone on a host target, and every other tier from cpuid truth OR'd with the `DAS_JIT_X64_FORCE_FEATURES`
emission-only override; a cross triple or a generic target
(`host_features = false`) drops to forced-only truth - cpuid is not consulted, the force env is
the only tier source there.

The cpuid truth is `das_cpu_supports` (`src/builtin/module_builtin_runtime.cpp`), a hand-kept table
keyed by the LLVM target-feature spelling - so the force env and `llc -mattr` take the same names.
A tier feature usually lands as three parts: its cpuid line there, its bit in
`CpuFeatures` (`daslib/cpu_class.das`, the profile fingerprint the `requires=` gates are
checked against), and - when the emitters branch on a combination - an `X64Tiers` bit. The cpuid line
is the load-bearing one: a name missing from the table answers false on every box, so the perm
that requires it declines everywhere and no error names the cause.

One name is ruled to have no cpuid line: `llvm-tune-test-no-such-feature`, the `requires=` of a
test fixture's row under `tests/`. A test that needs a row every box declines names it, so the
decline the missing line causes is what the test asserts.

## The idot family's target lowerings {#idot-lowerings}

The exact integer dots on the 8-bit lattice have four lowerings, picked by target: one
`@llvm.aarch64.neon.sdot` where the target has DotProd (`JitTarget.features.dotprod` - the host rail's
`+dotprod` append, or the force env on the generic rail), the SIMD128 form on a wasm target
(`idot_wasm_simd128`), VPDPBUSD for the 16-byte scalar `idot` where an x86-64 target has it at that
width (`idot_vnni`, on `vnni256`), generic widen-multiply IR everywhere else. The aarch64 and wasm
arms exist because neither backend produces them from the generic form: AArch64 expands it to
zip/uzp/smull instead of folding to SDOT, and the wasm backend runs it a fifth as fast. The x86-64
backend does fold the generic scalar `idot` to VPDPBUSD, but only while the products of one call
stay together: where several calls share a basic block the SLP vectorizer first merges them into
wide multiplies, and no VPDPBUSD is left. A call to the instruction stays whole. VPDPBUSD
multiplies unsigned bytes by signed ones. For a signed first operand the lowering adds 128 to
each of its bytes and then subtracts `128 * b` from the sums. That subtraction costs a second
VPDPBUSD; an unsigned first operand needs only one.

The wasm form is the ISA's two halves of an int8 dot, `i16x8.extmul_{low,high}_i8x16_s` (what LLVM makes of `mul(sext, sext)`) and
`i32x4.extadd_pairwise_i16x8_s`; the pairwise sums land as byte pairs, and one even/odd shuffle-add
folds them into the quad lanes the generic form defines - exact for every int8 lane. The scalar
`idot` sums every lane, so its wasm form adds the two pair-sum vectors as they are and carries no
fold: only `idot4`, whose callers read the four lanes, pays for the shuffles. An unsigned
first operand widens with ZExt rather than SExt, so the unsigned-by-signed form takes this same
path instead of the 16-lane generic IR; the i16 product still holds every value that pair can make
(255 * -128 = -32640), so the fold stays exact there too. The relaxed-SIMD dot
(`i32x4.relaxed_dot_i8x16_i7x16_add_s`) is NOT what the generic op lowers to, and `#wasm-feature-string` keeps
the feature out of the string: its second operand is 7-bit, so the sign trick that
would feed it (`dot(w, x) == dot(sign(x)*w, |x|)`) wraps at -128 in either operand and answers the
wrong sign there - an operand a caller can bound to 7 bits is a different op, not this one.

The wider forms are x86-64's and the generic IR's. `idot4` over 32 or 64 bytes into 8 or 16 int
lanes (`wide_idot4`) is one VPDPBUSD where the first operand is unsigned and the target has it at
that width - `vnni256` for 256 bits, `avx512vnni` for 512 - because the instruction multiplies
unsigned bytes by signed ones. Every other wide `idot4` widens both operands to 32-bit lanes,
multiplies, and sums each four products with shuffles (`ir_group_sums`). `idot2` - lane j is
`a[2j] * b[2j] + a[2j+1] * b[2j+1]` over 16-bit lanes, wrapping, plus the accumulator's lane - is
PMADDWD (`sse2` at 128 bits, `avx2` at 256, `avx512bw` at 512), `llvm.wasm.dot` at 128 bits on
wasm, and products summed in pairs everywhere else. `shuffle` picks each byte from its own
16-byte group by the low four bits of its index, which is PSHUFB's rule at every width. It is
one PSHUFB under `avx2` at 16 and 32 bytes and under `avx512bw` at 64, `tbl1` at 16 bytes on
aarch64, and a lane-by-lane extract and insert everywhere else.

`avg` (unsigned lanes, rounded up) is `urhadd` on a 128-bit aarch64 vector and PAVG on x86-64
where the width has one (`sse2` at 16 bytes, `avx2` at 32, `avx512bw` at 64). Elsewhere it is the
sum a lane width wider, plus one, halved and narrowed - the shape a backend reads as one rounding
average. The target's own call comes first because the optimizer keeps a call whole, while it may
reshape the generic form before the backend sees it. `sub_sat` (unsigned lanes) is
`llvm.usub.sat` on every target.

## The rows of the ISA verb modules {#isa-verb-rows}

`daslib/x64_avx`, `daslib/x64_amx` and `daslib/aarch64_neon` declare verbs named after one
instruction each. Five more are built-in functions, bound in C++
(`src/builtin/module_builtin_vector_ctor.cpp`, repo root): `zip_low`, `zip_high`, `unzip_even`
and `unzip_odd`, each for `byte16` and `ubyte16`, and `prefetch`. `get_intrinsic`
(`daslib/llvm_jit_intrin.das`) reads the generic table and then each ISA table whose gate the
target passes; a call whose row it does not find compiles the verb's own daslang body, or calls
the built-in's C++ function. That body is a loop for an `x64_avx` or `aarch64_neon` verb, and the
C++ function a loop too, so the answer is the same on every tier and only the speed differs.

| Verb | Lowers to | Gate |
|---|---|---|
| `x64_avx::maddubs` (32 bytes) | VPMADDUBSW, `llvm.x86.avx2.pmadd.ub.sw` | `avx2` |
| `x64_avx::sign_apply` (32 bytes) | VPSIGNB, `llvm.x86.avx2.psign.b` | `avx2` |
| `x64_avx::multishift`, `x64_avx::permute2` (64 bytes) | VPMULTISHIFTQB, VPERMI2B | `avx512vbmi` tier |
| `x64_avx::to_bf16` (16 floats) | an `fptrunc` to `bfloat`, VCVTNEPS2BF16 | `avx512bw` tier and the `avx512bf16` feature |
| `x64_amx::tile_config`, `tile_zero`, `tile_load`, `tile_store`, `tile_dot_bf16` | LDTILECFG, TILEZERO, TILELOADD, TILESTORED, TDPBF16PS | `amx_bf16` tier |
| `x64_amx::tile_permission` | `syscall(158, 0x1023, 18) == 0` | `amx_bf16` tier on a Linux target (`os_linux`) |
| `aarch64_neon::ushl` (16 bytes) | `llvm.aarch64.neon.ushl` | aarch64 |
| built-in `zip_low`, `zip_high`, `unzip_even`, `unzip_odd` (rows `$::zip_low` .. `$::unzip_odd`) | one `shufflevector` | every target |
| built-in `prefetch` (row `$::prefetch`) | `llvm.prefetch`: a read, every cache level, data | every target |
| `builtin::jit_converts_halves` | the constant `target_has_half_converts` | every target |

A shuffle and a prefetch are generic IR every backend lowers, so those rows sit in the generic
table: aarch64 makes ZIP1, ZIP2, UZP1 and UZP2 of the shuffles, and another target its own.
A tile has no value in the language: an `x64_amx` verb names its register by a literal 0 .. 7,
and a tile argument that is not a constant integer fails the compile (`tile_number`). The
`x64_amx` bodies have no portable form, so they panic, and `tile_permission`'s body answers
false. `tile_permission` is Linux's `arch_prctl(ARCH_REQ_XCOMP_PERM, XTILEDATA)`, the request a
process makes once before its first tile instruction; on another OS the row is absent and the
body answers false. `jit_converts_halves()` answers whether compiled code converts half to float
in hardware (`#wasm-lowerings`); its daslang body answers false and is `[sideeffects]`, so the
front end does not fold that false into the caller before the JIT sees the call.

## The wasm target's feature string {#wasm-feature-string}

A wasm cross-compile gets `+simd128,+nontrapping-fptoint`, with `+atomics,+bulk-memory` appended
on the threaded rail (`wasm_target_features`), on the machine that emits the object. The IR pass pipeline of a wasm compile runs under the host architecture's generic machine instead (`create_default_target_machine`): no host cpu, so two build boxes of one architecture optimize alike, and not the wasm machine, whose cost model lowers the q8 speech kernels to slower code. The string carries no `+relaxed-simd`, and the
reason is reach, not codegen: WebKit implements none of the relaxed opcodes, so one of them
anywhere in a module makes Safari and every iOS browser refuse the whole module at validation,
and the browser builds ship to every engine. What the feature would buy is `f32x4.relaxed_madd`,
the only multiply-add wasm has; without it a contracted multiply-add splits back into `f32x4.mul`
plus `f32x4.add`. Measured on the Pocket TTS page in Chrome the split form runs at the same
real-time factor as the fused one, so nothing is paid for the reach. The feature would also move
more than the multiply-add: with it on, the backend lowers an `nnan` float min/max on a vector
to `f32x4.relaxed_min` / `_max`, whose NaN and signed-zero answers are the engine's choice, and
the relaxed dot stays ruled out for the idot family by `#idot-lowerings` above whatever the string says.

## Lowerings for a target with no instruction behind the call {#wasm-lowerings}

Two calls have no wasm instruction behind their native lowering, and the vectorizer leaves a
loop that holds either one scalar. `llvm.round` - round half away from zero - becomes a
`roundf` library call a lane: wasm's `nearest` rounds half to even. `build_round`
(`daslib/llvm_jit_intrin.das`) emits `math::round` and `math::roundi` on a wasm target as the
truncation, moved one away from zero where the dropped fraction reaches a half. The fraction
`x - trunc(x)` is exact and so is the step, so the value is `llvm.round`'s for every input, a
negative zero included. Every native class rounds inline, so the form is the wasm target's alone.

`f16_cvt::f16_to_f32` lowers to a hardware convert where the CPU has one: every aarch64 (the
scalar `fcvt` is ARMv8.0 baseline), and x86 with F16C. `get_intrinsic` picks by
`target_has_half_converts`, and the choice is emission correctness: a half convert with no
instruction behind it becomes a compiler-rt call the JIT does not link. A target without - wasm,
the `x86-base` class - takes `intrinsic_f16_to_f32_soft` (the `g_f16_soft_intrin_lookup` table),
a form with no half type in the IR: a normal half's bits shifted into a float's fields and
scaled by 2^112, a subnormal half's mantissa through an exact int-to-float and a 2^-24 scale,
an all-ones exponent kept all ones, the sign put back. No float subnormal enters it, so it
holds in a host that flushes them to zero. Its bits are the daslang body's for all 65536 inputs,
and unlike that three-way-branching body it vectorizes. `f32_to_f16` keeps its daslang body.

User hints reach a wasm function as they reach any other: the `[hint]` attributes, the
`noalias` and `nocapture` parameter lists and the loop metadata a `[tune = N]` loop carries.

## The in-memory engine's pass machine takes the engine's own code model {#in-memory-code-model}

A module the in-memory MCJIT will run is optimized on a target machine built with the code model
and relocation model the engine builds its own machine with: `LLVMCodeModel.JITDefault` and
`LLVMRelocMode.LLVMRelocDefault` (`create_target_machine` under `in_memory`). On x86-64 that is
the large code model with static relocation. The DLL, exe and object rails keep the position
independent, default code model machine a linked artifact needs.

The two must agree because the pass pipeline asks the machine what the loaded image looks
like, and the engine does not load a linked image. It maps every section of the module on its
own, wherever the process has room, so in a process that holds a large model two sections of one
module sit more than 2 GB apart. A position independent, small code model machine tells the
pipeline that any two symbols of the module are within 2 GB, and the pipeline then turns a
switch over string constants into a table of 32-bit offsets from the table to each string
(`llvm.load.relative`). The engine's loader stores the low 32 bits of each offset with no range
check, and a string more than 2 GB below its table reads back 4 GB too high: a pointer into
memory the program does not own, which fails at the first walk of the value that holds it, far
from the function that produced it. The large code model answers the same question with full
pointers.

Of the two settings the code model is the one that changes what the pipeline emits: no pass
builds a relative table under the large code model, whatever the relocation model. The
relocation model is the engine's so that the pipeline and the engine describe one machine.

## A widened half load fills a zeroed vector {#half-load-merge}

LLVM's x86 backend loads a lone half with VPINSRW, which merges the 16 bits into a register, and
marks that register undefined. The CPU still waits for it, and the register allocator is free to
name a live one: a row's running sum, for example, so each block's scale waits for the block
before it. Which function is hit changes with register allocation. `fill_zeroed_vectors_from_half_loads`
(`daslib/llvm_jit_lower.das`) replaces each scalar `fpext` of a half that comes from a plain load
with a 16-bit integer load into a zeroed four-lane vector, an `fpext` of the vector and lane 0 of
the result. The backend loads that vector with VPBROADCASTW under AVX2, and with MOVZX and VMOVD
without it. The load is a new one even where the half has other uses, because a shared load is
selected as VPINSRW again.

The pass runs after the optimizer - in `optimize_llvm_module` for a one-module build, in each
partition's worker for a split build - because InstCombine folds the vector form back into the
scalar one. An LTO link optimizes again, so there the backend may see the scalar form. The pass
goes function by function: a fat clone's own feature list decides whether it has F16C, and without
F16C a half converts through a library call, four of them for a four-lane vector. A target with
AVX512-FP16 loads a half without a merge in either form.
