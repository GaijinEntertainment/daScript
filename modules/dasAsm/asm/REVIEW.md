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
never rounds.

**A diff that adds or changes a handler for a builtin with a multiply-add step emits one FMA
instruction for each such step where `JitFrame.fuses` is set, and a separate product and sum for
each where it is not.** `fuses` says the runtime was built to round those steps once
(`math_is_fused()`); `options strict_math` clears it.

**A diff never lowers a call of a builtin with a multiply-add step where `JitFrame.fuses` is set and
`JitFrame.prog.features.fma` is not - leave the call to the runtime.** Code without FMA cannot round
a product and a sum once.

**A diff that lowers an overload of a builtin with a multiply-add step that was left to the runtime
before leaves that overload registered through `withStrictNode`
(`include/daScript/ast/ast_interop.h`, repo root) with a function that is a `strict_*` function of
`include/daScript/simulate/fused_math.h` (repo root), or reaches one through calls.** Without it,
the interpreter fuses in a module with `options strict_math`, and the handler does not.