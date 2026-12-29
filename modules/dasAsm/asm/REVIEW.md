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

**A diff that adds or changes a handler for a call the runtime makes through a `math_*` wrapper of
`include/daScript/simulate/fused_math.h` (repo root) emits one FMA instruction for a float or double
`mad`, and for each `v_madd`, `v_nmsub` or `v_msub`, and each `madd` or `nmsub` of `vecmath_ieee`,
in the other functions, where `JitFrame.fuses` is set, and a separate product and sum for
each where it is not.** `fuses` says the runtime, on this CPU, rounds those steps once
(`math_is_fused()`); `options strict_math` clears it.

**A diff that adds or changes a handler never lowers a call the runtime makes through a `math_*`
wrapper of `include/daScript/simulate/fused_math.h` (repo root) in code built without FMA while
`JitFrame.fuses` is set - leave the call to the runtime.** Code without FMA cannot round a
product and a sum once.

**A diff that adds a handler, or a branch to one, for a function whose runtime body has a `v_madd`,
`v_nmsub` or `v_msub`, or a `madd` or `nmsub` of `vecmath_ieee` (also spelled `op::`), with a
product that can round leaves that function with a `math_*` wrapper in
`include/daScript/simulate/fused_math.h` (repo root).** `JitFrame.fuses` answers only for the
functions with a wrapper; any other fuses as the runtime was compiled. A product by a power of two
never rounds.

**A diff that adds a handler, or a branch to one, for a call the runtime makes through a `math_*`
wrapper of `include/daScript/simulate/fused_math.h` (repo root) leaves the builtin of that call
registered through `withStrictNode` (`include/daScript/ast/ast_interop.h`, repo root) with a function that
calls the wrapper's `strict_*` twin, which rounds each product and its sum apart.** Without it, the
interpreter fuses in a module with `options strict_math`, and the handler does not.
