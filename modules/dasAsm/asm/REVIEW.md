# dasAsm asm Code Review Checklist

**Read `REVIEW_COMMON.md` (repo root) first - its contract binds this checklist.** Architecture doc:
`../ARCHITECTURE.md`. Planned work: `../LEDGER.md`.

**A diff that adds or changes a handler - a function that lowers the call of one builtin and takes
registers of the pool through `own`, `pool_reg` or `pool_own` - never leaves it holding more than
four float registers of the pool at once, counted through every helper it calls - keep a value in
xmm0 or xmm1, or reuse a register whose value is spent.** Windows leaves a float four registers
of the pool, and the fifth take fails the function there.

**A diff that adds a handler, or a branch to one, adds in the same change an exported function to
`../tests/test_jit_x64_intrin.das` or `../tests/test_jit_x64_lanes.das` whose run reaches it.**
Those two files compile every exported function for Windows on any host, the one run that shows
an author on Linux or a Mac what the Windows registers allow.

A multiply-add step, in the rules below, is a `v_madd`, `v_nmsub`, `v_msub` or `plain_mad`, or a
`madd` or `nmsub` of `vecmath_ieee` (also spelled `op::`), whose product can round, in the C++
function a builtin runs or in any function it reaches through calls. A product by a power of two
can round only if it overflows, or if the power is a fraction and the product underflows. It cannot
round where the function limits the other factor so that neither happens.

Such a step is fused where the runtime function the call reaches rounds its product and sum once.
`JitFrame.fuses` says so for an overload registered through `withStrictNode`
(`include/daScript/ast/ast_interop.h`, repo root). `JitFrame.prog.vecmath_fma` says so for any other
overload: a module with `options strict_math` runs the same function for it.

**A diff that adds or changes a handler for a builtin with a multiply-add step emits one FMA
instruction for each fused step, and a separate product and sum for each step that is not fused.**

**A diff never lowers a call of a builtin with a fused step where `JitFrame.prog.features.fma` is
not set - leave the call to the runtime.** Code without FMA cannot round a product and a sum once.

**A diff whose handler reads `JitFrame.fuses` for an overload with a multiply-add step leaves that
overload registered through `withStrictNode` with a function that has no multiply-add step, in
itself or in any function it reaches through calls - `strict_mad`, `v_madd_unfused`,
`v_nmsub_unfused` or `v_msub_unfused` (`include/daScript/simulate/`, repo root) stands there
instead.** Otherwise the interpreter fuses in a module with `options strict_math`, and the handler
does not.