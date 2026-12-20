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

**A diff that adds or changes a handler written to give the bits of a runtime vecmath function
emits one FMA instruction for each `v_madd`, `v_nmsub` and `v_msub` step of that function where
the program's `vecmath_fma` is set, and a separate product and sum for each where it is not.** A
runtime that MSVC builds for AVX2 rounds those steps once, and one that gcc or clang builds
rounds them twice.

**A diff that adds a handler for a builtin whose runtime vecmath function has a `v_madd`,
`v_nmsub` or `v_msub` step never lowers its call in code built without FMA while the program's
`vecmath_fma` is set - leave the call to the runtime.** Code without FMA cannot round a product
and a sum once.
